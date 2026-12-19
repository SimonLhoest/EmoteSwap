#if EMOTESWAP_TEST
  import CryptoKit
  import Foundation
  import ImageIO

  func testFullColor() throws {
    let dir = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Resources")
    let original = try Artwork(Data(contentsOf: dir.appendingPathComponent("cheers.png")))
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
