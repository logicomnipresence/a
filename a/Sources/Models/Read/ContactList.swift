// a

import Foundation
import NostrKit
import SwiftData

@Model
class RContactList {
  @Attribute(.unique) var publicKey: String
  var following: [RUserProfile]
  var followedBy: [RUserProfile]
  var followingCount: Int = 0
  var followedByCount: Int = 0
  /// The complete ordered NIP-02 follow list. `following` is only the eager
  /// profile cache used by list rows and must never be used to publish kind 3.
  var followingPublicKeys: [String] = []
  /// Encoded NIP-02 `p` tags, including relay hints and petnames.
  var followingTagsData: Data?
  var followingEventID: String?
  var followingEventCreatedAt: Date?
  var followingRefreshedAt: Date?
  /// Every known follower; `followedBy` holds profiles for only the first of them.
  var followedByPublicKeys: [String] = []
  var followedByRefreshedAt: Date?
  /// The last refresh that rescanned every follower, which is the only kind
  /// that can drop people who unfollowed.
  var followedByFullScanAt: Date?
  
  init(
    publicKey: String,
    following: [RUserProfile] = [],
    followedBy: [RUserProfile] = [],
    followingCount: Int? = nil,
    followedByCount: Int? = nil
  ) {
    self.publicKey = publicKey
    self.following = following
    self.followedBy = followedBy
    self.followingCount = followingCount ?? following.count
    self.followedByCount = followedByCount ?? followedBy.count
  }

  var visibleFollowingCount: Int {
    max(followingCount, max(effectiveFollowingPublicKeys.count, following.count))
  }

  /// Whether the app has a usable following snapshot. An empty list is only
  /// authoritative after a completed refresh has been recorded.
  var hasResolvedFollowing: Bool {
    followingRefreshedAt != nil
      || followingEventID != nil
      || !effectiveFollowingPublicKeys.isEmpty
  }

  /// Backward-compatible until an authoritative NIP-02 refresh migrates an
  /// older local row that only stored profile relationships.
  var effectiveFollowingPublicKeys: [String] {
    if followingEventID != nil || !followingPublicKeys.isEmpty {
      return followingPublicKeys
    }
    return following.map(\.publicKey)
  }

  var followingTags: [EventTag] {
    if let followingTagsData,
      let tags = try? JSONDecoder().decode([EventTag].self, from: followingTagsData)
    {
      return tags
    }
    return effectiveFollowingPublicKeys.map {
      EventTag(id: "p", otherInformation: $0, "", "")
    }
  }

  func isFollowing(_ publicKey: String) -> Bool {
    effectiveFollowingPublicKeys.contains(publicKey.lowercased())
  }

