#if EMOTESWAP_TEST
  import CryptoKit
  import Foundation
  import ImageIO

  func testFullColor() throws {
    let dir = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Resources")
    let original = try Artwork(Data(contentsOf: dir.appendingPathComponent("cheers.png")))
    precondition(Artwork.playbackDelays([10, 30, 30]) == [11, 29, 30])
    precondition(Artwork.playbackDelays([10, 10]) == [11, 11])
    let movie = try Artwork(Data(contentsOf: dir.appendingPathComponent("wow.gif")))
    for edge in EmojiSizes.widths {
      let shape = Shape(edge: edge, frames: 1)
      let native = try original.fullColor(for: shape, animate: false).png
      let png = try movie.fullColor(for: shape, animate: true)
      let readBack = try Artwork(png.png)
      precondition(
        png.steps == 12 && readBack.count == movie.count && png.palette == 0 && png.png[25] == 6)
      for (x, y) in zip(readBack.stops, movie.stops) { precondition(abs(x - y) < 0.002) }
      for storage in [PNGStorage.plain, .gzip, .brotli] {
        let base = try storage.wrapPNG(native)
        let new = try storage.wrapPNG(png.png)
        let checksum = Data(Insecure.MD5.hash(data: base)).base64EncodedString()
        func headers(_ check: String?, _ coding: String) -> Data {
          var fields =
            "HTTP/1.1 200 OK\0content-type: image/png\0cache-control: public, max-age=1200\0"
          if let check { fields += "content-md5: \(check)\0" }
          if !coding.isEmpty { fields += "content-encoding: \(coding)\0" }
          fields += "content-length: \(base.count)\0\0"
          var raw = Data(count: 40)
          raw.setLittle(36, UInt32(fields.utf8.count))
          raw.append(Data(fields.utf8))
          while raw.count % 4 != 0 { raw.append(0) }
          raw.append(Data(repeating: 1, count: 36))
          raw.setLittle(0, UInt32(raw.count - 4))
          return raw
        }
        for hash in [nil, checksum] {
          let info = headers(hash, storage.code)
          let meta = PNGLengths(info, length: base.count, storage: storage)!
          precondition(
            storage.decode(new) == png.png && meta.matchesOriginal(base, storage: storage))
          if hash != nil { precondition(!meta.matchesOriginal(new, storage: storage)) }
          let next = meta.replacingLength(with: new.count)
          let again = PNGLengths(next, length: new.count, storage: storage)!
          precondition(again.replacingLength(with: base.count) == info)
        }
        if storage == .brotli {
          precondition(storage.decode(Data(new.dropLast(4))) == nil)
          precondition(storage.decode(new + Data([0])) == nil)
          precondition(!storage.matchesHeaders(headers(nil, "gzip")))
        }
      }
    }
    print(
      "All six resolutions, animation delays, plain, gzip, Brotli, original Office checksums and reversible lengths passed."
    )
  }
#endif

#if EMOTESWAP_TEST
  func testPreparedVariants(in dir: URL) throws {
    let source = try Artwork(Data(contentsOf: URL(fileURLWithPath: "Resources/cheers.png")))
    let movie = try Data(contentsOf: URL(fileURLWithPath: "Resources/wow.gif"))
    let map = try Mapping.store("stone", "animated", movie)
    let vary = "Vary: Accept-Encoding\0Access-Control-Allow-Origin: *\0"
    func place(_ id: String, _ host: String, _ width: Int, _ frames: Int, _ headers: String) throws -> (URL, Data) {
      let png = try source.fullColor(for: Shape(edge: width, frames: frames), animate: false).png
      let raw = publicFixture(name: id, host: host, source: png, edge: width,
                              animated: frames > 1, fields: headers, version: "v13")
      let entry = try Entry(raw)
      let path = dir.appendingPathComponent(EmojiSizes.Template.fileName(raw.subdata(in: 24..<entry.range.lowerBound)))
      try raw.write(to: path, options: .atomic)
      return (path,raw)
    }
    func apply(_ undo: Bool = false) throws -> Outcome {
      try change(folder: dir, slots: Cache.scan(folder: dir).candidates, maps: [map], restore: undo) { _,_ in }
    }
    // Simulate 2.8's generated headers, then Teams fetching two actual originals.
    for host in Slot.hosts { _ = try place("plunger", host, 60, 1, "") }
    let prepared = try apply()
    precondition(prepared.prepared == 24 && prepared.skipped.isEmpty)
    var originals = [(URL,Data)]()
    for host in Slot.hosts { originals.append(try place("plunger", host, 60, 1, vary)) }
    originals.append(try place("stone", Slot.hosts[1], 50, 1, vary))
    originals.append(try place("stone", Slot.hosts[0], 100, 72, vary))
    let incomplete = try Cache.scan(folder: dir)
    let rows = incomplete.candidates.filter { $0.slot.name == "stone" }
    precondition(incomplete.altered.count == 22 && incomplete.missingVariants(rows, id: "stone") == 2)
    let fixed = try apply()
    precondition(fixed.rebuilt.count == 22 && fixed.changed == 24 && fixed.skipped.isEmpty)
    let complete = try Cache.scan(folder: dir)
    precondition(complete.altered.count == 24 && complete.moving.count == 24)
    precondition(complete.missingVariants(rows, id: "stone") == 0)
    for c in complete.candidates where c.slot.name == "stone" {
      let e = try verifiedRead(c)
      let plan = EmojiSizes.Template(e, file: c.file)
      precondition(plan?.variesByEncoding == true && plan?.publicOrigin == true)
    }
    let same = try apply()
    precondition(same.changed == 0 && same.identical == 24)
    let restored = try apply(true)
    precondition(restored.changed == 24 && restored.skipped.isEmpty)
    for (url,raw) in originals {
      let result = try Data(contentsOf: url)
      precondition(result == raw)
      try fm.removeItem(at: url)
    }
    let disallowed = try place("plunger", Slot.hosts[0], 60, 1, "vary: Cookie\0")
    let skipped = try apply()
    precondition(skipped.changed == 0 && skipped.prepared == 0)
    try fm.removeItem(at: disallowed.0)
    print("Both hosts, 22 legacy sizes, Office draft, standalone strip, Vary, repeat and restore passed.")
  }
#endif
