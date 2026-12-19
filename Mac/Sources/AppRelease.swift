import CryptoKit
import Foundation

struct AppRelease {
  static let version = "2.7.1"
  static let key = Data(base64Encoded: "9nPxKkhXUUMd7/WUO/np8ilTuarzwteKR/+IQRYQTH4=")!
  struct Envelope: Decodable { let body, signature: Data }
  struct Document: Decodable { let format, version: String; let files: [String:String] }
  let tag: String
  let filename: String
  let bytes: Data
  let hash: String

  static func parts(_ text: String) -> [Int]? {
    guard text.range(of: #"^(0|[1-9][0-9]{0,3})(\.(0|[1-9][0-9]{0,3})){1,2}\z"#,
      options:.regularExpression) != nil else { return nil }
    var values = text.split(separator:".").compactMap { Int($0) }
    if values.count == 2 { values.append(0) }
    return values
  }
  static func check(_ root: URL, installed: String = version, publicKey: Data = key) throws -> AppRelease? {
    let dir = root.appendingPathComponent("Installers")
    try SharedLibrary.checkDirectory(dir)
    let raw = try SharedLibrary.read(dir.appendingPathComponent("latest.json"), limit: 16384)
    let env = try JSONDecoder().decode(Envelope.self, from: raw)
    let pin = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
    guard pin.isValidSignature(env.signature, for: env.body) else { return nil }
    let doc = try JSONDecoder().decode(Document.self, from: env.body)
    guard doc.format == "EmoteSwap/app/1", let next = parts(doc.version), let now = parts(installed),
          now.lexicographicallyPrecedes(next) else { return nil }
    let file = "EmoteSwap-\(doc.version)-Mac-Setup.zip"
    guard let hash = doc.files[file] else { return nil }
    let bytes = try SharedLibrary.read(dir.appendingPathComponent(file), limit: 64 << 20)
    guard digest(bytes) == hash else { return nil }
    return AppRelease(tag:doc.version, filename:file, bytes:bytes, hash:hash)
  }
  func stage() throws -> URL {
    guard digest(bytes) == hash else { throw SwapError.message("Update verification failed.") }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("EmoteSwap-" + UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    let file = dir.appendingPathComponent(filename)
    try bytes.write(to:file, options:.withoutOverwriting)
    guard try digest(SharedLibrary.read(file,limit:64 << 20)) == hash else {
      throw SwapError.message("The update could not be saved.")
    }
    return file
  }
}
