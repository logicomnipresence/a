import Foundation
import NostrKit
import SwiftData

enum CommentProtocolKind: String, Codable, Hashable, Sendable {
  case nip10
  case nip22
}

enum ThreadReference: Hashable, Sendable {
  case event(
    id: String,
    kind: Int,
    publicKey: String?,
    relayHints: [String]
  )
  case address(
    coordinate: String,
    eventID: String?,
    kind: Int,
    publicKey: String?,
    relayHints: [String]
  )
  case external(
    identifier: String,
    kind: String,
    hints: [String]
  )

  var canonicalKey: String {
    switch self {
    case .event(let id, _, _, _):
      return "e:\(id)"
    case .address(let coordinate, _, _, _, _):
      return "a:\(coordinate)"
    case .external(let identifier, let kind, _):
      return "i:\(kind):\(identifier)"
    }
  }

  var eventID: String? {
    switch self {
    case .event(let id, _, _, _): return id
    case .address(_, let eventID, _, _, _): return eventID
    case .external: return nil
    }
  }

  var nostrKind: Int? {
    switch self {
    case .event(_, let kind, _, _), .address(_, _, let kind, _, _): return kind
    case .external: return nil
    }
  }

  var externalKind: String? {
    guard case .external(_, let kind, _) = self else { return nil }
    return kind
  }

  var publicKey: String? {
    switch self {
    case .event(_, _, let publicKey, _), .address(_, _, _, let publicKey, _):
      return publicKey
    case .external:
      return nil
    }
  }

  var relayHints: [String] {
    switch self {
    case .event(_, _, _, let relayHints), .address(_, _, _, _, let relayHints):
      return relayHints
    case .external(_, _, let hints):
      return hints
    }
  }

  var primaryRelayHint: String? {
    relayHints.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  }

  var commentProtocol: CommentProtocolKind {
    nostrKind == 1 ? .nip10 : .nip22
  }

  var parentQueryTag: String {
    switch self {
    case .event: return "e"
    case .address: return "a"
    case .external: return "i"
    }
  }

  var parentQueryValue: String {
    switch self {
    case .event(let id, _, _, _): return id
    case .address(let coordinate, _, _, _, _): return coordinate
    case .external(let identifier, _, _): return identifier
    }
  }

}

extension NostrEventReference {
  var threadTarget: ThreadTarget {
    let reference = ThreadReference.event(
      id: id,
      kind: kind ?? 1,
      publicKey: publicKey,
      relayHints: relayHints
    )
    return ThreadTarget(focused: reference)
  }
}

struct ThreadTarget: Hashable, Sendable, Identifiable {
  let focused: ThreadReference
  let root: ThreadReference
  let commentProtocol: CommentProtocolKind
  let participantPublicKeys: Set<String>

  var id: String {
    "\(commentProtocol.rawValue):\(focused.canonicalKey):\(root.canonicalKey)"
  }

  init(
    focused: ThreadReference,
    root: ThreadReference? = nil,
    commentProtocol: CommentProtocolKind? = nil,
    participantPublicKeys: Set<String> = []
  ) {
    let resolvedRoot = root ?? focused
    self.focused = focused
    self.root = resolvedRoot
    self.commentProtocol = commentProtocol ?? resolvedRoot.commentProtocol
    self.participantPublicKeys = participantPublicKeys
  }

  init(item: ThreadItem) {
    self.init(
      focused: item.reference,
      root: item.root,
      commentProtocol: item.commentProtocol,
      participantPublicKeys: item.participantPublicKeys
    )
  }
}

enum ThreadPublishRelayResolver {
  static func resolve(localRelayAddresses: [String], target: ThreadTarget) -> [URL] {
    let candidates = localRelayAddresses
      + target.focused.relayHints
      + target.root.relayHints
    var seen = Set<String>()

    return candidates.compactMap { candidate in
      guard let url = normalizedRelayURL(candidate) else { return nil }
      let key = url.absoluteString.lowercased()
      guard seen.insert(key).inserted else { return nil }
      return url
    }
  }

  private static func normalizedRelayURL(_ rawValue: String) -> URL? {
    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var components = URLComponents(string: trimmed),
      let scheme = components.scheme?.lowercased(),
      ["ws", "wss"].contains(scheme),
      components.host?.isEmpty == false
    else {
      return nil
    }

    components.scheme = scheme
    components.host = components.host?.lowercased()
    if components.path == "/" {
      components.path = ""
    }
    return components.url
  }
}

struct ThreadCursor: Hashable, Sendable {
  let until: Int64

  var date: Date {
    Date(timeIntervalSince1970: TimeInterval(until))
  }
}

struct ThreadPage<Item: Sendable>: Sendable {
  let items: [Item]
  let cursor: ThreadCursor?
  let exhausted: Bool
}

struct ThreadItem: Identifiable, Hashable, Sendable {
  let id: String
  let reference: ThreadReference
  let root: ThreadReference
  let parent: ThreadReference?
  let commentProtocol: CommentProtocolKind
  let publicKey: String
  let kind: Int
  let createdAt: Date
  let content: String
  let tags: [NostrTag]
  let participantPublicKeys: Set<String>
  let isSensitiveContent: Bool
  let sensitiveContentReason: String
  let rawEventJSON: String?

  var target: ThreadTarget {
    ThreadTarget(item: self)
  }

  var isRoot: Bool {
    parent == nil
  }

  init(
    id: String,
    reference: ThreadReference,
    root: ThreadReference,
    parent: ThreadReference?,
    commentProtocol: CommentProtocolKind,
    publicKey: String,
    kind: Int,
    createdAt: Date,
    content: String,
    tags: [NostrTag],
    participantPublicKeys: Set<String>,
    isSensitiveContent: Bool,
    sensitiveContentReason: String,
    rawEventJSON: String?
  ) {
    self.id = id
    self.reference = reference
    self.root = root
    self.parent = parent
    self.commentProtocol = commentProtocol
    self.publicKey = publicKey
    self.kind = kind
    self.createdAt = createdAt
    self.content = content
    self.tags = tags
    self.participantPublicKeys = participantPublicKeys
    self.isSensitiveContent = isSensitiveContent
      || ContentSafetyPolicy.hasSensitiveHashtag(
        tags.filter { $0.id.lowercased() == "t" }.compactMap { $0.values.first }
      )
    self.sensitiveContentReason = sensitiveContentReason
    self.rawEventJSON = rawEventJSON
  }

  init?(event: Event) {
    guard let parsed = ThreadProtocolStrategies.parse(event) else { return nil }
    self = parsed
  }

  init(textNote: RTextNote) {
    let reference = ThreadReference.event(
      id: textNote.eventId,
      kind: 1,
      publicKey: textNote.publicKey,
      relayHints: []
    )
    let rootReference = textNote.rootEventId.isEmpty
      ? reference
      : ThreadReference.event(
        id: textNote.rootEventId,
        kind: 1,
        publicKey: nil,
        relayHints: []
      )
    let parentReference = textNote.replyEventId.isEmpty
      ? nil
      : ThreadReference.event(
        id: textNote.replyEventId,
        kind: 1,
        publicKey: nil,
        relayHints: []
      )

    self.init(
      id: textNote.eventId,
      reference: reference,
      root: rootReference,
      parent: parentReference,
      commentProtocol: .nip10,
      publicKey: textNote.publicKey,
      kind: 1,
      createdAt: textNote.createdAt,
      content: textNote.content,
      tags: textNote.taggedHashtags.map { NostrTag(id: "t", values: [$0]) },
      participantPublicKeys: [],
      isSensitiveContent: textNote.isSensitiveContent,
      sensitiveContentReason: textNote.sensitiveContentReason,
      rawEventJSON: nil
    )
  }
}

struct ThreadRelayQuery: Hashable, Sendable {
  let eventKinds: [Int]
  let indexedTag: String
  let indexedValue: String
  let until: Int64?
  let limit: Int

