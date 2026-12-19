import Compression
import CryptoKit
import Foundation
import zlib

// Content codings for the fixed set of public PNG URLs in Cache.swift.
// Retain the original encoding. The compact path also preserves its length.
// Back up the complete original encoded image for restore.
enum PNGStorage: String {
  case plain = "png"
  case gzip = "png.gz"
  case brotli = "png.br"

  var code: String {
    switch self {
    case .plain: return ""
    case .gzip: return "gzip"
    case .brotli: return "br"
    }
  }

  static func identify(_ firstBytes: Data) -> PNGStorage? {
    if firstBytes.starts(with: signature) { return .plain }
    if firstBytes.starts(with: [0x1f, 0x8b, 0x08]) { return .gzip }
    return nil
  }

  func matchesHeaders(_ metadata: Data) -> Bool {
    if self == .plain { return true }
    guard metadata.count <= 256_000 else { return false }
    var encoding = false
    var image = false
    // Chromium stores the response header lines as nul-separated fields.
    for line in metadata.split(separator: 0) where line.count < 512 {
      guard let field = String(data: line, encoding: .ascii)?.lowercased() else { continue }
      let pair = field.split(separator: ":", maxSplits: 1)
      guard pair.count == 2 else { continue }
      let value = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
      if pair[0] == "content-encoding" {
        if value != code || encoding { return false }
        encoding = true
      }
      if pair[0] == "content-type" {
        if value != "image/png" && !value.hasPrefix("image/png;") { return false }
        image = true
      }
    }
    return encoding && image
  }

  func decode(_ input: Data) -> Data? {
    guard input.count >= 57, input.count <= 8_000_000 else { return nil }
    if self == .brotli {
      guard let image = Self.brotliStream(input, operation: COMPRESSION_STREAM_DECODE),
        Shape(image) != nil
      else { return nil }
      return image
    }
    guard Self.identify(input) == self else { return nil }
    if self == .plain { return input }
    // Reject unbounded output and concatenated streams. zlib verifies
    // both the checksum and the decoded length in the gzip trailer.
    let expected = Int(input.u32(input.count - 4))
    guard (57...8_000_000).contains(expected) else { return nil }
    var stream = z_stream()
    guard
      inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        == Z_OK
    else { return nil }
    defer { inflateEnd(&stream) }
    var output = Data(count: expected + 1)
    let valid = input.withUnsafeBytes { source in
      output.withUnsafeMutableBytes { destination in
        stream.next_in = UnsafeMutablePointer(
          mutating: source.bindMemory(to: UInt8.self).baseAddress)
        stream.avail_in = UInt32(source.count)
        stream.next_out = destination.bindMemory(to: UInt8.self).baseAddress
        stream.avail_out = UInt32(destination.count)
        let status = inflate(&stream, Z_FINISH)
        return status == Z_STREAM_END && stream.avail_in == 0 && stream.total_out == expected
      }
    }
    guard valid else { return nil }
    output.count = expected
    guard output.starts(with: signature) else { return nil }
    return output
  }

  private static func brotliStream(_ data: Data, operation: compression_stream_operation) -> Data? {
    guard !data.isEmpty, data.count <= 8_000_000 else { return nil }
    let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    defer { stream.deallocate() }
    guard compression_stream_init(stream, operation, COMPRESSION_BROTLI) != COMPRESSION_STATUS_ERROR
    else {
      return nil
    }
    defer { compression_stream_destroy(stream) }
    let block = 32_768
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: block)
    defer { buffer.deallocate() }
    return data.withUnsafeBytes { bytes in
      stream.pointee.src_ptr = bytes.bindMemory(to: UInt8.self).baseAddress!
      stream.pointee.src_size = bytes.count
      var result = Data()
      while true {
        let remaining = stream.pointee.src_size
        stream.pointee.dst_ptr = buffer
        stream.pointee.dst_size = block
        let state = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
        let used = block - stream.pointee.dst_size
        guard used >= 0, used <= block, result.count + used <= 8_000_000 else { return nil }
        result.append(buffer, count: used)
        if state == COMPRESSION_STATUS_END {
          return stream.pointee.src_size == 0 ? result : nil
        }
        guard state == COMPRESSION_STATUS_OK, used > 0 || stream.pointee.src_size < remaining
        else { return nil }
      }
    }
  }

  // PNG data is already compressed. Use RFC 1951 stored blocks for gzip
  // so the exact available PNG space is known before encoding any frames.
  private func blockCount(_ length: Int) -> Int { (max(0, length - 18) + 65_539) / 65_540 }
  func imageBudget(for length: Int) -> Int {
    switch self {
    case .plain, .brotli: return length
    case .gzip: return max(0, length - 18 - 5 * blockCount(length))
    }
  }

  func wrapPNG(_ image: Data, length: Int) throws -> Data {
    let invalid = SwapError.message("Image does not fit the cached format.")
    guard (57...8_000_000).contains(length), image.count == imageBudget(for: length),
      Shape(image) != nil
    else { throw invalid }
    if self == .plain { return image }
    if self == .brotli { return try wrapPNG(image) }
    let blocks = blockCount(length)
    var encoded = Data([0x1f, 0x8b, 0x08, 0, 0, 0, 0, 0, 0, 0xff])
    encoded.reserveCapacity(length)
    func put<T: FixedWidthInteger>(_ number: T) {
      var v = number.littleEndian
      withUnsafeBytes(of: &v) { encoded.append(contentsOf: $0) }
    }
    var start = 0
    for i in 0..<blocks {
      let count = (image.count - start) / (blocks - i)
      guard count > 0, count <= 65535 else { throw invalid }
      let len = UInt16(count)
      encoded.append(i == blocks - 1 ? 1 : 0)
      put(len)
      put(~len)
      encoded.append(contentsOf: image[start..<(start + count)])
      start += count
    }
    put(image.checksum)
    put(UInt32(image.count))
    guard encoded.count == length, decode(encoded) == image else { throw invalid }
    return encoded
  }

  func wrapPNG(_ image: Data) throws -> Data {
    if self == .brotli {
      guard Shape(image) != nil,
        let bytes = Self.brotliStream(image, operation: COMPRESSION_STREAM_ENCODE),
        decode(bytes) == image
      else { throw SwapError.message("Brotli PNG verification failed.") }
      return bytes
    }
    let overhead = self == .gzip ? 18 + 5 * ((image.count + 65_534) / 65_535) : 0
    return try wrapPNG(image, length: image.count + overhead)
  }
}

