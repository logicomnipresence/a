import Foundation
import Kingfisher
import NostrKit
import SwiftData
import UIKit
import XCTest

@testable import a

final class ProfileSearchTests: XCTestCase {
  private let alicePublicKey = String(repeating: "a", count: 64)
  private let bobPublicKey = String(repeating: "b", count: 64)

  func testRelayQueryUsesNIP50ForTextAndAuthorFilterForExactKey() {
    let textQuery = ProfileSearchRelayQuery(mode: .text("Alice"), limit: 20)
    XCTAssertEqual(textQuery.search, "alice")
    XCTAssertNil(textQuery.authors)
    XCTAssertEqual(textQuery.relayLimit, 20)

    let exactQuery = ProfileSearchRelayQuery(mode: .publicKey(alicePublicKey), limit: 20)
    XCTAssertNil(exactQuery.search)
    XCTAssertEqual(exactQuery.authors, [alicePublicKey])
    XCTAssertEqual(exactQuery.relayLimit, 1)
  }

  func testTextQueryNormalizesLeadingAtAndMatchesNIP05() throws {
    let profile = try XCTUnwrap(
      ProfileSearchProfile(
        publicKey: alicePublicKey,
        name: "Alice",
        about: "",
        picture: "",
        nip05: "alice@example.com",
        createdAt: .now
      )
    )

    XCTAssertEqual(ProfileSearchMode.text(" @Alice ").normalizedValue, "alice")
    XCTAssertTrue(profile.matches(text: "@alice@example.com"))
  }

  func testNewestMetadataWinsAndDuplicateRelayEventsAreRemoved() throws {
    let oldEvent = try metadataEvent(
      id: "1",
      publicKey: alicePublicKey,
      createdAt: 10,
      metadata: ["name": "Alice Old"]
    )
    let newEvent = try metadataEvent(
      id: "2",
      publicKey: alicePublicKey,
      createdAt: 20,
      metadata: ["name": "Alice New"]
    )

    let profiles = NostrProfileSearchRepository.process(
      events: [oldEvent, newEvent, newEvent],
      mode: .text("alice"),
      limit: 20
    )

    XCTAssertEqual(profiles.count, 1)
    XCTAssertEqual(profiles.first?.name, "Alice New")
    XCTAssertEqual(profiles.first?.createdAt, Date(timeIntervalSince1970: 20))
  }

  func testMetadataBatchSelectionKeepsNewestValidEventPerRequestedIdentity() throws {
    let oldAlice = try metadataEvent(
      id: "1",
      publicKey: alicePublicKey,
      createdAt: 10,
      metadata: ["name": "Alice Old"]
    )
    let newAlice = try metadataEvent(
      id: "2",
      publicKey: alicePublicKey,
      createdAt: 20,
      metadata: ["name": "Alice New"]
    )
    let bob = try metadataEvent(
      id: "3",
      publicKey: bobPublicKey,
      createdAt: 30,
      metadata: ["name": "Bob"]
    )
    let malformedAlice = try rawEvent(
      id: "4",
      publicKey: alicePublicKey,
      createdAt: 40,
      kind: 0,
      content: "not-json"
    )

    let selected = ProfileMetadataBatchFetcher.newestEvents(
      in: [oldAlice, bob, malformedAlice, newAlice],
      publicKeys: [alicePublicKey]
    )

    XCTAssertEqual(selected.count, 1)
    XCTAssertEqual(selected[alicePublicKey]?.id, newAlice.id)
  }

  func testTextSearchDropsResultsThatDoNotMatchMetadata() throws {
    let unrelatedEvent = try metadataEvent(
      id: "3",
      publicKey: bobPublicKey,
      createdAt: 30,
      metadata: ["name": "Bob", "about": "Photography"]
    )

    let profiles = NostrProfileSearchRepository.process(
      events: [unrelatedEvent],
      mode: .text("alice"),
      limit: 20
    )

    XCTAssertTrue(profiles.isEmpty)
  }

