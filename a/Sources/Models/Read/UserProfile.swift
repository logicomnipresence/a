// a

import Foundation
import NostrKit
import SwiftData

struct NostrProfileMetadata: Codable, Sendable {
  let name: String?
  let displayName: String?
  let about: String?
  let picture: String?
  let banner: String?
  let nip05: String?
  let lud06: String?
  let lud16: String?

  enum CodingKeys: String, CodingKey {
    case name
    case displayName = "display_name"
    case about
    case picture
    case banner
    case nip05
    case lud06
    case lud16
  }

  var preferredName: String {
    let trimmedDisplayName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !trimmedDisplayName.isEmpty { return trimmedDisplayName }
    return name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  var normalizedBanner: String {
    banner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  var normalizedNIP05: String {
    nip05?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
  }

  var normalizedLUD06: String {
    lud06?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  var normalizedLUD16: String {
    lud16?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
  }
}

@Model
class RUserProfile {
  @Attribute(.unique) var publicKey: String
  var name: String
  var about: String
  var picture: String
  var createdAt: Date
  var nip05: String
  var nip05VerificationStatusRaw: String
  var nip05LastCheckedAt: Date?
  var nip05VerificationURLString: String
  var lud06: String
  var lud16: String
  // Defaults keep the SwiftData migration lightweight for existing stores.
  var banner: String = ""
  /// NIP-92 `alt` text from the kind-0 `imeta` tag describing `banner`, if any.
  var bannerAlt: String = ""

  init(
    publicKey: String,
    name: String = "",
    about: String = "",
    picture: String = "",
    banner: String = "",
    bannerAlt: String = "",
    createdAt: Date = Date(),
    nip05: String = "",
    nip05VerificationStatusRaw: String = NIP05VerificationStatus.unchecked.rawValue,
    nip05LastCheckedAt: Date? = nil,
    nip05VerificationURLString: String = "",
    lud06: String = "",
    lud16: String = ""
  ) {
    self.publicKey = publicKey
    self.name = name
    self.about = about
    self.picture = picture
    self.banner = banner
    self.bannerAlt = bannerAlt
    self.createdAt = createdAt
    self.nip05 = nip05
    self.nip05VerificationStatusRaw = nip05VerificationStatusRaw
    self.nip05LastCheckedAt = nip05LastCheckedAt
    self.nip05VerificationURLString = nip05VerificationURLString
    self.lud06 = lud06
    self.lud16 = lud16
  }

  var hasFeedDisplayMetadata: Bool {
    name.isValidName()
      || !about.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || !picture.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || !nip05.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var avatarUrl: URL? {
    let trimmedPicture = picture.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedPicture.isEmpty, let url = URL(string: trimmedPicture) else {
      return nil
    }

    if url.scheme == nil && !trimmedPicture.hasPrefix("data:") {
      return nil
    }

    return url
  }

  /// Wide image (~1024x768) shown behind the profile header (NIP-01 / NIP-24).
  var bannerURL: URL? {
    let trimmedBanner = banner.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmedBanner),
      let scheme = url.scheme?.lowercased(),
      scheme == "https" || scheme == "http",
      url.host?.isEmpty == false
    else {
      return nil
    }
    return url
  }

  var nip05VerificationStatus: NIP05VerificationStatus {
    get {
      NIP05VerificationStatus(rawValue: nip05VerificationStatusRaw) ?? .unchecked
    }
    set {
      nip05VerificationStatusRaw = newValue.rawValue
    }
  }

  var parsedNIP05: NIP05? {
    NIP05.parse(nip05)
  }

  var verifiedNIP05: NIP05? {
    guard nip05VerificationStatus == .verified else { return nil }
    return parsedNIP05
  }

  var nip05VerificationURL: URL? {
    URL(string: nip05VerificationURLString)
  }

  var nip05DisplayIdentifier: String? {
    parsedNIP05?.displayIdentifier
  }

  func resetNIP05Verification() {
    nip05VerificationStatus = .unchecked
    nip05LastCheckedAt = nil
    nip05VerificationURLString = ""
  }

  var aboutFormatted: AttributedString? {
    if !about.isEmpty {
      return try? AttributedString(
        markdown: about,
        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    }
    return nil
  }
}

extension RUserProfile {

  static func create(with event: Event) -> RUserProfile? {
    do {
      let decoder = JSONDecoder()
      let eventData = try decoder.decode(
        NostrProfileMetadata.self, from: Data(event.content.utf8))
      let banner = eventData.normalizedBanner
      return RUserProfile(
        publicKey: event.publicKey,
        name: eventData.preferredName,
        about: eventData.about ?? "",
        picture: eventData.picture ?? "",
        banner: banner,
        bannerAlt: ProfileImageMetadata.alt(for: banner, in: event.tags),
        createdAt: Date(timeIntervalSince1970: Double(event.createdAt.timestamp)),
        nip05: eventData.normalizedNIP05,
        lud06: eventData.normalizedLUD06,
        lud16: eventData.normalizedLUD16
      )
    } catch {
      print(error)
      return nil
    }
  }

  static func createEmpty(withPublicKey publicKey: String) -> RUserProfile {
    return RUserProfile(publicKey: publicKey, createdAt: .distantPast)
  }

  static let preview = RUserProfile(
    publicKey: "2a765be8bf9f74e1e642856cf08370871070ae228fb14fc640990a8bf22ba8c4",
    name: "Fer",
    about: "Flawless 🥷",
    picture: "",
    createdAt: Date()
  )
}

/// Reads NIP-92 `imeta` tags on a kind-0 event, which may describe the
/// profile's `picture` or `banner` URL.
enum ProfileImageMetadata {
  static func alt(for imageURL: String, in tags: [EventTag]) -> String {
    guard !imageURL.isEmpty else { return "" }

    for tag in tags where tag.id.lowercased() == "imeta" {
      guard value(named: "url", in: tag.otherInformation) == imageURL else { continue }
      return value(named: "alt", in: tag.otherInformation) ?? ""
    }
    return ""
  }

  private static func value(named name: String, in values: [String]) -> String? {
    let prefix = "\(name) "
    for value in values {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard trimmed.lowercased().hasPrefix(prefix) else { continue }
      let result = trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
      if !result.isEmpty { return String(result.prefix(1_024)) }
    }
    return nil
  }
}

struct UserProfileSnapshot: Hashable, Sendable {
  let publicKey: String
  let name: String
  let picture: String

  init(_ profile: RUserProfile) {
    publicKey = profile.publicKey
    name = profile.name
    picture = profile.picture
  }

  var avatarURL: URL? {
    let trimmedPicture = picture.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedPicture.isEmpty, let url = URL(string: trimmedPicture) else {
      return nil
    }

    if url.scheme == nil && !trimmedPicture.hasPrefix("data:") {
      return nil
    }

    return url
  }
}

enum UserProfileSnapshotRepository {
  static func fetchAsync(
    publicKeys: Set<String>,
    modelContainer: ModelContainer
  ) async -> [String: UserProfileSnapshot] {
    await Task.detached(priority: .userInitiated) {
      fetch(publicKeys: publicKeys, modelContainer: modelContainer)
    }.value
  }

  static func fetch(
    publicKeys: Set<String>,
    modelContainer: ModelContainer
  ) -> [String: UserProfileSnapshot] {
    guard !publicKeys.isEmpty else { return [:] }

    let context = ModelContext(modelContainer)
    let descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { publicKeys.contains($0.publicKey) }
    )
    let profiles = (try? context.fetch(descriptor)) ?? []

    return Dictionary(
      profiles.map { ($0.publicKey, UserProfileSnapshot($0)) },
      uniquingKeysWith: { first, _ in first }
    )
  }
}

struct ProfileCachePruningPlan: Equatable, Sendable {
  let emptyProfileCount: Int
  let hydratedProfileCount: Int

  var totalCount: Int {
    emptyProfileCount + hydratedProfileCount
  }
}

enum ProfileCachePolicy {
  static let emptyProfileHighWaterMark = 5_000
  static let emptyProfileTarget = 3_000
  static let totalProfileHighWaterMark = 12_000
  static let totalProfileTarget = 10_000
  static let maximumDeletionCount = 2_000

  static func pruningPlan(
    totalCount: Int,
    emptyCount: Int,
    emptyHighWaterMark: Int = emptyProfileHighWaterMark,
    emptyTarget: Int = emptyProfileTarget,
    totalHighWaterMark: Int = totalProfileHighWaterMark,
    totalTarget: Int = totalProfileTarget,
    maximumDeletionCount: Int = maximumDeletionCount
  ) -> ProfileCachePruningPlan {
    let safeTotalCount = max(0, totalCount)
    let safeEmptyCount = min(max(0, emptyCount), safeTotalCount)
    var remainingBudget = max(0, maximumDeletionCount)

    let emptyDeletionCount: Int
    if safeEmptyCount > max(0, emptyHighWaterMark) {
      emptyDeletionCount = min(
        remainingBudget,
        max(0, safeEmptyCount - max(0, emptyTarget))
      )
      remainingBudget -= emptyDeletionCount
    } else {
      emptyDeletionCount = 0
    }

    let projectedTotalCount = safeTotalCount - emptyDeletionCount
    let hydratedDeletionCount: Int
    if projectedTotalCount > max(0, totalHighWaterMark) {
      hydratedDeletionCount = min(
        remainingBudget,
        max(0, projectedTotalCount - max(0, totalTarget))
      )
    } else {
      hydratedDeletionCount = 0
    }

    return ProfileCachePruningPlan(
      emptyProfileCount: emptyDeletionCount,
      hydratedProfileCount: hydratedDeletionCount
    )
  }
}

@MainActor
final class ProfileAccessTracker {
  static let shared = ProfileAccessTracker()

  private static let defaultsKey = "profile-cache.recent-public-keys.v1"
  private static let capacity = 1_024

  private var publicKeys: [String]
  private var membership: Set<String>

  private init(defaults: UserDefaults = .standard) {
    let storedKeys = defaults.stringArray(forKey: Self.defaultsKey) ?? []
    let normalizedKeys = storedKeys.compactMap(PublicKeyIdentity.publicKeyHex(from:))
    publicKeys = Array(normalizedKeys.suffix(Self.capacity))
    membership = Set(publicKeys)
  }

  func record(_ publicKey: String) {
    guard let normalizedKey = PublicKeyIdentity.publicKeyHex(from: publicKey),
      membership.insert(normalizedKey).inserted
    else {
      return
    }

    publicKeys.append(normalizedKey)
    if publicKeys.count > Self.capacity {
      let overflowCount = publicKeys.count - Self.capacity
      let removedKeys = publicKeys.prefix(overflowCount)
      membership.subtract(removedKeys)
      publicKeys.removeFirst(overflowCount)
    }
  }

  func snapshot() -> Set<String> {
    membership
  }

  func persist(defaults: UserDefaults = .standard) {
    defaults.set(publicKeys, forKey: Self.defaultsKey)
  }
}

struct ProfileCacheMaintenanceResult: Sendable {
  let profilesBefore: Int
  let emptyProfilesBefore: Int
  let protectedProfiles: Int
  let deletedEmptyProfiles: Int
  let deletedHydratedProfiles: Int
  let errorDescription: String?

  var profilesAfter: Int {
    profilesBefore - deletedEmptyProfiles - deletedHydratedProfiles
  }
}

@ModelActor
actor ProfileCacheMaintenance {
  func prune(protecting seedPublicKeys: Set<String>) -> ProfileCacheMaintenanceResult {
    do {
      let emptyPredicate = #Predicate<RUserProfile> {
        $0.name == "" && $0.about == "" && $0.picture == "" && $0.nip05 == ""
      }
      let profilesBefore = try modelContext.fetchCount(FetchDescriptor<RUserProfile>())
      let emptyProfilesBefore = try modelContext.fetchCount(
        FetchDescriptor<RUserProfile>(predicate: emptyPredicate)
      )
      let protectedPublicKeys = try protectedPublicKeys(including: seedPublicKeys)
      let plan = ProfileCachePolicy.pruningPlan(
        totalCount: profilesBefore,
        emptyCount: emptyProfilesBefore
      )

      let deletedEmptyProfiles = try deleteEmptyProfiles(
        count: plan.emptyProfileCount,
        protecting: protectedPublicKeys
      )
      let deletedHydratedProfiles = try deleteHydratedProfiles(
        count: plan.hydratedProfileCount,
        protecting: protectedPublicKeys
      )

      if deletedEmptyProfiles > 0 || deletedHydratedProfiles > 0 {
        try modelContext.save()
      }

      return ProfileCacheMaintenanceResult(
        profilesBefore: profilesBefore,
        emptyProfilesBefore: emptyProfilesBefore,
        protectedProfiles: protectedPublicKeys.count,
        deletedEmptyProfiles: deletedEmptyProfiles,
        deletedHydratedProfiles: deletedHydratedProfiles,
        errorDescription: nil
      )
    } catch {
      modelContext.rollback()
      return ProfileCacheMaintenanceResult(
        profilesBefore: 0,
        emptyProfilesBefore: 0,
        protectedProfiles: seedPublicKeys.count,
        deletedEmptyProfiles: 0,
        deletedHydratedProfiles: 0,
        errorDescription: error.localizedDescription
      )
    }
  }

  private func protectedPublicKeys(including seedPublicKeys: Set<String>) throws -> Set<String> {
    var protectedKeys = Set(seedPublicKeys.compactMap(PublicKeyIdentity.publicKeyHex(from:)))

    let contactLists = try modelContext.fetch(FetchDescriptor<RContactList>())
    for contactList in contactLists {
      protectedKeys.insert(contactList.publicKey)
      protectedKeys.formUnion(contactList.effectiveFollowingPublicKeys)
      protectedKeys.formUnion(contactList.followedBy.map(\.publicKey))
    }

    var messageDescriptor = FetchDescriptor<RDirectMessage>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    messageDescriptor.fetchLimit = 2_000
    for message in try modelContext.fetch(messageDescriptor) {
      protectedKeys.insert(message.senderPublicKey)
      protectedKeys.insert(message.recipientPublicKey)
    }

    var noteDescriptor = FetchDescriptor<RTextNote>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    noteDescriptor.fetchLimit = 2_000
    protectedKeys.formUnion(
      try modelContext.fetch(noteDescriptor)
        .filter { TextNoteFeedPolicy.accepts(content: $0.content) }
        .map(\.publicKey)
    )

    var repostDescriptor = FetchDescriptor<RRepost>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    repostDescriptor.fetchLimit = 1_000
    for repost in try modelContext.fetch(repostDescriptor) {
      protectedKeys.insert(repost.publicKey)
      protectedKeys.insert(repost.targetPublicKey)
    }

    var reactionDescriptor = FetchDescriptor<RReaction>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    reactionDescriptor.fetchLimit = 1_000
    for reaction in try modelContext.fetch(reactionDescriptor) {
      protectedKeys.insert(reaction.reactorPublicKey)
      protectedKeys.insert(reaction.targetPublicKey)
    }

    var zapDescriptor = FetchDescriptor<RZapReceipt>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    zapDescriptor.fetchLimit = 1_000
    for receipt in try modelContext.fetch(zapDescriptor) {
      protectedKeys.insert(receipt.senderPublicKey)
      protectedKeys.insert(receipt.targetPublicKey)
    }

    var followDescriptor = FetchDescriptor<RFollowNotification>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    followDescriptor.fetchLimit = 1_000
    for follow in try modelContext.fetch(followDescriptor) {
      protectedKeys.insert(follow.followerPublicKey)
      protectedKeys.insert(follow.targetPublicKey)
    }

    for watcher in try modelContext.fetch(FetchDescriptor<VerseWatcher>()) {
      protectedKeys.insert(watcher.ownerPublicKey)
      protectedKeys.formUnion(watcher.publicKeys)
    }

    return Set(protectedKeys.compactMap(PublicKeyIdentity.publicKeyHex(from:)))
  }

  private func deleteEmptyProfiles(
    count: Int,
    protecting protectedPublicKeys: Set<String>
  ) throws -> Int {
    guard count > 0 else { return 0 }

    var descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate {
        $0.name == "" && $0.about == "" && $0.picture == "" && $0.nip05 == ""
          && !protectedPublicKeys.contains($0.publicKey)
      },
      sortBy: [SortDescriptor(\.createdAt)]
    )
    descriptor.fetchLimit = count
    let profiles = try modelContext.fetch(descriptor)
    for profile in profiles {
      modelContext.delete(profile)
    }
    return profiles.count
  }

  private func deleteHydratedProfiles(
    count: Int,
    protecting protectedPublicKeys: Set<String>
  ) throws -> Int {
    guard count > 0 else { return 0 }

    var descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate {
        ($0.name != "" || $0.about != "" || $0.picture != "" || $0.nip05 != "")
          && !protectedPublicKeys.contains($0.publicKey)
      },
      sortBy: [SortDescriptor(\.createdAt)]
    )
    descriptor.fetchLimit = count
    let profiles = try modelContext.fetch(descriptor)
    for profile in profiles {
      modelContext.delete(profile)
    }
    return profiles.count
  }
}

