// a

import AVKit
import Kingfisher
import NostrKit
import SDWebImageSwiftUI
import SwiftData
import SwiftUI
import UIKit

// MARK: - Event View

struct EventViewModel: Identifiable, Hashable {
  let id: String
  let pubkey: String
  let createdAt: Date
  let content: String
  let tags: [NostrTag]
  let kind: Int
  let isSensitiveContent: Bool
  let sensitiveContentReason: String
  let profileName: String?
  let profileAvatarURL: URL?
  let repost: FeedRepost?
  let threadTarget: ThreadTarget
  /// For a reply: the note it directly answers, and the thread's first note.
  let replyParent: NostrEventReference?
  let replyRoot: NostrEventReference?

  var eventReference: NostrEventReference {
    NostrEventReference(id: id, relayHints: threadTarget.focused.relayHints, kind: kind, publicKey: pubkey)
  }

  func contentPresentation(hideGeneralWarnings: Bool) -> ContentPresentationDecision {
    ContentSafetyPolicy.presentationDecision(
      isSensitive: isSensitiveContent,
      reason: sensitiveContentReason,
      tags: tags,
      hideGeneralWarnings: hideGeneralWarnings
    )
  }

  init(
    id: String,
    pubkey: String,
    createdAt: Date,
    content: String,
    tags: [NostrTag] = [],
    kind: Int = 1,
    isSensitiveContent: Bool,
    sensitiveContentReason: String,
    profileName: String? = nil,
    profileAvatarURL: URL? = nil,
    repost: FeedRepost? = nil,
    threadTarget: ThreadTarget? = nil,
    replyParent: NostrEventReference? = nil,
    replyRoot: NostrEventReference? = nil
  ) {
    self.id = id
    self.pubkey = pubkey
    self.createdAt = createdAt
    self.content = content
    self.tags = tags
    self.kind = kind
    self.isSensitiveContent = isSensitiveContent
    self.sensitiveContentReason = sensitiveContentReason
    self.profileName = profileName
    self.profileAvatarURL = profileAvatarURL
    self.repost = repost
    let reference = ThreadReference.event(
      id: id,
      kind: kind,
      publicKey: pubkey,
      relayHints: []
    )
    self.threadTarget = threadTarget ?? ThreadTarget(focused: reference)
    self.replyParent = replyParent ?? NIP10ReplyReferences.parent(in: tags)
    self.replyRoot = replyRoot ?? NIP10ReplyReferences.root(in: tags)
  }

  init(feedItem: FeedItem) {
    self.init(
      id: feedItem.eventId,
      pubkey: feedItem.pubkey,
      createdAt: feedItem.eventCreatedAt,
      content: feedItem.content,
      tags: feedItem.tags,
      kind: feedItem.kind,
      isSensitiveContent: feedItem.isSensitiveContent,
      sensitiveContentReason: feedItem.sensitiveContentReason,
      repost: feedItem.repost,
      // Cached notes keep only hashtag tags; their reply ids are stored apart.
      replyParent: NIP10ReplyReferences.parent(in: feedItem.tags)
        ?? Self.reference(eventID: feedItem.replyTo ?? feedItem.rootEventId),
      replyRoot: NIP10ReplyReferences.root(in: feedItem.tags)
        ?? Self.reference(eventID: feedItem.rootEventId ?? feedItem.replyTo)
    )
  }

  private static func reference(eventID: String?) -> NostrEventReference? {
    guard let id = eventID?.lowercased(), id.count == 64 else { return nil }
    return NostrEventReference(id: id, kind: 1)
  }

  init(threadItem: ThreadItem) {
    self.init(
      id: threadItem.id,
      pubkey: threadItem.publicKey,
      createdAt: threadItem.createdAt,
      content: threadItem.content,
      tags: threadItem.tags,
      kind: threadItem.kind,
      isSensitiveContent: threadItem.isSensitiveContent,
      sensitiveContentReason: threadItem.sensitiveContentReason,
      threadTarget: threadItem.target
    )
  }

  /// A NIP-88 poll, when this event is one.
  var poll: NostrPoll? {
    NostrPoll(id: id, publicKey: pubkey, kind: kind, content: content, tags: tags)
  }

  var sensitiveContentLabel: String {
    let trimmedReason = sensitiveContentReason.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmedReason.isEmpty ? "Sensitive content" : trimmedReason
  }
}

enum EventViewLayout: Equatable {
  case standard
  /// The note a thread screen is about: larger text, full timestamp.
  case threadFocus
  /// A note above the focused one in its conversation. A line under the
  /// avatar connects it to the next note in the chain.
  case threadAncestor
  /// A reply in a thread's reply tree: the ancestor layout without its
  /// line; the tree draws its own connectors around the row.
  case threadReply
}

enum EventCardLayoutMetrics {
  static let avatarContentSpacing: CGFloat = 2
}

private enum EventPublicationTime {
  static let fullDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = .current
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter
  }()

  static func label(for date: Date, now: Date = Date()) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(date)))

    if seconds < 60 { return "now" }

    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes)m" }

    let hours = minutes / 60
    if hours < 24 { return "\(hours)h" }

    let days = hours / 24
    if days < 7 { return "\(days)d" }

    return fullDateFormatter.string(from: date)
  }
}

private struct EventPublicationTimeView: View {
  let date: Date
  let updatesPeriodically: Bool
  var font: Font = .footnote

  var body: some View {
    Group {
      if updatesPeriodically {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
          label(now: timeline.date)
        }
      } else {
        label(now: Date())
      }
    }
    .accessibilityLabel(EventPublicationTime.fullDateFormatter.string(from: date))
  }

  private func label(now: Date) -> some View {
    Text(EventPublicationTime.label(for: date, now: now))
      .font(font.weight(.regular))
      .foregroundColor(.secondary)
      .monospacedDigit()
      .lineLimit(1)
      .fixedSize(horizontal: true, vertical: false)
  }
}

/// "Replying to @name": the author of the note this one answers. The name
/// opens their profile.
private struct ReplyingToLabel: View {
  let publicKey: String

  @EnvironmentObject private var navigation: AppNavigation
  @Query private var profiles: [RUserProfile]

  init(publicKey: String) {
    self.publicKey = publicKey
    let target = publicKey.lowercased()
    var descriptor = FetchDescriptor<RUserProfile>(predicate: #Predicate { $0.publicKey == target })
    descriptor.fetchLimit = 1
    _profiles = Query(descriptor)
  }

  var body: some View {
    Button {
      navigation.push(.profile(publicKey: publicKey))
    } label: {
      Text("Replying to \(Text("@\(name)").foregroundStyle(.tint))")
        .foregroundStyle(.secondary)
        .font(.footnote)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Replying to \(name)")
    .accessibilityHint("Opens their profile")
  }

  private var name: String {
    if let name = profiles.first?.name, name.isValidName() { return name }
    return (bech32_pubkey(publicKey) ?? publicKey).accordionString(index: 6)
  }
}

/// The focused note's exact time and date, e.g. "3:28 PM · Dec 8, 2026".
private struct EventFullTimestamp: View {
  let date: Date

  var body: some View {
    Text(
      "\(date.formatted(date: .omitted, time: .shortened)) · \(date.formatted(date: .abbreviated, time: .omitted))"
    )
    .font(.footnote)
    .foregroundStyle(.secondary)
    .padding(.top, 4)
  }
}

private struct EventCardSurface<ActionsMenu: View, Content: View>: View {
  let event: EventViewModel
  let layout: EventViewLayout
  let displayName: String
  let profileAvatarURL: URL?
  let isAuthorNIP05Verified: Bool
  let reposterDisplayName: String
  let reposterAvatarURL: URL?
  let isReposterNIP05Verified: Bool
  let updatesTimestampPeriodically: Bool
  let navigateToProfile: () -> Void
  let navigateToReposterProfile: (() -> Void)?
  var headerAccessory: AnyView? = nil
  /// "Replying to @name", shown under the author header.
  var replyContext: AnyView? = nil
  @ViewBuilder let actionsMenu: () -> ActionsMenu
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      repostLegend
      eventLayout
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 2)
  }

  @ViewBuilder
  private var eventLayout: some View {
    switch layout {
    case .standard:
        VStack() {
            HStack(alignment: .center, spacing: EventCardLayoutMetrics.avatarContentSpacing) {
              avatarButton
              authorHeader
            }
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)

    case .threadFocus:
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: EventCardLayoutMetrics.avatarContentSpacing) {
          avatarButton
          authorHeader
        }

        if let replyContext {
          replyContext
        }

        content()
      }
      .frame(maxWidth: .infinity, alignment: .leading)

