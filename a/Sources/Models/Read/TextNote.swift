// a

import Foundation
import NostrKit
import SwiftData

struct PersistedTextNoteSummary: Hashable, Sendable {
  enum Origin: Hashable, Sendable {
    case historicalRelay
    case liveRelay
    case localPublish
  }

  let id: String
  let eventId: String
  let publicKey: String
  let content: String
  let createdAt: Date
  let eventCreatedAt: Date
  let replyEventId: String?
  let hashtags: [String]
  let isSensitiveContent: Bool
  let sensitiveContentReason: String
  let origin: Origin
  let repost: FeedRepost?
  /// The (reposted) event's kind and tags, so live rows render polls,
  /// voice notes and reply context like rows loaded from relays.
  let kind: Int
  let tags: [NostrTag]

  var actorPublicKey: String {
    repost?.publicKey ?? publicKey
  }

  init(
    id: String? = nil,
    eventId: String,
    publicKey: String,
    content: String,
    createdAt: Date,
    eventCreatedAt: Date? = nil,
    replyEventId: String? = nil,
    hashtags: [String] = [],
    isSensitiveContent: Bool = false,
    sensitiveContentReason: String = "",
    origin: Origin = .historicalRelay,
    repost: FeedRepost? = nil,
    kind: Int = 1,
    tags: [NostrTag] = []
  ) {
    self.kind = kind
    self.tags = tags
    self.id = id ?? eventId
    self.eventId = eventId
    self.publicKey = publicKey
    self.content = content
    self.createdAt = createdAt
    self.eventCreatedAt = eventCreatedAt ?? createdAt
    self.replyEventId = replyEventId
    self.hashtags = hashtags
    self.isSensitiveContent = isSensitiveContent
      || ContentSafetyPolicy.hasSensitiveHashtag(hashtags)
    self.sensitiveContentReason = sensitiveContentReason
    self.origin = origin
    self.repost = repost
  }
}

enum TextNoteFeedPolicy {
  static let maximumFutureSkew: TimeInterval = 5 * 60

  private static let technicalRosterHeader = "channel:__roster"
  private static let minimumTechnicalRosterPayloadLength = 128
  private static let maximumTechnicalRosterPayloadLength = 8_192

  static func accepts(createdAt: Date, now: Date = Date()) -> Bool {
    createdAt <= now.addingTimeInterval(maximumFutureSkew)
  }

  static let rejectedContentMessage = "This looks like encoded data, not a post. A base64 image can still be published."

  static func accepts(content: String) -> Bool {
    if isTechnicalTransportEnvelope(content) || isMachineReadableDocument(content) {
      return false
    }
    if InlineNoteImage.match(in: content) != nil {
      return true
    }
    return !isOpaqueTokenDump(content)
  }

  static func isTechnicalTransportEnvelope(_ content: String) -> Bool {
    let lines = content.split(
      omittingEmptySubsequences: false,
      whereSeparator: { $0.isNewline }
    )
    guard lines.count == 2,
      lines[0] == technicalRosterHeader,
      lines[1].count >= minimumTechnicalRosterPayloadLength,
      lines[1].count <= maximumTechnicalRosterPayloadLength,
      lines[1].count.isMultiple(of: 2)
    else {
      return false
    }

    return lines[1].utf8.allSatisfy { byte in
      (48...57).contains(byte)
        || (65...70).contains(byte)
        || (97...102).contains(byte)
    }
  }

  /// A note whose whole body is a JSON object or array. Custom protocols publish
  /// these as kind 1, and they are not social text. A sentence that merely
  /// contains quotes or braces stays visible.
  static func isMachineReadableDocument(_ content: String) -> Bool {
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    let candidate = singleCodeFenceBody(trimmed) ?? trimmed
    guard candidate.count >= 2,
      let first = candidate.first,
      let last = candidate.last,
      (first == "{" && last == "}") || (first == "[" && last == "]"),
      let data = candidate.data(using: .utf8)
    else {
      return false
    }

    return (try? JSONSerialization.jsonObject(with: data)) != nil
  }

  private static func singleCodeFenceBody(_ content: String) -> String? {
    guard content.hasPrefix("```") else { return nil }
    let remainder = content.dropFirst(3)
    guard let newline = remainder.firstIndex(where: \.isNewline) else { return nil }
    let body = remainder[remainder.index(after: newline)...]
    guard body.hasSuffix("```") else { return nil }
    let inner = body.dropLast(3).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !inner.isEmpty else { return nil }
    return inner
  }

  /// A note made of long token runs, such as the wrapped blobs in the feed.
  /// URLs and Nostr identifiers are removed first. Real sentences keep enough words to stay.
  private static func isOpaqueTokenDump(_ content: String) -> Bool {
    let stripped = strippingTransportTokens(from: content)
    let scalars = stripped.unicodeScalars.filter {
      !CharacterSet.whitespacesAndNewlines.contains($0)
    }
    guard scalars.count >= 80 else { return false }

    let tokenCount = scalars.filter(isTokenScalar).count
    guard Double(tokenCount) / Double(scalars.count) >= 0.92 else { return false }

    let plainWords = stripped.split(whereSeparator: \.isWhitespace).filter(isPlainWord)
    return plainWords.count < 4
  }

  private static func strippingTransportTokens(from content: String) -> String {
    let range = NSRange(content.startIndex..., in: content)
    return transportTokenPattern.stringByReplacingMatches(
      in: content,
      range: range,
      withTemplate: " "
    )
  }

  private static func isTokenScalar(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 48...57, 65...90, 97...122:
      return true
    case 43, 47, 61, 45, 95, 58:
      return true
    default:
      return false
    }
  }

  private static func isPlainWord(_ word: Substring) -> Bool {
    let scalars = word.unicodeScalars
    let letters = scalars.filter { CharacterSet.letters.contains($0) }
    guard letters.count >= 2, letters.count <= 24, letters.count == scalars.count else { return false }
    let vowels = CharacterSet(charactersIn: "aeiouáéíóúüAEIOUÁÉÍÓÚÜ")
    return letters.contains { vowels.contains($0) }
  }

  private static let transportTokenPattern: NSRegularExpression = {
    // Any `scheme://` URI is a link, not a payload: `htree://`, `ipfs://`,
    // `magnet:` style links carry long hashes on purpose.
    let pattern = #"(?i)(?:\b[a-z][a-z0-9+.\-]{1,31}://|www\.|nostr:|magnet:\?)[^\s]+|\b(?:npub|nsec|note|nevent|nprofile|naddr)1[0-9a-z]{20,}\b"#
    return try! NSRegularExpression(pattern: pattern)
  }()
}

enum InlineNoteImage {
  struct Match {
    let data: Data
    /// Text that remains once the image payload is removed.
    let displayText: String
  }

  static func match(in content: String) -> Match? {
    if let dataImage = firstDataImage(in: content),
      let data = decodedImageData(dataImage.payload)
    {
      var text = content
      text.removeSubrange(dataImage.range)
      return Match(data: data, displayText: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    let compact = String(content.unicodeScalars.filter {
      !CharacterSet.whitespacesAndNewlines.contains($0)
    })
    guard compact.count >= 32, compact.count <= 8_000_000 else { return nil }

    if let data = decodedImageData(compact) {
      return Match(data: data, displayText: "")
    }

    guard let colon = compact.firstIndex(of: ":") else { return nil }
    let prefix = compact[..<colon]
    guard prefix.count <= 16, prefix.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
    let payload = String(compact[compact.index(after: colon)...])
    guard let data = decodedImageData(payload) else { return nil }
    return Match(data: data, displayText: "")
  }

  private struct DataImage {
    let payload: String
    let range: Range<String.Index>
  }

  private static func firstDataImage(in content: String) -> DataImage? {
    guard let match = dataImagePattern.firstMatch(
      in: content,
      range: NSRange(content.startIndex..., in: content)
    ),
      let fullRange = Range(match.range, in: content),
      match.numberOfRanges > 1,
      let payloadRange = Range(match.range(at: 1), in: content)
    else {
      return nil
    }
    return DataImage(payload: String(content[payloadRange]), range: fullRange)
  }

  private static func decodedImageData(_ payload: String) -> Data? {
    guard let data = decodeBase64(payload), isImageData(data) else { return nil }
    return data
  }

  private static func decodeBase64(_ string: String) -> Data? {
    let filtered = string.unicodeScalars.filter {
      !CharacterSet.whitespacesAndNewlines.contains($0)
    }
    var cleaned = String(String.UnicodeScalarView(filtered))
    if let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters), data.count >= 24 {
      return data
    }

    cleaned = cleaned.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    let remainder = cleaned.count % 4
    if remainder > 0 {
      cleaned.append(String(repeating: "=", count: 4 - remainder))
    }
    guard let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters), data.count >= 24 else {
      return nil
    }
    return data
  }