extension Data {
  mutating func setLittle(_ offset: Int, _ value: UInt32) {
    var field = value.littleEndian
    Swift.withUnsafeBytes(of: &field) { replaceSubrange(offset..<(offset + 4), with: $0) }
  }
}

// Only for the already validated, allowlisted public Teams PNG in Entry.
// A Chromium response contains a length-prefixed block of NUL-separated
// fields padded to a multiple of 4. If this layout is unfamiliar, DO NOT
// expand the image. Keep unrelated bytes opaque and never persist headers.
struct PNGLengths {
  let data: Data
  let start: Int
  let end: Int
  let aligned: Int
  let digits: Range<Int>?
  let serverChecksum: Data?
  // Office sometimes records a checksum for the downloaded resource.
  // Keep that server field intact, including for previously compacted
  // images. Verify it against the original backup before expanding.
  func matchesOriginal(_ body: Data, storage: PNGStorage) -> Bool {
    guard let serverChecksum else { return true }
    if Data(Insecure.MD5.hash(data: body)) == serverChecksum { return true }
    guard storage != .plain, let decoded = storage.decode(body) else { return false }
    return Data(Insecure.MD5.hash(data: decoded)) == serverChecksum
  }

  init?(_ info: Data, length: Int, storage: PNGStorage) {
    guard (40...256_000).contains(info.count), info.count % 4 == 0,
      info.u32(0) == info.count - 4, let status = info.range(of: Data("HTTP/".utf8)),
      [28, 32, 36, 40].contains(status.lowerBound)
    else { return nil }
    let begin = status.lowerBound
    let limit = begin + Int(info.u32(begin - 4))
    let pad = (limit + 3) & ~3
    guard pad <= info.count, limit >= begin + 16,
      info[limit..<pad].allSatisfy({ $0 == 0 }), info[limit - 2] == 0,
      info[limit - 1] == 0, let close = info[begin..<limit].firstIndex(of: 0),
      let line = String(data: info[begin..<close], encoding: .ascii),
      line.range(of: #"^HTTP/(1\.0|1\.1|2(\.0)?|3(\.0)?) 200( |$)"#, options: .regularExpression)
        != nil
    else { return nil }
    var lower = close + 1
    var number: Range<Int>?
    var hasType = false
    var compressed = false
    var checksum: Data?
    while lower < limit - 1 {
      guard let stop = info[lower..<limit].firstIndex(of: 0), stop > lower,
        let colon = info[lower..<stop].firstIndex(of: 58),
        let name = String(data: info[lower..<colon], encoding: .ascii)?.lowercased(),
        !name.isEmpty, !name.contains(where: { $0.isWhitespace })
      else { return nil }
      var left = colon + 1
      var right = stop
      while left < right && (info[left] == 9 || info[left] == 32) { left += 1 }
      while right > left && (info[right - 1] == 9 || info[right - 1] == 32) { right -= 1 }
      switch name {
      case "content-type":
        guard !hasType,
          let value = String(data: info[left..<right], encoding: .ascii)?.lowercased(),
          value == "image/png" || value.hasPrefix("image/png;")
        else { return nil }
        hasType = true
      case "content-encoding":
        guard !compressed, storage != .plain,
          String(data: info[left..<right], encoding: .ascii)?.lowercased() == storage.code
        else { return nil }
        compressed = true
      case "content-length":
        guard number == nil, info[left..<right].elementsEqual(String(length).utf8) else {
          return nil
        }
        number = left..<right
      case "content-md5":
        guard checksum == nil, right - left == 24,
          let value = Data(base64Encoded: info.subdata(in: left..<right)), value.count == 16
        else { return nil }
        checksum = value
      case "content-range", "digest", "content-digest", "repr-digest":
        return nil
      default: break
      }
      lower = stop + 1
    }
    guard lower == limit - 1, hasType, compressed == (storage != .plain) else { return nil }
    data = info
    start = begin
    end = limit
    aligned = pad
    digits = number
    serverChecksum = checksum
  }

  func replacingLength(with size: Int) -> Data {
    guard let digits else { return data }
    var result = data.subdata(in: 0..<end)
    result.replaceSubrange(digits, with: String(size).utf8)
    result.setLittle(start - 4, UInt32(result.count - start))
    while result.count % 4 != 0 { result.append(0) }
    result.append(data[aligned...])
    result.setLittle(0, UInt32(result.count - 4))
    return result
  }
}