  /// The query as one NIP-01 filter object, for relays outside the pool.
  var filterJSON: String? {
    var filter: [String: Any] = [
      "kinds": eventKinds,
      "#\(indexedTag)": [indexedValue],
      "limit": limit,
    ]
    if let until { filter["until"] = until }
    guard let data = try? JSONSerialization.data(withJSONObject: filter, options: [.sortedKeys]) else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }
}

enum ThreadProtocolValidationError: LocalizedError {
  case unsupportedTarget
  case malformedNIP10
  case malformedNIP22
  case missingRootKind
  case missingParentKind

  var errorDescription: String? {
    switch self {
    case .unsupportedTarget: return "This event cannot be replied to."
    case .malformedNIP10: return "The NIP-10 thread reference is invalid."
    case .malformedNIP22: return "The NIP-22 comment reference is invalid."
    case .missingRootKind: return "The comment root kind is missing."
    case .missingParentKind: return "The comment parent kind is missing."
    }
  }
}

protocol ThreadProtocolStrategy {
  var protocolKind: CommentProtocolKind { get }
  var publishedEventKind: Int { get }

  func parse(event: Event) -> ThreadItem?
  func replyQuery(for target: ThreadTarget, cursor: ThreadCursor?, limit: Int) throws
    -> ThreadRelayQuery
  func isDirectChild(_ item: ThreadItem, of target: ThreadTarget) -> Bool
  func makeReplyDraft(
    content: String,
    target: ThreadTarget,
    parseProfileMentions: Bool
  ) throws -> NostrWriteEventDraft
}

enum ThreadProtocolStrategies {
  static let nip10 = NIP10ThreadStrategy()
  static let nip22 = NIP22ThreadStrategy()

  static func strategy(for target: ThreadTarget) -> any ThreadProtocolStrategy {
    switch target.commentProtocol {
    case .nip10: return nip10
    case .nip22: return nip22
    }
  }

  static func parse(_ event: Event) -> ThreadItem? {
    switch event.kind.integerValue {
    case 1:
      return nip10.parse(event: event)
    case 1111, VoiceMessageKind.reply:
      return nip22.parse(event: event)
    default:
      return rootItem(event: event)
    }
  }

  private static func rootItem(event: Event) -> ThreadItem? {
    let kind = event.kind.integerValue
    let reference = ThreadReference.event(
      id: event.id,
      kind: kind,
      publicKey: event.publicKey,
      relayHints: []
    )
    let tags = event.tags.map(NostrTag.init(eventTag:))
    let warning = contentWarning(from: tags)

    return ThreadItem(
      id: event.id,
      reference: reference,
      root: reference,
      parent: nil,
      commentProtocol: kind == 1 ? .nip10 : .nip22,
      publicKey: event.publicKey,
      kind: kind,
      createdAt: Date(timeIntervalSince1970: TimeInterval(event.createdAt.timestamp)),
      content: event.content,
      tags: tags,
      participantPublicKeys: participantPublicKeys(in: tags),
      isSensitiveContent: warning.isSensitive,
      sensitiveContentReason: warning.reason,
      rawEventJSON: encodedEvent(event)
    )
  }

  static func participantPublicKeys(in tags: [NostrTag]) -> Set<String> {
    Set(
      tags
        .filter { $0.id.lowercased() == "p" }
        .compactMap { $0.values.first }
        .filter { !$0.isEmpty }
    )
  }

  static func contentWarning(from tags: [NostrTag]) -> (isSensitive: Bool, reason: String) {
    ContentSafetyPolicy.contentWarning(from: tags)
  }

  static func encodedEvent(_ event: Event) -> String? {
    guard let data = try? JSONEncoder().encode(event) else { return nil }
    return String(data: data, encoding: .utf8)
  }
}

struct NIP10ThreadStrategy: ThreadProtocolStrategy {
  let protocolKind: CommentProtocolKind = .nip10
  let publishedEventKind = 1

  func parse(event: Event) -> ThreadItem? {
    guard event.kind.integerValue == 1 else { return nil }

    let tags = event.tags.map(NostrTag.init(eventTag:))
    let reference = ThreadReference.event(
      id: event.id,
      kind: 1,
      publicKey: event.publicKey,
      relayHints: []
    )
    let eventTags = tags.filter {
      $0.id.lowercased() == "e" && marker(in: $0) != "mention"
    }
    let markedRoot = eventTags.first { marker(in: $0) == "root" }
    let markedReply = eventTags.first { marker(in: $0) == "reply" }
    let rootTag = markedRoot ?? eventTags.first
    let replyTag = markedReply ?? (eventTags.count > 1 ? eventTags.last : rootTag)
    let root = rootTag.flatMap { eventReference(from: $0, kind: 1) } ?? reference
    let parent = replyTag.flatMap { eventReference(from: $0, kind: 1) }
    let warning = ThreadProtocolStrategies.contentWarning(from: tags)

    return ThreadItem(
      id: event.id,
      reference: reference,
      root: root,
      parent: parent,
      commentProtocol: .nip10,
      publicKey: event.publicKey,
      kind: 1,
      createdAt: Date(timeIntervalSince1970: TimeInterval(event.createdAt.timestamp)),
      content: event.content,
      tags: tags,
      participantPublicKeys: ThreadProtocolStrategies.participantPublicKeys(in: tags),
      isSensitiveContent: warning.isSensitive,
      sensitiveContentReason: warning.reason,
      rawEventJSON: ThreadProtocolStrategies.encodedEvent(event)
    )
  }

  func replyQuery(for target: ThreadTarget, cursor: ThreadCursor?, limit: Int) throws
    -> ThreadRelayQuery
  {
    guard target.commentProtocol == .nip10,
      case .event(let id, let kind, _, _) = target.focused,
      kind == 1
    else {
      throw ThreadProtocolValidationError.malformedNIP10
    }

    // Notes are answered both by kind 1 replies (NIP-10) and by kind 1111
    // comments (NIP-22) that some clients use; both tag the note with `e`.
    return ThreadRelayQuery(
      eventKinds: [1, 1111],
      indexedTag: "e",
      indexedValue: id,
      until: cursor?.until,
      limit: limit
    )
  }

  /// A NIP-10 reply or a NIP-22 comment whose parent is the note. Comments
  /// name the thread's root with `E`, which may differ from the NIP-10 root,
  /// so only the parent is compared.
  func isDirectChild(_ item: ThreadItem, of target: ThreadTarget) -> Bool {
    item.parent?.canonicalKey == target.focused.canonicalKey
  }

  func makeReplyDraft(
    content: String,
    target: ThreadTarget,
    parseProfileMentions: Bool
  ) throws -> NostrWriteEventDraft {
    guard target.commentProtocol == .nip10,
      case .event(let rootID, let rootKind, let rootPublicKey, let rootRelays) = target.root,
      case .event(let parentID, let parentKind, let parentPublicKey, let parentRelays) = target.focused,
      rootKind == 1,
      parentKind == 1
    else {
      throw ThreadProtocolValidationError.malformedNIP10
    }

    return NIP10.reply(
      content: content,
      rootEventID: rootID,
      replyEventID: parentID,
      rootPublicKey: rootPublicKey ?? "",
      replyPublicKey: parentPublicKey ?? "",
      rootRelayHint: rootRelays.first,
      replyRelayHint: parentRelays.first,
      participantPublicKeys: target.participantPublicKeys,
      parseProfileMentions: parseProfileMentions
    )
  }

  private func marker(in tag: NostrTag) -> String? {
    guard tag.values.count > 2 else { return nil }
    let marker = tag.values[2].lowercased()
    return ["root", "reply", "mention"].contains(marker) ? marker : nil
  }

  private func eventReference(from tag: NostrTag, kind: Int) -> ThreadReference? {
    guard let eventID = tag.values.first, !eventID.isEmpty else { return nil }
    let relayHint = tag.values.count > 1 ? tag.values[1] : ""
    let publicKey = tag.values.count > 3 ? tag.values[3] : nil
    return .event(
      id: eventID,
      kind: kind,
      publicKey: publicKey?.isEmpty == false ? publicKey : nil,
      relayHints: relayHint.isEmpty ? [] : [relayHint]
    )
  }
}

