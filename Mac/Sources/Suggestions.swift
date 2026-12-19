import CryptoKit
import Foundation

// Every submission gets a separate file. Its UUID prevents identical submissions
// from overwriting one another. Only the publisher can put it into a release.
enum RequestedEdit {
  case artwork(Mapping)
  case rename(String, String)
  case remove(String)
  case move(String, String)
}
struct SuggestionFile: Hashable, Identifiable {
  let request: UUID
  let hash: String
  var id: String { "suggestion.\(request.uuidString).\(hash).json" }
  init(request: UUID, data: Data) {
    self.request = request
    hash = digest(data)
  }
  init?(_ name: String) {
    let p = name.split(separator: ".", omittingEmptySubsequences: false)
    guard p.count == 4, p[0] == "suggestion", p[3] == "json",
      let uuid = UUID(uuidString: String(p[1])),
      p[2].count == 64, p[2].allSatisfy(\.isHexDigit)
    else { return nil }
    request = uuid
    hash = String(p[2])
    guard id == name else { return nil }
  }
}
struct Suggestion: Codable {
  enum Kind: String, Codable { case artwork, rename, remove, move }
  let schema: Int
  let id: UUID
  let library: UUID
  let publisher: Data
  let kind: Kind
  let slot: String
  let before: String?
  var destination: String? = nil
  var otherBefore: String? = nil
  var alias: String? = nil
  var image: SharedRecord? = nil

  var title: String {
    switch kind {
    case .artwork: return (before == nil ? "Add " : "Replace with ") + (image?.alias ?? "")
    case .rename: return "Rename to " + (alias ?? "")
    case .remove: return "Delete emoji"
    case .move: return otherBefore == nil ? "Move emoji" : "Swap emoji"
    }
  }
  var subtitle: String {
    if let destination {
      return pickerLabel(slot) + (otherBefore == nil ? " → " : " ↔ ") + pickerLabel(destination)
    }
    return pickerLabel(slot)
  }
  func conflict(in current: ShelfIndex, redirect: String? = nil) -> String? {
    guard current.uuid == library, current.seal?.signer == publisher else {
      return "This suggestion is for a different publisher."
    }
    if let redirect {
      guard kind == .artwork, current.items[redirect] == nil else { return "Choose an empty slot." }
    } else {
      guard current.items[slot]?.hash == before else {
        return "The original slot changed after this was suggested."
      }
      if let destination, current.items[destination]?.hash != otherBefore {
        return "The other slot changed after this was suggested."
      }
    }
    if let name = image?.alias ?? alias,
      current.active.contains(where: { $0.label == name && $0.id != (redirect ?? slot) })
    {
      return "The name “\(name)” is already in use."
    }
    return nil
  }
}
struct ReviewItem: Identifiable {
  let file: SuggestionFile
  let suggestion: Suggestion?
  let picture: Mapping?
  var id: String { file.id }
}

// A second, independently permissioned folder is the only destination for
// proposals. The signed binding contains no artwork or signing secret.
struct InboxBinding: Codable {
  struct Body: Codable {
    let format: String
    let library: UUID
  }
  static let format = "EmoteSwap/suggestions/1"
  static let marker = "EmoteSwap.suggestions.json"
  let body: Data
  let signature: Data
  init(id: UUID, signing key: PublisherKey.Secret) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    body = try encoder.encode(Body(format: Self.format, library: id))
    signature = try key.signature(for: body)
  }
  func matches(_ id: UUID, signer: Data) -> Bool {
    guard signature.count == 64,
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: signer),
      key.isValidSignature(signature, for: body),
      let payload = try? JSONDecoder().decode(Body.self, from: body)
    else { return false }
    return payload.library == id && payload.format == Self.format
  }
}
extension SharedLibrary {
  static func independent(_ first: URL, _ second: URL) throws {
    let a = first.resolvingSymlinksInPath().standardizedFileURL.path.lowercased() + "/"
    let b = second.resolvingSymlinksInPath().standardizedFileURL.path.lowercased() + "/"
    guard !a.hasPrefix(b), !b.hasPrefix(a) else {
      throw SwapError.message(
        "Choose two separate folders. Neither folder can be inside the other.")
    }
  }
  private func checkedDestination() throws -> URL {
    guard let inbox = suggestionsFolder else {
      throw SwapError.message("Use Manage → Connect suggestions to choose the separate folder.")
    }
    try Self.checkDirectory(inbox)
    try Self.independent(folder, inbox)
    guard !fm.fileExists(atPath: inbox.appendingPathComponent(Self.marker).path) else {
      throw SwapError.message("This is an approved library. Pick the separate suggestions folder.")
    }
    return inbox
  }
  func inboxURL(_ index: ShelfIndex, writing: Bool = false) throws -> URL {
    let inbox = try checkedDestination()
    let file = inbox.appendingPathComponent(InboxBinding.marker)
    guard index.uuid == id, let seal = index.seal,
      let data = try? Self.read(file, limit: 4096),
      let link = try? JSONDecoder().decode(InboxBinding.self, from: data),
      link.matches(id, signer: seal.signer)
    else {
      throw SwapError.message(
        "The suggestions folder does not match this library. Check OneDrive and reconnect it.")
    }
    guard !writing || fm.isWritableFile(atPath: inbox.path) else {
      throw SwapError.message("Can edit is required only on the suggestions folder.")
    }
    return inbox
  }
  func createInbox(_ index: ShelfIndex) throws {
    try requireCurrent(index)
    guard PublisherKey.matches(id, index.seal) else {
      throw SwapError.message("Only the publishing Mac can set up the suggestions folder.")
    }
    let inbox = try checkedDestination()
    let file = inbox.appendingPathComponent(InboxBinding.marker)
    if fm.fileExists(atPath: file.path) {
      _ = try inboxURL(index, writing: true)
      return
    }
    let names = try fm.contentsOfDirectory(atPath: inbox.path)
    guard
      names.allSatisfy({
        [".DS_Store", "desktop.ini", ".localized"].contains($0) || SuggestionFile($0) != nil
      })
    else {
      throw SwapError.message(
        "Choose an empty suggestions folder. Leave the approved library where it is.")
    }
    let link = try InboxBinding(id: id, signing: PublisherKey.load(id))
    try JSONEncoder().encode(link).write(to: file, options: .withoutOverwriting)
    _ = try inboxURL(index, writing: true)
  }
}

