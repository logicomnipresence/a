// a

import Foundation

/// Half-open byte ranges kept sorted and merged: the parts of a remote file that
/// are already stored on disk.
struct ByteRangeSet: Equatable, Codable, Sendable {
  private(set) var ranges: [Range<Int64>] = []

  init() {}

  var isEmpty: Bool { ranges.isEmpty }

  var byteCount: Int64 {
    ranges.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
  }

  /// Adds `range`, merging it with every range it overlaps or touches.
  mutating func insert(_ range: Range<Int64>) {
    guard !range.isEmpty else { return }

    var merged = range
    var result: [Range<Int64>] = []
    result.reserveCapacity(ranges.count + 1)
    var didPlaceMerged = false

    for existing in ranges {
      if existing.upperBound < merged.lowerBound {
        result.append(existing)
      } else if merged.upperBound < existing.lowerBound {
        if !didPlaceMerged {
          result.append(merged)
          didPlaceMerged = true
        }
        result.append(existing)
      } else {
        merged = min(existing.lowerBound, merged.lowerBound)..<max(existing.upperBound, merged.upperBound)
      }
    }
    if !didPlaceMerged {
      result.append(merged)
    }
    ranges = result
  }

  /// The stored bytes from `offset` to the end of the range that holds it.
  func coveredRange(startingAt offset: Int64) -> Range<Int64>? {
    for range in ranges where range.contains(offset) {
      return offset..<range.upperBound
    }
    return nil
  }

  /// Where the next stored range after `offset` begins.
  func nextStart(after offset: Int64) -> Int64? {
    ranges.first(where: { $0.lowerBound > offset })?.lowerBound
  }

  /// Forgets everything at or beyond `length`.
  mutating func clamp(to length: Int64) {
    var clamped = ByteRangeSet()
    for range in ranges where range.lowerBound < length {
      clamped.insert(range.lowerBound..<min(range.upperBound, length))
    }
    self = clamped
  }

  mutating func removeAll() {
    ranges.removeAll()
  }
}

/// A parsed `Content-Range: bytes 0-1023/4096` response header.
struct ContentRangeHeader: Equatable {
  let range: Range<Int64>
  /// Nil when the server does not know the full length (`*`).
  let total: Int64?

  init?(_ value: String) {
    let trimmed = value.trimmingCharacters(in: .whitespaces)
    guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }

    let parts = trimmed.dropFirst("bytes ".count).split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2 else { return nil }

    let bounds = parts[0].trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
    guard bounds.count == 2,
      let first = Int64(bounds[0]),
      let last = Int64(bounds[1]),
      first >= 0,
      last >= first
    else {
      return nil
    }

    let totalText = parts[1].trimmingCharacters(in: .whitespaces)
    if totalText == "*" {
      total = nil
    } else if let parsed = Int64(totalText), parsed > last {
      total = parsed
    } else {
      return nil
    }
    range = first..<(last + 1)
  }
}

/// What to do next for a reader that needs the bytes at `offset`: read them from
/// disk, wait for a download that is about to deliver them, or start one.
enum RemoteVideoServingPlan: Equatable {
  case serve(Range<Int64>)
  case wait
  case fetch(Range<Int64>)

  /// Bytes handed to AVFoundation per step, so a cancelled request stops quickly.
  static let chunkByteCount: Int64 = 128 * 1_024
  /// A download this close to the offset is waited for instead of starting another.
  static let waitThresholdByteCount: Int64 = 512 * 1_024
  /// Small requests still fetch this much, to spend one round trip well.
  static let minimumFetchByteCount: Int64 = 256 * 1_024
  static let maximumFetchByteCount: Int64 = 8 * 1_024 * 1_024

  /// - Parameters:
  ///   - offset: The first byte the reader needs. Must be below `limit`.
  ///   - limit: One past the last byte the reader wants.
  ///   - inFlight: For each running download, what it has yet to deliver.
  static func next(
    offset: Int64,
    limit: Int64,
    contentLength: Int64,
    stored: ByteRangeSet,
    inFlight: [Range<Int64>]
  ) -> RemoteVideoServingPlan {
    if let covered = stored.coveredRange(startingAt: offset) {
      return .serve(offset..<min(covered.upperBound, limit, offset + chunkByteCount))
    }

    if inFlight.contains(where: { $0.contains(offset) && offset - $0.lowerBound <= waitThresholdByteCount }) {
      return .wait
    }

    var end = min(contentLength, max(limit, offset + minimumFetchByteCount), offset + maximumFetchByteCount)
    if let boundary = stored.nextStart(after: offset) {
      end = min(end, boundary)
    }
    for download in inFlight where download.lowerBound > offset {
      end = min(end, download.lowerBound)
    }
    return .fetch(offset..<max(end, offset + 1))
  }
}