struct NIP22ThreadStrategy: ThreadProtocolStrategy {
  let protocolKind: CommentProtocolKind = .nip22
  let publishedEventKind = 1111

  func parse(event: Event) -> ThreadItem? {
    // NIP-A0 voice replies use NIP-22 comment tags.
    guard event.kind.integerValue == 1111 || event.kind.integerValue == VoiceMessageKind.reply
    else { return nil }

    let tags = event.tags.map(NostrTag.init(eventTag:))
    let kinds = Self.scopeKinds(in: tags)
    guard let rootKind = kinds.root,
      let parentKind = kinds.parent,
      let root = rootReference(in: tags, kind: rootKind),
      let parent = parentReference(in: tags, kind: parentKind)
    else {
      return nil
    }

    let reference = ThreadReference.event(
      id: event.id,
      kind: 1111,
      publicKey: event.publicKey,
      relayHints: []
    )
    let warning = ThreadProtocolStrategies.contentWarning(from: tags)

    return ThreadItem(
      id: event.id,
      reference: reference,
      root: root,
      parent: parent,
      commentProtocol: .nip22,
      publicKey: event.publicKey,
      kind: 1111,
      createdAt: Date(timeIntervalSince1970: TimeInterval(event.createdAt.timestamp)),
      content: event.content,
      tags: tags,
      participantPublicKeys: ThreadProtocolStrategies.participantPublicKeys(in: tags),
      isSensitiveContent: warning.isSensitive,
      sensitiveContentReason: warning.reason,
      rawEventJSON: ThreadProtocolStrategies.encodedEvent(event)
    )
  }

  func replyQuery(for target: ThreadTarget, cursor: ThreadCursor?, limit: Int) throws
    -> ThreadRelayQuery
  {
    guard target.commentProtocol == .nip22 else {
      throw ThreadProtocolValidationError.malformedNIP22
    }

    return ThreadRelayQuery(
      eventKinds: [1111],
      indexedTag: target.focused.parentQueryTag,
      indexedValue: target.focused.parentQueryValue,
      until: cursor?.until,
      limit: limit
    )
  }

  func isDirectChild(_ item: ThreadItem, of target: ThreadTarget) -> Bool {
    item.commentProtocol == .nip22
      && item.root.canonicalKey == target.root.canonicalKey
      && item.parent?.canonicalKey == target.focused.canonicalKey
  }

  func makeReplyDraft(
    content: String,
    target: ThreadTarget,
    parseProfileMentions: Bool
  ) throws -> NostrWriteEventDraft {
    guard target.commentProtocol == .nip22 else {
      throw ThreadProtocolValidationError.malformedNIP22
    }

    return try NIP22.comment(
      content: content,
      root: target.root,
      parent: target.focused,
      participantPublicKeys: target.participantPublicKeys,
      parseProfileMentions: parseProfileMentions
    )
  }

  /// The root (`K`) and parent (`k`) kinds. Some clients omit one or both,
  /// so a missing kind is inferred rather than dropping the comment:
  /// an address coordinate names its own kind; a root that is also the
  /// parent shares the one tag given; otherwise the root is taken to be a
  /// note (kind 1) and a distinct parent a comment (kind 1111).
  static func scopeKinds(in tags: [NostrTag]) -> (root: String?, parent: String?) {
    func value(_ name: String) -> String? {
      tags.first { $0.id == name }?.values.first.flatMap { $0.isEmpty ? nil : $0 }
    }
    func coordinateKind(_ name: String) -> String? {
      value(name)?.split(separator: ":", maxSplits: 1).first.map(String.init)
        .flatMap { Int($0) == nil ? nil : $0 }
    }
    let explicitRoot = value("K") ?? coordinateKind("A")
    let explicitParent = value("k") ?? coordinateKind("a")
    let rootKey = value("A") ?? value("E") ?? value("I")
    let parentKey = value("a") ?? value("e") ?? value("i")
    let parentIsRoot = rootKey != nil && rootKey == parentKey

    // External (`I`) scopes have no Nostr kind to fall back on.
    let rootIsEvent = value("A") != nil || value("E") != nil
    let parentIsEvent = value("a") != nil || value("e") != nil
    let root = explicitRoot
      ?? (parentIsRoot ? explicitParent : nil)
      ?? (rootIsEvent ? "1" : nil)
    let parent = explicitParent
      ?? (parentIsRoot ? root : nil)
      ?? (parentIsEvent ? "1111" : nil)
    return (root, parent)
  }

  private func rootReference(in tags: [NostrTag], kind: String) -> ThreadReference? {
    let rootPublicKey = tags.first(where: { $0.id == "P" })?.values.first

    if let addressTag = tags.first(where: { $0.id == "A" }) {
      return addressReference(from: addressTag, eventID: nil, kind: kind, publicKey: rootPublicKey)
    }

    if let eventTag = tags.first(where: { $0.id == "E" }) {
      return eventReference(from: eventTag, kind: kind, fallbackPublicKey: rootPublicKey)
    }

    if let externalTag = tags.first(where: { $0.id == "I" }) {
      return externalReference(from: externalTag, kind: kind)
    }

    return nil
  }

  private func parentReference(in tags: [NostrTag], kind: String) -> ThreadReference? {
    let parentPublicKey = tags.first(where: { $0.id == "p" })?.values.first

    if let addressTag = tags.first(where: { $0.id == "a" }) {
      let concreteEventID = tags.first(where: { $0.id == "e" })?.values.first
      return addressReference(
        from: addressTag,
        eventID: concreteEventID,
        kind: kind,
        publicKey: parentPublicKey
      )
    }

    if let eventTag = tags.first(where: { $0.id == "e" }) {
      return eventReference(from: eventTag, kind: kind, fallbackPublicKey: parentPublicKey)
    }

    if let externalTag = tags.first(where: { $0.id == "i" }) {
      return externalReference(from: externalTag, kind: kind)
    }

    return nil
  }

  private func eventReference(
    from tag: NostrTag,
    kind: String,
    fallbackPublicKey: String?
  ) -> ThreadReference? {
    guard let eventID = tag.values.first,
      let eventKind = Int(kind),
      !eventID.isEmpty
    else {
      return nil
    }

    let relayHint = tag.values.count > 1 ? tag.values[1] : ""
    let taggedPublicKey = tag.values.count > 2 ? tag.values[2] : nil
    return .event(
      id: eventID,
      kind: eventKind,
      publicKey: taggedPublicKey?.isEmpty == false ? taggedPublicKey : fallbackPublicKey,
      relayHints: relayHint.isEmpty ? [] : [relayHint]
    )
  }

  private func addressReference(
    from tag: NostrTag,
    eventID: String?,
    kind: String,
    publicKey: String?
  ) -> ThreadReference? {
    guard let coordinate = tag.values.first,
      let eventKind = Int(kind),
      !coordinate.isEmpty
    else {
      return nil
    }

    let relayHint = tag.values.count > 1 ? tag.values[1] : ""
    let coordinatePublicKey = coordinate.split(separator: ":", maxSplits: 2).dropFirst().first
      .map(String.init)
    return .address(
      coordinate: coordinate,
      eventID: eventID,
      kind: eventKind,
      publicKey: publicKey ?? coordinatePublicKey,
      relayHints: relayHint.isEmpty ? [] : [relayHint]
    )
  }

  private func externalReference(from tag: NostrTag, kind: String) -> ThreadReference? {
    guard let identifier = tag.values.first, !identifier.isEmpty, !kind.isEmpty else { return nil }
    let hint = tag.values.count > 1 ? tag.values[1] : ""
    return .external(
      identifier: identifier,
      kind: kind,
      hints: hint.isEmpty ? [] : [hint]
    )
  }
}

@Model
final class RThreadEvent {
  @Attribute(.unique) var eventId: String
  var kind: Int
  var createdAt: Date
  var rootKey: String
  var parentKey: String
  var rawEventJSON: String

