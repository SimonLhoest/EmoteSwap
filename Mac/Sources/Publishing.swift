import CryptoKit
import Darwin
import Foundation

// Only the Mac with the matching private signing key can publish a catalogue.
// This does not grant, change, or pretend to enforce OneDrive permissions.
struct LibrarySeal: Codable, Equatable {
  let signer: Data
  let generation: Int
  let hash: String
  var valid: Bool {
    signer.count == 32 && (1...999_999_999).contains(generation)
      && hash.utf8.count == 64 && hash.allSatisfy(\.isHexDigit)
  }
  var fingerprint: String {
    let hex = Array(digest(signer).prefix(32).uppercased())
    return stride(from: 0, to: hex.count, by: 4).map { String(hex[$0..<($0 + 4)]) }.joined(
      separator: "-")
  }
  func accepts(_ next: LibrarySeal) -> Bool {
    valid && next.valid && signer == next.signer && (next.generation > generation || next == self)
  }
}
enum PublisherKey {
  typealias Secret = Curve25519.Signing.PrivateKey
  static let directory = home.appendingPathComponent("Publisher keys", isDirectory: true)
  static func location(_ id: UUID) -> URL {
    directory.appendingPathComponent(id.uuidString + ".key")
  }
  static func load(_ id: UUID) throws -> Secret {
    let raw = try SharedLibrary.read(location(id), limit: 32)
    return try Secret(rawRepresentation: raw)
  }
  static func matches(_ id: UUID, _ seal: LibrarySeal?) -> Bool {
    guard let seal, let key = try? load(id) else { return false }
    return key.publicKey.rawRepresentation == seal.signer
  }
  static func createOrLoad(_ id: UUID) throws -> Secret {
    try fm.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var info = stat()
    guard lstat(directory.path, &info) == 0, info.st_uid == getuid(),
      info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0
    else {
      throw SwapError.message("The local publisher folder must be private to this Mac account.")
    }
    let path = location(id)
    if fm.fileExists(atPath: path.path) { return try load(id) }
    let key = Secret()
    let fd = open(path.path, O_CREAT | O_WRONLY | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else {
      throw SwapError.message("Could not save your publishing key securely on this Mac.")
    }
    defer { close(fd) }
    let raw = key.rawRepresentation
    guard raw.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, raw.count) }) == raw.count,
      fsync(fd) == 0,
      try load(id).publicKey.rawRepresentation == key.publicKey.rawRepresentation
    else {
      throw SwapError.message(
        "Could not verify the local publishing key. The library was left unchanged.")
    }
    return key
  }
}
struct ApprovedLibrary {
  struct Reference: Codable, Equatable {
    let number: Int
    let hash: String
    var valid: Bool {
      (1...999_999_999).contains(number) && hash.utf8.count == 64 && hash.allSatisfy(\.isHexDigit)
    }
    init(_ record: SharedRevision) {
      number = record.number
      hash = record.hash
    }
  }
  struct Body: Codable {
    let format: String
    let library: UUID
    let generation: Int
    let slots: [String: Reference]
  }
  struct Envelope: Codable {
    let schema: Int
    let uuid: UUID
    let signer: Data
    let body: Data
    let signature: Data
  }
  let id: UUID
  let seal: LibrarySeal
  let slots: [String: Reference]
  static func encoded(_ index: ShelfIndex, number: Int, signing key: PublisherKey.Secret) throws
    -> Data
  {
    guard index.retired.isEmpty else {
      throw SwapError.message("Review the old removal records before enabling approvals.")
    }
    try index.validate()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let payload = try encoder.encode(
      Body(
        format: "EmoteSwap/library/2", library: index.uuid, generation: number,
        slots: index.items.mapValues(Reference.init)))
    return try encoder.encode(
      Envelope(
        schema: 2, uuid: index.uuid, signer: key.publicKey.rawRepresentation, body: payload,
        signature: key.signature(for: payload)))
  }
  init(_ envelope: Envelope) throws {
    let error = SwapError.message(
      "This library does not have a valid publisher signature. Keeping the last approved emoji.")
    guard envelope.schema == 2, envelope.signer.count == 32, envelope.signature.count == 64,
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: envelope.signer),
      key.isValidSignature(envelope.signature, for: envelope.body),
      let decoded = try? JSONDecoder().decode(Body.self, from: envelope.body),
      decoded.format == "EmoteSwap/library/2", decoded.library == envelope.uuid,
      decoded.slots.count <= 3000,
      decoded.slots.allSatisfy({ Mapping.usable($0.key) && $0.value.valid })
    else { throw error }
    id = envelope.uuid
    seal = LibrarySeal(
      signer: envelope.signer, generation: decoded.generation, hash: digest(envelope.body))
    guard seal.valid else { throw error }
    slots = decoded.slots
  }
  func matches(_ index: ShelfIndex) -> Bool {
    id == index.uuid && index.seal == seal && index.items.mapValues(Reference.init) == slots
      && index.retired.isEmpty
  }
}

