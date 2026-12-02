// a

import Foundation
import SwiftData

@Model
class RContactList {
  @Attribute(.unique) var publicKey: String
  var following: [RUserProfile]
  var followedBy: [RUserProfile]
  var followingCount: Int = 0
  var followedByCount: Int = 0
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
    max(followingCount, following.count)
  }

  var visibleFollowedByCount: Int {
    max(followedByCount, followedBy.count)
  }

  static let followerProfileLimit = 300

  /// Stores the outcome of a followers refresh. Survivors keep their order so
  /// the profiles already attached to the list are reused.
  func applyFollowers(
    _ publicKeys: Set<String>,
    replacingKnownFollowers: Bool,
    refreshedAt: Date,
    isFullScan: Bool,
    in context: ModelContext
  ) {
    var followers = replacingKnownFollowers
      ? followedByPublicKeys.filter(publicKeys.contains)
      : followedByPublicKeys
    var knownFollowers = Set(followers)
    for publicKey in publicKeys.sorted() where knownFollowers.insert(publicKey).inserted {
      followers.append(publicKey)
    }

    followedByPublicKeys = followers
    followedByCount = followers.count
    followedByRefreshedAt = refreshedAt
    if isFullScan {
      followedByFullScanAt = refreshedAt
    }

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
