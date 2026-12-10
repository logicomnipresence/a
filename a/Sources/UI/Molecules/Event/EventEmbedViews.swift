// a

import SwiftData
import SwiftUI
import UIKit

// Renderers for the embeds that are not notes: an article card (NIP-23), a
// poll with its results (NIP-88) and a voice message (NIP-A0). They render the
// typed values of `NostrArticle`, `NostrPoll` and `NostrVoiceMessage`; relay
// lookups and tag parsing live below, in `EmbeddedEventLookup` and the models.

// MARK: - Author

/// The avatar and name of an embed's author. Reads the stored profile and
/// asks relays for it when it is not stored yet.
struct EmbeddedAuthorLabel: View {
  let publicKey: String
  var avatarSize: CGFloat = 24

  @EnvironmentObject private var nostrData: NostrData
  @Query private var profiles: [RUserProfile]
  @State private var profileRequest: ProfileSearchRequest?

  init(publicKey: String, avatarSize: CGFloat = 24) {
    let key = publicKey.lowercased()
    self.publicKey = key
    self.avatarSize = avatarSize
    var descriptor = FetchDescriptor<RUserProfile>(predicate: #Predicate { $0.publicKey == key })
    descriptor.fetchLimit = 1
    _profiles = Query(descriptor)
  }

  var body: some View {
    HStack(spacing: 8) {
      AvatarView(publicKey: publicKey, url: profiles.first?.avatarUrl, size: avatarSize)
      Text(displayName)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
    .task(id: profiles.first?.hasFeedDisplayMetadata == true) {
      requestProfileIfNeeded()
    }
    .onDisappear {
      profileRequest?.cancel()
      profileRequest = nil
    }
  }

  private var displayName: String {
    if let name = profiles.first?.name, name.isValidName() { return name }
    return (bech32_pubkey(publicKey) ?? publicKey).accordionString(index: 6)
  }

  /// The stored profile reaches `profiles` through SwiftData once it lands.
  @MainActor
  private func requestProfileIfNeeded() {
    guard profiles.first?.hasFeedDisplayMetadata != true, profileRequest == nil else { return }
    let repository = NostrProfileSearchRepository(nostrData: nostrData)
    profileRequest = repository.search(mode: .publicKey(publicKey), limit: 1) { _ in
      Task { @MainActor in
        profileRequest = nil
      }
    }
  }
}

// MARK: - Article

/// A linked NIP-23 article as a card. Articles have no reader in the app, so
/// the card opens the article's public page.
struct ArticleReferencePreview: View {
  private enum Phase: Equatable {
    case loading
    case resolved(NostrArticle)
    case notFound
  }

  let reference: NostrAddressReference

  @EnvironmentObject private var nostrData: NostrData
  @Environment(\.openURL) private var openURL

  @State private var phase: Phase

  init(reference: NostrAddressReference) {
    self.reference = reference
    _phase = State(
      initialValue: EmbeddedEventLookup.cachedArticle(for: reference).map(Phase.resolved)
        ?? .loading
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
          ArticleCard(article: article) {
            EmbeddedAuthorLabel(publicKey: reference.publicKey)
          }
        case .notFound:
          ArticleUnavailableCard()
        }
      }
      .embedCard()
    }
    .buttonStyle(.plain)
    .accessibilityHint("Opens the article")
    .task(id: reference) {
      await resolve()
    }
  }

  @MainActor
  private func resolve() async {
    if case .resolved = phase { return }
    phase = .loading
    let article = await EmbeddedEventLookup.article(
      for: reference,
      activeRelayURLs: nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:)),
      modelContainer: nostrData.modelContainer
    )
    guard !Task.isCancelled else { return }
    phase = article.map(Phase.resolved) ?? .notFound
  }
}

/// The rounded, bordered surface every embed card shares: a quoted note, a
/// quoted poll or voice message, and an article. One style, so they read as the
/// same kind of thing in a post.
struct EmbedCardChrome: ViewModifier {
  static let cornerRadius: CGFloat = 12
  static let padding: CGFloat = 14

