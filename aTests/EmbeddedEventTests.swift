import AVFoundation
import NostrKit
import XCTest

@testable import a

/// The embeds that are not notes: articles (NIP-23 `naddr`), polls (NIP-88) and
/// voice messages (NIP-A0). Parsing is pure, so each rule is tested without
/// relays or SwiftUI. See `docs/architecture/event-content.md`.
final class EmbeddedEventTests: XCTestCase {
  private let alice = String(repeating: "a1", count: 32)
  private let bob = String(repeating: "b2", count: 32)
  private let carol = String(repeating: "c3", count: 32)
  private let pollID = String(repeating: "5", count: 64)

  // MARK: naddr

  func testAddressReferenceDecodesKindAuthorIdentifierAndRelayHints() throws {
    let token = try naddr(
      kind: 30023,
      publicKey: alice,
      identifier: "my-post",
      relays: ["wss://relay.example.com", "wss://other.example.com"]
    )

    let reference = try XCTUnwrap(NostrAddressReference(rawValue: "nostr:\(token)"))
    XCTAssertEqual(reference.kind, 30023)
    XCTAssertEqual(reference.publicKey, alice)
    XCTAssertEqual(reference.identifier, "my-post")
    XCTAssertEqual(reference.relayHints, ["wss://relay.example.com", "wss://other.example.com"])
    XCTAssertEqual(reference.coordinate, "30023:\(alice):my-post")
    XCTAssertTrue(reference.isArticle)
    XCTAssertEqual(reference.webURL?.absoluteString, "https://njump.me/\(token)")
  }

  func testAddressReferenceKeepsAnEmptyIdentifier() throws {
    let token = try naddr(kind: 30023, publicKey: alice, identifier: "")
    let reference = try XCTUnwrap(NostrAddressReference(rawValue: token))
    XCTAssertEqual(reference.identifier, "")
    XCTAssertEqual(reference.coordinate, "30023:\(alice):")
  }

  func testOnlyPublishedArticlesAreArticles() throws {
    let live = try XCTUnwrap(
      NostrAddressReference(rawValue: try naddr(kind: 30311, publicKey: alice, identifier: "x"))
    )
    let draft = try XCTUnwrap(
      NostrAddressReference(rawValue: try naddr(kind: 30024, publicKey: alice, identifier: "x"))
    )
    XCTAssertFalse(live.isArticle)
    XCTAssertFalse(draft.isArticle)
  }

  func testEventIdentifiersCarryHintsOnlyInNevent() throws {
    let id = String(repeating: "7", count: 64)
    let author = String(repeating: "a", count: 64)
    let bare = NostrEventReference(id: id)
    let hinted = NostrEventReference(
      id: id,
      relayHints: ["wss://relay.example.com"],
      kind: 1,
      publicKey: author
    )

    let note = try XCTUnwrap(bare.encodedIdentifier)
    XCTAssertTrue(note.hasPrefix("note1"))
    XCTAssertEqual(bare.noteIdentifier, note)
    XCTAssertEqual(hinted.noteIdentifier, note)
    XCTAssertEqual(bare.canonicalLink, "nostr:\(note)")

    let nevent = try XCTUnwrap(hinted.encodedIdentifier)
    XCTAssertTrue(nevent.hasPrefix("nevent1"))
    let decoded = try XCTUnwrap(NostrEventReference(rawValue: nevent))
    XCTAssertEqual(decoded.id, id)
    XCTAssertEqual(decoded.relayHints, ["wss://relay.example.com"])
    XCTAssertEqual(decoded.publicKey, author)
    XCTAssertEqual(decoded.kind, 1)

    XCTAssertNil(NostrEventReference(id: "abc").encodedIdentifier)
    XCTAssertEqual(NostrEventReference(id: "abc").canonicalLink, "nostr:abc")
  }

  func testAddressReferenceRejectsOtherEntitiesAndIncompleteRecords() throws {
    let event = NostrEventReference(id: String(repeating: "7", count: 64)).canonicalLink
    XCTAssertNil(NostrAddressReference(rawValue: event))

    // Author and kind are required; an identifier alone is not an address.
    let identifierOnly = try NIP19Codec.encode(.address, bytes: [0, 3] + Array("abc".utf8))
    XCTAssertNil(NostrAddressReference(rawValue: identifierOnly))
    XCTAssertNil(NostrAddressReference(rawValue: "naddr1notbech32"))
  }