extension SharedLibrary {
  static let markerLimit = 1_000_000
  static func markerData(_ folder: URL) throws -> Data {
    try checkDirectory(folder)
    return try read(folder.appendingPathComponent(marker), limit: markerLimit)
  }
  static func published(_ bytes: Data) throws -> ApprovedLibrary? {
    let info = try JSONDecoder().decode(ShelfID.self, from: bytes)
    if info.schema == schema && bytes.count <= 2048 { return nil }
    guard info.schema == 2 else {
      throw SwapError.message("The library requires a different version of EmoteSwap.")
    }
    return try ApprovedLibrary(JSONDecoder().decode(ApprovedLibrary.Envelope.self, from: bytes))
  }
  func currentRelease() throws -> ApprovedLibrary? {
    let data = try Self.markerData(folder)
    guard try JSONDecoder().decode(ShelfID.self, from: data).uuid == id else {
      throw SwapError.message("The shared folder has changed. Check the library.")
    }
    return try Self.published(data)
  }

  // Only the complete signed selection is visible. A sync provider can deliver
  // either half of a swap, a removal or the new marker in any order.
  func approvedRefresh(previous: ShelfIndex, publication: ApprovedLibrary) throws -> SharedUpdate {
    guard publication.id == id, previous.uuid == id,
      previous.seal?.accepts(publication.seal) ?? true,
      publication.slots.keys.allSatisfy({ known.contains($0) })
    else {
      throw SwapError.message(
        "Publisher or release changed unexpectedly. Keeping the last approved library.")
    }
    if let key = try? PublisherKey.load(id),
      key.publicKey.rawRepresentation != publication.seal.signer
    {
      throw SwapError.message("This library no longer matches your private publishing key.")
    }
    let visible = Set(try fm.contentsOfDirectory(atPath: folder.path))
    guard visible.count <= 40_000 else {
      throw SwapError.message("The shared folder has too many files.")
    }
    var result = SharedUpdate(index: previous)
    var next = ShelfIndex(uuid: id)
    next.seal = publication.seal
    for slot in publication.slots.keys.sorted() {
      guard let ref = publication.slots[slot] else { continue }
      let name = SharedFilename(slot: slot, number: ref.number, hash: ref.hash)
      let path = folder.appendingPathComponent(name.filename)
      do {
        var info = stat()
        guard visible.contains(name.filename), lstat(path.path, &info) == 0,
          info.st_mode & S_IFMT == S_IFREG,
          info.st_nlink == 1, info.st_size > 0, info.st_size <= Self.maxRecord
        else {
          throw SwapError.message("An approved image is missing from this copy of the folder.")
        }
        if let old = previous.items[slot], old.number == ref.number, old.hash == ref.hash,
          old.checkedMotion == true, let picture = old.mapping, picture.available
        {
          // Local pictures are content-addressed. No image arriving
          // outside of the signed selection is opened or applied.
          next.items[slot] = old
          continue
        }
        let revision = try autoreleasepool {
          try validate(Self.read(path, limit: Self.maxRecord), name: name)
        }
        guard revision.mapping != nil else {
          throw SwapError.message("An approved image is missing.")
        }
        next.items[slot] = revision
        result.changed.insert(slot)
      } catch {
        // In particular, never persist a partially delivered assignment.
        var waiting = SharedUpdate(index: previous)
        waiting.issues = 1
        return waiting
      }
    }
    guard try currentRelease()?.seal == publication.seal, publication.matches(next),
      Set(next.active.map(\.label)).count == next.active.count
    else {
      throw SwapError.message("The approved library changed during the check. Retrying shortly.")
    }
    result.changed.formUnion(Set(previous.items.keys).subtracting(next.items.keys))
    result.index = next
    return result
  }

