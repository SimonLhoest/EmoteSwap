import CryptoKit
import Darwin
import Foundation

// Prepare catalogue PNGs only within an observed public Teams emoji partition.
enum EmojiSizes {
  static let widths = [100, 50, 60, 40, 30, 20]

  struct Template {
    let entry: Entry
    private(set) var key: Data
    private(set) var sizes: Range<Int>
    private(set) var name: String
    private(set) var frames: Int
    let version: String
    let layout: PNGLengths
    // Chromium stores the request variant separately from the response headers.
    // Keep its matching public selector. Never propagate arbitrary header values.
    private(set) var variesByEncoding = false
    private(set) var publicOrigin = false

    init?(_ source: Entry, file: URL) {
      let slot = source.slot
      guard widths.contains(slot.edge), source.shape.edge == slot.edge,
        slot.animated && source.shape.frames > 1 || !slot.animated && source.shape.frames == 1,
        slot.variant == "\(slot.edge)" + (slot.animated ? "_anim_f.png" : "_f.png"),
        let info = source.pngLengths
      else { return nil }
      #if !EMOTESWAP_TEST
        guard catalogue[slot.name] != nil else { return nil }
      #endif
      let k = source.blob.subdata(in: 24..<source.range.lowerBound)
      guard k.allSatisfy({ (32...126).contains($0) }), let text = String(data: k, encoding: .ascii),
        let start = text.range(of: "https://", options: .backwards)
      else { return nil }
      let prefix = "https://" + slot.host + Slot.path + slot.name + "/default/"
      let resource = String(text[start.lowerBound...])
      let path = prefix + slot.variant
      guard resource.hasPrefix(path),
        String(resource.dropFirst(path.utf8.count)).range(
          of: #"^\?v=v[0-9]{1,5}\z"#, options: .regularExpression) != nil,
        Self.fileName(k) == file.lastPathComponent, Self.headerCheck(k) == source.blob.u32(16)
      else { return nil }
      // Only publicly cacheable successful PNG responses qualify.
      let fields = info.data[info.start..<info.end].split(separator: 0)
      var isPublic = false
      for field in fields {
        guard let line = String(data: field, encoding: .ascii)?.lowercased() else { return nil }
        let pair = line.split(separator: ":", maxSplits: 1)
        if pair.count != 2 { continue }
        switch pair[0] {
        case "cache-control":
          let tokens = pair[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
          if tokens.contains(where: {
            $0.hasPrefix("private") || $0 == "no-store" || $0 == "no-cache"
          }) {
            return nil
          }
          if tokens.contains("public") { isPublic = true }
        case "set-cookie", "www-authenticate", "proxy-authenticate", "location",
          "authentication-info",
          "authorization", "cookie", "content-location", "signature", "signature-input":
          return nil
        case "vary":
          guard !variesByEncoding, pair[1].trimmingCharacters(in: .whitespaces) == "accept-encoding"
          else { return nil }
          variesByEncoding = true
        case "access-control-allow-origin":
          guard !publicOrigin, pair[1].trimmingCharacters(in: .whitespaces) == "*" else { return nil }
          publicOrigin = true
        default: break
        }
      }
      guard isPublic else { return nil }
      let offset = k.count - resource.utf8.count + prefix.utf8.count
      let digits = offset..<(offset + String(slot.edge).utf8.count)
      guard k[digits].elementsEqual(String(slot.edge).utf8) else { return nil }
      name = slot.name
      frames = source.shape.frames
      version = String(resource.dropFirst(path.utf8.count + 3))
      entry = source
      sizes = digits
      key = k
      layout = info
    }

    func assigned(_ id: String, frames: Int, version: String) -> Template? {
      guard catalogue[id] != nil, (1...300).contains(frames),
        version.range(of: #"^v[0-9]{1,5}\z"#, options: .regularExpression) != nil,
        let split = key.range(of: Data(Slot.path.utf8), options: .backwards)
      else { return nil }
      var copy = self
      copy.name = id
      copy.frames = frames
      copy.key = Data(key[..<split.upperBound]) + Data((id + "/default/").utf8)
      copy.sizes = copy.key.count..<(copy.key.count + 2)
      copy.key.append(contentsOf: ("50" + (frames > 1 ? "_anim" : "") + "_f.png?v=" + version).utf8)
      guard let check = Slot(key: copy.key), check.name == id, check.host == entry.slot.host else { return nil }
      return copy
    }

    // Generated images have their own lengths and no donor validators.
    private func metadata(_ length: Int) -> Data {
      var data = layout.data.subdata(in: 0..<layout.start)
      let coding = entry.storage == .plain ? "" : "content-encoding: " + (entry.storage == .gzip ? "gzip" : "br") + "\0"
      let vary = variesByEncoding ? "vary: accept-encoding\0" : ""
      let origin = publicOrigin ? "access-control-allow-origin: *\0" : ""
      data.append(contentsOf: ("HTTP/1.1 200 OK\0content-type: image/png\0" + coding + vary + origin
        + "cache-control: public, max-age=31536000\0content-length: \(length)\0\0").utf8)
      data.setLittle(layout.start - 4, UInt32(data.count - layout.start))
      while data.count % 4 != 0 { data.append(0) }
      data.append(layout.data[layout.aligned...])
      data.setLittle(0, UInt32(data.count - 4))
      return data
    }

    // Chromium Simple Cache's existing non-security file identifiers.
    static func fileName(_ key: Data) -> String {
      String(format: "%016llx_0", Data(Insecure.SHA1.hash(data: key)).u64(0))
    }
    // SuperFastHash for the ASCII public emoji cache key. Confirm the
    // installed format against the real sibling before using it.
    static func headerCheck(_ key: Data) -> UInt32 {
      func half(_ i: Int) -> UInt32 { UInt32(key[i]) | (UInt32(key[i + 1]) << 8) }
      var hash = UInt32(key.count)
      var i = 0
      while i + 4 <= key.count {
        hash &+= half(i)
        let tmp = (half(i + 2) << 11) ^ hash
        hash = (hash << 16) ^ tmp
        hash &+= hash >> 11
        i += 4
      }
      switch key.count - i {
      case 1:
        hash &+= UInt32(key[i])
        hash ^= hash << 10
        hash &+= hash >> 1
      case 2:
        hash &+= half(i)
        hash ^= hash << 11
        hash &+= hash >> 17
      case 3:
        hash &+= half(i)
        hash ^= hash << 16
        hash ^= UInt32(key[i + 2]) << 18
        hash &+= hash >> 11
      default: break
      }
      hash ^= hash << 3
      hash &+= hash >> 5
      hash ^= hash << 4
      hash &+= hash >> 17
      hash ^= hash << 25
      hash &+= hash >> 6
      return hash
    }

    private func variant(_ width: Int) throws -> Data {
      guard widths.contains(width) else { throw SwapError.message("Unknown emoji resolution.") }
      var sibling = key
      sibling.replaceSubrange(sizes, with: String(width).utf8)
      guard let target = Slot(key: sibling), target.name == name,
        target.animated == (frames > 1), target.edge == width
      else { throw SwapError.message("Different emoji or version.") }
      return sibling
    }
    func fileName(_ width: Int) throws -> String { Self.fileName(try variant(width)) }

    func make(_ width: Int, artwork: Artwork, animated: Bool) throws -> (Entry, Int) {
      let sibling = try variant(width)
      let shape = Shape(edge: width, frames: frames)
      let rendered = try artwork.fullColor(for: shape, animate: animated)
      let payload = try entry.storage.wrapPNG(rendered.png)
      let source = entry.blob
      var data = source.subdata(in: 0..<24)
      data.setLittle(12, UInt32(sibling.count))
      data.setLittle(16, Self.headerCheck(sibling))
      data.append(sibling)
      data.append(payload)
      let end = entry.range.upperBound
      var bodyEnd = source.subdata(in: end..<(end + 24))
      if bodyEnd.u32(8) & 1 == 1 { bodyEnd.setLittle(12, payload.checksum) }
      data.append(bodyEnd)
      let meta = metadata(payload.count)
      data.append(meta)
      var tail = source.subdata(in: (source.count - 24)..<source.count)
      if tail.u32(8) & 2 == 2 { data.append(contentsOf: SHA256.hash(data: sibling)) }
      if tail.u32(8) & 1 == 1 { tail.setLittle(12, meta.checksum) }
      tail.setLittle(16, UInt32(meta.count))
      data.append(tail)
      let fresh = try Entry(data)
      guard fresh.slot.name == name, fresh.shape == shape, fresh.png == rendered.png,
        fresh.pngLengths != nil, fresh.keyHash == digest(sibling)
      else { throw SwapError.message("Could not verify the new image size.") }
      return (fresh, rendered.steps)
    }
  }

  private static func vacant(_ file: URL) -> Bool {
    let stem = String(file.path.dropLast(1))
    var info = stat()
    for suffix in ["0", "1", "s"] {
      guard lstat(stem + suffix, &info) == -1, errno == ENOENT else { return false }
    }
    return true
  }

  // Report and installation must agree on which public hosts support
  // prefill, even if every image for a particular slot was evicted.
  static func verifiedTemplate(_ c: Candidate, journal: Ledger) -> Template? {
    guard let source = try? verifiedRead(c, checkScan: true), !journal.wasAdded(source),
      let template = Template(source, file: c.file),
      let original = try? (journal.original(source) ?? source.payload),
      template.layout.matchesOriginal(original, storage: source.storage)
    else { return nil }
    return template
  }

  static func fill(
    folder: URL, slots: [Candidate], choices: [String: Mapping], shared: ShelfIndex?,
    journal: inout Ledger, result: inout Outcome, progress: (Int, Int) -> Void
  ) throws {
    let directory = try Cache.validateFolder(folder)
    let existing = Dictionary(grouping: slots.filter { choices[$0.slot.name] != nil }, by: { $0.file.lastPathComponent })
    var considered = Set<String>()
    var addedBytes = 0
    let active = choices.filter { $0.value.valid && catalogue[$0.key] != nil }
    var seeds = [String: (Candidate, Template)]()
    var versions = [String: String]()
    var plans = [(Candidate, Template, Mapping)]()
    for c in slots.sorted(by: { $0.shape.edge > $1.shape.edge }) {
      let host = c.slot.host
      guard choices[c.slot.name] != nil || (seeds[host] == nil && !active.isEmpty) else { continue }
      guard !teamsRunning() else { throw SwapError.message("Quit Teams to finish preparing sizes.") }
      guard Cache.entryName(c.file.lastPathComponent),
        c.file.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
        let template = verifiedTemplate(c, journal: journal)
      else { continue }
      if catalogue[c.slot.name] != nil && seeds[host] == nil { seeds[host] = (c, template) }
      if let map = choices[c.slot.name], map.valid {
        versions[host + "/" + map.id] = template.version
        plans.append((c, template, map))
      }
    }
    for host in Slot.hosts {
      guard let (c, seed) = seeds[host] else { continue }
      for id in active.keys.sorted() {
        guard let item = catalogue[id], let map = active[id],
          let tag = versions[host + "/" + id] ?? item.version else { continue }
        for count in Set([1, item.frames]).sorted() {
          if let template = seed.assigned(id, frames: count, version: tag) {
            plans.append((c, template, map))
          }
        }
      }
    }
    for (i, plan) in plans.enumerated() {
      progress(i, plans.count)
      let (c, template, map) = plan
      let source = template.entry
      let group = try template.fileName(100)
      guard considered.insert(group).inserted else { continue }
      var art: Artwork?
      for edge in widths {
        let name = try template.fileName(edge)
        let target = directory.appendingPathComponent(name)
        guard Cache.entryName(name) else { continue }
        // Older versions dropped Vary when preparing sizes. Only rebuild a
        // generated image if its exact installed payload has a local receipt.
        var prior: Entry?
        if !vacant(target) {
          guard let seen = existing[name]?.first, seen.file.standardizedFileURL == target.standardizedFileURL,
            let old = try? verifiedRead(seen, checkScan: true), journal.wasAdded(old),
            let oldPlan = Template(old, file: target),
            old.shape.frames == template.frames,
            (template.variesByEncoding && !oldPlan.variesByEncoding)
              || (template.publicOrigin && !oldPlan.publicOrigin)
          else { continue }
          prior = old
        }
        do {
          if art == nil { art = try Artwork(map.read(fullQuality: true)) }
          guard let artwork = art else { throw SwapError.message("Missing image.") }
          let (fresh, frames) = try autoreleasepool {
            try template.make(edge, artwork: artwork, animated: map.animate)
          }
          guard addedBytes + fresh.blob.count <= 256_000_000, result.prepared < 600 else {
            result.skipped.append("Extra sizes deferred until the next install.")
            return
          }
          func writable() -> Bool {
            guard let prior else { return vacant(target) }
            guard prior.keyHash == fresh.keyHash, let seen = existing[name]?.first else { return false }
            return (try? verifiedRead(seen, checkScan: true).blob) == prior.blob
          }
          guard !teamsRunning(), writable(), try verifiedRead(c).blob == source.blob else {
            throw SwapError.message("Source changed during install.")
          }
          let owner = shared?.items[map.id]?.mapping != nil ? shared?.uuid : nil
          try journal.recordAdded(fresh, library: owner,
            stamp: RenderStamp(map, fullQuality: true, moving: frames > 1, compact: false))
          guard !teamsRunning(), writable() else {
            throw SwapError.message("Teams reopened or added this size.")
          }
          try fresh.blob.write(to: target, options: prior == nil ? .withoutOverwriting : .atomic)
          if prior != nil { result.rebuilt.insert(fresh.keyHash) }
          let candidate = Candidate(
            file: target, keyHash: fresh.keyHash, slot: fresh.slot, shape: fresh.shape,
            keyLength: fresh.range.lowerBound - 24, byteCount: fresh.range.count,
            storage: fresh.storage, bodyCRC: fresh.payload.checksum)
          guard try verifiedRead(candidate, checkScan: true).blob == fresh.blob else {
            throw SwapError.message("New image could not be verified.")
          }
          addedBytes += fresh.blob.count
          result.missing.removeAll { $0 == map.id }
          result.changed += 1
          result.full += 1
          result.prepared += 1
          if frames > 1 { result.animated += 1 }
          result.details.append(
            candidate.description + " · prepared · full color · \(frames) frames")
        } catch {
          result.skipped.append(map.id + " \(edge)px · unable to prepare this size")
        }
      }
    }
  }
}