  init(
    eventId: String,
    kind: Int,
    createdAt: Date,
    rootKey: String,
    parentKey: String,
    rawEventJSON: String
  ) {
    self.eventId = eventId
    self.kind = kind
    self.createdAt = createdAt
    self.rootKey = rootKey
    self.parentKey = parentKey
    self.rawEventJSON = rawEventJSON
  }

  convenience init?(item: ThreadItem) {
    guard let rawEventJSON = item.rawEventJSON else { return nil }
    self.init(
      eventId: item.id,
      kind: item.kind,
      createdAt: item.createdAt,
      rootKey: item.root.canonicalKey,
      parentKey: item.parent?.canonicalKey ?? "",
      rawEventJSON: rawEventJSON
    )
  }

  func threadItem() -> ThreadItem? {
    guard let data = rawEventJSON.data(using: .utf8),
      let event = try? JSONDecoder().decode(Event.self, from: data)
    else {
      return nil
    }

    return ThreadItem(event: event)
  }
}

extension EventKind {
  var integerValue: Int {
    switch self {
    case .setMetadata: return 0
    case .textNote: return 1
    case .recommentServer: return 2
    case .custom(let value): return value
    }
  }
}

final class ThreadRequest {
  private let lock = NSLock()
  private var cancellation: (() -> Void)?

  init(cancellation: @escaping () -> Void = {}) {
    self.cancellation = cancellation
  }

  func cancel() {
    lock.lock()
    let action = cancellation
    cancellation = nil
    lock.unlock()
    action?()
  }
}

protocol ThreadRepositoryProtocol: AnyObject {
  func cachedFocusedItem(for target: ThreadTarget) -> ThreadItem?
  func cachedReplies(for target: ThreadTarget, limit: Int) -> [ThreadItem]
  @MainActor func persistPublishedEvent(_ event: Event) -> ThreadItem?

  @discardableResult
  func fetchFocusedItem(
    for target: ThreadTarget,
    completion: @escaping (Result<ThreadItem?, Error>) -> Void
  ) -> ThreadRequest

  @discardableResult
  func fetchReplyPage(
    for target: ThreadTarget,
    cursor: ThreadCursor?,
    limit: Int,
    completion: @escaping (Result<ThreadPage<ThreadItem>, Error>) -> Void
  ) -> ThreadRequest

  /// Every stored event of the conversation under `root`.
  func cachedThreadEvents(root: ThreadReference) -> [ThreadItem]

  /// Every event of the conversation under `root` the relays return, at
  /// any depth, for showing replies as a tree.
  @discardableResult
  func fetchThreadEvents(
    root: ThreadReference,
    completion: @escaping ([ThreadItem]) -> Void
  ) -> ThreadRequest
}

extension ThreadRepositoryProtocol {
  func cachedThreadEvents(root: ThreadReference) -> [ThreadItem] { [] }

  @discardableResult
  func fetchThreadEvents(
    root: ThreadReference,
    completion: @escaping ([ThreadItem]) -> Void
  ) -> ThreadRequest {
    completion([])
    return ThreadRequest()
  }
}

/// Replies under one note as a tree: the loaded direct replies in order,
/// each followed depth-first by its own replies, oldest first.
enum ThreadReplyTree {
  struct Node: Equatable {
    let item: ThreadItem
    let depth: Int
    /// For each ancestor below the top level (depth 1 up to this node's
    /// parent), whether a later sibling of it follows, so its branch line
    /// passes by this row.
    let ancestorsContinue: [Bool]
    /// No later sibling follows; this row's branch line ends at it.
    let isLastSibling: Bool
    let hasReplies: Bool
  }

  static func flatten(
    topLevel: [ThreadItem],
    events: [ThreadItem],
    include: (ThreadItem) -> Bool
  ) -> [Node] {
    var childrenByParent: [String: [ThreadItem]] = [:]
    for event in events.uniqued(by: \.id) {
      guard let parentKey = event.parent?.canonicalKey else { continue }
      childrenByParent[parentKey, default: []].append(event)
    }
    for key in childrenByParent.keys {
      childrenByParent[key]?.sort {
        $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
      }
    }

    var nodes: [Node] = []
    // Guards against reference cycles and replies listed twice.
    var placed = Set<String>()
    // A hidden or blocked reply hides the conversation under it too.
    func children(of item: ThreadItem) -> [ThreadItem] {
      (childrenByParent[item.reference.canonicalKey] ?? [])
        .filter { include($0) && !placed.contains($0.id) && $0.id != item.id }
    }
    func visit(_ item: ThreadItem, depth: Int, isLast: Bool, ancestorsContinue: [Bool]) {
      guard placed.insert(item.id).inserted else { return }
      let replies = children(of: item)
      nodes.append(Node(
        item: item,
        depth: depth,
        ancestorsContinue: ancestorsContinue,
        isLastSibling: isLast,
        hasReplies: !replies.isEmpty
      ))
      let childContinuations = depth == 0 ? [] : ancestorsContinue + [!isLast]
      for (index, child) in replies.enumerated() {
        visit(child, depth: depth + 1, isLast: index == replies.count - 1, ancestorsContinue: childContinuations)
      }
    }
    let roots = topLevel.filter(include)
    for (index, item) in roots.enumerated() {
      visit(item, depth: 0, isLast: index == roots.count - 1, ancestorsContinue: [])
    }
    return nodes
  }

  /// Every event of a conversation names its root: NIP-10 replies with `e`
  /// (kind 1 roots only), NIP-22 comments with `E`, `A` or `I`.
  static func queries(for root: ThreadReference, limit: Int) -> [ThreadRelayQuery] {
    let commentKinds = [1111, VoiceMessageKind.reply]
    switch root {
    case .event(let id, let kind, _, _):
      var queries: [ThreadRelayQuery] = []
      if kind == 1 {
        queries.append(ThreadRelayQuery(eventKinds: [1], indexedTag: "e", indexedValue: id, until: nil, limit: limit))
      }
      queries.append(ThreadRelayQuery(eventKinds: commentKinds, indexedTag: "E", indexedValue: id, until: nil, limit: limit))
      return queries
    case .address(let coordinate, _, _, _, _):
      return [ThreadRelayQuery(eventKinds: commentKinds, indexedTag: "A", indexedValue: coordinate, until: nil, limit: limit)]
    case .external(let identifier, _, _):
      return [ThreadRelayQuery(eventKinds: commentKinds, indexedTag: "I", indexedValue: identifier, until: nil, limit: limit)]
    }
  }
}

struct ThreadProcessedRelayPage {
  let parsedItems: [ThreadItem]
  let directItems: [ThreadItem]
  let nextCursor: ThreadCursor?
  let rawExhausted: Bool
}

final class NostrThreadRepository: ThreadRepositoryProtocol {
  private static let maximumCachedThreadEvents = 1_000
  private let nostrData: NostrData
  private let rawPageSize = 40
  private let maximumScansPerPage = 3

  init(nostrData: NostrData) {
    self.nostrData = nostrData
  }

  func cachedFocusedItem(for target: ThreadTarget) -> ThreadItem? {
    guard let eventID = target.focused.eventID else { return nil }

    if let item = cachedThreadEvent(eventID: eventID) {
      return item
    }

    guard target.focused.nostrKind == 1 else { return nil }
    let context = ModelContext(nostrData.modelContainer)
    var descriptor = FetchDescriptor<RTextNote>(
      predicate: #Predicate { $0.eventId == eventID }
    )
    descriptor.fetchLimit = 1
    return (try? context.fetch(descriptor).first).map(ThreadItem.init(textNote:))
  }

