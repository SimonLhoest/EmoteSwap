import AppKit
import Darwin
import Security

let fm = FileManager.default
let identifier = "local.emoteswap.mac"
struct Failure: LocalizedError {
  let errorDescription: String?
  init(_ description: String) { errorDescription = description }
}
func check(_ app: URL) throws -> Int {
  let values = try app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
  var code: SecStaticCode?
  guard values.isDirectory == true, values.isSymbolicLink == false,
    let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
    info["CFBundleIdentifier"] as? String == identifier,
    info["CFBundleExecutable"] as? String == "EmoteSwap",
    let raw = info["CFBundleVersion"] as? String, let number = Int(raw),
    SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess,
    let code, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) == errSecSuccess
  else { throw Failure("The app at \(app.path) could not be verified. No replacement was made.") }
  return number
}
func current(_ target: URL) throws -> Int {
  var statbuf = stat()
  if lstat(target.path, &statbuf) == 0 { return try check(target) }
  guard errno == ENOENT else { throw Failure("Cannot access your Applications folder.") }
  return 0
}
func install(_ source: URL, _ target: URL, _ existing: Int) throws {
  let release = try check(source)
  guard release >= existing else { throw Failure("A newer version is already installed.") }
  let root = target.deletingLastPathComponent()
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  let tmp = root.appendingPathComponent(".EmoteSwap-" + UUID().uuidString + ".app")
  try fm.copyItem(at: source, to: tmp)
  defer { try? fm.removeItem(at: tmp) }
  guard try check(tmp) == release, try current(target) == existing else {
    throw Failure("The installation changed. Please try again.")
  }
  let flags = existing == 0 ? RENAME_EXCL : RENAME_SWAP
  guard renamex_np(tmp.path,target.path,UInt32(flags)) == 0 else {
    throw Failure("Could not replace EmoteSwap. Close the previous version and try again.")
  }
}
#if SETUP_TEST
let args = CommandLine.arguments
let target = URL(fileURLWithPath: args[1])
let old = URL(fileURLWithPath: args[2])
let new = URL(fileURLWithPath: args[3])
try install(old,target,0)
try install(new,target,try current(target))
try install(new,target,try current(target))
do { try install(old,target,try current(target)); fatalError("downgrade") } catch is Failure {}
let actual = try check(target)
let expected = try check(new)
precondition(actual == expected)
print("Install, upgrade, reinstall and downgrade protection passed")
#else
@MainActor func alert(_ title: String, _ text: String, _ primary: String, cancel: Bool = true) -> Bool {
  let a = NSAlert()
  a.messageText = title
  a.informativeText = text
  a.addButton(withTitle:primary)
  if cancel { a.addButton(withTitle:"Cancel") }
  return a.runModal() == .alertFirstButtonReturn
}
@MainActor func run() async throws {
  guard let source = Bundle.main.url(forResource:"EmoteSwap",withExtension:"app") else {
    throw Failure("The installer is incomplete. Download a fresh copy.")
  }
  let target = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/EmoteSwap.app")
  let old = try current(target)
  let release = try check(source)
  guard old <= release else { throw Failure("You already have a newer version.") }
  let verb = old == 0 ? "Install" : old == release ? "Reinstall" : "Update"
  guard alert("\(verb) EmoteSwap 2.8.1?", "For your account in ~/Applications.\n\nExisting settings, library connections and original emoji backups stay in place. First time here? The app will guide you through GitHub and Teams setup.",verb) else { return }
  while !NSRunningApplication.runningApplications(withBundleIdentifier:identifier).isEmpty {
    guard alert("Quit EmoteSwap first","Wait for any install to finish, then choose Quit from the EmoteSwap menu. Teams can stay open.","Check again") else { return }
  }
  try install(source,target,old)
  if alert("EmoteSwap is ready","Installed in ~/Applications. Open the app to finish Teams setup.","Open EmoteSwap") {
    _ = try await NSWorkspace.shared.openApplication(at: target, configuration: NSWorkspace.OpenConfiguration())
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
// Let AppKit finish launching before presenting a modal window. Finder and
// accessibility clients must be able to reach Setup during the first prompt.
final class SetupDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    Task { @MainActor in
      NSApp.activate()
      do { try await run() }
      catch { _ = alert("EmoteSwap Setup",error.localizedDescription,"Close",cancel:false) }
      NSApp.terminate(nil)
    }
  }
}
let delegate = SetupDelegate()
app.delegate = delegate
app.run()
#endif