  func body(content: Content) -> some View {
    content
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(Self.padding)
      .background(
        Color.secondary.opacity(0.08),
        in: RoundedRectangle(cornerRadius: Self.cornerRadius)
      )
      .overlay {
        RoundedRectangle(cornerRadius: Self.cornerRadius)
          .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
      }
      .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
  }
}

extension View {
  /// Draws the shared embed card surface around this view.
  func embedCard() -> some View {
    modifier(EmbedCardChrome())
  }
}

struct ArticleCard<Author: View>: View {
  let article: NostrArticle
  @ViewBuilder let author: Author

  var body: some View {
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
        author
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
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isLink)
  }

  private static func dateText(_ date: Date) -> String {
    let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
    return sameYear
      ? date.formatted(.dateTime.month(.abbreviated).day())
      : date.formatted(.dateTime.month(.abbreviated).day().year())
  }
}

struct ArticleUnavailableCard: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Label("Article", systemImage: "doc.text")
        .font(.footnote.weight(.semibold))
      Text("Article details aren't on your relays. Open it on the web.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isLink)
  }
}

// MARK: - Poll

/// A NIP-88 poll's choices with live results. The question is shown above by
/// the caller. Tapping a choice votes (single choice); multiple-choice polls
/// collect choices and send them with Vote.
struct NostrPollView: View {
  let poll: NostrPoll

  @EnvironmentObject private var nostrData: NostrData
  @EnvironmentObject private var keyManager: KeyManager
  @EnvironmentObject private var contentSafety: ContentSafetyStore

  @State private var loadedTally: NostrPollTally?
  @State private var pendingChoices = Set<String>()
  @State private var isPublishing = false

  /// Results live in a session cache as well as in state: feed rows are torn
  /// down when scrolled away, and a re-created row should show the results it
  /// already had instead of empty bars and another round of requests.
  private var tally: NostrPollTally? {
    loadedTally ?? NostrPollTallyCache.tally(forKey: tallyCacheKey)
  }

  private func store(_ tally: NostrPollTally) {
    loadedTally = tally
    NostrPollTallyCache.store(tally, forKey: tallyCacheKey)
  }

  /// Per viewer, since the tally records which choices are theirs.
  private var tallyCacheKey: String {
    "\(poll.id)|\(keyManager.selectedPublicKeyHex ?? "")"
  }

  private var activeRelayURLs: [URL] {
    nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:))
  }

  /// Open, not yet answered by the active key, and the key can sign.
  private var canVote: Bool {
    !poll.isEnded()
      && keyManager.selectedPrivateKeyHex != nil
      && (tally?.viewerChoices.isEmpty ?? true)
  }

  var body: some View {
    NostrPollResultsView(
      poll: poll,
      tally: tally,
      pendingChoices: pendingChoices,
      canVote: canVote,
      isPublishing: isPublishing,
      onSelect: select,
      onVote: { vote(for: Array(pendingChoices)) }
    )
    .task(id: poll.id) {
      await loadResponses()
    }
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
    // A closed poll cannot change; an open one refreshes behind its cached results.
    if cached != nil, poll.isEnded() { return }

    let events = await EmbeddedEventLookup.pollResponses(
      to: poll,
      activeRelayURLs: activeRelayURLs
    )
    guard !Task.isCancelled else { return }

    let viewerPublicKey = keyManager.selectedPublicKeyHex
    let fetched = NostrPollTally(poll: poll, events: events, viewerPublicKey: viewerPublicKey)
    // Keep a vote just cast here until relays return it.
    if let cached, !cached.viewerChoices.isEmpty, fetched.viewerChoices.isEmpty { return }
    // A failed refresh (no events at all) must not wipe known results.
    if let cached, cached.voterCount > 0, fetched.voterCount == 0 { return }
    store(fetched)
  }

  private func vote(for optionIDs: [String]) {
    guard let privateKeyHex = keyManager.selectedPrivateKeyHex, !optionIDs.isEmpty else {
      EfimerousManager.shared.showMessage("Add a private key to vote")
      return
    }
    guard !isPublishing else { return }

    // NIP-88: responses go to the poll's relays as well as the voter's.
    let relayURLs = PublishedRelayListPolicy.uniqueURLs(
      poll.relayHints.compactMap(PublishedRelayListPolicy.normalizedRelayURL) + activeRelayURLs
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
            guard failed < relayURLs.count else {
              EfimerousManager.shared.showMessage("Could not send your vote")
              return
            }
            // Count the vote now instead of waiting for relays to echo it.
            store(
              NostrPollTally(
                merging: tally,
                viewerResponse: NostrPollTally.Response(
                  publicKey: response.event.publicKey,
                  createdAt: Date(),
                  optionIDs: optionIDs
                ),
                poll: poll
              )
            )
          }
        }
      }
    } catch {
      EfimerousManager.shared.showMessage("Could not create your vote")
    }
  }
}

