import CryptoKit
import Foundation

struct AppRelease {
  static let version = "2.8.1"
  static let key = Data(base64Encoded: "9nPxKkhXUUMd7/WUO/np8ilTuarzwteKR/+IQRYQTH4=")!
  struct Envelope: Decodable { let body, signature: Data }
  struct Document: Decodable {
    let format, version: String
    let files: [String: String]
  }
  let tag: String
  let filename: String
  let bytes: Data
  let hash: String

  static func parts(_ text: String) -> [Int]? {
    guard
      text.range(
        of: #"^(0|[1-9][0-9]{0,3})(\.(0|[1-9][0-9]{0,3})){1,2}\z"#,
        options: .regularExpression) != nil
    else { return nil }
    var values = text.split(separator: ".").compactMap { Int($0) }
    if values.count == 2 { values.append(0) }
    return values
  }
  static func check(_ root: URL, installed: String = version, publicKey: Data = key) throws
    -> AppRelease?
  {
    let dir = root.appendingPathComponent("Installers")
    try SharedLibrary.checkDirectory(dir)
    let raw = try SharedLibrary.read(dir.appendingPathComponent("latest.json"), limit: 16384)
    guard let offer = try verifiedOffer(raw, installed: installed, publicKey: publicKey) else {
      return nil
    }
    let bytes = try SharedLibrary.read(dir.appendingPathComponent(offer.filename), limit: 64 << 20)
    guard digest(bytes) == offer.hash else { return nil }
    return AppRelease(tag: offer.tag, filename: offer.filename, bytes: bytes, hash: offer.hash)
  }
  static func verifiedOffer(_ raw: Data, installed: String, publicKey: Data) throws -> (
    tag: String, filename: String, hash: String
  )? {
    let env = try JSONDecoder().decode(Envelope.self, from: raw)
    let pin = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
    guard pin.isValidSignature(env.signature, for: env.body) else { return nil }
    let doc = try JSONDecoder().decode(Document.self, from: env.body)
    guard doc.format == "EmoteSwap/app/1", let next = parts(doc.version),
      let now = parts(installed),
      now.lexicographicallyPrecedes(next)
    else { return nil }
    let file = "EmoteSwap-\(doc.version)-Mac-Setup.zip"
    guard let hash = doc.files[file] else { return nil }
    return (doc.version, file, hash)
  }

  static func github(installed: String = version) async throws -> AppRelease? {
    let root = URL(string: "https://github.com/SimonLhoest/EmoteSwap/releases/latest/download/")!
    let cfg = URLSessionConfiguration.ephemeral
    cfg.urlCredentialStorage = nil
    cfg.httpCookieStorage = nil
    cfg.timeoutIntervalForResource = 60
    let session = URLSession(configuration: cfg)
    defer { session.invalidateAndCancel() }
    func read(_ name: String, _ limit: Int) async throws -> Data {
      let (stream, response) = try await session.bytes(from: root.appendingPathComponent(name))
      guard (response as? HTTPURLResponse)?.statusCode == 200,
        response.url?.scheme == "https", response.expectedContentLength <= limit
      else { throw URLError(.badServerResponse) }
      var data = Data()
      for try await byte in stream {
        guard data.count < limit else {
          stream.task.cancel()
          throw URLError(.dataLengthExceedsMaximum)
        }
        data.append(byte)
      }
      return data
    }
    let raw = try await read("latest.json", 16384)
    guard let offer = try verifiedOffer(raw, installed: installed, publicKey: key) else {
      return nil
    }
    let data = try await read(offer.filename, 64 << 20)
    guard digest(data) == offer.hash else { return nil }
    return AppRelease(tag: offer.tag, filename: offer.filename, bytes: data, hash: offer.hash)
  }
  func stage() throws -> URL {
    guard digest(bytes) == hash else { throw SwapError.message("Update verification failed.") }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "EmoteSwap-" + UUID().uuidString)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let file = dir.appendingPathComponent(filename)
    try bytes.write(to: file, options: .withoutOverwriting)
    guard try digest(SharedLibrary.read(file, limit: 64 << 20)) == hash else {
      throw SwapError.message("The update could not be saved.")
    }
    return file
  }
}