  func cachedReplies(for target: ThreadTarget, limit: Int) -> [ThreadItem] {
    let context = ModelContext(nostrData.modelContainer)
    let parentKey = target.focused.canonicalKey
    var descriptor = FetchDescriptor<RThreadEvent>(
      predicate: #Predicate { $0.parentKey == parentKey },
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    descriptor.fetchLimit = max(1, limit)
    var items = ((try? context.fetch(descriptor)) ?? []).compactMap { $0.threadItem() }

    if target.commentProtocol == .nip10,
      let parentEventID = target.focused.eventID
    {
      var noteDescriptor = FetchDescriptor<RTextNote>(
        predicate: #Predicate { $0.replyEventId == parentEventID },
        sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
      )
      noteDescriptor.fetchLimit = max(1, limit)
      items.append(contentsOf: ((try? context.fetch(noteDescriptor)) ?? []).map(ThreadItem.init))
    }

    return Array(
      items
        .filter { ThreadProtocolStrategies.strategy(for: target).isDirectChild($0, of: target) }
        .uniqued(by: \.id)
        .sorted(by: Self.oldestItemFirst)
        .suffix(max(1, limit))
    )
  }

  @MainActor func persistPublishedEvent(_ event: Event) -> ThreadItem? {
    guard let item = ThreadItem(event: event) else { return nil }
    persist([item])
    if event.kind.integerValue == 1 {
      _ = nostrData.persistPublishedTextNote(event)
    }
    return item
  }

  @discardableResult
  func fetchFocusedItem(
    for target: ThreadTarget,
    completion: @escaping (Result<ThreadItem?, Error>) -> Void
  ) -> ThreadRequest {
    guard let eventID = target.focused.eventID else {
      completion(.success(nil))
      return ThreadRequest()
    }

    // No kind filter: the id already names one event, and links without a
    // kind (note1, nevent without one) default to kind 1, which would hide
    // voice messages and other kinds from the lookup.
    return aggregateRelayEvents(
      isFound: { $0.id == eventID },
      subscribe: { relay, relayCompletion in
        relay.subscribeThreadEvent(
          eventID: eventID,
          eventKind: nil,
          completion: relayCompletion
        )
      }
    ) { [weak self] events, _ in
      guard let self else { return }
      let item = events
        .first(where: { $0.id == eventID })
        .flatMap(ThreadItem.init(event:))
      if let item {
        self.persist([item])
        completion(.success(item))
        return
      }
      let hintRelayURLs = target.focused.relayHints.compactMap(PublishedRelayListPolicy.normalizedRelayURL)
      guard target.focused.publicKey != nil || !hintRelayURLs.isEmpty else {
        completion(.success(nil))
        return
      }
      Task { @MainActor [weak self] in
        guard let self else { return }
        let event = await AuthorOutboxLookup.fetchEvent(
          id: eventID,
          authorPublicKey: target.focused.publicKey,
          hintRelayURLs: hintRelayURLs,
          discoveryRelayURLs: self.nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:)),
          excludingRelayURLs: self.nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:)),
          modelContainer: self.nostrData.modelContainer
        )
        let outboxItem = event.flatMap(ThreadItem.init(event:))
        if let outboxItem {
          self.persist([outboxItem])
        }
        completion(.success(outboxItem))
      }
    }
  }

  @discardableResult
  func fetchReplyPage(
    for target: ThreadTarget,
    cursor: ThreadCursor?,
    limit: Int,
    completion: @escaping (Result<ThreadPage<ThreadItem>, Error>) -> Void
  ) -> ThreadRequest {
    let strategy = ThreadProtocolStrategies.strategy(for: target)
    let request = ThreadRequest()
    let state = ThreadScanState(cursor: cursor)

    func scan() {
      let query: ThreadRelayQuery
      do {
        query = try strategy.replyQuery(
          for: target,
          cursor: state.cursor,
          limit: rawPageSize
        )
      } catch {
        completion(.failure(error))
        return
      }

      let relayRequest = aggregateRelayEvents(
        subscribe: { relay, relayCompletion in
          relay.subscribeThreadPage(query: query, completion: relayCompletion)
        }
      ) { [weak self] events, relayCounts in
        guard let self, !state.cancelled else { return }

        state.scanCount += 1
        let processed = Self.processRelayPage(
          events: events,
          relayCounts: relayCounts,
          target: target,
          cursor: state.cursor,
          limit: limit,
          rawPageSize: self.rawPageSize
        )
        self.persist(processed.parsedItems)

        if processed.directItems.isEmpty,
          !processed.rawExhausted,
          state.scanCount < self.maximumScansPerPage,
          processed.nextCursor != state.cursor
        {
          state.cursor = processed.nextCursor
          scan()
          return
        }

        let page = ThreadPage(
          items: processed.directItems.sorted(by: Self.oldestItemFirst),
          cursor: processed.nextCursor,
          exhausted: processed.rawExhausted
        )
        completion(.success(page))
      }

      state.activeRequest?.cancel()
      state.activeRequest = relayRequest
    }

    request.replaceCancellation {
      state.cancelled = true
      state.activeRequest?.cancel()
    }
    scan()
    return request
  }

  func cachedThreadEvents(root: ThreadReference) -> [ThreadItem] {
    let context = ModelContext(nostrData.modelContainer)
    let rootKey = root.canonicalKey
    var descriptor = FetchDescriptor<RThreadEvent>(
      predicate: #Predicate { $0.rootKey == rootKey }
    )
    descriptor.fetchLimit = Self.threadEventLimit
    return ((try? context.fetch(descriptor)) ?? []).compactMap { $0.threadItem() }
  }

  /// One page per query. Larger conversations show their newest replies;
  /// older branches still open from their direct reply.
  private static let threadEventLimit = 500

  /// Calls `completion` twice: once this device's relays answer, and again
  /// with what the root author's relays and the link's relay hints add.
  /// Replies are sent to the root author's read relays (NIP-65), which this
  /// device's relays often don't include.
  @discardableResult
  func fetchThreadEvents(
    root: ThreadReference,
    completion: @escaping ([ThreadItem]) -> Void
  ) -> ThreadRequest {
    let queries = ThreadReplyTree.queries(for: root, limit: Self.threadEventLimit)
    let request = ThreadRequest()
    let lock = NSLock()
    var cancelled = false
    var pending = queries.count
    var collected: [Event] = []
    var activeRequests: [ThreadRequest] = []

    let deliver: () -> Void = { [weak self] in
      lock.lock()
      let all = collected
      let isCancelled = cancelled
      lock.unlock()
      guard !isCancelled, let self else { return }
      let items = all.uniqued(by: \.id).compactMap(ThreadItem.init(event:))
        .filter { $0.root.canonicalKey == root.canonicalKey }
      self.persist(items)
      completion(items)
    }

    for query in queries {
      let relayRequest = aggregateRelayEvents(
        subscribe: { relay, relayCompletion in
          relay.subscribeThreadPage(query: query, completion: relayCompletion)
        }
      ) { events, _ in
        lock.lock()
        collected += events
        pending -= 1
        let isDone = pending == 0
        lock.unlock()
        if isDone { deliver() }
      }
      lock.lock()
      activeRequests.append(relayRequest)
      lock.unlock()
    }

    let outbox = Task { @MainActor [weak self] in
      guard let self else { return }
      let events = await self.outboxThreadEvents(queries: queries, root: root)
      guard !Task.isCancelled, !events.isEmpty else { return }
      lock.lock()
      collected += events
      lock.unlock()
      deliver()
    }

    request.replaceCancellation {
      lock.lock()
      cancelled = true
      let requests = activeRequests
      lock.unlock()
      requests.forEach { $0.cancel() }
      outbox.cancel()
    }
    return request
  }

  private static let maximumOutboxRelays = 6
  private static let outboxTimeout: TimeInterval = 6

  /// `queries` sent to the root author's NIP-65 relays and the root's relay
  /// hints that this device isn't connected to.
  @MainActor
  private func outboxThreadEvents(queries: [ThreadRelayQuery], root: ThreadReference) async -> [Event] {
    let connected = nostrData.nostrRelays
      .filter { $0.connected || $0.isConnecting }
      .compactMap { PublishedRelayListPolicy.normalizedRelayURL($0.urlString) }
    var candidates = root.relayHints.compactMap { PublishedRelayListPolicy.normalizedRelayURL($0) }
    if let author = root.publicKey {
      // Loads the author's relay list (kind 10002) when it isn't stored yet.
      let discovery = nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:)) + connected
      let writeURLs = await AuthorOutboxLookup.writeRelayURLs(
        for: author,
        discoveryRelayURLs: discovery,
        modelContainer: nostrData.modelContainer
      )
      candidates += PublishedRelayListStore.currentReadURLs(
        ownerPublicKey: author,
        modelContainer: nostrData.modelContainer
      )
      candidates += writeURLs
    }
    let excluded = Set(connected)
    let relays = Array(
      PublishedRelayListPolicy.uniqueURLs(candidates)
        .filter { !excluded.contains($0) }
        .prefix(Self.maximumOutboxRelays)
    )
    let filters = queries.compactMap(\.filterJSON)
    guard !relays.isEmpty, !filters.isEmpty else { return [] }

    return await withTaskGroup(of: [Event].self) { group in
      for relay in relays {
        for filter in filters {
          group.addTask {
            await NostrOneShotQuery.events(
              matchingFilterJSON: filter,
              from: relay,
              timeout: Self.outboxTimeout
            ).events
          }
        }
      }
      var events: [Event] = []
      for await relayEvents in group {
        events += relayEvents
      }
      return events
    }
  }

  private func cachedThreadEvent(eventID: String) -> ThreadItem? {
    let context = ModelContext(nostrData.modelContainer)
    var descriptor = FetchDescriptor<RThreadEvent>(
      predicate: #Predicate { $0.eventId == eventID }
    )
    descriptor.fetchLimit = 1
    return (try? context.fetch(descriptor).first)?.threadItem()
  }

  static func processRelayPage(
    events: [Event],
    relayCounts: [Int],
    target: ThreadTarget,
    cursor: ThreadCursor?,
    limit: Int,
    rawPageSize: Int
  ) -> ThreadProcessedRelayPage {
    let strategy = ThreadProtocolStrategies.strategy(for: target)
    let uniqueEvents = events.uniqued(by: \.id).sorted(by: newestEventFirst)
    let parsedItems = uniqueEvents.compactMap(ThreadItem.init(event:))
    var directItems: [ThreadItem] = []
    var consumedTimestamp: Int64?

    for event in uniqueEvents {
      consumedTimestamp = Int64(event.createdAt.timestamp)
      guard let item = ThreadItem(event: event) else { continue }
      guard strategy.isDirectChild(item, of: target) else { continue }

      directItems.append(item)
      if directItems.count == max(1, limit) {
        break
      }
    }

    let nextCursor = consumedTimestamp.map { ThreadCursor(until: max(0, $0 - 1)) } ?? cursor
    return ThreadProcessedRelayPage(
      parsedItems: parsedItems,
      directItems: directItems,
      nextCursor: nextCursor,
      rawExhausted: relayCounts.allSatisfy { $0 < rawPageSize }
    )
  }

  private func persist(_ items: [ThreadItem]) {
    guard !items.isEmpty else { return }

    let context = ModelContext(nostrData.modelContainer)
    for item in items {
      let eventID = item.id
      var descriptor = FetchDescriptor<RThreadEvent>(
        predicate: #Predicate { $0.eventId == eventID }
      )
      descriptor.fetchLimit = 1

      if let existing = try? context.fetch(descriptor).first {
        existing.kind = item.kind
        existing.createdAt = item.createdAt
        existing.rootKey = item.root.canonicalKey
        existing.parentKey = item.parent?.canonicalKey ?? ""
        if let rawEventJSON = item.rawEventJSON {
          existing.rawEventJSON = rawEventJSON
        }
      } else if let storedItem = RThreadEvent(item: item) {
        context.insert(storedItem)
      }
    }

    var cacheDescriptor = FetchDescriptor<RThreadEvent>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    cacheDescriptor.fetchLimit = Self.maximumCachedThreadEvents + items.count
    if let cachedEvents = try? context.fetch(cacheDescriptor),
      cachedEvents.count > Self.maximumCachedThreadEvents
    {
      for cachedEvent in cachedEvents.dropFirst(Self.maximumCachedThreadEvents) {
        context.delete(cachedEvent)
      }
    }

    try? context.save()
    nostrData.nostrRelays.forEach { $0.subscribeProfiles() }
  }

  /// - Parameter isFound: For lookups of one known event: once any relay
  ///   returns a matching event, complete at once and close the other
  ///   subscriptions instead of waiting for the slowest relay.
  private func aggregateRelayEvents(
    isFound: ((Event) -> Bool)? = nil,
    subscribe: @escaping (NostrRelay, @escaping ([Event]) -> Void) -> String,
    completion: @escaping ([Event], [Int]) -> Void
  ) -> ThreadRequest {
    guard nostrData.isNetworkEnabled else {
      completion([], [])
      return ThreadRequest()
    }

    nostrData.bootstrapConfiguredRelays()
    let relays = nostrData.nostrRelays.filter { $0.connected || $0.isConnecting }
    guard !relays.isEmpty else {
      completion([], [])
      return ThreadRequest()
    }

    let state = ThreadRelayAggregationState(expectedCount: relays.count)
    for relay in relays {
      let subscriptionID = subscribe(relay) { events in
        state.lock.lock()
        guard !state.cancelled else {
          state.lock.unlock()
          return
        }
        state.events.append(contentsOf: events)
        state.relayCounts.append(events.count)
        state.completedCount += 1
        let isFoundEarly = isFound.map { events.contains(where: $0) } ?? false
        let isComplete = isFoundEarly || state.completedCount == state.expectedCount
        let mergedEvents = state.events
        let relayCounts = state.relayCounts
        var pendingRequests: [(NostrRelay, String)] = []
        if isFoundEarly {
          state.cancelled = true
          pendingRequests = state.requests
        }
        state.lock.unlock()

        if isComplete {
          completion(mergedEvents, relayCounts)
        }
        for request in pendingRequests {
          request.0.cancelThreadRequest(subscriptionID: request.1)
        }
      }
      state.requests.append((relay, subscriptionID))
    }

    return ThreadRequest {
      state.lock.lock()
      guard !state.cancelled else {
        state.lock.unlock()
        return
      }
      state.cancelled = true
      let requests = state.requests
      state.lock.unlock()

      for request in requests {
        request.0.cancelThreadRequest(subscriptionID: request.1)
      }
    }
  }

  private static func newestEventFirst(_ lhs: Event, _ rhs: Event) -> Bool {
    if lhs.createdAt.timestamp == rhs.createdAt.timestamp {
      return lhs.id < rhs.id
    }
    return lhs.createdAt.timestamp > rhs.createdAt.timestamp
  }

  private static func oldestItemFirst(_ lhs: ThreadItem, _ rhs: ThreadItem) -> Bool {
    if lhs.createdAt == rhs.createdAt {
      return lhs.id < rhs.id
    }
    return lhs.createdAt < rhs.createdAt
  }
}

