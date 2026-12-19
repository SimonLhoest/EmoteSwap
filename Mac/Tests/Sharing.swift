import Foundation

// Uses only temporary directories. The two "replicas" are copied by this
// test to model file delivery by OneDrive, including delayed/out-of-order files.
func testSharing() throws {
  let dir = isolatedTestRoot.appendingPathComponent("Cloud")
  let mirror = isolatedTestRoot.appendingPathComponent("Another Mac")
  try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  let id = try SharedLibrary.initialize(dir)
  func expectFailure(_ f: () throws -> Void) {
    do {
      try f()
      fatalError("Expected refusal")
    } catch {}
  }
  expectFailure { _ = try SharedLibrary.initialize(dir) }
  try fm.copyItem(at: dir, to: mirror)
  let known: Set<String> = ["plunger", "ladder", "dodo", "mousetrap", "boomerang"]
  let alice = SharedLibrary(folder: dir, id: id, known: known)
  let bob = SharedLibrary(folder: mirror, id: id, known: known)
  let empty = ShelfIndex(uuid: id)
  let here = URL(fileURLWithPath: fm.currentDirectoryPath)
  let grin = try Data(contentsOf: here.appendingPathComponent("Resources/cheers.png"))
  let clip = try Data(contentsOf: here.appendingPathComponent("Resources/wow.gif"))
  let cool = try Data(contentsOf: here.appendingPathComponent("Resources/chill.png"))
  let local = try Mapping.store("plunger", "private", cool)
  let cheers = try Mapping.store("plunger", "cheers", grin)
  let wow = try Mapping.store("ladder", "wow", clip)
  let chill = try Mapping.store("mousetrap", "chill", cool)
  let privateSlot = try Mapping.store("dodo", "mine", grin)
  func replicate(_ from: URL, _ to: URL) throws {
    for name in try fm.contentsOfDirectory(atPath: from.path) where name.hasPrefix("emoji.") {
      let target = to.appendingPathComponent(name)
      if !fm.fileExists(atPath: target.path) {
        try fm.copyItem(at: from.appendingPathComponent(name), to: target)
      }
    }
  }
  try alice.publish(cheers, slot: cheers.id, expected: nil)
  try bob.publish(wow, slot: wow.id, expected: nil)
  try replicate(dir, mirror)
  try replicate(mirror, dir)
  var a = try alice.refresh(previous: empty).index
  var b = try bob.refresh(previous: empty).index
  precondition(a == b && a.active.count == 2 && a.active.map(\.label) == ["cheers", "wow"])
  let clean = try a.active[1].read()
  let animation = try Artwork(clean)
  precondition(animation.count == 12 && Shape(clean)?.edge == 160)
  let effective = b.merged(with: [local, privateSlot])
  precondition(
    effective.count == 3 && !effective.contains(local) && effective.contains(privateSlot))
  // Publishing two edits to the same slot while offline must converge.
  var first = a.items["plunger"]!.mapping!
  var second = first
  first.alias = "alpha"
  second.alias = "beta"
  try alice.publish(first, slot: first.id, expected: a.items[first.id])
  try bob.publish(second, slot: second.id, expected: b.items[second.id])
  try replicate(dir, mirror)
  try replicate(mirror, dir)
  let c = try alice.refresh(previous: a)
  let d = try bob.refresh(previous: b)
  precondition(c.index == d.index && c.conflicts == ["plunger"] && d.conflicts == c.conflicts)
  expectFailure { try alice.publish(first, slot: first.id, expected: a.items[first.id]) }
  try alice.publish(first, slot: first.id, expected: c.index.items[first.id])
  try replicate(dir, mirror)
  let resolved = try bob.refresh(previous: d.index)
  precondition(
    resolved.conflicts.isEmpty && resolved.index.items["plunger"]?.mapping?.alias == "alpha")
  a = try alice.refresh(previous: c.index).index
  b = resolved.index
  try alice.publish(nil, slot: "plunger", expected: a.items["plunger"])
  let remaining = try fm.contentsOfDirectory(atPath: dir.path)
  precondition(!remaining.contains(where: { $0.hasPrefix("emoji.plunger.") }))
  for name in try fm.contentsOfDirectory(atPath: mirror.path) where name.hasPrefix("emoji.plunger.")
  {
    try fm.removeItem(at: mirror.appendingPathComponent(name))
  }
  let pending = try bob.refresh(previous: b)
  precondition(pending.index == b && pending.pendingAbsences == ["plunger"])
  b = try bob.refresh(previous: b, confirming: pending.pendingAbsences).index
  precondition(b.active.count == 1 && b.retired.isEmpty && b.items["plunger"] == nil)
  // An isolated missing listing can recover before confirmation.
  for name in try fm.contentsOfDirectory(atPath: mirror.path) where name.hasPrefix("emoji.ladder.")
  {
    try fm.removeItem(at: mirror.appendingPathComponent(name))
  }
  let unchanged = try bob.refresh(previous: b)
  precondition(
    unchanged.index == b && unchanged.changed.isEmpty && unchanged.pendingAbsences == ["ladder"])
  try alice.publish(chill, slot: chill.id, expected: nil)
  try replicate(dir, mirror)
  let paths = try fm.contentsOfDirectory(atPath: mirror.path)
  let filename = paths.first { $0.hasPrefix("emoji.mousetrap.") }!
  let test = mirror.appendingPathComponent(filename)
  try Data("[]".utf8).write(to: test)
  let partial = try bob.refresh(previous: b)
  precondition(partial.index == b && partial.issues == 1)
  try fm.removeItem(at: test)
  try fm.createSymbolicLink(at: test, withDestinationURL: dir.appendingPathComponent(filename))
  let links = try bob.refresh(previous: b)
  precondition(links.index == b && links.issues == 1)
  try fm.removeItem(at: test)
  try replicate(dir, mirror)
  let repaired = try bob.refresh(previous: b)
  precondition(
    repaired.issues == 0 && repaired.changed == ["mousetrap"] && repaired.index.active.count == 2)
  precondition(!Mapping.usable("chill\n") && !Mapping.usable("../demo"))
  let restoredLocation = try SavedFolder(mirror, useScope: false).open()
  let recoveredID = try SharedLibrary.identify(restoredLocation.url)
  precondition(recoveredID == id)
  let restoredImage = repaired.index.items["mousetrap"]!.mapping!
  try fm.removeItem(at: restoredImage.file)
  let recovered = try bob.refresh(previous: repaired.index)
  precondition(
    recovered.index == repaired.index && recovered.changed == ["mousetrap"] && recovered.issues == 0
  )
  _ = try restoredImage.read()
  expectFailure { try alice.publish(cheers, slot: "dodo", expected: nil) }
  expectFailure {
    try alice.publish(try Mapping.store("unknown", "unknown", cool), slot: "unknown", expected: nil)
  }
  expectFailure {
    _ = try SharedLibrary(folder: dir, id: UUID(), known: known).refresh(previous: empty)
  }
  let reloaded = try JSONDecoder().decode(
    ShelfIndex.self, from: JSONEncoder().encode(repaired.index))
  try reloaded.validate()
  precondition(reloaded == repaired.index)
  try Data("{}".utf8).write(to: mirror.appendingPathComponent(SharedLibrary.marker))
  expectFailure { _ = try bob.refresh(previous: reloaded) }
  print(
    "Shared library passed. Independent additions, animation, private precedence, simultaneous edits, stale conflicts, confirmed deletion, offline files and repair."
  )
}
func testAutoInstall(cache: URL, testFile: URL, personal: Mapping, original: Data) throws {
  let dir = isolatedTestRoot.appendingPathComponent("Shared changes")
  try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  let id = try SharedLibrary.initialize(dir)
  let library = SharedLibrary(folder: dir, id: id, known: ["plunger", "ladder"])
  let here = URL(fileURLWithPath: fm.currentDirectoryPath)
  let bytes = try Data(contentsOf: here.appendingPathComponent("Resources/chill.png"))
  let replacement = try Mapping.store("plunger", "cool-pipe", bytes)
  let uncached = try Mapping.store("ladder", "other", bytes)
  try library.publish(replacement, slot: "plunger", expected: nil)
  try library.publish(uncached, slot: "ladder", expected: nil)
  let active = try library.refresh(previous: ShelfIndex(uuid: id)).index
  let record = Subscription(
    location: try SavedFolder(dir), index: active, autoApply: true, cache: try SavedFolder(cache))
  try Subscription.store(record)
  let loaded = try Subscription.load()!
  let readFolder = try loaded.location!.open()
  precondition(
    readFolder.url.standardizedFileURL.path == dir.standardizedFileURL.path && loaded.autoApply
      && loaded.index == active)
  mockOpen = true
  reject {
    _ = try SharedInstall.perform(folder: cache, library: library, index: active) { _, _ in }
  }
  let before = try Data(contentsOf: testFile)
  precondition(before == original)
  mockOpen = false
  let install = try SharedInstall.perform(folder: cache, library: library, index: active) { _, _ in
  }
  precondition(
    install.outcome.changed == 1 && install.outcome.missing == ["ladder"]
      && install.inventory.altered.count == 1)
  let repeatInstall = try SharedInstall.perform(folder: cache, library: library, index: active) {
    _, _ in
  }
  precondition(repeatInstall.outcome.identical == 1 && repeatInstall.outcome.changed == 0)
  try library.publish(nil, slot: "plunger", expected: active.items["plunger"])
  let retired = try library.refresh(previous: active, confirming: ["plunger"]).index
  precondition(retired.items["plunger"] == nil)
  let retire = try SharedInstall.perform(folder: cache, library: library, index: retired) { _, _ in
  }
  let restored = try Data(contentsOf: testFile)
  precondition(retire.outcome.changed == 1 && restored == original)
  // Retirement must leave a later personal replacement untouched.
  let manual = try change(
    folder: cache, slots: Cache.scan(folder: cache).candidates, maps: [personal], restore: false
  ) { _, _ in }
  let privateImage = try Data(contentsOf: testFile)
  let back = try SharedInstall.perform(folder: cache, library: library, index: retired) { _, _ in }
  let stillPrivate = try Data(contentsOf: testFile)
  precondition(manual.changed == 1 && back.outcome.changed == 0 && stillPrivate == privateImage)
  _ = try change(
    folder: cache, slots: Cache.scan(folder: cache).candidates, maps: [], restore: true
  ) {
    _, _ in
  }
  try Subscription.store(nil)
  let none = try Subscription.load()
  precondition(none == nil)
  print(
    "Subscription, automatic apply on quit, missing sizes, selective removal and personal ownership passed."
  )
}