  func testTextSearchMatchesMultipleTermsAcrossMetadataFields() throws {
    let event = try metadataEvent(
      id: "4",
      publicKey: alicePublicKey,
      createdAt: 40,
      metadata: [
        "display_name": "Alice",
        "about": "Protocol engineer",
        "nip05": "alice@example.com",
      ]
    )

    let profiles = NostrProfileSearchRepository.process(
      events: [event],
      mode: .text("alice engineer"),
      limit: 20
    )

    XCTAssertEqual(profiles.first?.name, "Alice")
    XCTAssertEqual(profiles.first?.nip05, "alice@example.com")
  }

  func testTextSearchKeepsDistinctProfilesThatShareAName() throws {
    let first = try metadataEvent(
      id: "a",
      publicKey: alicePublicKey,
      createdAt: 40,
      metadata: ["name": "shared"]
    )
    let second = try metadataEvent(
      id: "b",
      publicKey: bobPublicKey,
      createdAt: 41,
      metadata: ["name": "shared"]
    )

    let profiles = NostrProfileSearchRepository.process(
      events: [first, second],
      mode: .text("shared"),
      limit: 20
    )

    XCTAssertEqual(
      Set(profiles.map { $0.publicKey }),
      Set([alicePublicKey, bobPublicKey])
    )
  }

  func testComposerDetectsAndReplacesActiveMentionWithNIP27Reference() throws {
    let text = "Hello @ali"
    let selection = NSRange(location: (text as NSString).length, length: 0)
    let query = try XCTUnwrap(
      ComposerMentionEditing.activeQuery(in: text, selection: selection)
    )

    XCTAssertEqual(query.query, "ali")

    let replacement = try XCTUnwrap(
      ComposerMentionEditing.replacing(query, in: text, publicKey: alicePublicKey)
    )
    let npub = try XCTUnwrap(bech32_pubkey(alicePublicKey))

    XCTAssertEqual(replacement.text, "Hello @\(npub) ")
    XCTAssertEqual(
      NostrInlineText.profileMentionPublicKeys(in: replacement.text),
      [alicePublicKey]
    )
  }

  func testComposerDoesNotTreatEmailAddressAsMentionQuery() {
    let text = "mail alice@example.com"
    let selection = NSRange(location: (text as NSString).length, length: 0)

    XCTAssertNil(ComposerMentionEditing.activeQuery(in: text, selection: selection))
  }

  func testComposerTreatsExplicitNIP05AsOneMentionQuery() throws {
    let text = "Hello @alice@example.com"
    let selection = NSRange(location: (text as NSString).length, length: 0)
    let query = try XCTUnwrap(
      ComposerMentionEditing.activeQuery(in: text, selection: selection)
    )

    XCTAssertEqual(query.query, "alice@example.com")
    XCTAssertEqual(
      (text as NSString).substring(with: query.replacementRange),
      "@alice@example.com"
    )
  }

  func testExactPublicKeyExcludesOtherAuthorsWithoutRequiringMetadataMatch() throws {
    let aliceEvent = try metadataEvent(
      id: "5",
      publicKey: alicePublicKey,
      createdAt: 50,
      metadata: ["name": "A"]
    )
    let bobEvent = try metadataEvent(
      id: "6",
      publicKey: bobPublicKey,
      createdAt: 60,
      metadata: ["name": "B"]
    )

    let profiles = NostrProfileSearchRepository.process(
      events: [bobEvent, aliceEvent],
      mode: .publicKey(alicePublicKey),
      limit: 20
    )

    XCTAssertEqual(profiles.map(\.publicKey), [alicePublicKey])
  }

  func testMalformedMetadataAndNonProfileEventsAreIgnored() throws {
    let malformed = try rawEvent(
      id: "7",
      publicKey: alicePublicKey,
      createdAt: 70,
      kind: 0,
      content: "not-json"
    )
    let textNote = try rawEvent(
      id: "8",
      publicKey: alicePublicKey,
      createdAt: 80,
      kind: 1,
      content: "alice"
    )

    let profiles = NostrProfileSearchRepository.process(
      events: [malformed, textNote],
      mode: .text("alice"),
      limit: 20
    )

    XCTAssertTrue(profiles.isEmpty)
  }

