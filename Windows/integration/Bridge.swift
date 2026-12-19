#if EMOTESWAP_TEST
import Foundation
@main struct Bridge {
 static func main() throws {
  let base = isolatedTestRoot
  let dir = base.appendingPathComponent("Approved")
  let inbox = base.appendingPathComponent("Inbox")
  try fm.createDirectory(at:dir,withIntermediateDirectories:true)
  defer {try? fm.removeItem(at:base)}
  try fm.createDirectory(at:inbox,withIntermediateDirectories:true)
  let token = UUID().uuidString
  try Data(token.utf8).write(to:base.appendingPathComponent("temporary"))
  let id = try SharedLibrary.initialize(dir)
  let manager = SharedLibrary(folder:dir,id:id,known:["ladder","dodo","worm"],suggestionsFolder:inbox)
  let image = try Mapping.store("ladder","first",Data(contentsOf:URL(fileURLWithPath:"Resources/chill.png")))
  let empty = ShelfIndex(uuid:id)
  try manager.publish(image,slot:"ladder",expected:nil)
  let legacy = try manager.refresh(previous:empty).index
  var index = try manager.enableApprovals(expected:legacy)
  try manager.createInbox(index)
  func subscriber() throws {
   let go = Process()
   go.executableURL = URL(fileURLWithPath:CommandLine.arguments[1])
   go.arguments = ["-test.v","-test.run","^TestMacBridge$"]
   var env = ProcessInfo.processInfo.environment
   env["ES_BRIDGE"]=base.path
   env["ES_NONCE"]=token
   env["ES_BRIDGE_CODE"]=index.seal!.fingerprint
   go.environment=env
   try fm.setAttributes([.posixPermissions:0o555],ofItemAtPath:dir.path)
   defer {try? fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:dir.path)}
   try go.run()
   go.waitUntilExit()
   precondition(go.terminationStatus==0)
  }
  try subscriber()
  let files = try manager.inboxFiles(against:index)
  precondition(files.count==4)
  var art:SuggestionFile?
  var seen=Set<String>()
  for file in files {
   let review=try manager.review(file,against:index)
   guard let p=review.suggestion else{fatalError("Invalid suggestion")}
   precondition(p.conflict(in:index)==nil)
   seen.insert(p.kind.rawValue)
   if p.kind == .artwork{
    precondition(review.picture?.alias=="moving" && review.picture?.motion != nil)
    art=file
   }
  }
  precondition(seen==["remove","artwork","move","rename"])
  index=try manager.approve(art!,against:index).index
  precondition(index.active.count==2)
  try subscriber()
  print("PASS — Windows core → read-only Mac library + separate editable inbox → signed Mac approval → Windows subscriber")
 }
}
#endif