  func testAddressFilterSelectsOneAddressableEvent() throws {
    let reference = try XCTUnwrap(
      NostrAddressReference(rawValue: try naddr(kind: 30023, publicKey: alice, identifier: "post"))
    )
    let filter = try jsonObject(try XCTUnwrap(reference.filterJSON))
    XCTAssertEqual(filter["kinds"] as? [Int], [30023])
    XCTAssertEqual(filter["authors"] as? [String], [alice])
    XCTAssertEqual(filter["#d"] as? [String], ["post"])
    XCTAssertEqual(filter["limit"] as? Int, 1)
  }

  func testAddressReferenceMatchesOnlyItsOwnVersions() throws {
    let reference = try XCTUnwrap(
      NostrAddressReference(rawValue: try naddr(kind: 30023, publicKey: alice, identifier: "post"))
    )
    XCTAssertTrue(
      reference.matches(try event(kind: 30023, publicKey: alice, tags: [["d", "post"]]))
    )
    XCTAssertFalse(
      reference.matches(try event(kind: 30023, publicKey: bob, tags: [["d", "post"]]))
    )
    XCTAssertFalse(
      reference.matches(try event(kind: 30023, publicKey: alice, tags: [["d", "other"]]))
    )
    XCTAssertFalse(
      reference.matches(try event(kind: 30024, publicKey: alice, tags: [["d", "post"]]))
    )
  }

  func testArticleLinksAreDistinctOrderedAndLimited() throws {
    let first = try naddr(kind: 30023, publicKey: alice, identifier: "one")
    let second = try naddr(kind: 30023, publicKey: bob, identifier: "two")
    let third = try naddr(kind: 30023, publicKey: carol, identifier: "three")
    let live = try naddr(kind: 30311, publicKey: alice, identifier: "stream")
    let content = "read nostr:\(first) and \(live) then nostr:\(second) again \(first) \(third)"

    let articles = NostrAddressLinks.articleReferences(in: content, limit: 2)
    XCTAssertEqual(articles.map(\.identifier), ["one", "two"])

    let all = NostrAddressLinks.articleReferences(in: content, limit: 10)
    XCTAssertEqual(all.map(\.identifier), ["one", "two", "three"])
  }

  func testRemovingArticleLinksKeepsOtherText() throws {
    let article = try naddr(kind: 30023, publicKey: alice, identifier: "one")
    let live = try naddr(kind: 30311, publicKey: alice, identifier: "stream")
    let content = "before nostr:\(article) after \(live)"

    let references = NostrAddressLinks.articleReferences(in: content, limit: 3)
    let remaining = NostrAddressLinks.removing(references, from: content)
    XCTAssertFalse(remaining.contains(article))
    XCTAssertTrue(remaining.contains("before"))
    XCTAssertTrue(remaining.contains(live), "A non-article address stays visible text")
  }

  func testAddressInsideAWebLinkBelongsToTheLink() throws {
    let article = try naddr(kind: 30023, publicKey: alice, identifier: "one")
    let content = "https://example.com/read/\(article) and https://example.com?x=nostr:\(article)"
    XCTAssertTrue(NostrAddressLinks.articleReferences(in: content, limit: 3).isEmpty)
  }

  func testParserMakesEventCardsThenArticleCardsAndRemovesOnlyThoseTokens() throws {
    let note = NostrEventReference(id: String(repeating: "9", count: 64))
    let article = try naddr(kind: 30023, publicKey: alice, identifier: "one")
    let content = "look \(note.canonicalLink) and nostr:\(article) end"

    let parsed = EventContentParser.references(in: content)
    XCTAssertEqual(parsed.embeds.count, 2)
    guard case .event(let eventReference) = parsed.embeds[0] else {
      return XCTFail("The note comes first")
    }
    XCTAssertEqual(eventReference.id, note.id)
    guard case .article(let articleReference) = parsed.embeds[1] else {
      return XCTFail("The article follows")
    }
    XCTAssertEqual(articleReference.identifier, "one")
    XCTAssertFalse(parsed.displayContent.contains("naddr1"))
    XCTAssertFalse(parsed.displayContent.contains("note1"))
    XCTAssertTrue(parsed.displayContent.contains("look"))
    XCTAssertTrue(parsed.displayContent.contains("end"))
  }