private final class ThreadScanState {
  var cursor: ThreadCursor?
  var scanCount = 0
  var activeRequest: ThreadRequest?
  var cancelled = false

  init(cursor: ThreadCursor?) {
    self.cursor = cursor
  }
}

private final class ThreadRelayAggregationState {
  let lock = NSLock()
  let expectedCount: Int
  var completedCount = 0
  var events: [Event] = []
  var relayCounts: [Int] = []
  var requests: [(NostrRelay, String)] = []
  var cancelled = false

  init(expectedCount: Int) {
    self.expectedCount = expectedCount
  }
}

extension ThreadRequest {
  fileprivate func replaceCancellation(_ cancellation: @escaping () -> Void) {
    lock.lock()
    self.cancellation = cancellation
    lock.unlock()
  }
}

@MainActor
final class ThreadController: ObservableObject {
  @Published private(set) var focusedItem: ThreadItem?
  @Published private(set) var directReplies: [ThreadItem] = []
  @Published private(set) var target: ThreadTarget
  @Published private(set) var isLoadingFocusedItem = false
  @Published private(set) var isLoadingInitialReplies = false
  @Published private(set) var isLoadingOlderReplies = false
  @Published private(set) var hasReachedReplyEnd = false
  @Published private(set) var errorMessage: String?
  /// The conversation above the focused note, oldest first (root … parent).
  @Published private(set) var ancestors: [ThreadItem] = []
  @Published private(set) var isLoadingAncestors = false
  /// Every known event of the conversation, for nesting replies under the
  /// direct replies they answer.
  @Published private(set) var threadEvents: [ThreadItem] = []
  /// The whole-conversation lookup hasn't answered yet.
  @Published private(set) var isLoadingThreadEvents = false