/// Keeps the profile metadata (kind 0) of the keys stored on this device
/// current. Their rows only read the cache, and nothing else asks for a
/// stored key that isn't active, so this asks each key's own relays, its
/// published write relays and the active relays at clear moments: launch
/// and foreground, opening Keys, adding a key, switching to it.
@MainActor
final class AuthorProfileRefresher {
  static let shared = AuthorProfileRefresher()

  static let cooldown: TimeInterval = 15 * 60
  private static let maximumRelays = 10
  private static let requestTimeout: TimeInterval = 6

  private var lastRefreshAt: [String: Date] = [:]
  private var inFlight = Set<String>()

  /// Fetches the newest kind 0 of `publicKeys` from where each author
  /// publishes it (their saved relays on this device, their NIP-65 write
  /// relays, `hintRelayURLs`) and from every relay this device is connected
  /// to, then stores it. Used for stored keys and for authors of embedded
  /// events, whose profile is often only on their own relays.
  func refresh(
    publicKeys: Set<String>,
    nostrData: NostrData,
    hintRelayURLs: [URL] = [],
    force: Bool = false,
    onUpdate: (@MainActor () -> Void)? = nil
  ) async {
    let now = Date()
    let keys = publicKeys
      .compactMap(PublicKeyIdentity.publicKeyHex(from:))
      .filter { !inFlight.contains($0) }
      .filter { Self.isDue($0, lastRefreshAt: lastRefreshAt, now: now, force: force) }
    guard !keys.isEmpty, nostrData.isNetworkEnabled else { return }

    inFlight.formUnion(keys)
    defer { inFlight.subtract(keys) }
    for key in keys {
      lastRefreshAt[key] = now
    }

    let connectedRelayURLs = nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:))
      + nostrData.nostrRelays.filter { $0.connected || $0.isConnecting }.compactMap { URL(string: $0.urlString) }
    var knownRelayURLs = hintRelayURLs + connectedRelayURLs
    for key in keys {
      knownRelayURLs += nostrData.storedRelays.relayAddresses(forOwner: key).compactMap(URL.init(string:))
      knownRelayURLs += PublishedRelayListStore.currentWriteURLs(
        ownerPublicKey: key,
        modelContainer: nostrData.modelContainer
      )
    }

    let filter = EventFilter(authors: keys, eventKinds: [.setMetadata], limit: keys.count * 2)
    let authors = Set(keys)
    let asked = Self.relays(from: knownRelayURLs, excluding: [], limit: Self.maximumRelays)

    // Relays already known are asked at once, while the authors' NIP-65 write
    // relays are looked up; every relay's answer is stored as it arrives,
    // so one unreachable relay never holds the name back until its timeout.
    await withTaskGroup(of: [Event].self) { group in
      for relay in asked {
        group.addTask {
          await NostrOneShotQuery.events(matching: filter, from: relay, timeout: Self.requestTimeout).events
        }
      }
      group.addTask { @MainActor in
        var outboxURLs: [URL] = []
        for key in keys {
          outboxURLs += await AuthorOutboxLookup.writeRelayURLs(
            for: key,
            discoveryRelayURLs: connectedRelayURLs,
            modelContainer: nostrData.modelContainer
          )
        }
        let extra = Self.relays(
          from: outboxURLs,
          excluding: asked,
          limit: max(Self.maximumRelays - asked.count, AuthorOutboxLookup.maximumWriteRelays)
        )
        return await withTaskGroup(of: [Event].self) { outbox in
          for relay in extra {
            outbox.addTask {
              await NostrOneShotQuery.events(matching: filter, from: relay, timeout: Self.requestTimeout).events
            }
          }
          var events: [Event] = []
          for await relayEvents in outbox {
            events += relayEvents
            let latest = Self.latestMetadata(in: relayEvents, authors: authors)
            latest.forEach { _ = nostrData.persistPublishedProfileMetadata($0) }
            if !latest.isEmpty { onUpdate?() }
          }
          return events
        }
      }
      for await relayEvents in group {
        let latest = Self.latestMetadata(in: relayEvents, authors: authors)
        latest.forEach { _ = nostrData.persistPublishedProfileMetadata($0) }
        if !latest.isEmpty { onUpdate?() }
      }
    }
  }

  private nonisolated static func relays(from urls: [URL], excluding: [URL], limit: Int) -> [URL] {
    let excluded = Set(excluding)
    return Array(
      PublishedRelayListPolicy.uniqueURLs(
        urls.compactMap { PublishedRelayListPolicy.normalizedRelayURL($0.absoluteString) }
      )
      .filter { !excluded.contains($0) }
      .prefix(limit)
    )
  }

  /// The newest kind 0 per author among `authors`.
  nonisolated static func latestMetadata(in events: [Event], authors: Set<String>) -> [Event] {
    var latest: [String: Event] = [:]
    for event in events where event.kind.integerValue == 0 {
      let author = event.publicKey.lowercased()
      guard authors.contains(author) else { continue }
      if let current = latest[author], current.createdAt.timestamp >= event.createdAt.timestamp {
        continue
      }
      latest[author] = event
    }
    return Array(latest.values)
  }

  nonisolated static func isDue(_ key: String, lastRefreshAt: [String: Date], now: Date, force: Bool) -> Bool {
    guard !force, let last = lastRefreshAt[key] else { return true }
    return now.timeIntervalSince(last) >= cooldown
  }
}

