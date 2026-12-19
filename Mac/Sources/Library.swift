import AppKit
import Foundation

let fm = FileManager.default
#if EMOTESWAP_TEST
  let home = isolatedTestRoot.appendingPathComponent("Samples")
#else
  let home = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent(
      "EmoteSwap", isDirectory: true)
#endif
let localImages = home.appendingPathComponent("Pictures", isDirectory: true)
let mappingFile = home.appendingPathComponent("pack.json")
let archive = home.appendingPathComponent("Originals", isDirectory: true)
#if EMOTESWAP_TEST
  var mockOpen = false
  func teamsRunning() -> Bool { mockOpen }
#else
  func teamsRunning() -> Bool {
    ["com.microsoft.teams2", "com.microsoft.teams2.helper"].contains {
      !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
    }
  }
#endif
struct Mapping: Codable, Identifiable, Hashable {
  let id: String
  var alias: String
  let asset: String
  var animate: Bool
  // Optional high-frame-rate source for long shared animations. The 160px
  // 2.0 fallback remains separate, including when a user changes an alias.
  var motion: String? = nil
  var file: URL { localImages.appendingPathComponent(asset) }
  var available: Bool {
    fm.fileExists(atPath: file.path)
      && (motion.map { fm.fileExists(atPath: localImages.appendingPathComponent($0).path) } ?? true)
  }
  var label: String { alias.isEmpty ? id : alias }
  var glyph: String? { characters[id] }
  static func usable(_ name: String) -> Bool {
    name.range(of: "^[a-z0-9][a-z0-9_-]{0,69}\\z", options: .regularExpression) != nil
  }
  var valid: Bool {
    Self.usable(id) && asset.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
      && Self.usable(alias)
      && (motion.map { $0.range(of: "^[0-9a-f]{64}\\z", options: .regularExpression) != nil }
        ?? true)
  }
  func read(fullQuality: Bool = false) throws -> Data {
    guard valid else { throw SwapError.message("Invalid pack entry.") }
    let hash = fullQuality && animate ? (motion ?? asset) : asset
    let bytes = try Data(contentsOf: localImages.appendingPathComponent(hash))
    guard digest(bytes) == hash else {
      throw SwapError.message("Import the missing original image for " + id + ".")
    }
    return bytes
  }
  static func store(_ name: String, _ nickname: String, _ bytes: Data, _ animate: Bool = true)
    throws
    -> Mapping
  {
    let alias = String(
      nickname.lowercased().replacingOccurrences(
        of: "[^a-z0-9_-]+", with: "-", options: .regularExpression
      ).trimmingCharacters(in: CharacterSet(charactersIn: "-_")).prefix(64))
    let map = Mapping(
      id: name, alias: alias.isEmpty ? name : alias, asset: digest(bytes), animate: animate)
    guard map.valid else { throw SwapError.message("Invalid emoji name.") }
    let art = try Artwork(bytes)
    _ = try art.raster(48, 0)
    try fm.createDirectory(at: localImages, withIntermediateDirectories: true)
    try bytes.write(to: map.file, options: .atomic)
    return map
  }
}
struct SlotInfo: Decodable {
  let version: String?
  let character: String
  let frames: Int
  let shared: Bool
  let title: String
  // Teams lists two characters in more than one category. Keep both positions.
  let positions: [String: Int]
  var order: Int { positions.values.min() ?? Int.max }
}
// A small hand-picked set with distinct characters. No chat history is
// inspected to make these suggestions.
let suggestions = [
  "plunger", "mousetrap", "ladder", "dodo", "boomerang", "bison", "toothbrush", "beaver", "bucket",
  "cricket",
  "sewingneedle", "worm", "knot", "snail",
]
let catalogue: [String: SlotInfo] = {
  guard let url = Bundle.main.url(forResource: "Slots", withExtension: "json"),
    let data = try? Data(contentsOf: url),
    let result = try? JSONDecoder().decode([String: SlotInfo].self, from: data)
  else { return [:] }
  return result
}()
let characters = catalogue.mapValues { $0.character }
let teamsOrder = catalogue.keys.sorted { catalogue[$0]!.order < catalogue[$1]!.order }
let emojiGroups = Set(catalogue.values.flatMap { $0.positions.keys }).sorted { a, b in
  let left = catalogue.values.compactMap { $0.positions[a] }.min() ?? Int.max
  let right = catalogue.values.compactMap { $0.positions[b] }.min() ?? Int.max
  return left < right
}
let namesInGroup = Dictionary(
  uniqueKeysWithValues: emojiGroups.map { group in
    let names = teamsOrder.filter { catalogue[$0]?.positions[group] != nil }
    return (
      group, names.sorted { catalogue[$0]!.positions[group]! < catalogue[$1]!.positions[group]! }
    )
  })