  func requireCurrent(_ index: ShelfIndex) throws {
    guard index.uuid == id else { throw SwapError.message("This is a different library.") }
    if let current = try currentRelease() {
      guard current.matches(index) else {
        throw SwapError.message("An approved update is arriving. Check the library and try again.")
      }
    } else if index.seal != nil {
      throw SwapError.message("Missing publisher signature. This copy has not been applied.")
    }
  }

  private func verifyFiles(_ index: ShelfIndex) throws {
    try index.validate()
    guard Set(index.active.map(\.label)).count == index.active.count else {
      throw SwapError.message("That name is already in use. Choose another name before publishing.")
    }
    for (slot, entry) in index.items {
      let item = SharedFilename(slot: slot, number: entry.number, hash: entry.hash)
      let path = folder.appendingPathComponent(item.filename)
      guard known.contains(slot), entry.mapping != nil,
        try digest(Self.read(path, limit: Self.maxRecord)) == entry.hash
      else { throw SwapError.message("Wait for all approved artwork to finish syncing.") }
    }
  }

  // A single signing Mac serializes the final marker change. The new
  // immutable image files go first. Readers ignore unrelated extra files.
  private func release(_ next: ShelfIndex, replacing original: Data, using key: PublisherKey.Secret)
    throws -> ShelfIndex
  {
    try verifyFiles(next)
    let generation = (next.seal?.generation ?? next.items.values.map(\.number).max() ?? 0) + 1
    let encoded = try ApprovedLibrary.encoded(next, number: generation, signing: key)
    var sealed = next
    sealed.seal = try Self.published(encoded)?.seal
    guard encoded.count <= Self.markerLimit,
      try Self.published(encoded)?.matches(sealed) == true,
      try Self.markerData(folder) == original
    else { throw SwapError.message("The folder changed. Check it before publishing again.") }
    try encoded.write(to: folder.appendingPathComponent(Self.marker), options: .atomic)
    guard try Self.markerData(folder) == encoded else {
      throw SwapError.message("Could not confirm publication. Check OneDrive before retrying.")
    }
    return sealed
  }
  private static let writerLock = NSLock()
  private func localLock() throws -> Int32 {
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    let url = home.appendingPathComponent("Publication.lock")
    let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
    guard fd >= 0 else { throw SwapError.message("Could not open the local publication lock.") }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
      info.st_mode & S_IFMT == S_IFREG,
      flock(fd, LOCK_EX | LOCK_NB) == 0
    else {
      close(fd)
      throw SwapError.message("Another copy is publishing. Wait for it to finish and refresh.")
    }
    return fd
  }
  func enableApprovals(expected: ShelfIndex) throws -> ShelfIndex {
    Self.writerLock.lock()
    defer { Self.writerLock.unlock() }
    let lock = try localLock()
    defer { close(lock) }
    try checkEditor()
    let marker = try Self.markerData(folder)
    guard expected.uuid == id, expected.seal == nil, expected.retired.isEmpty,
      try Self.published(marker) == nil
    else { throw SwapError.message("Check the original library before enabling approvals.") }
    let (files, ties) = try snapshot()
    guard ties.isEmpty, files.count == expected.items.count,
      files.allSatisfy({
        $0.value.hash == expected.items[$0.key]?.hash
          && $0.value.number == expected.items[$0.key]?.number
      })
    else {
      throw SwapError.message(
        "The folder has changed or contains conflicting versions. Check it before enabling approvals."
      )
    }
    // Recreate the index from the actual images, never from unconfirmed
    // local aliases. This is the one-time conversion from format 1.
    var verified = SharedUpdate(index: ShelfIndex(uuid: id))
    repeat {
      verified = try refresh(previous: verified.index)
      guard verified.issues == 0, verified.conflicts.isEmpty,
        !verified.more || !verified.changed.isEmpty
      else {
        throw SwapError.message(
          "Some library images are unavailable. Wait for OneDrive and check again.")
      }
    } while verified.more
    guard verified.index == expected, try snapshot().0 == files else {
      throw SwapError.message(
        "The old folder has not finished syncing. Wait for all images before converting it.")
    }
    let key = try PublisherKey.createOrLoad(id)
    return try release(expected, replacing: marker, using: key)
  }

