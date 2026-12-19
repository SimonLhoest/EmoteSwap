import CryptoKit
import Darwin
import Foundation
import ImageIO

func digest(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

struct Slot: Hashable {
  let host: String, name: String, variant: String, edge: Int
  let animated: Bool
  static let path = "/evergreen-assets/personal-expressions/v2/assets/emoticons/"
  static let hosts = ["teams.public.onecdn.static.microsoft", "statics.teams.cdn.office.net"]
  static let pattern = try! NSRegularExpression(
    pattern: "^([a-z0-9][a-z0-9_-]{0,69})/default/([0-9]{1,3})(_anim)?_f(_s[1-6])?[.]png$")
  init?(key: Data) {
    guard key.range(of: Data(Slot.path.utf8)) != nil,
      let value = String(data: key, encoding: .utf8),
      let start = value.range(of: "https://", options: .backwards)
    else { return nil }
    let prefix = value[..<start.lowerBound]
    // A Chromium partition key ends in a space. Unpartitioned keys have
    // just two numeric fields. A URL embedded in another URL is ineligible.
    let unpartitioned = prefix.range(of: "^[0-9]+/[0-9]+/$", options: .regularExpression) != nil
    guard prefix.isEmpty || unpartitioned || (prefix.hasSuffix(" ") && prefix.contains("_dk_"))
    else {
      return nil
    }
    let url = String(value[start.lowerBound...])
    guard let host = Slot.hosts.first(where: { url.hasPrefix("https://" + $0 + Slot.path) }) else {
      return nil
    }
    self.host = host
    let relative = url.dropFirst(("https://" + host + Slot.path).count)
    let path = String(relative.prefix(while: { $0 != "?" }))
    guard path.utf8.count < 128, !url.contains("#"),
      !url.utf8.contains(where: { $0 <= 32 || $0 == 127 }),
      let m = Slot.pattern.firstMatch(
        in: path, range: NSRange(location: 0, length: path.utf16.count)),
      let width = Int((path as NSString).substring(with: m.range(at: 2))), (8...256).contains(width)
    else { return nil }
    edge = width
    name = (path as NSString).substring(with: m.range(at: 1))
    animated = m.range(at: 3).location != NSNotFound
    variant = String(path.dropFirst(name.count + 9))
  }
}
struct Candidate {
  let file: URL
  let keyHash: String
  let slot: Slot
  let shape: Shape
  let keyLength: Int
  let byteCount: Int
  let storage: PNGStorage
  let bodyCRC: UInt32?
  var description: String {
    "\(slot.name) \(shape.edge)px" + (shape.frames > 1 ? " × \(shape.frames)" : "")
      + (storage != .plain ? " · " + storage.code : "")
  }
}
struct Results {
  var candidates = [Candidate]()
  var coverage = [String: [String]]()
  var inspected = 0, recognized = 0, skipped = 0, denied = 0
  var formats = [String: Int]()
  var altered = Set<String>()
  var moving = Set<String>()
  var prefillHosts = Set<String>()
  var receipts = [String: Receipt]()

  func current(_ key: String, map: Mapping, owner: UUID, fullQuality: Bool) -> Bool {
    guard let r = receipts[key], r.name == map.id, r.library == owner else { return false }
    return r.stamp?.matches(map, fullQuality: fullQuality) == true
  }

  // Verify a complete subscription against the exact payloads on disk. A
  // hidden, removed assignment still needs a restore, even for an empty pack.
  func isInstalled(_ index: ShelfIndex, fullQuality: Bool, prepareSizes: Bool) -> Bool {
    guard inspected > 0, denied == 0, skipped == 0 else { return false }
    if receipts.values.contains(where: { $0.library == index.uuid && index.items[$0.name]?.mapping == nil }) {
      return false
    }
    let bySlot = Dictionary(grouping: candidates, by: { $0.slot.name })
    for map in index.active {
      guard let entries = bySlot[map.id],
        entries.allSatisfy({ current($0.keyHash, map: map, owner: index.uuid, fullQuality: fullQuality) })
      else { return false }
      if fullQuality && prepareSizes && missingVariants(entries, id: map.id) > 0 { return false }
    }
    return true
  }

  // A width present on one CDN must not mask a stock image on the other,
  // or a missing animated strip alongside a working square PNG.
  func missingVariants(_ rows: [Candidate], id: String) -> Int {
    let hosts = prefillHosts.union(rows.map { $0.slot.host })
    let variants = (catalogue[id]?.frames ?? 1) > 1 ? [true, false] : [false]
    var missing = 0
    for host in hosts {
      for animated in variants {
        let edges = Set(rows.filter { $0.slot.host == host && $0.slot.animated == animated
          && altered.contains($0.keyHash) }.map { $0.slot.edge })
        missing += EmojiSizes.widths.filter { !edges.contains($0) }.count
      }
    }
    return missing
  }
  var names: [String] { Set(candidates.map { $0.slot.name }).sorted() }
  var summary: String {
    "\(inspected) cache files · \(recognized) emoji URLs · \(candidates.count) PNGs · \(names.count) names · \(skipped) unsupported · \(denied) unreadable"
  }
}
#if EMOTESWAP_TEST
  let isolatedTestRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
    "EmoteSwap-Tests-" + UUID().uuidString)
  let teamsCache = isolatedTestRoot.appendingPathComponent("Cache", isDirectory: true)