    case .threadAncestor, .threadReply:
      HStack(alignment: .top, spacing: 8) {
        VStack(spacing: 4) {
          avatarButton
          if layout == .threadAncestor {
            Rectangle()
              .fill(Color(uiColor: .separator))
              .frame(width: 2)
              .frame(maxHeight: .infinity)
              .accessibilityHidden(true)
          } else {
            Spacer(minLength: 0)
          }
        }

        VStack(alignment: .leading, spacing: 6) {
          authorHeader
          if let replyContext {
            replyContext
          }
          content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 16)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var avatarButton: some View {
    Button(action: navigateToProfile) {
      ZStack {
        Circle()
          .fill(Color.primary.opacity(0.001))

        AvatarView(publicKey: event.pubkey, url: profileAvatarURL, size: 44)
          .allowsHitTesting(false)
      }
      .frame(width: 48, height: 48)
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Profile")
  }

  private var authorHeader: some View {
    HStack(alignment: .top, spacing: 8) {
      Button(action: navigateToProfile) {
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(displayName)
              .font(.subheadline.weight(.semibold))
              .foregroundColor(.primary)
              .lineLimit(1)

            if isAuthorNIP05Verified {
              Image(systemName: "checkmark.seal.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tint)
                .accessibilityLabel("Verified NIP-05")
            }

            // The focused note shows its full date under the text instead.
            if layout != .threadFocus {
              EventPublicationTimeView(
                date: event.createdAt,
                updatesPeriodically: updatesTimestampPeriodically
              )
            }
          }

          Text(authorPublicKeyLabel)
            .font(.caption)
            .foregroundColor(.secondary)
            .lineLimit(1)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Spacer(minLength: 8)

      HStack(alignment: .center, spacing: 2) {
        if let headerAccessory {
          headerAccessory
        }

        actionsMenu()
      }
      .layoutPriority(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private var repostLegend: some View {
    if let repost = event.repost {
      if let navigateToReposterProfile {
        Button(action: navigateToReposterProfile) {
          repostLegendContent(repost)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(repostAccessibilityLabel(repost))
        .accessibilityHint("Opens the reposter's profile")
      } else {
        repostLegendContent(repost)
          .accessibilityLabel(repostAccessibilityLabel(repost))
      }
    }
  }

  private func repostLegendContent(_ repost: FeedRepost) -> some View {
    HStack(alignment: .center, spacing: 2) {
      Image(systemName: "arrow.2.squarepath")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)

      AvatarView(publicKey: repost.publicKey, url: reposterAvatarURL, size: 18)

      HStack(alignment: .center, spacing: 5) {
        HStack(alignment: .center, spacing: 2) {
          Text(reposterDisplayName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)

          if isReposterNIP05Verified {
            Image(systemName: "checkmark.seal.fill")
              .font(.system(size: 8, weight: .semibold))
              .foregroundStyle(.tint)
              .accessibilityLabel("Verified NIP-05")
          }
        }

        Text("reposted this")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .lineLimit(1)

        // The feed is ordered by repost time; showing it explains why an older
        // post appears near the top.
        Text("·")
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)

        EventPublicationTimeView(
          date: repost.createdAt,
          updatesPeriodically: updatesTimestampPeriodically,
          font: .caption
        )
      }
    }
    .padding(.leading, 2)
    .contentShape(Rectangle())
  }

  private func repostAccessibilityLabel(_ repost: FeedRepost) -> String {
    let date = EventPublicationTime.fullDateFormatter.string(from: repost.createdAt)
    return "\(reposterDisplayName) reposted this, \(date)"
  }

  private var authorPublicKeyLabel: String {
    (bech32_pubkey(event.pubkey) ?? event.pubkey).accordionString(index: 10)
  }
}

enum EventTextExpansionPolicy {
  static func isTruncated(fullHeight: CGFloat, collapsedHeight: CGFloat) -> Bool {
    fullHeight > collapsedHeight + 0.5
  }
}

private struct EventTextFullHeightPreferenceKey: PreferenceKey {
  static var defaultValue: CGFloat = 0

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

private struct EventTextCollapsedHeightPreferenceKey: PreferenceKey {
  static var defaultValue: CGFloat = 0

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

private struct ExpandableEventText: View {
  private static let collapsedLineLimit = 8

  let content: AttributedString
  @Binding var isExpanded: Bool
  @State private var fullHeight: CGFloat = 0
  @State private var collapsedHeight: CGFloat = 0

  private var canToggleExpansion: Bool {
    collapsedHeight > 0 && EventTextExpansionPolicy.isTruncated(
      fullHeight: fullHeight,
      collapsedHeight: collapsedHeight
    )
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(content)
        .font(.body)
        .lineSpacing(3)
        .lineLimit(isExpanded ? nil : Self.collapsedLineLimit)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(visibleHeightReader)
        .background(fullTextMeasurement)

      if canToggleExpansion {
        Button {
          withAnimation(.easeOut(duration: 0.16)) {
            isExpanded.toggle()
          }
        } label: {
          Text(isExpanded ? "Show Less" : "Read More")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded ? "Collapse post" : "Read full post")
      }
    }
    .onPreferenceChange(EventTextFullHeightPreferenceKey.self) { fullHeight = $0 }
    .onPreferenceChange(EventTextCollapsedHeightPreferenceKey.self) { height in
      guard !isExpanded else { return }
      collapsedHeight = height
    }
  }

  private var visibleHeightReader: some View {
    GeometryReader { proxy in
      Color.clear.preference(
        key: EventTextCollapsedHeightPreferenceKey.self,
        value: proxy.size.height
      )
    }
  }

  private var fullTextMeasurement: some View {
    measuredText
      .background(
        GeometryReader { proxy in
          Color.clear.preference(
            key: EventTextFullHeightPreferenceKey.self,
            value: proxy.size.height
          )
        }
      )
      .hidden()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  private var measuredText: some View {
    Text(content)
      .font(.body)
      .lineSpacing(3)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct FeedProfileSnapshot: Hashable {
  let name: String
  let avatarURL: URL?
  let isNIP05Verified: Bool

  init(profile: RUserProfile) {
    self.name = profile.name
    self.avatarURL = profile.avatarUrl
    self.isNIP05Verified = profile.verifiedNIP05 != nil
  }
}

struct FeedEventSupplement: Hashable {
  let authorProfile: FeedProfileSnapshot?
  let reposterProfile: FeedProfileSnapshot?
  let mentionProfileNames: [String: String]
  let likeCount: Int
  let commentCount: Int
  let repostCount: Int
  let zapCount: Int
  let zapAmountMillisatoshis: Int64
  let zapSenders: [ZapSenderSummary]
  let isLikedBySelectedKey: Bool
  let isCommentedBySelectedKey: Bool
  let isRepostedBySelectedKey: Bool
  let isZappedBySelectedKey: Bool
}

struct ZapSenderSummary: Hashable, Identifiable {
  let publicKey: String
  let isAnonymous: Bool
  let zapCount: Int
  let amountSatoshis: Int
  let profile: FeedProfileSnapshot?

  var id: String {
    isAnonymous ? "anonymous" : publicKey
  }

  var displayName: String {
    if isAnonymous {
      return "Anonymous"
    }
    if let name = profile?.name, name.isValidName() {
      return name
    }
    return (bech32_pubkey(publicKey) ?? publicKey).accordionString(index: 8)
  }

  static func make(
    totals: [ZapSenderTotals],
    profiles: [String: RUserProfile]
  ) -> [ZapSenderSummary] {
    totals.map { total in
      ZapSenderSummary(
        publicKey: total.publicKey,
        isAnonymous: total.isAnonymous,
        zapCount: total.zapCount,
        amountSatoshis: total.amountSatoshis,
        profile: total.isAnonymous ? nil : profiles[total.publicKey].map(FeedProfileSnapshot.init)
      )
    }
  }
}

private struct CopyEventReferenceButtons: View {
  let event: EventViewModel

  var body: some View {
    Button {
      copyReference(NostrEventReference(id: event.id))
    } label: {
      Label("Copy note1", systemImage: "doc.on.doc")
    }
    Button {
      copyReference(event.eventReference)
    } label: {
      Label("Copy nevent1", systemImage: "doc.on.doc")
    }
  }

  private func copyReference(_ reference: NostrEventReference) {
    guard let identifier = reference.encodedIdentifier else {
      EfimerousManager.shared.showMessage("Could not encode event reference")
      return
    }
    UIPasteboard.general.string = identifier
    EfimerousManager.shared.showMessage("Copied")
  }
}

struct FeedEventView: View, Equatable {
  private static let mediaAspectRatio = EventMediaLayout.fallbackAspectRatio
  private static let mediaCornerRadius: CGFloat = 14

  @EnvironmentObject private var nostrData: NostrData
  @EnvironmentObject private var navigation: AppNavigation
  @EnvironmentObject private var keyManager: KeyManager
  @EnvironmentObject private var coordinator: Coordinator
  @EnvironmentObject private var contentSafety: ContentSafetyStore
  @EnvironmentObject private var mediaPresenter: EventMediaPresenter
  @EnvironmentObject private var eventPresenter: FeedEventPresenter
  @Environment(\.modelContext) private var modelContext

  let event: EventViewModel
  let supplement: FeedEventSupplement?
  let allowsFollow: Bool
  let isFollowedByViewer: Bool
  var onInteractionRequiresKey: (() -> Void)?
  private let presentation: EventPresentationModel

  @State private var isPublishingFollow = false
  @State private var followStateOverride: Bool?
  @State private var didOfferFollow = false
  @State private var isPublishingReport = false
  @State private var isPublishingReaction = false
  @State private var isPublishingRepost = false
  @State private var pendingReactionEventID: String?
  @State private var pendingRepostEventID: String?
  @State private var likePopID = UUID()
  @State private var isBlurred = true
  @State private var loadedAttachmentURLs = Set<String>()
  @State private var loadedMediaAspectRatios: [URL: CGFloat] = [:]
  @State private var isContentExpanded = false

  init(
    feedItem: FeedItem,
    supplement: FeedEventSupplement? = nil,
    allowsFollow: Bool = false,
    isFollowedByViewer: Bool = false,
    onInteractionRequiresKey: (() -> Void)? = nil
  ) {
    self.event = EventViewModel(feedItem: feedItem)
    self.supplement = supplement
    self.allowsFollow = allowsFollow
    self.isFollowedByViewer = isFollowedByViewer
    self.onInteractionRequiresKey = onInteractionRequiresKey
    self.presentation = EventRenderCache.shared.rendered(for: event)
  }

  static func == (lhs: FeedEventView, rhs: FeedEventView) -> Bool {
    lhs.event == rhs.event
      && lhs.supplement == rhs.supplement
      && lhs.allowsFollow == rhs.allowsFollow
      && lhs.isFollowedByViewer == rhs.isFollowedByViewer
  }

  var body: some View {
    EventCardSurface(
      event: event,
      layout: .standard,
      displayName: displayName,
      profileAvatarURL: profileAvatarURL,
      isAuthorNIP05Verified: isAuthorNIP05Verified,
      reposterDisplayName: reposterDisplayName,
      reposterAvatarURL: reposterAvatarURL,
      isReposterNIP05Verified: isReposterNIP05Verified,
      updatesTimestampPeriodically: false,
      navigateToProfile: navigateToProfile,
      navigateToReposterProfile: navigateToReposterProfile,
      headerAccessory: followHeaderAccessory,
      actionsMenu: {
        eventActionsMenu
      },
      content: {
        eventContentAndActions
      }
    )
    .onAppear {
      resetBlurState()
    }
    .onChange(of: coordinator.blurredImages) { _, _ in
      resetBlurState()
    }
    .onChange(of: isLiked) { _, newValue in
      guard newValue else { return }
      pendingReactionEventID = nil
    }
    .onChange(of: event.id) { _, _ in
      isPublishingFollow = false
      followStateOverride = nil
      didOfferFollow = false
    }
  }

  private var reportMenu: some View {
    Menu {
      if ModerationConfiguration.current.isConfigured {
        NavigationLink("Report to a", value: AppNavigation.Route.safetyReport(
          target: .event(id: event.id, authorPublicKey: event.pubkey), threadTarget: event.threadTarget
        ))
      }
      if let reportURL = AppSafetyContact.reportURL(
        target: .event(id: event.id, authorPublicKey: event.pubkey)
      ) {
        Link(destination: reportURL) {
          Label("Email Safety Support", systemImage: "envelope")
        }
      }

      Section(
        ModerationConfiguration.current.isConfigured
          ? "Public Nostr Report. The post is hidden immediately. Your signed report is sent to your active relays and to a's safety team."
          : "Public Nostr Report. The post is hidden immediately. When signing is available, the report is published to your active relays."
      ) {
        Button(NIP56.ReportType.nudity.title, role: .destructive) {
          publishReport(type: .nudity)
        }
        Button(sensitiveReportTitle, role: .destructive) {
          publishReport(
            type: event.isSensitiveContent ? .nudity : .other,
            note: sensitiveReportNote
          )
        }
        Button(NIP56.ReportType.spam.title, role: .destructive) {
          publishReport(type: .spam)
        }
        Button(NIP56.ReportType.illegal.title, role: .destructive) {
          publishReport(type: .illegal)
        }
        Button(NIP56.ReportType.malware.title, role: .destructive) {
          publishReport(type: .malware)
        }
        Button(NIP56.ReportType.impersonation.title, role: .destructive) {
          publishReport(type: .impersonation)
        }
        Button(NIP56.ReportType.profanity.title, role: .destructive) {
          publishReport(type: .profanity)
        }
        Button(NIP56.ReportType.other.title, role: .destructive) {
          publishReport(type: .other)
        }
      }
    } label: {
      Label("Report", systemImage: "exclamationmark.bubble")
    }
  }

  private func requestKey() {
    if let onInteractionRequiresKey {
      onInteractionRequiresKey()
    } else {
      eventPresenter.sheet = .keyGenerator
    }
  }

  private func openQuoteComposer() {
    guard keyManager.selectedPrivateKeyHex != nil else {
      requestKey()
      return
    }

    eventPresenter.sheet = .quote(
      QuoteComposerContext(
        event: event,
        authorDisplayName: displayName,
        authorAvatarURL: profileAvatarURL
      )
    )
  }

  @ViewBuilder
  private var eventContentAndActions: some View {
    switch event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) {
    case .display:
      originalPostContent
      eventFooter
    case .sensitiveUnavailable:
      SensitiveContentUnavailableView()
    }
  }

  private var originalPostContent: some View {
    VStack(alignment: .leading, spacing: 8) {
      // Only the text opens the post. Quote cards, articles and polls handle
      // their own taps (open the quoted note, play its video, vote); inside
      // this tap area the gesture took touches meant for them, so tapping a
      // quoted note's video opened this post instead of pausing it.
      VStack(alignment: .leading, spacing: 8) {
        replyContext

        if let content = presentation.contentWithoutImageLinks ?? presentation.contentFormatted,
          !content.characters.isEmpty
        {
          contentView(for: content)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      .onTapGesture(perform: navigateToOriginalPost)

      ForEach(presentation.eventReferences) { reference in
        EventReferencePreview(reference: reference, sourceEventID: event.id)
      }

      ForEach(presentation.articleReferences) { reference in
        AddressReferencePreview(reference: reference)
      }

      if let poll = event.poll {
        NostrPollView(poll: poll)
      }

      if let soundCloud = presentation.soundCloud {
        SoundCloudEventPlayer(embed: soundCloud)
      }

      if let youTube = presentation.youTube {
        YouTubeEventPlayer(embed: youTube)
      }

      mediaContent
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityAction(named: "Open post", navigateToOriginalPost)
  }

  private var profileAvatarURL: URL? {
    supplement?.authorProfile?.avatarURL ?? event.profileAvatarURL
  }

  private var displayName: String {
    let name = supplement?.authorProfile?.name ?? event.profileName ?? ""
    return name.isValidName() ? name : "Anonymous"
  }

  private var isAuthorNIP05Verified: Bool {
    supplement?.authorProfile?.isNIP05Verified ?? false
  }

  private var reposterAvatarURL: URL? {
    supplement?.reposterProfile?.avatarURL
  }

  private var reposterDisplayName: String {
    let name = supplement?.reposterProfile?.name ?? ""
    if name.isValidName() {
      return name
    }

    guard let publicKey = event.repost?.publicKey else {
      return "Someone"
    }

    return bech32_pubkey(publicKey)?.accordionString(index: 8)
      ?? publicKey.accordionString(index: 8)
  }

  private var isReposterNIP05Verified: Bool {
    supplement?.reposterProfile?.isNIP05Verified ?? false
  }

  private var selectedPublicKeyHex: String? {
    keyManager.selectedPublicKeyHex
  }

  private var isLiked: Bool {
    supplement?.isLikedBySelectedKey ?? false
  }

  private var isVisuallyLiked: Bool {
    isLiked || pendingReactionEventID != nil
  }

  private var isReposted: Bool {
    supplement?.isRepostedBySelectedKey ?? false
  }

  private var isVisuallyReposted: Bool {
    isReposted || pendingRepostEventID != nil
  }

  private var isCommentedByCurrentUser: Bool {
    supplement?.isCommentedBySelectedKey ?? false
  }

  private var isZappedByCurrentUser: Bool {
    supplement?.isZappedBySelectedKey ?? false
  }

  private var likeCount: Int {
    let baseCount = supplement?.likeCount ?? 0
    guard pendingReactionEventID != nil,
      selectedPublicKeyHex != nil,
      !isLiked
    else {
      return baseCount
    }

    return baseCount + 1
  }

  private var commentCount: Int {
    supplement?.commentCount ?? 0
  }

  private var repostCount: Int {
    let baseCount = supplement?.repostCount ?? 0
    guard pendingRepostEventID != nil,
      selectedPublicKeyHex != nil,
      !isReposted
    else {
      return baseCount
    }

    return baseCount + 1
  }

  private var zapCount: Int {
    supplement?.zapCount ?? 0
  }

  private var zapAmountSatoshis: Int {
    let sats = max(0, (supplement?.zapAmountMillisatoshis ?? 0) / 1_000)
    return Int(min(sats, Int64(Int.max)))
  }

  private var zapSenders: [ZapSenderSummary] {
    supplement?.zapSenders ?? []
  }

  private func openZappersSheet() {
    eventPresenter.sheet = .zappers(eventID: event.id, senders: zapSenders)
  }

  private func navigateToProfile() {
    navigation.push(.profile(publicKey: event.pubkey))
  }

  private func navigateToReposterProfile() {
    guard let publicKey = event.repost?.publicKey else { return }
    navigation.push(.profile(publicKey: publicKey))
  }

  private func navigateToOriginalPost() {
    navigation.push(.thread(target: event.threadTarget))
  }

  /// For a reply: the note it directly answers. Deeper in a chain only the
  /// parent is shown; opening it shows the whole thread focused on this reply.
  @ViewBuilder
  private var replyContext: some View {
    if event.repost == nil, let parent = event.replyParent, parent.id != event.id {
      let root = event.replyRoot
      let isDeepInThread = root.map { $0.id != parent.id } ?? false
      EventReferencePreview(
        reference: parent,
        sourceEventID: event.id,
        missingTitle: "Replied note not found.",
        unavailableTitle: "Replied note unavailable.",
        loadingTitle: "Loading replied note",
        accessibilityNoun: "replied note",
        contextTitle: isDeepInThread ? "Replying in a thread" : "Replying to",
        onOpen: navigateToOriginalPost
      )
    }
  }

  @ViewBuilder
  private var eventFooter: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 0) {
        reactionControl
          .frame(maxWidth: .infinity, alignment: .leading)
        commentControl
          .frame(maxWidth: .infinity, alignment: .leading)
        repostControl
          .frame(maxWidth: .infinity, alignment: .leading)
        if zapCount > 0 {
          zapReceiptIndicator
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        shareControl
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      if !zapSenders.isEmpty {
        ZapSenderRow(senders: zapSenders)
          .id(event.id)
      }
    }
    .padding(.top, 6)
  }

  @ViewBuilder
  private var reactionControl: some View {
    Button {
      publishLike()
    } label: {
      LikeControlLabel(
        isLiked: isVisuallyLiked,
        isPublishing: isPublishingReaction,
        popID: likePopID,
        count: likeCount
      )
    }
    .buttonStyle(ReactionButtonStyle())
    .disabled(isPublishingReaction)
    .accessibilityLabel(isVisuallyLiked ? "Liked" : "Like")
    .accessibilityValue("\(likeCount) likes")
  }

  @ViewBuilder
  private var commentControl: some View {
    Button(action: navigateToOriginalPost) {
      EventCountIconLabel(
        systemImage: "bubble.left",
        activeSystemImage: "bubble.left",
        count: commentCount,
        isActive: false,
        activeColor: .primary
      )
    }
    .buttonStyle(.plain)
    .accessibilityLabel(isCommentedByCurrentUser ? "Commented" : "Comments")
    .accessibilityValue("\(commentCount) comments")
  }

  @ViewBuilder
  private var repostControl: some View {
    Menu {
      Button {
        publishRepost()
      } label: {
        Label("Repost", systemImage: "arrow.2.squarepath")
      }
      .disabled(isReposted)

      Button {
        openQuoteComposer()
      } label: {
        Label("Quote", systemImage: "square.and.pencil")
      }
    } label: {
      EventCountIconLabel(
        systemImage: "arrow.2.squarepath",
        activeSystemImage: "arrow.2.squarepath",
        count: repostCount,
        isActive: false,
        activeColor: .primary,
        showsCheck: isVisuallyReposted
      )
    }
    .buttonStyle(.plain)
    .disabled(isPublishingRepost)
    .accessibilityLabel(isVisuallyReposted ? "Reposted" : "Repost")
    .accessibilityValue("\(repostCount) reposts")
  }

  private var zapReceiptIndicator: some View {
    Button(action: openZappersSheet) {
      EventCountIconLabel(
        systemImage: "bolt",
        activeSystemImage: "bolt.fill",
        count: zapAmountSatoshis,
        isActive: isZappedByCurrentUser,
        activeColor: .orange
      )
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Zaps received")
    .accessibilityValue("\(zapAmountSatoshis) satoshis in \(zapCount) zaps")
    .accessibilityHint("Shows everyone who zapped this post")
  }

  @ViewBuilder
  private var shareControl: some View {
    Button(action: openShareSheet) {
      Image(systemName: "paperplane")
        .font(.system(size: 17, weight: .semibold))
        .foregroundColor(.primary)
        .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Share")
  }

  @ViewBuilder
  private var eventActionsMenu: some View {
    Menu {
      if !navigation.isShowingProfile(event.pubkey) {
        Button {
          navigateToProfile()
        } label: {
          Label("Open Profile", systemImage: "person.crop.circle")
        }
      }

      Button {
        copyEventContent()
      } label: {
        Label("Copy Content", systemImage: "doc.on.doc")
      }

      Button {
        copyEventID()
      } label: {
        Label("Copy Event ID", systemImage: "number")
      }

      CopyEventReferenceButtons(event: event)

      Button {
        copyUserPublicKey()
      } label: {
        Label("Copy npub", systemImage: "key.horizontal")
      }

      Button {
        copyProfileURL()
      } label: {
        Label("Copy Profile Link", systemImage: "link")
      }

      Button {
        navigation.push(.qr(publicKey: event.pubkey))
      } label: {
        Label("QR Code", systemImage: "qrcode")
      }

      Divider()

      Button {
        contentSafety.hideEvent(event.id)
        EfimerousManager.shared.showMessage("Post hidden")
      } label: {
        Label("Hide Post", systemImage: "eye.slash")
      }

      if event.pubkey != selectedPublicKeyHex {
        Button(role: .destructive) {
          blockEventAuthor()
        } label: {
          Label("Block Account", systemImage: "hand.raised")
        }
      }

      reportMenu
    } label: {
      Group {
        if isPublishingReport {
          ProgressView()
            .controlSize(.small)
        } else {
          Image(systemName: "ellipsis")
            .font(.system(size: 17, weight: .semibold))
        }
      }
      .foregroundColor(.primary)
      .frame(width: 32, height: 32)
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(isPublishingReport)
    .accessibilityLabel("More")
  }

  @ViewBuilder
  private var mediaContent: some View {
    EventAudioAttachment(presentation: presentation, onOpen: navigateToOriginalPost)

    if let linkPreview = presentation.linkPreview {
      LinkPreviewCard(descriptor: linkPreview)
    }

    if let inlineImage = presentation.inlineImage {
      EventDecodedImageAttachment(image: inlineImage, isBlurred: $isBlurred)
    }

    if let videoUrl = presentation.videoUrl {
      if shouldLoadAttachment(videoUrl) {
        let mediaItem = EventFullscreenMediaItem.video(url: videoUrl)

        mediaContainer(aspectRatio: mediaAspectRatio(for: videoUrl)) {
          EventVideoAttachment(url: videoUrl) { posterSize in
            recordMediaAspectRatio(posterSize, for: videoUrl)
          } onOpenFullscreen: {
            openFullscreenMedia(mediaItem)
          }
        }
      } else {
        attachmentPlaceholder(for: [videoUrl], includesVideo: true)
      }
    } else {
      let imageUrls = presentation.imageUrls

      if imageUrls.count > 1 {
        if imageUrls.allSatisfy(shouldLoadAttachment) {
          TabView {
            ForEach(Array(imageUrls.enumerated()), id: \.offset) { _, imageUrl in
              imageView(for: imageUrl)
                .padding(.vertical, 2)
            }
          }
          .tabViewStyle(.page(indexDisplayMode: .automatic))
          .aspectRatio(mediaAspectRatio(for: imageUrls[0]), contentMode: .fit)
        } else {
          attachmentPlaceholder(for: imageUrls)
        }
      } else if let imageUrl = imageUrls.first {
        if shouldLoadAttachment(imageUrl) {
          imageView(for: imageUrl)
        } else {
          attachmentPlaceholder(for: [imageUrl])
        }
      }
    }
  }

  @ViewBuilder
  private func contentView(for content: AttributedString) -> some View {
    let resolvedContent = NostrInlineText.resolvingProfileMentions(
      in: content,
      displayNamesByPublicKey: supplement?.mentionProfileNames ?? [:]
    )

    ExpandableEventText(content: resolvedContent, isExpanded: $isContentExpanded)
    .padding(.top, 2)
    .environment(\.openURL, OpenURLAction { url in
      guard let route = NostrInlineText.route(for: url) else { return .systemAction }
      navigation.push(route)
      return .handled
    })
  }

  @ViewBuilder
  private func imageView(for imageUrl: URL) -> some View {
    let mediaItem = EventFullscreenMediaItem.image(url: imageUrl)

    mediaContainer(aspectRatio: mediaAspectRatio(for: imageUrl)) {
      switch imageUrl.pathExtension.lowercased() {
      case "gif", "webp", "svg":
        AnimatedImage(
          url: imageUrl,
          context: [
            .imageThumbnailPixelSize: CGSize(width: 1_024, height: 768)
          ]
        )
          .placeholder { EventMediaSkeleton() }
          .onSuccess { image, _, _ in
            recordMediaAspectRatio(image.size, for: imageUrl)
          }
          .resizable()
          .aspectRatio(contentMode: .fit)
          .blur(radius: isBlurred ? 40 : 0)

      default:
        KFImage(imageUrl)
          .placeholder { EventMediaSkeleton() }
          .setProcessor(
            DownsamplingImageProcessor(size: CGSize(width: 1_024, height: 768))
          )
          .onSuccess { result in
            recordMediaAspectRatio(result.image.size, for: imageUrl)
          }
          .resizable()
          .cancelOnDisappear(true)
          .transition(.fade(duration: 0.16))
          .aspectRatio(contentMode: .fit)
          .blur(radius: isBlurred ? 40 : 0)
      }
    }
    .gesture(mediaTapGesture(for: mediaItem))
    .accessibilityAction {
      openFullscreenMedia(mediaItem)
    }
  }

  private func mediaContainer<Content: View>(
    aspectRatio: CGFloat,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    GeometryReader { proxy in
      content()
        .frame(width: proxy.size.width, height: proxy.size.height)
        .clipped()
    }
    .aspectRatio(aspectRatio, contentMode: .fit)
    .frame(maxWidth: .infinity, alignment: .leading)
    .clipShape(RoundedRectangle(cornerRadius: Self.mediaCornerRadius, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: Self.mediaCornerRadius, style: .continuous))
  }

  private func mediaTapGesture(for mediaItem: EventFullscreenMediaItem) -> some Gesture {
    TapGesture()
      .onEnded {
        guard event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) == .display else {
          return
        }

        if isBlurred {
          withAnimation(.easeOut(duration: 0.16)) {
            isBlurred = false
          }
          return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        mediaPresenter.present(mediaItem)
      }
  }

  private func openFullscreenMedia(_ mediaItem: EventFullscreenMediaItem) {
    guard event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) == .display else {
      return
    }

    if isBlurred {
      withAnimation(.easeOut(duration: 0.16)) {
        isBlurred = false
      }
      return
    }

    mediaPresenter.present(mediaItem)
  }

  private var shouldBlurMediaByDefault: Bool {
    coordinator.blurredImages
  }

  private func resetBlurState() {
    isBlurred = shouldBlurMediaByDefault
  }

  private func shouldLoadAttachment(_ url: URL) -> Bool {
    guard event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) == .display else {
      return false
    }

    if loadedAttachmentURLs.contains(url.absoluteString) {
      return true
    }

    switch coordinator.selectedAttachmentLoadingMode {
    case .automatically:
      return true
    case .askFirst:
      return false
    }
  }

  @ViewBuilder
  private func attachmentPlaceholder(for urls: [URL], includesVideo: Bool = false) -> some View {
    EventAttachmentPlaceholder(
      count: urls.count,
      includesVideo: includesVideo,
      aspectRatio: urls.first.map(mediaAspectRatio(for:)) ?? Self.mediaAspectRatio,
      action: {
        loadAttachments(urls)
      }
    )
  }

  private func mediaAspectRatio(for url: URL) -> CGFloat {
    loadedMediaAspectRatios[url]
      ?? EventMediaAspectRatioCache.shared.aspectRatio(for: url)
      ?? presentation.aspectRatio(for: url)
      ?? Self.mediaAspectRatio
  }

  private func recordMediaAspectRatio(_ size: CGSize, for url: URL) {
    guard let aspectRatio = EventMediaAspectRatioCache.shared.record(size: size, for: url) else {
      return
    }
    guard loadedMediaAspectRatios[url] != aspectRatio else { return }

    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      loadedMediaAspectRatios[url] = aspectRatio
    }
  }

  private func loadAttachments(_ urls: [URL]) {
    guard event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) == .display else {
      return
    }

    withAnimation(.easeOut(duration: 0.16)) {
      for url in urls {
        loadedAttachmentURLs.insert(url.absoluteString)
      }
      resetBlurState()
    }
  }

  private func openShareSheet() {
    guard keyManager.selectedPrivateKeyHex != nil else {
      requestKey()
      return
    }

    eventPresenter.sheet = .share(event: event, authorDisplayName: displayName)
  }

  private func publishLike() {
    guard !isPublishingReaction else { return }
    guard !isLiked else { return }

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else {
      requestKey()
      return
    }

    let relayUrls = selectedRelayURLs()
    guard !relayUrls.isEmpty else {
      EfimerousManager.shared.showMessage("Select at least one relay")
      return
    }

    do {
      let draft = NIP25.reaction(
        eventID: event.id,
        publicKey: event.pubkey,
        content: "+",
        eventKind: event.kind,
        relayHint: event.threadTarget.focused.primaryRelayHint,
        address: eventAddress
      )
      let reactionEvent = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)

      likePopID = UUID()
      withAnimation(.spring(response: 0.16, dampingFraction: 0.62)) {
        pendingReactionEventID = reactionEvent.event.id
        isPublishingReaction = true
      }
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
      cacheReactionEvent(reactionEvent.event)
      publishReaction(reactionEvent, to: relayUrls)
    } catch {
      EfimerousManager.shared.showMessage("Could not create reaction")
    }
  }

  private func publishRepost() {
    guard !isPublishingRepost else { return }
    guard !isReposted else { return }

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else {
      requestKey()
      return
    }

    let relayUrls = selectedRelayURLs()
    guard !relayUrls.isEmpty else {
      EfimerousManager.shared.showMessage("Select at least one relay")
      return
    }

    do {
      let draft = NIP18.repost(
        eventID: event.id,
        publicKey: event.pubkey,
        eventKind: event.kind,
        relayHint: event.threadTarget.focused.primaryRelayHint
      )
      let repostEvent = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)

      withAnimation(.spring(response: 0.16, dampingFraction: 0.7)) {
        pendingRepostEventID = repostEvent.event.id
        isPublishingRepost = true
      }
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
      if event.kind == 1 {
        _ = nostrData.persistPublishedRepost(
          repostEvent.event,
          originalEventID: event.id,
          originalPublicKey: event.pubkey,
          originalContent: event.content,
          originalCreatedAt: event.createdAt,
          originalIsSensitiveContent: event.isSensitiveContent,
          originalSensitiveContentReason: event.sensitiveContentReason
        )
      } else {
        _ = nostrData.persistPublishedGenericRepost(repostEvent.event)
      }
      publishRepost(repostEvent, to: relayUrls)
    } catch {
      EfimerousManager.shared.showMessage("Could not create repost")
    }
  }

  private func publishRepost(_ repostEvent: PostEventContent, to relayUrls: [URL]) {
    var completedCount = 0
    var failedCount = 0

    for relayUrl in relayUrls {
      repostEvent.sendToNostr(relayUrl: relayUrl, contentSafety: contentSafety) { result in
        DispatchQueue.main.async {
          completedCount += 1

          if case .failure = result {
            failedCount += 1
          }

          guard completedCount == relayUrls.count else { return }
          finishRepostPublishing(relayCount: relayUrls.count, failedCount: failedCount)
        }
      }
    }
  }

  private func finishRepostPublishing(relayCount: Int, failedCount: Int) {
    withAnimation(.spring(response: 0.18, dampingFraction: 0.78)) {
      isPublishingRepost = false
    }

    guard failedCount < relayCount else {
      if let pendingRepostEventID {
        removeCachedRepost(eventID: pendingRepostEventID)
      }
      withAnimation(.easeOut(duration: 0.15)) {
        pendingRepostEventID = nil
      }
      EfimerousManager.shared.showMessage("Could not send repost")
      return
    }

    pendingRepostEventID = nil
  }

  private func removeCachedRepost(eventID: String) {
    let targetEventID = eventID
    var descriptor = FetchDescriptor<RRepost>(
      predicate: #Predicate { $0.eventId == targetEventID }
    )
    descriptor.fetchLimit = 1

    guard let repost = try? modelContext.fetch(descriptor).first else {
      return
    }

    modelContext.delete(repost)
    try? modelContext.save()
  }

  private func publishReaction(_ reactionEvent: PostEventContent, to relayUrls: [URL]) {
    var completedCount = 0
    var failedCount = 0

    for relayUrl in relayUrls {
      reactionEvent.sendToNostr(relayUrl: relayUrl, contentSafety: contentSafety) { result in
        DispatchQueue.main.async {
          completedCount += 1

          if case .failure = result {
            failedCount += 1
          }

          guard completedCount == relayUrls.count else { return }
          finishReactionPublishing(relayCount: relayUrls.count, failedCount: failedCount)
        }
      }
    }
  }

  private func finishReactionPublishing(relayCount: Int, failedCount: Int) {
    withAnimation(.spring(response: 0.18, dampingFraction: 0.78)) {
      isPublishingReaction = false
    }

    guard failedCount < relayCount else {
      if let pendingReactionEventID {
        removeCachedReaction(eventID: pendingReactionEventID)
      }
      withAnimation(.easeOut(duration: 0.15)) {
        pendingReactionEventID = nil
      }
      EfimerousManager.shared.showMessage("Could not send reaction")
      return
    }

  }

  private func cacheReactionEvent(_ event: Event) {
    _ = nostrData.persistPublishedReaction(event)
  }

  private func removeCachedReaction(eventID: String) {
    nostrData.removePublishedReaction(eventID: eventID)
  }

  private func publishReport(type: NIP56.ReportType, note: String = "") {
    guard !isPublishingReport else { return }
    contentSafety.hideEvent(event.id)
    isPublishingReport = true

    NostrModerationService().publishReport(
      target: .event(id: event.id, authorPublicKey: event.pubkey),
      type: type,
      note: note.trimmingCharacters(in: .whitespacesAndNewlines),
      privateKeyHex: keyManager.selectedPrivateKeyHex,
      relayURLs: selectedRelayURLs()
    ) { result in
      finishReportPublishing(result)
    }
  }

  private func blockEventAuthor() {
    guard event.pubkey != selectedPublicKeyHex,
      contentSafety.block(event.pubkey)
    else {
      return
    }

    NostrModerationService().reconcileAndPublishMuteList(
      mutation: .block(event.pubkey),
      localBlockedPublicKeys: contentSafety.blockedPublicKeys,
      privateKeyHex: keyManager.selectedPrivateKeyHex,
      nostrData: nostrData,
      relayURLs: selectedRelayURLs()
    ) { result in
      switch result {
      case .completed(let acceptedRelayCount, _):
        EfimerousManager.shared.showMessage(
          acceptedRelayCount > 0 ? "Account blocked" : "Blocked on this device"
        )
      case .notAttempted, .couldNotCreateEvent, .remoteMuteListUnavailable:
        EfimerousManager.shared.showMessage("Blocked on this device")
      }
    }
  }

  private func selectedRelayURLs() -> [URL] {
    return nostrData.storedRelays.activeRelayAddresses.compactMap { URL(string: $0) }
  }

  private var eventAddress: String? {
    guard case .address(let coordinate, _, _, _, _) = event.threadTarget.focused else {
      return nil
    }
    return coordinate
  }

  private func finishReportPublishing(_ result: SafetyReportPublicationResult) {
    isPublishingReport = false
    EfimerousManager.shared.showMessage(result.message(localAction: "Post hidden"))
  }

  private var userPublicKeyBech32: String {
    bech32_pubkey(event.pubkey) ?? event.pubkey
  }

  private var profileURL: String {
    "https://nostr.com/\(userPublicKeyBech32)"
  }

  private var sensitiveReportTitle: String {
    event.isSensitiveContent ? "Sensitive Content Warning" : "Missing Content Warning"
  }

  private var sensitiveReportNote: String {
    if event.isSensitiveContent {
      return "Reported sensitive content warning: \(event.sensitiveContentLabel)"
    }

    return "Reported as sensitive content or missing content warning."
  }

  private func copyEventContent() {
    let content = event.content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !content.isEmpty else {
      EfimerousManager.shared.showMessage("No content to copy")
      return
    }

    UIPasteboard.general.string = content
    EfimerousManager.shared.showMessage("Copied")
  }

  private func copyEventID() {
    UIPasteboard.general.string = event.id
    EfimerousManager.shared.showMessage("Copied")
  }

  private func copyUserPublicKey() {
    UIPasteboard.general.string = userPublicKeyBech32
    EfimerousManager.shared.showMessage("Copied")
  }

  private func copyProfileURL() {
    UIPasteboard.general.string = profileURL
    EfimerousManager.shared.showMessage("Copied")
  }

  private var isFollowingAuthor: Bool {
    followStateOverride ?? isFollowedByViewer
  }

  private var showsFollowControl: Bool {
    guard allowsFollow, let selectedPublicKeyHex, event.pubkey != selectedPublicKeyHex else {
      return false
    }

    if didOfferFollow {
      return true
    }

    return !isFollowingAuthor
  }

  private var followHeaderAccessory: AnyView? {
    guard showsFollowControl else { return nil }
    return AnyView(followButton)
  }

  private var followButton: some View {
    let title = isFollowingAuthor ? "Following" : "Follow"

    return Button(action: toggleFollow) {
      Group {
        if isPublishingFollow {
          ProgressView()
            .controlSize(.mini)
            .tint(isFollowingAuthor ? Color.primary : Color(uiColor: .systemBackground))
        } else {
          Text(title)
            .font(.caption.weight(.semibold))
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
    }
    .buttonStyle(.plain)
    .foregroundStyle(isFollowingAuthor ? Color.primary : Color(uiColor: .systemBackground))
    .background {
      Capsule(style: .continuous)
        .fill(isFollowingAuthor ? Color.clear : Color.primary)
    }
    .overlay {
      if isFollowingAuthor {
        Capsule(style: .continuous)
          .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1)
      }
    }
    .disabled(isPublishingFollow)
    .accessibilityLabel(title)
    .accessibilityHint(isFollowingAuthor ? "Stops following this account" : "Follows this account")
  }

  private func toggleFollow() {
    guard !isPublishingFollow else { return }

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex,
      let currentUserPublicKey = selectedPublicKeyHex
    else {
      onInteractionRequiresKey?()
      return
    }

    guard currentUserPublicKey != event.pubkey else { return }

    let shouldFollow = !isFollowingAuthor
    let relayUrls = nostrData.storedRelays.activeRelayAddresses.compactMap { URL(string: $0) }
    guard !relayUrls.isEmpty else {
      EfimerousManager.shared.showMessage("Select at least one relay")
      return
    }

    isPublishingFollow = true
    didOfferFollow = true
    Task { @MainActor in
      defer { isPublishingFollow = false }
      do {
        let result = try await NIP02FollowListCoordinator.shared.mutate(
          ownerPublicKey: currentUserPublicKey,
          targetPublicKey: event.pubkey,
          shouldFollow: shouldFollow,
          privateKeyHex: privateKeyHex,
          relayURLs: relayUrls,
          modelContainer: nostrData.modelContainer,
          contentSafety: contentSafety
        )
        followStateOverride = result.isFollowing
        EfimerousManager.shared.showMessage(result.isFollowing ? "Following" : "Unfollowed")
      } catch {
        EfimerousManager.shared.showMessage(error.localizedDescription)
      }
    }
  }

}

/// Sheets opened from feed rows. Feed rows can be hosted in collection view
/// cells, which are reused and cannot present, so the list's owner presents
/// them with `feedEventPresentations(_:)`.
@MainActor
final class FeedEventPresenter: ObservableObject {
  enum Sheet: Identifiable {
    case share(event: EventViewModel, authorDisplayName: String)
    case quote(QuoteComposerContext)
    case keyGenerator
    case zappers(eventID: String, senders: [ZapSenderSummary])

    var id: String {
      switch self {
      case .share(let event, _):
        "share-\(event.id)"
      case .quote(let context):
        "quote-\(context.id)"
      case .keyGenerator:
        "key-generator"
      case .zappers(let eventID, _):
        "zaps-\(eventID)"
      }
    }
  }

  @Published var sheet: Sheet?
}

private struct FeedEventPresentations: ViewModifier {
  @ObservedObject var presenter: FeedEventPresenter
  @EnvironmentObject private var keyManager: KeyManager
  @EnvironmentObject private var navigation: AppNavigation

  func body(content: Content) -> some View {
    content
      .environmentObject(presenter)
      .sheet(item: $presenter.sheet) { sheet in
        switch sheet {
        case .share(let event, let authorDisplayName):
          EventShareSheet(
            event: event,
            authorDisplayName: authorDisplayName,
            onOpenChat: { publicKey in
              navigation.push(.chat(publicKey: publicKey))
            }
          )
          .environmentObject(keyManager)
        case .quote(let context):
          NewEventView(quoteContext: context)
            .environmentObject(keyManager)
            .presentationDetents([.medium, .large])
        case .keyGenerator:
          NavigationStack {
            KeyGen(initialMode: .generate)
              .environmentObject(keyManager)
          }
        case .zappers(_, let senders):
          ZapSendersSheet(senders: senders) { publicKey in
            presenter.sheet = nil
            navigation.push(.profile(publicKey: publicKey))
          }
        }
      }
  }
}

extension View {
  func feedEventPresentations(_ presenter: FeedEventPresenter) -> some View {
    modifier(FeedEventPresentations(presenter: presenter))
  }
}

struct EventView: View {

  // MARK: - Properties

  private static let mediaAspectRatio = EventMediaLayout.fallbackAspectRatio
  private static let mediaCornerRadius: CGFloat = 14

  // ENVIROMENT OBJECTS
  @EnvironmentObject var nostrData: NostrData
  @EnvironmentObject var navigation: AppNavigation
  @EnvironmentObject var keyManager: KeyManager
  @EnvironmentObject var coordinator: Coordinator
  @EnvironmentObject var contentSafety: ContentSafetyStore
  @EnvironmentObject private var mediaPresenter: EventMediaPresenter
  @EnvironmentObject private var eventPresenter: FeedEventPresenter
  @Environment(\.modelContext) private var modelContext

  // LAUNCH OBJECTS TO OBSERVE
  let event: EventViewModel
  var onInteractionRequiresKey: (() -> Void)?
  private let layout: EventViewLayout
  /// Author of the note this one answers, for "Replying to @name".
  private let replyingToPublicKey: String?
  private let presentation: EventPresentationModel
  @Query private var reactions: [RReaction]
  @Query private var zapReceipts: [RZapReceipt]
  @Query private var reposts: [RRepost]
  @Query private var comments: [RTextNote]
  @Query private var cachedThreadReplies: [RThreadEvent]
  @Query private var userProfiles: [RUserProfile]
  @Query private var reposterProfiles: [RUserProfile]
  @Query private var mentionedProfiles: [RUserProfile]

  // EVENT ACTIONS DIALOG
  @State private var isPublishingReport = false
  @State private var isPublishingReaction = false
  @State private var isPublishingRepost = false
  @State private var pendingReactionEventID: String?
  @State private var pendingRepostEventID: String?
  @State private var likePopID = UUID()

  // IMAGE BLUR AND FULLSCREEN MODE TOGGLES

  @State private var isBlurred = true
  @State private var loadedAttachmentURLs = Set<String>()
  @State private var loadedMediaAspectRatios: [URL: CGFloat] = [:]
  @State private var isContentExpanded = false

  init(
    threadItem: ThreadItem,
    layout: EventViewLayout = .standard,
    replyingToPublicKey: String? = nil,
    onInteractionRequiresKey: (() -> Void)? = nil
  ) {
    self.init(
      event: EventViewModel(threadItem: threadItem),
      onInteractionRequiresKey: onInteractionRequiresKey,
      layout: layout,
      replyingToPublicKey: replyingToPublicKey
    )
  }

  private init(
    event: EventViewModel,
    onInteractionRequiresKey: (() -> Void)? = nil,
    layout: EventViewLayout = .standard,
    replyingToPublicKey: String? = nil
  ) {
    self.event = event
    self.onInteractionRequiresKey = onInteractionRequiresKey
    self.layout = layout
    self.replyingToPublicKey = replyingToPublicKey
    self.presentation = EventRenderCache.shared.rendered(for: event)

    let reactedEventID = event.id
    var descriptor = FetchDescriptor<RReaction>(
      predicate: #Predicate { $0.reactedEventId == reactedEventID },
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    descriptor.fetchLimit = 100
    _reactions = Query(descriptor)

    let zappedEventID = event.id
    var zapDescriptor = FetchDescriptor<RZapReceipt>(
      predicate: #Predicate { $0.targetEventId == zappedEventID },
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    zapDescriptor.fetchLimit = 200
    _zapReceipts = Query(zapDescriptor)

    let repostedEventID = event.id
    var repostDescriptor = FetchDescriptor<RRepost>(
      predicate: #Predicate { $0.targetEventId == repostedEventID },
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    repostDescriptor.fetchLimit = 100
    _reposts = Query(repostDescriptor)

    let commentedEventID = event.id
    var commentsDescriptor = FetchDescriptor<RTextNote>(
      predicate: #Predicate { note in
        note.eventId != commentedEventID
          && note.replyEventId == commentedEventID
      },
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    commentsDescriptor.fetchLimit = 120
    _comments = Query(commentsDescriptor)

    let parentKey = event.threadTarget.focused.canonicalKey
    var threadRepliesDescriptor = FetchDescriptor<RThreadEvent>(
      predicate: #Predicate { $0.parentKey == parentKey },
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    threadRepliesDescriptor.fetchLimit = 120
    _cachedThreadReplies = Query(threadRepliesDescriptor)

    let profilePublicKey = event.pubkey
    var profileDescriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == profilePublicKey }
    )
    profileDescriptor.fetchLimit = 1
    _userProfiles = Query(profileDescriptor)

    let reposterPublicKey = event.repost?.publicKey ?? ""
    var reposterDescriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == reposterPublicKey }
    )
    reposterDescriptor.fetchLimit = 1
    _reposterProfiles = Query(reposterDescriptor)

    let mentionedPublicKeys = Set(
      NostrInlineText.profileMentionPublicKeys(in: event.content).prefix(8)
    )
    let mentionedProfileDescriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { mentionedPublicKeys.contains($0.publicKey) }
    )
    _mentionedProfiles = Query(mentionedProfileDescriptor)
  }

  var body: some View {
    EventCardSurface(
      event: event,
      layout: layout,
      displayName: displayName,
      profileAvatarURL: profileAvatarURL,
      isAuthorNIP05Verified: isAuthorNIP05Verified,
      reposterDisplayName: reposterDisplayName,
      reposterAvatarURL: reposterProfiles.first?.avatarUrl,
      isReposterNIP05Verified: isReposterNIP05Verified,
      updatesTimestampPeriodically: true,
      navigateToProfile: navigateToProfile,
      navigateToReposterProfile: nil,
      replyContext: replyingToPublicKey.map { AnyView(ReplyingToLabel(publicKey: $0)) },
      actionsMenu: {
        eventActionsMenu
      },
      content: {
        eventContentAndActions
      }
    )
    .onAppear {
      resetBlurState()
    }
    .task(id: event.id) {
      nostrData.requestZapReceipts(forEventID: event.id)
    }
    .task(id: authorNIP05VerificationTaskID) {
      await verifyAuthorNIP05IfNeeded()
    }
    .task(id: reposterNIP05VerificationTaskID) {
      await verifyReposterNIP05IfNeeded()
    }
    .task(id: mentionProfileResolutionTaskID) {
      requestMissingMentionProfiles()
    }
    .task(id: authorProfileMetadataTaskID) {
      await requestAuthorProfileIfNeeded()
    }
    .onChange(of: coordinator.blurredImages) { _, _ in
      resetBlurState()
    }
    .onChange(of: isLiked) { _, newValue in
      guard newValue else { return }
      pendingReactionEventID = nil
    }
  }

  @ViewBuilder
  private var eventContentAndActions: some View {
    switch event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) {
    case .display:
      if let content = presentation.contentWithoutImageLinks ?? presentation.contentFormatted,
        !content.characters.isEmpty
      {
        contentView(for: content)
      }

      ForEach(presentation.eventReferences) { reference in
        EventReferencePreview(reference: reference, sourceEventID: event.id)
      }

      ForEach(presentation.articleReferences) { reference in
        AddressReferencePreview(reference: reference)
      }

      if let poll = event.poll {
        NostrPollView(poll: poll)
      }

      if let soundCloud = presentation.soundCloud {
        SoundCloudEventPlayer(embed: soundCloud)
      }

      if let youTube = presentation.youTube {
        YouTubeEventPlayer(embed: youTube)
      }

      mediaContent
      if layout == .threadFocus {
        EventFullTimestamp(date: event.createdAt)
      }
      eventFooter
    case .sensitiveUnavailable:
      SensitiveContentUnavailableView()
    }
  }

  private func navigateToProfile() {
    navigation.push(.profile(publicKey: event.pubkey))
  }

  private var profileAvatarURL: URL? {
    userProfiles.first?.avatarUrl ?? event.profileAvatarURL
  }

  private var displayName: String {
    if let name = userProfiles.first?.name, name.isValidName() {
      return name
    }

    if let name = event.profileName, name.isValidName() {
      return name
    }

    return "Anonymous"
  }

  private var isAuthorNIP05Verified: Bool {
    userProfiles.first?.verifiedNIP05 != nil
  }

  private var authorProfileMetadataTaskID: String {
    let ready = userProfiles.first?.hasFeedDisplayMetadata == true
    return "\(event.pubkey.lowercased())|\(ready)"
  }

  @MainActor
  private func requestAuthorProfileIfNeeded() async {
    guard userProfiles.first?.hasFeedDisplayMetadata != true else { return }
    // The author's own relays too: a profile often isn't on this device's.
    // `userProfiles` (@Query) shows it as soon as it is stored.
    await AuthorProfileRefresher.shared.refresh(
      publicKeys: [event.pubkey.lowercased()], nostrData: nostrData)
  }

  private var authorNIP05VerificationTaskID: String {
    let identifier = userProfiles.first?.nip05
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? ""
    return "\(event.pubkey.lowercased())|\(identifier)"
  }

  @MainActor
  private func verifyAuthorNIP05IfNeeded() async {
    let identifier = userProfiles.first?.nip05
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard NIP05.parse(identifier) != nil else { return }

    await nostrData.verifyNIP05IfNeeded(
      forPublicKey: event.pubkey,
      identifier: identifier
    )
  }

  private var reposterDisplayName: String {
    if let name = reposterProfiles.first?.name, name.isValidName() {
      return name
    }

    guard let publicKey = event.repost?.publicKey else {
      return "Someone"
    }

    return bech32_pubkey(publicKey)?.accordionString(index: 8)
      ?? publicKey.accordionString(index: 8)
  }

  private var isReposterNIP05Verified: Bool {
    reposterProfiles.first?.verifiedNIP05 != nil
  }

  private var mentionPublicKeys: [String] {
    Array(NostrInlineText.profileMentionPublicKeys(in: event.content).prefix(8))
  }

  private var mentionProfileNames: [String: String] {
    Dictionary(
      mentionedProfiles.map { ($0.publicKey, $0.name) },
      uniquingKeysWith: { first, _ in first }
    )
  }

  private var mentionProfileResolutionTaskID: String {
    let cachedNames = mentionProfileNames
      .map { "\($0.key):\($0.value)" }
      .sorted()
      .joined(separator: "|")
    return "\(event.id)|\(mentionPublicKeys.joined(separator: ","))|\(cachedNames)"
  }

  @MainActor
  private func requestMissingMentionProfiles() {
    let names = mentionProfileNames
    let missing = Set(mentionPublicKeys.filter {
      (names[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
    })
    guard !missing.isEmpty else { return }
    // One batched lookup; `mentionedProfiles` (@Query) picks up the names.
    Task {
      await AuthorProfileRefresher.shared.refresh(publicKeys: missing, nostrData: nostrData)
    }
  }

  private var reposterNIP05VerificationTaskID: String {
    let publicKey = event.repost?.publicKey.lowercased() ?? ""
    let identifier = reposterProfiles.first?.nip05
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? ""
    return "\(publicKey)|\(identifier)"
  }

  @MainActor
  private func verifyReposterNIP05IfNeeded() async {
    guard let publicKey = event.repost?.publicKey, publicKey != event.pubkey else { return }
    let identifier = reposterProfiles.first?.nip05
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard NIP05.parse(identifier) != nil else { return }

    await nostrData.verifyNIP05IfNeeded(
      forPublicKey: publicKey,
      identifier: identifier
    )
  }

  private var selectedPublicKeyHex: String? {
    keyManager.selectedPublicKeyHex
  }

  private var isLiked: Bool {
    guard let selectedPublicKeyHex else { return false }
    return reactions.contains {
      $0.reactedEventId == event.id
        && $0.reactorPublicKey == selectedPublicKeyHex
        && $0.isLike
    }
  }

  private var isVisuallyLiked: Bool {
    isLiked || pendingReactionEventID != nil
  }

  private var isReposted: Bool {
    guard let selectedPublicKeyHex else { return false }
    return reposts.contains {
      $0.targetEventId == event.id && $0.publicKey == selectedPublicKeyHex
    }
  }

  private var isVisuallyReposted: Bool {
    isReposted || pendingRepostEventID != nil
  }

  private var isCommentedByCurrentUser: Bool {
    guard let selectedPublicKeyHex else { return false }
    let key = selectedPublicKeyHex.lowercased()
    if comments.contains(where: { $0.publicKey.lowercased() == key }) {
      return true
    }
    return cachedThreadReplies.contains {
      $0.threadItem()?.publicKey.lowercased() == key
    }
  }

  private var isZappedByCurrentUser: Bool {
    guard let selectedPublicKeyHex else { return false }
    let key = selectedPublicKeyHex.lowercased()
    return zapReceipts.contains {
      !$0.isAnonymous && $0.senderPublicKey.lowercased() == key
    }
  }

  private var likeCount: Int {
    var likerPublicKeys = Set<String>()

    for reaction in reactions where reaction.isLike {
      likerPublicKeys.insert(reaction.reactorPublicKey)
    }

    if let selectedPublicKeyHex, pendingReactionEventID != nil {
      likerPublicKeys.insert(selectedPublicKeyHex)
    }

    return likerPublicKeys.count
  }

  private var commentCount: Int {
    var commentIDs = Set(comments.map(\.eventId))
    commentIDs.formUnion(cachedThreadReplies.map(\.eventId))
    return commentIDs.count
  }

  private var repostCount: Int {
    var keys = Set(reposts.map(\.publicKey))
    if let selectedPublicKeyHex, pendingRepostEventID != nil {
      keys.insert(selectedPublicKeyHex)
    }
    return keys.count
  }

  private var zapCount: Int {
    zapReceipts.count
  }

  private var zapAmountSatoshis: Int {
    let millisatoshis = zapReceipts.reduce(Int64(0)) { partialResult, receipt in
      let sum = partialResult.addingReportingOverflow(receipt.amountMillisatoshis)
      return sum.overflow ? Int64.max : sum.partialValue
    }
    return Int(min(max(0, millisatoshis / 1_000), Int64(Int.max)))
  }

  private var zapSenders: [ZapSenderSummary] {
    let totals = ZapSenderAggregation.grouped(receipts: Array(zapReceipts))
    let keys = Set(totals.filter { !$0.isAnonymous }.map(\.publicKey))
    guard !keys.isEmpty else {
      return ZapSenderSummary.make(totals: totals, profiles: [:])
    }

    let descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { keys.contains($0.publicKey) }
    )
    let fetched = (try? modelContext.fetch(descriptor)) ?? []
    let profiles = Dictionary(fetched.map { ($0.publicKey, $0) }, uniquingKeysWith: { first, _ in first })
    return ZapSenderSummary.make(totals: totals, profiles: profiles)
  }

  private func openZappersSheet() {
    eventPresenter.sheet = .zappers(eventID: event.id, senders: zapSenders)
  }

  @ViewBuilder
  private var eventFooter: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 0) {
        reactionControl
          .frame(maxWidth: .infinity, alignment: .leading)
        commentControl
          .frame(maxWidth: .infinity, alignment: .leading)
        repostControl
          .frame(maxWidth: .infinity, alignment: .leading)
        if zapCount > 0 {
          zapReceiptIndicator
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        shareControl
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      if !zapSenders.isEmpty {
        ZapSenderRow(senders: zapSenders)
          .id(event.id)
      }
    }
    .padding(.top, 6)
  }

  @ViewBuilder
  private var reactionControl: some View {
    Button {
      publishLike()
    } label: {
      LikeControlLabel(
        isLiked: isVisuallyLiked,
        isPublishing: isPublishingReaction,
        popID: likePopID,
        count: likeCount
      )
    }
    .buttonStyle(ReactionButtonStyle())
    .disabled(isPublishingReaction)
    .accessibilityLabel(isVisuallyLiked ? "Liked" : "Like")
    .accessibilityValue("\(likeCount) likes")
  }

  @ViewBuilder
  private var commentControl: some View {
    Button {
      navigation.push(.thread(target: event.threadTarget))
    } label: {
      EventCountIconLabel(
        systemImage: "bubble.left",
        activeSystemImage: "bubble.left",
        count: commentCount,
        isActive: false,
        activeColor: .primary
      )
    }
    .buttonStyle(.plain)
    .accessibilityLabel(isCommentedByCurrentUser ? "Commented" : "Comments")
    .accessibilityValue("\(commentCount) comments")
  }

  @ViewBuilder
  private var repostControl: some View {
    Menu {
      Button {
        publishRepost()
      } label: {
        Label("Repost", systemImage: "arrow.2.squarepath")
      }
      .disabled(isReposted)

      Button {
        openQuoteComposer()
      } label: {
        Label("Quote", systemImage: "square.and.pencil")
      }
    } label: {
      EventCountIconLabel(
        systemImage: "arrow.2.squarepath",
        activeSystemImage: "arrow.2.squarepath",
        count: repostCount,
        isActive: false,
        activeColor: .primary,
        showsCheck: isVisuallyReposted
      )
    }
    .buttonStyle(.plain)
    .disabled(isPublishingRepost)
    .accessibilityLabel(isVisuallyReposted ? "Reposted" : "Repost")
    .accessibilityValue("\(repostCount) reposts")
  }

  private var zapReceiptIndicator: some View {
    Button(action: openZappersSheet) {
      EventCountIconLabel(
        systemImage: "bolt",
        activeSystemImage: "bolt.fill",
        count: zapAmountSatoshis,
        isActive: isZappedByCurrentUser,
        activeColor: .orange
      )
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Zaps received")
    .accessibilityValue("\(zapAmountSatoshis) satoshis in \(zapCount) zaps")
    .accessibilityHint("Shows everyone who zapped this post")
  }

  @ViewBuilder
  private var shareControl: some View {
    Button(action: openShareSheet) {
      Image(systemName: "paperplane")
        .font(.system(size: 17, weight: .semibold))
        .foregroundColor(.primary)
        .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Share")
  }

  @ViewBuilder
  private var eventActionsMenu: some View {
    Menu {
      if !navigation.isShowingProfile(event.pubkey) {
        Button {
          navigateToProfile()
        } label: {
          Label("Open Profile", systemImage: "person.crop.circle")
        }
      }

      Button {
        copyEventContent()
      } label: {
        Label("Copy Content", systemImage: "doc.on.doc")
      }

      Button {
        copyEventID()
      } label: {
        Label("Copy Event ID", systemImage: "number")
      }

      CopyEventReferenceButtons(event: event)

      Button {
        copyUserPublicKey()
      } label: {
        Label("Copy npub", systemImage: "key.horizontal")
      }

      Button {
        copyProfileURL()
      } label: {
        Label("Copy Profile Link", systemImage: "link")
      }

      Button {
        navigation.push(.qr(publicKey: event.pubkey))
      } label: {
        Label("QR Code", systemImage: "qrcode")
      }

      Divider()

      Button {
        contentSafety.hideEvent(event.id)
        EfimerousManager.shared.showMessage("Post hidden")
      } label: {
        Label("Hide Post", systemImage: "eye.slash")
      }

      if event.pubkey != selectedPublicKeyHex {
        Button(role: .destructive) {
          blockEventAuthor()
        } label: {
          Label("Block Account", systemImage: "hand.raised")
        }
      }

      reportMenu
    } label: {
      Group {
        if isPublishingReport {
          ProgressView()
            .controlSize(.small)
        } else {
          Image(systemName: "ellipsis")
            .font(.system(size: 17, weight: .semibold))
        }
      }
      .foregroundColor(.primary)
      .frame(width: 32, height: 32)
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(isPublishingReport)
    .accessibilityLabel("More")
  }

  @ViewBuilder
  private var mediaContent: some View {
    EventAudioAttachment(presentation: presentation)

    if let linkPreview = presentation.linkPreview {
      LinkPreviewCard(descriptor: linkPreview)
    }

    if let inlineImage = presentation.inlineImage {
      EventDecodedImageAttachment(image: inlineImage, isBlurred: $isBlurred)
    }

    if let videoUrl = presentation.videoUrl {
      if shouldLoadAttachment(videoUrl) {
        let mediaItem = EventFullscreenMediaItem.video(url: videoUrl)

        mediaContainer(aspectRatio: mediaAspectRatio(for: videoUrl)) {
          EventVideoAttachment(url: videoUrl) { posterSize in
            recordMediaAspectRatio(posterSize, for: videoUrl)
          } onOpenFullscreen: {
            openFullscreenMedia(mediaItem)
          }
        }
      } else {
        attachmentPlaceholder(for: [videoUrl], includesVideo: true)
      }
    } else {
      let imageUrls = presentation.imageUrls

      if imageUrls.count > 1 {
        if imageUrls.allSatisfy(shouldLoadAttachment) {
          TabView {
            ForEach(Array(imageUrls.enumerated()), id: \.offset) { _, imageUrl in
              imageView(for: imageUrl)
                .padding(.vertical, 2)
            }
          }
          .tabViewStyle(.page(indexDisplayMode: .automatic))
          .aspectRatio(mediaAspectRatio(for: imageUrls[0]), contentMode: .fit)
        } else {
          attachmentPlaceholder(for: imageUrls)
        }
      } else if let imageUrl = imageUrls.first {
        if shouldLoadAttachment(imageUrl) {
          imageView(for: imageUrl)
        } else {
          attachmentPlaceholder(for: [imageUrl])
        }
      }
    }
  }

  private var userPublicKeyBech32: String {
    bech32_pubkey(event.pubkey) ?? event.pubkey
  }

  @ViewBuilder
  private func contentView(for content: AttributedString) -> some View {
    let resolvedContent = NostrInlineText.resolvingProfileMentions(
      in: content,
      displayNamesByPublicKey: mentionProfileNames
    )

    ExpandableEventText(content: resolvedContent, isExpanded: $isContentExpanded)
    .padding(.top, 2)
    .environment(\.openURL, OpenURLAction { url in
      guard let route = NostrInlineText.route(for: url) else { return .systemAction }
      navigation.push(route)
      return .handled
    })
  }

  private var profileURL: String {
    "https://nostr.com/\(userPublicKeyBech32)"
  }

  private var sensitiveReportTitle: String {
    event.isSensitiveContent ? "Sensitive Content Warning" : "Missing Content Warning"
  }

  private var sensitiveReportNote: String {
    if event.isSensitiveContent {
      return "Reported sensitive content warning: \(event.sensitiveContentLabel)"
    }

    return "Reported as sensitive content or missing content warning."
  }

  private func copyEventContent() {
    let content = event.content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !content.isEmpty else {
      EfimerousManager.shared.showMessage("No content to copy")
      return
    }

    UIPasteboard.general.string = content
    EfimerousManager.shared.showMessage("Copied")
  }

  private func copyEventID() {
    UIPasteboard.general.string = event.id
    EfimerousManager.shared.showMessage("Copied")
  }

  private func copyUserPublicKey() {
    UIPasteboard.general.string = userPublicKeyBech32
    EfimerousManager.shared.showMessage("Copied")
  }

  private func copyProfileURL() {
    UIPasteboard.general.string = profileURL
    EfimerousManager.shared.showMessage("Copied")
  }

  private func openShareSheet() {
    guard keyManager.selectedPrivateKeyHex != nil else {
      requestKey()
      return
    }

    eventPresenter.sheet = .share(event: event, authorDisplayName: displayName)
  }

  private func requestKey() {
    if let onInteractionRequiresKey {
      onInteractionRequiresKey()
    } else {
      eventPresenter.sheet = .keyGenerator
    }
  }

  private func openQuoteComposer() {
    guard keyManager.selectedPrivateKeyHex != nil else {
      requestKey()
      return
    }

    eventPresenter.sheet = .quote(
      QuoteComposerContext(
        event: event,
        authorDisplayName: displayName,
        authorAvatarURL: profileAvatarURL
      )
    )
  }

  private var reportMenu: some View {
    Menu {
      if ModerationConfiguration.current.isConfigured {
        NavigationLink("Report to a", value: AppNavigation.Route.safetyReport(
          target: .event(id: event.id, authorPublicKey: event.pubkey), threadTarget: event.threadTarget
        ))
      }
      if let reportURL = AppSafetyContact.reportURL(
        target: .event(id: event.id, authorPublicKey: event.pubkey)
      ) {
        Link(destination: reportURL) {
          Label("Email Safety Support", systemImage: "envelope")
        }
      }

      Section(
        ModerationConfiguration.current.isConfigured
          ? "Public Nostr Report. The post is hidden immediately. Your signed report is sent to your active relays and to a's safety team."
          : "Public Nostr Report. The post is hidden immediately. When signing is available, the report is published to your active relays."
      ) {
        Button(NIP56.ReportType.nudity.title, role: .destructive) {
          publishReport(type: .nudity)
        }
        Button(sensitiveReportTitle, role: .destructive) {
          publishReport(
            type: event.isSensitiveContent ? .nudity : .other,
            note: sensitiveReportNote
          )
        }
        Button(NIP56.ReportType.spam.title, role: .destructive) {
          publishReport(type: .spam)
        }
        Button(NIP56.ReportType.illegal.title, role: .destructive) {
          publishReport(type: .illegal)
        }
        Button(NIP56.ReportType.malware.title, role: .destructive) {
          publishReport(type: .malware)
        }
        Button(NIP56.ReportType.impersonation.title, role: .destructive) {
          publishReport(type: .impersonation)
        }
        Button(NIP56.ReportType.profanity.title, role: .destructive) {
          publishReport(type: .profanity)
        }
        Button(NIP56.ReportType.other.title, role: .destructive) {
          publishReport(type: .other)
        }
      }
    } label: {
      Label("Report", systemImage: "exclamationmark.bubble")
    }
  }

  private func publishLike() {
    guard !isPublishingReaction else { return }
    guard !isLiked else { return }

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else {
      requestKey()
      return
    }

    let relayUrls = selectedRelayURLs()
    guard !relayUrls.isEmpty else {
      EfimerousManager.shared.showMessage("Select at least one relay")
      return
    }

    do {
      let draft = NIP25.reaction(
        eventID: event.id,
        publicKey: event.pubkey,
        content: "+",
        eventKind: event.kind,
        relayHint: event.threadTarget.focused.primaryRelayHint,
        address: eventAddress
      )
      let reactionEvent = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)

      likePopID = UUID()
      withAnimation(.spring(response: 0.16, dampingFraction: 0.62)) {
        pendingReactionEventID = reactionEvent.event.id
        isPublishingReaction = true
      }
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
      cacheReactionEvent(reactionEvent.event)
      publishReaction(reactionEvent, to: relayUrls)
    } catch {
      EfimerousManager.shared.showMessage("Could not create reaction")
    }
  }

  private func publishRepost() {
    guard !isPublishingRepost else { return }
    guard !isReposted else { return }

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else {
      requestKey()
      return
    }

    let relayUrls = selectedRelayURLs()
    guard !relayUrls.isEmpty else {
      EfimerousManager.shared.showMessage("Select at least one relay")
      return
    }

    do {
      let draft = NIP18.repost(
        eventID: event.id,
        publicKey: event.pubkey,
        eventKind: event.kind,
        relayHint: event.threadTarget.focused.primaryRelayHint
      )
      let repostEvent = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)

      withAnimation(.spring(response: 0.16, dampingFraction: 0.7)) {
        pendingRepostEventID = repostEvent.event.id
        isPublishingRepost = true
      }
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
      if event.kind == 1 {
        _ = nostrData.persistPublishedRepost(
          repostEvent.event,
          originalEventID: event.id,
          originalPublicKey: event.pubkey,
          originalContent: event.content,
          originalCreatedAt: event.createdAt,
          originalIsSensitiveContent: event.isSensitiveContent,
          originalSensitiveContentReason: event.sensitiveContentReason
        )
      } else {
        _ = nostrData.persistPublishedGenericRepost(repostEvent.event)
      }
      publishRepost(repostEvent, to: relayUrls)
    } catch {
      EfimerousManager.shared.showMessage("Could not create repost")
    }
  }

  private func publishRepost(_ repostEvent: PostEventContent, to relayUrls: [URL]) {
    var completedCount = 0
    var failedCount = 0

    for relayUrl in relayUrls {
      repostEvent.sendToNostr(relayUrl: relayUrl, contentSafety: contentSafety) { result in
        DispatchQueue.main.async {
          completedCount += 1

          if case .failure = result {
            failedCount += 1
          }

          guard completedCount == relayUrls.count else { return }
          finishRepostPublishing(relayCount: relayUrls.count, failedCount: failedCount)
        }
      }
    }
  }

  private func finishRepostPublishing(relayCount: Int, failedCount: Int) {
    withAnimation(.spring(response: 0.18, dampingFraction: 0.78)) {
      isPublishingRepost = false
    }

    guard failedCount < relayCount else {
      if let pendingRepostEventID {
        removeCachedRepost(eventID: pendingRepostEventID)
      }
      withAnimation(.easeOut(duration: 0.15)) {
        pendingRepostEventID = nil
      }
      EfimerousManager.shared.showMessage("Could not send repost")
      return
    }

    pendingRepostEventID = nil
  }

  private func removeCachedRepost(eventID: String) {
    let targetEventID = eventID
    var descriptor = FetchDescriptor<RRepost>(
      predicate: #Predicate { $0.eventId == targetEventID }
    )
    descriptor.fetchLimit = 1

    guard let repost = try? modelContext.fetch(descriptor).first else {
      return
    }

    modelContext.delete(repost)
    try? modelContext.save()
  }

  private func publishReaction(_ reactionEvent: PostEventContent, to relayUrls: [URL]) {
    var completedCount = 0
    var failedCount = 0

    for relayUrl in relayUrls {
      reactionEvent.sendToNostr(relayUrl: relayUrl, contentSafety: contentSafety) { result in
        DispatchQueue.main.async {
          completedCount += 1

          if case .failure = result {
            failedCount += 1
          }

          guard completedCount == relayUrls.count else { return }
          finishReactionPublishing(relayCount: relayUrls.count, failedCount: failedCount)
        }
      }
    }
  }

  private func finishReactionPublishing(relayCount: Int, failedCount: Int) {
    withAnimation(.spring(response: 0.18, dampingFraction: 0.78)) {
      isPublishingReaction = false
    }

    guard failedCount < relayCount else {
      if let pendingReactionEventID {
        removeCachedReaction(eventID: pendingReactionEventID)
      }
      withAnimation(.easeOut(duration: 0.15)) {
        pendingReactionEventID = nil
      }
      EfimerousManager.shared.showMessage("Could not send reaction")
      return
    }

  }

  private func cacheReactionEvent(_ event: Event) {
    _ = nostrData.persistPublishedReaction(event)
  }

  private func removeCachedReaction(eventID: String) {
    nostrData.removePublishedReaction(eventID: eventID)
  }

  private func publishReport(type: NIP56.ReportType, note: String = "") {
    guard !isPublishingReport else { return }
    contentSafety.hideEvent(event.id)
    isPublishingReport = true

    NostrModerationService().publishReport(
      target: .event(id: event.id, authorPublicKey: event.pubkey),
      type: type,
      note: note.trimmingCharacters(in: .whitespacesAndNewlines),
      privateKeyHex: keyManager.selectedPrivateKeyHex,
      relayURLs: selectedRelayURLs()
    ) { result in
      finishReportPublishing(result)
    }
  }

  private func blockEventAuthor() {
    guard event.pubkey != selectedPublicKeyHex,
      contentSafety.block(event.pubkey)
    else {
      return
    }

    NostrModerationService().reconcileAndPublishMuteList(
      mutation: .block(event.pubkey),
      localBlockedPublicKeys: contentSafety.blockedPublicKeys,
      privateKeyHex: keyManager.selectedPrivateKeyHex,
      nostrData: nostrData,
      relayURLs: selectedRelayURLs()
    ) { result in
      switch result {
      case .completed(let acceptedRelayCount, _):
        EfimerousManager.shared.showMessage(
          acceptedRelayCount > 0 ? "Account blocked" : "Blocked on this device"
        )
      case .notAttempted, .couldNotCreateEvent, .remoteMuteListUnavailable:
        EfimerousManager.shared.showMessage("Blocked on this device")
      }
    }
  }

  private func selectedRelayURLs() -> [URL] {
    return nostrData.storedRelays.activeRelayAddresses.compactMap { URL(string: $0) }
  }

  private var eventAddress: String? {
    guard case .address(let coordinate, _, _, _, _) = event.threadTarget.focused else {
      return nil
    }
    return coordinate
  }

  private func finishReportPublishing(_ result: SafetyReportPublicationResult) {
    isPublishingReport = false
    EfimerousManager.shared.showMessage(result.message(localAction: "Post hidden"))
  }

  // MARK: - Image renderer honoring your existing handling
  @ViewBuilder
  private func imageView(for imageUrl: URL) -> some View {
    let mediaItem = EventFullscreenMediaItem.image(url: imageUrl)

    mediaContainer(aspectRatio: mediaAspectRatio(for: imageUrl)) {
      switch imageUrl.pathExtension.lowercased() {
      case "gif", "webp", "svg":
        AnimatedImage(
          url: imageUrl,
          context: [
            .imageThumbnailPixelSize: CGSize(width: 1_024, height: 768)
          ]
        )
          .placeholder { EventMediaSkeleton() }
          .onSuccess { image, _, _ in
            recordMediaAspectRatio(image.size, for: imageUrl)
          }
          .resizable()
          .aspectRatio(contentMode: .fit)
          .blur(radius: isBlurred ? 40 : 0)

      default:
        KFImage(imageUrl)
          .placeholder { EventMediaSkeleton() }
          .setProcessor(
            DownsamplingImageProcessor(size: CGSize(width: 1_024, height: 768))
          )
          .onSuccess { result in
            recordMediaAspectRatio(result.image.size, for: imageUrl)
          }
          .resizable()
          .cancelOnDisappear(true)
          .transition(.fade(duration: 0.16))
          .aspectRatio(contentMode: .fit)
          .blur(radius: isBlurred ? 40 : 0)
      }
    }
    .gesture(mediaTapGesture(for: mediaItem))
    .accessibilityAction {
      openFullscreenMedia(mediaItem)
    }
  }

  private func mediaContainer<Content: View>(
    aspectRatio: CGFloat,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    GeometryReader { proxy in
      content()
        .frame(width: proxy.size.width, height: proxy.size.height)
        .clipped()
    }
    .aspectRatio(aspectRatio, contentMode: .fit)
    .frame(maxWidth: .infinity, alignment: .leading)
    .clipShape(RoundedRectangle(cornerRadius: Self.mediaCornerRadius, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: Self.mediaCornerRadius, style: .continuous))
  }

  private func mediaTapGesture(for mediaItem: EventFullscreenMediaItem) -> some Gesture {
    TapGesture()
      .onEnded {
        guard event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) == .display else {
          return
        }

        if isBlurred {
          withAnimation(.easeOut(duration: 0.16)) {
            isBlurred = false
          }
          return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        mediaPresenter.present(mediaItem)
      }
  }

  private func openFullscreenMedia(_ mediaItem: EventFullscreenMediaItem) {
    guard event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) == .display else {
      return
    }

    if isBlurred {
      withAnimation(.easeOut(duration: 0.16)) {
        isBlurred = false
      }
      return
    }

    mediaPresenter.present(mediaItem)
  }

  private var shouldBlurMediaByDefault: Bool {
    coordinator.blurredImages
  }

  private func resetBlurState() {
    isBlurred = shouldBlurMediaByDefault
  }

  private func shouldLoadAttachment(_ url: URL) -> Bool {
    guard event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) == .display else {
      return false
    }

    if loadedAttachmentURLs.contains(url.absoluteString) {
      return true
    }

    switch coordinator.selectedAttachmentLoadingMode {
    case .automatically:
      return true
    case .askFirst:
      return false
    }
  }

  @ViewBuilder
  private func attachmentPlaceholder(for urls: [URL], includesVideo: Bool = false) -> some View {
    EventAttachmentPlaceholder(
      count: urls.count,
      includesVideo: includesVideo,
      aspectRatio: urls.first.map(mediaAspectRatio(for:)) ?? Self.mediaAspectRatio,
      action: {
        loadAttachments(urls)
      }
    )
  }

  private func mediaAspectRatio(for url: URL) -> CGFloat {
    loadedMediaAspectRatios[url]
      ?? EventMediaAspectRatioCache.shared.aspectRatio(for: url)
      ?? presentation.aspectRatio(for: url)
      ?? Self.mediaAspectRatio
  }

  private func recordMediaAspectRatio(_ size: CGSize, for url: URL) {
    guard let aspectRatio = EventMediaAspectRatioCache.shared.record(size: size, for: url) else {
      return
    }
    guard loadedMediaAspectRatios[url] != aspectRatio else { return }

    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      loadedMediaAspectRatios[url] = aspectRatio
    }
  }

  private func loadAttachments(_ urls: [URL]) {
    guard event.contentPresentation(hideGeneralWarnings: coordinator.hideGeneralContentWarnings) == .display else {
      return
    }

    withAnimation(.easeOut(duration: 0.16)) {
      for url in urls {
        loadedAttachmentURLs.insert(url.absoluteString)
      }
      resetBlurState()
    }
  }

}

private struct ZapSenderRow: View {
  private let compactAvatarLimit = 10
  let senders: [ZapSenderSummary]
  @State private var isExpanded = false

  var body: some View {
    ScrollView(.horizontal) {
      Button {
        isExpanded.toggle()
      } label: {
        HStack(spacing: 6) {
          if isExpanded {
            Image(systemName: "chevron.left")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
          } else {
            Image(systemName: "bolt.fill")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.orange)
              .accessibilityHidden(true)
            
              Text(senders.reduce(0, {result, sender in result + sender.amountSatoshis}).compactFormatted)
                .monospacedDigit()
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
          }

          HStack(spacing: isExpanded ? 6 : -5) {
            ForEach(isExpanded ? senders[...] : senders.prefix(compactAvatarLimit)) { sender in
              ZapSenderPill(sender: sender, isExpanded: isExpanded)
            }
          }

          if !isExpanded && senders.count > compactAvatarLimit {
            Text("+\(senders.count - compactAvatarLimit) more")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
          }
        }
        .padding(.horizontal, isExpanded ? 0 : 10)
        .padding(.vertical, isExpanded ? 0 : 6)
        .background {
          if !isExpanded {
            Capsule().fill(.fill.tertiary)
          }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
      .accessibilityHint(isExpanded ? "Hides zap details" : "Shows zap details")
    }
    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
  }
}

private struct ZapSenderPill: View {
  let sender: ZapSenderSummary
  let isExpanded: Bool

  var body: some View {
    HStack(spacing: 8) {
      AvatarView(
        publicKey: sender.isAnonymous ? "" : sender.publicKey,
        url: sender.profile?.avatarURL,
        size: 22,
        animatesFallbackEyes: false
      )

      if isExpanded {
        HStack(spacing: 2) {
          Image(systemName: "bolt.fill")
          Text(sender.amountSatoshis.compactFormatted)
            .monospacedDigit()
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.orange)

        Text(sender.displayName)
          .font(.caption.weight(.semibold))
          .lineLimit(1)
      }
    }
    .padding(.horizontal, isExpanded ? 10 : 0)
    .padding(.vertical, isExpanded ? 6 : 0)
    .background {
      if isExpanded {
        Capsule().fill(.fill.tertiary)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabel)
  }

  private var accessibilityLabel: String {
    "\(sender.displayName) zapped this, \(sender.amountSatoshis) sats"
  }
}

private struct ZapSendersSheet: View {
  let senders: [ZapSenderSummary]
  let onOpenProfile: (String) -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List(senders) { sender in
        Button {
          guard !sender.isAnonymous else { return }
          onOpenProfile(sender.publicKey)
        } label: {
          HStack(spacing: 12) {
            AvatarView(
              publicKey: sender.isAnonymous ? "" : sender.publicKey,
              url: sender.profile?.avatarURL,
              size: 40,
              animatesFallbackEyes: false
            )

            VStack(alignment: .leading, spacing: 2) {
              Text(sender.displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

              Text(detailText(for: sender))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if !sender.isAnonymous {
              Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
            }
          }
        }
        .buttonStyle(.plain)
        .disabled(sender.isAnonymous)
        .accessibilityLabel(accessibilityLabel(for: sender))
      }
      .listStyle(.plain)
      .navigationTitle("Zaps")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Done") {
            dismiss()
          }
        }
      }
    }
  }

  private func detailText(for sender: ZapSenderSummary) -> String {
    let zapWord = sender.zapCount == 1 ? "zap" : "zaps"
    if sender.amountSatoshis > 0 {
      return "\(sender.zapCount.compactFormatted) \(zapWord) · \(sender.amountSatoshis.compactFormatted) sats"
    }
    return "\(sender.zapCount.compactFormatted) \(zapWord)"
  }

  private func accessibilityLabel(for sender: ZapSenderSummary) -> String {
    "\(sender.displayName), \(detailText(for: sender))"
  }
}

private struct EventCountIconLabel: View {
  let systemImage: String
  let activeSystemImage: String
  let count: Int
  let isActive: Bool
  let activeColor: Color
  var showsCheck: Bool = false

  var body: some View {
    HStack(spacing: 2) {
      ZStack {
        Image(systemName: isActive ? activeSystemImage : systemImage)
          .font(.system(size: 17, weight: .semibold))

        if showsCheck {
          Image(systemName: "checkmark")
            .font(.system(size: 8, weight: .bold))
        }
      }
      .foregroundStyle(isActive ? activeColor : Color.primary)
      .frame(width: 24, height: 24)
      .offset(y: 1)

      if count > 0 {
        Text(compactCount)
          .font(.subheadline.weight(.light))
          .monospacedDigit()
          .foregroundStyle(isActive ? activeColor : Color.primary)
          .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .leading)
    .contentShape(Rectangle())
  }

  private var compactCount: String {
    count.compactFormatted
  }
}

private struct EventShareSheet: View {
  let event: EventViewModel
  let authorDisplayName: String
  let onOpenChat: (String) -> Void

  @EnvironmentObject private var outbox: DirectMessageOutbox

  @Environment(\.dismiss) private var dismiss
  @Environment(\.modelContext) private var modelContext
  @EnvironmentObject private var keyManager: KeyManager
  @EnvironmentObject private var contentSafety: ContentSafetyStore

  @State private var searchText = ""
  @State private var profileResults: [RUserProfile] = []
  @State private var recentRecipientPublicKeys: [String] = []
  @State private var followingPublicKeys: [String] = []
  @State private var suggestions: [RUserProfile] = []
  @State private var searchTask: Task<Void, Never>?
  @State private var sendingPublicKey: String?
  @State private var errorMessage: String?
  @State private var showKeyGenerator = false

  var body: some View {
    NavigationStack {
      List {
        if activePublicKey == nil {
          noKeySection
        } else {
          eventPreviewSection
          searchSection
          directRecipientSection
          recipientsSection
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("Share")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            dismiss()
          }
        }
      }
      .onAppear {
        refreshSuggestions()
      }
      .onChange(of: searchText) { _, _ in
        scheduleSearch()
      }
      .onDisappear {
        searchTask?.cancel()
      }
      .sheet(isPresented: $showKeyGenerator) {
        NavigationStack {
          KeyGen(initialMode: .generate)
            .environmentObject(keyManager)
        }
      }
    }
  }

  private var activePublicKey: String? {
    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else { return nil }
    return privkey_to_pubkey(privkey: privateKeyHex)
  }

  private var trimmedSearchText: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var normalizedSearchText: String {
    trimmedSearchText.lowercased()
  }

  private var pastedPublicKey: String? {
    let normalized = normalizedSearchText
      .trimmingPrefix("@")
      .trimmingPrefix("nostr:")

    guard !normalized.isEmpty else { return nil }

    if case .pub(let publicKeyHex) = decode_bech32_key(normalized) {
      return publicKeyHex
    }

    let hexCharacters = CharacterSet(charactersIn: "0123456789abcdef")
    if normalized.count == 64,
      normalized.unicodeScalars.allSatisfy({ hexCharacters.contains($0) })
    {
      return normalized
    }

    return nil
  }

  private var shareMessage: String {
    NostrEventReference(
      id: event.id,
      relayHints: event.threadTarget.focused.relayHints,
      kind: event.kind,
      publicKey: event.pubkey
    ).canonicalLink
  }

  private var eventExcerpt: String {
    let content = NostrInlineText.displayContent(event.content)
      .replacingOccurrences(of: "\n", with: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)

    guard content.count > 120 else { return content }
    return "\(content.prefix(120))..."
  }

  @ViewBuilder
  private var noKeySection: some View {
    Section {
      VStack(spacing: 14) {
        Image(systemName: "key")
          .font(.system(size: 34, weight: .regular))
          .foregroundColor(.secondary)

        Text("Add a Key")
          .font(.title3.weight(.semibold))

        Text("Save a private key before sharing posts over encrypted messages.")
          .font(.subheadline)
          .foregroundColor(.secondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 280)

        Button("Add Key") {
          showKeyGenerator = true
        }
        .buttonStyle(.borderedProminent)
        .padding(.top, 4)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 32)
    }
    .listRowBackground(Color.clear)
  }

  private var eventPreviewSection: some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Image(systemName: "paperplane")
            .foregroundColor(.secondary)

          Text("Share Post")
            .font(.subheadline.weight(.semibold))
        }

        Text(authorDisplayName)
          .font(.caption)
          .foregroundColor(.secondary)

        if !eventExcerpt.isEmpty {
          Text(eventExcerpt)
            .font(.subheadline)
            .foregroundColor(.primary)
            .lineLimit(3)
        }

        Text(shareMessage)
          .font(.caption.monospaced())
          .foregroundColor(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      .padding(.vertical, 2)
    }
  }

  private var searchSection: some View {
    Section {
      TextField("Search or paste npub", text: $searchText, axis: .vertical)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .lineLimit(1...3)
    } header: {
      Text("Send To")
    } footer: {
      if let errorMessage {
        Text(errorMessage)
          .foregroundColor(.red)
      }
    }
  }

  @ViewBuilder
  private var directRecipientSection: some View {
    if let pastedPublicKey,
      pastedPublicKey != activePublicKey,
      !contentSafety.isBlocked(pastedPublicKey)
    {
      Section {
        ShareRecipientRow(
          publicKey: pastedPublicKey,
          profile: profile(for: pastedPublicKey),
          isSending: sendingPublicKey == pastedPublicKey,
          action: {
            sendShare(to: pastedPublicKey)
          }
        )
      } header: {
        Text("Direct")
      }
    }
  }

  @ViewBuilder
  private var recipientsSection: some View {
    if trimmedSearchText.isEmpty {
      let directKey = pastedPublicKey
      let currentUserPublicKey = activePublicKey
      let recentKeys = recentRecipientPublicKeys.filter {
        $0 != currentUserPublicKey
          && $0 != directKey
          && !contentSafety.isBlocked($0)
      }
      let recentSet = Set(recentKeys)
      let followingKeys = followingPublicKeys.filter {
        $0 != currentUserPublicKey
          && $0 != directKey
          && !recentSet.contains($0)
          && !contentSafety.isBlocked($0)
      }
      let alreadyShown = Set(recentKeys + followingKeys)
      let fallbackProfiles = suggestions.filter {
        $0.publicKey != currentUserPublicKey
          && $0.publicKey != directKey
          && !alreadyShown.contains($0.publicKey)
          && !contentSafety.isBlocked($0.publicKey)
      }

      if !recentKeys.isEmpty {
        Section("Recent Messages") {
          ForEach(recentKeys, id: \.self) { publicKey in
            ShareRecipientRow(
              publicKey: publicKey,
              profile: profile(for: publicKey),
              isSending: sendingPublicKey == publicKey,
              action: {
                sendShare(to: publicKey)
              }
            )
          }
        }
      }

      if !followingKeys.isEmpty {
        Section("Following") {
          ForEach(followingKeys, id: \.self) { publicKey in
            ShareRecipientRow(
              publicKey: publicKey,
              profile: profile(for: publicKey),
              isSending: sendingPublicKey == publicKey,
              action: {
                sendShare(to: publicKey)
              }
            )
          }
        }
      }

      if !fallbackProfiles.isEmpty {
        Section("Suggestions") {
          ForEach(fallbackProfiles, id: \.publicKey) { profile in
            ShareRecipientRow(
              publicKey: profile.publicKey,
              profile: profile,
              isSending: sendingPublicKey == profile.publicKey,
              action: {
                sendShare(to: profile.publicKey)
              }
            )
          }
        }
      }
    } else {
      let results = displayedRecipients

      if !results.isEmpty {
        Section("Profiles") {
          ForEach(results, id: \.publicKey) { profile in
            ShareRecipientRow(
              publicKey: profile.publicKey,
              profile: profile,
              isSending: sendingPublicKey == profile.publicKey,
              action: {
                sendShare(to: profile.publicKey)
              }
            )
          }
        }
      } else if pastedPublicKey == nil {
        Section {
          VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.questionmark")
              .font(.system(size: 32, weight: .regular))
              .foregroundColor(.secondary)

            Text("No Match")
              .font(.headline)

            Text("Use a full npub, or search cached profiles.")
              .font(.subheadline)
              .foregroundColor(.secondary)
              .multilineTextAlignment(.center)
              .frame(maxWidth: 280)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 28)
        }
        .listRowBackground(Color.clear)
      }
    }
  }

