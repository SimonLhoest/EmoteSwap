import Foundation
import ImageIO

// Public artwork only. The repository controls slot selection, never an
// executable, a local path, the host or the existing folder trust chain.
enum GitHubLibrary {
  static let id = UUID(uuidString: "51CAF249-CCFB-4218-BC81-559004A407EF")!
  static let root = "https://raw.githubusercontent.com/SimonLhoest/EmoteSwap/main/Library/"
  static let invalid = SwapError.message(
    "GitHub update incomplete or invalid. Keeping the last library.")
  struct Revision: Codable, Equatable {
    let generation: Int
    let hash: String
  }
  struct Entry: Decodable {
    let slot, alias, file, sha256: String
    let frames: Int
  }
  struct Manifest: Decodable {
    let version, generation: Int
    let emotes: [Entry]
  }

  private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
  }
  private static let session: URLSession = {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.urlCredentialStorage = nil
    cfg.httpCookieStorage = nil
    cfg.urlCache = nil
    cfg.timeoutIntervalForResource = 25
    return URLSession(configuration: cfg, delegate: NoRedirect(), delegateQueue: nil)
  }()
  static func download(_ path: String, limit: Int) async throws -> Data {
    guard let url = URL(string: root + path) else { throw invalid }
    let (stream, response) = try await session.bytes(from: url)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
      response.expectedContentLength <= limit
    else { throw invalid }
    var data = Data()
    for try await byte in stream {
      guard data.count < limit else {
        stream.task.cancel()
        throw invalid
      }
      data.append(byte)
    }
    return data
  }

  static func load(
    _ raw: Data, previous: Subscription?,
    fetch: (String) async throws -> Data
  ) async throws -> (ShelfIndex, Revision) {
    guard raw.count <= 1_000_000 else { throw invalid }
    let doc = try JSONDecoder().decode(Manifest.self, from: raw)
    let rev = Revision(generation: doc.generation, hash: digest(raw))
    guard doc.version == 1, (1...999_999_999).contains(doc.generation),
      !catalogue.isEmpty, doc.emotes.count <= catalogue.count
    else { throw invalid }
    if let old = previous?.github, old != rev && old.generation >= rev.generation { throw invalid }
    var slots = Set<String>()
    var aliases = Set<String>()
    for e in doc.emotes {
      guard catalogue[e.slot] != nil, Mapping.usable(e.slot), Mapping.usable(e.alias),
        slots.insert(e.slot).inserted, aliases.insert(e.alias).inserted,
        (1...300).contains(e.frames),
        e.file.range(of: #"^emojis/[a-zA-Z0-9_-]{1,70}\.webp\z"#, options: .regularExpression)
          != nil,
        e.sha256.range(of: #"^[a-f0-9]{64}\z"#, options: .regularExpression) != nil
      else { throw invalid }
    }
    var index = ShelfIndex(uuid: id)
    var total = 0
    let deadline = Date().addingTimeInterval(180)
    for e in doc.emotes {
      guard Date() < deadline else { throw invalid }
      let file = localImages.appendingPathComponent(e.sha256)
      let data: Data
      if let cached = try? SharedLibrary.read(file, limit: 16_000_000), digest(cached) == e.sha256 {
        data = cached
      } else {
        data = try await fetch(e.file)
      }
      total += data.count
      guard total <= 128_000_000, data.count <= 16_000_000, digest(data) == e.sha256 else {
        throw invalid
      }
      let map = Mapping(id: e.slot, alias: e.alias, asset: e.sha256, animate: e.frames > 1)
      if previous?.github != rev || previous?.index.items[e.slot]?.mapping != map || !map.available
      {
        try autoreleasepool {
          let art = try Artwork(data)
          guard CGImageSourceGetType(art.source) as String? == "org.webmproject.webp",
            art.count == e.frames
          else { throw invalid }
          for n in 0..<art.count { _ = try autoreleasepool { try art.raster(16, n) } }
        }
      }
      try fm.createDirectory(at: localImages, withIntermediateDirectories: true)
      if (try? SharedLibrary.read(file, limit: 16_000_000)).map(digest) != e.sha256 {
        try data.write(to: file, options: .atomic)
      }
      index.items[e.slot] = SharedRevision(number: doc.generation, hash: e.sha256, mapping: map)
    }
    try index.validate()
    return (index, rev)
  }
}
