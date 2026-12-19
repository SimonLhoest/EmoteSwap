import CryptoKit
import Foundation
import ImageIO

func fixture(
  name: String = "plunger", host: String = "teams.public.onecdn.static.microsoft", source: Data,
  edge: Int,
  hasSHA: Bool = true, gzip: Bool = false
) -> Data {
  let path = "https://" + host + Slot.path + name + "/default/\(edge)_f.png?v=test"
  let key = Data(("1/0/_dk_https://teams.microsoft.com https://teams.microsoft.com " + path).utf8)
  var data = Data()
  func put<T>(_ value: T) {
    var v = value
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
  }
  put(Cache.magic)
  put(UInt32(5))
  put(UInt32(key.count))
  put(UInt64(0))
  data.append(key)
  data.append(source)
  put(Cache.end)
  put(UInt32(1))
  put(source.checksum)
  put(UInt64(0))
  let info = Data(
    (gzip
      ? "HTTP/1.1 200 OK\0Content-Type: image/png\0Content-Encoding: gzip\0\0"
      : "Synthetic metadata only").utf8)
  data.append(info)
  if hasSHA { data.append(contentsOf: SHA256.hash(data: key)) }
  put(Cache.end)
  put(UInt32(hasSHA ? 3 : 1))
  put(info.checksum)
  put(UInt32(info.count))
  put(UInt32(0))
  return data
}
func publicFixture(
    name: String = "plunger", host: String = "teams.public.onecdn.static.microsoft", source: Data, edge: Int,
    hasSHA: Bool = true, gzip: Bool = false, animated: Bool = false,
    fields: String = "", version: String = "v11"
) -> Data {
    let path = "https://" + host + Slot.path + name + "/default/\(edge)\(animated ? "_anim" : "")_f.png?v=\(version)"
    let key = Data(("1/0/_dk_https://teams.microsoft.com https://teams.microsoft.com " + path).utf8)
    var data = Data()
    func put<T>(_ value: T) {
        var v = value
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
    put(Cache.magic)
    put(UInt32(5))
    put(UInt32(key.count))
    put(UInt64(0))
    data.append(key)
    data.append(source)
    put(Cache.end)
    put(UInt32(1))
    put(source.checksum)
    put(UInt64(0))
    let coding=gzip ? "content-encoding: gzip\0" : ""
    let md5=Data(Insecure.MD5.hash(data:source)).base64EncodedString()
    let header=Data(("HTTP/1.1 200 OK\0content-md5: \(md5)\0content-type: image/png\0"+coding+fields+"content-length: "+String(source.count)+"\0cache-control: public, max-age=31536000\0\0").utf8)
    var info=Data(count:40)
    info.setLittle(36,UInt32(header.count))
    info.append(header)
    while info.count%4 != 0 {info.append(0)}
    info.append(Data(repeating:1,count:48))
    info.setLittle(0,UInt32(info.count-4))
    data.append(info)
    if hasSHA { data.append(contentsOf: SHA256.hash(data: key)) }
    put(Cache.end)
    put(UInt32(hasSHA ? 3 : 1))
    put(info.checksum)
    put(UInt32(info.count))
    put(UInt32(0))
    data.setLittle(16, EmojiSizes.Template.headerCheck(key))
    return data
}
func reject(_ f: () throws -> Void) {
  do {
    try f()
    fatalError("Unexpected success")
  } catch {}
}
@main struct Test {
  static func main() throws {
    let here = URL(fileURLWithPath: fm.currentDirectoryPath)
    let slots = try JSONDecoder().decode(
      [String: SlotInfo].self,
      from: Data(contentsOf: here.appendingPathComponent("../SharedUI/assets/slots.json"))
    )
    precondition(
      slots["plunger"]?.character == "🪠" && slots["mousetrap"]?.character == "🪤"
        && slots["ladder"]?.character == "🪜")
    precondition(slots.count > 1600 && suggestions.allSatisfy { slots[$0]?.shared == false })
    let ordered = slots.values.sorted { $0.order < $1.order }
    precondition(
      Set(ordered.map(\.order)).count == ordered.count
        && ordered.allSatisfy { !$0.title.isEmpty && !$0.positions.isEmpty })
    let travel = ordered.filter { $0.positions["Travel and places"] != nil }
    precondition(travel.prefix(20).map(\.character).joined() == "🌍🌎🌏🌐🗺️🗾🧭🏔️⛰️🌋🗻🏕️🏖️🏜️🏝️🏞️🏟️🏛️🏗️🧱")
    precondition(
      slots["smilecat"]?.positions.count == 2 && travel[12].title == "Beach with umbrella")
    let target = "https://" + Slot.hosts[0] + Slot.path + "plunger/default/30_f.png"
    for prefix in ["", "1/0/", "1/0/_dk_https://teams.microsoft.com https://teams.microsoft.com "] {
      precondition(Slot(key: Data((prefix + target).utf8))?.name == "plunger")
    }
    for prefix in [
      "https://example.org/", "1/0/https://example.org/?path=",
      "1/0/_dk_https://example.org https://example.org https://example.org/",
    ] {
      precondition(Slot(key: Data((prefix + target).utf8)) == nil)
    }
    let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    let cheers = try Artwork(Data(contentsOf: here.appendingPathComponent("Resources/cheers.png")))
    let clip = try Artwork(Data(contentsOf: here.appendingPathComponent("Resources/wow.gif")))
    precondition(clip.count == 12)
    for (edge, h, budget) in [
      (16, 1, 388), (20, 1, 739), (20, 1, 1072), (50, 1, 2276), (60, 1, 3200), (100, 1, 5900),
      (20, 72, 10087), (60, 56, 23612),
    ] {
      let shape = Shape(edge: edge, frames: h)
      let a = try cheers.encode(for: shape, budget: budget)
      let b = try clip.encode(for: shape, budget: budget)
      print(edge, h, budget, "colors", a.palette, "animation", b.steps, b.palette)
      precondition(a.png.count == budget && b.png.count == budget)
      if budget >= 1000 { precondition(b.steps > 1) }
      let raw = fixture(source: a.png, edge: edge, hasSHA: edge != 16)
      let original = try Entry(raw)
      var book = try Ledger(tmp)
      try book.record(original, b.png)
      let changed = try Entry(original.replacingPNG(b.png))
      let again = try Ledger(tmp)
      let recovered = try changed.replacingPNG(again.original(changed)!)
      precondition(recovered == raw)
      if edge == 20 && h == 1 {
        var broken = raw
        broken[original.range.lowerBound + 44] ^= 1
        reject { _ = try Entry(broken) }
        reject { _ = try Entry(fixture(name: "../bad", source: a.png, edge: edge)) }
        reject { _ = try Entry(fixture(host: "example.org", source: a.png, edge: edge)) }
        reject {
          _ = try Entry(
            fixture(host: "teams.public.onecdn.static.microsoft.invalid", source: a.png, edge: edge)
          )
        }
        reject { _ = try Entry(fixture(source: Data(repeating: 1, count: 300), edge: edge)) }
        reject { _ = try original.replacingPNG(a.png + Data([0])) }
      }
    }
    #if EMOTESWAP_TEST
      defer { try? fm.removeItem(at: isolatedTestRoot) }
      let data = teamsCache.appendingPathComponent("Cache_Data", isDirectory: true)
      try fm.createDirectory(at: data, withIntermediateDirectories: true)
      try testSharing()
      try testApprovals()
      try testFullColor()
      try testPreparedVariants(in: data)
      let grin = try Data(contentsOf: here.appendingPathComponent("Resources/cheers.png"))
      let lip = try Data(contentsOf: here.appendingPathComponent("Resources/wow.gif"))
      let first = try Mapping.store("plunger", "Smile face", grin)
      let second = try Mapping.store("plunger", "purple", lip)
      let shared = try makeSharePack([first])
      let imported = try JSONDecoder().decode(SharePack.self, from: shared).unpack()
      precondition(
        imported.count == 1 && imported[0].id == first.id && imported[0].alias == "smile-face"
          && first.alias == "smile-face")
      let exported = try imported[0].read()
      precondition(Shape(exported)?.edge == 160 && exported != grin)
      let sharedMovie = try JSONDecoder().decode(SharePack.self, from: makeSharePack([second]))
      let decoded = try Artwork(sharedMovie.images[0].image)
      precondition(decoded.count == 12 && abs(decoded.duration - clip.duration) < 0.1)
      let still = try Artwork(clip.portablePNG(animate: false))
      precondition(still.count == 1)
      reject { _ = try makeSharePack([]) }
      reject { _ = try makeSharePack([first, second]) }
      reject { _ = try SharePack(version: 2, images: sharedMovie.images).unpack() }
      reject {
        _ = try SharePack(version: 1, images: sharedMovie.images + sharedMovie.images).unpack()
      }
      reject { _ = try Mapping.store("../plunger", "bad", grin) }
      let testFile = data.appendingPathComponent("aabbccddeeff1234_0")
      let ignore = data.appendingPathComponent("aabbccddeeff1235_0")
      let symlink = data.appendingPathComponent("aabbccddeeff1236_0")
      let input = try clip.encode(for: Shape(edge: 20, frames: 1), budget: 739, animate: false).png
      let fixtureFile = fixture(source: input, edge: 20)
      try fixtureFile.write(to: testFile)
      let other = fixture(host: "example.org", source: input, edge: 20)
      try other.write(to: ignore)
      try fm.createSymbolicLink(at: symlink, withDestinationURL: testFile)
      let scan = try Cache.scan(folder: teamsCache)
      precondition(scan.candidates.count == 1 && scan.names == ["plunger"])
      func update(_ map: [Mapping], restore: Bool = false) throws -> Outcome {
        try change(
          folder: teamsCache, slots: Cache.scan(folder: teamsCache).candidates, maps: map,
          restore: restore
        ) { _, _ in }
      }
      let batch = try catalogue.filter { $0.value.positions["Travel and places"] != nil }
        .sorted { $0.value.order < $1.value.order }.prefix(20).map { try Mapping.store($0.key, "demo", grin) }
      precondition(batch.count == 20)
      var donors = [URL: Data]()
      for host in Slot.hosts {
        let blob = publicFixture(host: host, source: input, edge: 20)
        let entry = try Entry(blob)
        let name = EmojiSizes.Template.fileName(blob.subdata(in: 24..<entry.range.lowerBound))
        let file = data.appendingPathComponent(name)
        try blob.write(to: file)
        donors[file] = blob
      }
      let cold = try update(batch)
      let expected = 12 * batch.reduce(0) { $0 + (catalogue[$1.id]!.frames > 1 ? 2 : 1) }
      print("Cold install",cold.prepared,expected,cold.skipped.prefix(2),cold.missing)
      precondition(cold.prepared == expected && cold.skipped.isEmpty && cold.missing.isEmpty)
      let coldAgain = try update(batch)
      precondition(coldAgain.changed == 0 && coldAgain.skipped.isEmpty)
      let removed = try update([], restore: true)
      precondition(removed.changed == expected)
      for (file, blob) in donors {
        let after = try Data(contentsOf: file)
        precondition(blob == after)
        try fm.removeItem(at: file)
      }
      mockOpen = true
      reject { _ = try update([first]) }
      mockOpen = false
      let applyOne = try update([first])
      let afterScan = try Cache.scan(folder: data)
      precondition(afterScan.altered.count == 1)
      let staleCRC = try change(
        folder: data, slots: scan.candidates, maps: [second], restore: false
      ) {
        _, _ in
      }
      precondition(staleCRC.skipped.count == 1)
      let repeated = try update([first])
      let applyTwo = try update([second])
      let restoreAll = try update([], restore: true)
      let final = try Data(contentsOf: testFile)
      let ignored = try Data(contentsOf: ignore)
      precondition(
        applyOne.changed == 1 && repeated.identical == 1 && applyTwo.changed == 1
          && restoreAll.changed == 1)
      precondition(final == fixtureFile && ignored == other)
      let unpatched = try update([], restore: true)
      precondition(unpatched.changed == 0)
      try testAutoInstall(cache: data, testFile: testFile, personal: first, original: fixtureFile)
      try other.write(to: testFile)
      let stale = try change(
        folder: teamsCache, slots: scan.candidates, maps: [first], restore: false
      ) {
        _, _ in
      }
      let now = try Data(contentsOf: testFile)
      precondition(stale.skipped.count == 1 && now == other)
      for length in [
        739, 65552, 65557, 65558, 65559, 65560, 65561, 65562, 65563, 65564, 131098, 200000,
      ] {
        let coding = PNGStorage.gzip
        let target = coding.imageBudget(for: length)
        let image = try cheers.encode(for: Shape(edge: 20, frames: 1), budget: target).png
        let compressed = try coding.wrapPNG(image, length: length)
        precondition(compressed.count == length && coding.decode(compressed) == image)
        var invalid = compressed
        invalid[invalid.count - 8] ^= 0x40
        precondition(coding.decode(invalid) == nil)
        precondition(coding.decode(compressed + compressed) == nil)
        invalid.replaceSubrange(
          (invalid.count - 4)..<invalid.count, with: [0xff, 0xff, 0xff, 0xff])
        precondition(coding.decode(invalid) == nil)
      }
      let zipped = try PNGStorage.gzip.wrapPNG(input, length: input.count + 23)
      reject { _ = try Entry(fixture(source: zipped, edge: 20)) }
      let gzFile = fixture(source: zipped, edge: 20, gzip: true)
      try gzFile.write(to: testFile)
      let gzScan = try Cache.scan(folder: data)
      precondition(gzScan.candidates.count == 1 && gzScan.candidates[0].storage == .gzip)
      let gzFirst = try update([first])
      let gzSame = try update([first])
      let gzSecond = try update([second])
      let installed = try Cache.scan(folder: data)
      precondition(installed.altered.count == 1)
      let gzUndo = try update([], restore: true)
      let recovered = try Data(contentsOf: testFile)
      precondition(
        gzFirst.changed == 1 && gzSame.identical == 1 && gzSecond.changed == 1
          && gzUndo.changed == 1
          && recovered == gzFile)
      print(
        "Encoded PNGs, multi-block boundaries, corrupt gzip rejection and exact restore passed.")
      print(
        "Simulated closed / open Teams, folder scan, shared pack, double apply, idempotency, symlinks, stale entry and complete file restoration passed"
      )
    #endif
    reject { _ = try Cache.validateFolder(tmp) }
    print("All slot, PNG, animation, checksum, integrity, restore and scope tests passed.")
  }
}
