// a

import Foundation
import NostrKit

/// A NIP-19 `naddr` pointer to an addressable event: its kind, author, `d`
/// identifier and relay hints, decoded once below SwiftUI.
///
/// Only long-form articles (NIP-23, kind 30023) get a card today. Every other
/// `naddr` stays visible text. See `docs/architecture/event-content.md`.
struct NostrAddressReference: Hashable, Sendable, Identifiable {
  static let articleKind = 30023

  let kind: Int
  let publicKey: String
  let identifier: String
  let relayHints: [String]
  /// The `naddr1…` token, lowercased.
  let encoded: String

  var id: String { coordinate }

  /// `kind:pubkey:d`, the coordinate an `a` tag uses.
  var coordinate: String { "\(kind):\(publicKey):\(identifier)" }

  var isArticle: Bool { kind == Self.articleKind }

  /// A public page for the event. The app has no article reader, so this is
  /// where "Read article" goes.
  var webURL: URL? { URL(string: "https://njump.me/\(encoded)") }

  /// One relay filter object that selects exactly this addressable event.
  var filterJSON: String? {
    let filter: [String: Any] = [
      "kinds": [kind],
      "authors": [publicKey],
      "#d": [identifier],
      "limit": 1,
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: filter, options: [.sortedKeys])
    else { return nil }
    return String(data: data, encoding: .utf8)
  }

  /// Whether `event` is a version of the addressable event this points to.
  func matches(_ event: Event) -> Bool {
    event.kind.integerValue == kind
      && event.publicKey.lowercased() == publicKey
      && (event.tags.first { $0.id == "d" }?.otherInformation.first ?? "") == identifier
  }

  init?(rawValue: String) {
    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let token =
      trimmed.range(of: "nostr:", options: [.anchored, .caseInsensitive]) != nil
      ? String(trimmed.dropFirst("nostr:".count))
      : trimmed

    guard let decoded = try? NIP19Codec.decode(token), decoded.entity == .address else {
      return nil
    }

    var identifier: String?
    var relayHints: [String] = []
    var publicKey: String?
    var kind: Int?
    let data = decoded.data
    var index = 0

    // `NIP19Codec.decode` already rejected truncated TLV records.
    while index + 2 <= data.count {
      let type = data[index]
      let length = Int(data[index + 1])
      index += 2
      guard index + length <= data.count else { return nil }

      let value = Data(data[index..<index + length])
      index += length

      switch type {
      case 0 where identifier == nil:
        identifier = String(data: value, encoding: .utf8)
      case 1:
        if let relay = String(data: value, encoding: .utf8),
          !relay.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          relayHints.append(relay)
        }
      case 2 where length == 32:
        publicKey = hex_encode(value)
      case 3 where length == 4:
        kind = value.reduce(0) { ($0 << 8) | Int($1) }
      default:
        break
      }
    }

    guard let identifier, let publicKey, let kind else { return nil }
    self.kind = kind
    self.publicKey = publicKey.lowercased()
    self.identifier = identifier
    self.relayHints = relayHints
    self.encoded = token.lowercased()
  }

  init?(url: URL) {
    guard url.scheme?.lowercased() == "nostr" else { return nil }
    self.init(rawValue: url.absoluteString)
  }
}

struct NostrAddressLinkMatch {
  let range: Range<String.Index>
  let reference: NostrAddressReference
}

/// Finds `naddr` tokens in text. Tokens inside ordinary web URLs belong to the
/// URL and are never extracted.
enum NostrAddressLinks {
  private static let bech32Characters = "023456789acdefghjklmnpqrstuvwxyz"
  private static let regex = try? NSRegularExpression(
    pattern: "(?<![A-Za-z0-9_/:])(?:nostr:)?(naddr1[\(bech32Characters)]+)",
    options: [.caseInsensitive]
  )

  static func matches(in content: String) -> [NostrAddressLinkMatch] {
    guard let regex else { return [] }

    let source = content as NSString
    let results = regex.matches(
      in: content,
      range: NSRange(location: 0, length: source.length)
    )
    return WebURLRanges.excludingURLs(results, in: content)
      .compactMap { result in
        guard result.numberOfRanges > 1,
          let range = Range(result.range, in: content),
          let tokenRange = Range(result.range(at: 1), in: content),
          let reference = NostrAddressReference(rawValue: String(content[tokenRange]))
        else {
          return nil
        }
        return NostrAddressLinkMatch(range: range, reference: reference)
      }
  }

  /// Distinct linked articles in order of appearance, up to `limit`.
  static func articleReferences(in content: String, limit: Int) -> [NostrAddressReference] {
    var seen = Set<String>()
    var references: [NostrAddressReference] = []
    for match in matches(in: content) where references.count < limit && match.reference.isArticle {
      guard seen.insert(match.reference.coordinate).inserted else { continue }
      references.append(match.reference)
    }
    return references
  }

  /// Removes every link to one of `references`: their cards stand in for them.
  static func removing(_ references: [NostrAddressReference], from content: String) -> String {
    let coordinates = Set(references.map(\.coordinate))
    guard !coordinates.isEmpty else { return content }

    var result = content
    for match in matches(in: content).reversed()
    where coordinates.contains(match.reference.coordinate) {
      result.removeSubrange(match.range)
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// What an article card shows, read from a NIP-23 event (kind 30023).
struct NostrArticle: Hashable, Sendable {
  static let maximumSummaryLength = 500
  private static let wordsPerMinute = 238.0

  let title: String
  let summary: String
  let publishedAt: Date
  let publicKey: String
  let wordCount: Int

  /// Whole minutes at an average reading speed, never less than one.
  var readingMinutes: Int {
    max(1, Int((Double(wordCount) / Self.wordsPerMinute).rounded(.up)))
  }

  init(title: String, summary: String, publishedAt: Date, publicKey: String, wordCount: Int) {
    self.title = title
    self.summary = summary
    self.publishedAt = publishedAt
    self.publicKey = publicKey
    self.wordCount = max(0, wordCount)
  }

  init?(event: Event) {
    guard event.kind.integerValue == NostrAddressReference.articleKind else { return nil }

    func tag(_ name: String) -> String? {
      event.tags.first { $0.id == name }?.otherInformation.first?
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    let title = tag("title").flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled article"
    let summary = tag("summary") ?? ""
    let published = tag("published_at").flatMap(TimeInterval.init)
    let fallback = TimeInterval(event.createdAt.timestamp)

    self.init(
      title: title,
      summary: String(summary.prefix(Self.maximumSummaryLength)),
      publishedAt: Date(timeIntervalSince1970: published.flatMap { $0 > 0 ? $0 : nil } ?? fallback),
      publicKey: event.publicKey.lowercased(),
      wordCount: event.content.split { $0.isWhitespace || $0.isNewline }.count
    )
  }
}
