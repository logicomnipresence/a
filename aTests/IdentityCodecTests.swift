import AVFoundation
import Foundation
import XCTest

import NostrKit
@testable import a

final class IdentityCodecTests: XCTestCase {
  func testSecp256k1PrivateScalarOneMatchesGeneratorPublicKey() throws {
    let scalar = String(repeating: "0", count: 63) + "1"
    XCTAssertEqual(
      privkey_to_pubkey(privkey: scalar),
      "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
    )
    XCTAssertNil(privkey_to_pubkey(privkey: String(repeating: "0", count: 64)))
    XCTAssertNil(privkey_to_pubkey(privkey: String(repeating: "f", count: 64)))
  }

  func testHexCodecHandlesCompleteBytesAndRejectsMalformedInput() {
    let bytes = Data([0x00, 0x01, 0x0f, 0x10, 0x7f, 0x80, 0xfe, 0xff])
    XCTAssertEqual(hex_encode(bytes), "00010f107f80feff")
    XCTAssertEqual(hex_decode("00010F107F80FeFf"), Array(bytes))
    for invalid in ["", "0", "abc", "00f", "gg", "0x01", " 01", "01\n", "１２"] {
      XCTAssertNil(hex_decode(invalid), "Accepted malformed hexadecimal input")
    }
  }

  func testGeneratedIdentitiesAreDistinctAndRecoverTheirPublicKeys() throws {
    var publicKeys = Set<String>()
    for _ in 0..<128 {
      let pair = generate_new_keypair()
      let privateKey = try XCTUnwrap(pair.privkey)
      let encodedPrivateKey = try XCTUnwrap(pair.privkey_bech32)
      XCTAssertEqual(privateKey.count, 64)
      XCTAssertEqual(pair.pubkey.count, 64)
      XCTAssertEqual(privkey_to_pubkey(privkey: privateKey), pair.pubkey)
      XCTAssertEqual(PublicKeyIdentity.publicKeyHex(from: encodedPrivateKey), pair.pubkey)
      XCTAssertEqual(PublicKeyIdentity.publicKeyHex(from: pair.pubkey_bech32), pair.pubkey)
      XCTAssertTrue(publicKeys.insert(pair.pubkey).inserted, "Generated duplicate identity")
    }
  }

  private let publicKeyHex = "7e7e9c42a91bfef19fa929e5fda1b72e0ebc1a4c1141673e2794234d86addf4e"
  private let publicKeyNpub = "npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg"
  private let privateKeyHex = "67dea2ed018072d675f5415ecfaed7d2597555e202d85b3d65ea4e58d2d92ffa"
  private let privateKeyNsec = "nsec1vl029mgpspedva04g90vltkh6fvh240zqtv9k0t9af8935ke9laqsnlfe5"

  func testExternalNostrPublicKeyLinksOpenProfile() throws {
    for value in ["nostr:\(publicKeyNpub)", "nostr://\(publicKeyNpub)", "NOSTR:\(publicKeyNpub.uppercased())"] {
      let url = try XCTUnwrap(URL(string: value))
      XCTAssertEqual(NostrDeepLink.route(for: url), .profile(publicKey: publicKeyHex))
    }
  }

  func testExternalNProfileOpensItsPublicKey() throws {
    let bytes = try XCTUnwrap(hex_decode(publicKeyHex))
    let profile = try NIP19Codec.encode(.profile, bytes: [0, 32] + bytes)
    XCTAssertEqual(NostrDeepLink.route(for: try XCTUnwrap(URL(string: "nostr:\(profile)"))), .profile(publicKey: publicKeyHex))
    let duplicate = try NIP19Codec.encode(.profile, bytes: [0, 32] + bytes + [0, 32] + bytes)
    XCTAssertNil(NostrDeepLink.route(for: try XCTUnwrap(URL(string: "nostr:\(duplicate)"))))
    let noPublicKey = try NIP19Codec.encode(.profile, bytes: [1, 1, 97])
    XCTAssertNil(NostrDeepLink.route(for: try XCTUnwrap(URL(string: "nostr:\(noPublicKey)"))))
  }

  func testExternalLinksRejectSecretsUnknownSchemesAndMalformedPayloads() throws {
    for value in ["nostr:\(privateKeyNsec)", "https://example.com/\(publicKeyNpub)", "nostr:invalid", "nostr:\(publicKeyNpub)?extra=1"] {
      XCTAssertNil(NostrDeepLink.route(for: try XCTUnwrap(URL(string: value))))
    }
  }

  func testExternalNostrEventLinksUseExistingEventRoute() throws {
    let reference = NostrEventReference(id: String(repeating: "a", count: 64))
    let url = try XCTUnwrap(URL(string: reference.canonicalLink))
    XCTAssertEqual(NostrDeepLink.route(for: url), .event(reference: reference))
  }

  func testOfficialNIP19PublicKeyVectorRoundTrips() throws {
    let decoded = try NIP19Codec.decode(publicKeyNpub)

    XCTAssertEqual(decoded.entity, .publicKey)
    XCTAssertEqual(hex_encode(decoded.data), publicKeyHex)
    XCTAssertEqual(
      try NIP19Codec.encode(.publicKey, data: decoded.data),
      publicKeyNpub
    )
  }

  func testOfficialNIP19PrivateKeyVectorRoundTrips() throws {
    let decoded = try NIP19Codec.decode(privateKeyNsec)

    XCTAssertEqual(decoded.entity, .privateKey)
    XCTAssertEqual(hex_encode(decoded.data), privateKeyHex)
    XCTAssertEqual(
      try NIP19Codec.encode(.privateKey, data: decoded.data),
      privateKeyNsec
    )
  }

  func testOfficialNProfileVectorRoundTrips() throws {
    let encoded =
      "nprofile1qqsrhuxx8l9ex335q7he0f09aej04zpazpl0ne2cgukyawd24mayt8gpp4mhxue69uhhytnc9e3k7mgpz4mhxue69uhkg6nzv9ejuumpv34kytnrdaksjlyr9p"

    let decoded = try NIP19Codec.decode(encoded)

    XCTAssertEqual(decoded.entity, .profile)
    XCTAssertEqual(try NIP19Codec.encode(.profile, data: decoded.data), encoded)
  }

  func testBech32AcceptsUniformCaseAndRejectsMixedCase() throws {
    XCTAssertEqual(
      try Bech32Codec.decode("A12UEL5L"),
      Bech32Payload(humanReadablePart: "a", data: Data())
    )
    XCTAssertThrowsError(try Bech32Codec.decode("a12UEL5L")) { error in
      XCTAssertEqual(error as? Bech32Error, .mixedCase)
    }
  }