  // MARK: Article

  func testArticleReadsTitleSummaryDateAndLength() throws {
    let words = Array(repeating: "word", count: 476).joined(separator: " ")
    let article = try XCTUnwrap(
      NostrArticle(
        event: try event(
          kind: 30023,
          publicKey: alice,
          createdAt: 1_700_000_000,
          tags: [
            ["d", "post"], ["title", "  A title  "], ["summary", "Short"],
            ["published_at", "1600000000"],
          ],
          content: words
        )
      )
    )
    XCTAssertEqual(article.title, "A title")
    XCTAssertEqual(article.summary, "Short")
    XCTAssertEqual(article.publishedAt, Date(timeIntervalSince1970: 1_600_000_000))
    XCTAssertEqual(article.wordCount, 476)
    XCTAssertEqual(article.readingMinutes, 2)
    XCTAssertEqual(article.publicKey, alice)
  }

  func testArticleFallsBackWhenTagsAreMissingAndRejectsOtherKinds() throws {
    let bare = try XCTUnwrap(
      NostrArticle(event: try event(kind: 30023, publicKey: alice, createdAt: 1_700_000_000))
    )
    XCTAssertEqual(bare.title, "Untitled article")
    XCTAssertEqual(bare.publishedAt, Date(timeIntervalSince1970: 1_700_000_000))
    XCTAssertEqual(bare.readingMinutes, 1)

    XCTAssertNil(NostrArticle(event: try event(kind: 1, publicKey: alice)))
    XCTAssertNil(NostrArticle(event: try event(kind: 30024, publicKey: alice)))
  }

  // MARK: Other addressable events

  func testOnlyAddressableKindsGetASummaryCard() throws {
    func reference(kind: Int) throws -> NostrAddressReference {
      try XCTUnwrap(
        NostrAddressReference(rawValue: try naddr(kind: kind, publicKey: alice, identifier: "x"))
      )
    }

    XCTAssertTrue(try reference(kind: 35129).usesSummaryCard)
    XCTAssertTrue(try reference(kind: 31990).usesSummaryCard)
    XCTAssertTrue(try reference(kind: 30024).usesSummaryCard)
    XCTAssertTrue(try reference(kind: 10002).usesSummaryCard, "Replaceable kinds are addressable")
    // Articles have their own card; the other kinds cannot be named by an naddr.
    XCTAssertFalse(try reference(kind: 30023).usesSummaryCard)
    XCTAssertFalse(try reference(kind: 1).usesSummaryCard)
    XCTAssertFalse(try reference(kind: 9_999).usesSummaryCard)
    XCTAssertFalse(try reference(kind: 40_000).usesSummaryCard)
  }

  func testSummaryLinksSkipArticlesAndRepeatsAndAreOrderedAndLimited() throws {
    let app = try naddr(kind: 35129, publicKey: alice, identifier: "app")
    let article = try naddr(kind: 30023, publicKey: alice, identifier: "post")
    let live = try naddr(kind: 30311, publicKey: bob, identifier: "stream")
    let listing = try naddr(kind: 30402, publicKey: carol, identifier: "thing")
    let note = try naddr(kind: 1, publicKey: alice, identifier: "x")
    let content = "nostr:\(app) \(article) nostr:\(live) \(app) \(note) \(listing)"

    XCTAssertEqual(
      NostrAddressLinks.summaryReferences(in: content, limit: 10).map(\.identifier),
      ["app", "stream", "thing"]
    )
    XCTAssertEqual(
      NostrAddressLinks.summaryReferences(in: content, limit: 2).map(\.identifier),
      ["app", "stream"]
    )
  }