func slotTitle(_ name: String) -> String { catalogue[name]?.title ?? name }
func pickerLabel(_ name: String) -> String {
  (characters[name].map { $0 + " " } ?? "") + slotTitle(name)
}
func inPickerOrder(_ maps: [Mapping]) -> [Mapping] {
  maps.sorted {
    (catalogue[$0.id]?.order ?? Int.max, $0.id) < (catalogue[$1.id]?.order ?? Int.max, $1.id)
  }
}
struct SharePack: Codable {
  struct Piece: Codable { let slot: String, nickname: String, image: Data, animate: Bool }
  let version: Int
  let images: [Piece]
  func unpack() throws -> [Mapping] {
    guard version == 1, images.count <= 40, !images.isEmpty,
      Set(images.map { $0.slot }).count == images.count,
      images.reduce(0, { $0 + $1.image.count }) <= 30_000_000,
      images.allSatisfy({ Mapping.usable($0.slot) && $0.nickname.utf8.count <= 140 })
    else { throw SwapError.message("Invalid pack or more than 40 emoji or 30 MB.") }
    return try images.map { try Mapping.store($0.slot, $0.nickname, $0.image, $0.animate) }
  }
}
func makeSharePack(_ maps: [Mapping]) throws -> Data {
  guard !maps.isEmpty, maps.count <= 40, Set(maps.map { $0.id }).count == maps.count else {
    throw SwapError.message("A pack needs 1–40 different slots.")
  }
  var pieces = [SharePack.Piece]()
  var size = 0
  for m in maps {
    let image = try Artwork(m.read()).portablePNG(animate: m.animate)
    size += image.count
    guard size <= 30_000_000 else {
      throw SwapError.message("Please keep shared packs below 30 MB.")
    }
    pieces.append(.init(slot: m.id, nickname: m.label, image: image, animate: m.animate))
  }
  return try JSONEncoder().encode(SharePack(version: 1, images: pieces))
}
// Exact local evidence of what was rendered. Ignore alias-only changes and
// match both quality preferences and the current renderer revision.
struct RenderStamp: Codable, Equatable {
  let asset: String
  let motion: String?
  let animate: Bool
  let fullQuality: Bool
  let version: Int
  let moving: Bool
  let compact: Bool

  init(_ map: Mapping, fullQuality: Bool, moving: Bool, compact: Bool) {
    self.asset = map.asset
    self.motion = map.motion
    self.animate = map.animate
    self.fullQuality = fullQuality
    self.version = 2
    self.moving = moving
    self.compact = compact
  }

  func matches(_ map: Mapping, fullQuality: Bool) -> Bool {
    self == RenderStamp(map, fullQuality: fullQuality, moving: moving, compact: compact)
  }
}