  private static func isImageData(_ data: Data) -> Bool {
    let bytes = [UInt8](data.prefix(16))
    if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return true }
    if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return true }
    if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) { return true }
    if data.count >= 12,
      bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
      data.subdata(in: 8..<12) == Data("WEBP".utf8)
    {
      return true
    }
    if bytes.count >= 12, bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
      return true
    }
    return false
  }

  private static let dataImagePattern: NSRegularExpression = {
    let pattern = #"(?i)data:image/[a-z0-9.+-]+;base64,([A-Za-z0-9+/=\s]+)"#
    return try! NSRegularExpression(pattern: pattern)
  }()
}

enum TextNoteFeedScope: Equatable {
  case global
  case authors(Set<String>)
  case terms([String])
  case verse(authors: Set<String>, hashtags: [String])

  var debugDescription: String {
    switch self {
    case .global:
      return "global"
    case .authors(let authors):
      return "authors(\(authors.count))"
    case .terms(let terms):
      return "terms(\(Self.normalizedTerms(terms).joined(separator: ",")))"
    case .verse(let authors, let hashtags):
      let tags = Self.normalizedTerms(hashtags).joined(separator: ",")
      return "verse(authors=\(authors.count),hashtags=\(tags))"
    }
  }

  var isGlobal: Bool {
    if case .global = self {
      return true
    }

    return false
  }

  var relayAuthors: [String]? {
    guard case .authors(let authors) = self else { return nil }
    return Array(authors).sorted()
  }

  func relayAuthorChunks(maximumCount: Int) -> [[String]] {
    guard case .authors(let authors) = self else { return [] }
    let ordered = authors.sorted()
    let chunkSize = max(1, maximumCount)
    return stride(from: 0, to: ordered.count, by: chunkSize).map { start in
      Array(ordered[start..<min(start + chunkSize, ordered.count)])
    }
  }

  var normalizedTerms: [String] {
    switch self {
    case .terms(let terms):
      return Self.normalizedTerms(terms)
    case .verse(_, let hashtags):
      return Self.normalizedTerms(hashtags)
    case .global, .authors:
      return []
    }
  }

  var relayHashtags: [String] {
    switch self {
    case .terms(let rawTerms):
      return rawTerms
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { $0.hasPrefix("#") }
        .map { String($0.drop(while: { $0 == "#" })) }
        .filter { !$0.isEmpty }
        .uniqued()
    case .verse(_, let hashtags):
      return Self.normalizedTerms(hashtags)
    case .global, .authors:
      return []
    }
  }

  var relaySearchTerms: [String] {
    guard case .terms(let terms) = self else { return [] }
    return terms
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty && !$0.hasPrefix("#") }
      .uniqued()
  }

  func matches(_ note: RTextNote) -> Bool {
    matches(publicKey: note.publicKey, content: note.content)
      || matches(hashtags: note.taggedHashtags)
  }

  func matches(_ summary: PersistedTextNoteSummary) -> Bool {
    matches(actorPublicKey: summary.actorPublicKey, contentPublicKey: summary.publicKey, content: summary.content)
      || matches(hashtags: summary.hashtags)
  }

  func matches(_ event: Event) -> Bool {
    switch self {
    case .global:
      return true
    case .authors(let authors):
      return authors.contains(event.publicKey)
    case .terms:
      if matches(publicKey: event.publicKey, content: event.content) {
        return true
      }

      let tags = Set(
        event.tags
          .filter { $0.id.lowercased() == "t" }
          .compactMap { $0.otherInformation.first?.lowercased() }
      )
      return !tags.isDisjoint(with: Set(relayHashtags))
    case .verse(let authors, let hashtags):
      if authors.contains(event.publicKey) {
        return true
      }

      if matches(publicKey: event.publicKey, content: event.content) {
        return true
      }

      let tags = Set(
        event.tags
          .filter { $0.id.lowercased() == "t" }
          .compactMap { $0.otherInformation.first?.lowercased() }
      )
      return !tags.isDisjoint(with: Set(Self.normalizedTerms(hashtags)))
    }
  }

  func matches(publicKey: String, content: String) -> Bool {
    matches(actorPublicKey: publicKey, contentPublicKey: publicKey, content: content)
  }

  private func matches(actorPublicKey: String, contentPublicKey: String, content: String) -> Bool {
    switch self {
    case .global:
      return true
    case .authors(let authors):
      return authors.contains(actorPublicKey)
    case .terms:
      let terms = normalizedTerms
      guard !terms.isEmpty else { return false }

      let lowercasedContent = content.lowercased()
      return terms.contains { term in
        contentPublicKey.lowercased().contains(term)
          || actorPublicKey.lowercased().contains(term)
          || lowercasedContent.contains(term)
          || lowercasedContent.contains("#\(term)")
      }
    case .verse(let authors, let hashtags):
      if authors.contains(actorPublicKey) {
        return true
      }

      let terms = Self.normalizedTerms(hashtags)
      guard !terms.isEmpty else { return false }

      let lowercasedContent = content.lowercased()
      return terms.contains { term in
        lowercasedContent.contains("#\(term)") || lowercasedContent.contains(term)
      }
    }
  }

  private func matches(hashtags: [String]) -> Bool {
    let normalizedHashtags = Set(Self.normalizedTerms(hashtags))
    guard !normalizedHashtags.isEmpty else { return false }

    switch self {
    case .global:
      return true
    case .authors:
      return false
    case .terms, .verse:
      return !normalizedHashtags.isDisjoint(with: Set(relayHashtags))
    }
  }

  static func normalizedTerms(_ rawTerms: [String]) -> [String] {
    rawTerms
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .map { term in
        String(term.drop(while: { $0 == "#" }))
      }
      .filter { !$0.isEmpty }
      .uniqued()
  }
}

private extension Array where Element: Hashable {
  func uniqued() -> [Element] {
    var seen = Set<Element>()
    return filter { seen.insert($0).inserted }
  }
}

enum FeedScope: Hashable, Sendable {
  case global
  case verse(authors: Set<String>, hashtags: Set<String>)
  case crew(pubkeys: Set<String>)
  case profile(pubkey: String)

  var textNoteFeedScope: TextNoteFeedScope {
    switch self {
    case .global:
      return .global
    case .verse(let authors, let hashtags):
      return .verse(authors: authors, hashtags: Array(hashtags).sorted())
    case .crew(let pubkeys):
      return .authors(pubkeys)
    case .profile(let pubkey):
      return .authors([pubkey])
    }
  }

  var debugDescription: String {
    textNoteFeedScope.debugDescription
  }

  var includesReplies: Bool {
    if case .profile = self {
      return true
    }

    return false
  }

  func accepts(_ item: FeedItem) -> Bool {
    TextNoteFeedPolicy.accepts(content: item.content)
      && (includesReplies || item.repost != nil || !item.isReply)
  }
}