  func testParserMakesAddressCardsAfterArticlesAndRemovesOnlyThoseTokens() throws {
    let article = try naddr(kind: 30023, publicKey: alice, identifier: "post")
    let app = try naddr(kind: 35129, publicKey: bob, identifier: "letter-forge")
    let malformed = try naddr(kind: 1, publicKey: alice, identifier: "x")
    let content = "Built a tool nostr:\(app) from \(article) not \(malformed)"

    let parsed = EventContentParser.references(in: content)
    XCTAssertEqual(parsed.embeds.count, 2)
    guard case .article = parsed.embeds[0], case .address(let reference) = parsed.embeds[1] else {
      return XCTFail("The article comes first, then the address card")
    }
    XCTAssertEqual(reference.kind, 35129)
    XCTAssertEqual(reference.identifier, "letter-forge")
    XCTAssertFalse(parsed.displayContent.contains(app))
    XCTAssertFalse(parsed.displayContent.contains(article))
    XCTAssertTrue(parsed.displayContent.contains(malformed), "A malformed address stays text")
    XCTAssertTrue(parsed.displayContent.contains("Built a tool"))
  }

  func testSummaryReadsAnAppListingWithABlossomIcon() throws {
    let hash = "623b11a62c3ccc837925a9c7a187dfd3d1b987e5715d92beb44d77e85830092c"
    let summary = NostrAddressableSummary(
      event: try event(
        kind: 35129,
        publicKey: alice,
        createdAt: 1_700_000_000,
        tags: [
          ["d", "letter-forge"], ["title", "Letter Forge"], ["icon", hash, "image/png"],
          ["server", "https://cdn.example.com"],
        ],
        content: "Write and design self-folding letters, then print them"
      )
    )
    XCTAssertEqual(summary.kindLabel, "App")
    XCTAssertEqual(summary.systemImage, "app.badge")
    XCTAssertEqual(summary.title, "Letter Forge")
    XCTAssertEqual(summary.summary, "Write and design self-folding letters, then print them")
    XCTAssertEqual(summary.imageURL?.absoluteString, "https://cdn.example.com/\(hash)")
    XCTAssertEqual(summary.publicKey, alice)
    XCTAssertEqual(summary.updatedAt, Date(timeIntervalSince1970: 1_700_000_000))
  }

  func testSummaryReadsKindZeroStyleJSONOfAHandler() throws {
    let summary = NostrAddressableSummary(
      event: try event(
        kind: 31990,
        publicKey: alice,
        tags: [["d", "app"]],
        content:
          #"{"name":"Cool App","about":"Does things","picture":"https://example.com/p.png"}"#
      )
    )
    XCTAssertEqual(summary.title, "Cool App")
    XCTAssertEqual(summary.summary, "Does things")
    XCTAssertEqual(summary.imageURL?.absoluteString, "https://example.com/p.png")
  }

  func testSummaryFallsBackToAltIdentifierAndAGenericLabel() throws {
    let withAlt = NostrAddressableSummary(
      event: try event(kind: 37777, publicKey: alice, tags: [["d", "x"], ["alt", "A custom thing"]])
    )
    XCTAssertEqual(withAlt.kindLabel, "Event")
    XCTAssertEqual(withAlt.title, "A custom thing")

    let identifierOnly = NostrAddressableSummary(
      event: try event(kind: 37777, publicKey: alice, tags: [["d", "just-an-id"]])
    )
    XCTAssertEqual(identifierOnly.title, "just-an-id")

    let bare = NostrAddressableSummary(event: try event(kind: 10002, publicKey: alice))
    XCTAssertEqual(bare.title, "Untitled")
    XCTAssertEqual(bare.summary, "")
    XCTAssertNil(bare.imageURL)
  }

  func testSummaryNeverShowsOpaqueContentOrNonWebPictures() throws {
    let ciphertext = String(repeating: "Zm9vYmFy", count: 20)
    let summary = NostrAddressableSummary(
      event: try event(
        kind: 30000,
        publicKey: alice,
        tags: [["d", "list"], ["image", "javascript:alert(1)"], ["thumb", "file:///etc/passwd"]],
        content: ciphertext
      )
    )
    XCTAssertEqual(summary.summary, "")
    XCTAssertNil(summary.imageURL)
  }

