import Foundation

/// Decodes complete ASCII hexadecimal byte pairs; malformed input is rejected.
func hex_decode(_ value: String) -> [UInt8]? {
  let bytes = Array(value.utf8)
  guard !bytes.isEmpty, bytes.count.isMultiple(of: 2),
    bytes.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
  else { return nil }

  var result: [UInt8] = []
  result.reserveCapacity(bytes.count / 2)
  for offset in stride(from: 0, to: bytes.count, by: 2) {
    guard let byte = UInt8(String(decoding: bytes[offset..<(offset + 2)], as: UTF8.self), radix: 16) else {
      return nil
    }
    result.append(byte)
  }
  return result
}

func hex_encode(_ data: Data) -> String {
  let digits = Array("0123456789abcdef".utf8)
  var output: [UInt8] = []
  output.reserveCapacity(data.count * 2)
  for byte in data {
    output.append(digits[Int(byte >> 4)])
    output.append(digits[Int(byte & 0x0f)])
  }
  return String(decoding: output, as: UTF8.self)
}
