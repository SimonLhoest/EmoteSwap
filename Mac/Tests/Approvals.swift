import CryptoKit
import Foundation

#if EMOTESWAP_TEST
  func testApprovals() throws {
    let dir = isolatedTestRoot.appendingPathComponent("Approved")
    let mirror = isolatedTestRoot.appendingPathComponent("Subscriber")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let id = try SharedLibrary.initialize(dir)
    let slots: Set<String> = [
      "dodo", "ladder", "plunger", "mousetrap", "boomerang", "bison", "worm",
    ]
    let incoming = isolatedTestRoot.appendingPathComponent("Suggestions")
    let outgoing = isolatedTestRoot.appendingPathComponent("Suggestions sync copy")
    try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
    let owner = SharedLibrary(folder: dir, id: id, known: slots, suggestionsFolder: incoming)
    let other = SharedLibrary(folder: mirror, id: id, known: slots, suggestionsFolder: outgoing)
    let source = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Resources")
    let a = try Mapping.store(
      "ladder", "first", Data(contentsOf: source.appendingPathComponent("wow.gif")))
    let b = try Mapping.store(
      "plunger", "second", Data(contentsOf: source.appendingPathComponent("chill.png")))
    let c = try Mapping.store(
      "dodo", "third", Data(contentsOf: source.appendingPathComponent("cheers.png")))
    let d = try Mapping.store(
      "dodo", "fourth", Data(contentsOf: source.appendingPathComponent("chill.png")))
    let initial = ShelfIndex(uuid: id)
    let path = dir.appendingPathComponent(SharedLibrary.marker)
    let original = try Data(contentsOf: path)
    try owner.publish(a, slot: a.id, expected: nil)
    try owner.publish(b, slot: b.id, expected: nil)
    let legacy = try owner.refresh(previous: initial).index
    reject { _ = try owner.enableApprovals(expected: initial) }
    var index = try owner.enableApprovals(expected: legacy)
    precondition(
      index.items == legacy.items && index.seal != nil && PublisherKey.matches(id, index.seal))
    reject { _ = try owner.enableApprovals(expected: legacy) }
    let signed = try Data(contentsOf: path)
    let k = try PublisherKey.load(id)
    precondition(!signed.base64EncodedString().contains(k.rawRepresentation.base64EncodedString()))
    let attrs = try fm.attributesOfItem(atPath: PublisherKey.location(id).path)
    precondition((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    let noInbox = SharedLibrary(folder: dir, id: id, known: slots)
    reject { _ = try noInbox.submit(.artwork(c), against: index) }
    let nested = dir.appendingPathComponent("Nested")
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    for url in [dir, nested, isolatedTestRoot] {
      let invalid = SharedLibrary(folder: dir, id: id, known: slots, suggestionsFolder: url)
      reject { try invalid.createInbox(index) }
    }
    try owner.createInbox(index)
    try owner.createInbox(index)
    let marker = incoming.appendingPathComponent(InboxBinding.marker)
    let binding = try Data(contentsOf: marker)
    let doc = try JSONDecoder().decode(InboxBinding.self, from: binding)
    precondition(doc.matches(id, signer: index.seal!.signer))
    precondition(!doc.matches(UUID(), signer: index.seal!.signer))
    precondition(!doc.matches(id, signer: PublisherKey.Secret().publicKey.rawRepresentation))
    try fm.copyItem(at: incoming, to: outgoing)
    try fm.copyItem(at: dir, to: mirror)
    let same = try other.refresh(previous: initial)
    precondition(same.index == index && same.issues == 0)
    // The test temporarily parks ONLY its disposable key. This simulates
    // a collaborator with a writable folder but no signing key.
    let keyPath = PublisherKey.location(id)
    let parked = isolatedTestRoot.appendingPathComponent("test-key")
    try fm.moveItem(at: keyPath, to: parked)
    reject { _ = try other.publish(.artwork(c), against: index) }
    reject { _ = try other.publish(.remove("ladder"), against: index) }
    reject { _ = try other.publish(.move("ladder", "plunger"), against: index) }
    reject { _ = try other.publish(nil, slot: "plunger", expected: index.items["plunger"]) }
    // A folder editor can add valid artwork without using our UI. Neither
    // a loose GIF nor a fully formatted higher revision is an approval.
    let loose = mirror.appendingPathComponent("cat.gif")
    try a.read().write(to: loose, options: .withoutOverwriting)
    for map in [c, a] {
      let (file, bytes, _) = try other.encodeRecord(other.prepareRecord(map, number: 999))
      try bytes.write(
        to: mirror.appendingPathComponent(file.filename), options: .withoutOverwriting)
    }
    let warm = try other.refresh(previous: index)
    let fresh = try other.refresh(previous: initial)
    let noSubmission = try other.inboxFiles(against: index)
    precondition(warm.index == index && warm.issues == 0 && warm.changed.isEmpty)
    precondition(fresh.index == index && fresh.issues == 0 && noSubmission.isEmpty)
    let victim = index.items[a.id]!
    let victimPath = mirror.appendingPathComponent(
      SharedFilename(slot: a.id, number: victim.number, hash: victim.hash).filename)
    let authorized = try Data(contentsOf: victimPath)
    try b.read().write(to: victimPath, options: .atomic)
    let unchangedCached = try other.refresh(previous: index)
    let refused = try other.refresh(previous: initial)
    precondition(
      unchangedCached.index == index && refused.issues == 1 && refused.index.items.isEmpty)
    try authorized.write(to: victimPath, options: .atomic)
    print(
      "Folder edits checked. Loose GIF and valid extra revisions ignored. Overwritten artwork could not replace an approved image or enter a new install."
    )
    let broken = outgoing.appendingPathComponent(InboxBinding.marker)
    try Data("unverified".utf8).write(to: broken)
    reject { _ = try other.submit(.artwork(c), against: index) }
    let unaffected = try other.refresh(previous: index)
    precondition(unaffected.index == index)
    try binding.write(to: broken)
    reject { try other.createInbox(index) }
    let beforeNames = try fm.contentsOfDirectory(atPath: mirror.path).sorted()
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: mirror.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mirror.path) }
    precondition(!other.writable)
    let one = try other.submit(.artwork(c), against: index)
    let two = try other.submit(.artwork(d), against: index)
    let again = try other.submit(.artwork(d), against: index)
    let rename = try other.submit(.rename("plunger", "new-name"), against: index)
    let remove = try other.submit(.remove("plunger"), against: index)
    let swap = try other.submit(.move("ladder", "plunger"), against: index)
    let afterNames = try fm.contentsOfDirectory(atPath: mirror.path).sorted()
    precondition(
      beforeNames == afterNames && !afterNames.contains(where: { $0.hasPrefix("suggestion.") }))
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mirror.path)
    print(
      "Separate inbox passed. Six requests with read-only approved folder. Nested, missing, unrelated and modified bindings rejected."
    )
    let all = try other.inboxFiles(against: index)
    let sameIndex = try other.refresh(previous: index)
    precondition(Set(all).count == 6 && two != again && sameIndex.index == index)
    reject { _ = try other.approve(one, against: index) }
    reject { try other.decline(one, against: index) }
    for file in all {
      try fm.copyItem(
        at: outgoing.appendingPathComponent(file.id), to: incoming.appendingPathComponent(file.id))
    }
    try fm.moveItem(at: parked, to: keyPath)
    let reviewed = try owner.review(one, against: index)
    precondition(reviewed.picture?.alias == "third")
    let before = index
    index = try owner.approve(one, against: index).index
    precondition(index.active.count == 3)
    let collisions = try owner.inboxFiles(against: index)
    precondition(collisions.contains(two) && !collisions.contains(one) && collisions.count == 5)
    reject { _ = try owner.approve(two, against: index) }
    reject { _ = try owner.approve(two, against: index, redirect: "ladder") }
    // A pending rename of a disjoint slot survives a new release. Stale
    // deletion and a swap targeting that slot must both require new review.
    index = try owner.approve(rename, against: index).index
    precondition(index.items["plunger"]?.mapping?.alias == "new-name")
    reject { _ = try owner.approve(remove, against: index) }
    reject { _ = try owner.approve(swap, against: index) }
    reject { _ = try owner.approve(swap, against: before) }
    index = try owner.approve(two, against: index, redirect: "boomerang").index
    precondition(
      index.items["dodo"]?.mapping?.alias == "third"
        && index.items["boomerang"]?.mapping?.alias == "fourth")
    reject { _ = try owner.approve(again, against: index, redirect: "worm") }
    let prev = index
    for f in [again, remove, swap] { try owner.decline(f, against: index) }
    let inbox = try owner.inboxFiles(against: index)
    precondition(inbox.isEmpty)
    func transfer(_ name: String) throws {
      let bytes = try Data(contentsOf: dir.appendingPathComponent(name))
      try bytes.write(to: mirror.appendingPathComponent(name), options: .atomic)
    }
    func name(_ slot: String, _ state: ShelfIndex) -> String {
      let entry = state.items[slot]!
      return SharedFilename(slot: slot, number: entry.number, hash: entry.hash).filename
    }
    for slot in prev.items.keys { try transfer(name(slot, prev)) }
    try transfer(SharedLibrary.marker)
    let ready = try other.refresh(previous: same.index)
    precondition(ready.index == prev)
    let switchFile = try owner.submit(.move("ladder", "plunger"), against: index)
    index = try owner.approve(switchFile, against: index).index
    precondition(
      index.items["ladder"]?.mapping?.alias == "new-name"
        && index.items["plunger"]?.mapping?.asset == prev.items["ladder"]?.mapping?.asset)
    // The two records may arrive before or after their common signature.
    try transfer(name("plunger", index))
    let early = try other.refresh(previous: prev)
    precondition(early.index == prev)
    try transfer(SharedLibrary.marker)
    let half = try other.refresh(previous: prev)
    precondition(half.index == prev && half.issues == 1 && half.changed.isEmpty)
    try transfer(name("ladder", index))
    let complete = try other.refresh(previous: prev)
    precondition(
      complete.index == index && complete.issues == 0 && complete.changed == ["ladder", "plunger"])
    // File tampering, replay, key replacement, marker downgrade.
    let target = mirror.appendingPathComponent(SharedLibrary.marker)
    let approved = try Data(contentsOf: target)
    try signed.write(to: target)
    reject { _ = try other.refresh(previous: index) }
    try original.write(to: target)
    reject { _ = try other.refresh(previous: index) }
    let alternate = try ApprovedLibrary.encoded(index, number: 900, signing: PublisherKey.Secret())
    try alternate.write(to: target)
    reject { _ = try other.refresh(previous: index) }
    var envelope = try JSONSerialization.jsonObject(with: approved) as! [String: Any]
    envelope["signature"] = Data(repeating: 1, count: 64).base64EncodedString()
    try JSONSerialization.data(withJSONObject: envelope).write(to: target)
    reject { _ = try other.refresh(previous: index) }
    try approved.write(to: target)
    let orphan = dir.appendingPathComponent(
      "emoji.ladder.999." + String(repeating: "0", count: 64) + ".json")
    try Data("invalid".utf8).write(to: orphan)
    let noOverride = try owner.refresh(previous: index)
    precondition(noOverride.index == index && noOverride.issues == 0)
    try fm.removeItem(at: orphan)
    let staleMove = try owner.submit(.move("dodo", "worm"), against: index)
    let waitingDelete = try owner.submit(.remove("dodo"), against: index)
    index = try owner.publish(.move("dodo", "worm"), against: index).index
    precondition(index.items["dodo"] == nil && index.items["worm"]?.mapping?.alias == "third")
    reject { _ = try owner.approve(staleMove, against: index) }
    reject { _ = try owner.approve(waitingDelete, against: index) }
    index = try owner.publish(.move("worm", "dodo"), against: index).index
    reject { _ = try owner.approve(waitingDelete, against: index) }
    index = try owner.publish(.remove("dodo"), against: index).index
    let names = try fm.contentsOfDirectory(atPath: dir.path)
    precondition(
      index.retired.isEmpty && index.items["dodo"] == nil
        && !names.contains(where: { $0.hasPrefix("emoji.dodo.") || $0.hasPrefix("emoji.worm.") }))
    let modified = incoming.appendingPathComponent(staleMove.id)
    try Data("[]".utf8).write(to: modified)
    reject { _ = try owner.approve(staleMove, against: index) }
    reject { try owner.decline(staleMove, against: index) }
    try fm.removeItem(at: modified)
    try fm.createSymbolicLink(at: modified, withDestinationURL: path)
    reject { _ = try owner.review(staleMove, against: index) }
    reject { try owner.decline(staleMove, against: index) }
    let unchanged = try owner.refresh(previous: index)
    precondition(unchanged.index == index)
    for slot in index.items.keys.sorted() {
      index = try owner.publish(.remove(slot), against: index).index
    }
    let gone = try owner.refresh(previous: before)
    precondition(gone.index == index && gone.index.items.isEmpty && gone.index.seal != nil)
    print(
      "Approvals passed. Six simultaneous proposals, owner-only publication, disjoint edits, explicit conflict handling, stale swaps and deletes, alternate assignment, all-or-none swap delivery, signature checks and complete deletion."
    )
  }
#endif