  func testSummaryBoundsLongText() throws {
    let long = String(repeating: "word ", count: 200)
    let summary = NostrAddressableSummary(
      event: try event(
        kind: 30402,
        publicKey: alice,
        tags: [["d", "x"], ["title", String(repeating: "t", count: 500)], ["summary", long]]
      )
    )
    XCTAssertEqual(summary.title.count, NostrAddressableSummary.maximumTitleLength)
    XCTAssertEqual(summary.summary.count, NostrAddressableSummary.maximumSummaryLength)
  }

  // MARK: Lookup-only events

  func testOnlyPollsAndVoiceMessagesAreLookupOnly() {
    XCTAssertEqual(LookupOnlyEventKind.all, [1068, 1222, 1244])
    XCTAssertTrue(LookupOnlyEventKind.contains(1068))
    XCTAssertFalse(LookupOnlyEventKind.contains(1))
    XCTAssertFalse(LookupOnlyEventKind.contains(1111))
  }

  func testLookupOnlyFilterSelectsOneIDOfTheseKinds() throws {
    let filter = try jsonObject(try XCTUnwrap(LookupOnlyEventKind.filterJSON(id: pollID)))
    XCTAssertEqual(filter["ids"] as? [String], [pollID])
    XCTAssertEqual(filter["kinds"] as? [Int], [1068, 1222, 1244])
    XCTAssertEqual(filter["limit"] as? Int, 1)
  }