  private var displayedRecipients: [RUserProfile] {
    profileResults.filter {
      $0.publicKey != activePublicKey
        && $0.publicKey != pastedPublicKey
        && !contentSafety.isBlocked($0.publicKey)
    }
  }

  private func scheduleSearch() {
    searchTask?.cancel()

    let query = normalizedSearchText
    guard activePublicKey != nil,
      pastedPublicKey == nil,
      query.count >= 2
    else {
      profileResults = []
      return
    }

    searchTask = Task {
      try? await Task.sleep(for: .milliseconds(160))
      guard !Task.isCancelled else { return }

      await MainActor.run {
        refreshProfileResults(for: query)
      }
    }
  }

  private func refreshSuggestions() {
    refreshRecentRecipients()
    refreshFollowing()
    refreshCachedSuggestions()
  }

  private func refreshRecentRecipients() {
    guard let activePublicKey else {
      recentRecipientPublicKeys = []
      return
    }

    let currentUserPublicKey = activePublicKey
    var descriptor = FetchDescriptor<RDirectMessage>(
      predicate: #Predicate { message in
        message.senderPublicKey == currentUserPublicKey
      },
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    descriptor.fetchLimit = 160

    let messages = (try? modelContext.fetch(descriptor)) ?? []
    var seen = Set<String>()
    var recipients: [String] = []

    for message in messages {
      let recipientPublicKey = message.recipientPublicKey
      guard recipientPublicKey != currentUserPublicKey,
        seen.insert(recipientPublicKey).inserted
      else {
        continue
      }

      recipients.append(recipientPublicKey)
      if recipients.count == 8 { break }
    }

    recentRecipientPublicKeys = recipients
  }

