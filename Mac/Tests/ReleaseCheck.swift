import Foundation

@main struct ReleaseCheck {
  static func main() async throws {
    if ProcessInfo.processInfo.environment["LIVE_RELEASE"] == "1" {
      let app = try await AppRelease.github(installed:"2.8")
      precondition(app?.tag == AppRelease.version)
      let latest = try await AppRelease.github()
      precondition(latest == nil)
      print("Verified published GitHub upgrade from 2.8 and no repeat prompt on Mac")
    }
    let root = URL(fileURLWithPath: CommandLine.arguments[1])
    let actual = try AppRelease.check(root,installed:"2.8")
    guard let release = actual, release.tag == AppRelease.version else { fatalError("Missing Mac release") }
    let noUpdate = try AppRelease.check(root)
    let rollback = try AppRelease.check(root,installed:"2.10")
    let wrong = try AppRelease.check(root,installed:"2.8",publicKey:Data(repeating:1,count:32))
    precondition(noUpdate == nil && rollback == nil && wrong == nil)
    let path = try release.stage()
    let tmp = path.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: tmp) }
    let data = try Data(contentsOf: path)
    precondition(data == release.bytes)
    let dir = tmp.appendingPathComponent("Installers")
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
    try FileManager.default.copyItem(at:root.appendingPathComponent("Installers/latest.json"),to:dir.appendingPathComponent("latest.json"))
    try Data("tampered".utf8).write(to:dir.appendingPathComponent(release.filename))
    let bad = try AppRelease.check(tmp,installed:"2.8")
    precondition(bad == nil)
    print("Mac verified signed upgrade, current release, downgrade, wrong key, staging and tamper rejection")
  }
}