  func testLookupOnlyEventKeepsKindAuthorAndTagsAndNeverBecomesANote() throws {
    let poll = try event(
      id: pollID,
      kind: 1068,
      publicKey: alice,
      createdAt: 1_700_000_000,
      tags: [["option", "a", "Yes"], ["option", "b", "No"], ["content-warning", "spoilers"]],
      content: "Ship it?"
    )
    let lookup = try XCTUnwrap(LookupOnlyEvent(event: poll))
    XCTAssertEqual(lookup.id, pollID)
    XCTAssertEqual(lookup.kind, 1068)
    XCTAssertEqual(lookup.publicKey, alice)
    XCTAssertEqual(lookup.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
    XCTAssertTrue(lookup.contentWarning.isSensitive)
    guard case .poll(let parsed) = lookup.content else { return XCTFail("A poll") }
    XCTAssertEqual(parsed.question, "Ship it?")

    // A kind the app cannot preserve is rejected, never read as a note.
    XCTAssertNil(LookupOnlyEvent(event: try event(kind: 1, publicKey: alice, content: "hi")))
    XCTAssertNil(LookupOnlyEvent(event: try event(kind: 1111, publicKey: alice, content: "hi")))
    XCTAssertNil(FeedItem(networkEvent: poll), "Feeds still take notes and reposts only")
  }

  func testMalformedLookupOnlyEventsAreUnsupported() throws {
    // One option is not a poll.
    XCTAssertNil(
      LookupOnlyEvent(
        event: try event(kind: 1068, publicKey: alice, tags: [["option", "a", "Only"]], content: "?")
      )
    )
    // A voice message whose content is not an address.
    XCTAssertNil(
      LookupOnlyEvent(event: try event(kind: 1222, publicKey: alice, content: "not a url"))
    )
  }

  // MARK: Polls

  func testPollReadsQuestionOptionsTypeEndAndRelays() throws {
    let poll = try XCTUnwrap(
      NostrPoll(
        event: try event(
          id: pollID,
          kind: 1068,
          publicKey: alice,
          tags: [
            ["option", "a", " First "], ["option", "b", "Second"], ["option", "a", "Duplicate id"],
            ["option", "c", "  "], ["option", "", "No id"],
            ["polltype", "multiplechoice"], ["endsAt", "1800000000"],
            ["relay", "wss://relay.example.com"],
          ],
          content: " Pick some "
        )
      )
    )
    XCTAssertEqual(poll.id, pollID)
    XCTAssertEqual(poll.question, "Pick some")
    XCTAssertEqual(poll.options.map(\.id), ["a", "b"])
    XCTAssertEqual(poll.options.map(\.label), ["First", "Second"])
    XCTAssertTrue(poll.isMultipleChoice)
    XCTAssertEqual(poll.endsAt, Date(timeIntervalSince1970: 1_800_000_000))
    XCTAssertEqual(poll.relayHints, ["wss://relay.example.com"])
    XCTAssertFalse(poll.isEnded(at: Date(timeIntervalSince1970: 1_700_000_000)))
    XCTAssertTrue(poll.isEnded(at: Date(timeIntervalSince1970: 1_800_000_000)))
  }

  func testPollDefaultsToSingleChoiceAndNeverEnds() throws {
    let poll = try XCTUnwrap(NostrPoll(event: try pollEvent()))
    XCTAssertFalse(poll.isMultipleChoice)
    XCTAssertNil(poll.endsAt)
    XCTAssertFalse(poll.isEnded(at: .distantFuture))
  }

  func testPollResponsesFilterAsksForKind1018ByPoll() throws {
    let poll = try XCTUnwrap(NostrPoll(event: try pollEvent()))
    let filter = try jsonObject(try XCTUnwrap(poll.responsesFilterJSON))
    XCTAssertEqual(filter["kinds"] as? [Int], [1018])
    XCTAssertEqual(filter["#e"] as? [String], [pollID])
    XCTAssertEqual(filter["limit"] as? Int, NostrPoll.maximumResponses)
  }

  func testTallyCountsEachPersonsLatestResponseOnce() throws {
    let poll = try XCTUnwrap(NostrPoll(event: try pollEvent()))
    let tally = NostrPollTally(
      poll: poll,
      responses: [
        response(alice, at: 10, ["a"]),
        response(alice, at: 20, ["b"]),
        response(bob, at: 15, ["a", "b"]),
        response(carol, at: 12, ["zzz"]),
      ],
      viewerPublicKey: alice
    )
    // Alice's later answer replaces her first; Bob's single-choice vote keeps
    // only the first option; Carol answered nothing the poll offers.
    XCTAssertEqual(tally.votesByOption, ["a": 1, "b": 1])
    XCTAssertEqual(tally.voterCount, 2)
    XCTAssertEqual(tally.viewerChoices, ["b"])
    XCTAssertEqual(tally.share(of: "a"), 0.5)
    XCTAssertEqual(tally.share(of: "missing"), 0)
  }

  func testTallyIgnoresResponsesAfterThePollEnded() throws {
    let poll = try XCTUnwrap(
      NostrPoll(event: try pollEvent(extraTags: [["endsAt", "100"]]))
    )
    let tally = NostrPollTally(
      poll: poll,
      responses: [response(alice, at: 99, ["a"]), response(bob, at: 101, ["b"])],
      viewerPublicKey: nil
    )
    XCTAssertEqual(tally.votesByOption, ["a": 1])
    XCTAssertEqual(tally.voterCount, 1)
  }

  func testMultipleChoiceTallyCountsEveryDistinctChoice() throws {
    let poll = try XCTUnwrap(
      NostrPoll(event: try pollEvent(extraTags: [["polltype", "multiplechoice"]]))
    )
    let tally = NostrPollTally(
      poll: poll,
      responses: [response(alice, at: 1, ["a", "b", "a"]), response(bob, at: 1, ["b"])],
      viewerPublicKey: nil
    )
    XCTAssertEqual(tally.votesByOption, ["a": 1, "b": 2])
    XCTAssertEqual(tally.voterCount, 2)
    XCTAssertEqual(tally.share(of: "b"), 1)
  }

  func testTallyReadsResponseEventsOfThisPollOnly() throws {
    let poll = try XCTUnwrap(NostrPoll(event: try pollEvent()))
    let mine = try event(
      kind: 1018,
      publicKey: alice,
      tags: [["e", pollID], ["response", "a"]]
    )
    let other = try event(
      kind: 1018,
      publicKey: bob,
      tags: [["e", String(repeating: "6", count: 64)], ["response", "a"]]
    )
    let wrongKind = try event(
      kind: 7,
      publicKey: carol,
      tags: [["e", pollID], ["response", "a"]]
    )

    let tally = NostrPollTally(poll: poll, events: [mine, other, wrongKind], viewerPublicKey: alice)
    XCTAssertEqual(tally.voterCount, 1)
    XCTAssertEqual(tally.viewerChoices, ["a"])
  }

  func testMergingTheViewersVoteCountsItImmediately() throws {
    let poll = try XCTUnwrap(NostrPoll(event: try pollEvent()))
    let before = NostrPollTally(votesByOption: ["a": 2], voterCount: 2, viewerChoices: [])
    let after = NostrPollTally(
      merging: before,
      viewerResponse: response(alice, at: 5, ["a", "b"]),
      poll: poll
    )
    XCTAssertEqual(after.votesByOption, ["a": 3])
    XCTAssertEqual(after.voterCount, 3)
    XCTAssertEqual(after.viewerChoices, ["a"])

    let fromNothing = NostrPollTally(
      merging: nil,
      viewerResponse: response(alice, at: 5, ["nope"]),
      poll: poll
    )
    XCTAssertEqual(fromNothing.voterCount, 0)
  }

  func testVoteDraftIsAKind1018ResponseToThePoll() throws {
    let single = try XCTUnwrap(NostrPoll(event: try pollEvent()))
    let draft = NIP88.response(to: single, optionIDs: ["b", "a"], relayHint: "wss://r.example.com")
    XCTAssertEqual(draft.kind.integerValue, 1018)
    XCTAssertEqual(draft.content, "")
    XCTAssertEqual(
      draft.tags.first { $0.id == "e" }?.otherInformation,
      [pollID, "wss://r.example.com", alice]
    )
    XCTAssertEqual(draft.tags.first { $0.id == "p" }?.otherInformation.first, alice)
    XCTAssertEqual(
      draft.tags.filter { $0.id == "response" }.compactMap(\.otherInformation.first),
      ["b"],
      "A single-choice poll counts one answer"
    )

    let multiple = try XCTUnwrap(
      NostrPoll(event: try pollEvent(extraTags: [["polltype", "multiplechoice"]]))
    )
    let multipleDraft = NIP88.response(to: multiple, optionIDs: ["b", "a"])
    XCTAssertEqual(
      multipleDraft.tags.filter { $0.id == "response" }.compactMap(\.otherInformation.first),
      ["b", "a"]
    )
  }

  // MARK: Voice messages

  func testVoiceMessageReadsAddressWaveformAndDuration() throws {
    let url = "https://cdn.example.com/voice.m4a"
    let message = try XCTUnwrap(
      NostrVoiceMessage(
        event: try event(
          kind: 1222,
          publicKey: alice,
          tags: [["imeta", "url \(url)", "m audio/mp4", "waveform 0 50 100", "duration 7.5"]],
          content: "  \(url)\n"
        )
      )
    )
    XCTAssertEqual(message.url.absoluteString, url)
    XCTAssertEqual(message.duration, 7.5)
    XCTAssertEqual(message.samples.count, 3)
    XCTAssertEqual(try XCTUnwrap(message.samples.first), 0.15, accuracy: 0.0001)
    XCTAssertEqual(try XCTUnwrap(message.samples.last), 1, accuracy: 0.0001)
    XCTAssertFalse(message.isReply)
  }

  func testVoiceReplyIsAVoiceMessageToo() throws {
    let message = try XCTUnwrap(
      NostrVoiceMessage(
        event: try event(kind: 1244, publicKey: alice, content: "https://cdn.example.com/r.ogg")
      )
    )
    XCTAssertTrue(message.isReply)
    XCTAssertTrue(message.samples.isEmpty)
    XCTAssertEqual(message.duration, 0)
  }

  func testVoiceMessageUsesTheOnlyMetadataTagWhenNoneNamesTheAddress() throws {
    let message = try XCTUnwrap(
      NostrVoiceMessage(
        event: try event(
          kind: 1222,
          publicKey: alice,
          tags: [["imeta", "url https://cdn.example.com/other.m4a", "duration 3"]],
          content: "https://cdn.example.com/voice.m4a"
        )
      )
    )
    XCTAssertEqual(message.duration, 3)
  }

  func testVoiceMessageRejectsContentThatIsNotOneWebAddress() throws {
    for content in [
      "", "hello", "ftp://cdn.example.com/a.m4a", "file:///tmp/a.m4a",
      "https://cdn.example.com/a.m4a and more", "https:///nohost",
    ] {
      XCTAssertNil(
        NostrVoiceMessage(event: try event(kind: 1222, publicKey: alice, content: content)),
        content
      )
    }
    XCTAssertNil(
      NostrVoiceMessage(
        event: try event(kind: 1, publicKey: alice, content: "https://cdn.example.com/a.m4a")
      )
    )
  }

  func testWaveformBarsAreBoundedAndScaled() {
    let many = (0..<500).map { Double($0 % 100) }
    let bars = NostrVoiceMessage.bars(from: many)
    XCTAssertEqual(bars.count, NostrVoiceMessage.maximumBars)
    XCTAssertTrue(bars.allSatisfy { $0 >= 0.15 && $0 <= 1 })

    XCTAssertEqual(NostrVoiceMessage.bars(from: [40, 40, 40]), [0.6, 0.6, 0.6])
    XCTAssertTrue(NostrVoiceMessage.bars(from: []).isEmpty)
  }

  // MARK: Playback failures

  func testPlaybackFailuresAreClassifiedFromTheUnderlyingError() {
    XCTAssertEqual(
      VoiceMessagePlaybackFailure(
        error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
      ),
      .offline
    )
    XCTAssertEqual(
      VoiceMessagePlaybackFailure(
        error: NSError(domain: "CoreMediaErrorDomain", code: -12938)
      ),
      .unavailable
    )

    let format = VoiceMessagePlaybackFailure(
      error: NSError(
        domain: AVFoundationErrorDomain,
        code: AVError.Code.fileFormatNotRecognized.rawValue
      )
    )
    XCTAssertEqual(format, .unsupportedFormat)
    XCTAssertFalse(format.canRetry, "A format the device cannot decode never plays on retry")

    let wrapped = NSError(
      domain: "Wrapper",
      code: 1,
      userInfo: [
        NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist)
      ]
    )
    XCTAssertEqual(VoiceMessagePlaybackFailure(error: wrapped), .unavailable)

    XCTAssertEqual(VoiceMessagePlaybackFailure(error: nil), .failed)
    XCTAssertTrue(VoiceMessagePlaybackFailure.failed.canRetry)
  }