struct Receipt: Codable {
  let name: String, original: String
  // Absent on pre-2.0 and personal changes. Automatic deletion may
  // restore only an image whose exact receipt belongs to this library.
  let library: UUID?
  // Missing sizes have no original file. Only a matching receipt for bytes
  // made by this helper may return such a slot to the absent state.
  var prepared: Bool? = nil
  var stamp: RenderStamp? = nil
}
struct Ledger {
  let dir: URL
  var file: URL { dir.appendingPathComponent("receipts.json") }
  var records = [String: Receipt]()
  init(_ dir: URL = archive) throws {
    self.dir = dir
    if fm.fileExists(atPath: file.path) {
      records = try JSONDecoder().decode([String: Receipt].self, from: Data(contentsOf: file))
    }
  }
  func key(_ e: Entry, _ png: Data) -> String { e.keyHash + "_" + digest(png) }
  func wasAdded(_ e: Entry) -> Bool {
    guard let r = records[key(e, e.payload)] else { return false }
    return r.name == e.slot.name && r.prepared == true && r.original.isEmpty
  }
  mutating func recordAdded(_ e: Entry, library: UUID?, stamp: RenderStamp? = nil) throws {
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    records[key(e, e.payload)] = Receipt(
      name: e.slot.name, original: "", library: library, prepared: true, stamp: stamp)
    try JSONEncoder().encode(records).write(to: file, options: .atomic)
  }
  func original(_ e: Entry) throws -> Data? {
    guard let r = records[key(e, e.payload)] else { return nil }
    if wasAdded(e) { return nil }
    guard r.name == e.slot.name,
      r.original.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
    else { throw SwapError.message("Invalid restore record.") }
    let pic = try Data(
      contentsOf: dir.appendingPathComponent(r.original + "." + e.storage.rawValue))
    guard digest(pic) == r.original, let decoded = e.storage.decode(pic), Shape(decoded) == e.shape,
      pic.count == e.range.count || e.pngLengths != nil
    else {
      throw SwapError.message("Backup verification failed.")
    }
    return pic
  }
  mutating func record(_ e: Entry, _ bytes: Data, library: UUID? = nil, stamp: RenderStamp? = nil) throws {
    if wasAdded(e) {
      try recordAdded(Entry(e.replacingPayload(bytes)), library: library, stamp: stamp)
      return
    }
    let pic = try original(e) ?? e.payload
    let sha = digest(pic)
    let url = dir.appendingPathComponent(sha + "." + e.storage.rawValue)
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    if !fm.fileExists(atPath: url.path) { try pic.write(to: url, options: .withoutOverwriting) }
    guard try Data(contentsOf: url) == pic else {
      throw SwapError.message("Could not verify the backup.")
    }
    if bytes != pic {
      records[key(e, bytes)] = Receipt(name: e.slot.name, original: sha, library: library, stamp: stamp)
      try JSONEncoder().encode(records).write(to: file, options: .atomic)
    }
  }
}
struct Outcome {
  var changed = 0, identical = 0, missing = [String](), skipped = [String](), details = [String](),
    animated = 0
  var full = 0, compact = 0, prepared = 0
  var rebuilt = Set<String>()
  var refreshedReceipts = false
  var summary: String {
    var lines = ["\(changed) files updated · \(identical) unchanged · \(skipped.count) skipped"]
    if full + compact > 0 { lines.append("\(full) full color · \(compact) compact") }
    if prepared > rebuilt.count { lines.append("\(prepared - rebuilt.count) missing image sizes prepared in advance") }
    if !rebuilt.isEmpty { lines.append("\(rebuilt.count) prepared images repaired") }
    if animated > 0 { lines.append("\(animated) animated files") }
    if !missing.isEmpty {
      lines.append("No cached size yet for " + missing.joined(separator: ", "))
    }
    return (lines + details + skipped).joined(separator: "\n")
  }
}
func verifiedRead(_ c: Candidate, checkScan: Bool = false, expectedLength: Int? = nil) throws
  -> Entry
{
  let fd = open(c.file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
  guard fd >= 0 else { throw SwapError.message("The file is no longer available.") }
  defer { close(fd) }
  var info = stat()
  guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
    info.st_uid == getuid(),
    info.st_size <= 10_000_000, info.st_size > 112
  else { throw SwapError.message("Unexpected cache file.") }
  let size = Int(info.st_size)
  var d = Data(count: size)
  guard d.withUnsafeMutableBytes({ Darwin.read(fd, $0.baseAddress, size) }) == size else {
    throw SwapError.message("Could not read the file.")
  }
  let e = try Entry(d)
  guard e.keyHash == c.keyHash, e.slot == c.slot, e.shape == c.shape, e.storage == c.storage,
    e.range.count == (expectedLength ?? c.byteCount)
  else {
    throw SwapError.message("Entry changed. Rescan the cache.")
  }
  if checkScan, let crc = c.bodyCRC, crc != e.payload.checksum {
    throw SwapError.message("Content changed since scan. Rescan and try again.")
  }
  return e
}
// Early releases installed the three bundled examples as personal artwork.
// Only upgrade a previously removed demo if the bytes still exactly match
// a bundled sample rendered at the original size. Other personal art is private.
enum OldSamples {
  static let files = ["plunger": "cheers.png", "mousetrap": "chill.png", "ladder": "wow.gif"]
  static func matches(_ entry: Entry, original: Data) -> Bool {
    guard let filename = files[entry.slot.name],
      let root = Bundle.main.resourceURL,
      let data = try? Data(contentsOf: root.appendingPathComponent(filename)),
      let art = try? Artwork(data)
    else { return false }
    let layout = entry.shape
    let coding = entry.storage
    if let result = try? art.encode(
      for: layout, budget: coding.imageBudget(for: original.count), animate: true),
      let exact = try? coding.wrapPNG(result.png, length: original.count), exact == entry.payload
    {
      return true
    }
    if let result = try? art.fullColor(for: layout, animate: true),
      let exact = try? coding.wrapPNG(result.png),
      exact == entry.payload
    {
      return true
    }
    return false
  }
}
func change(
  folder: URL, slots: [Candidate], maps: [Mapping], restore: Bool, shared: ShelfIndex? = nil,
  restoreOwner: UUID? = nil, removedSamples: Set<String> = [], fullQuality: Bool = true,
  prepareSizes: Bool = true,
  progress: @escaping (Int, Int) -> Void
) throws -> Outcome {
  let folder = try Cache.validateFolder(folder)
  guard !teamsRunning() else { throw SwapError.message("Quit Teams with ⌘Q first.") }
  var journal = try Ledger()
  let chosen = Dictionary(uniqueKeysWithValues: maps.map { ($0.id, $0) })
  let keyset = Set(journal.records.keys.map { String($0.prefix(64)) })
  let targets = slots.filter { restore ? keyset.contains($0.keyHash) : chosen[$0.slot.name] != nil }
  var result = Outcome()
  if !restore {
    result.missing = Array(Set(chosen.keys).subtracting(targets.map { $0.slot.name })).sorted()
  }
  let preparing = !restore && fullQuality && prepareSizes
  if preparing {
    try EmojiSizes.fill(
      folder: folder, slots: slots, choices: chosen, shared: shared, journal: &journal,
      result: &result) { i, n in progress(i, max(1, n) * 2) }
  }
  var memo = [String: Rendered]()
  var memoBytes = 0
  for (i, c) in targets.enumerated() {
    progress(preparing ? targets.count + i : i, targets.count * (preparing ? 2 : 1))
    if result.rebuilt.contains(c.keyHash) { continue }
    guard !teamsRunning() else {
      result.skipped.append("Stopped because Teams reopened. Quit and retry.")
      break
    }
    do {
      guard Cache.entryName(c.file.lastPathComponent),
        c.file.deletingLastPathComponent().standardizedFileURL.path
          == folder.standardizedFileURL.path
      else { throw SwapError.message("Unexpected directory.") }
      let entry = try verifiedRead(c, checkScan: true)
      let new: Data
      var extra = ""
      var stamp: RenderStamp?
      let owner = shared?.items[c.slot.name]?.mapping != nil ? shared?.uuid : nil
      if restore {
        if let restoreOwner,
          journal.records[journal.key(entry, entry.payload)]?.library != restoreOwner
        {
          guard removedSamples.contains(entry.slot.name),
            let prior = journal.records[journal.key(entry, entry.payload)], prior.library == nil,
            let bytes = try journal.original(entry), OldSamples.matches(entry, original: bytes)
          else { continue }
        }
        if journal.wasAdded(entry) {
          guard EmojiSizes.Template(entry, file: c.file) != nil,
            !teamsRunning(), try verifiedRead(c, checkScan: true).blob == entry.blob
          else { throw SwapError.message("Prepared size changed. Leaving it alone.") }
          try fm.removeItem(at: c.file)
          result.changed += 1
          result.details.append(c.description + " · removed prepared copy")
          continue
        }
        guard let original = try journal.original(entry) else {
          result.identical += 1
          continue
        }
        new = original
      } else {
        guard let map = chosen[c.slot.name] else { continue }
        // Compact must return to the original length, even after an
        // earlier full-color install has expanded this entry.
        let base = try journal.original(entry) ?? entry.payload
        if let receipt = journal.records[journal.key(entry, entry.payload)],
          receipt.library == owner, let output = receipt.stamp, output.matches(map, fullQuality: fullQuality)
        {
          result.identical += 1
          if output.moving { result.animated += 1 }
          if output.compact { result.compact += 1 } else { result.full += 1 }
          continue
        }
        let baseSize = base.count
        let budget = entry.storage.imageBudget(for: baseSize)
        let useFull =
          fullQuality && entry.pngLengths?.matchesOriginal(base, storage: entry.storage) == true
          && (entry.pngLengths?.serverChecksum == nil || entry.storage != .brotli)
        let sourceKey = useFull && map.animate ? (map.motion ?? map.asset) : map.asset
        let key = sourceKey + "-\(c.shape.edge)-\(c.shape.frames)-\(map.animate)"
        let token = key + (useFull ? "-full" : "-\(budget)")
        var match = memo[token]
        if match == nil {
          let art = try Artwork(map.read(fullQuality: useFull))
          let full = useFull ? try? art.fullColor(for: c.shape, animate: map.animate) : nil
          if let full {
            match = full
          } else {
            match = try art.encode(for: c.shape, budget: budget, animate: map.animate)
          }
          if memoBytes > 24_000_000 {
            memo.removeAll()
            memoBytes = 0
          }
          if let match {
            memoBytes += match.png.count
            memo[match.palette == 0 ? token : key + "-\(budget)"] = match
          }
        }
        guard let rendered = match else { throw SwapError.message("Rendering failed.") }
        stamp = RenderStamp(map, fullQuality: fullQuality, moving: rendered.steps > 1, compact: rendered.palette != 0)
        if rendered.palette == 0 {
          new = try entry.storage.wrapPNG(rendered.png)
          result.full += 1
          extra = " · full color"
        } else {
          new = try entry.storage.wrapPNG(rendered.png, length: baseSize)
          result.compact += 1
          extra = " · compact \(rendered.palette) colors"
        }
        if rendered.steps > 1 {
          extra += " · \(rendered.steps) frames"
          result.animated += 1
        } else {
          extra += " · still"
        }
      }
      if entry.payload == new {
        // Upgrade legacy receipts, even if the new pixels happen to be identical.
        // Never claim an unmodified original just because it has the same pixels.
        if !restore, let receipt = journal.records[journal.key(entry, new)],
          receipt.library != owner || receipt.stamp != stamp {
          try journal.record(entry, new, library: owner, stamp: stamp)
          result.refreshedReceipts = true
        }
        result.identical += 1
        continue
      }
      let updated = try entry.replacingPayload(new)
      if new.count != entry.range.count {
        guard try Entry(updated).replacingPayload(entry.payload) == entry.blob else {
          throw SwapError.message("Unable to reverse the size change.")
        }
      }
      if !restore {
        try journal.record(entry, new, library: owner, stamp: stamp)
      }
      guard !teamsRunning(), try verifiedRead(c).blob == entry.blob else {
        throw SwapError.message("Teams reopened or the file changed.")
      }
      try updated.write(to: c.file, options: .atomic)
      guard try verifiedRead(c, expectedLength: new.count).blob == updated else {
        throw SwapError.message("Read-back failed. Check Restore.")
      }
      result.changed += 1
      result.details.append(c.description + extra)
    } catch {
      result.skipped.append(
        c.description + " · "
          + ((error as? SwapError)?.localizedDescription
            ?? "Cannot access file. Please reselect Cache."))
    }
  }
  return result
}

// Manual apply includes personal mappings. Background apply supplies an
// empty personal array so a remote edit can never opt in local artwork.
func installPack(
  folder: URL, slots: [Candidate], personal: [Mapping], shared: ShelfIndex?,
  removedSamples: Set<String> = [], fullQuality: Bool = true, prepareSizes: Bool = true,
  progress: @escaping (Int, Int) -> Void
) throws -> Outcome {
  let maps = shared?.merged(with: personal) ?? personal
  var result = try change(
    folder: folder, slots: slots, maps: maps, restore: false, shared: shared,
    fullQuality: fullQuality,
    prepareSizes: prepareSizes) { i, n in progress(i * 9, max(1, n) * 10) }
  if let shared {
    let owned = Set(try Ledger().records.values.filter { $0.library == shared.uuid }.map(\.name))
    let removed = owned.union(removedSamples).subtracting(maps.map(\.id))
    let targets = slots.filter { removed.contains($0.slot.name) }
    if !targets.isEmpty {
      let undo = try change(
        folder: folder, slots: targets, maps: [], restore: true, restoreOwner: shared.uuid,
        removedSamples: removedSamples,
        progress: { i, n in progress(9 * n + i, max(1, n) * 10) })
      result.changed += undo.changed
      result.skipped += undo.skipped
      result.details += undo.details.map { "Restored " + $0 }
    }
  }
  return result
}