  private func refreshFollowing() {
    guard let activePublicKey else {
      followingPublicKeys = []
      return
    }

    let currentUserPublicKey = activePublicKey
    var descriptor = FetchDescriptor<RContactList>(
      predicate: #Predicate { contactList in
        contactList.publicKey == currentUserPublicKey
      }
    )
    descriptor.fetchLimit = 1

    guard let contactList = try? modelContext.fetch(descriptor).first else {
      followingPublicKeys = []
      return
    }

    var seen = Set<String>()
    followingPublicKeys = Array(
      contactList.effectiveFollowingPublicKeys
        .filter { publicKey in
          publicKey != currentUserPublicKey && seen.insert(publicKey).inserted
        }
        .prefix(30)
    )
  }

  private func refreshCachedSuggestions() {
    var descriptor = FetchDescriptor<RUserProfile>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    descriptor.fetchLimit = 120

    suggestions = ((try? modelContext.fetch(descriptor)) ?? [])
      .filter { profile in
        profile.publicKey != activePublicKey
          && !contentSafety.isBlocked(profile.publicKey)
          && profileHasMetadata(profile)
      }
      .sorted {
        profileSortTitle($0).localizedCaseInsensitiveCompare(profileSortTitle($1))
          == .orderedAscending
      }
  }

  private func refreshProfileResults(for query: String) {
    var descriptor = FetchDescriptor<RUserProfile>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    descriptor.fetchLimit = 180

    let profiles = (try? modelContext.fetch(descriptor)) ?? []
    profileResults = Array(
      profiles
        .filter { profile in
          guard profile.publicKey != activePublicKey else { return false }
          guard !contentSafety.isBlocked(profile.publicKey) else { return false }
          let npub = bech32_pubkey(profile.publicKey) ?? ""
          return profile.name.lowercased().contains(query)
            || profile.about.lowercased().contains(query)
            || profile.publicKey.lowercased().contains(query)
            || npub.lowercased().contains(query)
        }
        .sorted {
          profileSortTitle($0).localizedCaseInsensitiveCompare(profileSortTitle($1))
            == .orderedAscending
        }
        .prefix(20)
    )
  }

  private func profile(for publicKey: String) -> RUserProfile? {
    if let profile = suggestions.first(where: { $0.publicKey == publicKey })
      ?? profileResults.first(where: { $0.publicKey == publicKey })
    {
      return profile
    }

    let targetPublicKey = publicKey
    var descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == targetPublicKey }
    )
    descriptor.fetchLimit = 1

    return try? modelContext.fetch(descriptor).first
  }

  private func sendShare(to peerPublicKey: String) {
    guard sendingPublicKey == nil else { return }
    guard !contentSafety.isBlocked(peerPublicKey) else {
      errorMessage = "Unblock this account before sending."
      return
    }

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else {
      showKeyGenerator = true
      return
    }

    let relayURLs = activeRelayURLs()
    guard !relayURLs.isEmpty else {
      errorMessage = "Enable at least one relay before sending."
      return
    }

    errorMessage = nil
    sendingPublicKey = peerPublicKey

    do {
      guard let sender = DirectMessageSender(privateKeyHex: privateKeyHex, relayURLs: relayURLs) else {
        throw NostrEventSigningError.invalidPrivateKey
      }
      try outbox.sendText(shareMessage, to: peerPublicKey, from: sender)
    } catch {
      sendingPublicKey = nil
      errorMessage = DirectMessageOutbox.userFacingMessage(for: error)
      return
    }

    dismiss()
    onOpenChat(peerPublicKey)
  }

  private func activeRelayURLs() -> [URL] {
    return NostrData.shared.storedRelays.activeRelayAddresses.compactMap { URL(string: $0) }
  }

  private func profileHasMetadata(_ profile: RUserProfile) -> Bool {
    profile.name.isValidName()
      || !profile.about.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || !profile.picture.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func profileSortTitle(_ profile: RUserProfile) -> String {
    if profile.name.isValidName() {
      return profile.name
    }

    return bech32_pubkey(profile.publicKey) ?? profile.publicKey
  }
}