  // MARK: Helpers

  private func pollEvent(extraTags: [[String]] = []) throws -> Event {
    try event(
      id: pollID,
      kind: 1068,
      publicKey: alice,
      tags: [["option", "a", "Yes"], ["option", "b", "No"]] + extraTags,
      content: "Ship it?"
    )
  }

  private func response(
    _ publicKey: String,
    at seconds: TimeInterval,
    _ options: [String]
  ) -> NostrPollTally.Response {
    NostrPollTally.Response(
      publicKey: publicKey,
      createdAt: Date(timeIntervalSince1970: seconds),
      optionIDs: options
    )
  }

  private func event(
    id: String = String(repeating: "e", count: 64),
    kind: Int,
    publicKey: String,
    createdAt: Int = 1_700_000_000,
    tags: [[String]] = [],
    content: String = ""
  ) throws -> Event {
    let object: [String: Any] = [
      "id": id,
      "pubkey": publicKey,
      "created_at": createdAt,
      "kind": kind,
      "tags": tags,
      "content": content,
      "sig": String(repeating: "0", count: 128),
    ]
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return try JSONDecoder().decode(Event.self, from: data)
  }

  private func naddr(
    kind: Int,
    publicKey: String,
    identifier: String,
    relays: [String] = []
  ) throws -> String {
    var tlv: [UInt8] = [0, UInt8(identifier.utf8.count)] + Array(identifier.utf8)
    for relay in relays {
      tlv += [1, UInt8(relay.utf8.count)] + Array(relay.utf8)
    }
    tlv += [2, 32] + Array(try XCTUnwrap(hex_decode(publicKey)))
    let value = UInt32(kind)
    tlv += [
      3, 4,
      UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff),
      UInt8((value >> 8) & 0xff), UInt8(value & 0xff),
    ]
    return try NIP19Codec.encode(.address, bytes: tlv)
  }

  private func jsonObject(_ json: String) throws -> [String: Any] {
    let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
    return try XCTUnwrap(object as? [String: Any])
  }
}