  func testAdditionalOfficialBech32VectorsDecode() throws {
    let validValues = [
      "a12uel5l",
      "an83characterlonghumanreadablepartthatcontainsthenumber1andtheexcludedcharactersbio1tt5tgs",
      "abcdef1qpzry9x8gf2tvdw0s3jn54khce6mua7lmqqqxw",
      "split1checkupstagehandshakeupstreamerranterredcaperred2y9e3w",
    ]

    for value in validValues {
      XCTAssertNoThrow(try Bech32Codec.decode(value), value)
    }
  }

  func testMalformedBech32ValuesAreRejected() {
    let invalidValues = [
      "pzry9x0s0muk",
      "1pzry9x0s0muk",
      "x1b4n0q5v",
      "A1G7SGD8",
      "10a06t8",
      "1qzzfhee",
    ]

    for value in invalidValues {
      XCTAssertThrowsError(try Bech32Codec.decode(value), value)
    }
  }

  func testNIP19RejectsInvalidChecksumAndBarePayloadLength() throws {
    let invalidChecksum = String(publicKeyNpub.dropLast()) + "q"
    XCTAssertThrowsError(try NIP19Codec.decode(invalidChecksum))
    XCTAssertThrowsError(try NIP19Codec.encode(.publicKey, data: Data(repeating: 0, count: 31))) {
      error in
      XCTAssertEqual(error as? NIP19Error, .invalidPayload(.publicKey))
    }
  }

  func testPublicAndPrivateFormsProduceTheSameAvatarIdentity() throws {
    let publicKey = try XCTUnwrap(privkey_to_pubkey(privkey: privateKeyHex))
    let npub = try XCTUnwrap(bech32_pubkey(publicKey))

    XCTAssertEqual(
      PublicKeyIdentity.avatarKey(from: privateKeyNsec),
      PublicKeyIdentity.avatarKey(from: npub)
    )
    XCTAssertEqual(
      IdentityFaceDescriptor(identity: privateKeyNsec, version: .v1),
      IdentityFaceDescriptor(identity: npub, version: .v1)
    )

    let avatar = AvatarView(publicKey: privateKeyNsec, size: 40)
    XCTAssertEqual(avatar.publicKey, publicKey)
    XCTAssertNotEqual(avatar.publicKey, privateKeyHex)
  }

  func testHexAndNpubProduceTheSameStableAvatar() {
    let catalog = IdentityFaceMotionCatalog.v1
    let descriptor = IdentityFaceDescriptor(identity: publicKeyHex, version: .v1)

    XCTAssertEqual(
      descriptor,
      IdentityFaceDescriptor(identity: publicKeyNpub, version: .v1)
    )
    XCTAssertEqual(descriptor, IdentityFaceDescriptor(identity: publicKeyHex))
    XCTAssertEqual(descriptor.version, .v1)
    XCTAssertTrue(descriptor.color.hex.hasPrefix("#"))
    XCTAssertEqual(descriptor.color.hex.count, 7)
    XCTAssertGreaterThanOrEqual(descriptor.color.contrastRatio(with: .black), 4.5)
    XCTAssertEqual(descriptor.eyeDiameterRatio, catalog.eyeDiameterRatio)
    XCTAssertTrue((0.34...0.47).contains(descriptor.eyeCenterSpacingRatio))
    XCTAssertTrue((-0.12...0.04).contains(descriptor.eyeVerticalOffsetRatio))
    XCTAssertTrue((0.042...0.078).contains(descriptor.motionAmplitudeRatio))
    XCTAssertNotEqual(
      descriptor,
      IdentityFaceDescriptor(identity: String(repeating: "1", count: 64), version: .v1)
    )
  }

  func testIdentityFacesProduceAVisiblyVariedPopulation() {
    let descriptors = (0..<64).map { index in
      let identity = String(repeating: "0", count: 62) + String(format: "%02x", index)
      return IdentityFaceDescriptor(identity: identity)
    }

    XCTAssertGreaterThanOrEqual(Set(descriptors.map(\.color)).count, 60)
    XCTAssertGreaterThanOrEqual(Set(descriptors.map(\.emotionID)).count, 8)
    XCTAssertEqual(
      Set(descriptors.map(\.eyeDiameterRatio)),
      [IdentityFaceMotionCatalog.v1.eyeDiameterRatio]
    )
    XCTAssertGreaterThanOrEqual(Set(descriptors.map(\.eyeCenterSpacingRatio)).count, 40)
    XCTAssertGreaterThanOrEqual(Set(descriptors.map(\.eyeVerticalOffsetRatio)).count, 40)
    let weakest = descriptors.min {
      $0.color.contrastRatio(with: .black) < $1.color.contrastRatio(with: .black)
    }
    XCTAssertGreaterThanOrEqual(
      weakest?.color.contrastRatio(with: .black) ?? 0,
      4.5,
      weakest?.color.hex ?? ""
    )
  }

  func testBundledIdentityFaceV1CatalogIsValidAndBalanced() throws {
    let catalog = try IdentityFaceMotionCatalog.loadBundledV1()

    XCTAssertEqual(catalog.schemaVersion, 1)
    XCTAssertEqual(catalog.identityVersion, 1)
    XCTAssertEqual(catalog.emotions.count, 12)
    XCTAssertNoThrow(try catalog.validate())

    let totalWeight = catalog.emotions.reduce(0) { $0 + $1.weight }
    func weight(for category: IdentityFaceMotionCatalog.Category) -> Double {
      catalog.emotions
        .filter { $0.category == category }
        .reduce(0) { $0 + $1.weight }
    }

    XCTAssertEqual(totalWeight, 100)
    XCTAssertEqual(weight(for: .lateral), 70)
    XCTAssertEqual(weight(for: .mixed), 20)
    XCTAssertEqual(weight(for: .vertical), 10)
  }

  func testIdentityFaceV1SelectionIsDeterministicAndFrozen() throws {
    let catalog = try IdentityFaceMotionCatalog.loadBundledV1()
    let descriptor = IdentityFaceDescriptor(
      identity: publicKeyHex,
      version: .v1,
      catalog: catalog
    )
    let sameDescriptor = IdentityFaceDescriptor(
      identity: publicKeyNpub,
      version: .v1,
      catalog: catalog
    )
    let emotion = try XCTUnwrap(catalog.emotion(id: descriptor.emotionID))
    let gesture = catalog.gesture(
      in: emotion,
      selector: descriptor.gestureSelector,
      cycle: 0
    )

    XCTAssertEqual(descriptor, sameDescriptor)
    XCTAssertEqual(descriptor.emotionID, "curious")
    XCTAssertEqual(gesture.id, "side-up")
    XCTAssertEqual(
      gesture,
      catalog.gesture(in: emotion, selector: descriptor.gestureSelector, cycle: 0)
    )
  }