private struct ShareRecipientRow: View {
  let publicKey: String
  let profile: RUserProfile?
  let isSending: Bool
  let action: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      AvatarView(publicKey: publicKey, url: profile?.avatarUrl, size: 42)

      VStack(alignment: .leading, spacing: 3) {
        Text(displayName)
          .font(.body.weight(.semibold))
          .foregroundColor(.primary)
          .lineLimit(1)

        Text(shortPublicKey)
          .font(.caption)
          .foregroundColor(.secondary)
          .lineLimit(1)
      }

      Spacer(minLength: 8)

      Button(action: action) {
        if isSending {
          ProgressView()
            .controlSize(.small)
        } else {
          Image(systemName: "paperplane.fill")
            .font(.system(size: 16, weight: .semibold))
        }
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .disabled(isSending)
      .accessibilityLabel("Send")
    }
    .padding(.vertical, 4)
  }

  private var displayName: String {
    MessagingProfileText.displayName(for: profile, publicKey: publicKey)
  }

  private var shortPublicKey: String {
    (bech32_pubkey(publicKey) ?? publicKey).accordionString(index: 10)
  }
}

private extension String {
  func trimmingPrefix(_ prefix: String) -> String {
    hasPrefix(prefix) ? String(dropFirst(prefix.count)) : self
  }
}

private struct LikeControlLabel: View {
  private static let likeColor = Color(
    red: 254.0 / 255.0,
    green: 1.0 / 255.0,
    blue: 51.0 / 255.0
  )

  let isLiked: Bool
  let isPublishing: Bool
  let popID: UUID
  let count: Int

  @State private var isPulsing = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 2) {
      heartIcon

      if count > 0 {
        Text(compactCount)
          .font(.subheadline.weight(.light))
          .monospacedDigit()
          .foregroundColor(isLiked ? Self.likeColor : .primary)
          .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .leading)
    .contentShape(Rectangle())
    .onAppear {
      updatePulse(isPublishing)
    }
    .onChange(of: isPublishing) { _, newValue in
      updatePulse(newValue)
    }
  }

  private var heartIcon: some View {
    heartGlyph
      .opacity(isPublishing ? (isPulsing ? 0.7 : 1) : 1)
      .symbolEffect(.bounce.up, options: .speed(1.15), value: reduceMotion ? nil : popID)
      .frame(width: 24, height: 24)
  }

  private var heartGlyph: some View {
    ZStack {
      if isLiked {
        Image(systemName: "heart.fill")
      }

      Image(systemName: "heart")
    }
    .font(.system(size: 17, weight: .semibold))
    .foregroundStyle(isLiked ? Self.likeColor : .primary)
  }

  private var compactCount: String {
    count.compactFormatted
  }

  private func updatePulse(_ shouldPulse: Bool) {
    guard shouldPulse else {
      isPulsing = false
      return
    }

    isPulsing = false
    withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) {
      isPulsing = true
    }
  }

}

private struct ReactionButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}

private struct EventReferencePreviewModel: Equatable {
  let item: FeedItem
  let profile: FeedProfileSnapshot?
  /// Display names for profiles mentioned inside the quoted note.
  var mentionNames: [String: String] = [:]
}

/// A NIP-88 poll's choices with live results. The question is the event's
/// text, shown above. Tapping a choice votes (single choice); multiple-choice
/// polls collect choices and send them with Vote.
struct NostrPollView: View {
  let poll: NostrPoll

  @EnvironmentObject private var nostrData: NostrData
  @EnvironmentObject private var keyManager: KeyManager
  @EnvironmentObject private var contentSafety: ContentSafetyStore

  @State private var loadedTally: NostrPollTally?
  @State private var pendingChoices = Set<String>()

  /// Results live in a session cache as well as in state: feed rows are torn
  /// down when scrolled away, and a re-created row should show the results
  /// it already had instead of empty bars and another round of requests.
  private var tally: NostrPollTally? {
    get { loadedTally ?? NostrPollTallyCache.tally(forKey: tallyCacheKey) }
    nonmutating set {
      loadedTally = newValue
      if let newValue { NostrPollTallyCache.store(newValue, forKey: tallyCacheKey) }
    }
  }

  /// Per viewer, since the tally records which choices are theirs.
  private var tallyCacheKey: String {
    "\(poll.id)|\(keyManager.selectedPublicKeyHex ?? "")"
  }
  @State private var isPublishing = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(poll.options) { option in
        // Closed or already answered: plain rows, so results keep full
        // contrast instead of the dimmed look of disabled buttons.
        if canVote {
          Button {
            select(option)
          } label: {
            optionRow(option)
          }
          .buttonStyle(.plain)
          .disabled(isPublishing)
          .accessibilityLabel(option.label)
          .accessibilityValue(accessibilityValue(for: option))
          .accessibilityAddTraits(isChosen(option) ? .isSelected : [])
          .accessibilityHint(poll.isMultipleChoice ? "Selects this choice" : "Votes for this choice")
        } else {
          optionRow(option)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(option.label)
            .accessibilityValue(accessibilityValue(for: option))
            .accessibilityAddTraits(isChosen(option) ? .isSelected : [])
        }
      }

