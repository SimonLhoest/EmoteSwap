import CoreGraphics
import Foundation
import ImageIO
import zlib

enum SwapError: LocalizedError {
  case message(String)
  var errorDescription: String? {
    if case .message(let s) = self { return s }
    return nil
  }
}
extension Data {
  func u32(_ i: Int) -> UInt32 {
    withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i, as: UInt32.self).littleEndian }
  }
  func u64(_ i: Int) -> UInt64 {
    withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i, as: UInt64.self).littleEndian }
  }
  func big(_ i: Int) -> Int { Int(u32(i).byteSwapped) }
  mutating func pushBE(_ n: Int) {
    var x = UInt32(n).bigEndian
    Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
  }
  mutating func chunk(_ name: String, _ body: Data) {
    pushBE(body.count)
    let bytes = Data(name.utf8) + body
    append(bytes)
    pushBE(Int(bytes.checksum))
  }
  var checksum: UInt32 {
    withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(count))) }
  }
  func deflate() throws -> Data {
    var needed = compressBound(UInt(count))
    var out = Data(count: Int(needed))
    let status = out.withUnsafeMutableBytes { b in
      withUnsafeBytes { a in
        compress2(
          b.bindMemory(to: UInt8.self).baseAddress, &needed,
          a.bindMemory(to: UInt8.self).baseAddress,
          UInt(count), 9)
      }
    }
    guard status == Z_OK else { throw SwapError.message("PNG compression failed.") }
    out.count = Int(needed)
    return out
  }
}
let signature = Data([137, 80, 78, 71, 13, 10, 26, 10])
struct Shape: Hashable {
  let edge: Int
  let frames: Int
  var height: Int { edge * frames }
  init(edge: Int, frames: Int) {
    self.edge = edge
    self.frames = frames
  }
  init?(_ bytes: Data) {
    guard bytes.count >= 57, bytes.starts(with: signature), bytes.big(8) == 13,
      bytes[12..<16].elementsEqual("IHDR".utf8),
      bytes.suffix(8).elementsEqual([73, 69, 78, 68, 174, 66, 96, 130])
    else { return nil }
    edge = bytes.big(16)
    let h = bytes.big(20)
    guard (8...256).contains(edge), h >= edge, h % edge == 0, h / edge <= 300, h <= 32768,
      h * edge <= 4_500_000
    else { return nil }
    frames = h / edge
  }
}
struct Artwork {
  let source: CGImageSource
  let count: Int
  let stops: [Double]
  let duration: Double
  init(_ data: Data) throws {
    guard data.count <= 16_000_000, let s = CGImageSourceCreateWithData(data as CFData, nil),
      let type = CGImageSourceGetType(s) as String?,
      ["public.png", "com.compuserve.gif", "public.jpeg", "org.webmproject.webp", "public.heic"]
        .contains(
          type)
    else { throw SwapError.message("Choose a PNG, JPEG, GIF, HEIC or WebP under 16 MB.") }
    let n = CGImageSourceGetCount(s)
    guard (1...300).contains(n) else {
      throw SwapError.message("Choose an image with 1–300 frames.")
    }
    var times = [Double]()
    var time = 0.0
    var pixels = 0
    for i in 0..<n {
      let attrs = CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [String: Any]
      guard let w = attrs?["PixelWidth"] as? Int, let h = attrs?["PixelHeight"] as? Int,
        (1...8192).contains(w), (1...8192).contains(h)
      else { throw SwapError.message("Unsupported image dimensions.") }
      pixels += w * h
      guard pixels <= 90_000_000 else {
        throw SwapError.message("Please resize this animation before importing it.")
      }
      var delay = 0.10
      for key in ["{GIF}", "{PNG}", "{WebP}"] {
        if let info = attrs?[key] as? [String: Any],
          let seconds = (info["UnclampedDelayTime"] ?? info["DelayTime"]) as? Double,
          seconds >= 0.01
        {
          delay = min(seconds, 10)
        }
      }
      time += delay
      times.append(time)
    }
    source = s
    count = n
    duration = time
    stops = times.map { $0 / time }
  }
  func raster(_ edge: Int, _ index: Int) throws -> [UInt8] {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: edge * 2,
      kCGImageSourceShouldCache: false,
    ]
    guard let img = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    else {
      throw SwapError.message("Unable to read an image frame.")
    }
    var rgba = [UInt8](repeating: 0, count: edge * edge * 4)
    let ratio = CGFloat(edge) / CGFloat(max(img.width, img.height))
    let w = max(1, (ratio * CGFloat(img.width)).rounded())
    let h = max(1, (ratio * CGFloat(img.height)).rounded())
    try rgba.withUnsafeMutableBytes { buf in
      guard
        let ctx = CGContext(
          data: buf.baseAddress, width: edge, height: edge, bitsPerComponent: 8,
          bytesPerRow: edge * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue)
      else { throw SwapError.message("Cannot allocate the preview.") }
      ctx.interpolationQuality = .high
      ctx.draw(
        img,
        in: CGRect(
          x: floor((CGFloat(edge) - w) / 2), y: floor((CGFloat(edge) - h) / 2), width: w, height: h)
      )
    }
    return rgba
  }
  // Export only freshly rendered pixels and timing. Discard EXIF, GPS,
  // comments, original filenames and other source-file properties.
  func portablePNG(animate: Bool, edge: Int = 160, frameLimit: Int = 72, strip: Int = 1) throws
    -> Data
  {
    guard (8...256).contains(edge), (1...300).contains(strip), (1...300).contains(frameLimit),
      edge * strip <= 32768, edge * edge * strip <= 4_500_000
    else { throw SwapError.message("Image size unsupported.") }
    let frameCount = animate && strip == 1 ? min(count, frameLimit) : 1
    var delays = [Int]()
    let bytes = NSMutableData()
    guard
      let output = CGImageDestinationCreateWithData(
        bytes as CFMutableData, "public.png" as CFString, frameCount, nil)
    else {
      throw SwapError.message("Could not start a PNG export.")
    }
    if frameCount > 1 {
      CGImageDestinationSetProperties(
        output, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
    }
    let layout = Shape(edge: edge, frames: strip)
    for i in 0..<frameCount {
      try autoreleasepool {
        let keepTiming = frameCount == count
        let sourceIndex =
          keepTiming
          ? i : (stops.firstIndex(where: { $0 > Double(i) / Double(frameCount) }) ?? count - 1)
        let delay =
          keepTiming
          ? duration * (stops[i] - (i > 0 ? stops[i - 1] : 0)) : duration / Double(frameCount)
        let milliseconds = Int((delay * 1000).rounded())
        delays.append(min(65535, max(10, milliseconds)))
        let rgba =
          strip > 1
          ? try sheet(layout, steps: animate ? strip : 1)
          : try raster(edge, sourceIndex)
        let info = CGBitmapInfo(
          rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
        )
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
          let image = CGImage(
            width: edge, height: layout.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: edge * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else {
          throw SwapError.message("Could not render a pack image.")
        }
        let options: CFDictionary? =
          frameCount > 1
          ? [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: max(0.01, delay)]]
            as CFDictionary : nil
        CGImageDestinationAddImage(output, image, options)
      }
    }
    guard CGImageDestinationFinalize(output), bytes.length <= 16_000_000,
      let image = CGImageSourceCreateWithData(bytes as CFData, nil),
      CGImageSourceGetCount(image) == frameCount
    else { throw SwapError.message("Export failed. Try a shorter animation.") }
    var outputBytes = bytes as Data
    // ImageIO rounds some 20ms and 40ms delays down to 19ms and 39ms.
    // Record rational millisecond delays, including variable-length holds.
    if frameCount > 1 {
      // Some image players turn a 10 ms frame into a 100 ms hold.
      // Keep the intended loop length by borrowing from longer holds.
      delays = Self.playbackDelays(delays)
      var i = 8
      var frame = 0
      while i + 12 <= outputBytes.count {
        let n = outputBytes.big(i)
        guard i + 12 + n <= outputBytes.count else { throw SwapError.message("Invalid PNG chunk.") }
        if outputBytes.big(i + 4) == 0x6663_544c {
          guard n == 26, frame < frameCount else {
            throw SwapError.message("Unexpected PNG timing.")
          }
          var timing = Data()
          timing.pushBE((delays[frame] << 16) | 1000)
          outputBytes.replaceSubrange((i + 28)..<(i + 32), with: timing)
          var checksum = Data()
          checksum.pushBE(Int(outputBytes.subdata(in: (i + 4)..<(i + 8 + n)).checksum))
          outputBytes.replaceSubrange((i + 8 + n)..<(i + 12 + n), with: checksum)
          frame += 1
        }
        i += 12 + n
      }
      guard frame == frameCount, i == outputBytes.count else {
        throw SwapError.message("Incomplete animation.")
      }
    }
    return outputBytes
  }

  // Keep source timing and millions of colors. Only square slots play an
  // APNG. Teams controls playback time for native vertical sprite sheets.
  func fullColor(for shape: Shape, animate: Bool) throws -> Rendered {
    let steps = animate ? (shape.frames == 1 ? count : min(count, shape.frames)) : 1
    let pixels = shape.edge * shape.edge * (shape.frames == 1 ? steps : shape.frames)
    guard pixels <= 4_500_000 else {
      throw SwapError.message("Animation too large for full quality.")
    }
    let data = try portablePNG(
      animate: animate, edge: shape.edge, frameLimit: 300, strip: shape.frames)
    let n = shape.frames > 1 ? 1 : steps
    guard data.count <= 7_950_000, Shape(data) == shape, [2, 6].contains(data[25]),
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetCount(source) == n,
      (0..<n).allSatisfy({ CGImageSourceCreateImageAtIndex(source, $0, nil) != nil })
    else { throw SwapError.message("Full-quality PNG did not pass verification.") }
    return Rendered(png: data, steps: steps, palette: 0)
  }
  static func playbackDelays(_ delays: [Int]) -> [Int] {
    var adjusted = delays.map { max(11, $0) }
    var excess = adjusted.reduce(0, +) - delays.reduce(0, +)
    for i in adjusted.indices where excess > 0 {
      let amount = min(adjusted[i] - 11, excess)
      adjusted[i] -= amount
      excess -= amount
    }
    return adjusted
  }

  // Teams plays a vertical strip at the catalogue rate (24 fps). Repeat
  // short clips a whole number of times so the wrap is seamless. A long
  // clip still gets one complete pass. Use the actual per-frame holds.
  func spriteIndices(frames: Int, steps: Int) -> [Int] {
    guard steps > 1, count > 1 else { return Array(repeating: 0, count: frames) }
    let loops = max(1, min(frames / 2, Int((Double(frames) / (24 * duration)).rounded())))
    return (0..<frames).map { tick in
      let sample = (tick * loops % frames) * steps / frames
      let phase = Double(sample) / Double(steps)
      return stops.firstIndex(where: { $0 > phase + 1e-10 }) ?? count - 1
    }
  }
  func sheet(_ shape: Shape, steps: Int) throws -> [UInt8] {
    var all = [UInt8]()
    var last = -1
    var tile = [UInt8]()
    all.reserveCapacity(shape.height * shape.edge * 4)
    for idx in spriteIndices(frames: shape.frames, steps: steps) {
      if idx != last {
        tile = try raster(shape.edge, idx)
        last = idx
      }
      all.append(contentsOf: tile)
    }
    return all
  }
}

