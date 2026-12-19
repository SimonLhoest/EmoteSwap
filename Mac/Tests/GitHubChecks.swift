import Foundation

@main struct GitHubTest {
  static func main() async throws {
    defer { try? fm.removeItem(at: isolatedTestRoot) }
    let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let raw: Data
    if ProcessInfo.processInfo.environment["LIVE_CLIENT"] == "1" {
      raw = try await GitHubLibrary.download("manifest.json",limit:1_000_000)
    } else {
      raw = try Data(contentsOf: base.appendingPathComponent("manifest.json"))
    }
    let doc = try JSONDecoder().decode(GitHubLibrary.Manifest.self, from: raw)
    let (index, rev) = try await GitHubLibrary.load(raw, previous: nil) { path in
      if ProcessInfo.processInfo.environment["LIVE_TEST"] != nil {
        return try await GitHubLibrary.download(path, limit: 16_000_000)
      }
      return try Data(contentsOf: base.appendingPathComponent(path))
    }
    precondition(index.items.count == doc.emotes.count)
    let sub = Subscription(location: nil, github: rev, index: index, autoApply: true, cache: nil)
    try Subscription.store(sub)
    let saved = try Subscription.load()
    let (again, _) = try await GitHubLibrary.load(raw, previous: saved) { _ in
      fatalError("Cache miss")
    }
    precondition(again == index)
    var obj = try JSONSerialization.jsonObject(with: raw) as! [String: Any]
    for mode in ["duplicate", "path", "corrupt", "rollback", "remove"] {
      var entries = obj["emotes"] as! [[String: Any]]
      guard !entries.isEmpty else { break }
      obj["generation"] = rev.generation + 1
      switch mode {
      case "duplicate": entries.append(entries[0])
      case "path": entries[0]["file"] = "../notAllowed.webp"
      case "corrupt": entries[0]["sha256"] = String(repeating: "0", count: 64)
      case "rollback": obj["generation"] = rev.generation
      default: entries.removeFirst()
      }
      var test = obj
      test["emotes"] = entries
      do {
        let (updated, _) = try await GitHubLibrary.load(
          JSONSerialization.data(withJSONObject: test), previous: saved
        ) { _ in Data([1]) }
        precondition(mode == "remove" && updated.items.count == index.items.count - 1)
      } catch { precondition(mode != "remove") }
    }
    try await testGitHubLifecycle()
    print(
      "Validated \(index.items.count) GitHub images, offline cache, rollback, unsafe paths, duplicates, corruption and removal"
    )
  }
}