  let pageSize = 10
  /// Deeper chains stop here; the top row then offers the earlier notes.
  static let maximumAncestors = 8
  private var cursor: ThreadCursor?
  private var visibleIDs = Set<String>()
  private var olderReplyBuffer: [ThreadItem] = []
  private var bufferedReplyIDs = Set<String>()
  private var didReachReplyRepositoryEnd = false
  private var isFetchingInitialReplies = false
  private var focusedRequest: ThreadRequest?
  private var replyRequest: ThreadRequest?
  private var ancestorRequest: ThreadRequest?
  private var ancestorChainID: String?
  private var threadEventsRequest: ThreadRequest?
  private var threadEventsRootKey: String?
  private var repository: ThreadRepositoryProtocol?
  private var didStart = false

  init(target: ThreadTarget) {
    self.target = target
  }

  /// The note above the topmost loaded row, when the chain was cut short
  /// (depth limit, or a note no relay returned).
  var earlierAncestorReference: ThreadReference? {
    guard let top = ancestors.first ?? focusedItem else { return nil }
    guard let parent = top.parent, parent.eventID != nil, !isLoadingAncestors else { return nil }
    return parent
  }

  var canLoadOlderReplies: Bool {
    !olderReplyBuffer.isEmpty || !didReachReplyRepositoryEnd
  }

  func start(repository: ThreadRepositoryProtocol) {
    self.repository = repository

    if didStart {
      if focusedItem == nil {
        loadFocusedItemIfNeeded(force: true)
      }
      if directReplies.isEmpty {
        loadInitialReplies(force: true)
      }
      loadThreadEventsIfNeeded()
      return
    }

    didStart = true

    focusedItem = repository.cachedFocusedItem(for: target)
    if let focusedItem {
      _ = refineTarget(using: focusedItem)
      loadAncestorsIfNeeded(for: focusedItem)
    }

    appendInitial(repository.cachedReplies(for: target, limit: pageSize))
    loadFocusedItemIfNeeded()
    loadInitialReplies()
    loadThreadEventsIfNeeded()
  }

  /// Direct replies, each followed by the replies under it at any depth.
  func replyTree(include: (ThreadItem) -> Bool) -> [ThreadReplyTree.Node] {
    ThreadReplyTree.flatten(topLevel: directReplies, events: threadEvents, include: include)
  }

  /// Loads the whole conversation once per root; the root can change when
  /// the focused note arrives and names its thread.
  private func loadThreadEventsIfNeeded() {
    guard let repository else { return }
    let root = target.root
    guard threadEventsRootKey != root.canonicalKey else { return }
    threadEventsRootKey = root.canonicalKey
    threadEventsRequest?.cancel()
    threadEvents = repository.cachedThreadEvents(root: root)
    mergeDirectChildren(from: threadEvents)
    isLoadingThreadEvents = true
    var deliveries = 0
    threadEventsRequest = repository.fetchThreadEvents(root: root) { [weak self] items in
      DispatchQueue.main.async {
        guard let self, self.threadEventsRootKey == root.canonicalKey else { return }
        deliveries += 1
        // The first answer (this device's relays) ends the loading state; the
        // author's relays may add more replies afterwards.
        self.isLoadingThreadEvents = false
        if deliveries >= 2 { self.threadEventsRequest = nil }
        self.threadEvents = (items + self.threadEvents).uniqued(by: \.id)
        self.mergeDirectChildren(from: self.threadEvents)
      }
    }
  }

  /// Direct replies found by the whole-conversation lookup, which also asks
  /// the root author's relays, join the reply list: the reply page only asks
  /// this device's relays.
  private func mergeDirectChildren(from items: [ThreadItem]) {
    let strategy = ThreadProtocolStrategies.strategy(for: target)
    let children = items
      .filter { !visibleIDs.contains($0.id) && strategy.isDirectChild($0, of: target) }
      .uniqued(by: \.id)
    guard !children.isEmpty else { return }
    visibleIDs.formUnion(children.map(\.id))
    directReplies = (directReplies + children).sorted(by: Self.newestReplyFirst)
    updateReplyEndState()
  }

  func loadOlderReplies() {
    guard !isLoadingInitialReplies,
      !isFetchingInitialReplies,
      !isLoadingOlderReplies
    else { return }

    errorMessage = nil
    if presentBufferedReplies() {
      return
    }

    guard !didReachReplyRepositoryEnd, let repository else { return }

    isLoadingOlderReplies = true
    replyRequest = repository.fetchReplyPage(
      for: target,
      cursor: cursor,
      limit: pageSize
    ) { [weak self] result in
      DispatchQueue.main.async {
        guard let self else { return }
        self.isLoadingOlderReplies = false
        self.consumeOlder(result)
      }
    }
  }

  func registerPublishedReply(_ item: ThreadItem) {
    insertNewest(item)
  }

  func replacePublishedReply(eventID: String, with item: ThreadItem) {
    guard let index = directReplies.firstIndex(where: { $0.id == eventID }) else {
      insertNewest(item)
      return
    }

    visibleIDs.remove(eventID)
    guard visibleIDs.insert(item.id).inserted else {
      directReplies.remove(at: index)
      return
    }
    directReplies[index] = item
  }

  func retry() {
    errorMessage = nil
    if focusedItem == nil {
      loadFocusedItemIfNeeded(force: true)
    }
    if directReplies.isEmpty {
      loadInitialReplies(force: true)
    } else {
      loadOlderReplies()
    }
  }

  func cancel() {
    focusedRequest?.cancel()
    replyRequest?.cancel()
    ancestorRequest?.cancel()
    if threadEventsRequest != nil {
      // Fetch again on the next appearance.
      threadEventsRequest?.cancel()
      threadEventsRequest = nil
      threadEventsRootKey = nil
      isLoadingThreadEvents = false
    }
    focusedRequest = nil
    replyRequest = nil
    ancestorRequest = nil
    if isLoadingAncestors {
      // Restart the walk on the next appearance.
      isLoadingAncestors = false
      ancestorChainID = nil
    }
    isLoadingFocusedItem = false
    isLoadingInitialReplies = false
    isLoadingOlderReplies = false
    isFetchingInitialReplies = false
  }

  /// Walks parent links up from the focused note. Cached notes resolve at
  /// once; the rest come from relays one hop at a time. The chain is
  /// published once, so the header grows in a single step instead of jumping
  /// with every hop.
  private func loadAncestorsIfNeeded(for item: ThreadItem) {
    guard ancestorChainID != item.id, let repository else { return }
    ancestorChainID = item.id
    ancestorRequest?.cancel()
    ancestorRequest = nil

    var chain: [ThreadItem] = []
    var seen: Set<String> = [item.id]
    var next = item.parent
    while let parent = next,
      chain.count < Self.maximumAncestors,
      let parentID = parent.eventID,
      !seen.contains(parentID),
      let cached = repository.cachedFocusedItem(for: ThreadTarget(focused: parent, root: item.root))
    {
      seen.insert(cached.id)
      chain.insert(cached, at: 0)
      next = cached.parent
    }

    guard let parent = next,
      chain.count < Self.maximumAncestors,
      let parentID = parent.eventID,
      !seen.contains(parentID)
    else {
      ancestors = chain
      isLoadingAncestors = false
      return
    }

    ancestors = chain
    isLoadingAncestors = true
    fetchAncestor(parent, root: item.root, chain: chain, seen: seen, chainID: item.id)
  }