  func testIdentityFaceCatalogRejectsAnUnsupportedSchema() throws {
    let encoded = try JSONEncoder().encode(IdentityFaceMotionCatalog.v1)
    var object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: encoded) as? [String: Any]
    )
    object["schemaVersion"] = 99
    let malformed = try JSONSerialization.data(withJSONObject: object)

    XCTAssertThrowsError(try IdentityFaceMotionCatalog(data: malformed)) { error in
      XCTAssertEqual(
        error as? IdentityFaceMotionCatalog.CatalogError,
        .unsupportedSchema(99)
      )
    }
  }

  func testNoteAndNEventProductReferencesRoundTrip() throws {
    let eventID = String(repeating: "a", count: 64)
    let author = String(repeating: "b", count: 64)

    let noteReference = NostrEventReference(id: eventID)
    let decodedNote = try XCTUnwrap(NostrEventReference(rawValue: noteReference.canonicalLink))
    XCTAssertEqual(decodedNote, noteReference)
    XCTAssertTrue(noteReference.canonicalLink.hasPrefix("nostr:note1"))

    let eventReference = NostrEventReference(
      id: eventID,
      relayHints: ["wss://relay.example"],
      kind: 1,
      publicKey: author
    )
    let decodedEvent = try XCTUnwrap(NostrEventReference(rawValue: eventReference.canonicalLink))
    XCTAssertEqual(decodedEvent, eventReference)
    XCTAssertTrue(eventReference.canonicalLink.hasPrefix("nostr:nevent1"))
  }

  func testCopiedEventPointerTargetsOriginalKindAndID() throws {
    for kind in [1, 1111] {
      let event = EventViewModel(
        id: String(repeating: "a", count: 64), pubkey: String(repeating: "b", count: 64),
        createdAt: Date(), content: "", kind: kind, isSensitiveContent: false, sensitiveContentReason: ""
      )
      let copied = try XCTUnwrap(event.eventReference.encodedIdentifier)
      XCTAssertTrue(copied.hasPrefix("nevent1"))
      let decoded = try XCTUnwrap(NostrEventReference(rawValue: copied))
      XCTAssertEqual(decoded.kind, kind)
      XCTAssertEqual(decoded.threadTarget.focused, event.threadTarget.focused)
    }
  }

  func testKeyInputAcceptsUppercaseButNotMixedCaseNIP19() {
    XCTAssertEqual(
      PublicKeyIdentity.publicKeyHex(from: publicKeyNpub.uppercased()),
      publicKeyHex
    )

    let mixedCase = "N" + String(publicKeyNpub.dropFirst())
    XCTAssertNil(PublicKeyIdentity.publicKeyHex(from: mixedCase))
  }

  // MARK: - Inline nostr references

  private func naddr(kind: UInt32, author: String, identifier: String) throws -> String {
    let identifierBytes = Array(identifier.utf8)
    var tlv: [UInt8] = [0, UInt8(identifierBytes.count)] + identifierBytes
    tlv += try [2, 32] + XCTUnwrap(hex_decode(author))
    tlv += [3, 4, UInt8((kind >> 24) & 0xff), UInt8((kind >> 16) & 0xff),
            UInt8((kind >> 8) & 0xff), UInt8(kind & 0xff)]
    return try NIP19Codec.encode(.address, bytes: tlv)
  }

  func testNAddrDecodesAndRoutesToAuthor() throws {
    let author = String(repeating: "b", count: 64)
    let token = try naddr(kind: 30023, author: author, identifier: "my-post")

    let reference = try XCTUnwrap(NostrAddressReference(rawValue: "nostr:\(token)"))
    XCTAssertEqual(reference.kind, 30023)
    XCTAssertEqual(reference.publicKey, author)
    XCTAssertEqual(reference.identifier, "my-post")
    XCTAssertEqual(reference.displayLabel, "Article “my-post”")

    let content = "Read this nostr:\(token) today"
    let match = try XCTUnwrap(NostrAddressLinks.matches(in: content).first)
    XCTAssertEqual(String(content[match.range]), "nostr:\(token)")
    XCTAssertEqual(NostrInlineText.route(for: match.url), .profile(publicKey: author))
    XCTAssertEqual(
      NostrDeepLink.route(for: try XCTUnwrap(URL(string: "nostr:\(token)"))),
      .profile(publicKey: author)
    )
  }

  func testAllDistinctNoteReferencesAreEmbeddedAndRemovedFromText() throws {
    let first = NostrEventReference(id: String(repeating: "a", count: 64)).canonicalLink
    let second = NostrEventReference(id: String(repeating: "c", count: 64)).canonicalLink
    let content = "One \(first) two \(second) again \(first)"

    let references = NostrEventLinks.references(in: content, limit: 3)
    XCTAssertEqual(references.map(\.id), [String(repeating: "a", count: 64), String(repeating: "c", count: 64)])
    XCTAssertEqual(NostrEventLinks.removing(references, from: content), "One  two  again")

    let capped = NostrEventLinks.references(in: content, limit: 1)
    XCTAssertEqual(capped.count, 1)
    XCTAssertTrue(NostrEventLinks.removing(capped, from: content).contains(second))
  }

  func testInlineRouteHandlesMentionsAndNotes() throws {
    let note = NostrEventReference(id: String(repeating: "a", count: 64))
    XCTAssertEqual(NostrInlineText.route(for: try XCTUnwrap(note.url)), .event(reference: note))
    XCTAssertEqual(
      NostrInlineText.route(for: try XCTUnwrap(NostrInlineText.profileURL(for: publicKeyHex))),
      .profile(publicKey: publicKeyHex)
    )
    XCTAssertNil(NostrInlineText.route(for: try XCTUnwrap(URL(string: "https://example.com"))))
  }

  // MARK: - NIP-10 reply context

  func testNIP10ParentAndRootFromMarkedTagsInAChain() {
    let root = String(repeating: "1", count: 64)
    let parent = String(repeating: "2", count: 64)
    let author = String(repeating: "3", count: 64)
    let tags = [
      NostrTag(id: "e", values: [root, "wss://root.example", "root"]),
      NostrTag(id: "e", values: [String(repeating: "4", count: 64), "", "mention"]),
      NostrTag(id: "e", values: [parent, "wss://parent.example", "reply", author]),
    ]

    let parentReference = NIP10ReplyReferences.parent(in: tags)
    XCTAssertEqual(parentReference?.id, parent)
    XCTAssertEqual(parentReference?.relayHints, ["wss://parent.example"])
    XCTAssertEqual(parentReference?.publicKey, author)
    XCTAssertEqual(NIP10ReplyReferences.root(in: tags)?.id, root)
  }

  func testNIP10DirectReplyToRootHasSameParentAndRoot() {
    let root = String(repeating: "1", count: 64)
    let tags = [NostrTag(id: "e", values: [root, "", "root"])]
    XCTAssertEqual(NIP10ReplyReferences.parent(in: tags)?.id, root)
    XCTAssertEqual(NIP10ReplyReferences.root(in: tags)?.id, root)
  }

  func testNIP10PositionalTagsUseFirstAsRootAndLastAsParent() {
    let root = String(repeating: "1", count: 64)
    let parent = String(repeating: "2", count: 64)
    let tags = [NostrTag(id: "e", values: [root]), NostrTag(id: "e", values: [parent])]
    XCTAssertEqual(NIP10ReplyReferences.parent(in: tags)?.id, parent)
    XCTAssertEqual(NIP10ReplyReferences.root(in: tags)?.id, root)
  }

  func testNIP10MentionOnlyIsNotAReply() {
    let tags = [NostrTag(id: "e", values: [String(repeating: "1", count: 64), "", "mention"])]
    XCTAssertNil(NIP10ReplyReferences.parent(in: tags))
  }

  func testCachedFeedItemWithoutReplyTagsStillKnowsItsParent() {
    let root = String(repeating: "1", count: 64)
    let parent = String(repeating: "2", count: 64)
    // Cached notes keep only hashtag tags; the reply ids are stored apart.
    let item = FeedItem(
      id: String(repeating: "3", count: 64),
      pubkey: String(repeating: "a", count: 64),
      createdAt: Date(),
      createdAtTimestamp: 1,
      content: "reply",
      tags: [NostrTag(id: "t", values: ["nostr"])],
      replyTo: parent,
      rootEventId: root,
      hashtags: ["nostr"],
      isSensitiveContent: false,
      sensitiveContentReason: ""
    )

    let model = EventViewModel(feedItem: item)
    XCTAssertEqual(model.replyParent?.id, parent)
    XCTAssertEqual(model.replyRoot?.id, root)
  }

  // MARK: - NIP-23 article links

  private let articleNaddr = "naddr1qvzqqqr4gupzp8qghjt8njnhr9lnu63gsa4h03wvfdafm5ngmx3ulltlr64kvl8mqy2hwumn8ghj7un9d3shjtnyv9kh2uewd9hj7qgkwaehxw309aex2mrp0yhxuumfw3jjumr0dshszrnhwden5te0dehhxtnvdakz7qghwaehxw309aex2mrp0yh8qunfd4skctnwv46z7qpyvserzdesxyekzttrxcmrvtf5v33rwttpx5ckzttpxy6rjdnxxdjk2wpnxvgs3uxk"

  func testArticleLinkIsExtractedAndRemovedFromText() throws {
    let content = "Our update covers the merged change. nostr:\(articleNaddr)"
    let references = NostrAddressLinks.articleReferences(in: content, limit: 2)
    let reference = try XCTUnwrap(references.first)
    XCTAssertEqual(references.count, 1)
    XCTAssertEqual(reference.kind, 30023)
    XCTAssertEqual(
      reference.coordinate,
      "30023:9c08bc9679ca77197f3e6a28876b77c5cc4b7a9dd268d9a3cffd7f1eab667cfb:d217013a-c666-4db7-a51a-a1496f3ee833"
    )
    XCTAssertEqual(reference.webURL?.absoluteString, "https://njump.me/\(articleNaddr)")
    XCTAssertEqual(
      NostrAddressLinks.removing(references, from: content),
      "Our update covers the merged change."
    )
  }

  func testArticleFilterSelectsByIdentifier() throws {
    let reference = try XCTUnwrap(NostrAddressReference(rawValue: articleNaddr))
    let json = try XCTUnwrap(reference.filterJSON)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
    )
    XCTAssertEqual(object["kinds"] as? [Int], [30023])
    XCTAssertEqual(object["#d"] as? [String], ["d217013a-c666-4db7-a51a-a1496f3ee833"])
    XCTAssertEqual(object["authors"] as? [String], [reference.publicKey])
  }

  func testArticleCardDataFromEvent() throws {
    let words = Array(repeating: "word", count: 417).joined(separator: " ")
    let object: [String: Any] = [
      "id": String(repeating: "1", count: 64),
      "pubkey": String(repeating: "a", count: 64),
      "created_at": 1_796_735_800,
      "kind": 30023,
      "tags": [
        ["d", "id"],
        ["title", "Less noise in secrets scan reports"],
        ["summary", "Merged PR #171 groups repeated matches."],
        ["published_at", "1796735761"],
      ],
      "content": words,
      "sig": String(repeating: "0", count: 128),
    ]
    let event = try JSONDecoder().decode(
      Event.self,
      from: JSONSerialization.data(withJSONObject: object)
    )
    let article = try XCTUnwrap(NostrArticle(event: event))
    XCTAssertEqual(article.title, "Less noise in secrets scan reports")
    XCTAssertEqual(article.summary, "Merged PR #171 groups repeated matches.")
    XCTAssertEqual(article.readingMinutes, 2)
    XCTAssertEqual(article.publishedAt, Date(timeIntervalSince1970: 1_796_735_761))
  }

  // MARK: - NIP-A0 voice messages

  func testVoiceMessageMetadataFromImeta() throws {
    let url = try XCTUnwrap(URL(string: "https://audio.nostr.build/voice.m4a"))
    let amplitudes = (0..<300).map { String(80 + $0 % 15) }.joined(separator: " ")
    let tags = [
      NostrTag(id: "imeta", values: ["url https://example.com/other.m4a", "duration 9"]),
      NostrTag(id: "imeta", values: ["url \(url.absoluteString)", "duration 54", "waveform \(amplitudes)"]),
    ]

    let metadata = try XCTUnwrap(VoiceMessageMetadata(url: url, tags: tags))
    XCTAssertEqual(metadata.duration, 54)
    XCTAssertEqual(metadata.samples.count, VoiceMessageMetadata.maximumBars)
    XCTAssertTrue(metadata.samples.allSatisfy { $0 >= 0.15 && $0 <= 1 })
  }

  func testVoiceMessageWithoutImetaHasNoMetadata() throws {
    let url = try XCTUnwrap(URL(string: "https://audio.nostr.build/voice.m4a"))
    XCTAssertNil(VoiceMessageMetadata(url: url, tags: []))
  }

  func testAudioLinksAreNotVideo() throws {
    XCTAssertTrue(try XCTUnwrap(URL(string: "https://a.example/voice.m4a")).isAudioType())
    XCTAssertTrue(try XCTUnwrap(URL(string: "https://a.example/song.mp3")).isAudioType())
    XCTAssertFalse(try XCTUnwrap(URL(string: "https://a.example/clip.mp4")).isAudioType())
    XCTAssertFalse(try XCTUnwrap(URL(string: "https://a.example/page")).isAudioType())
  }

  // MARK: - Search identifiers

  func testProfilePublicKeyFromPastedNpubAndNprofile() throws {
    let publicKey = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
    XCTAssertEqual(
      NIP27.profilePublicKey(
        fromToken: "npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6"
      ),
      publicKey
    )
    // NIP-19 example nprofile for the same key.
    XCTAssertEqual(
      NIP27.profilePublicKey(
        fromToken: "nostr:nprofile1qqsrhuxx8l9ex335q7he0f09aej04zpazpl0ne2cgukyawd24mayt8gpp4mhxue69uhhytnc9e3k7mgpz4mhxue69uhkg6nzv9ejuumpv34kytnrdaksjlyr9p"
      ),
      publicKey
    )
    XCTAssertNil(NIP27.profilePublicKey(fromToken: "fiatjaf"))
  }

  func testPastedNoteAndNeventDecodeToEventReferences() throws {
    let nevent = "nevent1qvzqqqqyccpzpwhtschnxxpepmz67hyake9wthdjalq6jld4f3j4qettlgkucp2tqy2hwumn8ghj7un9d3shjtnyv9kh2uewd9hj7qgwwaehxw309ahx7uewd3hkctcqyp3vvm7rkdwc69m3deghfprl7ydftk6rxrts7e8wyzxd3h9vftrk2twdkv0"
    let reference = try XCTUnwrap(NostrEventReference(rawValue: nevent))
    XCTAssertEqual(reference.id, "62c66fc3b35d8d17716e5174847ff11a95db4330d70f64ee208cd8dcac4ac765")
    XCTAssertEqual(reference.kind, 1222)
    XCTAssertNotNil(NostrEventReference(rawValue: "nostr:\(nevent)"))
  }

  // MARK: - NIP-88 polls

  private func pollTags(multiple: Bool = false, endsAt: Int? = 2_000) -> [NostrTag] {
    var tags = [
      NostrTag(id: "option", values: ["a", "Monday"]),
      NostrTag(id: "option", values: ["b", "Tuesday"]),
      NostrTag(id: "option", values: ["c", "Wednesday"]),
      NostrTag(id: "relay", values: ["wss://nostr.mom/"]),
    ]
    if multiple { tags.append(NostrTag(id: "polltype", values: ["multiplechoice"])) }
    if let endsAt { tags.append(NostrTag(id: "endsAt", values: [String(endsAt)])) }
    return tags
  }

  func testPollParsesOptionsTypeEndAndRelays() throws {
    let poll = try XCTUnwrap(
      NostrPoll(id: "p", publicKey: "k", kind: 1068, content: " Trash day? ", tags: pollTags())
    )
    XCTAssertEqual(poll.question, "Trash day?")
    XCTAssertEqual(poll.options.map(\.label), ["Monday", "Tuesday", "Wednesday"])
    XCTAssertFalse(poll.isMultipleChoice)
    XCTAssertEqual(poll.endsAt, Date(timeIntervalSince1970: 2_000))
    XCTAssertEqual(poll.relayHints, ["wss://nostr.mom/"])
    XCTAssertNil(NostrPoll(id: "p", publicKey: "k", kind: 1, content: "", tags: pollTags()))
  }

  func testPollTallyCountsLatestVotePerPersonBeforeTheEnd() throws {
    let poll = try XCTUnwrap(NostrPoll(id: "p", publicKey: "k", kind: 1068, content: "q", tags: pollTags()))
    func vote(_ who: String, _ at: TimeInterval, _ options: [String]) -> NostrPollTally.Response {
      .init(publicKey: who, createdAt: Date(timeIntervalSince1970: at), optionIDs: options)
    }
    let tally = NostrPollTally(
      poll: poll,
      responses: [
        vote("alice", 100, ["a"]),
        vote("alice", 200, ["b"]),  // changed her vote: only this counts
        vote("bob", 150, ["b", "c"]),  // single choice: first option only
        vote("carol", 3_000, ["c"]),  // after the poll ended
        vote("dave", 120, ["zzz"]),  // not an option
      ],
      viewerPublicKey: "BOB"
    )
    XCTAssertEqual(tally.voterCount, 2)
    XCTAssertEqual(tally.votesByOption["b"], 2)
    XCTAssertNil(tally.votesByOption["a"])
    XCTAssertEqual(tally.share(of: "b"), 1)
    XCTAssertEqual(tally.viewerChoices, ["b"])
  }

  func testMultipleChoicePollCountsEveryDistinctOption() throws {
    let poll = try XCTUnwrap(
      NostrPoll(id: "p", publicKey: "k", kind: 1068, content: "q", tags: pollTags(multiple: true, endsAt: nil))
    )
    let tally = NostrPollTally(
      poll: poll,
      responses: [.init(publicKey: "alice", createdAt: Date(), optionIDs: ["a", "c", "a"])],
      viewerPublicKey: nil
    )
    XCTAssertEqual(tally.voterCount, 1)
    XCTAssertEqual(tally.votesByOption, ["a": 1, "c": 1])
  }

  func testPollVoteDraftTagsPollAndChoice() throws {
    let poll = try XCTUnwrap(NostrPoll(id: "p", publicKey: "k", kind: 1068, content: "q", tags: pollTags()))
    let draft = NIP88.response(to: poll, optionIDs: ["b", "c"], relayHint: "wss://nostr.mom/")
    XCTAssertEqual(draft.kind.integerValue, 1018)
    XCTAssertEqual(draft.tags.filter { $0.id == "response" }.map(\.otherInformation), [["b"]])
    XCTAssertEqual(draft.tags.first { $0.id == "e" }?.otherInformation.first, "p")
  }

  // MARK: - Per-key settings

  func testSettingsAreKeptPerKeyAndStartFromDeviceValues() throws {
    let suite = "settings-test-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(2, forKey: "themeMode")  // device-wide value from before

    let coordinator = Coordinator(defaults: defaults, publicKeyHex: "AAAA")
    XCTAssertEqual(coordinator.themeMode, 2, "a key's first use starts from device-wide settings")
    coordinator.setThemeMode(1)
    coordinator.setAccentColor(Coordinator.AccentColorOption.orange.rawValue)
    coordinator.autoplayVideos = false

    coordinator.activateSettings(for: "bbbb")
    XCTAssertEqual(coordinator.themeMode, 2)
    XCTAssertEqual(coordinator.selectedAccentColor, .blue)
    XCTAssertTrue(coordinator.autoplayVideos)

    coordinator.activateSettings(for: "aaaa")
    XCTAssertEqual(coordinator.themeMode, 1)
    XCTAssertEqual(coordinator.selectedAccentColor, .orange)
    XCTAssertFalse(coordinator.autoplayVideos)
    XCTAssertEqual(defaults.integer(forKey: "themeMode"), 2, "device-wide value is untouched")
    XCTAssertEqual(Coordinator(defaults: defaults, publicKeyHex: "aaaa").themeMode, 1, "persisted")
  }

  // MARK: - Feed kinds

  private func signedEvent(kind: Int, content: String, tags: [[String]] = []) throws -> Event {
    let privateKeyHex = String(repeating: "1", count: 64)
    let draft = NostrWriteEventDraft(
      kind: kind == 1 ? .textNote : .custom(kind),
      tags: tags.map { values in
        switch values.count {
        case 2: return EventTag(id: values[0], otherInformation: values[1])
        default: return EventTag(id: values[0], otherInformation: values[1], values[2])
        }
      },
      content: content,
      nips: []
    )
    return try PostEventContent(privateKeyHex: privateKeyHex, draft: draft).event
  }

  func testFeedsAcceptPollsVoiceAndCommentsWithTheirKind() throws {
    let poll = try signedEvent(kind: 1068, content: "Trash day?", tags: [["option", "a", "Mon"], ["option", "b", "Tue"]])
    let pollItem = try XCTUnwrap(FeedItem(networkEvent: poll))
    XCTAssertEqual(pollItem.kind, 1068)
    XCTAssertFalse(pollItem.isReply)
    XCTAssertTrue(FeedEventKind.requested.contains(1068))

    let voice = try signedEvent(kind: 1222, content: "https://example.com/v.m4a")
    XCTAssertEqual(FeedItem(networkEvent: voice)?.kind, 1222)

    let comment = try signedEvent(kind: 1111, content: "Nice", tags: [["A", "30023:abc:d"], ["K", "30023"]])
    XCTAssertNil(FeedItem(networkEvent: comment), "comments are replies: kept out of the home feed")
    let commentItem = try XCTUnwrap(FeedItem(networkEvent: comment, includeReplies: true))
    XCTAssertTrue(commentItem.isReply)
    XCTAssertTrue(ProfileFeedFilter.replies.matches(commentItem))
    XCTAssertTrue(ProfileFeedFilter.all.matches(commentItem))
    XCTAssertFalse(ProfileFeedFilter.posts.matches(commentItem))
  }

  func testRepostOfPollKeepsThePollKind() throws {
    let poll = try signedEvent(kind: 1068, content: "Trash day?", tags: [["option", "a", "Mon"], ["option", "b", "Tue"]])
    let pollJSON = String(decoding: try JSONEncoder().encode(poll), as: UTF8.self)
    let repost = try signedEvent(kind: 16, content: pollJSON, tags: [["e", poll.id], ["k", "1068"]])
    let item = try XCTUnwrap(FeedItem(networkEvent: repost))
    XCTAssertNotNil(item.repost)
    XCTAssertEqual(item.kind, 1068)
    XCTAssertEqual(item.eventId, poll.id)
  }

  func testCachedNoteKeepsKindAndTags() throws {
    let poll = try signedEvent(kind: 1068, content: "Trash day?", tags: [["option", "a", "Mon"], ["option", "b", "Tue"], ["p", "ff"]])
    let item = FeedItem(textNote: RTextNote.create(with: poll))
    XCTAssertEqual(item.kind, 1068)
    XCTAssertEqual(item.tags.filter { $0.id == "option" }.count, 2)
    XCTAssertTrue(item.tags.contains { $0.id == "p" })

    let legacy = RTextNote(eventId: "x", publicKey: "k", content: "hi", createdAt: Date(), taggedHashtagsText: "nostr")
    XCTAssertEqual(FeedItem(textNote: legacy).kind, 1)
    XCTAssertEqual(FeedItem(textNote: legacy).tags, [NostrTag(id: "t", values: ["nostr"])])
  }

  // MARK: - YouTube

  func testYouTubeLinksParseIDStartAndShape() throws {
    func embed(_ link: String) -> YouTubeEmbed? { URL(string: link).flatMap(YouTubeEmbed.init(url:)) }

    XCTAssertEqual(embed("https://www.youtube.com/watch?v=dQw4w9WgXcQ&ab_channel=X")?.videoID, "dQw4w9WgXcQ")
    XCTAssertEqual(embed("https://youtu.be/dQw4w9WgXcQ?t=90")?.startSeconds, 90)
    XCTAssertEqual(embed("https://m.youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s")?.startSeconds, 90)
    XCTAssertEqual(embed("https://music.youtube.com/watch?v=dQw4w9WgXcQ")?.videoID, "dQw4w9WgXcQ")
    XCTAssertEqual(embed("https://www.youtube.com/live/dQw4w9WgXcQ")?.videoID, "dQw4w9WgXcQ")
    let short = try XCTUnwrap(embed("https://youtube.com/shorts/dQw4w9WgXcQ?si=abc"))
    XCTAssertTrue(short.isShort)
    XCTAssertLessThan(short.aspectRatio, 1)

    XCTAssertNil(embed("https://www.youtube.com/@channel"))
    XCTAssertNil(embed("https://www.youtube.com/watch?v=short"))
    XCTAssertNil(embed("https://notyoutube.com/watch?v=dQw4w9WgXcQ"))
    XCTAssertEqual(YouTubeEmbed.seconds(fromTimestamp: "1h2m3s"), 3723)
    XCTAssertNil(YouTubeEmbed.seconds(fromTimestamp: "abc"))
  }

  func testYouTubePlayerUsesPrivacyHostAndStartTime() throws {
    let embed = try XCTUnwrap(URL(string: "https://youtu.be/dQw4w9WgXcQ?t=42").flatMap(YouTubeEmbed.init(url:)))
    let player = embed.playerURL.absoluteString
    XCTAssertTrue(player.hasPrefix("https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ?"))
    XCTAssertTrue(player.contains("start=42"))
    XCTAssertTrue(player.contains("playsinline=1"))
  }

  // MARK: - Addressable event cards

  func testAddressableSummaryReadsAppListingWithBlossomIcon() throws {
    let hash = "623b11a62c3ccc837925a9c7a187dfd3d1b987e5715d92beb44d77e85830092c"
    let event = try signedEvent(
      kind: 35129,
      content: "Write and design self-folding letters, then print them",
      tags: [["d", "letter-forge"], ["title", "Letter Forge"], ["icon", hash, "image/png"], ["server", "https://cdn.hzrd149.com"]]
    )
    let summary = NostrAddressableSummary(event: event)
    XCTAssertEqual(summary.kindLabel, "App")
    XCTAssertEqual(summary.title, "Letter Forge")
    XCTAssertEqual(summary.summary, "Write and design self-folding letters, then print them")
    XCTAssertEqual(summary.imageURL?.absoluteString, "https://cdn.hzrd149.com/\(hash)")
  }

  func testAddressableSummaryFallsBackToAltAndJSONMetadata() throws {
    let unknown = try signedEvent(kind: 37777, content: "", tags: [["d", "x"], ["alt", "A custom thing"]])
    let unknownSummary = NostrAddressableSummary(event: unknown)
    XCTAssertEqual(unknownSummary.kindLabel, "A custom thing")
    XCTAssertEqual(unknownSummary.title, "A custom thing")

    let handler = try signedEvent(
      kind: 31990,
      content: #"{"name":"Cool App","about":"Does things","picture":"https://example.com/p.png"}"#,
      tags: [["d", "app"]]
    )
    let handlerSummary = NostrAddressableSummary(event: handler)
    XCTAssertEqual(handlerSummary.title, "Cool App")
    XCTAssertEqual(handlerSummary.summary, "Does things")
    XCTAssertEqual(handlerSummary.imageURL?.absoluteString, "https://example.com/p.png")
  }

  func testContentFindsEveryAddressKindNotOnlyArticles() {
    let content = "Built a tool nostr:naddr1qvzqqqyf8ypzqfngzhsvjggdlgeycm96x4emzjlwf8dyyzdfg4hefp89zpkdgz99qythwumn8ghj7un9d3shjtnwv9c8qmr9wsh8xmmeqy28wumn8ghj7un9d3shjtnyv9kh2uewd9hsz9thwden5te0wfjkccte9ejxjar5duh8qatzqyt8wumn8ghj7un9d3shjtnswf5k6ctv9ehx2aqpz4mhxue69uhhyetvv9ujumn0wd68ytnrdaksqrrvv468getj94nx7un8v5zjgtte"
    let references = NostrAddressLinks.addressReferences(in: content, limit: 2)
    XCTAssertEqual(references.map(\.kind), [35129])
    XCTAssertEqual(references.first?.identifier, "letter-forge")
    XCTAssertEqual(NostrAddressLinks.removing(references, from: content), "Built a tool")
  }

  // MARK: - NIP-22 comments without kind tags

  func testCommentWithoutRootKindTagStillParses() throws {
    let root = String(repeating: "a", count: 64)
    let parent = String(repeating: "b", count: 64)
    let event = try signedEvent(
      kind: 1111,
      content: "reply",
      tags: [["E", root, "wss://example.com/"], ["e", parent, "", String(repeating: "c", count: 64)], ["k", "1111"]]
    )
    let item = try XCTUnwrap(ThreadItem(event: event))
    XCTAssertEqual(item.root, .event(id: root, kind: 1, publicKey: nil, relayHints: ["wss://example.com/"]))
    XCTAssertEqual(item.parent?.nostrKind, 1111)
  }

  func testCommentScopeKindsInference() {
    func kinds(_ tags: [[String]]) -> (String?, String?) {
      let k = NIP22ThreadStrategy.scopeKinds(in: tags.map { NostrTag(id: $0[0], values: Array($0.dropFirst())) })
      return (k.root, k.parent)
    }
    let id = String(repeating: "a", count: 64)
    // Top-level comment on a root: one kind tag covers both.
    XCTAssertTrue(kinds([["E", id], ["e", id], ["K", "20"]]) == ("20", "20"))
    XCTAssertTrue(kinds([["E", id], ["e", id], ["k", "20"]]) == ("20", "20"))
    // Address scopes carry their kind in the coordinate.
    XCTAssertTrue(kinds([["A", "30023:\(id):x"], ["a", "30023:\(id):x"]]) == ("30023", "30023"))
    // External scopes need explicit kinds.
    XCTAssertTrue(kinds([["I", "https://x"], ["i", "https://x"]]) == (nil, nil))
    // Explicit tags win.
    XCTAssertTrue(kinds([["E", id], ["e", "b"], ["K", "30"], ["k", "1111"]]) == ("30", "1111"))
  }

  func testNoteThreadIncludesNIP22CommentsAsDirectReplies() throws {
    let note = String(repeating: "a", count: 64)
    let target = ThreadTarget(focused: .event(id: note, kind: 1, publicKey: nil, relayHints: []))
    XCTAssertEqual(target.commentProtocol, .nip10)
    let strategy = ThreadProtocolStrategies.strategy(for: target)
    XCTAssertEqual(try strategy.replyQuery(for: target, cursor: nil, limit: 10).eventKinds, [1, 1111])

    let direct = try XCTUnwrap(ThreadItem(event: signedEvent(
      kind: 1111, content: "top", tags: [["E", note], ["K", "1"], ["e", note], ["k", "1"]]
    )))
    XCTAssertTrue(strategy.isDirectChild(direct, of: target))

    let nested = try XCTUnwrap(ThreadItem(event: signedEvent(
      kind: 1111, content: "nested", tags: [["E", note], ["e", String(repeating: "b", count: 64)], ["k", "1111"]]
    )))
    XCTAssertFalse(strategy.isDirectChild(nested, of: target))
  }

  func testReplyTreeNestsDescendantsDepthFirst() throws {
    let root = String(repeating: "0", count: 64)
    func comment(_ parent: String, _ content: String) throws -> ThreadItem {
      let tags = parent == root
        ? [["E", root], ["K", "1"], ["e", root], ["k", "1"]]
        : [["E", root], ["K", "1"], ["e", parent], ["k", "1111"]]
      return try XCTUnwrap(ThreadItem(event: signedEvent(kind: 1111, content: content, tags: tags)))
    }
    let a = try comment(root, "a")
    let b = try comment(root, "b")
    let a1 = try comment(a.id, "a1")
    let a2 = try comment(a.id, "a2")
    let a1x = try comment(a1.id, "a1x")
    let hidden = try comment(b.id, "hidden")
    let underHidden = try comment(hidden.id, "under")

    let nodes = ThreadReplyTree.flatten(
      topLevel: [a, b],
      events: [a1, a2, a1x, hidden, underHidden, a],
      include: { $0.id != hidden.id }
    )
    // Same timestamp: siblings fall back to id order.
    let children = [a1, a2].sorted { $0.id < $1.id }.map(\.content)
    let expected = children[0] == "a1" ? ["a", "a1", "a1x", "a2", "b"] : ["a", "a2", "a1", "a1x", "b"]
    XCTAssertEqual(nodes.map(\.item.content), expected)
    XCTAssertEqual(nodes.map(\.depth), expected.map { ["a": 0, "b": 0, "a1": 1, "a2": 1, "a1x": 2][$0]! })
    let byContent = Dictionary(uniqueKeysWithValues: nodes.map { ($0.item.content, $0) })
    XCTAssertEqual(byContent["a"]?.hasReplies, true)
    XCTAssertEqual(byContent["b"]?.hasReplies, false, "Its only reply is hidden")
    XCTAssertEqual(byContent["a1x"]?.isLastSibling, true)
    XCTAssertEqual(byContent["a1"]?.isLastSibling, expected.last(where: { $0.hasPrefix("a") && $0.count == 2 }) == "a1")
    // a1x's parent a1 is followed by a2 only when a1 comes first.
    XCTAssertEqual(byContent["a1x"]?.ancestorsContinue, [!(byContent["a1"]?.isLastSibling ?? true)])
  }

  func testThreadQueriesCoverRepliesAndComments() {
    let id = String(repeating: "a", count: 64)
    let queries = ThreadReplyTree.queries(for: .event(id: id, kind: 1, publicKey: nil, relayHints: []), limit: 5)
    XCTAssertEqual(queries.map(\.indexedTag), ["e", "E"])
    XCTAssertEqual(queries.map(\.eventKinds), [[1], [1111, 1244]])
    let article = ThreadReplyTree.queries(
      for: .address(coordinate: "30023:\(id):x", eventID: nil, kind: 30023, publicKey: nil, relayHints: []), limit: 5)
    XCTAssertEqual(article.map(\.indexedTag), ["A"])
  }

  // MARK: - Stored key profile refresh

  private func metadataEvent(author: String, name: String, at timestamp: Int, kind: Int = 0) throws -> Event {
    let json = """
    {"id":"\(String(repeating: "0", count: 63))\(timestamp % 10)","pubkey":"\(author)","created_at":\(timestamp),"kind":\(kind),"tags":[],"content":"{\\"name\\":\\"\(name)\\"}","sig":"\(String(repeating: "0", count: 128))"}
    """
    return try JSONDecoder().decode(Event.self, from: Data(json.utf8))
  }

  func testStoredKeyRefreshKeepsNewestMetadataPerStoredAuthor() throws {
    let alice = String(repeating: "a", count: 64)
    let bob = String(repeating: "b", count: 64)
    let stranger = String(repeating: "c", count: 64)
    let events = [
      try metadataEvent(author: alice, name: "old", at: 100),
      try metadataEvent(author: alice, name: "new", at: 200),
      try metadataEvent(author: bob, name: "bob", at: 150),
      try metadataEvent(author: stranger, name: "x", at: 300),
      try metadataEvent(author: bob, name: "note", at: 400, kind: 1),
    ]
    let latest = AuthorProfileRefresher.latestMetadata(in: events, authors: [alice, bob])
    let byAuthor = Dictionary(uniqueKeysWithValues: latest.map { ($0.publicKey, $0.createdAt.timestamp) })
    XCTAssertEqual(byAuthor, [alice: 200, bob: 150])
  }

  func testStoredKeyRefreshCooldown() {
    let key = String(repeating: "a", count: 64)
    let now = Date()
    XCTAssertTrue(AuthorProfileRefresher.isDue(key, lastRefreshAt: [:], now: now, force: false))
    let recent = [key: now.addingTimeInterval(-60)]
    XCTAssertFalse(AuthorProfileRefresher.isDue(key, lastRefreshAt: recent, now: now, force: false))
    XCTAssertTrue(AuthorProfileRefresher.isDue(key, lastRefreshAt: recent, now: now, force: true))
    let stale = [key: now.addingTimeInterval(-AuthorProfileRefresher.cooldown - 1)]
    XCTAssertTrue(AuthorProfileRefresher.isDue(key, lastRefreshAt: stale, now: now, force: false))
  }

  func testDisplayNamesAllowSpacesPunctuationAndEmoji() {
    for name in ["Leo Wandersleb", "Jack 🌱", "fiatjaf", "Dr. Nostr", "日本語"] {
      XCTAssertTrue(name.isValidName(), name)
    }
    for name in ["", "   ", "\u{200B}\u{200D}", "\n\t"] {
      XCTAssertFalse(name.isValidName(), name.debugDescription)
    }
    XCTAssertTrue("leo_w".isValidUsername())
    XCTAssertFalse("Leo Wandersleb".isValidUsername())
  }

  func testNotesLinkingCustomSchemeURIsAreNotEncodedData() {
    let content = "1692. Myself\n\nhtree://nhash1qqsfhmyh6rmela8esm9wjr4yv5k60yk48mt6rmh264tc7fn9570qxnq9yyqasrsxzatlgexxljuxqtrykqt39lrlnxjzsjzqwc9mszd6fm9lgsg09w5kl/1692-01.jpg"
    XCTAssertTrue(TextNoteFeedPolicy.accepts(content: content))
    let dump = String(repeating: "QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo0NTY3ODkw", count: 4)
    XCTAssertFalse(TextNoteFeedPolicy.accepts(content: dump))
  }

  @MainActor
  func testVoicePlaybackFailureClassification() {
    func av(_ code: AVError.Code) -> NSError { NSError(domain: AVFoundationErrorDomain, code: code.rawValue) }
    XCTAssertEqual(VoiceMessagePlaybackFailure(error: av(.fileFormatNotRecognized)), .unsupportedFormat)
    XCTAssertEqual(VoiceMessagePlaybackFailure(error: av(.decoderNotFound)), .unsupportedFormat)
    XCTAssertEqual(VoiceMessagePlaybackFailure(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)), .offline)
    // AVPlayer wraps the cause: an HTTP 404 under a generic AVFoundation error.
    let wrapped404 = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.unknown.rawValue, userInfo: [
      NSUnderlyingErrorKey: NSError(domain: "CoreMediaErrorDomain", code: -12938)
    ])
    XCTAssertEqual(VoiceMessagePlaybackFailure(error: wrapped404), .unavailable)
    XCTAssertEqual(VoiceMessagePlaybackFailure(error: nil), .failed)
    XCTAssertFalse(VoiceMessagePlaybackFailure.unsupportedFormat.canRetry)
    XCTAssertTrue(VoiceMessagePlaybackFailure.offline.canRetry)
  }

  func testTokensInsideURLsBelongToTheURL() {
    let naddr = "naddr1qq2kummnw3ez6etkv4h8gtt90pcxcctfdejhyqgdwaehxw309ahx7uewd3hkcqgkwaehxw309aex2mrp0yh8qunfd4skctnwv46qygz3ck0t63ugqun3auct5uzttw9x0r7ktkm93mwtsksskwf67rgd05psgqqq3yaqnt6mfq"
    let content = "Check it https://nostrapps.com/#space=space-4&app=\(naddr) and #nostr\n\nnostr:\(naddr)"
    // Only the standalone naddr is a reference; the one in the URL is not.
    XCTAssertEqual(NostrAddressLinks.matches(in: content).count, 1)
    XCTAssertEqual(NostrAddressLinks.removing(NostrAddressLinks.addressReferences(in: content, limit: 4), from: content),
      "Check it https://nostrapps.com/#space=space-4&app=\(naddr) and #nostr")
    // `#space` in the fragment is not a hashtag.
    XCTAssertEqual(NIP24.hashtagTags(in: content).map(\.otherInformation), [["nostr"]])
    XCTAssertEqual(NostrEventLinks.matches(in: "https://x.com/?e=nevent1qqsxaz4w6nrq88z6ss7n6r5063ufuuc2kuy2x59c3zwytun3d94x2kszyp02geyqgka3lu3zv4wa6dhxmnkacs6epsnqjrzgd0hn3m69pkjm6qcyqqqqqqg30mlyj").count, 0)
  }

  func testThreadQueryFilterJSON() throws {
    let query = ThreadRelayQuery(eventKinds: [1, 1111], indexedTag: "e", indexedValue: "abc", until: 42, limit: 500)
    let json = try XCTUnwrap(query.filterJSON)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    XCTAssertEqual(object["kinds"] as? [Int], [1, 1111])
    XCTAssertEqual(object["#e"] as? [String], ["abc"])
    XCTAssertEqual(object["until"] as? Int, 42)
    XCTAssertEqual(object["limit"] as? Int, 500)
  }
}