struct FeedCursor: Hashable, Sendable {
  let until: Int64

  init(until: Int64) {
    self.until = until
  }

  init(date: Date) {
    self.until = Int64(date.timeIntervalSince1970)
  }

  var date: Date {
    Date(timeIntervalSince1970: TimeInterval(until))
  }
}

struct FeedPage<Item: Sendable>: Sendable {
  let items: [Item]
  let cursor: FeedCursor?
  let exhausted: Bool
}

struct NostrEventReference: Hashable, Sendable, Identifiable {
  let id: String
  let relayHints: [String]
  let kind: Int?
  let publicKey: String?

  init(
    id: String,
    relayHints: [String] = [],
    kind: Int? = nil,
    publicKey: String? = nil
  ) {
    self.id = id
    self.relayHints = relayHints
    self.kind = kind
    self.publicKey = publicKey
  }

  init?(rawValue: String) {
    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let hasNostrScheme = trimmed.range(
      of: "nostr:",
      options: [.anchored, .caseInsensitive]
    ) != nil
    let token = hasNostrScheme
      ? String(trimmed.dropFirst("nostr:".count))
      : trimmed

    guard let decoded = try? NIP19Codec.decode(token) else { return nil }

    switch decoded.entity {
    case .note:
      self.init(id: hex_encode(decoded.data))
    case .event:
      guard let decodedEvent = Self.decodeNEvent(decoded.data) else { return nil }
      self.init(
        id: decodedEvent.id,
        relayHints: decodedEvent.relayHints,
        kind: decodedEvent.kind,
        publicKey: decodedEvent.publicKey
      )
    default:
      return nil
    }
  }

  init?(url: URL) {
    guard url.scheme == "nostr" else { return nil }

    let token: String
    if let host = url.host, !host.isEmpty {
      token = host
    } else {
      token = url.absoluteString.replacingOccurrences(of: "nostr:", with: "")
    }

    self.init(rawValue: "nostr:\(token)")
  }

  var canonicalLink: String {
    "nostr:\(encodedIdentifier ?? id)"
  }

  var encodedIdentifier: String? {
    guard let bytes = hex_decode(id), bytes.count == 32 else {
      return nil
    }

    if kind != nil || publicKey != nil || !relayHints.isEmpty {
      var tlv: [UInt8] = [0, UInt8(bytes.count)] + bytes
      for relayHint in relayHints.prefix(3) {
        let relayBytes = Array(relayHint.utf8.prefix(255))
        tlv.append(contentsOf: [1, UInt8(relayBytes.count)] + relayBytes)
      }
      if let publicKey, let publicKeyBytes = hex_decode(publicKey), publicKeyBytes.count == 32 {
        tlv.append(contentsOf: [2, 32] + publicKeyBytes)
      }
      if let kind {
        let value = UInt32(clamping: kind)
        tlv.append(contentsOf: [
          3, 4,
          UInt8((value >> 24) & 0xff),
          UInt8((value >> 16) & 0xff),
          UInt8((value >> 8) & 0xff),
          UInt8(value & 0xff),
        ])
      }
      return try? NIP19Codec.encode(.event, bytes: tlv)
    }

    return try? NIP19Codec.encode(.note, bytes: bytes)
  }

  var url: URL? {
    URL(string: canonicalLink)
  }

  private static func decodeNEvent(
    _ data: Data
  ) -> (id: String, relayHints: [String], kind: Int?, publicKey: String?)? {
    var index = 0
    var eventID: String?
    var relayHints: [String] = []
    var eventKind: Int?
    var publicKey: String?

    while index + 2 <= data.count {
      let type = data[index]
      let length = Int(data[index + 1])
      index += 2

      guard index + length <= data.count else { break }

      let value = Data(data[index..<index + length])
      index += length

      switch type {
      case 0 where length == 32:
        eventID = hex_encode(value)
      case 1:
        if let relayHint = String(data: value, encoding: .utf8),
          !relayHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          relayHints.append(relayHint)
        }
      case 2 where length == 32:
        publicKey = hex_encode(value)
      case 3 where length == 4:
        eventKind = value.reduce(0) { partial, byte in
          (partial << 8) | Int(byte)
        }
      default:
        break
      }
    }

    guard let eventID else { return nil }
    return (eventID, relayHints, eventKind, publicKey)
  }
}

struct NostrEventLinkMatch {
  let range: Range<String.Index>
  let reference: NostrEventReference
  let url: URL?
}

/// Web links in note text. Hashtags, `npub`, `nevent` and `naddr` tokens
/// inside a URL (`…/#space=x&app=naddr1…`) belong to that URL: matching them
/// on their own split the link and dropped part of it.
enum WebURLRanges {
  private static let regex = try? NSRegularExpression(
    pattern: #"(?i)(?<![A-Za-z0-9_@.])(?:https?://|www\.)[^\s<>"]+"#
  )

  static func ranges(in content: String) -> [NSRange] {
    guard let regex else { return [] }
    let source = content as NSString
    return regex
      .matches(in: content, range: NSRange(location: 0, length: source.length))
      .map(\.range)
  }

  /// `matches` without those that start inside a web link.
  static func excludingURLs(_ matches: [NSTextCheckingResult], in content: String) -> [NSTextCheckingResult] {
    let urls = ranges(in: content)
    guard !urls.isEmpty else { return matches }
    return matches.filter { match in
      !urls.contains { NSLocationInRange(match.range.location, $0) }
    }
  }
}

enum NostrEventLinks {
  private static let bech32Characters = "023456789acdefghjklmnpqrstuvwxyz"
  private static let regex = try? NSRegularExpression(
    pattern: "(?<![A-Za-z0-9_/:])(?:nostr:)?((?:note|nevent)1[\(bech32Characters)]+)",
    options: [.caseInsensitive]
  )

  static func matches(in content: String) -> [NostrEventLinkMatch] {
    guard let regex else { return [] }

    let source = content as NSString
    return WebURLRanges.excludingURLs(
      regex.matches(in: content, range: NSRange(location: 0, length: source.length)),
      in: content
    )
      .compactMap { result in
        guard let range = Range(result.range, in: content) else { return nil }

        let rawText = String(content[range])
        guard let reference = NostrEventReference(rawValue: rawText) else {
          return nil
        }

        let normalizedLink = rawText.lowercased().hasPrefix("nostr:")
          ? rawText
          : "nostr:\(rawText)"
        return NostrEventLinkMatch(
          range: range,
          reference: reference,
          url: URL(string: normalizedLink) ?? reference.url
        )
      }
  }

  static func firstReference(in content: String) -> NostrEventReference? {
    matches(in: content).first?.reference
  }

  /// Distinct referenced events, in order of appearance, up to `limit`.
  static func references(in content: String, limit: Int) -> [NostrEventReference] {
    var seen = Set<String>()
    var references: [NostrEventReference] = []
    for match in matches(in: content) where references.count < limit {
      guard seen.insert(match.reference.id).inserted else { continue }
      references.append(match.reference)
    }
    return references
  }