  func testRequestCancellationIsIdempotent() {
    var cancellationCount = 0
    let request = ProfileSearchRequest {
      cancellationCount += 1
    }

    request.cancel()
    request.cancel()

    XCTAssertEqual(cancellationCount, 1)
  }

  func testTextNotePersistenceWaitsForMetadataBeforeCreatingProfile() async throws {
    let schema = Schema([RTextNote.self, RUserProfile.self])
    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [configuration])
    let persistence = RelayPersistenceActor(modelContainer: container)

    let note = try rawEvent(
      id: "9",
      publicKey: alicePublicKey,
      createdAt: 90,
      kind: 1,
      content: "hello"
    )
    let noteBatch = RelayPersistenceBatch(
      profileEvents: [],
      textNoteEvents: [
        RelayPersistenceEvent(
          encodedEvent: try JSONEncoder().encode(note),
          origin: .historicalRelay
        )
      ],
      repostEvents: [],
      reactionEvents: [],
      zapReceipts: [],
      followEvents: [],
      threadActivityEvents: [],
      profileFetchedTextNoteIDs: []
    )

    let noteResult = await persistence.ingest(noteBatch)
    XCTAssertNil(noteResult.errorDescription)

    var context = ModelContext(container)
    XCTAssertEqual(try context.fetchCount(FetchDescriptor<RTextNote>()), 1)
    XCTAssertEqual(try context.fetchCount(FetchDescriptor<RUserProfile>()), 0)

    let metadata = try metadataEvent(
      id: "a",
      publicKey: alicePublicKey,
      createdAt: 91,
      metadata: ["name": "Alice"]
    )
    let metadataBatch = RelayPersistenceBatch(
      profileEvents: [try JSONEncoder().encode(metadata)],
      textNoteEvents: [],
      repostEvents: [],
      reactionEvents: [],
      zapReceipts: [],
      followEvents: [],
      threadActivityEvents: [],
      profileFetchedTextNoteIDs: []
    )

    let metadataResult = await persistence.ingest(metadataBatch)
    XCTAssertNil(metadataResult.errorDescription)

    context = ModelContext(container)
    let profiles = try context.fetch(FetchDescriptor<RUserProfile>())
    XCTAssertEqual(profiles.count, 1)
    XCTAssertEqual(profiles.first?.name, "Alice")
  }

  private func metadataEvent(
    id: Character,
    publicKey: String,
    createdAt: Int,
    metadata: [String: String]
  ) throws -> Event {
    let data = try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys])
    let content = try XCTUnwrap(String(data: data, encoding: .utf8))
    return try rawEvent(
      id: id,
      publicKey: publicKey,
      createdAt: createdAt,
      kind: 0,
      content: content
    )
  }

  private func rawEvent(
    id: Character,
    publicKey: String,
    createdAt: Int,
    kind: Int,
    content: String
  ) throws -> Event {
    let object: [String: Any] = [
      "id": String(repeating: id, count: 64),
      "pubkey": publicKey,
      "created_at": createdAt,
      "kind": kind,
      "tags": [],
      "content": content,
      "sig": String(repeating: "0", count: 128),
    ]
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return try JSONDecoder().decode(Event.self, from: data)
  }
}

final class AvatarImageTierTests: XCTestCase {
  func testAvatarSizesShareDecodedImagesAndProfileHeadersReuseTheFeedCopy() {
    let feedRow = AvatarImageTier(pointSize: 42)
    let toolbar = AvatarImageTier(pointSize: 38)
    let profileHeader = AvatarImageTier(pointSize: 90)
    XCTAssertEqual(feedRow.processor.identifier, toolbar.processor.identifier)
    XCTAssertNotEqual(feedRow.processor.identifier, profileHeader.processor.identifier)

    let url = URL(string: "https://example.com/avatar-\(UUID().uuidString).png")!
    let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
      UIColor.red.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    }
    XCTAssertNil(profileHeader.smallerMemoryCachedImage(for: url))

    ImageCache.default.store(
      image,
      forKey: url.cacheKey,
      processorIdentifier: feedRow.processor.identifier,
      toDisk: false
    )
    defer { ImageCache.default.removeImage(forKey: url.cacheKey, processorIdentifier: feedRow.processor.identifier) }

