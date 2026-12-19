import Foundation

// These solid colors reproduce a 10 ms first frame followed by nine 30 ms
// frames. Keep the tests independent of the current, user-editable library.
func testGitHubLifecycle() async throws {
  let fixtures = URL(fileURLWithPath: "../Tests/Fixtures", isDirectory: true)
  let loop = try Data(contentsOf: fixtures.appendingPathComponent("loop.webp"))
  let still = try Data(contentsOf: fixtures.appendingPathComponent("solid.webp"))
  let movie = try Artwork(loop)
  let sequence = movie.spriteIndices(frames: 72, steps: 72)
  let cycles = 1 + zip(sequence, sequence.dropFirst()).filter { $0.1 < $0.0 }.count
  precondition(cycles == 11 && Set(sequence).count == 10)
  for size in EmojiSizes.widths {
    let square = try Artwork(movie.fullColor(for: Shape(edge: size, frames: 1), animate: true).png)
    precondition(square.count == 10 && abs(square.duration - 0.280) < 0.001)
    let tiles = try movie.sheet(Shape(edge: size, frames: 72), steps: 72)
    let frameSize = size * size * 4
    for (i, frame) in sequence.enumerated() {
      let expected = try movie.raster(size, frame)
      precondition(tiles[i * frameSize..<(i + 1) * frameSize].elementsEqual(expected))
    }
  }

  let dir = teamsCache.appendingPathComponent("Cache_Data", isDirectory: true)
  try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  var originals = [URL: Data]()
  let stock = try Artwork(Data(contentsOf: URL(fileURLWithPath: "Resources/cheers.png")))
  let artwork = try stock.fullColor(for: Shape(edge: 50, frames: 1), animate: false).png
  for (i, host) in Slot.hosts.enumerated() {
    let raw = publicFixture(name: i == 0 ? "stone" : "plunger", host: host, source: artwork,
      edge: 50, fields: "Vary: Accept-Encoding\0Access-Control-Allow-Origin: *\0", version: "v13")
    let entry = try Entry(raw)
    let key = raw.subdata(in: 24..<entry.range.lowerBound)
    let file = dir.appendingPathComponent(EmojiSizes.Template.fileName(key))
    originals[file] = raw
    try raw.write(to: file)
  }
  let beach = "1f3d6_beachwithumbrella"
  func connect(_ generation: Int, _ slots: [String: String], offline: Bool = false) async throws -> ShelfIndex {
    let rows = slots.keys.sorted().map { id -> [String: Any] in
      let filename = slots[id]!
      return ["slot": id, "alias": "test_" + id, "file": "emojis/" + filename,
              "frames": filename == "loop.webp" ? 10 : 1,
              "sha256": digest(filename == "loop.webp" ? loop : still)]
    }
    let raw = try JSONSerialization.data(withJSONObject: [
      "version": 1, "generation": generation, "emotes": rows], options: .sortedKeys)
    let (index, revision) = try await GitHubLibrary.load(raw, previous: Subscription.load()) { path in
      if offline { throw GitHubLibrary.invalid }
      return path == "emojis/loop.webp" ? loop : still
    }
    try Subscription.store(Subscription(location: nil, github: revision, index: index,
                                        autoApply: true, cache: nil))
    return index
  }
  func install(_ index: ShelfIndex, _ count: Int) throws -> SharedInstall {
    let result = try SharedInstall.perform(folder: dir, library: nil, index: index) { _,_ in }
    precondition(result.inventory.altered.count == count && result.outcome.skipped.isEmpty)
    precondition(result.inventory.isInstalled(index, fullQuality: true, prepareSizes: true))
    return result
  }
  try Subscription.store(nil)
  let initial = try await connect(1, ["stone": "loop.webp"])
  mockOpen = true
  reject { _ = try install(initial, 24) }
  mockOpen = false
  let first = try install(initial, 24)
  precondition(first.inventory.moving.count == 24)
  let stable = try install(initial, 24)
  precondition(stable.outcome.changed == 0)
  let office = stable.inventory.candidates.filter {
    $0.slot.name == "stone" && $0.slot.host == Slot.hosts[1]
  }
  precondition(office.count == 12)
  for entry in office { try fm.removeItem(at: entry.file) }
  let partial = try Cache.scan(folder: dir)
  let visible = partial.candidates.filter { $0.slot.name == "stone" }
  precondition(visible.count == 12 && partial.missingVariants(visible, id: "stone") == 12)
  precondition(!partial.isInstalled(initial, fullQuality: true, prepareSizes: true))
  let repaired = try install(initial, 24)
  precondition(repaired.outcome.changed == 12 && repaired.outcome.prepared == 12)
  do {
    _ = try await connect(2, ["stone": "solid.webp", beach: "loop.webp"], offline: true)
    fatalError("An incomplete download should never commit")
  } catch {}
  let saved = try Subscription.load()
  precondition(saved?.index == initial)
  let changed = try await connect(2, ["stone": "solid.webp", beach: "loop.webp"])
  reject { _ = try install(initial, 24) }
  precondition(!stable.inventory.isInstalled(changed, fullQuality: true, prepareSizes: true))
  let second = try install(changed, 36)
  precondition(second.inventory.moving.count == 12)
  let moved = try await connect(3, [beach: "solid.webp"], offline: true)
  let third = try install(moved, 12)
  precondition(third.inventory.moving.isEmpty)
  let empty = try await connect(4, [:])
  precondition(!third.inventory.isInstalled(empty, fullQuality: true, prepareSizes: true))
  let final = try install(empty, 0)
  precondition(final.outcome.changed == 12)
  let files = try fm.contentsOfDirectory(atPath: dir.path)
  precondition(files.count == originals.count)
  for (url, raw) in originals {
    let bytes = try Data(contentsOf: url)
    precondition(bytes == raw)
  }
  print("GitHub → Teams passed. 280 ms at six sizes, 11 loops in 72 tiles, add, replace, move, remove, stale snapshot, offline and exact restore.")
}