  /// Applies one globally selected replaceable kind-3 event. The complete
  /// protocol list is retained even though only a bounded number of profiles
  /// are eagerly materialized for UI performance.
  @discardableResult
  func applyFollowingSnapshot(
    _ snapshot: NIP02FollowListSnapshot,
    refreshedAt: Date,
    in context: ModelContext
  ) -> Bool {
    guard snapshot.publicKey == publicKey.lowercased() else { return false }

    if let followingEventID, let followingEventCreatedAt {
      let stored = NIP02FollowListVersion(
        eventID: followingEventID,
        createdAt: followingEventCreatedAt
      )
      guard snapshot.version.isNewer(than: stored) else {
        self.followingRefreshedAt = refreshedAt
        return false
      }
    }

    followingPublicKeys = snapshot.publicKeys
    followingCount = snapshot.publicKeys.count
    followingTagsData = try? JSONEncoder().encode(snapshot.tags)
    followingEventID = snapshot.eventID
    followingEventCreatedAt = snapshot.createdAt
    followingRefreshedAt = refreshedAt

    var profileCache = Dictionary(
      following.map { ($0.publicKey, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    following = snapshot.publicKeys
      .prefix(Self.eagerFollowingProfileLimit)
      .map { key in
        if let profile = profileCache[key] {
          return profile
        }
        var descriptor = FetchDescriptor<RUserProfile>(
          predicate: #Predicate { $0.publicKey == key }
        )
        descriptor.fetchLimit = 1
        if let profile = try? context.fetch(descriptor).first {
          profileCache[key] = profile
          return profile
        }
        let profile = RUserProfile.createEmpty(withPublicKey: key)
        context.insert(profile)
        profileCache[key] = profile
        return profile
      }
    return true
  }

  var visibleFollowedByCount: Int {
    max(followedByCount, followedBy.count)
  }

  /// Whether the followers scan has completed, or legacy persisted follower
  /// rows already provide usable content.
  var hasResolvedFollowers: Bool {
    followedByRefreshedAt != nil || !effectiveFollowedByPublicKeys.isEmpty
  }

  /// No followers scan has completed yet, so the stored keys are only a lower
  /// bound and the count must be presented as "N+" instead of a final number.
  var isFollowersCountPartial: Bool {
    followedByRefreshedAt == nil && !effectiveFollowedByPublicKeys.isEmpty
  }

  /// Backward-compatible until a followers scan migrates an older local row
  /// that only stored profile relationships.
  var effectiveFollowedByPublicKeys: [String] {
    if !followedByPublicKeys.isEmpty {
      return followedByPublicKeys
    }
    return followedBy.map(\.publicKey)
  }

  static let followerProfileLimit = 300
  static let eagerFollowingProfileLimit = 300

  /// Stores the outcome of a followers refresh. Survivors keep their order so
  /// the profiles already attached to the list are reused.
  func mergeFollowerCandidates(
    _ publicKeys: Set<String>,
    in context: ModelContext
  ) {
    guard !publicKeys.isEmpty else { return }

    var followers = effectiveFollowedByPublicKeys
    var knownFollowers = Set(followers)
    for publicKey in publicKeys.sorted() where knownFollowers.insert(publicKey).inserted {
      followers.append(publicKey)
    }
    storeFollowers(followers, in: context)
  }

  func applyFollowers(
    _ publicKeys: Set<String>,
    replacingKnownFollowers: Bool,
    refreshedAt: Date,
    isFullScan: Bool,
    in context: ModelContext
  ) {
    let persistedFollowers = effectiveFollowedByPublicKeys
    var followers = replacingKnownFollowers
      ? persistedFollowers.filter(publicKeys.contains)
      : persistedFollowers
    var knownFollowers = Set(followers)
    for publicKey in publicKeys.sorted() where knownFollowers.insert(publicKey).inserted {
      followers.append(publicKey)
    }

    storeFollowers(followers, in: context)
    followedByRefreshedAt = refreshedAt
    if isFullScan {
      followedByFullScanAt = refreshedAt
    }
  }

  private func storeFollowers(_ followers: [String], in context: ModelContext) {
    followedByPublicKeys = followers
    followedByCount = followers.count

    let profileKeys = Array(followers.prefix(Self.followerProfileLimit))
    guard followedBy.map(\.publicKey) != profileKeys else { return }
    let existingProfiles = Dictionary(
      followedBy.map { ($0.publicKey, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    followedBy = profileKeys.map { publicKey in
      if let profile = existingProfiles[publicKey] {
        return profile
      }
      var descriptor = FetchDescriptor<RUserProfile>(
        predicate: #Predicate { $0.publicKey == publicKey }
      )
      descriptor.fetchLimit = 1
      if let profile = try? context.fetch(descriptor).first {
        return profile
      }
      let profile = RUserProfile.createEmpty(withPublicKey: publicKey)
      context.insert(profile)
      return profile
    }
  }
}

struct NIP02FollowListVersion: Equatable {
  let eventID: String
  let createdAt: Date

  func isNewer(than other: Self) -> Bool {
    if createdAt != other.createdAt {
      return createdAt > other.createdAt
    }
    // NIP-01: for replaceable events with the same timestamp, the lowest ID wins.
    return eventID < other.eventID
  }
}

struct NIP02FollowListSnapshot {
  let eventID: String
  let publicKey: String
  let createdAt: Date
  let tags: [EventTag]

  init?(event: Event) {
    guard event.kind == .custom(3) else { return nil }
    eventID = event.id.lowercased()
    publicKey = event.publicKey.lowercased()
    createdAt = Date(timeIntervalSince1970: Double(event.createdAt.timestamp))
    tags = NIP02.normalizedFollowTags(event.tags)
  }

  init(eventID: String, publicKey: String, createdAt: Date, tags: [EventTag]) {
    self.eventID = eventID.lowercased()
    self.publicKey = publicKey.lowercased()
    self.createdAt = createdAt
    self.tags = NIP02.normalizedFollowTags(tags)
  }

  var publicKeys: [String] {
    NIP02.publicKeys(from: tags)
  }

  var version: NIP02FollowListVersion {
    NIP02FollowListVersion(eventID: eventID, createdAt: createdAt)
  }

  func isNewer(than other: Self) -> Bool {
    version.isNewer(than: other.version)
  }

  static func newest<S: Sequence>(in snapshots: S) -> Self? where S.Element == Self {
    snapshots.reduce(nil) { current, candidate in
      guard let current else { return candidate }
      return candidate.isNewer(than: current) ? candidate : current
    }
  }
}

struct NIP02FollowListFetchResult {
  let didCompleteAllRelays: Bool
  let snapshot: NIP02FollowListSnapshot?
  let completedRelayCount: Int
  let requestedRelayCount: Int
}

enum NIP02FollowListFetcher {
  private static let requestTimeout: TimeInterval = 10

  static func fetch(publicKey: String, relayURLs: [URL]) async -> NIP02FollowListFetchResult {
    let owner = publicKey.lowercased()
    var seenURLs = Set<String>()
    let urls = relayURLs.filter {
      seenURLs.insert($0.absoluteString.lowercased()).inserted
    }
    guard !urls.isEmpty else {
      return NIP02FollowListFetchResult(
        didCompleteAllRelays: false,
        snapshot: nil,
        completedRelayCount: 0,
        requestedRelayCount: 0
      )
    }

    let collected = await withTaskGroup(
      of: (didComplete: Bool, snapshots: [NIP02FollowListSnapshot]).self
    ) { group in
      for relayURL in urls {
        group.addTask {
          let result = await NostrOneShotQuery.events(
            matching: EventFilter(
              authors: [owner],
              eventKinds: [.custom(3)],
              limit: 1
            ),
            from: relayURL,
            timeout: requestTimeout
          )
          return (
            result.didComplete,
            result.events.compactMap(NIP02FollowListSnapshot.init(event:)).filter {
              $0.publicKey == owner
            }
          )
        }
      }

      var completedRelayCount = 0
      var snapshots: [NIP02FollowListSnapshot] = []
      for await result in group {
        if result.didComplete {
          completedRelayCount += 1
        }
        snapshots.append(contentsOf: result.snapshots)
      }
      return (completedRelayCount, snapshots)
    }

    return NIP02FollowListFetchResult(
      didCompleteAllRelays: collected.0 == urls.count,
      snapshot: NIP02FollowListSnapshot.newest(in: collected.1),
      completedRelayCount: collected.0,
      requestedRelayCount: urls.count
    )
  }
}

struct FollowListMutationResult {
  let isFollowing: Bool
  let followingCount: Int
  let successfulRelayCount: Int
}

enum FollowListMutationError: LocalizedError {
  case alreadyUpdating
  case noRelays
  case incompleteRead
  case incompleteLocalSnapshot
  case signingFailed
  case publishFailed

  var errorDescription: String? {
    switch self {
    case .alreadyUpdating:
      return "Your follow list is already being updated."
    case .noRelays:
      return "Select at least one relay."
    case .incompleteRead:
      return "Couldn’t load your complete follow list. Try again before changing it."
    case .incompleteLocalSnapshot:
      return "Your saved follow list is incomplete. Refresh it before changing it."
    case .signingFailed, .publishFailed:
      return "Couldn’t update follow."
    }
  }
}

@MainActor
final class NIP02FollowListCoordinator {
  static let shared = NIP02FollowListCoordinator()

  private var refreshTasks: [String: Task<NIP02FollowListFetchResult, Never>] = [:]
  private var mutationOwners = Set<String>()

  func refresh(
    publicKey: String,
    relayURLs: [URL],
    modelContainer: ModelContainer
  ) async -> NIP02FollowListFetchResult {
    let key = refreshKey(publicKey: publicKey, relayURLs: relayURLs)
    if let task = refreshTasks[key] {
      let result = await task.value
      persist(result, for: publicKey, in: modelContainer)
      return result
    }

    let task = Task {
      await NIP02FollowListFetcher.fetch(publicKey: publicKey, relayURLs: relayURLs)
    }
    refreshTasks[key] = task
    let result = await task.value
    refreshTasks[key] = nil

    persist(result, for: publicKey, in: modelContainer)
    return result
  }

  func mutate(
    ownerPublicKey: String,
    targetPublicKey: String,
    shouldFollow: Bool,
    privateKeyHex: String,
    relayURLs: [URL],
    modelContainer: ModelContainer,
    contentSafety: ContentSafetyStore
  ) async throws -> FollowListMutationResult {
    let owner = ownerPublicKey.lowercased()
    let target = targetPublicKey.lowercased()
    guard mutationOwners.insert(owner).inserted else {
      throw FollowListMutationError.alreadyUpdating
    }
    defer { mutationOwners.remove(owner) }
    guard !relayURLs.isEmpty else { throw FollowListMutationError.noRelays }

    let refresh = await refresh(
      publicKey: owner,
      relayURLs: relayURLs,
      modelContainer: modelContainer
    )
    guard refresh.didCompleteAllRelays else {
      throw FollowListMutationError.incompleteRead
    }

    let context = ModelContext(modelContainer)
    let storedList = storedContactList(for: owner, in: context)
    let baseTags: [EventTag]
    if storedList?.followingEventID != nil {
      baseTags = storedList?.followingTags ?? []
    } else if let remote = refresh.snapshot {
      baseTags = remote.tags
    } else if storedList?.effectiveFollowingPublicKeys.isEmpty != false,
      storedList?.followingCount ?? 0 == 0
    {
      baseTags = []
    } else {
      throw FollowListMutationError.incompleteLocalSnapshot
    }

    let basePublicKeys = NIP02.publicKeys(from: baseTags)
    let alreadyHasTarget = basePublicKeys.contains(target)
    if alreadyHasTarget == shouldFollow {
      return FollowListMutationResult(
        isFollowing: shouldFollow,
        followingCount: basePublicKeys.count,
        successfulRelayCount: 0
      )
    }

    let draft = NIP02.followList(
      preserving: baseTags,
      targetPublicKey: target,
      shouldFollow: shouldFollow
    )
    let baseCreatedAt = storedList?.followingEventCreatedAt ?? refresh.snapshot?.createdAt
    let timestamp = max(Date(), baseCreatedAt?.addingTimeInterval(1) ?? .distantPast)
    guard let post = try? PostEventContent(
      privateKeyHex: privateKeyHex,
      draft: draft,
      timestamp: timestamp
    ) else {
      throw FollowListMutationError.signingFailed
    }

    let successfulRelayCount = await publish(
      post,
      to: relayURLs,
      contentSafety: contentSafety
    )
    guard successfulRelayCount > 0,
      let publishedSnapshot = NIP02FollowListSnapshot(event: post.event)
    else {
      throw FollowListMutationError.publishFailed
    }

    let savedList = storedOrInsertedContactList(for: owner, in: context)
    _ = savedList.applyFollowingSnapshot(publishedSnapshot, refreshedAt: Date(), in: context)
    try? context.save()
    return FollowListMutationResult(
      isFollowing: shouldFollow,
      followingCount: publishedSnapshot.publicKeys.count,
      successfulRelayCount: successfulRelayCount
    )
  }

  private func publish(
    _ post: PostEventContent,
    to relayURLs: [URL],
    contentSafety: ContentSafetyStore
  ) async -> Int {
    await withCheckedContinuation { continuation in
      var completedCount = 0
      var successfulCount = 0
      for relayURL in relayURLs {
        post.sendToNostr(relayUrl: relayURL, contentSafety: contentSafety) { result in
          completedCount += 1
          if case .success = result {
            successfulCount += 1
          }
          if completedCount == relayURLs.count {
            continuation.resume(returning: successfulCount)
          }
        }
      }
    }
  }

  private func refreshKey(publicKey: String, relayURLs: [URL]) -> String {
    let relays = relayURLs.map { $0.absoluteString.lowercased() }.sorted().joined(separator: "|")
    return "\(publicKey.lowercased())|\(relays)"
  }

  private func persist(
    _ result: NIP02FollowListFetchResult,
    for publicKey: String,
    in modelContainer: ModelContainer
  ) {
    guard result.snapshot != nil || result.didCompleteAllRelays else { return }
    let context = ModelContext(modelContainer)
    let list = storedOrInsertedContactList(for: publicKey, in: context)
    let refreshedAt = Date()
    if let snapshot = result.snapshot {
      _ = list.applyFollowingSnapshot(snapshot, refreshedAt: refreshedAt, in: context)
    } else {
      list.followingRefreshedAt = refreshedAt
    }
    try? context.save()
  }

  private func storedContactList(for publicKey: String, in context: ModelContext) -> RContactList? {
    let owner = publicKey.lowercased()
    var descriptor = FetchDescriptor<RContactList>(
      predicate: #Predicate { $0.publicKey == owner }
    )
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
  }

  private func storedOrInsertedContactList(
    for publicKey: String,
    in context: ModelContext
  ) -> RContactList {
    if let list = storedContactList(for: publicKey, in: context) {
      return list
    }
    let list = RContactList.createEmpty(withPublicKey: publicKey.lowercased())
    context.insert(list)
    return list
  }
}

/// How much of a followers list to ask relays for. Followers are discovered
/// through every follow list that tags the person, so a full scan downloads
/// each follower's entire list; it is kept rare, and in between only lists
/// published since the last refresh are fetched.
enum FollowerRefreshPlan: Equatable {
  case skip
  case incremental(since: Date)
  case full

  static let freshness: TimeInterval = 30 * 60
  static let fullScanInterval: TimeInterval = 7 * 24 * 60 * 60
  /// Follow lists carry their author's clock.
  static let clockSkewMargin: TimeInterval = 10 * 60

  static func plan(refreshedAt: Date?, fullScanAt: Date?, now: Date, force: Bool) -> Self {
    guard let fullScanAt, now.timeIntervalSince(fullScanAt) < fullScanInterval else {
      return .full
    }
    let refreshedAt = max(refreshedAt ?? fullScanAt, fullScanAt)
    if !force, now.timeIntervalSince(refreshedAt) < freshness {
      return .skip
    }
    return .incremental(since: refreshedAt.addingTimeInterval(-clockSkewMargin))
  }
}

/// Collects one followers refresh across relays so it is written once, when
/// every relay has finished paging.
struct FollowerRefreshSession {
  let id = UUID()
  let startedAt: Date
  let isFullScan: Bool
  private(set) var pendingRelayURLs: Set<String>
  private(set) var publicKeys: Set<String> = []

  init(startedAt: Date, isFullScan: Bool, relayURLs: Set<String>) {
    self.startedAt = startedAt
    self.isFullScan = isFullScan
    self.pendingRelayURLs = relayURLs
  }

  var isComplete: Bool {
    pendingRelayURLs.isEmpty
  }

  mutating func record(_ publicKeys: Set<String>, from relayURL: String, isFinished: Bool) {
    self.publicKeys.formUnion(publicKeys)
    if isFinished {
      pendingRelayURLs.remove(relayURL)
    }
  }
}

@Model
class VerseWatcher {
  @Attribute(.unique) var id: String
  var ownerPublicKey: String
  var title: String
  var termsText: String
  var isEnabled: Bool
  var createdAt: Date
  var updatedAt: Date

  init(
    id: String = UUID().uuidString,
    ownerPublicKey: String,
    title: String = "My Verse",
    termsText: String = "",
    isEnabled: Bool = true,
    createdAt: Date = Date(),
    updatedAt: Date = Date()
  ) {
    self.id = id
    self.ownerPublicKey = ownerPublicKey
    self.title = title
    self.termsText = termsText
    self.isEnabled = isEnabled
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }

  var terms: [String] {
    Self.parseTerms(termsText)
  }

  var publicKeys: [String] {
    terms.compactMap(Self.normalizedPublicKey)
  }

  var hashtags: [String] {
    terms
      .filter { $0.hasPrefix("#") }
      .map { String($0.drop(while: { $0 == "#" })) }
      .filter { !$0.isEmpty }
      .uniqued()
  }

  var summaryText: String {
    let users = publicKeys
      .prefix(2)
      .map { bech32_pubkey($0)?.accordionString(index: 8) ?? $0.accordionString(index: 8) }
    let tags = hashtags.prefix(3).map { "#\($0)" }
    let summary = (users + tags).joined(separator: " ")
    return summary.isEmpty ? "No filters" : summary
  }

  static func defaultID(forPublicKey publicKey: String) -> String {
    "default:\(publicKey)"
  }

  static func parseTerms(_ rawTerms: String) -> [String] {
    rawTerms
      .components(separatedBy: CharacterSet(charactersIn: ",\n "))
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty }
      .uniqued()
  }

  static func normalizedPublicKey(_ rawTerm: String) -> String? {
    let token = rawTerm
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
      .lowercased()

    if case .pub(let publicKeyHex) = decode_bech32_key(token) {
      return publicKeyHex
    }

    guard token.count == 64,
      token.allSatisfy({ $0.isHexDigit }),
      hex_decode(token) != nil
    else {
      return nil
    }

    return token
  }
}

private extension Array where Element: Hashable {
  func uniqued() -> [Element] {
    var seen = Set<Element>()
    return filter { seen.insert($0).inserted }
  }
}

extension RContactList {

  static func createEmpty(withPublicKey publicKey: String) -> RContactList {
    return RContactList(publicKey: publicKey)
  }

  static let preview = RContactList(
    publicKey: "lasdfjenandlfieasdnf",
    following: [RUserProfile.preview],
    followedBy: [RUserProfile.preview]
  )
}
