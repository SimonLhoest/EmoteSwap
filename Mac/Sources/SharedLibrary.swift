import Darwin
import Foundation
import ImageIO

// Individual images are immutable and content-addressed. Only the complete
// signed catalogue selects what a 2.2 subscriber sees after migration.
struct ShelfID: Codable, Equatable {
  let schema: Int
  let uuid: UUID
}
struct SharedRevision: Codable, Equatable {
  let number: Int
  let hash: String
  let mapping: Mapping?
  // A Mac upgrading from 2.0 should re-read long animations exactly once.
  var checkedMotion: Bool? = nil
}
struct ShelfIndex: Codable, Equatable {
  let uuid: UUID
  var items = [String: SharedRevision]()
  var seal: LibrarySeal? = nil
  var active: [Mapping] {
    items.values.compactMap(\.mapping).sorted {
      $0.label == $1.label ? $0.id < $1.id : $0.label < $1.label
    }
  }
  var retired: Set<String> { Set(items.filter { $0.value.mapping == nil }.keys) }
  func merged(with privateMaps: [Mapping]) -> [Mapping] {
    let shared = active
    let reserved = Set(shared.map(\.id))
    return shared + privateMaps.filter { !reserved.contains($0.id) }
  }
  func validate() throws {
    guard items.count <= 3_000, seal?.valid ?? true,
      items.allSatisfy({ slot, head in
        Mapping.usable(slot) && (1...999_999_999).contains(head.number)
          && head.hash.utf8.count == 64 && head.hash.allSatisfy(\.isHexDigit)
          && (head.mapping.map { $0.valid && $0.id == slot } ?? true)
      })
    else {
      throw SwapError.message("The saved library information is damaged. Reconnect the library.")
    }
  }
}
struct SharedUpdate {
  var index: ShelfIndex
  var issues = 0
  var conflicts = Set<String>()
  var more = false
  var changed = Set<String>()
  var pendingAbsences = Set<String>()
}
struct SharedRecord: Codable {
  enum Kind: String, Codable { case artwork, retired }
  let schema: Int
  let library: UUID
  let slot: String
  let revision: Int
  let kind: Kind
  let alias: String?
  let animate: Bool?
  let png: Data?
  var motionPNG: Data? = nil
}
struct SharedFilename: Hashable {
  let slot: String
  let number: Int
  let hash: String
  var filename: String { "emoji.\(slot).\(number).\(hash).json" }
  init(slot: String, number: Int, hash: String) {
    self.slot = slot
    self.number = number
    self.hash = hash
  }
  init?(_ name: String) {
    let p = name.split(separator: ".", omittingEmptySubsequences: false)
    guard p.count == 5, p.first == "emoji", p.last == "json", p[1].utf8.count <= 70,
      Mapping.usable(String(p[1])), let n = Int(p[2]), n > 0, n < 1_000_000_000,
      p[3].utf8.count == 64, p[3].allSatisfy(\.isHexDigit)
    else { return nil }
    self.init(slot: String(p[1]), number: n, hash: String(p[3]))
    guard name == filename else { return nil }
  }
  func follows(_ head: SharedRevision) -> Bool {
    number > head.number || (number == head.number && hash > head.hash)
  }
}
struct SharedLibrary {
  static let marker = "EmoteSwap.library.json"
  static let schema = 1
  static let maxRecord = 12_000_000
  let folder: URL
  let id: UUID
  let known: Set<String>
  let suggestionsFolder: URL?
  init(
    folder: URL, id: UUID, known: Set<String> = Set(catalogue.keys), suggestionsFolder: URL? = nil
  ) {
    self.suggestionsFolder = suggestionsFolder
    self.folder = folder
    self.id = id
    self.known = known
  }
  static func checkDirectory(_ url: URL) throws {
    let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard url.isFileURL, info.isDirectory == true, info.isSymbolicLink != true
    else { throw SwapError.message("Choose the synced EmoteSwap folder in Finder.") }
    let normalized = url.resolvingSymlinksInPath().standardizedFileURL.path + "/"
    for other in [teamsCache, home]
    where normalized.hasPrefix(other.resolvingSymlinksInPath().standardizedFileURL.path + "/") {
      throw SwapError.message("Choose a separate, synced folder for the shared library.")
    }
  }
  // Read only regular, bounded files. Symlinks and other file kinds are
  // deliberately ineligible, even inside a trusted shared folder.
  static func read(_ url: URL, limit: Int) throws -> Data {
    let error = SwapError.message(
      "A library file isn’t available yet. Check OneDrive and try again.")
    let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw error }
    defer { close(fd) }
    var meta = stat()
    guard fstat(fd, &meta) == 0, meta.st_mode & S_IFMT == S_IFREG, meta.st_nlink == 1,
      meta.st_size > 0, meta.st_size <= limit
    else { throw error }
    let length = Int(meta.st_size)
    var data = Data(count: length)
    try data.withUnsafeMutableBytes { buf in
      guard let start = buf.baseAddress else { throw error }
      var offset = 0
      while offset < length {
        let got = Darwin.read(fd, start.advanced(by: offset), length - offset)
        if got < 0 && errno == EINTR { continue }
        guard got > 0 else { throw error }
        offset += got
      }
    }
    guard fstat(fd, &meta) == 0, meta.st_size == length else { throw error }
    return data
  }
  static func identify(_ folder: URL) throws -> UUID {
    try checkDirectory(folder)
    let bytes = try read(folder.appendingPathComponent(marker), limit: markerLimit)
    if let signed = try published(bytes) { return signed.id }
    guard let value = try? JSONDecoder().decode(ShelfID.self, from: bytes), value.schema == schema
    else {
      throw SwapError.message("This folder has an unknown library format.")
    }
    return value.uuid
  }
  static func initialize(_ folder: URL) throws -> UUID {
    try checkDirectory(folder)
    let all = try fm.contentsOfDirectory(atPath: folder.path)
    guard all.allSatisfy({ $0 == ".DS_Store" || $0 == "desktop.ini" || $0 == ".localized" }) else {
      throw SwapError.message(
        "Choose an empty folder for a new library or connect the folder containing EmoteSwap.library.json."
      )
    }
    let info = ShelfID(schema: schema, uuid: UUID())
    let value = try JSONEncoder().encode(info)
    try value.write(to: folder.appendingPathComponent(marker), options: .withoutOverwriting)
    guard try identify(folder) == info.uuid else {
      throw SwapError.message("The library changed. Reconnect to check it.")
    }
    return info.uuid
  }
  func snapshot() throws -> ([String: SharedFilename], Set<String>) {
    guard try Self.identify(folder) == id else {
      throw SwapError.message("This is a different library. Reconnect it to review the change.")
    }
    guard try Self.published(Self.markerData(folder)) == nil else {
      throw SwapError.message("Use the approved catalogue for this library.")
    }
    let names = try fm.contentsOfDirectory(atPath: folder.path)
    guard names.count <= 40_000 else {
      throw SwapError.message("This folder is too large. Check the selected library.")
    }
    var latest = [String: SharedFilename]()
    var conflicts = Set<String>()
    for name in names where name.hasPrefix("emoji.") {
      guard let candidate = SharedFilename(name), known.contains(candidate.slot) else { continue }
      if let old = latest[candidate.slot] {
        if candidate.number < old.number { continue }
        if candidate.number == old.number {
          conflicts.insert(candidate.slot)
          if candidate.hash < old.hash { continue }
        } else {
          conflicts.remove(candidate.slot)
        }
      }
      latest[candidate.slot] = candidate
    }
    return (latest, conflicts)
  }
  func validate(_ data: Data, name: SharedFilename) throws -> SharedRevision {
    let invalid = SwapError.message("The shared emoji did not pass validation.")
    guard digest(data) == name.hash,
      let doc = try? JSONDecoder().decode(SharedRecord.self, from: data),
      doc.schema == Self.schema, doc.library == id, doc.slot == name.slot,
      doc.revision == name.number
    else { throw invalid }
    var mapping: Mapping?
    switch doc.kind {
    case .retired:
      guard doc.png == nil, doc.alias == nil, doc.animate == nil, doc.motionPNG == nil else {
        throw invalid
      }
    case .artwork:
      guard let alias = doc.alias, Mapping.usable(alias), let animated = doc.animate,
        let png = doc.png,
        png.count <= 8_000_000, Shape(png) == Shape(edge: 160, frames: 1),
        let src = CGImageSourceCreateWithData(png as CFData, nil),
        CGImageSourceGetType(src) as String? == "public.png",
        (1...72).contains(CGImageSourceGetCount(src)),
        animated || CGImageSourceGetCount(src) == 1
      else { throw invalid }
      let art = try Artwork(png)
      for i in 0..<art.count {
        guard let attributes = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [String: Any],
          attributes["PixelWidth"] as? Int == 160, attributes["PixelHeight"] as? Int == 160,
          CGImageSourceCreateImageAtIndex(src, i, nil) != nil
        else { throw invalid }
      }
      let saved = try Mapping.store(doc.slot, alias, png, animated)
      mapping = Mapping(id: doc.slot, alias: alias, asset: saved.asset, animate: animated)
      if let motion = doc.motionPNG {
        guard animated, art.count == 72, motion.count <= 8_000_000,
          let shape = Shape(motion), shape.frames == 1, [64, 80, 96].contains(shape.edge),
          let movie = CGImageSourceCreateWithData(motion as CFData, nil),
          CGImageSourceGetType(movie) as String? == "public.png",
          (73...300).contains(CGImageSourceGetCount(movie))
        else { throw invalid }
        let check = try Artwork(motion)
        guard abs(check.duration - art.duration) < 0.1 else { throw invalid }
        for i in 0..<check.count {
          try autoreleasepool {
            guard let frame = CGImageSourceCreateImageAtIndex(movie, i, nil),
              frame.width == shape.edge, frame.height == shape.edge
            else { throw invalid }
          }
        }
        mapping?.motion = try Mapping.store(doc.slot, alias, motion, true).asset
      }
    }
    return SharedRevision(
      number: name.number, hash: name.hash, mapping: mapping, checkedMotion: true)
  }
  func refresh(previous: ShelfIndex, confirming: Set<String> = []) throws -> SharedUpdate {
    guard previous.uuid == id else { throw SwapError.message("Unexpected shared library.") }
    let bytesOnDisk = try Self.markerData(folder)
    if let current = try Self.published(bytesOnDisk) {
      return try approvedRefresh(previous: previous, publication: current)
    }
    guard previous.seal == nil else {
      throw SwapError.message(
        "The publisher signature is missing. Keeping the last approved library.")
    }
    let (latest, conflicts) = try snapshot()
    var result = SharedUpdate(index: previous)
    result.conflicts = conflicts
    // A missing file can mean a cloud sync is still in progress. Wait for
    // a second healthy listing before dropping an active saved mapping.
    var bytes = 0
    for slot in latest.keys.sorted() {
      guard let head = latest[slot] else { continue }
      if let current = previous.items[slot] {
        if current.hash == head.hash && current.number == head.number {
          if current.checkedMotion == true && (current.mapping?.available ?? true) { continue }
        } else if !head.follows(current), !confirming.contains(slot) {
          // This slot may have been deleted and re-used while offline.
          result.pendingAbsences.insert(slot)
          continue
        }
      }
      if bytes >= 40_000_000 {
        result.more = true
        break
      }
      do {
        let data = try Self.read(
          folder.appendingPathComponent(head.filename), limit: Self.maxRecord)
        let revision = try validate(data, name: head)
        bytes += data.count
        result.index.items[slot] = revision
        result.changed.insert(slot)
      } catch { result.issues += 1 }
    }
    guard try Self.identify(folder) == id else {
      throw SwapError.message("Folder changed while reading. Check OneDrive.")
    }
    if result.issues == 0 && !result.more {
      let missing = Set(previous.items.keys).subtracting(latest.keys)
      if !missing.isEmpty {
        let names = try fm.contentsOfDirectory(atPath: folder.path)
        for slot in missing {
          if names.contains(where: { $0.hasPrefix("emoji.\(slot).") }) {
            result.issues += 1
            continue
          }
          if confirming.contains(slot) || previous.items[slot]?.mapping == nil {
            result.index.items.removeValue(forKey: slot)
            result.changed.insert(slot)
          } else {
            result.pendingAbsences.insert(slot)
          }
        }
      }
    }
    guard try Self.markerData(folder) == bytesOnDisk else {
      throw SwapError.message("The library changed. Refresh and retry.")
    }
    return result
  }

  var writable: Bool { fm.isWritableFile(atPath: folder.path) }
  func checkEditor() throws {
    guard try Self.identify(folder) == id else {
      throw SwapError.message("Library folder changed.")
    }
    guard writable else {
      throw SwapError.message(
        "The publisher needs write access to the approved library.")
    }
  }

  func prepareRecord(_ m: Mapping, number: Int, copying: SharedRevision? = nil) throws
    -> SharedRecord
  {
    guard known.contains(m.id), m.valid, (1...999_999_999).contains(number) else {
      throw SwapError.message("Choose a valid emoji and name.")
    }
    let slot = m.id
    let image: Data
    var motion: Data?
    if let old = copying?.mapping, old.asset == m.asset, old.animate == m.animate,
      old.motion == m.motion
    {
      image = try old.read()
      if old.motion != nil { motion = try old.read(fullQuality: true) }
    } else {
      let art = try Artwork(m.read(fullQuality: true))
      let base = try art.portablePNG(animate: m.animate)
      image = base
      if m.animate && art.count > 72 {
        // Both tracks are freshly rendered PNGs with metadata
        // stripped. Never publish original files or local paths.
        for edge in [96, 80, 64] {
          if let movie = try? art.portablePNG(animate: true, edge: edge, frameLimit: 300),
            movie.count + base.count <= 8_900_000
          {
            motion = movie
            break
          }
        }
        guard motion != nil else {
          throw SwapError.message(
            "This animation is too large to share at full speed. Try a shorter loop.")
        }
      }
    }
    return SharedRecord(
      schema: Self.schema, library: id, slot: slot, revision: number,
      kind: .artwork, alias: m.label, animate: m.animate,
      png: image, motionPNG: motion)
  }
  func encodeRecord(_ doc: SharedRecord) throws -> (SharedFilename, Data, SharedRevision) {
    let slot = doc.slot
    let number = doc.revision
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let payload = try encoder.encode(doc)
    guard payload.count <= Self.maxRecord else {
      throw SwapError.message("The animation is too large to share.")
    }
    let name = SharedFilename(slot: slot, number: number, hash: digest(payload))
    let result = try validate(payload, name: name)
    return (name, payload, result)
  }
  func storeRecord(_ name: SharedFilename, _ payload: Data) throws {
    if let data = try? Self.read(
      folder.appendingPathComponent(name.filename), limit: Self.maxRecord), data == payload
    {
      return
    }
    let dest = folder.appendingPathComponent(name.filename)
    let temp = folder.appendingPathComponent(".emoteswap-" + UUID().uuidString + ".tmp")
    try payload.write(to: temp, options: .withoutOverwriting)
    defer { if fm.fileExists(atPath: temp.path) { try? fm.removeItem(at: temp) } }
    try fm.moveItem(at: temp, to: dest)
    guard try Self.read(dest, limit: Self.maxRecord) == payload else {
      throw SwapError.message("The new item could not be verified. Check OneDrive.")
    }
  }
  // Used only by the upgrade tests to build and mutate old-format fixtures.
  #if EMOTESWAP_TEST
    private func checkHead(_ slot: String, _ expected: SharedRevision?) throws {
      let head = try snapshot().0[slot]
      guard expected?.number == head?.number && expected?.hash == head?.hash else {
        throw SwapError.message("Someone changed this slot. Refresh and check it before editing.")
      }
    }

    // Delete only verified files of the requested slot. Remove older versions
    // first so an interrupted cleanup never promotes old art to current.
    private func deleteSlot(_ slot: String, expected: SharedRevision) throws {
      try checkEditor()
      try checkHead(slot, expected)
      let names = try fm.contentsOfDirectory(atPath: folder.path)
      let matches = names.compactMap(SharedFilename.init).filter { $0.slot == slot }
      let stale = SwapError.message("Delete stopped. Check the synced folder and retry.")
      guard !matches.isEmpty, matches.count <= 2000,
        matches.contains(where: { $0.hash == expected.hash })
      else { throw stale }
      let ordered =
        matches.filter { $0.hash != expected.hash } + matches.filter { $0.hash == expected.hash }
      func checkFile(_ item: SharedFilename) throws {
        let url = folder.appendingPathComponent(item.filename)
        let data = try Self.read(url, limit: Self.maxRecord)
        guard digest(data) == item.hash,
          let doc = try? JSONDecoder().decode(SharedRecord.self, from: data),
          doc.library == id, doc.schema == Self.schema, doc.revision == item.number,
          doc.slot == slot
        else { throw stale }
      }
      for item in ordered { try checkFile(item) }
      for item in ordered {
        try checkHead(slot, expected)
        try checkFile(item)
        try fm.removeItem(at: folder.appendingPathComponent(item.filename))
      }
      try checkHead(slot, nil)
    }
    // A user action creates exactly one item. The digest doubles as a stable
    // tie breaker if two offline authors independently pick the same slot.
    @discardableResult
    func publish(
      _ mapping: Mapping?, slot: String, expected: SharedRevision?, copying: SharedRevision? = nil
    ) throws -> SharedRevision? {
      try checkEditor()
      guard Mapping.usable(slot), known.contains(slot), mapping?.id == slot || mapping == nil,
        mapping?.valid ?? true
      else { throw SwapError.message("Choose a recognized standard emoji.") }
      if mapping == nil {
        guard let expected else { throw SwapError.message("This emoji has already been deleted.") }
        try deleteSlot(slot, expected: expected)
        return nil
      }
      let number = (expected?.number ?? 0) + 1
      guard number < 1_000_000_000 else {
        throw SwapError.message("The library revision is too large.")
      }
      let doc = try prepareRecord(mapping!, number: number, copying: copying ?? expected)
      let (name, payload, result) = try encodeRecord(doc)
      let (latest, _) = try snapshot()
      guard expected?.number == latest[slot]?.number && expected?.hash == latest[slot]?.hash else {
        throw SwapError.message(
          "Another edit for \(slot) arrived. Refresh and review it before publishing.")
      }
      try storeRecord(name, payload)
      return result
    }
  #endif
}