      HStack(spacing: 8) {
        Text(footerText)
          .font(.footnote)
          .foregroundStyle(.secondary)
        Spacer(minLength: 8)
        if poll.isMultipleChoice, canVote {
          Button("Vote") {
            vote(for: Array(pendingChoices))
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.small)
          .disabled(pendingChoices.isEmpty || isPublishing)
        }
      }
    }
    .task(id: poll.id) {
      await loadResponses()
    }
  }

  private func optionRow(_ option: NostrPoll.Option) -> some View {
    let share = tally?.share(of: option.id) ?? 0
    let showsResults = tally.map { $0.voterCount > 0 } ?? false
    return HStack(spacing: 8) {
      if isChosen(option) {
        Image(systemName: poll.isMultipleChoice ? "checkmark.square.fill" : "checkmark.circle.fill")
          .foregroundStyle(.tint)
      } else if canVote {
        Image(systemName: poll.isMultipleChoice ? "square" : "circle")
          .foregroundStyle(.secondary)
      }
      Text(option.label)
        .font(.subheadline)
        .foregroundStyle(.primary)
        .multilineTextAlignment(.leading)
      Spacer(minLength: 8)
      if showsResults {
        Text(share, format: .percent.precision(.fractionLength(0)))
          .font(.subheadline.monospacedDigit())
          .foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(alignment: .leading) {
      GeometryReader { proxy in
        // The app's tint (Settings › accent color), like the rest of the UI.
        Rectangle()
          .fill(.tint)
          .opacity(isChosen(option) ? 0.45 : 0.3)
          .frame(width: proxy.size.width * share)
      }
    }
    .background(Color(uiColor: .tertiarySystemFill))
    .clipShape(RoundedRectangle(cornerRadius: 8))
    .contentShape(RoundedRectangle(cornerRadius: 8))
    .animation(.easeOut(duration: 0.25), value: share)
  }

  private var viewerPublicKey: String? {
    keyManager.selectedPrivateKeyHex.flatMap { privkey_to_pubkey(privkey: $0) }
  }

  /// Open, not yet answered by the active key, and the key can sign.
  private var canVote: Bool {
    !poll.isEnded()
      && keyManager.selectedPrivateKeyHex != nil
      && (tally?.viewerChoices.isEmpty ?? true)
  }

  private func isChosen(_ option: NostrPoll.Option) -> Bool {
    pendingChoices.contains(option.id) || tally?.viewerChoices.contains(option.id) == true
  }

  private var footerText: String {
    var parts: [String] = []
    if let tally {
      parts.append(tally.voterCount == 1 ? "1 vote" : "\(tally.voterCount) votes")
    } else {
      parts.append("Loading votes")
    }
    if let endsAt = poll.endsAt {
      parts.append(
        poll.isEnded()
          ? "Final results"
          : "Ends \(endsAt.formatted(.relative(presentation: .named)))"
      )
    }
    return parts.joined(separator: " · ")
  }

  private func accessibilityValue(for option: NostrPoll.Option) -> String {
    let votes = tally?.votesByOption[option.id] ?? 0
    let share = (tally?.share(of: option.id) ?? 0).formatted(.percent.precision(.fractionLength(0)))
    return "\(votes) \(votes == 1 ? "vote" : "votes"), \(share)"
  }

  private func select(_ option: NostrPoll.Option) {
    guard canVote else { return }
    if poll.isMultipleChoice {
      if pendingChoices.contains(option.id) {
        pendingChoices.remove(option.id)
      } else {
        pendingChoices.insert(option.id)
      }
    } else {
      vote(for: [option.id])
    }
  }

  @MainActor
  private func loadResponses() async {
    let cached = tally
    // Closed polls can't change; open ones refresh behind the cached results.
    if cached != nil, poll.isEnded() { return }
    let events = await NostrPollLookup.responses(
      to: poll,
      activeRelayURLs: nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:))
    )
    guard !Task.isCancelled else { return }
    let fetched = NostrPollTally(poll: poll, events: events, viewerPublicKey: viewerPublicKey)
    // Keep a vote just cast here until relays return it.
    if let cached, !cached.viewerChoices.isEmpty, fetched.viewerChoices.isEmpty { return }
    // A failed refresh (no events at all) shouldn't wipe known results.
    if let cached, cached.voterCount > 0, fetched.voterCount == 0 { return }
    tally = fetched
  }

  private func vote(for optionIDs: [String]) {
    guard let privateKeyHex = keyManager.selectedPrivateKeyHex, !optionIDs.isEmpty else {
      EfimerousManager.shared.showMessage("Add a private key to vote")
      return
    }
    // NIP-88: responses go to the poll's relays as well as the voter's.
    let relayURLs = PublishedRelayListPolicy.uniqueURLs(
      poll.relayHints.compactMap(PublishedRelayListPolicy.normalizedRelayURL)
        + nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:))
    )
    guard !relayURLs.isEmpty else {
      EfimerousManager.shared.showMessage("Select at least one relay")
      return
    }

    do {
      let draft = NIP88.response(to: poll, optionIDs: optionIDs, relayHint: poll.relayHints.first)
      let response = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)
      isPublishing = true
      UIImpactFeedbackGenerator(style: .light).impactOccurred()

      var completed = 0
      var failed = 0
      for relayURL in relayURLs {
        response.sendToNostr(relayUrl: relayURL, contentSafety: contentSafety) { result in
          DispatchQueue.main.async {
            completed += 1
            if case .failure = result { failed += 1 }
            guard completed == relayURLs.count else { return }
            isPublishing = false
            pendingChoices = []
            if failed == relayURLs.count {
              EfimerousManager.shared.showMessage("Could not send your vote")
              return
            }
            // Count the vote now instead of waiting for relays to echo it.
            tally = NostrPollTally(
              merging: tally,
              viewerResponse: NostrPollTally.Response(
                publicKey: response.event.publicKey.lowercased(),
                createdAt: Date(),
                optionIDs: optionIDs
              ),
              poll: poll
            )
          }
        }
      }
    } catch {
      EfimerousManager.shared.showMessage("Could not create your vote")
    }
  }
}

/// Poll results already loaded this session, keyed by poll and viewer.
@MainActor
enum NostrPollTallyCache {
  private final class Box {
    let tally: NostrPollTally
    init(_ tally: NostrPollTally) { self.tally = tally }
  }

  private static let cache: NSCache<NSString, Box> = {
    let cache = NSCache<NSString, Box>()
    cache.countLimit = 200
    return cache
  }()

  static func tally(forKey key: String) -> NostrPollTally? {
    cache.object(forKey: key as NSString)?.tally
  }

  static func store(_ tally: NostrPollTally, forKey key: String) {
    cache.setObject(Box(tally), forKey: key as NSString)
  }
}

extension NostrPollTally {
  /// `tally` with the viewer's own vote added, before relays echo it back.
  init(merging tally: NostrPollTally?, viewerResponse: Response, poll: NostrPoll) {
    var votes = tally?.votesByOption ?? [:]
    let choices = poll.isMultipleChoice
      ? Array(Set(viewerResponse.optionIDs))
      : Array(viewerResponse.optionIDs.prefix(1))
    for choice in choices { votes[choice, default: 0] += 1 }
    self.init(
      votesByOption: votes,
      voterCount: (tally?.voterCount ?? 0) + 1,
      viewerChoices: Set(choices)
    )
  }
}

/// An audio file in a note, such as a NIP-A0 voice message: play/pause,
/// waveform with seeking, and duration, as in chat.
private struct EventAudioAttachment: View {
  let presentation: EventPresentationModel
  /// In a feed row: a tap on the card (outside the play button) opens the
  /// post, as its text would. A voice message usually has no text, so the
  /// card is the post's body. A horizontal drag on the waveform still seeks.
  var onOpen: (() -> Void)?

  @EnvironmentObject private var coordinator: Coordinator

  var body: some View {
    if let onOpen {
      player
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture(perform: onOpen)
        .accessibilityAction(named: "Open post", onOpen)
    } else {
      player
    }
  }

  @ViewBuilder
  private var player: some View {
    if let audioUrl = presentation.audioUrl {
      VoiceMessagePlayer(
        url: audioUrl,
        knownWaveform: presentation.voiceMetadata.map {
          VoiceMessageWaveform(samples: $0.samples, duration: $0.duration)
        },
        controlColor: coordinator.accentColorSwitcher,
        onWaveformTap: onOpen
      )
      .padding(.horizontal, 10)
      .padding(.vertical, 4)
      .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
      .id(audioUrl)
    }
  }
}

private struct EventInlineMedia: View {
  let presentation: EventPresentationModel

  @EnvironmentObject private var coordinator: Coordinator
  @EnvironmentObject private var mediaPresenter: EventMediaPresenter

  @State private var isBlurred = true
  @State private var loadedAttachmentURLs = Set<String>()
  @State private var loadedMediaAspectRatios: [URL: CGFloat] = [:]

  var body: some View {
    media
      .onAppear {
        isBlurred = coordinator.blurredImages
      }
      .onChange(of: coordinator.blurredImages) { _, _ in
        isBlurred = coordinator.blurredImages
      }
  }