    XCTAssertNotNil(toolbar.memoryCachedImage(for: url))
    XCTAssertNil(profileHeader.memoryCachedImage(for: url))
    XCTAssertNotNil(profileHeader.smallerMemoryCachedImage(for: url))
  }
}

final class ProfileCachePolicyTests: XCTestCase {
  func testDoesNotPruneBelowHighWaterMarks() {
    XCTAssertEqual(
      ProfileCachePolicy.pruningPlan(totalCount: 9_000, emptyCount: 4_000),
      ProfileCachePruningPlan(emptyProfileCount: 0, hydratedProfileCount: 0)
    )
  }

  func testPrunesEmptyProfilesBeforeHydratedProfiles() {
    XCTAssertEqual(
      ProfileCachePolicy.pruningPlan(totalCount: 20_000, emptyCount: 15_000),
      ProfileCachePruningPlan(emptyProfileCount: 2_000, hydratedProfileCount: 0)
    )
  }

  func testUsesRemainingBudgetForHydratedProfiles() {
    XCTAssertEqual(
      ProfileCachePolicy.pruningPlan(totalCount: 13_500, emptyCount: 5_500),
      ProfileCachePruningPlan(emptyProfileCount: 2_000, hydratedProfileCount: 0)
    )

    XCTAssertEqual(
      ProfileCachePolicy.pruningPlan(totalCount: 13_500, emptyCount: 1_000),
      ProfileCachePruningPlan(emptyProfileCount: 0, hydratedProfileCount: 2_000)
    )
  }

  func testNeverPlansMoreThanTheAvailableRows() {
    XCTAssertEqual(
      ProfileCachePolicy.pruningPlan(
        totalCount: 7,
        emptyCount: 20,
        emptyHighWaterMark: 1,
        emptyTarget: 0,
        totalHighWaterMark: 1,
        totalTarget: 0,
        maximumDeletionCount: 20
      ),
      ProfileCachePruningPlan(emptyProfileCount: 7, hydratedProfileCount: 0)
    )
  }
}

final class NIP05VerificationTests: XCTestCase {
  func testIdentifierParsingNormalizesAndBuildsCanonicalURL() throws {
    let identifier = try XCTUnwrap(NIP05.parse(" Alice@Example.COM "))

    XCTAssertEqual(identifier.name, "alice")
    XCTAssertEqual(identifier.domain, "example.com")
    XCTAssertEqual(
      identifier.url?.absoluteString,
      "https://example.com/.well-known/nostr.json?name=alice"
    )
  }

  func testVerifiedResultUsesDailyRefreshWindow() {
    let now = Date(timeIntervalSince1970: 1_000_000)

    XCTAssertFalse(
      NIP05VerificationPolicy.shouldRefresh(
        status: .verified,
        lastCheckedAt: now.addingTimeInterval(-60),
        now: now
      )
    )
    XCTAssertTrue(
      NIP05VerificationPolicy.shouldRefresh(
        status: .verified,
        lastCheckedAt: now.addingTimeInterval(-NIP05VerificationPolicy.verifiedRefreshInterval),
        now: now
      )
    )
  }

  func testInvalidResultRetriesSoonerThanVerifiedResult() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let lastCheckedAt = now.addingTimeInterval(-NIP05VerificationPolicy.invalidRefreshInterval)

    XCTAssertTrue(
      NIP05VerificationPolicy.shouldRefresh(
        status: .invalid,
        lastCheckedAt: lastCheckedAt,
        now: now
      )
    )
    XCTAssertFalse(
      NIP05VerificationPolicy.shouldRefresh(
        status: .verified,
        lastCheckedAt: lastCheckedAt,
        now: now
      )
    )
  }

  func testUncheckedAndMissingDatesAlwaysRefresh() {
    let now = Date(timeIntervalSince1970: 1_000_000)

    XCTAssertTrue(
      NIP05VerificationPolicy.shouldRefresh(
        status: .unchecked,
        lastCheckedAt: now,
        now: now
      )
    )
    XCTAssertTrue(
      NIP05VerificationPolicy.shouldRefresh(
        status: .verified,
        lastCheckedAt: nil,
        now: now
      )
    )
  }
}
