import XCTest
import NostrKit
@testable import a

final class LinkPreviewTests: XCTestCase {
  @MainActor
  func testFullscreenMediaPresenterKeepsItsItemUntilExplicitDismissal() throws {
    let presenter = EventMediaPresenter()
    let url = try XCTUnwrap(URL(string: "https://cdn.example.com/photo.jpg"))
    let item = EventFullscreenMediaItem.image(url: url)

    presenter.present(item)
    XCTAssertEqual(presenter.item, item)

    presenter.dismiss()
    XCTAssertNil(presenter.item)
  }

  func testFullscreenMediaSwipePagesSideways() {
    func step(_ width: CGFloat, _ height: CGFloat) -> Int {
      let translation = CGSize(width: width, height: height)
      return EventMediaPagingPolicy.pageStep(
        translation: translation, predictedEndTranslation: translation, width: 400)
    }

    XCTAssertEqual(step(-150, 10), 1)
    XCTAssertEqual(step(150, 10), -1)
    XCTAssertEqual(step(-40, 0), 0)
    XCTAssertEqual(step(-150, -200), 0)
  }

  func testFullscreenMediaDismissalRequiresAnUpwardIntent() {
    XCTAssertEqual(
      EventMediaDismissalPolicy.upwardDistance(
        for: CGSize(width: 12, height: -80)
      ),
      80
    )
    XCTAssertEqual(
      EventMediaDismissalPolicy.upwardDistance(
        for: CGSize(width: 90, height: -70)
      ),
      0
    )
    XCTAssertEqual(
      EventMediaDismissalPolicy.upwardDistance(
        for: CGSize(width: 0, height: 80)
      ),
      0
    )
  }

  func testFullscreenMediaDismissalAcceptsDistanceOrProjectedVelocity() {
    XCTAssertTrue(
      EventMediaDismissalPolicy.shouldDismiss(
        translation: CGSize(width: 8, height: -130),
        predictedEndTranslation: CGSize(width: 10, height: -150)
      )
    )
    XCTAssertTrue(
      EventMediaDismissalPolicy.shouldDismiss(
        translation: CGSize(width: 4, height: -48),
        predictedEndTranslation: CGSize(width: 18, height: -260)
      )
    )
    XCTAssertFalse(
      EventMediaDismissalPolicy.shouldDismiss(
        translation: CGSize(width: 4, height: -80),
        predictedEndTranslation: CGSize(width: 280, height: -210)
      )
    )
  }

  func testFullscreenMediaZoomClampsScaleAndPanToTheViewport() {
    XCTAssertEqual(EventMediaZoomPolicy.clampedScale(0.5), 1)
    XCTAssertEqual(EventMediaZoomPolicy.clampedScale(2.5), 2.5)
    XCTAssertEqual(EventMediaZoomPolicy.clampedScale(8), 4)

    let viewport = CGSize(width: 300, height: 600)
    XCTAssertEqual(
      EventMediaZoomPolicy.clampedOffset(
        CGSize(width: 500, height: -900),
        viewportSize: viewport,
        scale: 2
      ),
      CGSize(width: 150, height: -300)
    )
    XCTAssertEqual(
      EventMediaZoomPolicy.clampedOffset(
        CGSize(width: 50, height: 50),
        viewportSize: viewport,
        scale: 1
      ),
      CGSize.zero
    )
  }

  func testDisplayContentTrimsOnlyBoundaryWhitespace() {
    let content = "\n\t  First  line\n\nSecond line   \n\n"

    XCTAssertEqual(
      NostrInlineText.displayContent(content),
      "First  line\n\nSecond line"
    )
  }

  func testReadMoreDependsOnRenderedTruncationInsteadOfCharacterCount() {
    XCTAssertFalse(
      EventTextExpansionPolicy.isTruncated(fullHeight: 48, collapsedHeight: 48)
    )
    XCTAssertTrue(
      EventTextExpansionPolicy.isTruncated(fullHeight: 180, collapsedHeight: 128)
    )
  }

