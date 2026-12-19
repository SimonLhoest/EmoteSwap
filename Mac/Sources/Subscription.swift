import Foundation

// Local-only. No bookmarks, absolute paths or Teams data go into the library.
private let subscriptionFile = home.appendingPathComponent("Shared connection.json")
struct SavedFolder: Codable {
  let bookmark: Data
  let scoped: Bool
  init(_ url: URL, useScope: Bool = true) throws {
    if useScope,
      let data = try? url.bookmarkData(
        options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    {
      bookmark = data
      scoped = true
    } else {
      bookmark = try url.bookmarkData(
        options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
      scoped = false
    }
  }
  func open() throws -> FolderLease {
    var stale = false
    var options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
    if scoped { options.insert(.withSecurityScope) }
    let location = try URL(
      resolvingBookmarkData: bookmark, options: options, relativeTo: nil,
      bookmarkDataIsStale: &stale)
    guard location.isFileURL else { throw SwapError.message("Choose the folder again.") }
    return FolderLease(location, scoped: scoped)
  }
}
final class FolderLease {
  let url: URL
  private let held: Bool
  init(_ folder: URL, scoped: Bool = false) {
    url = folder
    held = scoped && folder.startAccessingSecurityScopedResource()
  }
  deinit { if held { url.stopAccessingSecurityScopedResource() } }
}
struct Subscription: Codable {
  var location: SavedFolder?
  var github: GitHubLibrary.Revision? = nil
  var index: ShelfIndex
  var autoApply: Bool
  var cache: SavedFolder?
  var trustedSigner: Data? = nil
  var suggestions: SavedFolder? = nil
  static func load() throws -> Subscription? {
    guard fm.fileExists(atPath: subscriptionFile.path) else { return nil }
    let data = try SharedLibrary.read(subscriptionFile, limit: 12_000_000)
    let subscription = try JSONDecoder().decode(Subscription?.self, from: data)
    try subscription?.index.validate()
    if let sub = subscription {
      if sub.github != nil {
        guard sub.index.uuid == GitHubLibrary.id, sub.location == nil, sub.index.seal == nil,
          sub.trustedSigner == nil, sub.suggestions == nil else {throw GitHubLibrary.invalid}
      } else if sub.location == nil {throw GitHubLibrary.invalid}
    }
    if let key = subscription?.trustedSigner {
      guard key.count == 32,
        subscription?.index.seal?.signer == nil || subscription?.index.seal?.signer == key
      else {
        throw SwapError.message("The saved publisher information has changed.")
      }
    }
    return subscription
  }
  static func store(_ subscription: Subscription?) throws {
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    try JSONEncoder().encode(subscription).write(to: subscriptionFile, options: .atomic)
  }
}

// One background install at a time. Team activity is checked before scanning,
// again before preparing the write and just before each atomic replacement.
struct SharedInstall {
  struct EmptyCache: LocalizedError {
    var errorDescription: String? {
      "Open Teams, sign in and open the emoji picker once. Then quit Teams and leave EmoteSwap running."
    }
  }
  let inventory: Results
  let outcome: Outcome
  static func perform(
    folder: URL, library: SharedLibrary?, index: ShelfIndex, removedSamples: Set<String> = [],
    fullQuality: Bool = true, prepareSizes: Bool = true,
    progress: @escaping (Int, Int) -> Void
  ) throws -> SharedInstall {
    func verifySource() throws {
      if let library {
        try library.requireCurrent(index)
      } else {
        guard let saved = try Subscription.load(), saved.github != nil, saved.index == index
        else { throw GitHubLibrary.invalid }
      }
    }
    guard !teamsRunning() else { throw SwapError.message("Waiting for Teams to close.") }
    try verifySource()
    let owned = Set(try Ledger().records.values.filter { $0.library == index.uuid }.map(\.name))
    let observing = Set(index.active.map(\.id)).union(owned).union(removedSamples)
    let scan = try Cache.scan(folder: folder, observing: observing) { i, n in
      progress(i, max(1, n) * 5)
    }
    guard scan.inspected > 0 else { throw EmptyCache() }
    try verifySource()
    let result = try installPack(
      folder: folder, slots: scan.candidates, personal: [], shared: index,
      removedSamples: removedSamples, fullQuality: fullQuality, prepareSizes: prepareSizes,
      progress: { i, n in progress(n + 3 * i, max(1, n) * 5) })
    let verified = result.changed == 0 && !result.refreshedReceipts ? scan
      : try Cache.scan(folder: folder, observing: observing) { i, n in progress(4 * n + i, max(1, n) * 5) }
    progress(1, 1)
    return SharedInstall(inventory: verified, outcome: result)
  }
}

// A missing inbox must never stop someone from following an approved release.
struct InboxStatus {
  var lease: FolderLease? = nil
  var ready = false
  var files = [SuggestionFile]()
  var note = ""
  static func read(
    _ saved: SavedFolder?, oldLease: FolderLease?, folder: URL, index: ShelfIndex, publisher: Bool
  ) -> InboxStatus {
    guard let saved else { return InboxStatus(note: "No suggestions folder connected.") }
    do {
      let lease = try oldLease ?? saved.open()
      let pair = SharedLibrary(folder: folder, id: index.uuid, suggestionsFolder: lease.url)
      _ = try pair.inboxURL(index, writing: true)
      let files = publisher ? try pair.inboxFiles(against: index) : []
      return InboxStatus(lease: lease, ready: true, files: files, note: "Suggestions connected.")
    } catch {
      return InboxStatus(
        note:
          "Suggestions unavailable. Check the separate folder in Manage. Library updates continue.")
    }
  }
}