extension SharedLibrary {
  static let maxSuggestion = 12_100_000
  func inboxFiles(against index: ShelfIndex) throws -> [SuggestionFile] {
    let inbox = try inboxURL(index)
    let names = try fm.contentsOfDirectory(atPath: inbox.path)
    guard names.count <= 40_000 else {
      throw SwapError.message("The shared folder has too many files.")
    }
    return names.compactMap { SuggestionFile($0) }.sorted { $0.id < $1.id }
  }
  func draft(_ requested: RequestedEdit, against index: ShelfIndex) throws -> Suggestion {
    guard let seal = index.seal, index.uuid == id else {
      throw SwapError.message("Wait for the owner to enable approvals.")
    }
    func make(_ kind: Suggestion.Kind, _ slot: String) throws -> Suggestion {
      guard known.contains(slot), Mapping.usable(slot) else {
        throw SwapError.message("Unknown emoji.")
      }
      return Suggestion(
        schema: 1, id: UUID(), library: id, publisher: seal.signer, kind: kind, slot: slot,
        before: index.items[slot]?.hash)
    }
    var doc: Suggestion
    switch requested {
    case .artwork(let map):
      doc = try make(.artwork, map.id)
      doc.image = try prepareRecord(map, number: 1, copying: index.items[map.id])
    case .rename(let slot, let alias):
      doc = try make(.rename, slot)
      doc.alias = alias
    case .remove(let slot): doc = try make(.remove, slot)
    case .move(let slot, let target):
      doc = try make(.move, slot)
      doc.destination = target
      doc.otherBefore = index.items[target]?.hash
    }
    _ = try check(doc, against: index)
    if let reason = doc.conflict(in: index) { throw SwapError.message(reason) }
    return doc
  }

  private func check(_ item: Suggestion, against index: ShelfIndex) throws -> Mapping? {
    let invalid = SwapError.message("This suggestion is incomplete or invalid.")
    func valid(_ hash: String?) -> Bool {
      guard let hash else { return true }
      return hash.utf8.count == 64 && hash.allSatisfy(\.isHexDigit)
    }
    guard item.schema == 1, item.library == id, index.uuid == id,
      item.publisher == index.seal?.signer,
      known.contains(item.slot), Mapping.usable(item.slot), valid(item.before),
      valid(item.otherBefore),
      item.kind == .move || (item.destination == nil && item.otherBefore == nil),
      item.kind == .artwork || (item.before != nil && item.image == nil),
      item.kind == .rename || item.alias == nil
    else { throw invalid }
    switch item.kind {
    case .artwork:
      guard let doc = item.image, doc.kind == .artwork, doc.library == id, doc.slot == item.slot,
        doc.revision == 1, doc.schema == Self.schema
      else { throw invalid }
      return try encodeRecord(doc).2.mapping
    case .rename:
      guard let name = item.alias, Mapping.usable(name) else { throw invalid }
    case .move:
      guard let target = item.destination, target != item.slot, known.contains(target),
        Mapping.usable(target)
      else { throw invalid }
    case .remove: break
    }
    return nil
  }