  /// Removes every link to one of `references` (including repeats of the same event).
  static func removing(_ references: [NostrEventReference], from content: String) -> String {
    let ids = Set(references.map(\.id))
    guard !ids.isEmpty else { return content }

    var result = content
    for match in matches(in: content).reversed() where ids.contains(match.reference.id) {
      result.removeSubrange(match.range)
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func isOnlyEventLink(_ content: String) -> Bool {
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let match = matches(in: trimmed).first else { return false }
    return match.range.lowerBound == trimmed.startIndex
      && match.range.upperBound == trimmed.endIndex
  }

  static func removingFirstReference(from content: String) -> String {
    guard let match = matches(in: content).first else { return content }

    var result = content
    result.removeSubrange(match.range)
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// A NIP-19 `naddr`: a replaceable/addressable event (e.g. a NIP-23 article)
/// identified by kind, author and `d` identifier rather than by event id.
struct NostrAddressReference: Hashable, Sendable, Identifiable {
  let kind: Int
  let publicKey: String
  let identifier: String
  let relayHints: [String]
  /// The `naddr1…` string, lowercased.
  let encoded: String

  var id: String { coordinate }

  /// `kind:pubkey:d`, as used in `a` tags.
  var coordinate: String { "\(kind):\(publicKey):\(identifier)" }

  /// Long-form content (NIP-23) shown as an article card.
  var isArticle: Bool { kind == 30023 || kind == 30024 }

  /// A public web page for the event, for reading outside the app.
  var webURL: URL? { URL(string: "https://njump.me/\(encoded)") }

  /// One relay filter object selecting this event.
  var filterJSON: String? {
    let filter: [String: Any] = [
      "kinds": [kind],
      "authors": [publicKey],
      "#d": [identifier],
      "limit": 1,
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: filter) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  func matches(_ event: Event) -> Bool {
    event.kind.integerValue == kind
      && event.publicKey.lowercased() == publicKey
      && (event.tags.first { $0.id == "d" }?.otherInformation.first ?? "") == identifier
  }

  init?(rawValue: String) {
    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let token = trimmed.range(of: "nostr:", options: [.anchored, .caseInsensitive]) != nil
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
        if let relay = String(data: value, encoding: .utf8), !relay.isEmpty {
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
    self.publicKey = publicKey
    self.identifier = identifier
    self.relayHints = relayHints
    self.encoded = token.lowercased()
  }

  init?(url: URL) {
    guard url.scheme?.lowercased() == "nostr" else { return nil }
    self.init(rawValue: url.absoluteString)
  }

  /// Short, human-readable label shown in place of the raw `naddr1…` string.
  var displayLabel: String {
    let title = identifier
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .prefix(48)
    let noun: String
    switch kind {
    case 30023: noun = "Article"
    case 30024: noun = "Draft"
    case 30311: noun = "Live event"
    case 30402, 30403: noun = "Listing"
    case 31922, 31923: noun = "Calendar event"
    default: noun = "Addressable event"
    }
    return title.isEmpty ? noun : "\(noun) “\(title)”"
  }
}

struct NostrAddressLinkMatch {
  let range: Range<String.Index>
  let reference: NostrAddressReference
  let url: URL
}

/// A NIP-23 long-form article: what its card needs.
/// Any addressable event (`naddr`) as a compact card: title, summary,
/// picture and kind, read from the tags most kinds share (`title`/`name`,
/// `summary`/`description`, `image`/`thumb`/`picture`/`icon`, NIP-31 `alt`).
struct NostrAddressableSummary: Hashable, Sendable {
  let kind: Int
  let kindLabel: String
  let systemImage: String
  let title: String
  let summary: String
  let imageURL: URL?
  let publicKey: String
  let updatedAt: Date

  init(event: Event) {
    func tag(_ name: String) -> String? {
      event.tags.first { $0.id == name }?.otherInformation.first?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .nonEmpty
    }
    func webURL(_ text: String?) -> URL? {
      text.flatMap(URL.init(string:)).flatMap {
        ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil
      }
    }
    // Some kinds (e.g. 31990 app handlers) keep kind-0-style JSON metadata.
    let metadata = (try? JSONSerialization.jsonObject(with: Data(event.content.utf8))) as? [String: Any]
    func metadataText(_ key: String) -> String? {
      (metadata?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    }

    kind = event.kind.integerValue
    let alt = tag("alt")
    let label = Self.label(kind: kind, alt: alt)
    kindLabel = label.title
    systemImage = label.systemImage
    publicKey = event.publicKey.lowercased()
    updatedAt = Date(timeIntervalSince1970: TimeInterval(event.createdAt.timestamp))

    title = tag("title") ?? tag("name") ?? metadataText("display_name") ?? metadataText("name")
      ?? alt ?? tag("d") ?? "Untitled"

    let plainContent = metadata == nil
      ? event.content.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
      : nil
    summary = String(
      (tag("summary") ?? tag("description") ?? metadataText("about") ?? plainContent ?? "").prefix(280)
    )

    // `icon` may be a Blossom hash, served by the event's `server` tags.
    let icon = tag("icon").flatMap { value -> URL? in
      if let url = webURL(value) { return url }
      guard value.count == 64, value.allSatisfy(\.isHexDigit),
        let server = tag("server").flatMap(webURL)
      else { return nil }
      return server.appendingPathComponent(value)
    }
    imageURL = webURL(tag("image")) ?? webURL(tag("thumb")) ?? webURL(tag("picture"))
      ?? webURL(metadataText("picture")) ?? icon ?? webURL(tag("banner"))
  }

  /// A name and symbol for well-known kinds; otherwise the event's own NIP-31
  /// `alt` description, or a generic one.
  static func label(kind: Int, alt: String?) -> (title: String, systemImage: String) {
    switch kind {
    case 30023: return ("Article", "doc.text")
    case 30024: return ("Draft", "doc.text")
    case 30311: return ("Live event", "dot.radiowaves.left.and.right")
    case 30402, 30403: return ("Listing", "tag")
    case 31922, 31923: return ("Calendar event", "calendar")
    case 31924: return ("Calendar", "calendar")
    case 34235: return ("Video", "play.rectangle")
    case 34236: return ("Short video", "play.rectangle")
    case 30617: return ("Repository", "chevron.left.forwardslash.chevron.right")
    case 31990, 35129, 35130: return ("App", "app.badge")
    case 30000: return ("Follow set", "person.2")
    case 30003: return ("Bookmarks", "bookmark")
    case 30030: return ("Emoji set", "face.smiling")
    case 30009: return ("Badge", "rosette")
    case 30040, 30041: return ("Publication", "books.vertical")
    case 30818: return ("Wiki", "book")
    case 34550: return ("Community", "person.3")
    case 39000: return ("Group", "person.3")
    default:
      return (alt.map { String($0.prefix(40)) } ?? "Event", "square.stack")
    }
  }
}

private extension String {
  var nonEmpty: String? { isEmpty ? nil : self }
}

struct NostrArticle: Hashable, Sendable {
  let title: String
  let summary: String
  let imageURL: URL?
  let publishedAt: Date
  let publicKey: String
  let wordCount: Int

  /// Minutes at ~238 words per minute, at least one.
  var readingMinutes: Int { max(1, Int((Double(wordCount) / 238).rounded(.up))) }

  init?(event: Event) {
    let kind = event.kind.integerValue
    guard kind == 30023 || kind == 30024 else { return nil }
    func tag(_ name: String) -> String? {
      event.tags.first { $0.id == name }?.otherInformation.first?
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let content = event.content
    title = tag("title").flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled article"
    summary = tag("summary") ?? ""
    imageURL = tag("image").flatMap(URL.init(string:)).flatMap {
      ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil
    }
    let published = tag("published_at").flatMap(TimeInterval.init)
    publishedAt = Date(timeIntervalSince1970: published ?? TimeInterval(event.createdAt.timestamp))
    publicKey = event.publicKey.lowercased()
    wordCount = content.split { $0.isWhitespace || $0.isNewline }.count
  }
}

enum NostrAddressLinks {
  /// Distinct linked addressable events of any kind, in order, up to `limit`.
  static func addressReferences(in content: String, limit: Int) -> [NostrAddressReference] {
    var seen = Set<String>()
    var references: [NostrAddressReference] = []
    for match in matches(in: content) where references.count < limit {
      guard seen.insert(match.reference.coordinate).inserted else { continue }
      references.append(match.reference)
    }
    return references
  }

  /// Distinct linked articles, in order of appearance, up to `limit`.
  static func articleReferences(in content: String, limit: Int) -> [NostrAddressReference] {
    var seen = Set<String>()
    var references: [NostrAddressReference] = []
    for match in matches(in: content) where references.count < limit && match.reference.isArticle {
      guard seen.insert(match.reference.coordinate).inserted else { continue }
      references.append(match.reference)
    }
    return references
  }

  /// Removes every link to one of `references`; their cards stand in for them.
  static func removing(_ references: [NostrAddressReference], from content: String) -> String {
    let coordinates = Set(references.map(\.coordinate))
    guard !coordinates.isEmpty else { return content }

    var result = content
    for match in matches(in: content).reversed() where coordinates.contains(match.reference.coordinate) {
      result.removeSubrange(match.range)
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static let regex = try? NSRegularExpression(
    pattern: "(?<![A-Za-z0-9_/:])(?:nostr:)?(naddr1[023456789acdefghjklmnpqrstuvwxyz]+)",
    options: [.caseInsensitive]
  )

  static func matches(in content: String) -> [NostrAddressLinkMatch] {
    guard let regex else { return [] }

    let source = content as NSString
    return WebURLRanges.excludingURLs(
      regex.matches(in: content, range: NSRange(location: 0, length: source.length)),
      in: content
    )
      .compactMap { result in
        guard result.numberOfRanges > 1,
          let range = Range(result.range, in: content),
          let tokenRange = Range(result.range(at: 1), in: content)
        else { return nil }

        let token = content[tokenRange].lowercased()
        guard let reference = NostrAddressReference(rawValue: token),
          let url = URL(string: "nostr:\(token)")
        else { return nil }

        return NostrAddressLinkMatch(range: range, reference: reference, url: url)
      }
  }
}

/// NIP-A0 voice messages: a root message (1222) and a reply (1244). The content
/// is the audio file's URL; an `imeta` tag may carry duration and waveform.
enum VoiceMessageKind {
  static let root = 1222
  static let reply = 1244
  static let all = [root, reply]
}

/// The event kinds the event view renders as a post. Feeds request all of
/// them (plus reposts), so a profile or timeline shows real activity: notes,
/// polls, voice messages and comments, not only kind 1.
enum FeedEventKind {
  static let textNote = 1
  static let repost = 6
  static let genericRepost = 16
  static let comment = 1111

  /// Kinds rendered by the event view.
  static let content: Set<Int> = Set([textNote, comment, NostrPoll.kind] + VoiceMessageKind.all)
  /// Content kinds that always answer something (NIP-22 comments, voice replies).
  static let replies: Set<Int> = [comment, VoiceMessageKind.reply]
  static let reposts: Set<Int> = [repost, genericRepost]
  /// Every kind a feed asks relays for.
  static let requested: [Int] = content.sorted() + reposts.sorted()
}

/// Kinds a quote (single-event lookup) accepts besides kind 1.
enum LookupOnlyEventKind {
  static let all = FeedEventKind.content.subtracting([FeedEventKind.textNote]).sorted()
}

/// A NIP-88 poll (kind 1068): the content is the question; `option` tags are
/// the choices; `polltype` is single- or multiple-choice; `endsAt` closes it;
/// `relay` tags say where responses (kind 1018) belong.
struct NostrPoll: Hashable, Sendable {
  static let kind = 1068
  static let responseKind = 1018

  struct Option: Hashable, Sendable, Identifiable {
    let id: String
    let label: String
  }

  let id: String
  let publicKey: String
  let question: String
  let options: [Option]
  let isMultipleChoice: Bool
  let endsAt: Date?
  let relayHints: [String]

  init?(id: String, publicKey: String, kind: Int, content: String, tags: [NostrTag]) {
    guard kind == Self.kind else { return nil }
    var seen = Set<String>()
    let options = tags.compactMap { tag -> Option? in
      guard tag.id == "option", tag.values.count >= 2 else { return nil }
      let optionID = tag.values[0]
      let label = tag.values[1].trimmingCharacters(in: .whitespacesAndNewlines)
      guard !optionID.isEmpty, !label.isEmpty, seen.insert(optionID).inserted else { return nil }
      return Option(id: optionID, label: label)
    }
    guard options.count >= 2 else { return nil }

    self.id = id
    self.publicKey = publicKey
    self.question = content.trimmingCharacters(in: .whitespacesAndNewlines)
    self.options = Array(options.prefix(20))
    self.isMultipleChoice = tags.first { $0.id == "polltype" }?.values.first == "multiplechoice"
    self.endsAt = tags.first { $0.id == "endsAt" }?.values.first
      .flatMap(TimeInterval.init)
      .map(Date.init(timeIntervalSince1970:))
    self.relayHints = tags.filter { $0.id == "relay" }.compactMap(\.values.first)
  }

  func isEnded(at now: Date = Date()) -> Bool {
    endsAt.map { $0 <= now } ?? false
  }
}

/// Votes counted the NIP-88 way: one response per person (their latest before
/// the poll ends); single-choice polls count only the first option named.
struct NostrPollTally: Hashable, Sendable {
  struct Response: Hashable, Sendable {
    let publicKey: String
    let createdAt: Date
    let optionIDs: [String]
  }

  let votesByOption: [String: Int]
  let voterCount: Int
  let viewerChoices: Set<String>

  init(votesByOption: [String: Int], voterCount: Int, viewerChoices: Set<String>) {
    self.votesByOption = votesByOption
    self.voterCount = voterCount
    self.viewerChoices = viewerChoices
  }

  init(poll: NostrPoll, responses: [Response], viewerPublicKey: String?) {
    let validOptions = Set(poll.options.map(\.id))
    var latest: [String: Response] = [:]
    for response in responses {
      if let endsAt = poll.endsAt, response.createdAt > endsAt { continue }
      if let current = latest[response.publicKey], current.createdAt >= response.createdAt { continue }
      latest[response.publicKey] = response
    }

    var votes: [String: Int] = [:]
    var viewerChoices = Set<String>()
    var voters = 0
    for (publicKey, response) in latest {
      var choices = response.optionIDs.filter(validOptions.contains)
      choices = poll.isMultipleChoice ? Array(Set(choices)) : Array(choices.prefix(1))
      guard !choices.isEmpty else { continue }
      voters += 1
      for choice in choices { votes[choice, default: 0] += 1 }
      if publicKey == viewerPublicKey?.lowercased() { viewerChoices = Set(choices) }
    }
    self.votesByOption = votes
    self.voterCount = voters
    self.viewerChoices = viewerChoices
  }

  init(poll: NostrPoll, events: [Event], viewerPublicKey: String?) {
    let responses = events
      .filter { event in
        event.kind.integerValue == NostrPoll.responseKind
          && event.tags.contains { $0.id == "e" && $0.otherInformation.first == poll.id }
      }
      .map { event in
        Response(
          publicKey: event.publicKey.lowercased(),
          createdAt: Date(timeIntervalSince1970: TimeInterval(event.createdAt.timestamp)),
          optionIDs: event.tags.filter { $0.id == "response" }.compactMap(\.otherInformation.first)
        )
      }
    self.init(poll: poll, responses: responses, viewerPublicKey: viewerPublicKey)
  }

  /// Share of voters who picked `optionID`, 0…1.
  func share(of optionID: String) -> Double {
    guard voterCount > 0 else { return 0 }
    return Double(votesByOption[optionID] ?? 0) / Double(voterCount)
  }
}

/// The `imeta` waveform and duration of a NIP-A0 voice message.
struct VoiceMessageMetadata: Hashable, Sendable {
  /// Amplitudes scaled to 0.15…1, at most `maximumBars` values.
  let samples: [Double]
  let duration: TimeInterval

  static let maximumBars = 44

  init?(url: URL, tags: [NostrTag]) {
    let target = url.absoluteString
    var fields: [String: String] = [:]
    for tag in tags where tag.id == "imeta" {
      var tagFields: [String: String] = [:]
      for value in tag.values {
        let parts = value.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2 { tagFields[parts[0]] = parts[1] }
      }
      if tagFields["url"] == target {
        fields = tagFields
        break
      }
    }

    let amplitudes = (fields["waveform"] ?? "")
      .split(separator: " ")
      .compactMap { Double($0) }
      .filter(\.isFinite)
    let duration = fields["duration"].flatMap(TimeInterval.init) ?? 0
    guard !amplitudes.isEmpty || duration > 0 else { return nil }

    self.samples = Self.bars(from: amplitudes)
    self.duration = duration.isFinite ? max(0, duration) : 0
  }

  /// Averages into at most `maximumBars` buckets and stretches the range so
  /// quiet and loud passages stay distinguishable.
  private static func bars(from amplitudes: [Double]) -> [Double] {
    guard !amplitudes.isEmpty else { return [] }
    let count = min(maximumBars, amplitudes.count)
    let buckets: [Double] = (0..<count).map { index in
      let start = index * amplitudes.count / count
      let end = max(start + 1, (index + 1) * amplitudes.count / count)
      let slice = amplitudes[start..<end]
      return slice.reduce(0, +) / Double(slice.count)
    }
    guard let low = buckets.min(), let high = buckets.max(), high > low else {
      return buckets.map { _ in 0.6 }
    }
    return buckets.map { 0.15 + 0.85 * ($0 - low) / (high - low) }
  }
}

/// NIP-10 thread position of a kind-1 reply, read from its `e` tags: marked
/// `root`/`reply` tags first, then the deprecated positional form.
enum NIP10ReplyReferences {
  /// The note this one directly answers.
  static func parent(in tags: [NostrTag]) -> NostrEventReference? {
    let eventTags = threadTags(in: tags)
    let tag = eventTags.first { marker(in: $0) == "reply" }
      ?? eventTags.first { marker(in: $0) == "root" }.flatMap { root in
        eventTags.contains { marker(in: $0) != nil } ? root : nil
      }
      ?? eventTags.last
    return tag.flatMap(reference(from:))
  }

  /// The note that started the thread.
  static func root(in tags: [NostrTag]) -> NostrEventReference? {
    let eventTags = threadTags(in: tags)
    let tag = eventTags.first { marker(in: $0) == "root" } ?? eventTags.first
    return tag.flatMap(reference(from:))
  }

  private static func threadTags(in tags: [NostrTag]) -> [NostrTag] {
    tags.filter { $0.id.lowercased() == "e" && marker(in: $0) != "mention" }
  }

  private static func marker(in tag: NostrTag) -> String? {
    guard tag.values.count > 2 else { return nil }
    let value = tag.values[2].lowercased()
    return value.isEmpty ? nil : value
  }

  private static func reference(from tag: NostrTag) -> NostrEventReference? {
    guard let id = tag.values.first?.lowercased(), id.count == 64 else { return nil }
    let relayHint = tag.values.count > 1 ? tag.values[1] : ""
    let publicKey = tag.values.count > 3 ? tag.values[3].lowercased() : ""
    return NostrEventReference(
      id: id,
      relayHints: relayHint.isEmpty ? [] : [relayHint],
      kind: 1,
      publicKey: publicKey.count == 64 ? publicKey : nil
    )
  }
}

struct NostrTag: Hashable, Sendable {
  let id: String
  let values: [String]

  init(id: String, values: [String]) {
    self.id = id
    self.values = values
  }

  init(eventTag: EventTag) {
    self.id = eventTag.id
    self.values = eventTag.otherInformation
  }

  /// Tags as JSON arrays (`[["e","…"],…]`) for the cache.
  static func encoded(_ tags: [NostrTag]) -> String {
    guard !tags.isEmpty,
      let data = try? JSONSerialization.data(withJSONObject: tags.map { [$0.id] + $0.values })
    else { return "" }
    return String(decoding: data, as: UTF8.self)
  }

  static func decoded(_ text: String) -> [NostrTag] {
    guard !text.isEmpty,
      let arrays = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String]]
    else { return [] }
    return arrays.compactMap { array in
      array.first.map { NostrTag(id: $0, values: Array(array.dropFirst())) }
    }
  }
}

struct FeedItem: Identifiable, Hashable, Sendable {
  let id: String
  let eventId: String
  let pubkey: String
  let createdAt: Date
  let eventCreatedAt: Date
  let createdAtTimestamp: Int64
  let content: String
  let tags: [NostrTag]
  let replyTo: String?
  let rootEventId: String?
  let hashtags: [String]
  let isSensitiveContent: Bool
  let sensitiveContentReason: String
  let repost: FeedRepost?
  /// The event's kind (the reposted event's, for reposts); see `FeedEventKind`.
  private(set) var kind = 1

  var actorPublicKey: String {
    repost?.publicKey ?? pubkey
  }

  var isEligibleForFeed: Bool {
    TextNoteFeedPolicy.accepts(content: content)
      && (repost != nil || !isReply)
  }

  var isReply: Bool {
    guard repost == nil else { return false }
    return FeedEventKind.replies.contains(kind)
      || replyTo?.isEmpty == false || rootEventId?.isEmpty == false
  }

  init(
    id: String,
    eventId: String? = nil,
    pubkey: String,
    createdAt: Date,
    eventCreatedAt: Date? = nil,
    createdAtTimestamp: Int64,
    content: String,
    tags: [NostrTag],
    replyTo: String?,
    rootEventId: String?,
    hashtags: [String],
    isSensitiveContent: Bool,
    sensitiveContentReason: String,
    repost: FeedRepost? = nil
  ) {
    self.id = id
    self.eventId = eventId ?? id
    self.pubkey = pubkey
    self.createdAt = createdAt
    self.eventCreatedAt = eventCreatedAt ?? createdAt
    self.createdAtTimestamp = createdAtTimestamp
    self.content = content
    self.tags = tags
    self.replyTo = replyTo
    self.rootEventId = rootEventId
    self.hashtags = hashtags
    self.isSensitiveContent = isSensitiveContent
      || ContentSafetyPolicy.hasSensitiveHashtag(hashtags)
    self.sensitiveContentReason = sensitiveContentReason
    self.repost = repost
  }

  init(event: Event) {
    self.init(textNoteEvent: event)
  }

  init(textNoteEvent event: Event) {
    let tags = event.tags.map(NostrTag.init(eventTag:))
    let replyTags = tags.filter {
      $0.id.lowercased() == "e" && !Self.hasMarker("mention", in: $0)
    }
    let parsedRootEventID =
      Self.eventID(in: replyTags, marker: "root") ?? replyTags.first?.values.first
    let parsedReplyEventID =
      Self.eventID(in: replyTags, marker: "reply") ?? replyTags.last?.values.first
    let rootEventId = parsedRootEventID == event.id ? nil : parsedRootEventID
    let replyTo = parsedReplyEventID == event.id ? rootEventId : parsedReplyEventID
    let sensitiveWarning = Self.contentWarning(from: tags)
    let hashtags = Self.hashtags(from: tags)
    let timestamp = Int64(event.createdAt.timestamp)

    self.init(
      id: event.id,
      pubkey: event.publicKey,
      createdAt: Date(timeIntervalSince1970: TimeInterval(timestamp)),
      createdAtTimestamp: timestamp,
      content: event.content,
      tags: tags,
      replyTo: replyTo,
      rootEventId: rootEventId,
      hashtags: hashtags,
      isSensitiveContent: sensitiveWarning.isSensitive,
      sensitiveContentReason: sensitiveWarning.reason
    )
  }

  init?(networkEvent event: Event, includeReplies: Bool = false) {
    switch event.kind {
    case _ where FeedEventKind.content.contains(event.kind.integerValue):
      guard TextNoteFeedPolicy.accepts(content: event.content) else { return nil }
      self.init(textNoteEvent: event)
      self.kind = event.kind.integerValue
      guard includeReplies || isEligibleForFeed else { return nil }
    case .custom(let kind) where FeedEventKind.reposts.contains(kind):
      guard let originalEvent = RRepost.embeddedTextNoteEvent(from: event),
        TextNoteFeedPolicy.accepts(content: originalEvent.content)
      else {
        return nil
      }
      self.init(repostEvent: event, originalEvent: originalEvent)
    default:
      return nil
    }
  }

  init(repostEvent: Event, originalEvent: Event) {
    var originalItem = FeedItem(textNoteEvent: originalEvent)
    originalItem.kind = originalEvent.kind.integerValue
    let timestamp = Int64(repostEvent.createdAt.timestamp)
    self.init(
      id: repostEvent.id,
      eventId: originalItem.eventId,
      pubkey: originalItem.pubkey,
      createdAt: Date(timeIntervalSince1970: TimeInterval(timestamp)),
      eventCreatedAt: originalItem.eventCreatedAt,
      createdAtTimestamp: timestamp,
      content: originalItem.content,
      tags: originalItem.tags,
      replyTo: originalItem.replyTo,
      rootEventId: originalItem.rootEventId,
      hashtags: originalItem.hashtags,
      isSensitiveContent: originalItem.isSensitiveContent,
      sensitiveContentReason: originalItem.sensitiveContentReason,
      repost: FeedRepost(repostEvent: repostEvent)
    )
    kind = originalItem.kind
  }

  init(textNote: RTextNote) {
    self.init(
      id: textNote.eventId,
      eventId: textNote.eventId,
      pubkey: textNote.publicKey,
      createdAt: textNote.createdAt,
      eventCreatedAt: textNote.createdAt,
      createdAtTimestamp: Int64(textNote.createdAt.timeIntervalSince1970),
      content: textNote.content,
      tags: textNote.feedTags,
      replyTo: textNote.replyEventId.isEmpty ? textNote.reply?.eventId : textNote.replyEventId,
      rootEventId: textNote.rootEventId.isEmpty ? textNote.rootReply?.eventId : textNote.rootEventId,
      hashtags: textNote.taggedHashtags,
      isSensitiveContent: textNote.isSensitiveContent,
      sensitiveContentReason: textNote.sensitiveContentReason
    )
    kind = textNote.kind
  }

  init?(repost: RRepost) {
    guard let textNote = repost.targetTextNote,
      TextNoteFeedPolicy.accepts(content: textNote.content)
    else {
      return nil
    }
    self.init(
      id: repost.eventId,
      eventId: textNote.eventId,
      pubkey: textNote.publicKey,
      createdAt: repost.createdAt,
      eventCreatedAt: textNote.createdAt,
      createdAtTimestamp: Int64(repost.createdAt.timeIntervalSince1970),
      content: textNote.content,
      tags: textNote.feedTags,
      replyTo: textNote.replyEventId.isEmpty ? textNote.reply?.eventId : textNote.replyEventId,
      rootEventId: textNote.rootEventId.isEmpty ? textNote.rootReply?.eventId : textNote.rootEventId,
      hashtags: textNote.taggedHashtags,
      isSensitiveContent: textNote.isSensitiveContent,
      sensitiveContentReason: textNote.sensitiveContentReason,
      repost: FeedRepost(repost: repost)
    )
    kind = textNote.kind
  }

  init(summary: PersistedTextNoteSummary) {
    self.init(
      id: summary.id,
      eventId: summary.eventId,
      pubkey: summary.publicKey,
      createdAt: summary.createdAt,
      eventCreatedAt: summary.eventCreatedAt,
      createdAtTimestamp: Int64(summary.createdAt.timeIntervalSince1970),
      content: summary.content,
      tags: summary.tags.isEmpty ? summary.hashtags.map { NostrTag(id: "t", values: [$0]) } : summary.tags,
      replyTo: summary.replyEventId,
      rootEventId: nil,
      hashtags: summary.hashtags,
      isSensitiveContent: summary.isSensitiveContent,
      sensitiveContentReason: summary.sensitiveContentReason,
      repost: summary.repost
    )
    kind = summary.kind
  }

  var sensitiveContentLabel: String {
    let trimmedReason = sensitiveContentReason.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmedReason.isEmpty ? "Sensitive content" : trimmedReason
  }

  private static func eventID(in tags: [NostrTag], marker: String) -> String? {
    tags.first {
      $0.values.dropFirst().contains { $0.lowercased() == marker }
    }?.values.first
  }

  private static func hasMarker(_ marker: String, in tag: NostrTag) -> Bool {
    tag.values.dropFirst().contains { $0.lowercased() == marker }
  }

  private static func hashtags(from tags: [NostrTag]) -> [String] {
    tags
      .filter { $0.id.lowercased() == "t" }
      .compactMap { $0.values.first?.lowercased() }
      .map { String($0.drop(while: { $0 == "#" })) }
      .filter { !$0.isEmpty }
      .uniqued()
  }

  private static func contentWarning(from tags: [NostrTag]) -> (isSensitive: Bool, reason: String) {
    ContentSafetyPolicy.contentWarning(from: tags)
  }
}

struct FeedRepost: Hashable, Sendable {
  let eventId: String
  let publicKey: String
  let createdAt: Date
  let createdAtTimestamp: Int64

  init(eventId: String, publicKey: String, createdAt: Date, createdAtTimestamp: Int64) {
    self.eventId = eventId
    self.publicKey = publicKey
    self.createdAt = createdAt
    self.createdAtTimestamp = createdAtTimestamp
  }

  init(repostEvent event: Event) {
    let timestamp = Int64(event.createdAt.timestamp)
    self.init(
      eventId: event.id,
      publicKey: event.publicKey,
      createdAt: Date(timeIntervalSince1970: TimeInterval(timestamp)),
      createdAtTimestamp: timestamp
    )
  }

  init(repost: RRepost) {
    self.init(
      eventId: repost.eventId,
      publicKey: repost.publicKey,
      createdAt: repost.createdAt,
      createdAtTimestamp: Int64(repost.createdAt.timeIntervalSince1970)
    )
  }
}

extension TextNoteFeedScope {
  func matches(_ item: FeedItem) -> Bool {
    matches(actorPublicKey: item.actorPublicKey, contentPublicKey: item.pubkey, content: item.content)
      || matchesFeedHashtags(item.hashtags)
  }

  private func matchesFeedHashtags(_ hashtags: [String]) -> Bool {
    let normalizedHashtags = Set(Self.normalizedTerms(hashtags))
    guard !normalizedHashtags.isEmpty else { return false }

    switch self {
    case .global:
      return true
    case .authors:
      return false
    case .terms, .verse:
      return !normalizedHashtags.isDisjoint(with: Set(relayHashtags))
    }
  }
}

// MARK: Event data module (temporal text note)
@Model
class RTextNote {
  @Attribute(.unique) var eventId: String
  var publicKey: String
  var content: String
  var createdAt: Date
  var userProfile: RUserProfile?
  var rootReply: RTextNote?
  var reply: RTextNote?
  var rootEventId: String = ""
  var replyEventId: String = ""
  var isSensitiveContent: Bool = false
  var sensitiveContentReason: String = ""
  var lastProfileFetchDate: Date?
  var taggedHashtagsText: String = ""
  /// The event kind (see `FeedEventKind`); rows saved before this was kept are notes.
  var kind: Int = 1
  /// All tags, as `NostrTag.encoded`; empty for rows saved before tags were kept.
  var tagsText: String = ""

  /// Stored tags, or the hashtags for rows saved before tags were kept.
  var feedTags: [NostrTag] {
    let tags = NostrTag.decoded(tagsText)
    return tags.isEmpty ? taggedHashtags.map { NostrTag(id: "t", values: [$0]) } : tags
  }

  init(
    eventId: String,
    publicKey: String,
    content: String,
    createdAt: Date,
    userProfile: RUserProfile? = nil,
    rootReply: RTextNote? = nil,
    reply: RTextNote? = nil,
    rootEventId: String = "",
    replyEventId: String = "",
    isSensitiveContent: Bool = false,
    sensitiveContentReason: String = "",
    lastProfileFetchDate: Date? = nil,
    taggedHashtagsText: String = "",
    kind: Int = 1,
    tagsText: String = ""
  ) {
    self.kind = kind
    self.tagsText = tagsText
    self.eventId = eventId
    self.publicKey = publicKey
    self.content = content
    self.createdAt = createdAt
    self.userProfile = userProfile
    self.rootReply = rootReply
    self.reply = reply
    self.rootEventId = rootEventId
    self.replyEventId = replyEventId
    self.isSensitiveContent = isSensitiveContent
    self.sensitiveContentReason = sensitiveContentReason
    self.lastProfileFetchDate = lastProfileFetchDate
    self.taggedHashtagsText = taggedHashtagsText
  }

  var taggedHashtags: [String] {
    taggedHashtagsText
      .components(separatedBy: " ")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty }
  }

  var sensitiveContentLabel: String {
    let trimmedReason = sensitiveContentReason.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmedReason.isEmpty ? "Sensitive content" : trimmedReason
  }

  var contentFormatted: AttributedString? {
    let displayContent = NostrInlineText.displayContent(content)
    guard !displayContent.isEmpty else { return nil }
    return try? AttributedString(
      markdown: displayContent,
      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    )
  }

  // First image URL (kept for backwards compatibility)
  var imageUrl: URL? {
    imageUrls.first
  }

  // All image URLs detected in content
  var imageUrls: [URL] {
    guard let content = contentFormatted else { return [] }
    var urls: [URL] = []
    for run in content.runs {
      if let link = run.link {
        let absolute = link.absoluteURL
        if absolute.isImageType() {
          urls.append(absolute)
        }
      }
    }
    return urls
  }

  // First video URL (kept as-is)
  var videoUrl: URL? {
    guard let content = contentFormatted else { return nil }
    for run in content.runs {
      if let link = run.link, link.absoluteURL.isVideoType() {
        return link.absoluteURL
      }
    }
    return nil
  }

  // Content with image links removed, preserving other text/links
  var contentWithoutImageLinks: AttributedString? {
    guard let attributed = contentFormatted else { return nil }
    var result = AttributedString()
    for run in attributed.runs {
      // Each run represents a contiguous range of attributes and characters
      let slice = attributed[run.range]
      if let link = run.link, link.absoluteURL.isImageType() {
        // Skip runs that are image links
        continue
      } else {
        result.append(slice)
      }
    }
    return result
  }
}

@Model
class RRepost {
  @Attribute(.unique) var eventId: String
  var publicKey: String
  var createdAt: Date
  var targetEventId: String
  var targetPublicKey: String
  var userProfile: RUserProfile?
  var targetTextNote: RTextNote?

  init(
    eventId: String,
    publicKey: String,
    createdAt: Date,
    targetEventId: String,
    targetPublicKey: String,
    userProfile: RUserProfile? = nil,
    targetTextNote: RTextNote? = nil
  ) {
    self.eventId = eventId
    self.publicKey = publicKey
    self.createdAt = createdAt
    self.targetEventId = targetEventId
    self.targetPublicKey = targetPublicKey
    self.userProfile = userProfile
    self.targetTextNote = targetTextNote
  }
}

// MARK: Event data module
class TextNoteVM: ObservableObject {
  @Published var publicKey: String
  @Published var content: String
  @Published var createdAt: Date
  @Published var userProfile: RUserProfile?
  @Published var rootReply: RTextNote?
  @Published var reply: RTextNote?
  @Published var isSensitiveContent: Bool
  @Published var sensitiveContentReason: String

  init(from textNote: RTextNote) {
    self.publicKey = textNote.publicKey
    self.content = textNote.content
    self.createdAt = textNote.createdAt
    self.userProfile = textNote.userProfile
    self.rootReply = textNote.rootReply
    self.reply = textNote.reply
    self.isSensitiveContent = textNote.isSensitiveContent
    self.sensitiveContentReason = textNote.sensitiveContentReason
  }
}

extension RTextNote {
  static func create(with event: Event) -> RTextNote {
    let sensitiveWarning = contentWarning(from: event)
    let replyTargets = replyTargets(from: event)
    return RTextNote(
      eventId: event.id,
      publicKey: event.publicKey,
      content: event.content,
      createdAt: Date(timeIntervalSince1970: Double(event.createdAt.timestamp)),
      rootEventId: replyTargets.root,
      replyEventId: replyTargets.reply,
      isSensitiveContent: sensitiveWarning.isSensitive,
      sensitiveContentReason: sensitiveWarning.reason,
      taggedHashtagsText: hashtags(from: event).joined(separator: " "),
      kind: event.kind.integerValue,
      tagsText: NostrTag.encoded(event.tags.map(NostrTag.init(eventTag:)))
    )
  }

  static func hashtags(from event: Event) -> [String] {
    event.tags
      .filter { $0.id.lowercased() == "t" }
      .compactMap { $0.otherInformation.first?.lowercased() }
      .map { String($0.drop(while: { $0 == "#" })) }
      .filter { !$0.isEmpty }
      .uniqued()
  }

  private static func contentWarning(from event: Event) -> (isSensitive: Bool, reason: String) {
    ContentSafetyPolicy.contentWarning(from: event.tags.map(NostrTag.init(eventTag:)))
  }

  private static func replyTargets(from event: Event) -> (root: String, reply: String) {
    let eventTags = event.tags.filter { $0.id.lowercased() == "e" }
    guard !eventTags.isEmpty else { return ("", "") }

    let replyCandidateTags = eventTags.filter { !hasMarker("mention", in: $0) }
    guard !replyCandidateTags.isEmpty else { return ("", "") }

    let root = eventID(in: replyCandidateTags, marker: "root")
      ?? replyCandidateTags.first?.otherInformation.first ?? ""
    let reply = eventID(in: replyCandidateTags, marker: "reply")
      ?? replyCandidateTags.last?.otherInformation.first ?? root

    let normalizedRoot = root == event.id ? "" : root
    let normalizedReply = reply == event.id ? normalizedRoot : reply
    return (normalizedRoot, normalizedReply)
  }

  private static func eventID(in tags: [EventTag], marker: String) -> String? {
    tags.first {
      $0.otherInformation.dropFirst().contains { $0.lowercased() == marker }
    }?.otherInformation.first
  }

  private static func hasMarker(_ marker: String, in tag: EventTag) -> Bool {
    tag.otherInformation.dropFirst().contains { $0.lowercased() == marker }
  }
}

extension RRepost {
  static func create(with event: Event, targetTextNote: RTextNote? = nil) -> RRepost? {
    guard let targetEventId = targetEventID(from: event) else { return nil }
    let targetPublicKey = targetPublicKey(from: event) ?? targetTextNote?.publicKey ?? ""
    guard !targetPublicKey.isEmpty else { return nil }

    return RRepost(
      eventId: event.id,
      publicKey: event.publicKey,
      createdAt: Date(timeIntervalSince1970: Double(event.createdAt.timestamp)),
      targetEventId: targetEventId,
      targetPublicKey: targetPublicKey,
      targetTextNote: targetTextNote
    )
  }

  static func targetEventID(from event: Event) -> String? {
    event.tags.first { $0.id.lowercased() == "e" }?.otherInformation.first
  }

  static func targetPublicKey(from event: Event) -> String? {
    event.tags.first { $0.id.lowercased() == "p" }?.otherInformation.first
  }

  static func embeddedTextNoteEvent(from repostEvent: Event) -> Event? {
    guard let data = repostEvent.content.data(using: .utf8),
      let event = try? JSONDecoder().decode(Event.self, from: data),
      FeedEventKind.content.contains(event.kind.integerValue)
    else {
      return nil
    }

    return event
  }
}