#else
  let teamsCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Containers/com.microsoft.teams2/Data/Library/Caches/Microsoft/MSTeams/EBWebView/WV2Profile_tfw/Cache",
    isDirectory: true)
#endif
enum Cache {
  static let magic: UInt64 = 0xfcfb_6d1b_a772_5c30, end: UInt64 = 0xf4fa_6f45_970d_41d8
  static func validateFolder(_ dir: URL) throws -> URL {
    let path = dir.standardizedFileURL.resolvingSymlinksInPath().path
    let expected = teamsCache.standardizedFileURL.path
    guard path == expected || path == expected + "/Cache_Data" else {
      throw SwapError.message("Select the Teams Cache folder shown in the instructions.")
    }
    let data = teamsCache.appendingPathComponent("Cache_Data", isDirectory: true)
    if path == expected + "/Cache_Data" || FileManager.default.fileExists(atPath: data.path) {
      guard data.resolvingSymlinksInPath().path == expected + "/Cache_Data" else {
        throw SwapError.message("Unexpected cache location.")
      }
      return data
    }
    return dir
  }
  static func entryName(_ n: String) -> Bool {
    n.utf8.count == 18 && n.hasSuffix("_0") && n.prefix(16).allSatisfy { $0.isHexDigit }
  }
  static func scan(folder: URL, observing: Set<String> = [], progress: ((Int, Int) -> Void)? = nil)
    throws -> Results
  {
    let directory = try validateFolder(folder)
    let list = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter(entryName)
    var result = Results()
    for (i, n) in list.enumerated() {
      if i % 1500 == 0 { progress?(i, list.count) }
      let file = directory.appendingPathComponent(n)
      let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
      guard fd >= 0 else {
        result.denied += 1
        continue
      }
      defer { close(fd) }
      var info = stat()
      guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
        continue
      }
      result.inspected += 1
      guard info.st_size > 112, info.st_size <= 10_000_000, let header = readData(fd, 24),
        header.u64(0) == magic, header.u32(8) == 5
      else { continue }
      let len = Int(header.u32(12))
      guard (1...4096).contains(len), let key = readData(fd, len) else { continue }
      if !observing.isEmpty, let summary = variantDescription(key, observing) {
        let offset = 24 + len
        if lseek(fd, 0, SEEK_SET) != -1, let contents = readData(fd, Int(info.st_size)) {
          let format = coverageInfo(contents, bodyStart: offset, file: file)
          result.coverage[summary.0, default: []].append(summary.1 + " · " + format)
        }
        guard lseek(fd, off_t(offset), SEEK_SET) != -1 else { continue }
      }
      guard let slot = Slot(key: key) else { continue }
      result.recognized += 1
      guard let part = readData(fd, 32) else {
        result.skipped += 1
        continue
      }
      let storage = PNGStorage.identify(part) ?? .brotli
      guard lseek(fd, -24, SEEK_END) != -1, let footer = readData(fd, 24), footer.u64(0) == end
      else {
        result.skipped += 1
        continue
      }
      let budget =
        Int(info.st_size) - 24 - len - 48 - Int(footer.u32(16)) - (footer.u32(8) & 2 == 2 ? 32 : 0)
      guard budget >= 57, budget <= 8_000_000 else {
        result.skipped += 1
        continue
      }
      guard lseek(fd, off_t(24 + len + budget), SEEK_SET) != -1, let bodyEnd = readData(fd, 24),
        bodyEnd.u64(0) == end
      else {
        result.skipped += 1
        continue
      }
      let crc = bodyEnd.u32(8) & 1 == 1 ? bodyEnd.u32(12) : nil
      let shape: Shape
      if storage != .plain {
        let infoLength = Int(footer.u32(16))
        guard (1...256_000).contains(infoLength), let meta = readData(fd, infoLength),
          storage.matchesHeaders(meta), lseek(fd, off_t(24 + len), SEEK_SET) != -1,
          let stored = readData(fd, budget), let pixels = storage.decode(stored),
          let layout = Shape(pixels), layout.edge == slot.edge
        else {
          result.formats["unsupported data", default: 0] += 1
          result.skipped += 1
          continue
        }
        shape = layout
        result.formats[storage.code + " PNG", default: 0] += 1
      } else {
        let w = part.big(16)
        let h = part.big(20)
        guard w == slot.edge, h >= w, h % w == 0, h / w <= 300, h <= 32768, w * h <= 4_500_000
        else {
          result.skipped += 1
          continue
        }
        shape = Shape(edge: w, frames: h / w)
      }
      result.candidates.append(
        Candidate(
          file: file, keyHash: digest(key), slot: slot, shape: shape,
          keyLength: len, byteCount: budget, storage: storage, bodyCRC: crc))
    }
    if let ledger = try? Ledger() {
      for c in result.candidates where !result.prefillHosts.contains(c.slot.host) {
        if result.prefillHosts.count == Slot.hosts.count { break }
        if catalogue[c.slot.name] != nil && EmojiSizes.verifiedTemplate(c, journal: ledger) != nil {
          result.prefillHosts.insert(c.slot.host)
        }
      }
      // Inspect receipt matches only for previously swapped public PNGs.
      let keys = Set(ledger.records.keys.map { String($0.prefix(64)) })
      for c in result.candidates where keys.contains(c.keyHash) {
        if let entry = try? verifiedRead(c), let receipt = ledger.records[ledger.key(entry, entry.payload)] {
          result.receipts[c.keyHash] = receipt
          result.altered.insert(c.keyHash)
          let moving = receipt.stamp?.moving ?? (c.shape.frames > 1 ||
            (CGImageSourceCreateWithData(entry.png as CFData, nil).map { CGImageSourceGetCount($0) } ?? 0) > 1)
          if moving { result.moving.insert(c.keyHash) }
        }
      }
    }
    return result
  }
  private static func readData(_ fd: Int32, _ size: Int) -> Data? {
    var d = Data(count: size)
    let n = d.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, size) }
    return n == size ? d : nil
  }

  // Narrow, local-only report. No request URLs, headers, profile identifiers
  // or other material from the cache are written to the report.
  private static func variantDescription(_ key: Data, _ names: Set<String>) -> (String, String)? {
    guard key.range(of: Data(Slot.path.utf8)) != nil,
      let value = String(data: key, encoding: .utf8),
      let start = value.range(of: "https://", options: .backwards)
    else { return nil }
    let url = String(value[start.lowerBound...])
    guard let host = Slot.hosts.first(where: { url.hasPrefix("https://" + $0 + Slot.path) }) else {
      return nil
    }
    let rel = url.dropFirst(("https://" + host + Slot.path).count)
    let parts = rel.split(separator: "/", maxSplits: 1)
    guard parts.count == 2, names.contains(String(parts[0])), parts[1].hasPrefix("default/") else {
      return nil
    }
    let bits = parts[1].dropFirst(8).split(separator: "?", maxSplits: 1)
    guard let first = bits.first,
      first.range(of: #"^\d{1,3}([a-z0-9_]{0,20})\.(png|webp|gif)$"#, options: .regularExpression)
        != nil
    else { return nil }
    var version = "no tag"
    if bits.count == 2 {
      let query = String(bits[1])
      if query.range(
        of: #"^((v|ver|version|etag|hash|rev)=)?v?\d{1,5}$"#, options: .regularExpression) != nil
      {
        version = query
      } else {
        version = "other tag"
      }
    }
    return (
      String(parts[0]),
      String(first) + " · " + (host == Slot.hosts[0] ? "OneCDN" : "Office") + " · " + version
    )
  }

  private static func coverageInfo(_ bytes: Data, bodyStart: Int, file: URL) -> String {
    let footer = bytes.count - 24
    guard footer > bodyStart + 48, bytes.u64(footer) == end else { return "other layout" }
    let last = footer - (bytes.u32(footer + 8) & 2 == 2 ? 32 : 0)
    let first = last - Int(bytes.u32(footer + 16))
    guard first > bodyStart + 24, first < last, last - first <= 256_000 else {
      return "other metadata"
    }
    let meta = bytes.subdata(in: first..<last)
    let info = meta.split(separator: 0).compactMap {
      String(data: $0, encoding: .ascii)?.lowercased()
    }
    var result = [String]()
    for field in info {
      let clean = field.replacingOccurrences(of: " ", with: "")
      for coding in ["gzip", "br", "zstd", "deflate", "identity"]
      where clean == "content-encoding:" + coding { result.append(coding) }
      if clean.hasPrefix("content-md5:") { result.append("MD5") }
      if clean.hasPrefix("content-range:") { result.append("range") }
      if clean.hasPrefix("content-type:") && !clean.hasPrefix("content-type:image/png") {
        result.append("other type")
      }
      if clean.hasPrefix("content-length:")
        && clean != "content-length:" + String(first - 24 - bodyStart)
      {
        result.append("length differs")
      }
    }
    if let entry = try? Entry(bytes) {
      let color = entry.png[25] == 3 ? "indexed" : "RGB"
      let n =
        CGImageSourceCreateWithData(entry.png as CFData, nil).map { CGImageSourceGetCount($0) } ?? 0
      result.append("\(color) × \(n)")
      if EmojiSizes.Template(entry, file: file) != nil { result.append("six sizes") }
      if let plan = EmojiSizes.Template(entry, file: file), plan.variesByEncoding {
        result.append("encoding-aware")
      }
      if entry.pngLengths == nil {
        result.append("compact only")
        if let index = meta.range(of: Data("HTTP/".utf8))?.lowerBound {
          result.append("offset \(index)")
        }
      }
    } else {
      result.append("unsupported")
    }
    return result.joined(separator: " · ")
  }
}
struct Entry {
  let blob: Data
  let slot: Slot
  let keyHash: String
  let range: Range<Int>
  let shape: Shape
  let storage: PNGStorage
  let png: Data
  var payload: Data { blob.subdata(in: range) }
  init(_ raw: Data) throws {
    let invalid = SwapError.message("Entry changed or is not a complete Teams emoji PNG.")
    guard raw.count >= 112, raw.count <= 10_000_000, raw.u64(0) == Cache.magic, raw.u32(8) == 5
    else {
      throw invalid
    }
    let start = 24 + Int(raw.u32(12))
    let footer = raw.count - 24
    guard start <= 4120, start < footer, raw.u64(footer) == Cache.end else { throw invalid }
    let key = raw.subdata(in: 24..<start)
    guard let source = Slot(key: key) else { throw invalid }
    let flags = raw.u32(footer + 8)
    let shaLength = flags & 2 == 2 ? 32 : 0
    let metadataEnd = footer - shaLength
    let infoStart = metadataEnd - Int(raw.u32(footer + 16))
    let end = infoStart - 24
    guard flags <= 3, end >= start + 57, raw.u64(end) == Cache.end, raw.u32(end + 8) <= 1,
      raw.u32(end + 16) == 0
    else { throw invalid }
    if shaLength > 0 {
      guard raw[metadataEnd..<footer].elementsEqual(SHA256.hash(data: key)) else { throw invalid }
    }
    if flags & 1 == 1 {
      guard raw.subdata(in: infoStart..<metadataEnd).checksum == raw.u32(footer + 12) else {
        throw invalid
      }
    }
    let body = raw.subdata(in: start..<end)
    let coding = PNGStorage.identify(body) ?? .brotli
    guard body.count <= 8_000_000,
      raw.u32(end + 8) & 1 == 0 || body.checksum == raw.u32(end + 12),
      coding.matchesHeaders(raw.subdata(in: infoStart..<metadataEnd)),
      let image = coding.decode(body), let layout = Shape(image), layout.edge == source.edge,
      let src = CGImageSourceCreateWithData(image as CFData, nil),
      CGImageSourceGetType(src) as String? == "public.png",
      CGImageSourceCreateImageAtIndex(src, 0, nil) != nil
    else { throw invalid }
    blob = raw
    slot = source
    keyHash = digest(key)
    range = start..<end
    shape = layout
    storage = coding
    png = image
  }
  func replacingPNG(_ data: Data) throws -> Data {
    try replacingPayload(storage.wrapPNG(data, length: range.count))
  }
  var pngLengths: PNGLengths? {
    let last = blob.count - 24 - (blob.u32(blob.count - 16) & 2 == 2 ? 32 : 0)
    let info = blob.subdata(in: (range.upperBound + 24)..<last)
    guard let layout = PNGLengths(info, length: range.count, storage: storage),
      layout.replacingLength(with: range.count) == info
    else { return nil }
    return layout
  }
  func replacingPayload(_ data: Data) throws -> Data {
    guard let decoded = storage.decode(data), Shape(decoded) == shape else {
      throw SwapError.message("Replacement does not fit the slot.")
    }
    var bytes = blob
    bytes.replaceSubrange(range, with: data)
    let pos = range.lowerBound + data.count
    if bytes.u32(pos + 8) & 1 == 1 {
      bytes.setLittle(pos + 12, data.checksum)
    }
    if data.count != range.count {
      guard let lengths = pngLengths else {
        throw SwapError.message("Unsupported PNG length metadata.")
      }
      let info = lengths.replacingLength(with: data.count)
      guard let resized = PNGLengths(info, length: data.count, storage: storage),
        resized.replacingLength(with: range.count) == lengths.data
      else { throw SwapError.message("Cannot verify reversible image sizing.") }
      let first = pos + 24
      bytes.replaceSubrange(first..<(first + lengths.data.count), with: info)
      let footer = bytes.count - 24
      bytes.setLittle(footer + 16, UInt32(info.count))
      if bytes.u32(footer + 8) & 1 == 1 { bytes.setLittle(footer + 12, info.checksum) }
    }
    let check = try Entry(bytes)
    guard check.payload == data, check.storage == storage, check.keyHash == keyHash,
      check.slot == slot, check.shape == shape, check.range.lowerBound == range.lowerBound
    else {
      throw SwapError.message("Could not verify the replacement.")
    }
    return bytes
  }
}