  private func removePreviousFiles(_ slot: String, index: ShelfIndex) throws {
    guard index.items[slot] == nil else { throw SwapError.message("This slot is still in use.") }
    let files = try fm.contentsOfDirectory(atPath: folder.path).compactMap { SharedFilename($0) }
      .filter { $0.slot == slot }
    for file in files {
      let url = folder.appendingPathComponent(file.filename)
      let raw = try Self.read(url, limit: Self.maxRecord)
      guard digest(raw) == file.hash,
        let doc = try? JSONDecoder().decode(SharedRecord.self, from: raw),
        doc.slot == slot, doc.library == id, doc.schema == Self.schema, doc.revision == file.number
      else { continue }
      try requireCurrent(index)
      try fm.removeItem(at: url)
    }
  }
  struct PublicationResult {
    let index: ShelfIndex
    var needsCleanup = false
  }
  func commit(expected: ShelfIndex, changes: [String: SharedRecord], deleting: Set<String> = [])
    throws -> PublicationResult
  {
    Self.writerLock.lock()
    defer { Self.writerLock.unlock() }
    let lock = try localLock()
    defer { close(lock) }
    try checkEditor()
    let marker = try Self.markerData(folder)
    guard let current = try Self.published(marker), current.matches(expected), current.id == id,
      let key = try? PublisherKey.load(id), key.publicKey.rawRepresentation == current.seal.signer
    else {
      throw SwapError.message(
        "Only the publishing Mac can approve changes to the current release. Check for updates.")
    }
    guard changes.count + deleting.count > 0, changes.count + deleting.count <= 2,
      deleting.isDisjoint(with: changes.keys), deleting.isSubset(of: expected.items.keys)
    else { throw SwapError.message("Select one valid change or a pair of emoji to swap.") }
    var next = expected
    for slot in deleting { next.items.removeValue(forKey: slot) }
    var records = [(SharedFilename, Data)]()
    for (slot, doc) in changes {
      guard known.contains(slot), doc.slot == slot, doc.library == id, doc.kind == .artwork,
        doc.revision == max((expected.items[slot]?.number ?? 0) + 1, current.seal.generation + 1),
        doc.revision < 1_000_000_000
      else { throw SwapError.message("The selected emoji has changed. Review it again.") }
      let (filename, bytes, entry) = try encodeRecord(doc)
      records.append((filename, bytes))
      next.items[slot] = entry
    }
    guard Set(next.active.map(\.label)).count == next.active.count else {
      throw SwapError.message("This name already belongs to a different emoji.")
    }
    for (name, data) in records { try storeRecord(name, data) }
    let newIndex = try release(next, replacing: marker, using: key)
    var outcome = PublicationResult(index: newIndex)
    for slot in deleting {
      do { try removePreviousFiles(slot, index: newIndex) } catch { outcome.needsCleanup = true }
    }
    return outcome
  }
}