  func submit(_ edit: RequestedEdit, against index: ShelfIndex) throws -> SuggestionFile {
    let inbox = try inboxURL(index, writing: true)
    try requireCurrent(index)
    let doc = try draft(edit, against: index)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
    let bytes = try encoder.encode(doc)
    guard bytes.count <= Self.maxSuggestion else {
      throw SwapError.message("Try a smaller image for this suggestion.")
    }
    let name = SuggestionFile(request: doc.id, data: bytes)
    let destination = inbox.appendingPathComponent(name.id)
    let temp = inbox.appendingPathComponent(".suggest-\(UUID().uuidString).tmp")
    try bytes.write(to: temp, options: .withoutOverwriting)
    defer { if fm.fileExists(atPath: temp.path) { try? fm.removeItem(at: temp) } }
    try requireCurrent(index)
    _ = try inboxURL(index, writing: true)
    try fm.moveItem(at: temp, to: destination)
    guard try Self.read(destination, limit: Self.maxSuggestion) == bytes else {
      throw SwapError.message("Could not verify the submission. Check OneDrive.")
    }
    return name
  }
  func review(_ file: SuggestionFile, against index: ShelfIndex) throws -> ReviewItem {
    let bytes = try Self.read(
      inboxURL(index).appendingPathComponent(file.id), limit: Self.maxSuggestion)
    guard digest(bytes) == file.hash else {
      throw SwapError.message("The suggested file changed. Check OneDrive.")
    }
    let doc = try JSONDecoder().decode(Suggestion.self, from: bytes)
    guard file.request == doc.id else { throw SwapError.message("Suggestion identifier mismatch.") }
    let picture = try check(doc, against: index)
    return ReviewItem(file: file, suggestion: doc, picture: picture)
  }

  private func discard(_ file: SuggestionFile, from index: ShelfIndex) throws {
    guard PublisherKey.matches(id, index.seal) else {
      throw SwapError.message("Only the publisher can dismiss suggestions.")
    }
    let inbox = try inboxURL(index, writing: true)
    try requireCurrent(index)
    // Do not remove a changed file, a non-library file or a link.
    let path = inbox.appendingPathComponent(file.id)
    let bytes = try Self.read(path, limit: Self.maxSuggestion)
    guard file.hash == digest(bytes),
      let doc = try? JSONDecoder().decode(Suggestion.self, from: bytes),
      doc.id == file.request, doc.library == id, doc.publisher == index.seal?.signer
    else {
      throw SwapError.message("This file cannot be verified. Check the shared folder.")
    }
    try fm.removeItem(at: path)
  }
  func decline(_ file: SuggestionFile, against index: ShelfIndex) throws {
    try discard(file, from: index)
  }

  func approve(_ file: SuggestionFile, against index: ShelfIndex, redirect: String? = nil) throws
    -> PublicationResult
  {
    try requireCurrent(index)
    _ = try inboxURL(index, writing: true)
    guard PublisherKey.matches(id, index.seal),
      let request = try review(file, against: index).suggestion
    else {
      throw SwapError.message("Only the publisher can approve this suggestion.")
    }
    var result = try publishRequest(request, against: index, redirect: redirect)
    do { try discard(file, from: result.index) } catch { result.needsCleanup = true }
    return result
  }
  func publish(_ edit: RequestedEdit, against index: ShelfIndex) throws -> PublicationResult {
    try requireCurrent(index)
    return try publishRequest(draft(edit, against: index), against: index)
  }
  private func publishRequest(_ doc: Suggestion, against index: ShelfIndex, redirect: String? = nil)
    throws -> PublicationResult
  {
    guard PublisherKey.matches(id, index.seal), let seal = index.seal else {
      throw SwapError.message("Only the publishing Mac can change this library.")
    }
    if let conflict = doc.conflict(in: index, redirect: redirect) {
      throw SwapError.message(conflict)
    }
    let error = SwapError.message("Review the current emoji assignments and try again.")
    let source = doc.slot
    var records = [String: SharedRecord]()
    var deleting = Set<String>()
    func number(_ slot: String) -> Int { max(index.items[slot]?.number ?? 0, seal.generation) + 1 }
    func copy(_ old: SharedRevision, to slot: String, with label: String? = nil) throws {
      guard let original = old.mapping else { throw error }
      let map = Mapping(
        id: slot, alias: label ?? original.alias, asset: original.asset, animate: original.animate,
        motion: original.motion)
      records[slot] = try prepareRecord(map, number: number(slot), copying: old)
    }
    switch doc.kind {
    case .artwork:
      let slot = redirect ?? source
      guard let image = doc.image, known.contains(slot), Mapping.usable(slot) else { throw error }
      records[slot] = SharedRecord(
        schema: Self.schema, library: id, slot: slot, revision: number(slot), kind: .artwork,
        alias: image.alias, animate: image.animate, png: image.png, motionPNG: image.motionPNG)
    case .rename:
      guard let old = index.items[source], let name = doc.alias else { throw error }
      try copy(old, to: source, with: name)
    case .remove:
      guard index.items[source] != nil else { throw error }
      deleting.insert(source)
    case .move:
      guard let old = index.items[source], let target = doc.destination, target != source else {
        throw error
      }
      try copy(old, to: target)
      if let other = index.items[target] {
        try copy(other, to: source)
      } else {
        deleting.insert(source)
      }
    }
    return try commit(expected: index, changes: records, deleting: deleting)
  }
}