  func testRemovingTrailingImageLinkDoesNotLeaveBlankLinesAfterEventText() throws {
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "\nCaption\n\nhttps://cdn.example.com/photo.jpg\n\n"
    )

    XCTAssertEqual(presentation.imageUrls.count, 1)
    let visibleContent = try XCTUnwrap(presentation.contentWithoutImageLinks)
    XCTAssertEqual(String(visibleContent.characters), "Caption")
  }

  func testPostsShowMarkdownAsWrittenSoNoLinkHidesItsAddress() throws {
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "**Pay** at [mybank.com](https://other.example.com)."
    )

    let visible = try XCTUnwrap(presentation.contentFormatted)
    XCTAssertEqual(
      String(visible.characters), "**Pay** at [mybank.com](https://other.example.com)."
    )
    XCTAssertEqual(
      visible.runs.compactMap(\.link).map(\.absoluteString), ["https://other.example.com"]
    )
  }

  func testRenderedVideoLinkIsRemovedFromVisiblePostText() throws {
    let videoURL = try XCTUnwrap(URL(string: "https://cdn.example.com/clip.mp4"))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "Watch this\n\n\(videoURL.absoluteString)"
    )

    XCTAssertEqual(presentation.videoUrl, videoURL)
    let visibleContent = try XCTUnwrap(presentation.contentWithoutImageLinks)
    XCTAssertEqual(String(visibleContent.characters), "Watch this")
  }

  func testVideoTypeDetectionSupportsCommonMovieExtensionsAndSignedURLs() throws {
    let signedVideo = try XCTUnwrap(
      URL(string: "https://cdn.example.com/clip.m4v?token=abc123")
    )
    let playlist = try XCTUnwrap(URL(string: "https://cdn.example.com/live/index.m3u8"))

    XCTAssertTrue(signedVideo.isVideoType())
    XCTAssertTrue(playlist.isVideoType())
  }

  func testRenderedExtensionlessVideoUsesNIP92MIMEType() throws {
    let videoURL = try XCTUnwrap(URL(string: "https://cdn.example.com/media/opaque-id"))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "Watch this\n\n\(videoURL.absoluteString)",
      tags: [
        NostrTag(
          id: "imeta",
          values: [
            "url \(videoURL.absoluteString)",
            "m video/mp4; codecs=avc1",
            "dim 1920x1080",
          ]
        )
      ]
    )

    XCTAssertEqual(presentation.videoUrl, videoURL)
    XCTAssertNil(presentation.linkPreview)
    let visibleContent = try XCTUnwrap(presentation.contentWithoutImageLinks)
    XCTAssertEqual(String(visibleContent.characters), "Watch this")
  }

  func testRenderedOpaqueNonVideoURLIsNotMisclassifiedFromMetadata() throws {
    let pageURL = try XCTUnwrap(URL(string: "https://example.com/resource/opaque-id"))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: pageURL.absoluteString,
      tags: [
        NostrTag(
          id: "imeta",
          values: ["url \(pageURL.absoluteString)", "m application/pdf"]
        )
      ]
    )

    XCTAssertNil(presentation.videoUrl)
    XCTAssertEqual(presentation.linkPreview?.sourceURL, pageURL)
    let visible = try XCTUnwrap(presentation.contentWithoutImageLinks)
    XCTAssertEqual(String(visible.characters), "example.com/resou…")
    XCTAssertEqual(visible.runs.first?.link, pageURL)
  }

  func testProfileMentionRendersResolvedDisplayNameAndKeepsProfileLink() throws {
    let publicKey = String(repeating: "a", count: 64)
    let npub = try XCTUnwrap(bech32_pubkey(publicKey))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "Hello nostr:\(npub)"
    )
    let content = try XCTUnwrap(presentation.contentFormatted)

    let resolved = NostrInlineText.resolvingProfileMentions(
      in: content,
      displayNamesByPublicKey: [publicKey: "Alice"]
    )

    XCTAssertEqual(String(resolved.characters), "Hello @Alice")
    let mentionLink = try XCTUnwrap(resolved.runs.compactMap(\.link).first)
    XCTAssertEqual(NostrInlineText.profilePublicKey(from: mentionLink), publicKey)
  }

  func testUnresolvedProfileMentionUsesCompactNpubFallback() throws {
    let publicKey = String(repeating: "b", count: 64)
    let npub = try XCTUnwrap(bech32_pubkey(publicKey))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "Hello @\(npub)"
    )
    let content = try XCTUnwrap(presentation.contentFormatted)

    let resolved = NostrInlineText.resolvingProfileMentions(
      in: content,
      displayNamesByPublicKey: [:]
    )
    let visibleText = String(resolved.characters)

    XCTAssertTrue(visibleText.hasPrefix("Hello @npub"))
    XCTAssertFalse(visibleText.contains(npub))
    XCTAssertEqual(
      NostrInlineText.profilePublicKey(from: try XCTUnwrap(resolved.runs.compactMap(\.link).first)),
      publicKey
    )
  }

  func testNIP92DimensionsReserveTheAttachmentAspectRatioBeforeDownload() throws {
    let url = try XCTUnwrap(URL(string: "https://cdn.example.com/portrait.jpg"))
    let tags = [
      NostrTag(
        id: "imeta",
        values: [
          "url \(url.absoluteString)",
          "m image/jpeg",
          "dim 1206x2622",
        ]
      )
    ]

    let dimensions = try XCTUnwrap(NIP92MediaMetadata.dimensionsByURL(from: tags)[url])

    XCTAssertEqual(dimensions.width, 1206)
    XCTAssertEqual(dimensions.height, 2622)
    XCTAssertEqual(dimensions.aspectRatio, 1206.0 / 2622.0, accuracy: 0.0001)
  }

  func testRenderCacheDoesNotReuseDimensionlessPresentationForMetadataEvent() throws {
    let id = UUID().uuidString
    let url = try XCTUnwrap(URL(string: "https://cdn.example.com/photo.jpg"))
    let content = url.absoluteString

    let withoutMetadata = EventRenderCache.shared.rendered(id: id, content: content)
    let withMetadata = EventRenderCache.shared.rendered(
      id: id,
      content: content,
      tags: [NostrTag(id: "imeta", values: ["url \(content)", "dim 1600x900"])]
    )

    XCTAssertNil(withoutMetadata.aspectRatio(for: url))
    let aspectRatio = try XCTUnwrap(withMetadata.aspectRatio(for: url))
    XCTAssertEqual(aspectRatio, CGFloat(16.0 / 9.0), accuracy: 0.0001)
  }

  func testNIP92DimensionsIgnoreMalformedOrIncompleteMetadata() throws {
    let validURL = try XCTUnwrap(URL(string: "https://cdn.example.com/valid.jpg"))
    let tags = [
      NostrTag(id: "imeta", values: ["url https://cdn.example.com/missing.jpg"]),
      NostrTag(id: "imeta", values: ["url https://cdn.example.com/zero.jpg", "dim 0x900"]),
      NostrTag(id: "imeta", values: ["url \(validURL.absoluteString)", "dim 900X1200"]),
    ]

    let dimensions = NIP92MediaMetadata.dimensionsByURL(from: tags)

    XCTAssertEqual(dimensions.count, 1)
    XCTAssertEqual(dimensions[validURL], EventMediaDimensions(width: 900, height: 1200))
  }

  func testMediaLayoutBoundsUntrustedExtremeDimensions() {
    XCTAssertEqual(EventMediaDimensions(width: 1, height: 10_000).aspectRatio, 2.0 / 5.0)
    XCTAssertEqual(EventMediaDimensions(width: 10_000, height: 1).aspectRatio, 5.0 / 2.0)
    XCTAssertEqual(
      EventMediaLayout.sanitizedAspectRatio(.infinity),
      EventMediaLayout.fallbackAspectRatio
    )
  }

  func testSeveralPicturesAndVideosKeepTheirOrderForTheCarousel() throws {
    let first = try XCTUnwrap(URL(string: "https://cdn.example.com/one.mp4"))
    let second = try XCTUnwrap(URL(string: "https://cdn.example.com/two.jpg"))
    let third = try XCTUnwrap(URL(string: "https://cdn.example.com/three.mp4"))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "\(first) \(second) \(third)"
    )

    XCTAssertEqual(presentation.mediaItems, [.video(first), .image(second), .video(third)])
    XCTAssertFalse(presentation.hasText)
  }

  func testCarouselItemWidthFollowsTheShapeWithinLimits() {
    let height = EventMediaLayout.carouselHeight
    XCTAssertEqual(EventMediaLayout.carouselItemWidth(aspectRatio: 1), height)
    XCTAssertEqual(EventMediaLayout.carouselItemWidth(aspectRatio: 5 / 2), height * 4 / 3)
    XCTAssertEqual(EventMediaLayout.carouselItemWidth(aspectRatio: 2 / 5), height * 9 / 16)
  }

  func testAutoplayPicksTheLeadingVideoOfACarousel() {
    let viewport = CGRect(x: 0, y: 0, width: 400, height: 800)
    let winner = EventVideoAutoplayPolicy.winner(
      candidates: [
        .init(id: "second", frame: CGRect(x: 190, y: 300, width: 128, height: 228)),
        .init(id: "first", frame: CGRect(x: 54, y: 300, width: 128, height: 228)),
      ],
      viewport: viewport,
      currentID: nil,
      userPausedID: nil,
      manualID: nil
    )

    XCTAssertEqual(winner, "first")
  }

  func testTallMediaIsNarrowedToTheHeightLimit() {
    let width = EventMediaLayout.maximumWidth(aspectRatio: 9.0 / 16.0)
    XCTAssertEqual(width, EventMediaLayout.maximumHeight * 9.0 / 16.0, accuracy: 0.0001)
  }

  func testLoadedMediaAspectRatioIsReusedWhenFeedCellIsRecreated() throws {
    let url = try XCTUnwrap(URL(string: "https://cdn.example.com/landscape.jpg?\(UUID())"))

    let recorded = EventMediaAspectRatioCache.shared.record(
      size: CGSize(width: 1_920, height: 1_080),
      for: url
    )

    XCTAssertEqual(try XCTUnwrap(recorded), 16.0 / 9.0, accuracy: 0.0001)
    XCTAssertEqual(
      try XCTUnwrap(EventMediaAspectRatioCache.shared.aspectRatio(for: url)),
      16.0 / 9.0,
      accuracy: 0.0001
    )
  }

  func testMediaAspectRatioCacheKeepsThePictureOwnShapeBesideTheFrameShape() throws {
    let wide = try XCTUnwrap(URL(string: "https://cdn.example.com/panorama.webp?\(UUID())"))
    let unseen = try XCTUnwrap(URL(string: "https://cdn.example.com/unseen.webp?\(UUID())"))

    EventMediaAspectRatioCache.shared.record(size: CGSize(width: 4_000, height: 1_000), for: wide)

    // The frame stays inside what the feed allows; the picture is still drawn at
    // its own shape inside it, so a cropped panorama is never stretched.
    XCTAssertEqual(
      try XCTUnwrap(EventMediaAspectRatioCache.shared.aspectRatio(for: wide)), 5.0 / 2.0,
      accuracy: 0.0001)
    XCTAssertEqual(
      try XCTUnwrap(EventMediaAspectRatioCache.shared.naturalAspectRatio(for: wide)), 4.0,
      accuracy: 0.0001)
    XCTAssertNil(EventMediaAspectRatioCache.shared.naturalAspectRatio(for: unseen))
    XCTAssertNil(EventMediaAspectRatioCache.shared.record(size: .zero, for: unseen))
    XCTAssertNil(EventMediaAspectRatioCache.shared.naturalAspectRatio(for: unseen))
  }

  func testEventReferenceIsExtractedFromPostContentAndRemovedFromVisibleText() throws {
    let reference = NostrEventReference(
      id: String(repeating: "a", count: 64),
      relayHints: ["wss://relay.example"],
      kind: 1,
      publicKey: String(repeating: "b", count: 64)
    )
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "The triangles bot is back!\n\(reference.canonicalLink)"
    )

    XCTAssertEqual(presentation.eventReference, reference)
    let visibleText = try XCTUnwrap(
      presentation.contentWithoutImageLinks ?? presentation.contentFormatted
    )
    XCTAssertEqual(String(visibleText.characters), "The triangles bot is back!")
  }

  func testStandaloneEventReferenceLeavesNoRawLinkInVisibleText() {
    let reference = NostrEventReference(id: String(repeating: "c", count: 64))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: reference.canonicalLink
    )

    XCTAssertEqual(presentation.eventReference, reference)
    let visibleText = (presentation.contentWithoutImageLinks ?? presentation.contentFormatted)
      .map { String($0.characters) } ?? ""
    XCTAssertTrue(visibleText.isEmpty)
  }

  func testEveryDistinctEventReferenceBecomesATypedEmbed() {
    let first = NostrEventReference(id: String(repeating: "d", count: 64))
    let second = NostrEventReference(id: String(repeating: "e", count: 64))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "First \(first.canonicalLink) second \(second.canonicalLink) again \(first.canonicalLink)"
    )

    XCTAssertEqual(presentation.eventReferences, [first, second])
    let visibleText = (presentation.contentWithoutImageLinks ?? presentation.contentFormatted)
      .map { String($0.characters) } ?? ""
    XCTAssertFalse(visibleText.contains("note1"))
  }

  func testEventReferencePresentationCapKeepsOverflowReferenceVisible() {
    let references = (0..<4).map { index in
      NostrEventReference(id: String(repeating: String(index + 1), count: 64))
    }
    let content = references.map(\.canonicalLink).joined(separator: " ")
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: content
    )

    XCTAssertEqual(
      presentation.eventReferences,
      Array(references.prefix(EventContentParser.maximumEventReferences))
    )
    let visibleText = (presentation.contentWithoutImageLinks ?? presentation.contentFormatted)
      .map { String($0.characters) } ?? ""
    XCTAssertTrue(visibleText.contains(references[3].canonicalLink))
  }

  func testYouTubeLinksProduceTypedEmbedsWithStartTimeAndShape() throws {
    let regularURL = try XCTUnwrap(
      URL(string: "https://music.youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s")
    )
    let regular = try XCTUnwrap(YouTubeEmbed(url: regularURL))
    XCTAssertEqual(regular.videoID, "dQw4w9WgXcQ")
    XCTAssertEqual(regular.startSeconds, 90)
    XCTAssertFalse(regular.isShort)
    XCTAssertTrue(regular.playerURL.absoluteString.contains("start=90"))

    let shortURL = try XCTUnwrap(
      URL(string: "https://youtube.com/shorts/dQw4w9WgXcQ")
    )
    let short = try XCTUnwrap(YouTubeEmbed(url: shortURL))
    XCTAssertTrue(short.isShort)
    XCTAssertLessThan(short.aspectRatio, 1)
    XCTAssertNil(YouTubeEmbed(url: try XCTUnwrap(URL(string: "https://notyoutube.com/watch?v=dQw4w9WgXcQ"))))
  }

  func testEventPresentationUsesYouTubeEmbedInsteadOfGenericLinkPreview() throws {
    let url = "https://youtu.be/dQw4w9WgXcQ?t=42"
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "Watch \(url)"
    )

    XCTAssertEqual(presentation.youTube?.videoID, "dQw4w9WgXcQ")
    XCTAssertEqual(presentation.youTube?.startSeconds, 42)
    XCTAssertNil(presentation.linkPreview)
  }

  func testQuotePostIncludesNIP18QTagWithoutBecomingAReply() {
    let target = NIP18.QuoteTarget(
      eventID: String(repeating: "a", count: 64),
      publicKey: String(repeating: "b", count: 64),
      eventKind: 1,
      relayHint: "wss://relay.example"
    )
    let reference = NostrEventReference(
      id: target.eventID,
      relayHints: ["wss://relay.example"],
      kind: target.eventKind,
      publicKey: target.publicKey
    )
    let draft = NIP01.textNote(
      content: "Worth reading\n\n\(reference.canonicalLink)",
      quoteTarget: target
    )

    XCTAssertEqual(draft.kind.integerValue, 1)
    XCTAssertTrue(draft.nips.contains(.nip18))
    XCTAssertEqual(
      draft.tags.first(where: { $0.id == "q" })?.otherInformation,
      [target.eventID, "wss://relay.example", target.publicKey]
    )
    XCTAssertFalse(draft.tags.contains(where: { $0.id == "e" }))
  }

  func testDetectsAnyWebLink() throws {
    let links = [
      "https://suno.com/s/kQeaXxP76ZiOUKda",
      "https://open.spotify.com/intl-es/track/04d5HIcQX6zH5MMqffXOon?si=share",
      "https://example.com/story?id=42&source=nostr#comments"
    ]

    for value in links {
      let url = try XCTUnwrap(URL(string: value))
      let descriptor = try XCTUnwrap(LinkPreviewDescriptor.detect(url: url))
      XCTAssertEqual(descriptor.sourceURL, url)
    }
  }

  func testRejectsNonWebLinks() throws {
    let links = [
      "nostr:note1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq",
      "mailto:hello@example.com",
      "file:///tmp/audio.mp3"
    ]

    for value in links {
      let url = try XCTUnwrap(URL(string: value))
      XCTAssertNil(LinkPreviewDescriptor.detect(url: url))
    }
  }

  func testPageMetadataPrefersOpenGraphAndResolvesRelativeArtwork() throws {
    let baseURL = try XCTUnwrap(URL(string: "https://example.com/posts/42"))
    let html = """
      <!doctype html><html><head>
      <title>Plain &amp; boring</title>
      <META content='Open &quot;Graph&quot; &#8211; title' property="og:title">
      <meta name="twitter:title" content="Twitter title">
      <meta property="og:image" content="/images/cover.jpg?w=1200&amp;h=630">
      <link rel="apple-touch-icon" sizes="180x180" href="/touch.png">
      <link rel="icon" href="/favicon.ico">
      </head><body><meta property="og:title" content="Body title"></body></html>
      """

    let metadata = LinkPreviewPageMetadata.parse(html: html, baseURL: baseURL)

    XCTAssertEqual(metadata.title, "Open \"Graph\" \u{2013} title")
    XCTAssertEqual(metadata.imageURL?.absoluteString, "https://example.com/images/cover.jpg?w=1200&h=630")
    XCTAssertEqual(metadata.iconURL?.absoluteString, "https://example.com/touch.png")
  }

  func testPageMetadataFallsBackToTheDocumentTitleAndIgnoresNonWebArtwork() throws {
    let baseURL = try XCTUnwrap(URL(string: "https://example.com"))
    let html = """
      <head><title>
        Only a title
      </title><meta property="og:image" content="data:image/png;base64,AAAA"></head>
      """

    let metadata = LinkPreviewPageMetadata.parse(html: html, baseURL: baseURL)

    XCTAssertEqual(metadata.title, "Only a title")
    XCTAssertNil(metadata.imageURL)
    XCTAssertNil(metadata.iconURL)
  }

  func testEntityDecodingKeepsUnknownOrUnterminatedEntities() {
    XCTAssertEqual(
      LinkPreviewPageMetadata.decodeEntities("Tom &amp; Jerry &#x1F600; &bogus; & more"),
      "Tom & Jerry \u{1F600} &bogus; & more"
    )
  }

  func testSunoShareLinkCreatesAValidTextNoteEvent() throws {
    let content = "https://suno.com/s/kQeaXxP76ZiOUKda"
    let draft = NIP01.textNote(content: content)
    let privateKeyHex = String(repeating: "1", count: 64)

    let post = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)

    XCTAssertEqual(post.event.content, content)
    XCTAssertEqual(post.event.kind.integerValue, 1)
    XCTAssertEqual(post.event.id.count, 64)
    XCTAssertFalse(draft.nips.contains(.nip27))
  }

  func testRegularWebLinkCreatesAValidTextNoteEventWithoutRewritingTheURL() throws {
    let content = "Read this https://example.com/story?id=42&source=nostr#comments"
    let draft = NIP01.textNote(content: content)
    let privateKeyHex = String(repeating: "1", count: 64)

    let post = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)

    XCTAssertEqual(post.event.content, content)
    XCTAssertEqual(post.event.kind.integerValue, 1)
    XCTAssertEqual(post.event.id.count, 64)
    XCTAssertEqual(draft.tags.count, 0)
    XCTAssertNoThrow(try NostrEventFactory.validateEventSignature(post.event))
  }

  func testOfficialSoundCloudVisualEmbedBecomesAnInEventPlayer() throws {
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: """
        Lo nuevo

        \(Self.visualSoundCloudEmbed)
        """
    )

    let player = try XCTUnwrap(presentation.soundCloud)
    XCTAssertEqual(player.height, SoundCloudEmbed.visualHeight)
    try assertOfficialPlayer(player, visual: true)
    let visible = try visibleText(in: presentation)
    XCTAssertEqual(visible, "Lo nuevo")
    XCTAssertFalse(visible.localizedCaseInsensitiveContains("iframe"))
    XCTAssertFalse(visible.localizedCaseInsensitiveContains("soundcloud.com"))
  }

  func testOfficialSoundCloudAutoplayEmbedStillWaitsForPlay() throws {
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: Self.autoplayingSoundCloudEmbed
    )

    let player = try XCTUnwrap(presentation.soundCloud)
    XCTAssertEqual(player.height, SoundCloudEmbed.visualHeight)
    try assertOfficialPlayer(player, visual: true)
    XCTAssertNil(presentation.contentWithoutImageLinks)
  }

  func testOfficialSoundCloudClassicEmbedUsesTheShortPlayer() throws {
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "Escuchá esto \(Self.classicSoundCloudEmbed)"
    )

    let player = try XCTUnwrap(presentation.soundCloud)
    XCTAssertEqual(player.height, SoundCloudEmbed.classicHeight)
    try assertOfficialPlayer(player, visual: false)
    XCTAssertEqual(try visibleText(in: presentation), "Escuchá esto")
  }

  func testPlainSoundCloudTrackLinkBecomesTheClassicPlayer() throws {
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: "https://soundcloud.com/rolling-martians/rolling-martians-lo-mejor-sera-el-sol-cymatics-vocals"
    )

    let player = try XCTUnwrap(presentation.soundCloud)
    XCTAssertEqual(player.height, SoundCloudEmbed.classicHeight)
    let items = try queryItems(in: player.playerURL)
    XCTAssertEqual(player.playerURL.host, "w.soundcloud.com")
    XCTAssertEqual(items["auto_play"], "false")
    XCTAssertNil(items["visual"])
    XCTAssertTrue(items["url"]?.contains("rolling-martians-lo-mejor-sera-el-sol-cymatics-vocals") == true)
  }

  func testSoundCloudProfileLinkStaysALink() throws {
    let profile = try XCTUnwrap(URL(string: "https://soundcloud.com/rolling-martians"))
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: profile.absoluteString
    )

    XCTAssertNil(presentation.soundCloud)
    XCTAssertEqual(presentation.linkPreview?.sourceURL, profile)
  }

  func testYouTubeEmbedIsNotASoundCloudPlayer() {
    let presentation = EventRenderCache.shared.rendered(
      id: UUID().uuidString,
      content: #"<iframe src="https://www.youtube.com/embed/dQw4w9WgXcQ"></iframe>"#
    )

    XCTAssertNil(presentation.soundCloud)
  }

  private func visibleText(in presentation: EventPresentationModel) throws -> String {
    let content = try XCTUnwrap(presentation.contentWithoutImageLinks ?? presentation.contentFormatted)
    return String(content.characters)
  }

  private func assertOfficialPlayer(_ embed: SoundCloudEmbed, visual: Bool) throws {
    let url = embed.playerURL
    XCTAssertEqual(url.host, "w.soundcloud.com")
    let items = try queryItems(in: url)
    XCTAssertEqual(items["auto_play"], "false")
    XCTAssertEqual(items["visual"], visual ? "true" : nil)
    XCTAssertEqual(items["show_comments"], "true")
    XCTAssertEqual(items["show_teaser"], "true")
    let resource = try XCTUnwrap(items["url"])
    XCTAssertTrue(resource.contains("api.soundcloud.com/tracks"))
    XCTAssertTrue(resource.contains("717347005"))
    XCTAssertTrue(embed.iframeHTML.contains("<iframe"))
    XCTAssertTrue(embed.iframeHTML.contains("https://w.soundcloud.com/player/"))
    XCTAssertTrue(embed.iframeHTML.contains("auto_play=false"))
    XCTAssertFalse(embed.iframeHTML.contains("auto_play=true"))
    XCTAssertFalse(embed.iframeHTML.contains("Interstate"))
    XCTAssertEqual(
      embed.attribution.map(\.title),
      ["Rolling Martians", "Lo Mejor Será El Sol"]
    )
  }

  private func queryItems(in url: URL) throws -> [String: String] {
    let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
    return Dictionary(
      uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
        item.value.map { (item.name, $0) }
      }
    )
  }

  private static let attribution = #"<div style="font-size: 10px; color: #cccccc;line-break: anywhere;word-break: normal;overflow: hidden;white-space: nowrap;text-overflow: ellipsis; font-family: Interstate,Lucida Grande,Lucida Sans Unicode,Lucida Sans,Garuda,Verdana,Tahoma,sans-serif;font-weight: 100;"><a href="https://soundcloud.com/rolling-martians" title="Rolling Martians" target="_blank" style="color: #cccccc; text-decoration: none;">Rolling Martians</a> · <a href="https://soundcloud.com/rolling-martians/rolling-martians-lo-mejor-sera-el-sol-cymatics-vocals" title="Lo Mejor Será El Sol" target="_blank" style="color: #cccccc; text-decoration: none;">Lo Mejor Será El Sol</a></div>"#

  private static let visualSoundCloudEmbed = #"<iframe width="100%" height="300" scrolling="no" frameborder="no" allow="autoplay; encrypted-media" src="https://w.soundcloud.com/player/?url=https%3A//api.soundcloud.com/tracks/soundcloud%253Atracks%253A717347005&color=%23ff5500&auto_play=false&hide_related=false&show_comments=true&show_user=true&show_reposts=false&show_teaser=true&visual=true"></iframe>"# + attribution

  private static let autoplayingSoundCloudEmbed = #"<iframe width="100%" height="300" scrolling="no" frameborder="no" allow="autoplay; encrypted-media" src="https://w.soundcloud.com/player/?url=https%3A//api.soundcloud.com/tracks/soundcloud%253Atracks%253A717347005&color=%23ff5500&auto_play=true&hide_related=false&show_comments=true&show_user=true&show_reposts=false&show_teaser=true&visual=true"></iframe>"# + attribution

  private static let classicSoundCloudEmbed = #"<iframe width="100%" height="166" scrolling="no" frameborder="no" allow="autoplay" src="https://w.soundcloud.com/player/?url=https%3A//api.soundcloud.com/tracks/soundcloud%253Atracks%253A717347005&color=%23ff5500&auto_play=false&hide_related=false&show_comments=true&show_user=true&show_reposts=false&show_teaser=true"></iframe>"# + attribution
}
