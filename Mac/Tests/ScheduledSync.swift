#if EMOTESWAP_TEST
  import AppKit
  import Foundation

  // The producer and subscriber run in different processes and consequently
  // have separate temporary Pictures and preference stores. These tests use
  // ordinary files to model the folder after OneDrive has delivered a change.
  @main struct ScheduledSync {
    static func publish(_ dir: URL, action: String) throws {
      let expected = fm.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
      let actual = dir.resolvingSymlinksInPath().standardizedFileURL
      guard actual.deletingLastPathComponent().deletingLastPathComponent().path == expected.path,
        actual.deletingLastPathComponent().lastPathComponent.hasPrefix("EmoteSwap-Tests-"),
        actual.lastPathComponent == "Scheduled transfer"
      else {
        throw SwapError.message("Use only a temporary simulation directory.")
      }
      let id = try SharedLibrary.identify(dir)
      let writer = SharedLibrary(
        folder: dir, id: id,
        suggestionsFolder: dir.deletingLastPathComponent().appendingPathComponent("Inbox"))
      let view = try writer.refresh(previous: ShelfIndex(uuid: id))
      precondition(!PublisherKey.matches(id, view.index.seal))
      let change: RequestedEdit
      if action == "delete" {
        change = .remove("dodo")
      } else if view.index.items["dodo"] != nil {
        change = .rename("dodo", action)
      } else {
        let artwork = try Data(
          contentsOf: Bundle.main.url(forResource: "wow", withExtension: "gif")!)
        change = .artwork(try Mapping.store("dodo", action, artwork))
      }
      do {
        _ = try writer.publish(change, against: view.index)
        fatalError("A contributor was able to publish.")
      } catch {}
      _ = try writer.submit(change, against: view.index)
      let unchanged = try writer.refresh(previous: view.index)
      precondition(unchanged.index == view.index)

    }

    @MainActor static func main() throws {
      defer { try? fm.removeItem(at: isolatedTestRoot) }
      if CommandLine.arguments.count == 3 {
        try publish(
          URL(fileURLWithPath: CommandLine.arguments[1]), action: CommandLine.arguments[2])
        return
      }
      let app = NSApplication.shared
      app.setActivationPolicy(.prohibited)
      app.finishLaunching()
      mockOpen = true
      let cloud = isolatedTestRoot.appendingPathComponent("Scheduled transfer", isDirectory: true)
      try fm.createDirectory(at: cloud, withIntermediateDirectories: true)
      let id = try SharedLibrary.initialize(cloud)
      func fromAnotherUser(_ label: String) throws {
        let task = Process()
        task.executableURL = Bundle.main.executableURL!
        task.arguments = [cloud.path, label]
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
          throw SwapError.message("Simulated editor failed.")
        }
      }
      let start = Date()
      func waitFor(_ step: String, _ check: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(35)
        while !check() && Date() < deadline {
          RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        guard check() else { throw SwapError.message("Timed out during \(step)") }
        print(String(format: "%.1fs", Date().timeIntervalSince(start)), step)
        fflush(stdout)
      }
      let cache = teamsCache.appendingPathComponent("Cache_Data", isDirectory: true)
      try fm.createDirectory(at: cache, withIntermediateDirectories: true)
      let glyph = try Data(contentsOf: Bundle.main.url(forResource: "chill", withExtension: "png")!)
      let png = try Artwork(glyph).encode(for: Shape(edge: 50, frames: 1), budget: 4200).png
      let original = fixture(name: "dodo", source: png, edge: 50)
      let sample = cache.appendingPathComponent("1234567890abcdef_0")
      try original.write(to: sample)

      let inbox = cloud.deletingLastPathComponent().appendingPathComponent("Inbox")
      try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
      let publisher = SharedLibrary(folder: cloud, id: id, suggestionsFolder: inbox)
      let firstRelease = try publisher.enableApprovals(expected: ShelfIndex(uuid: id))
      try publisher.createInbox(firstRelease)
      let link = Subscription(
        location: try SavedFolder(cloud), index: firstRelease, autoApply: true,
        cache: try SavedFolder(teamsCache), trustedSigner: firstRelease.seal?.signer,
        suggestions: try SavedFolder(inbox))
      try Subscription.store(link)
      let client = Model()
      client.loadSubscription()
      defer { client.timer?.invalidate() }
      try waitFor("Empty library connected") {
        client.libraryReady && client.connected && !client.busy && !client.refreshing
      }
      precondition(
        client.publisher && client.canPropose && client.maps.isEmpty && client.prepareSizes)
      if ProcessInfo.processInfo.environment["LIVE_CLIENT"] == "1" {
        let initial = fixture(name: "1f3df_stadium", source: png, edge: 50)
        try initial.write(to: sample)
        client.refreshGitHub()
        try waitFor("Live GitHub migration") {
          client.subscription?.github != nil && !client.refreshing && client.libraryReady
        }
        let untouched = try Data(contentsOf: sample)
        precondition(untouched == initial && client.installPending && client.connected)
        precondition(!client.publisher && client.libraryLease == nil && !client.canPropose)
        mockOpen = false
        try waitFor("GitHub auto-install after simulated Teams quit") {
          !client.running && !client.busy && !client.installPending
        }
        let installed = try Data(contentsOf: sample)
        let saved = try Subscription.load()
        precondition(saved?.github != nil && saved?.location == nil && saved?.autoApply == true)
        if saved?.index.items["1f3df_stadium"] != nil { precondition(installed != initial) }
        return
      }
      func submitAndApprove(_ label: String) throws {
        let index = client.subscription!.index
        let before = try Data(contentsOf: sample)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: cloud.path)
        try fromAnotherUser(label)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cloud.path)
        let names = try fm.contentsOfDirectory(atPath: cloud.path)
        precondition(!names.contains(where: { $0.hasPrefix("suggestion.") }))
        try waitFor("Contributor suggestion received without publishing \(label)") {
          client.inboxFiles.count == 1 && !client.busy && !client.refreshing
        }
        let pending = try Data(contentsOf: sample)
        precondition(client.subscription!.index == index && pending == before)
        client.openInbox()
        try waitFor("Inbox preview loaded") { !client.loadingReviews && client.reviews.count == 1 }
        let item = client.reviews[0]
        precondition(item.suggestion != nil && item.suggestion!.conflict(in: index) == nil)
        client.sheet = nil
        let result = try publisher.approve(item.file, against: index)
        precondition(!result.needsCleanup)
        try waitFor("Signed release received for \(label)") {
          client.subscription?.index == result.index && client.inboxFiles.isEmpty
            && !client.refreshing
        }
      }
      try submitAndApprove("bird-one")
      try waitFor("New emoji found while Teams is running") {
        client.sharedCount == 1 && !client.refreshing
      }
      let first = try client.subscription!.index.active[0].read()
      let received = try Artwork(first)
      let before = try Data(contentsOf: sample)
      precondition(received.count == 12 && before == original && client.installPending)
      mockOpen = false
      try waitFor("Automatic install after simulated Teams exit") {
        !client.running && !client.busy && !client.installPending
      }
      let installed = try Data(contentsOf: sample)
      precondition(installed != original && client.result.altered.count == 1)
      try submitAndApprove("bird-two")
      try waitFor("Shared rename received") {
        client.subscription?.index.active.first?.label == "bird-two" && !client.busy
          && !client.installPending
      }
      let renamed = try Data(contentsOf: sample)
      precondition(installed == renamed && client.filteredMaps.first?.label == "bird-two")
      try submitAndApprove("delete")
      try waitFor("Deletion propagated and the original restored") {
        client.sharedCount == 0 && !client.busy && !client.installPending
      }
      let restored = try Data(contentsOf: sample)
      precondition(restored == original)
      client.setAutomatic(false)
      try submitAndApprove("bird-three")
      try waitFor("Download-only refresh") { client.sharedCount == 1 && !client.refreshing }
      let after = try Data(contentsOf: sample)
      let saved = try Subscription.load()
      precondition(
        !client.installPending && after == original && saved?.autoApply == false
          && saved?.cache == nil)
      print("Scheduled two-process test passed without any manual refresh.")
    }
  }
#endif