  @ViewBuilder
  private var media: some View {
    EventAudioAttachment(presentation: presentation)

    if let inlineImage = presentation.inlineImage {
      EventDecodedImageAttachment(image: inlineImage, isBlurred: $isBlurred)
    }

    if let soundCloud = presentation.soundCloud {
      SoundCloudEventPlayer(embed: soundCloud, framedLikeMention: false)
    }

    if let youTube = presentation.youTube {
      YouTubeEventPlayer(embed: youTube)
    }

    if let videoUrl = presentation.videoUrl {
      if shouldLoadAttachment(videoUrl) {
        let mediaItem = EventFullscreenMediaItem.video(url: videoUrl)
        mediaContainer(aspectRatio: mediaAspectRatio(for: videoUrl)) {
          EventVideoAttachment(url: videoUrl) { posterSize in
            recordMediaAspectRatio(posterSize, for: videoUrl)
          } onOpenFullscreen: {
            openFullscreenMedia(mediaItem)
          }
        }
      } else {
        attachmentPlaceholder(for: [videoUrl], includesVideo: true)
      }
    } else if presentation.imageUrls.count > 1 {
      if presentation.imageUrls.allSatisfy(shouldLoadAttachment) {
        TabView {
          ForEach(Array(presentation.imageUrls.enumerated()), id: \.offset) { _, imageUrl in
            imageView(for: imageUrl)
              .padding(.vertical, 2)
          }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .aspectRatio(mediaAspectRatio(for: presentation.imageUrls[0]), contentMode: .fit)
      } else {
        attachmentPlaceholder(for: presentation.imageUrls)
      }
    } else if let imageUrl = presentation.imageUrls.first {
      if shouldLoadAttachment(imageUrl) {
        imageView(for: imageUrl)
      } else {
        attachmentPlaceholder(for: [imageUrl])
      }
    }
  }

  @ViewBuilder
  private func imageView(for imageUrl: URL) -> some View {
    let mediaItem = EventFullscreenMediaItem.image(url: imageUrl)

    mediaContainer(aspectRatio: mediaAspectRatio(for: imageUrl)) {
      switch imageUrl.pathExtension.lowercased() {
      case "gif", "webp", "svg":
        AnimatedImage(
          url: imageUrl,
          context: [
            .imageThumbnailPixelSize: CGSize(width: 1_024, height: 768)
          ]
        )
        .placeholder { EventMediaSkeleton() }
        .onSuccess { image, _, _ in
          recordMediaAspectRatio(image.size, for: imageUrl)
        }
        .resizable()
        .aspectRatio(contentMode: .fit)
        .blur(radius: isBlurred ? 40 : 0)
      default:
        KFImage(imageUrl)
          .placeholder { EventMediaSkeleton() }
          .setProcessor(
            DownsamplingImageProcessor(size: CGSize(width: 1_024, height: 768))
          )
          .onSuccess { result in
            recordMediaAspectRatio(result.image.size, for: imageUrl)
          }
          .resizable()
          .cancelOnDisappear(true)
          .transition(.fade(duration: 0.16))
          .aspectRatio(contentMode: .fit)
          .blur(radius: isBlurred ? 40 : 0)
      }
    }
    .gesture(mediaTapGesture(for: mediaItem))
    .accessibilityAction {
      openFullscreenMedia(mediaItem)
    }
  }

  private func mediaContainer<Content: View>(
    aspectRatio: CGFloat,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    GeometryReader { proxy in
      content()
        .frame(width: proxy.size.width, height: proxy.size.height)
        .clipped()
    }
    .aspectRatio(aspectRatio, contentMode: .fit)
    .frame(maxWidth: .infinity, alignment: .leading)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private func mediaTapGesture(for mediaItem: EventFullscreenMediaItem) -> some Gesture {
    TapGesture()
      .onEnded {
        if isBlurred {
          withAnimation(.easeOut(duration: 0.16)) {
            isBlurred = false
          }
          return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        mediaPresenter.present(mediaItem)
      }
  }

  private func openFullscreenMedia(_ mediaItem: EventFullscreenMediaItem) {
    if isBlurred {
      withAnimation(.easeOut(duration: 0.16)) {
        isBlurred = false
      }
      return
    }

    mediaPresenter.present(mediaItem)
  }

  private func shouldLoadAttachment(_ url: URL) -> Bool {
    if loadedAttachmentURLs.contains(url.absoluteString) {
      return true
    }

    switch coordinator.selectedAttachmentLoadingMode {
    case .automatically:
      return true
    case .askFirst:
      return false
    }
  }

  private func attachmentPlaceholder(for urls: [URL], includesVideo: Bool = false) -> some View {
    EventAttachmentPlaceholder(
      count: urls.count,
      includesVideo: includesVideo,
      aspectRatio: urls.first.map(mediaAspectRatio(for:)) ?? EventMediaLayout.fallbackAspectRatio,
      action: {
        withAnimation(.easeOut(duration: 0.16)) {
          for url in urls {
            loadedAttachmentURLs.insert(url.absoluteString)
          }
          isBlurred = coordinator.blurredImages
        }
      }
    )
  }

  private func mediaAspectRatio(for url: URL) -> CGFloat {
    loadedMediaAspectRatios[url]
      ?? EventMediaAspectRatioCache.shared.aspectRatio(for: url)
      ?? presentation.aspectRatio(for: url)
      ?? EventMediaLayout.fallbackAspectRatio
  }

  private func recordMediaAspectRatio(_ size: CGSize, for url: URL) {
    guard let aspectRatio = EventMediaAspectRatioCache.shared.record(size: size, for: url) else {
      return
    }
    guard loadedMediaAspectRatios[url] != aspectRatio else { return }

    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      loadedMediaAspectRatios[url] = aspectRatio
    }
  }
}

/// A linked NIP-23 article: kind and reading time, date, title, summary and
/// author. Tapping it opens the article to read.
struct ArticleReferencePreview: View {
  private enum Phase: Equatable {
    case loading
    case resolved(NostrArticle)
    case notFound
  }

  let reference: NostrAddressReference

  @EnvironmentObject private var nostrData: NostrData
  @Environment(\.openURL) private var openURL
  @Query private var authorProfiles: [RUserProfile]

  @State private var phase: Phase

  init(reference: NostrAddressReference) {
    self.reference = reference
    let publicKey = reference.publicKey
    var descriptor = FetchDescriptor<RUserProfile>(predicate: #Predicate { $0.publicKey == publicKey })
    descriptor.fetchLimit = 1
    _authorProfiles = Query(descriptor)
    _phase = State(
      initialValue: NostrArticleLookup.cachedArticle(for: reference).map(Phase.resolved) ?? .loading
    )
  }

  var body: some View {
    Button {
      if let url = reference.webURL {
        openURL(url)
      }
    } label: {
      Group {
        switch phase {
        case .loading:
          MentionedNoteSkeleton(accessibilityLabel: "Loading article")
        case .resolved(let article):
          card(article)
        case .notFound:
          notFoundCard
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14)
      .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
      .overlay {
        RoundedRectangle(cornerRadius: 12)
          .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
      }
      .contentShape(RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
    .accessibilityHint("Opens the article")
    .task(id: reference) {
      await resolve()
    }
    .task(id: authorProfiles.first?.hasFeedDisplayMetadata == true) {
      requestAuthorProfileIfNeeded()
    }
    .onDisappear {
    }
  }

  private func card(_ article: NostrArticle) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Label("Article", systemImage: "doc.text")
          .font(.footnote.weight(.semibold))
        Text("· \(article.readingMinutes) min read")
          .font(.footnote)
          .foregroundStyle(.secondary)
        Spacer(minLength: 8)
        Text(Self.dateText(article.publishedAt))
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      .lineLimit(1)

      Text(article.title)
        .font(.headline)
        .foregroundStyle(.primary)
        .lineLimit(3)
        .multilineTextAlignment(.leading)

      if !article.summary.isEmpty {
        Text(article.summary)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(3)
          .multilineTextAlignment(.leading)
      }

      HStack(spacing: 8) {
        AvatarView(publicKey: reference.publicKey, url: authorProfiles.first?.avatarUrl, size: 24)
        Text(authorName)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Spacer(minLength: 8)
        HStack(spacing: 4) {
          Text("Read article")
          Image(systemName: "arrow.right")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.primary)
      }
      .padding(.top, 4)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "Article: \(article.title), by \(authorName), \(article.readingMinutes) minute read"
    )
    .accessibilityAddTraits(.isLink)
  }

  private var notFoundCard: some View {
    VStack(alignment: .leading, spacing: 6) {
      Label(reference.kind == 30024 ? "Draft" : "Article", systemImage: "doc.text")
        .font(.footnote.weight(.semibold))
      Text("Article details aren't on your relays. Open it on the web.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isLink)
  }

  private var authorName: String {
    if let name = authorProfiles.first?.name, name.isValidName() { return name }
    return (bech32_pubkey(reference.publicKey) ?? reference.publicKey).accordionString(index: 6)
  }

  private static func dateText(_ date: Date) -> String {
    let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
    return sameYear
      ? date.formatted(.dateTime.month(.abbreviated).day())
      : date.formatted(.dateTime.month(.abbreviated).day().year())
  }

  @MainActor
  private func resolve() async {
    if case .resolved = phase { return }
    let article = await NostrArticleLookup.fetch(
      reference,
      activeRelayURLs: nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:)),
      modelContainer: nostrData.modelContainer
    )
    guard !Task.isCancelled else { return }
    phase = article.map(Phase.resolved) ?? .notFound
  }

  @MainActor
  private func requestAuthorProfileIfNeeded() {
    guard authorProfiles.first?.hasFeedDisplayMetadata != true else { return }
    let publicKey = reference.publicKey
    let hints = reference.relayHints.compactMap(URL.init(string:))
    Task {
      // `authorProfiles` (@Query) shows the stored profile when it lands.
      await AuthorProfileRefresher.shared.refresh(
        publicKeys: [publicKey], nostrData: nostrData, hintRelayURLs: hints)
    }
  }
}

/// A linked addressable event: the article card for articles, a compact
/// event card for every other kind.
struct AddressReferencePreview: View {
  let reference: NostrAddressReference

  var body: some View {
    if reference.isArticle {
      ArticleReferencePreview(reference: reference)
    } else {
      AddressableEventPreview(reference: reference)
    }
  }
}

/// A compact card for a linked addressable event (an app, live event,
/// listing, video…), like a quoted note: picture, kind, title, summary and
/// author. Opens it on the web, where clients for its kind can show it.
struct AddressableEventPreview: View {
  private enum Phase: Equatable {
    case loading
    case resolved(NostrAddressableSummary)
    case notFound
  }

  let reference: NostrAddressReference

  @EnvironmentObject private var nostrData: NostrData
  @EnvironmentObject private var coordinator: Coordinator
  @Environment(\.openURL) private var openURL
  @Query private var authorProfiles: [RUserProfile]

  @State private var phase: Phase

  init(reference: NostrAddressReference) {
    self.reference = reference
    let publicKey = reference.publicKey
    var descriptor = FetchDescriptor<RUserProfile>(predicate: #Predicate { $0.publicKey == publicKey })
    descriptor.fetchLimit = 1
    _authorProfiles = Query(descriptor)
    _phase = State(
      initialValue: NostrAddressLookup.cachedSummary(for: reference).map(Phase.resolved) ?? .loading
    )
  }

  var body: some View {
    Button {
      if let url = reference.webURL {
        openURL(url)
      }
    } label: {
      Group {
        switch phase {
        case .loading:
          MentionedNoteSkeleton(accessibilityLabel: "Loading linked event")
        case .resolved(let summary):
          card(summary)
        case .notFound:
          notFoundCard
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
      .overlay {
        RoundedRectangle(cornerRadius: 12)
          .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
      }
      .contentShape(RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
    .accessibilityHint("Opens it on the web")
    .task(id: reference) {
      await resolve()
    }
    .task(id: authorProfiles.first?.hasFeedDisplayMetadata == true) {
      requestAuthorProfileIfNeeded()
    }
    .onDisappear {
    }
  }

  private func card(_ summary: NostrAddressableSummary) -> some View {
    HStack(alignment: .top, spacing: 12) {
      thumbnail(summary)

      VStack(alignment: .leading, spacing: 4) {
        Label(summary.kindLabel, systemImage: summary.systemImage)
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.secondary)
          .lineLimit(1)

        Text(summary.title)
          .font(.headline)
          .foregroundStyle(.primary)
          .lineLimit(2)
          .multilineTextAlignment(.leading)

        if !summary.summary.isEmpty {
          Text(summary.summary)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
        }

        HStack(spacing: 6) {
          AvatarView(publicKey: reference.publicKey, url: authorProfiles.first?.avatarUrl, size: 18)
          Text(authorName)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer(minLength: 8)
          Image(systemName: "arrow.up.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(summary.kindLabel): \(summary.title), by \(authorName)")
    .accessibilityAddTraits(.isLink)
  }

  @ViewBuilder
  private func thumbnail(_ summary: NostrAddressableSummary) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    // "Ask First" keeps remote pictures until the user asks.
    if let imageURL = summary.imageURL, coordinator.selectedAttachmentLoadingMode == .automatically {
      KFImage(imageURL)
        .placeholder { Color.secondary.opacity(0.12) }
        .setProcessor(DownsamplingImageProcessor(size: CGSize(width: 168, height: 168)))
        .resizable()
        .scaledToFill()
        .frame(width: 56, height: 56)
        .clipShape(shape)
        .accessibilityHidden(true)
    } else {
      Image(systemName: summary.systemImage)
        .font(.title3)
        .foregroundStyle(.secondary)
        .frame(width: 56, height: 56)
        .background(Color.secondary.opacity(0.12), in: shape)
        .accessibilityHidden(true)
    }
  }

  private var notFoundCard: some View {
    let label = NostrAddressableSummary.label(kind: reference.kind, alt: nil)
    return VStack(alignment: .leading, spacing: 6) {
      Label(label.title, systemImage: label.systemImage)
        .font(.footnote.weight(.semibold))
      Text("Details aren't on your relays. Open it on the web.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isLink)
  }

  private var authorName: String {
    if let name = authorProfiles.first?.name, name.isValidName() { return name }
    return (bech32_pubkey(reference.publicKey) ?? reference.publicKey).accordionString(index: 6)
  }

  @MainActor
  private func resolve() async {
    if case .resolved = phase { return }
    let event = await NostrAddressLookup.fetch(
      reference,
      activeRelayURLs: nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:)),
      modelContainer: nostrData.modelContainer
    )
    guard !Task.isCancelled else { return }
    phase = event.map { .resolved(NostrAddressableSummary(event: $0)) } ?? .notFound
  }

  @MainActor
  private func requestAuthorProfileIfNeeded() {
    guard authorProfiles.first?.hasFeedDisplayMetadata != true else { return }
    let publicKey = reference.publicKey
    let hints = reference.relayHints.compactMap(URL.init(string:))
    Task {
      // `authorProfiles` (@Query) shows the stored profile when it lands.
      await AuthorProfileRefresher.shared.refresh(
        publicKeys: [publicKey], nostrData: nostrData, hintRelayURLs: hints)
    }
  }
}

private struct MentionedNoteSkeleton: View {
  var accessibilityLabel = "Loading mentioned note"

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Circle()
          .fill(SkeletonTone.strong)
          .frame(width: 30, height: 30)

        Capsule()
          .fill(SkeletonTone.strong)
          .frame(width: 112, height: 12)

        Spacer(minLength: 8)

        Capsule()
          .fill(SkeletonTone.soft)
          .frame(width: 28, height: 10)
      }

      VStack(alignment: .leading, spacing: 6) {
        Capsule()
          .fill(SkeletonTone.medium)
          .frame(maxWidth: .infinity, minHeight: 12, maxHeight: 12)
        Capsule()
          .fill(SkeletonTone.soft)
          .frame(maxWidth: 210, minHeight: 12, maxHeight: 12)
      }
    }
    .skeletonShimmer()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabel)
  }
}

struct EventReferencePreview: View {
  private enum Phase: Equatable {
    case loading
    case resolved(EventReferencePreviewModel)
    case notFound
  }

  let reference: NostrEventReference
  let sourceEventID: String
  var missingTitle = "Mentioned note not found."
  var unavailableTitle = "Mentioned note unavailable."
  var loadingTitle = "Loading mentioned note"
  var accessibilityNoun = "mentioned note"
  /// Compact context above a reply (e.g. "Replying to"): smaller, text only,
  /// no media or nested quotes.
  var contextTitle: String?
  /// Replaces the default tap (open the referenced note).
  var onOpen: (() -> Void)?

  private var isCompact: Bool { contextTitle != nil }

  @EnvironmentObject private var nostrData: NostrData
  @EnvironmentObject private var navigation: AppNavigation
  @EnvironmentObject private var contentSafety: ContentSafetyStore
  @EnvironmentObject private var coordinator: Coordinator

  @State private var phase: Phase = .loading
  @State private var profileRequestID: UUID?
  @State private var mentionRequests: [ProfileSearchRequest] = []

  private static let maximumResolvedMentions = 8
  private static let maximumNestedReferences = 3

  var body: some View {
    Group {
      switch phase {
      case .loading where isCompact:
        statusLabel(loadingTitle, systemImage: nil)
      case .loading:
        MentionedNoteSkeleton(accessibilityLabel: loadingTitle)
      case .notFound:
        statusLabel(missingTitle, systemImage: "doc")
      case .resolved(let preview):
        if shouldHide(preview.item) {
          statusLabel(unavailableTitle, systemImage: "eye.slash")
        } else {
          resolvedPreview(preview)
        }
      }
    }
    .frame(maxWidth: .infinity, minHeight: isCompact ? nil : 88, alignment: .leading)
    .padding(isCompact ? 10 : 12)
    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
    }
    .task(id: reference) {
      await resolveReference()
    }
    .onDisappear {
      profileRequestID = nil
      mentionRequests.forEach { $0.cancel() }
      mentionRequests = []
    }
  }

  @ViewBuilder
  private func statusLabel(_ title: String, systemImage: String?) -> some View {
    HStack(spacing: 10) {
      if let systemImage {
        Image(systemName: systemImage)
          .font(.title3)
          .foregroundStyle(.secondary)
      } else {
        ProgressView()
          .controlSize(.small)
      }

      Text(title)
        .font(.subheadline)
        .foregroundStyle(systemImage == nil ? Color.secondary : Color.primary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private func resolvedPreview(_ preview: EventReferencePreviewModel) -> some View {
    let quotedPresentation = EventRenderCache.shared.rendered(
      for: EventViewModel(feedItem: preview.item)
    )
    let excerpt = excerpt(from: quotedPresentation, mentionNames: preview.mentionNames)
    // Notes quoted by the quoted note: shown as compact rows, never as nested cards.
    let nestedReferences = quotedPresentation.eventReferences
      .filter { $0.id != sourceEventID && $0.id != reference.id }
      .prefix(Self.maximumNestedReferences)

    return VStack(alignment: .leading, spacing: 8) {
      Button {
        if let onOpen {
          onOpen()
        } else {
          navigation.push(.event(reference: reference))
        }
      } label: {
        VStack(alignment: .leading, spacing: isCompact ? 6 : 8) {
          if let contextTitle {
            Label(contextTitle, systemImage: "arrowshape.turn.up.left")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
          }

          HStack(spacing: 8) {
            AvatarView(
              publicKey: preview.item.pubkey,
              url: preview.profile?.avatarURL,
              size: isCompact ? 22 : 30
            )

            HStack(spacing: 4) {
              Text(displayName(for: preview))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

              if preview.profile?.isNIP05Verified == true {
                Image(systemName: "checkmark.seal.fill")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(.tint)
              }
            }

            Spacer(minLength: 6)

            EventPublicationTimeView(
              date: preview.item.eventCreatedAt,
              updatesPeriodically: false
            )
          }

          if !excerpt.characters.isEmpty {
            Text(excerpt)
              .font(.subheadline)
              .foregroundStyle(isCompact ? .secondary : .primary)
              .lineLimit(isCompact ? 2 : 3)
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(
        contextTitle.map { "\($0) \(displayName(for: preview)): \(String(excerpt.characters))" }
          ?? "Open \(accessibilityNoun) by \(displayName(for: preview))"
      )

      if !isCompact {
        if let poll = NostrPoll(
          id: preview.item.eventId,
          publicKey: preview.item.pubkey,
          kind: preview.item.kind,
          content: preview.item.content,
          tags: preview.item.tags
        ) {
          NostrPollView(poll: poll)
        }

        EventInlineMedia(presentation: quotedPresentation)
      }

      ForEach(isCompact ? [] : Array(nestedReferences)) { nestedReference in
        Button {
          navigation.push(.event(reference: nestedReference))
        } label: {
          Label("Quoted note", systemImage: "quote.bubble")
            .font(.footnote.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityHint("Opens the note quoted in this \(accessibilityNoun)")
      }

      // Addressable events (articles, apps, …) linked by the quoted note:
      // compact rows, never nested cards.
      ForEach(isCompact ? [] : quotedPresentation.articleReferences) { article in
        if let url = article.webURL {
          let label = NostrAddressableSummary.label(kind: article.kind, alt: nil)
          Link(destination: url) {
            Label(label.title, systemImage: label.systemImage)
              .font(.footnote.weight(.semibold))
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .accessibilityHint("Opens the \(label.title.lowercased()) linked in this \(accessibilityNoun)")
        }
      }
    }
  }

  @MainActor
  private func resolveReference() async {
    phase = .loading
    guard reference.id != sourceEventID else {
      phase = .notFound
      return
    }

    guard let item = await nostrData.fetchTextNoteEvent(reference: reference),
      !Task.isCancelled
    else {
      if !Task.isCancelled {
        phase = .notFound
      }
      return
    }

    let mentionKeys = mentionPublicKeys(in: item)
    phase = .resolved(
      EventReferencePreviewModel(
        item: item,
        profile: profileSnapshot(for: item.pubkey),
        mentionNames: storedMentionNames(for: mentionKeys)
      )
    )
    requestQuotedAuthorProfileIfNeeded(for: item.pubkey)
    requestMissingMentionProfiles(mentionKeys)
  }

  private func mentionPublicKeys(in item: FeedItem) -> [String] {
    Array(
      NostrInlineText.profileMentionPublicKeys(in: item.content)
        .map { $0.lowercased() }
        .prefix(Self.maximumResolvedMentions)
    )
  }

  private func storedMentionNames(for publicKeys: [String]) -> [String: String] {
    guard !publicKeys.isEmpty else { return [:] }
    let keys = publicKeys
    let context = ModelContext(nostrData.modelContainer)
    let descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { keys.contains($0.publicKey) }
    )
    let profiles = (try? context.fetch(descriptor)) ?? []
    return Dictionary(
      profiles
        .filter { $0.name.isValidName() }
        .map { ($0.publicKey, $0.name) },
      uniquingKeysWith: { first, _ in first }
    )
  }

  @MainActor
  private func requestMissingMentionProfiles(_ publicKeys: [String]) {
    guard case .resolved(let preview) = phase else { return }
    let missing = publicKeys.filter { preview.mentionNames[$0] == nil }
    guard !missing.isEmpty else { return }

    let repository = NostrProfileSearchRepository(nostrData: nostrData)
    let itemID = preview.item.id
    for publicKey in missing {
      let request = repository.search(mode: .publicKey(publicKey), limit: 1) { _ in
        Task { @MainActor in
          applyStoredMentionNames(forItemID: itemID)
        }
      }
      mentionRequests.append(request)
    }
  }

  @MainActor
  private func applyStoredMentionNames(forItemID itemID: String) {
    guard case .resolved(var preview) = phase, preview.item.id == itemID else { return }
    let names = storedMentionNames(for: mentionPublicKeys(in: preview.item))
    guard names != preview.mentionNames else { return }
    preview.mentionNames = names
    phase = .resolved(preview)
  }

  @MainActor
  private func requestQuotedAuthorProfileIfNeeded(for publicKey: String) {
    let key = publicKey.lowercased()
    if storedAuthorProfile(for: key)?.hasDisplayMetadata == true {
      return
    }

    let requestID = UUID()
    profileRequestID = requestID
    let hints = reference.relayHints.compactMap(URL.init(string:))
    Task { @MainActor in
      await AuthorProfileRefresher.shared.refresh(
        publicKeys: [key], nostrData: nostrData, hintRelayURLs: hints
      ) {
        // The first relay that answers shows the name; slower ones only
        // replace it with a newer profile.
        guard profileRequestID == requestID else { return }
        applyStoredQuotedAuthorProfile(for: key)
      }
      guard profileRequestID == requestID else { return }

      let identifier = storedNIP05(for: key)
      if NIP05.parse(identifier) != nil {
        await nostrData.verifyNIP05IfNeeded(forPublicKey: key, identifier: identifier)
        guard profileRequestID == requestID else { return }
        applyStoredQuotedAuthorProfile(for: key)
      }
    }
  }

  private func storedNIP05(for publicKey: String) -> String {
    let targetPublicKey = publicKey
    var descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == targetPublicKey }
    )
    descriptor.fetchLimit = 1
    let profile = try? ModelContext(nostrData.modelContainer).fetch(descriptor).first
    return profile?.nip05.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  @MainActor
  private func applyStoredQuotedAuthorProfile(for publicKey: String) {
    guard case .resolved(let preview) = phase,
      preview.item.pubkey.lowercased() == publicKey.lowercased()
    else {
      return
    }

    let snapshot = profileSnapshot(for: publicKey)
    guard snapshot != preview.profile else { return }
    phase = .resolved(
      EventReferencePreviewModel(
        item: preview.item,
        profile: snapshot,
        mentionNames: preview.mentionNames
      )
    )
  }

  private func profileSnapshot(for publicKey: String) -> FeedProfileSnapshot? {
    storedAuthorProfile(for: publicKey.lowercased())?.snapshot
  }

  private func storedAuthorProfile(for publicKey: String) -> (snapshot: FeedProfileSnapshot, hasDisplayMetadata: Bool)? {
    let targetPublicKey = publicKey
    let context = ModelContext(nostrData.modelContainer)
    var descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == targetPublicKey }
    )
    descriptor.fetchLimit = 1
    guard let profile = try? context.fetch(descriptor).first else { return nil }
    return (FeedProfileSnapshot(profile: profile), profile.hasFeedDisplayMetadata)
  }

  private func displayName(for preview: EventReferencePreviewModel) -> String {
    if let name = preview.profile?.name, name.isValidName() {
      return name
    }

    return bech32_pubkey(preview.item.pubkey)?.accordionString(index: 8)
      ?? preview.item.pubkey.accordionString(index: 8)
  }

  /// The quoted note's text with mentions shown as `@name` and `naddr`s as
  /// labels. Links are dropped: the whole excerpt sits inside one button.
  private func excerpt(
    from presentation: EventPresentationModel,
    mentionNames: [String: String]
  ) -> AttributedString {
    guard let visible = presentation.contentWithoutImageLinks ?? presentation.contentFormatted
    else { return AttributedString() }

    var resolved = NostrInlineText.trimmingBoundaryWhitespace(
      from: NostrInlineText.resolvingProfileMentions(
        in: visible,
        displayNamesByPublicKey: mentionNames
      )
    )
    for run in resolved.runs where run.link != nil {
      resolved[run.range].link = nil
      resolved[run.range].foregroundColor = coordinator.accentColorSwitcher
      resolved[run.range].inlinePresentationIntent = .stronglyEmphasized
    }
    resolved.font = nil
    return resolved
  }

  private func shouldHide(_ item: FeedItem) -> Bool {
    ContentSafetyPolicy.presentationDecision(
      isSensitive: item.isSensitiveContent,
      reason: item.sensitiveContentReason,
      hashtags: item.hashtags,
      tags: item.tags,
      hideGeneralWarnings: coordinator.hideGeneralContentWarnings
    )
      == .sensitiveUnavailable
      || contentSafety.shouldHide(
        eventID: item.eventId,
        authorPublicKey: item.pubkey,
        actorPublicKey: item.repost?.publicKey
      )
  }
}

struct EventPresentationModel {
  let contentFormatted: AttributedString?
  let contentWithoutImageLinks: AttributedString?
  /// Referenced notes (`note`/`nevent`) rendered as quote cards, in order.
  let eventReferences: [NostrEventReference]
  /// Linked addressable events (`naddr`), in order: articles as article
  /// cards, every other kind as a compact event card.
  var articleReferences: [NostrAddressReference] = []
  /// An audio file (e.g. a NIP-A0 voice message), played inline.
  var audioUrl: URL? = nil
  var voiceMetadata: VoiceMessageMetadata? = nil
  /// The first YouTube link, played inline instead of shown as text.
  var youTube: YouTubeEmbed? = nil
  let imageUrls: [URL]
  let videoUrl: URL?
  let linkPreview: LinkPreviewDescriptor?
  let mediaDimensions: [URL: EventMediaDimensions]
  let inlineImage: UIImage?
  let soundCloud: SoundCloudEmbed?

  func aspectRatio(for url: URL) -> CGFloat? {
    mediaDimensions[url]?.aspectRatio
  }
}

struct EventMediaDimensions: Hashable, Sendable {
  let width: Int
  let height: Int

  var aspectRatio: CGFloat {
    EventMediaLayout.sanitizedAspectRatio(CGFloat(width) / CGFloat(height))
  }
}

enum EventMediaLayout {
  static let fallbackAspectRatio: CGFloat = 4 / 3
  private static let minimumAspectRatio: CGFloat = 2 / 5
  private static let maximumAspectRatio: CGFloat = 5 / 2

  static func sanitizedAspectRatio(_ value: CGFloat) -> CGFloat {
    guard value.isFinite, value > 0 else { return fallbackAspectRatio }
    return min(max(value, minimumAspectRatio), maximumAspectRatio)
  }
}

final class EventMediaAspectRatioCache: @unchecked Sendable {
  static let shared = EventMediaAspectRatioCache()

  private let values = NSCache<NSURL, NSNumber>()

  private init() {
    values.countLimit = 512
  }

  func aspectRatio(for url: URL) -> CGFloat? {
    values.object(forKey: url as NSURL).map { CGFloat(truncating: $0) }
  }

  @discardableResult
  func record(size: CGSize, for url: URL) -> CGFloat? {
    guard size.width > 0, size.height > 0 else { return nil }
    let aspectRatio = EventMediaLayout.sanitizedAspectRatio(size.width / size.height)
    values.setObject(NSNumber(value: Double(aspectRatio)), forKey: url as NSURL)
    return aspectRatio
  }
}

enum NIP92MediaMetadata {
  static func mimeTypesByURL(from tags: [NostrTag]) -> [URL: String] {
    var result: [URL: String] = [:]

    for tag in tags where tag.id.lowercased() == "imeta" {
      guard let urlValue = value(named: "url", in: tag.values),
        let url = URL(string: urlValue),
        let mimeType = value(named: "m", in: tag.values)
      else {
        continue
      }

      result[url] = mimeType
    }

    return result
  }

  static func dimensionsByURL(from tags: [NostrTag]) -> [URL: EventMediaDimensions] {
    var result: [URL: EventMediaDimensions] = [:]

    for tag in tags where tag.id.lowercased() == "imeta" {
      guard let urlValue = value(named: "url", in: tag.values),
        let url = URL(string: urlValue),
        let dimensionValue = value(named: "dim", in: tag.values),
        let dimensions = dimensions(from: dimensionValue)
      else {
        continue
      }

      result[url] = dimensions
    }

    return result
  }

  private static func value(named name: String, in values: [String]) -> String? {
    let prefix = "\(name.lowercased()) "
    for value in values {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard trimmed.lowercased().hasPrefix(prefix) else { continue }
      let result = trimmed.dropFirst(prefix.count)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !result.isEmpty {
        return result
      }
    }
    return nil
  }

  private static func dimensions(from value: String) -> EventMediaDimensions? {
    let components = value.lowercased().split(separator: "x", maxSplits: 1)
    guard components.count == 2,
      let width = Int(components[0]),
      let height = Int(components[1]),
      width > 0,
      height > 0
    else {
      return nil
    }

    return EventMediaDimensions(width: width, height: height)
  }
}

private final class EventPresentationBox {
  let value: EventPresentationModel

  init(_ value: EventPresentationModel) {
    self.value = value
  }
}

final class EventRenderCache {
  static let shared = EventRenderCache()

  private static let maximumCost = 12 * 1_024 * 1_024
  private let cache = NSCache<NSString, EventPresentationBox>()

  private init() {
    cache.countLimit = 64
    cache.totalCostLimit = Self.maximumCost
  }

  func removeAll() {
    cache.removeAllObjects()
  }

  func rendered(for textNote: RTextNote) -> EventPresentationModel {
    rendered(id: textNote.eventId, content: textNote.content)
  }

  func rendered(for event: EventViewModel) -> EventPresentationModel {
    rendered(id: event.id, content: event.content, tags: event.tags)
  }

  func rendered(id: String, content: String, tags: [NostrTag] = []) -> EventPresentationModel {
    let metadataKey = tags
      .filter { $0.id.lowercased() == "imeta" }
      .flatMap(\.values)
      .joined(separator: "|")
    let cacheKey = "\(id)|\(metadataKey)" as NSString
    if let cached = cache.object(forKey: cacheKey) {
      return cached.value
    }

    let rendered = render(content: content, tags: tags)
    let contentCost = max(content.utf8.count * 4, 1)
    cache.setObject(EventPresentationBox(rendered), forKey: cacheKey, cost: contentCost)
    return rendered
  }

  /// Further references stay as inline links so a post can't fan out into
  /// an unbounded number of relay lookups.
  private static let maximumEmbeddedEventReferences = 3
  private static let maximumEmbeddedArticleReferences = 2

  private func render(content: String, tags: [NostrTag]) -> EventPresentationModel {
    let mediaDimensions = NIP92MediaMetadata.dimensionsByURL(from: tags)
    let mediaMIMETypes = NIP92MediaMetadata.mimeTypesByURL(from: tags)
    let inlineImageMatch = InlineNoteImage.match(in: content)
    let inlineImage = inlineImageMatch.flatMap { UIImage(data: $0.data) }
    let sourceContent = inlineImage == nil ? content : (inlineImageMatch?.displayText ?? "")
    let soundCloudMatch = SoundCloudEmbed.match(in: sourceContent)
    let textContent = soundCloudMatch?.displayText ?? sourceContent
    guard !textContent.isEmpty else {
      return EventPresentationModel(
        contentFormatted: nil,
        contentWithoutImageLinks: nil,
        eventReferences: [],
        imageUrls: [],
        videoUrl: nil,
        linkPreview: nil,
        mediaDimensions: mediaDimensions,
        inlineImage: inlineImage,
        soundCloud: soundCloudMatch?.embed
      )
    }

    let displayContent = NostrInlineText.displayContent(textContent)
    let eventReferences = NostrEventLinks.references(
      in: displayContent,
      limit: Self.maximumEmbeddedEventReferences
    )
    let contentWithoutNoteLinks = NostrEventLinks.removing(eventReferences, from: displayContent)
    let articleReferences = NostrAddressLinks.addressReferences(
      in: contentWithoutNoteLinks,
      limit: Self.maximumEmbeddedArticleReferences
    )
    let contentWithoutEventReference = NostrAddressLinks.removing(
      articleReferences,
      from: contentWithoutNoteLinks
    )
    let parsedAttributed = try? AttributedString(
      markdown: contentWithoutEventReference,
      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    )

    guard let parsedAttributed else {
      return EventPresentationModel(
        contentFormatted: nil,
        contentWithoutImageLinks: nil,
        eventReferences: eventReferences,
        articleReferences: articleReferences,
        imageUrls: [],
        videoUrl: nil,
        linkPreview: nil,
        mediaDimensions: mediaDimensions,
        inlineImage: inlineImage,
        soundCloud: soundCloudMatch?.embed
      )
    }

    let attributed = applyingInlineActionsAndEmphasis(to: parsedAttributed)
    var contentWithoutImageLinks = AttributedString()
    var imageUrls: [URL] = []
    var videoUrl: URL?
    var audioUrl: URL?
    var youTube: YouTubeEmbed?
    var linkPreview: LinkPreviewDescriptor?

    for run in attributed.runs {
      let slice = attributed[run.range]

      guard let link = run.link else {
        contentWithoutImageLinks.append(slice)
        continue
      }

      let absoluteURL = link.absoluteURL
      let mimeType = mediaMIMETypes[absoluteURL]
      if absoluteURL.isImageType(mimeType: mimeType) {
        imageUrls.append(absoluteURL)
        continue
      }

      if videoUrl == nil, absoluteURL.isVideoType(mimeType: mimeType) {
        videoUrl = absoluteURL
        continue
      }

      if audioUrl == nil, absoluteURL.isAudioType(mimeType: mimeType) {
        audioUrl = absoluteURL
        continue
      }

      if youTube == nil, let embed = YouTubeEmbed(url: absoluteURL) {
        youTube = embed
        continue
      }

      if linkPreview == nil, let detectedLink = LinkPreviewDescriptor.detect(url: absoluteURL) {
        linkPreview = detectedLink
        continue
      }

      contentWithoutImageLinks.append(slice)
    }

    contentWithoutImageLinks = NostrInlineText.trimmingBoundaryWhitespace(
      from: contentWithoutImageLinks
    )

    return EventPresentationModel(
      contentFormatted: attributed,
      contentWithoutImageLinks: contentWithoutImageLinks,
      eventReferences: eventReferences,
      articleReferences: articleReferences,
      audioUrl: audioUrl,
      voiceMetadata: audioUrl.flatMap { VoiceMessageMetadata(url: $0, tags: tags) },
      youTube: youTube,
      imageUrls: imageUrls,
      videoUrl: videoUrl,
      linkPreview: linkPreview,
      mediaDimensions: mediaDimensions,
      inlineImage: inlineImage,
      soundCloud: soundCloudMatch?.embed
    )
  }

  private func applyingInlineActionsAndEmphasis(to attributed: AttributedString) -> AttributedString {
    let plainText = String(attributed.characters)
    let ranges = NostrInlineText.emphasisRanges(in: plainText)
    let mentionTargets = NostrInlineText.profileMentionTargets(in: plainText)
    let eventLinks = NostrEventLinks.matches(in: plainText)
    let addressLinks = NostrAddressLinks.matches(in: plainText)

    guard !ranges.isEmpty || !mentionTargets.isEmpty || !eventLinks.isEmpty
      || !addressLinks.isEmpty
    else {
      return attributed
    }

    var emphasized = attributed

    for textRange in ranges {
      guard let start = AttributedString.Index(textRange.lowerBound, within: emphasized),
        let end = AttributedString.Index(textRange.upperBound, within: emphasized)
      else {
        continue
      }

      emphasized[start..<end].font = .body.weight(.semibold)
    }

    for target in mentionTargets {
      guard let start = AttributedString.Index(target.range.lowerBound, within: emphasized),
        let end = AttributedString.Index(target.range.upperBound, within: emphasized),
        let url = NostrInlineText.profileURL(for: target.publicKey)
      else {
        continue
      }

      emphasized[start..<end].link = url
    }

    for eventLink in eventLinks {
      guard let start = AttributedString.Index(eventLink.range.lowerBound, within: emphasized),
        let end = AttributedString.Index(eventLink.range.upperBound, within: emphasized),
        let url = eventLink.url
      else {
        continue
      }

      emphasized[start..<end].font = .body.weight(.semibold)
      emphasized[start..<end].link = url
    }

    for addressLink in addressLinks {
      guard let start = AttributedString.Index(addressLink.range.lowerBound, within: emphasized),
        let end = AttributedString.Index(addressLink.range.upperBound, within: emphasized)
      else {
        continue
      }

      emphasized[start..<end].link = addressLink.url
    }

    return emphasized
  }
}

private struct EventDecodedImageAttachment: View {
  let image: UIImage
  @Binding var isBlurred: Bool

  var body: some View {
    let aspectRatio = EventMediaLayout.sanitizedAspectRatio(
      image.size.width / max(image.size.height, 1)
    )

    Image(uiImage: image)
      .resizable()
      .aspectRatio(contentMode: .fit)
      .blur(radius: isBlurred ? 40 : 0)
      .aspectRatio(aspectRatio, contentMode: .fit)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.secondary.opacity(0.08))
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .onTapGesture {
        guard isBlurred else { return }
        withAnimation(.easeOut(duration: 0.16)) {
          isBlurred = false
        }
      }
      .accessibilityLabel("Image")
  }
}

private struct EventMediaSkeleton: View {
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(SkeletonTone.soft)

      Image(systemName: "photo")
        .font(.system(size: 24, weight: .regular))
        .foregroundColor(.secondary.opacity(0.45))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .skeletonShimmer()
  }
}

private struct SensitiveContentUnavailableView: View {
  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 3) {
        Text("Sensitive Content Unavailable")
          .font(.subheadline.weight(.semibold))
        Text("This post is hidden by your sensitive-content settings or a's content policy.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    } icon: {
      Image(systemName: "eye.slash")
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 8)
    .accessibilityElement(children: .combine)
  }
}

@MainActor
final class EventMediaPresenter: ObservableObject {
  @Published var item: EventFullscreenMediaItem?

  func present(_ item: EventFullscreenMediaItem) {
    self.item = item
  }

  func dismiss() {
    item = nil
  }
}

struct EventFullscreenMediaItem: Identifiable, Equatable {
  enum Kind: Equatable {
    case image
    case video
  }

  let id: String
  let url: URL
  let kind: Kind

  static func image(url: URL) -> EventFullscreenMediaItem {
    EventFullscreenMediaItem(id: "image-\(url.absoluteString)", url: url, kind: .image)
  }

  static func video(url: URL) -> EventFullscreenMediaItem {
    EventFullscreenMediaItem(id: "video-\(url.absoluteString)", url: url, kind: .video)
  }

  var isAnimatedImage: Bool {
    ["gif", "webp", "svg"].contains(url.pathExtension.lowercased())
  }
}

struct EventFullscreenMediaViewer: View {
  let item: EventFullscreenMediaItem
  let onDismiss: () -> Void

  @Environment(\.displayScale) private var displayScale
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
  @State private var settledZoomScale: CGFloat = 1
  @State private var settledPanOffset = CGSize.zero
  @GestureState private var gestureState = EventMediaViewerGestureState()

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Color.black
        .opacity(1 - Double(dismissalProgress * 0.72))
        .ignoresSafeArea()

      GeometryReader { proxy in
        mediaContent(size: proxy.size)
          .frame(width: proxy.size.width, height: proxy.size.height)
          .scaleEffect(zoomScale, anchor: .center)
          .scaleEffect(dismissalScale, anchor: .center)
          .offset(panOffset(in: proxy.size))
          .offset(y: dismissalOffset)
          .gesture(viewerGesture(in: proxy.size))
          .onChange(of: proxy.size) { _, newSize in
            settledPanOffset = EventMediaZoomPolicy.clampedOffset(
              settledPanOffset,
              viewportSize: newSize,
              scale: settledZoomScale
            )
          }
          .accessibilityHidden(true)
      }
      .ignoresSafeArea()

      Button(action: onDismiss) {
        Image(systemName: "xmark")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(.primary)
          .frame(width: 34, height: 34)
          .background(.ultraThinMaterial, in: Circle())
      }
      .buttonStyle(.plain)
      .padding(.top, 12)
      .padding(.trailing, 14)
      .offset(y: dismissalOffset)
      .opacity(1 - Double(dismissalProgress))
      .accessibilityLabel("Close")
    }
    .contentShape(Rectangle())
    .animation(
      .spring(response: 0.28, dampingFraction: 0.86),
      value: dismissalOffset
    )
    .accessibilityAction(.escape, onDismiss)
    .presentationBackground(.clear)
    .statusBarHidden(true)
  }

  @ViewBuilder
  private func mediaContent(size: CGSize) -> some View {
    switch item.kind {
    case .image:
      if item.isAnimatedImage {
        AnimatedImage(
          url: item.url,
          context: [
            .imageThumbnailPixelSize: CGSize(
              width: size.width * displayScale,
              height: size.height * displayScale
            )
          ]
        )
          .placeholder { EventMediaSkeleton() }
          .resizable()
          .scaledToFit()
          .padding()
          .safeAreaPadding()
          .frame(width: size.width, height: size.height)
      } else {
        KFImage(item.url)
          .placeholder { EventMediaSkeleton() }
          .resizable()
          .cacheOriginalImage()
          .transition(.fade(duration: 0.16))
          .scaledToFit()
          .padding()
          .safeAreaPadding()
          .frame(width: size.width, height: size.height)
      }

    case .video:
      EventFullscreenVideoPlayer(url: item.url)
        .frame(width: size.width, height: size.height)
    }
  }

  private var zoomScale: CGFloat {
    EventMediaZoomPolicy.clampedScale(settledZoomScale * gestureState.magnification)
  }

  private var isZoomed: Bool {
    zoomScale > EventMediaZoomPolicy.minimumScale
  }

  private var dismissalOffset: CGFloat {
    guard !isZoomed, !gestureState.isMagnifying else { return 0 }
    return -EventMediaDismissalPolicy.upwardDistance(for: gestureState.dragTranslation)
  }

  private var dismissalProgress: CGFloat {
    min(abs(dismissalOffset) / EventMediaDismissalPolicy.fullProgressDistance, 1)
  }

  private var dismissalScale: CGFloat {
    guard !accessibilityReduceMotion else { return 1 }
    return 1 - (dismissalProgress * 0.06)
  }

  private func viewerGesture(in viewportSize: CGSize) -> some Gesture {
    MagnifyGesture(minimumScaleDelta: 0.01)
      .simultaneously(
        with: DragGesture(minimumDistance: 8, coordinateSpace: .local)
      )
      .updating($gestureState) { value, state, transaction in
        state = EventMediaViewerGestureState(
          magnification: value.first?.magnification ?? 1,
          dragTranslation: value.second?.translation ?? .zero,
          isMagnifying: value.first != nil
        )
        transaction.animation = nil
      }
      .onEnded { value in
        if let magnification = value.first?.magnification {
          let nextScale = EventMediaZoomPolicy.clampedScale(
            settledZoomScale * magnification
          )

          withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            settledZoomScale = nextScale
            settledPanOffset = EventMediaZoomPolicy.clampedOffset(
              settledPanOffset,
              viewportSize: viewportSize,
              scale: nextScale
            )
          }
          return
        }

        guard let drag = value.second else { return }

        if isZoomed {
          let proposedOffset = CGSize(
            width: settledPanOffset.width + drag.translation.width,
            height: settledPanOffset.height + drag.translation.height
          )
          withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            settledPanOffset = EventMediaZoomPolicy.clampedOffset(
              proposedOffset,
              viewportSize: viewportSize,
              scale: zoomScale
            )
          }
          return
        }

        guard EventMediaDismissalPolicy.shouldDismiss(
          translation: drag.translation,
          predictedEndTranslation: drag.predictedEndTranslation
        )
        else {
          return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDismiss()
      }
  }

  private func panOffset(in viewportSize: CGSize) -> CGSize {
    guard isZoomed else { return .zero }
    let dragTranslation = gestureState.isMagnifying ? .zero : gestureState.dragTranslation
    return EventMediaZoomPolicy.clampedOffset(
      CGSize(
        width: settledPanOffset.width + dragTranslation.width,
        height: settledPanOffset.height + dragTranslation.height
      ),
      viewportSize: viewportSize,
      scale: zoomScale
    )
  }
}

private struct EventMediaViewerGestureState {
  var magnification: CGFloat = 1
  var dragTranslation = CGSize.zero
  var isMagnifying = false
}

enum EventMediaDismissalPolicy {
  static let fullProgressDistance: CGFloat = 260
  private static let dismissalDistance: CGFloat = 120
  private static let projectedDismissalDistance: CGFloat = 220

  static func upwardDistance(for translation: CGSize) -> CGFloat {
    guard translation.height < 0,
      abs(translation.height) > abs(translation.width)
    else {
      return 0
    }

    return abs(translation.height)
  }

  static func shouldDismiss(
    translation: CGSize,
    predictedEndTranslation: CGSize
  ) -> Bool {
    upwardDistance(for: translation) >= dismissalDistance
      || upwardDistance(for: predictedEndTranslation) >= projectedDismissalDistance
  }
}

enum EventMediaZoomPolicy {
  static let minimumScale: CGFloat = 1
  static let maximumScale: CGFloat = 4

  static func clampedScale(_ scale: CGFloat) -> CGFloat {
    min(max(scale, minimumScale), maximumScale)
  }

  static func clampedOffset(
    _ offset: CGSize,
    viewportSize: CGSize,
    scale: CGFloat
  ) -> CGSize {
    let scale = clampedScale(scale)
    guard scale > minimumScale else { return .zero }

    let maximumX = max(0, viewportSize.width * (scale - 1) / 2)
    let maximumY = max(0, viewportSize.height * (scale - 1) / 2)

    return CGSize(
      width: min(max(offset.width, -maximumX), maximumX),
      height: min(max(offset.height, -maximumY), maximumY)
    )
  }
}

private struct EventFullscreenVideoPlayer: UIViewRepresentable {
  let url: URL

  func makeUIView(context: Context) -> PlayerView {
    let view = PlayerView()
    view.playerLayer.videoGravity = .resizeAspect
    view.playerLayer.player = context.coordinator.player
    context.coordinator.player.play()
    return view
  }

  func updateUIView(_ uiView: PlayerView, context: Context) {
    if uiView.playerLayer.player !== context.coordinator.player {
      uiView.playerLayer.player = context.coordinator.player
    }
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(url: url)
  }

  static func dismantleUIView(_ uiView: PlayerView, coordinator: Coordinator) {
    coordinator.player.pause()
    uiView.playerLayer.player = nil
  }

  final class Coordinator {
    let player: AVPlayer

    init(url: URL) {
      self.player = AVPlayer(url: url)
    }
  }

  final class PlayerView: UIView {
    override static var layerClass: AnyClass {
      AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
      layer as! AVPlayerLayer
    }
  }
}

enum EventVideoAutoplayPolicy {
  struct Candidate: Equatable {
    var id: String
    var frame: CGRect
  }

  static let minimumVisibleFraction: CGFloat = 0.5
  static let manualMinimumVisibleFraction: CGFloat = 0.35
  static let stickiness: CGFloat = 56

  static func visibleFraction(of frame: CGRect, in viewport: CGRect) -> CGFloat {
    guard frame.width > 1, frame.height > 1, viewport.width > 1, viewport.height > 1 else { return 0 }
    let intersection = frame.intersection(viewport)
    guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { return 0 }
    return (intersection.width * intersection.height) / (frame.width * frame.height)
  }

  /// The video closest to the middle of the screen, once at least half of it is visible.
  /// A video the viewer just started keeps playing until it leaves the screen.
  static func winner(
    candidates: [Candidate],
    viewport: CGRect,
    currentID: String?,
    userPausedID: String?,
    manualID: String?
  ) -> String? {
    if let manualID,
      let manual = candidates.first(where: { $0.id == manualID }),
      visibleFraction(of: manual.frame, in: viewport) >= manualMinimumVisibleFraction
    {
      return manualID
    }

    let ranked = candidates.compactMap { candidate -> (id: String, distance: CGFloat)? in
      guard visibleFraction(of: candidate.frame, in: viewport) >= minimumVisibleFraction else { return nil }
      return (candidate.id, abs(candidate.frame.midY - viewport.midY))
    }
    .sorted { $0.distance < $1.distance }

    guard let best = ranked.first else { return nil }
    if best.id == userPausedID { return nil }

    if let currentID,
      currentID != userPausedID,
      let current = ranked.first(where: { $0.id == currentID }),
      current.distance <= best.distance + stickiness
    {
      return currentID
    }

    return best.id
  }
}

@MainActor
final class EventVideoPlaybackCenter: ObservableObject {
  static let shared = EventVideoPlaybackCenter()

  @Published private(set) var playingID: String?
  private var frames: [String: CGRect] = [:]
  private var viewport: CGRect = .zero
  private var autoplayEnabled = true
  private var manualID: String?
  private var userPausedID: String?
  private var fullscreenHoldID: String?

  func setAutoplay(_ isEnabled: Bool) {
    guard autoplayEnabled != isEnabled else { return }
    autoplayEnabled = isEnabled
    if !isEnabled, manualID == nil {
      setPlaying(nil)
    }
    reconcile()
  }

  func report(id: String, frame: CGRect, viewport: CGRect, autoplayEnabled: Bool) {
    self.autoplayEnabled = autoplayEnabled
    self.viewport = viewport
    if frame.width < 1 || frame.height < 1 {
      frames.removeValue(forKey: id)
    } else {
      frames[id] = frame
    }
    reconcile()
  }

  func remove(_ id: String) {
    frames.removeValue(forKey: id)
    if manualID == id { manualID = nil }
    if userPausedID == id { userPausedID = nil }
    if fullscreenHoldID == id { fullscreenHoldID = nil }
    if playingID == id { setPlaying(nil) }
    reconcile()
  }

  func toggle(_ id: String) {
    if playingID == id {
      manualID = nil
      userPausedID = id
      setPlaying(nil)
      return
    }

    userPausedID = nil
    fullscreenHoldID = nil
    manualID = id
    setPlaying(id)
  }

  func finished(_ id: String) {
    guard playingID == id else { return }
    manualID = nil
    userPausedID = id
    setPlaying(nil)
  }

  func suspendForFullscreen(_ id: String) {
    fullscreenHoldID = id
    manualID = nil
    if playingID == id { setPlaying(nil) }
  }

  func fullscreenEnded() {
    guard fullscreenHoldID != nil else { return }
    fullscreenHoldID = nil
    reconcile()
  }

  func pauseForBackground() {
    setPlaying(nil)
  }

  func resumeAfterBackground() {
    reconcile()
  }

  private func reconcile() {
    if fullscreenHoldID != nil {
      setPlaying(nil)
      return
    }

    let candidates = frames.map { EventVideoAutoplayPolicy.Candidate(id: $0.key, frame: $0.value) }
    let next: String?
    if autoplayEnabled {
      next = EventVideoAutoplayPolicy.winner(
        candidates: candidates,
        viewport: viewport,
        currentID: playingID,
        userPausedID: userPausedID ?? fullscreenHoldID,
        manualID: manualID
      )
    } else if let manualID,
      let frame = frames[manualID],
      EventVideoAutoplayPolicy.visibleFraction(of: frame, in: viewport)
        >= EventVideoAutoplayPolicy.manualMinimumVisibleFraction
    {
      next = manualID
    } else {
      self.manualID = nil
      next = nil
    }

    if let manualID, next != manualID {
      self.manualID = nil
    }
    if let userPausedID, let next, next != userPausedID {
      self.userPausedID = nil
    }
    setPlaying(next)
  }

  private func setPlaying(_ id: String?) {
    guard playingID != id else { return }
    playingID = id
  }
}

@MainActor
private final class EventInlineVideoController: ObservableObject {
  @Published private(set) var player: AVPlayer?
  @Published private(set) var isMuted = true
  private var loadedURL: URL?
  private var endObserver: NSObjectProtocol?
  private var ownsAudioSession = false
  var onEnded: (() -> Void)?

  @discardableResult
  func play(url: URL) -> Bool {
    let player = ensurePlayer(url: url)
    if let duration = player.currentItem?.duration.seconds,
      duration.isFinite,
      duration > 0,
      player.currentTime().seconds >= duration - 0.25
    {
      player.seek(to: .zero)
    }

    if !isMuted, !activateAudio() { return false }
    if player.rate == 0 { player.play() }
    return true
  }

  func pause() {
    player?.pause()
    releaseAudio()
    player?.isMuted = true
    isMuted = true
  }

  func toggleMute(isPlaying: Bool) {
    guard let player else { return }
    if isMuted {
      guard !isPlaying || activateAudio() else { return }
      player.isMuted = false
      isMuted = false
    } else {
      player.isMuted = true
      isMuted = true
      releaseAudio()
    }
  }

  private func activateAudio() -> Bool {
    if ownsAudioSession { return true }
    VoiceMessagePlaybackCoordinator.shared.pauseActivePlayback()
    do {
      try ChatMediaAudioSession.activateForPlayback(mode: .moviePlayback)
      ownsAudioSession = true
      return true
    } catch {
      return false
    }
  }

  private func releaseAudio() {
    guard ownsAudioSession else { return }
    ownsAudioSession = false
    ChatMediaAudioSession.deactivate()
  }

  func stop() {
    pause()
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
    }
    endObserver = nil
    player?.replaceCurrentItem(with: nil)
    player = nil
    loadedURL = nil
    isMuted = true
  }

  private func ensurePlayer(url: URL) -> AVPlayer {
    if let player, loadedURL == url { return player }
    stop()
    let player = AVPlayer(url: url)
    player.isMuted = true
    player.actionAtItemEnd = .pause
    self.player = player
    loadedURL = url
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: player.currentItem,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.pause()
        self?.onEnded?()
      }
    }
    return player
  }
}

private struct EventInlinePlayerLayer: UIViewRepresentable {
  let player: AVPlayer