/// A poll's choices, results and footer, from plain values.
struct NostrPollResultsView: View {
  let poll: NostrPoll
  /// `nil` while the votes are still loading.
  let tally: NostrPollTally?
  let pendingChoices: Set<String>
  let canVote: Bool
  let isPublishing: Bool
  let onSelect: (NostrPoll.Option) -> Void
  let onVote: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(poll.options) { option in
        // Closed or already answered: plain rows, so results keep full
        // contrast instead of the dimmed look of disabled buttons.
        if canVote {
          Button {
            onSelect(option)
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
          Button("Vote", action: onVote)
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(pendingChoices.isEmpty || isPublishing)
        }
      }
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
        // The app's tint (Settings > accent color), like the rest of the UI.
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

// MARK: - Voice message

/// A NIP-A0 voice message in a post: the chat's player, fed by the remote file
/// and the waveform the event carries.
struct VoiceMessageEmbed: View {
  let message: NostrVoiceMessage

  @EnvironmentObject private var coordinator: Coordinator

  var body: some View {
    VoiceMessagePlayer(
      url: message.url,
      knownWaveform: message.samples.isEmpty && message.duration == 0
        ? nil
        : VoiceMessageWaveform(samples: message.samples, duration: message.duration),
      controlColor: coordinator.accentColorSwitcher
    )
    // A new message gets a new player, never the previous one's state.
    .id(message.url)
  }
}

// MARK: - Previews

#if DEBUG
  private enum EmbedFixtures {
    static let author = String(repeating: "a", count: 64)

    static let article = NostrArticle(
      title: "Why relays should be boring",
      summary: "A short argument for small, dependable relays and clients that do the clever work.",
      publishedAt: Date(timeIntervalSince1970: 1_760_000_000),
      publicKey: author,
      wordCount: 640
    )

    static let poll = NostrPoll(
      id: String(repeating: "b", count: 64),
      publicKey: author,
      question: "Which relay setup do you run?",
      options: [
        .init(id: "one", label: "One big relay"),
        .init(id: "few", label: "A handful of small ones"),
        .init(id: "many", label: "As many as I can find"),
      ],
      endsAt: Date(timeIntervalSince1970: 1_760_000_000)
    )

    static let tally = NostrPollTally(
      votesByOption: ["one": 1, "few": 3, "many": 0],
      voterCount: 4,
      viewerChoices: []
    )
  }

  #Preview("Article card") {
    VStack(spacing: 12) {
      ArticleCard(article: EmbedFixtures.article) {
        Label("Alice", systemImage: "person.crop.circle")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      .embedCard()

      ArticleUnavailableCard()
        .embedCard()
    }
    .padding()
  }

  #Preview("Poll states") {
    ScrollView {
      VStack(spacing: 24) {
        // Votes still loading.
        NostrPollResultsView(
          poll: EmbedFixtures.poll, tally: nil, pendingChoices: [], canVote: false,
          isPublishing: false, onSelect: { _ in }, onVote: {})
        // Closed, with results.
        NostrPollResultsView(
          poll: EmbedFixtures.poll, tally: EmbedFixtures.tally, pendingChoices: [],
          canVote: false, isPublishing: false, onSelect: { _ in }, onVote: {})
        // Open and answerable.
        NostrPollResultsView(
          poll: NostrPoll(
            id: EmbedFixtures.poll.id, publicKey: EmbedFixtures.author,
            question: EmbedFixtures.poll.question, options: EmbedFixtures.poll.options),
          tally: EmbedFixtures.tally, pendingChoices: ["few"], canVote: true,
          isPublishing: false, onSelect: { _ in }, onVote: {})
      }
      .padding()
    }
  }
#endif