// Make a small indexed PNG to stay inside the byte budget of each original.
// Palette splitting operates on premultiplied components to protect edges.
private struct Bin {
  var count = 0, sum = SIMD4<Int>(repeating: 0)
  var center: SIMD4<Int> { sum / (SIMD4<Int>(repeating: max(1, count))) }
  mutating func add(_ pixel: SIMD4<Int>) {
    count += 1
    sum &+= pixel
  }
}
private struct Block {
  var ids: [Int]
  let axis: Int
  let weight: Double
  let center: SIMD4<Int>
  init(_ ids: [Int], _ bins: [Bin]) {
    self.ids = ids
    var lo = SIMD4<Int>(repeating: 255)
    var hi = SIMD4<Int>(repeating: 0)
    var sum = SIMD4<Int>(repeating: 0)
    var total = 0
    for id in ids {
      let bin = bins[id]
      let point = bin.center
      for j in 0..<4 {
        lo[j] = min(lo[j], point[j])
        hi[j] = max(hi[j], point[j])
      }
      sum &+= bin.sum
      total += bin.count
    }
    let spread = hi &- lo
    let dim = (0..<4).max(by: { spread[$0] < spread[$1] }) ?? 0
    axis = dim
    weight = ids.count > 1 ? Double(spread[dim]) * sqrt(Double(total)) : 0
    center = sum / SIMD4<Int>(repeating: max(total, 1))
  }
  func split(_ bins: [Bin]) -> (Block, Block) {
    let sorted = ids.sorted { bins[$0].center[axis] < bins[$1].center[axis] }
    let mid = min(
      sorted.count - 1, max(1, sorted.partitioningIndex { bins[$0].center[axis] > center[axis] }))
    return (Block(Array(sorted[..<mid]), bins), Block(Array(sorted[mid...]), bins))
  }
}
extension Array {
  fileprivate func partitioningIndex(_ predicate: (Element) -> Bool) -> Int {
    firstIndex(where: predicate) ?? count
  }
}
private struct Indexed {
  let ids: [Int], bins: [Bin], transparent: Int?
  init(_ rgba: [UInt8]) {
    var lookup = [Int: Int]()
    var hist = [Bin]()
    var indexes = [Int]()
    var clear: Int?
    indexes.reserveCapacity(rgba.count / 4)
    for i in stride(from: 0, to: rgba.count, by: 4) {
      let pixel = SIMD4<Int>(Int(rgba[i]), Int(rgba[i + 1]), Int(rgba[i + 2]), Int(rgba[i + 3]))
      let hash = (pixel.x >> 3) << 15 | (pixel.y >> 3) << 10 | (pixel.z >> 3) << 5 | (pixel.w >> 3)
      let slot = lookup[hash] ?? hist.count
      if slot == hist.count {
        lookup[hash] = slot
        hist.append(Bin())
      }
      if hash == 0 { clear = slot }
      indexes.append(slot)
      hist[slot].add(pixel)
    }
    ids = indexes
    bins = hist
    transparent = clear
  }
  func variants(_ counts: [Int], _ use: ([UInt8], Data, Data) throws -> Data?) throws -> Data? {
    let candidates = bins.indices.filter { $0 != transparent }
    guard !candidates.isEmpty else { throw SwapError.message("The image is fully transparent.") }
    var blocks = [Block(candidates, bins)]
    var levels = [Int: [Block]]()
    let offset = transparent == nil ? 0 : 1
    for wanted in counts.reversed() {
      while blocks.count + offset < wanted,
        let i = blocks.indices.max(by: { blocks[$0].weight < blocks[$1].weight }),
        blocks[i].weight > 0
      {
        let split = blocks[i].split(bins)
        blocks[i] = split.0
        blocks.append(split.1)
      }
      levels[blocks.count] = blocks
    }
    for level in levels.keys.sorted(by: >) {
      var palette = Data()
      var alpha = Data()
      var map = [UInt8](repeating: 0, count: bins.count)
      if offset > 0 {
        palette.append(contentsOf: [0, 0, 0])
        alpha.append(0)
      }
      for block in levels[level]! {
        let color = block.center
        let a = max(1, color.w)
        let index = UInt8(alpha.count)
        for id in block.ids { map[id] = index }
        for c in 0..<3 { palette.append(UInt8(clamping: (color[c] * 255 + a / 2) / a)) }
        alpha.append(UInt8(a))
      }
      while alpha.last == 255 { alpha.removeLast() }
      if let result = try use(ids.map { map[$0] }, palette, alpha) { return result }
    }
    return nil
  }
}
struct Rendered {
  var png: Data
  var steps: Int
  var palette: Int
}
extension Artwork {
  // When the slot is square, use APNG only if it can fit; otherwise a still.
  // For tall native sheets Teams is responsible for playing the animation.
  func encode(for shape: Shape, budget: Int, animate: Bool = true) throws -> Rendered {
    let moving = animate && count > 1
    let target = moving ? min(count, shape.frames > 1 ? shape.frames : 24) : 1
    let candidates = Set([target, 16, 12, 8, 6, 4, 3, 2, 1].filter { $0 <= target }).sorted(by: >)
    for steps in candidates {
      let stepsInFile = shape.frames > 1 ? 1 : steps
      if stepsInFile > 1
        && (budget < steps * 72 + 150 || shape.edge * shape.edge * steps > 3_000_000)
      {
        continue
      }
      let pixels: [UInt8]
      if shape.frames > 1 {
        pixels = try sheet(shape, steps: steps)
      } else {
        var all = [UInt8]()
        for k in 0..<steps {
          let i = stops.firstIndex(where: { $0 > Double(k) / Double(steps) }) ?? count - 1
          all.append(contentsOf: try raster(shape.edge, i))
        }
        pixels = all
      }
      var quality = 0
      let counts =
        steps == 1
        ? [256, 192, 128, 96, 64, 48, 32, 24, 16, 12, 8, 4, 2] : [256, 128, 64, 32, 16, 12, 8]
      if let result = try Indexed(pixels).variants(
        counts,
        { values, plte, alphas in
          quality = plte.count / 3
          if quality * 3 + 69 > budget { return nil }
          let depth = quality > 16 ? 8 : quality > 4 ? 4 : quality > 2 ? 2 : 1
          let w = shape.edge
          let h = shape.height
          var hdr = Data()
          hdr.pushBE(w)
          hdr.pushBE(h)
          hdr.append(contentsOf: [UInt8(depth), 3, 0, 0, 0])
          var result = signature
          result.chunk("IHDR", hdr)
          result.chunk("PLTE", plte)
          if !alphas.isEmpty { result.chunk("tRNS", alphas) }
          let apng = stepsInFile > 1
          if apng {
            var ctl = Data()
            ctl.pushBE(steps)
            ctl.pushBE(0)
            result.chunk("acTL", ctl)
          }
          var sequence = 0
          for index in 0..<stepsInFile {
            // APNG retains the previous frame. Repaint just the changed
            // rectangle, including pixels that became transparent.
            // Keep the first frame full-size for still image readers.
            var left = 0
            var top = 0
            var right = w
            var bottom = h
            if apng && index > 0 {
              left = w
              top = h
              right = 0
              bottom = 0
              let start = index * h * w
              for k in 0..<(h * w) where values[start + k] != values[start + k - h * w] {
                let x = k % w
                let y = k / w
                left = min(left, x)
                top = min(top, y)
                right = max(right, x + 1)
                bottom = max(bottom, y + 1)
              }
              if left >= right {
                left = 0
                top = 0
                right = 1
                bottom = 1
              }
            }
            let width = right - left
            let height = bottom - top
            if apng {
              var frame = Data()
              frame.pushBE(sequence)
              sequence += 1
              frame.pushBE(width)
              frame.pushBE(height)
              frame.pushBE(left)
              frame.pushBE(top)
              let duration = max(
                40, min(2000, Int((self.duration * 1000 / Double(steps)).rounded())))
              frame.pushBE(duration << 16 | 1000)
              frame.append(contentsOf: [0, 0])
              result.chunk("fcTL", frame)
            }
            var rows = Data()
            rows.reserveCapacity(((width * depth + 7) / 8 + 1) * height)
            for y in top..<bottom {
              rows.append(0)
              let first = (index * h + y) * w + left
              if depth == 8 {
                rows.append(contentsOf: values[first..<(first + width)])
              } else {
                var byte: UInt8 = 0
                var bits = 0
                for x in first..<(first + width) {
                  bits += depth
                  byte |= values[x] << (8 - bits)
                  if bits == 8 {
                    rows.append(byte)
                    bits = 0
                    byte = 0
                  }
                }
                if bits > 0 { rows.append(byte) }
              }
            }
            let data = try rows.deflate()
            if index == 0 {
              result.chunk("IDAT", data)
            } else {
              var extra = Data()
              extra.pushBE(sequence)
              sequence += 1
              extra.append(data)
              result.chunk("fdAT", extra)
            }
            if result.count + 12 > budget { return nil }
          }
          let space = budget - result.count - 12
          if space >= 12 {
            result.chunk("paDd", Data(count: space - 12))
          } else if space != 0 {
            return nil
          }
          result.chunk("IEND", Data())
          guard result.count == budget, Shape(result) == shape,
            let src = CGImageSourceCreateWithData(result as CFData, nil),
            CGImageSourceGetCount(src) == stepsInFile,
            (0..<stepsInFile).allSatisfy({ CGImageSourceCreateImageAtIndex(src, $0, nil) != nil })
          else { throw SwapError.message("Could not verify the new PNG.") }
          return result
        })
      {
        return Rendered(png: result, steps: steps, palette: quality)
      }
    }
    throw SwapError.message("Image too complex for this cached size.")
  }
}