  func makeUIView(context: Context) -> PlayerView {
    let view = PlayerView()
    view.playerLayer.videoGravity = .resizeAspectFill
    view.playerLayer.player = player
    view.backgroundColor = .clear
    return view
  }

  func updateUIView(_ uiView: PlayerView, context: Context) {
    if uiView.playerLayer.player !== player {
      uiView.playerLayer.player = player
    }
  }

  final class PlayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
  }
}

private struct EventVideoAttachment: View {
  let url: URL
  let onPosterLoaded: (CGSize) -> Void
  let onOpenFullscreen: () -> Void

  @Environment(\.displayScale) private var displayScale
  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject private var coordinator: Coordinator
  @EnvironmentObject private var mediaPresenter: EventMediaPresenter
  @ObservedObject private var playback = EventVideoPlaybackCenter.shared
  @StateObject private var controller = EventInlineVideoController()
  @State private var playbackID = UUID().uuidString
  @State private var posterImage: UIImage?

  init(
    url: URL,
    onPosterLoaded: @escaping (CGSize) -> Void,
    onOpenFullscreen: @escaping () -> Void
  ) {
    self.url = url
    self.onPosterLoaded = onPosterLoaded
    self.onOpenFullscreen = onOpenFullscreen
    let storedPoster = ChatMediaDerivativeStore.shared.storedPoster(for: url)
    _posterImage = State(
      initialValue: storedPoster.flatMap {
        ChatAttachmentImageStore.shared.cachedImage(for: $0.url)
      }
    )
  }

  private var isPlaying: Bool {
    playback.playingID == playbackID
  }

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Button(action: togglePlayback) {
        ZStack {
          if let player = controller.player {
            EventInlinePlayerLayer(player: player)
          } else if let posterImage {
            Image(uiImage: posterImage)
              .resizable()
              .scaledToFill()
          } else {
            EventMediaSkeleton()
          }

          playButton
            .opacity(isPlaying ? 0 : 1)
            .animation(.easeOut(duration: 0.18), value: isPlaying)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(isPlaying ? "Pause" : "Play")

      HStack(spacing: 8) {
        if controller.player != nil {
          Button {
            controller.toggleMute(isPlaying: isPlaying)
          } label: {
            Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(.white)
              .frame(width: 44, height: 44)
              .background(.ultraThinMaterial, in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(controller.isMuted ? "Turn sound on" : "Mute")
        }

        Button(action: openFullscreen) {
          Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Full screen")
      }
      .padding(8)
    }
    .onGeometryChange(for: CGRect.self) { proxy in
      proxy.frame(in: .global)
    } action: { frame in
      report(frame)
    }
    .onAppear {
      controller.onEnded = { playback.finished(playbackID) }
      syncPlayback()
    }
    .onDisappear {
      playback.remove(playbackID)
      controller.stop()
    }
    .onChange(of: playback.playingID) { _, _ in
      syncPlayback()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        playback.resumeAfterBackground()
      } else {
        playback.pauseForBackground()
      }
    }
    .onChange(of: mediaPresenter.item?.id) { _, _ in
      if mediaPresenter.item == nil {
        playback.fullscreenEnded()
      }
    }
    .task(id: url) {
      guard
        let derived = await ChatMediaDerivativeStore.shared.poster(
          for: url,
          maxPixelSize: 1_024 * displayScale
        )
      else {
        return
      }

      onPosterLoaded(derived.pixelSize)

      if let image = await ChatAttachmentImageStore.shared.image(
        for: derived.url,
        maxPixelSize: 1_024 * displayScale
      ) {
        posterImage = image
      }
    }
  }

  private var playButton: some View {
    Image(systemName: "play.fill")
      .font(.system(size: 22, weight: .semibold))
      .foregroundStyle(.white)
      .frame(width: 52, height: 52)
      .background(.ultraThinMaterial, in: Circle())
      .allowsHitTesting(false)
  }

  private func togglePlayback() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    playback.toggle(playbackID)
  }

  private func openFullscreen() {
    controller.pause()
    playback.suspendForFullscreen(playbackID)
    onOpenFullscreen()
  }

  private func report(_ frame: CGRect) {
    playback.report(
      id: playbackID,
      frame: frame,
      viewport: currentViewport(),
      autoplayEnabled: coordinator.autoplayVideos
    )
  }

  private func syncPlayback() {
    if isPlaying {
      guard controller.play(url: url) else {
        playback.finished(playbackID)
        return
      }
    } else {
      controller.pause()
    }
  }

  private func currentViewport() -> CGRect {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    return scene?.windows.first { $0.isKeyWindow }?.bounds ?? .zero
  }
}

private struct EventAttachmentPlaceholder: View {
  let count: Int
  let includesVideo: Bool
  let aspectRatio: CGFloat
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      ZStack {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(Color.secondary.opacity(0.12))

        VStack(spacing: 7) {
          Image(systemName: iconName)
            .font(.system(size: 30, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundColor(.secondary)
        }

        if count > 1 {
          Text("\(count)")
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundColor(.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(.thinMaterial, in: Capsule())
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
      }
    }
    .buttonStyle(.plain)
    .aspectRatio(aspectRatio, contentMode: .fit)
    .frame(maxWidth: .infinity, alignment: .leading)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .accessibilityLabel(accessibilityLabel)
    .accessibilityHint("Loads hidden media.")
  }

  private var accessibilityLabel: String {
    if includesVideo {
      return "Video attachment hidden"
    }

    return count > 1 ? "\(count) attachments hidden" : "Attachment hidden"
  }

  private var iconName: String {
    includesVideo ? "play.circle" : "arrow.down.circle"
  }
}