  private func fetchAncestor(
    _ reference: ThreadReference,
    root: ThreadReference,
    chain: [ThreadItem],
    seen: Set<String>,
    chainID: String
  ) {
    guard let repository else { return }
    ancestorRequest = repository.fetchFocusedItem(
      for: ThreadTarget(focused: reference, root: root)
    ) { [weak self] result in
      DispatchQueue.main.async {
        guard let self, self.ancestorChainID == chainID else { return }
        guard case .success(let fetched?) = result, !seen.contains(fetched.id) else {
          self.finishAncestors(chain)
          return
        }

        var chain = chain
        var seen = seen
        chain.insert(fetched, at: 0)
        seen.insert(fetched.id)
        guard let parent = fetched.parent,
          chain.count < Self.maximumAncestors,
          let parentID = parent.eventID,
          !seen.contains(parentID)
        else {
          self.finishAncestors(chain)
          return
        }
        self.fetchAncestor(parent, root: root, chain: chain, seen: seen, chainID: chainID)
      }
    }
  }

  private func finishAncestors(_ chain: [ThreadItem]) {
    ancestorRequest = nil
    ancestors = chain
    isLoadingAncestors = false
  }

  private func loadFocusedItemIfNeeded(force: Bool = false) {
    guard (force || focusedItem == nil),
      !isLoadingFocusedItem,
      let repository,
      target.focused.eventID != nil
    else { return }

    isLoadingFocusedItem = true
    focusedRequest = repository.fetchFocusedItem(for: target) { [weak self] result in
      DispatchQueue.main.async {
        guard let self else { return }
        self.isLoadingFocusedItem = false
        switch result {
        case .success(let item):
          if let item {
            self.focusedItem = item
            self.loadAncestorsIfNeeded(for: item)
            if self.refineTarget(using: item) {
              self.replyRequest?.cancel()
              self.replyRequest = nil
              self.resetReplies()
              if let repository = self.repository {
                self.appendInitial(repository.cachedReplies(for: self.target, limit: self.pageSize))
              }
              self.loadInitialReplies(force: true)
              self.loadThreadEventsIfNeeded()
            }
          }
        case .failure(let error):
          self.errorMessage = error.localizedDescription
        }
      }
    }
  }

  private func loadInitialReplies(force: Bool = false) {
    guard (force || cursor == nil),
      !isFetchingInitialReplies,
      !isLoadingOlderReplies,
      let repository
    else { return }

    isFetchingInitialReplies = true
    isLoadingInitialReplies = directReplies.isEmpty
    replyRequest = repository.fetchReplyPage(
      for: target,
      cursor: nil,
      limit: pageSize
    ) { [weak self] result in
      DispatchQueue.main.async {
        guard let self else { return }
        self.isFetchingInitialReplies = false
        self.isLoadingInitialReplies = false
        self.consumeInitial(result)
      }
    }
  }

  private func consumeInitial(_ result: Result<ThreadPage<ThreadItem>, Error>) {
    switch result {
    case .success(let page):
      cursor = page.cursor ?? cursor
      didReachReplyRepositoryEnd = page.exhausted

      if directReplies.isEmpty {
        appendInitial(page.items)
      } else {
        prepareOlderReplies(page.items)
      }
      updateReplyEndState()
    case .failure(let error):
      errorMessage = error.localizedDescription
    }
  }

  private func consumeOlder(_ result: Result<ThreadPage<ThreadItem>, Error>) {
    switch result {
    case .success(let page):
      cursor = page.cursor ?? cursor
      didReachReplyRepositoryEnd = page.exhausted
      prepareOlderReplies(page.items)
      presentBufferedReplies()
    case .failure(let error):
      errorMessage = error.localizedDescription
    }
  }

  private func appendInitial(_ items: [ThreadItem]) {
    let additions = items
      .filter { !visibleIDs.contains($0.id) }
      .uniqued(by: \.id)
      .sorted(by: Self.newestReplyFirst)
    guard !additions.isEmpty else { return }

    visibleIDs.formUnion(additions.map(\.id))
    directReplies.append(contentsOf: additions)
    mergeDirectChildren(from: threadEvents)
  }

  private func prepareOlderReplies(_ items: [ThreadItem]) {
    for item in items.uniqued(by: \.id).sorted(by: Self.newestReplyFirst) {
      guard !visibleIDs.contains(item.id), !bufferedReplyIDs.contains(item.id) else { continue }

      if let tail = olderReplyBuffer.last ?? directReplies.last {
        guard Self.belongsAfterReplyTail(item, tail) else { continue }
      }

      olderReplyBuffer.append(item)
      bufferedReplyIDs.insert(item.id)
    }
  }

  /// Appends up to one page of buffered replies in a single update, so the
  /// list applies them as one batch instead of one row per demand.
  @discardableResult
  private func presentBufferedReplies() -> Bool {
    var replies = directReplies
    var presentedCount = 0
    while presentedCount < pageSize, !olderReplyBuffer.isEmpty {
      let item = olderReplyBuffer.removeFirst()
      bufferedReplyIDs.remove(item.id)
      if IncrementalTailPresentation.append(
        item,
        id: \.id,
        to: &replies,
        visibleIDs: &visibleIDs,
        belongsAfterTail: Self.belongsAfterReplyTail
      ) {
        presentedCount += 1
      }
    }

    if presentedCount > 0 {
      directReplies = replies
    }
    updateReplyEndState()
    return presentedCount > 0
  }

  private func insertNewest(_ item: ThreadItem) {
    guard visibleIDs.insert(item.id).inserted else { return }
    directReplies.insert(item, at: 0)
  }

  private func resetReplies() {
    cursor = nil
    directReplies.removeAll()
    visibleIDs.removeAll()
    olderReplyBuffer.removeAll()
    bufferedReplyIDs.removeAll()
    didReachReplyRepositoryEnd = false
    hasReachedReplyEnd = false
  }

  private func updateReplyEndState() {
    hasReachedReplyEnd = didReachReplyRepositoryEnd && olderReplyBuffer.isEmpty
  }

  private static func newestReplyFirst(_ lhs: ThreadItem, _ rhs: ThreadItem) -> Bool {
    if lhs.createdAt == rhs.createdAt { return lhs.id < rhs.id }
    return lhs.createdAt > rhs.createdAt
  }

  private static func belongsAfterReplyTail(_ candidate: ThreadItem, _ tail: ThreadItem) -> Bool {
    candidate.createdAt < tail.createdAt
      || (candidate.createdAt == tail.createdAt && candidate.id > tail.id)
  }

  @discardableResult
  private func refineTarget(using item: ThreadItem) -> Bool {
    let previousTarget = target

    if item.parent != nil || item.kind == 1111 {
      target = item.target
      return target != previousTarget
    }

    let focused = enriched(reference: target.focused, with: item)
    let root = target.root.canonicalKey == target.focused.canonicalKey
      ? focused
      : target.root
    target = ThreadTarget(
      focused: focused,
      root: root,
      commentProtocol: item.commentProtocol,
      participantPublicKeys: target.participantPublicKeys.union(item.participantPublicKeys)
    )
    return target != previousTarget
  }

  private func enriched(reference: ThreadReference, with item: ThreadItem) -> ThreadReference {
    switch reference {
    case .event(let id, _, let publicKey, let relayHints):
      return .event(
        id: id,
        kind: item.kind,
        publicKey: publicKey ?? item.publicKey,
        relayHints: relayHints
      )
    case .address(let coordinate, let eventID, let kind, let publicKey, let relayHints):
      return .address(
        coordinate: coordinate,
        eventID: eventID ?? item.id,
        kind: kind,
        publicKey: publicKey ?? item.publicKey,
        relayHints: relayHints
      )
    case .external:
      return reference
    }
  }
}

private extension Sequence {
  func uniqued<Key: Hashable>(by keyPath: KeyPath<Element, Key>) -> [Element] {
    var keys = Set<Key>()
    return filter { keys.insert($0[keyPath: keyPath]).inserted }
  }
}
