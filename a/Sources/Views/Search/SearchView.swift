// a

import SwiftData
import SwiftUI

struct SearchView: View {
  @Environment(\.modelContext) private var modelContext
  @EnvironmentObject private var nostrData: NostrData
  @EnvironmentObject var keyManager: KeyManager
  @EnvironmentObject private var contentSafety: ContentSafetyStore
  @EnvironmentObject private var navigation: AppNavigation
  @Query private var contactLists: [RContactList]

  @State private var searchText = ""
  @State private var profileResults: [ProfileSearchResult] = []
  @State private var suggestions: [ProfileSearchResult] = []
  @State private var recommendedProfiles: [String: ProfileSearchProfile] = [:]
  @State private var recommendedProfileRequests: [ProfileSearchRequest] = []
  @State private var remoteProfiles: [ProfileSearchProfile] = []
  @State private var isSearchingRelays = false
  @State private var profileSearchTask: Task<Void, Never>?
  @State private var remoteSearchRequest: ProfileSearchRequest?
  @State private var nip05LookupTask: Task<Void, Never>?
  @State private var nip05MetadataRequest: ProfileSearchRequest?
  @State private var searchGeneration = UUID()

  init(initialSearchText: String = "") {
    _searchText = State(initialValue: initialSearchText)
  }

  var body: some View {
    List {
      searchInputSection
      directProfileSection
      directEventSection

      if trimmedSearchText.isEmpty {
        suggestionsSection
      } else {
        profileResultsSection
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("Search")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      refreshSuggestions()
      refreshRecommendedAccounts()
      if !trimmedSearchText.isEmpty {
        scheduleProfileSearch()
      }
      if let activePublicKey {
        nostrData.fetchContactList(forPublicKey: activePublicKey)
      }
    }
    .onChange(of: searchText) { _, _ in
      scheduleProfileSearch()
    }
    .onChange(of: keyManager.selectedKey) { _, _ in
      refreshSuggestions()
      refreshRecommendedAccounts()
      scheduleProfileSearch()
    }
    .onDisappear {
      profileSearchTask?.cancel()
      remoteSearchRequest?.cancel()
      nip05LookupTask?.cancel()
      nip05MetadataRequest?.cancel()
      recommendedProfileRequests.forEach { $0.cancel() }
      recommendedProfileRequests = []
      remoteSearchRequest = nil
      nip05MetadataRequest = nil
    }
  }

  private var activePublicKey: String? {
    if let privateKeyHex = keyManager.selectedPrivateKeyHex {
      return privkey_to_pubkey(privkey: privateKeyHex)
    }

    guard case .pub(let publicKeyHex) = decode_bech32_key(keyManager.selectedKey) else {
      return nil
    }

    return publicKeyHex
  }

  private var trimmedSearchText: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var normalizedSearchText: String {
    ProfileSearchText.normalizedQuery(trimmedSearchText)
  }

  private var pastedPublicKey: String? {
    let normalized = normalizedSearchText
    guard !normalized.isEmpty else { return nil }

    // npub or nprofile, with or without `nostr:`.
    if let publicKeyHex = NIP27.profilePublicKey(fromToken: normalized) {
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

  /// A pasted note1 or nevent1 (any kind the app can show).
  private var pastedEventReference: NostrEventReference? {
    let normalized = normalizedSearchText
    guard !normalized.isEmpty, !normalized.contains(where: \.isWhitespace) else { return nil }
    return NostrEventReference(rawValue: normalized)
  }

  /// A pasted naddr1 of a long-form article.
  private var pastedArticleReference: NostrAddressReference? {
    let normalized = normalizedSearchText
    guard !normalized.isEmpty, !normalized.contains(where: \.isWhitespace) else { return nil }
    return NostrAddressReference(rawValue: normalized)
  }

  /// A pasted identifier opens directly instead of searching profiles.
  private var hasPastedEntity: Bool {
    pastedPublicKey != nil || pastedEventReference != nil || pastedArticleReference != nil
  }

  private var searchInputSection: some View {
    Section("Search") {
      TextField("Name, keyword, npub, note or nevent", text: $searchText, axis: .vertical)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .lineLimit(1...3)
    }
  }

  @ViewBuilder
  private var directProfileSection: some View {
    if let pastedPublicKey, !contentSafety.isBlocked(pastedPublicKey) {
      Section("Open") {
        NavigationLink(value: AppNavigation.Route.profile(publicKey: pastedPublicKey)) {
          SearchProfileRow(
            publicKey: pastedPublicKey,
            profile: profile(for: pastedPublicKey),
            reason: "Public Key"
          )
        }

        if isSearchingRelays {
          searchProgressRow
        }
      }
    }
  }

  @ViewBuilder
  private var directEventSection: some View {
    if let reference = pastedEventReference {
      Section("Open") {
        EventReferencePreview(
          reference: reference,
          sourceEventID: "",
          missingTitle: "Note not found on your relays.",
          unavailableTitle: "Note unavailable.",
          loadingTitle: "Loading note",
          accessibilityNoun: "note"
        )
        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

        Button {
          navigation.push(.event(reference: reference))
        } label: {
          Label("Open Thread", systemImage: "bubble.left.and.bubble.right")
        }
      }
    } else if let article = pastedArticleReference {
      Section("Open") {
        AddressReferencePreview(reference: article)
          .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
      }
    }
  }

  @ViewBuilder
  private var suggestionsSection: some View {
    let recommendedAccounts = visibleRecommendedAccounts

    if recommendedAccounts.isEmpty && suggestions.isEmpty {
      Section {
        SearchEmptyState(
          systemImage: "safari",
          title: "Explore",
          message: "Search by profile name or keyword, or paste an npub, nprofile, note or nevent."
        )
      }
      .listRowBackground(Color.clear)
    } else {
      Section("Suggested Accounts") {
        if !recommendedAccounts.isEmpty {
          ForEach(recommendedAccounts) { account in
            NavigationLink(value: AppNavigation.Route.profile(publicKey: account.publicKey)) {
              SearchProfileRow(
                publicKey: account.publicKey,
                profile: recommendedProfile(for: account),
                reason: "Suggested"
              )
            }
          }
        }

        if !suggestions.isEmpty {
          ForEach(suggestions) { result in
            NavigationLink(value: AppNavigation.Route.profile(publicKey: result.publicKey)) {
              SearchProfileRow(
                publicKey: result.publicKey,
                profile: result.profile,
                reason: result.reason
              )
            }
          }
        }
      }
    }
  }

  @ViewBuilder
  private var profileResultsSection: some View {
    let filteredResults = profileResults.filter {
      $0.publicKey != pastedPublicKey && !contentSafety.isBlocked($0.publicKey)
    }

    if hasPastedEntity {
      EmptyView()
    } else if !filteredResults.isEmpty || isSearchingRelays {
      Section("Profiles") {
        ForEach(filteredResults) { result in
          NavigationLink(value: AppNavigation.Route.profile(publicKey: result.publicKey)) {
            SearchProfileRow(
              publicKey: result.publicKey,
              profile: result.profile,
              reason: result.reason
            )
          }
        }

        if isSearchingRelays {
          searchProgressRow
        }
      }
    } else {
      Section {
        if normalizedSearchText.count < 2 {
          SearchEmptyState(
            systemImage: "text.cursor",
            title: "Keep Typing",
            message: "Enter at least two characters, or paste an npub, nprofile, note or nevent."
          )
        } else if !nostrData.isNetworkEnabled {
          SearchEmptyState(
            systemImage: "wifi.slash",
            title: "Offline",
            message: "Turn network access on to search for profiles."
          )
        } else if nostrData.storedRelays.activeRelayAddresses.isEmpty {
          SearchEmptyState(
            systemImage: "network.slash",
            title: "No Active Relays",
            message: "Turn on a relay to search for profiles."
          )
        } else {
          SearchEmptyState(
            systemImage: "person.crop.circle.badge.questionmark",
            title: "No Results",
            message: "No profiles were found on your active relays."
          )
        }
      }
      .listRowBackground(Color.clear)
    }
  }

  private var searchProgressRow: some View {
    HStack(spacing: 12) {
      ProgressView()
        .controlSize(.small)

      Text("Searching relays...")
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
  }

  private func scheduleProfileSearch() {
    profileSearchTask?.cancel()
    remoteSearchRequest?.cancel()
    nip05LookupTask?.cancel()
    nip05MetadataRequest?.cancel()
    remoteSearchRequest = nil
    nip05MetadataRequest = nil

    let generation = UUID()
    searchGeneration = generation
    remoteProfiles = []
    isSearchingRelays = false

    let query = normalizedSearchText
    if let pastedPublicKey {
      profileResults = []
      guard !contentSafety.isBlocked(pastedPublicKey) else { return }
      isSearchingRelays = true
      beginRemoteSearch(
        mode: .publicKey(pastedPublicKey),
        query: query,
        generation: generation
      )
      return
    }

    guard pastedEventReference == nil, pastedArticleReference == nil, query.count >= 2 else {
      profileResults = []
      return
    }

    isSearchingRelays = true
    profileSearchTask = Task {
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }

      await MainActor.run {
        refreshProfileResults(for: query)
      }

      try? await Task.sleep(for: .milliseconds(120))
      guard !Task.isCancelled else { return }

      await MainActor.run {
        guard searchGeneration == generation else { return }
        beginRemoteSearch(mode: .text(trimmedSearchText), query: query, generation: generation)
        beginNIP05Lookup(query: trimmedSearchText, generation: generation)
      }
    }
  }

  private func refreshProfileResults(for query: String) {
    let profiles = mergedProfiles(cached: fetchProfiles(limit: 2_000), remote: remoteProfiles)
    let scored = scoreProfiles(
      profiles,
      query: query,
      remotePublicKeys: Set(remoteProfiles.map(\.publicKey))
    )

    profileResults = Array(scored.prefix(20))
  }

  private func beginRemoteSearch(
    mode: ProfileSearchMode,
    query: String,
    generation: UUID
  ) {
    guard searchGeneration == generation else { return }

    let repository = NostrProfileSearchRepository(nostrData: nostrData)
    remoteSearchRequest = repository.search(mode: mode, limit: 20) { profiles in
      Task { @MainActor in
        guard searchGeneration == generation else { return }

        remoteProfiles = mergedProfiles(cached: remoteProfiles, remote: profiles)
        isSearchingRelays = false
        remoteSearchRequest = nil

        if !mode.isExactPublicKey {
          refreshProfileResults(for: query)
        }
      }
    }
  }

  private func beginNIP05Lookup(query: String, generation: UUID) {
    guard NIP05.parse(ProfileSearchText.normalizedQuery(query)) != nil else { return }

    nip05LookupTask = Task {
      guard let resolvedProfile = await ProfileSearchText.resolvedNIP05Profile(for: query),
        !Task.isCancelled
      else {
        return
      }

      await MainActor.run {
        guard searchGeneration == generation else { return }
        remoteProfiles = mergedProfiles(cached: remoteProfiles, remote: [resolvedProfile])
        refreshProfileResults(for: ProfileSearchText.normalizedQuery(query))

        let repository = NostrProfileSearchRepository(nostrData: nostrData)
        nip05MetadataRequest = repository.search(
          mode: .publicKey(resolvedProfile.publicKey),
          limit: 1
        ) { profiles in
          Task { @MainActor in
            guard searchGeneration == generation else { return }
            remoteProfiles = mergedProfiles(
              cached: remoteProfiles,
              remote: profiles.isEmpty ? [resolvedProfile] : profiles
            )
            nip05MetadataRequest = nil
            refreshProfileResults(for: ProfileSearchText.normalizedQuery(query))
          }
        }
      }
    }
  }

  private func refreshSuggestions() {
    let profiles = fetchProfiles(limit: 220)
    suggestions = Array(
      scoreProfiles(profiles, query: "")
        .filter { !Self.recommendedPublicKeys.contains($0.publicKey) }
        .prefix(18)
    )
  }

  private var visibleRecommendedAccounts: [RecommendedAccount] {
    let followingPublicKeys = currentFollowingPublicKeys
    return Self.recommendedAccounts.filter { account in
      account.publicKey != activePublicKey
        && !followingPublicKeys.contains(account.publicKey)
        && !contentSafety.isBlocked(account.publicKey)
    }
  }

  private var currentFollowingPublicKeys: Set<String> {
    guard let activePublicKey else { return [] }
    return Set(
      contactLists.first { $0.publicKey == activePublicKey }?
        .effectiveFollowingPublicKeys ?? []
    )
  }

  private func recommendedProfile(for account: RecommendedAccount) -> ProfileSearchProfile? {
    if let profile = recommendedProfiles[account.publicKey] {
      return profile
    }

    if let profile = profile(for: account.publicKey) {
      return profile
    }

    return ProfileSearchProfile(
      publicKey: account.publicKey,
      name: account.fallbackName,
      about: "",
      picture: "",
      nip05: "",
      createdAt: .distantPast
    )
  }

  private func refreshRecommendedAccounts() {
    recommendedProfileRequests.forEach { $0.cancel() }
    recommendedProfileRequests = []

    let repository = NostrProfileSearchRepository(nostrData: nostrData)
    for account in visibleRecommendedAccounts {
      if let cachedProfile = profile(for: account.publicKey) {
        recommendedProfiles[account.publicKey] = cachedProfile
      }

      let request = repository.search(mode: .publicKey(account.publicKey), limit: 1) { profiles in
        guard let profile = profiles.first else { return }
        Task { @MainActor in
          recommendedProfiles[account.publicKey] = profile
        }
      }
      recommendedProfileRequests.append(request)
    }
  }

  private func scoreProfiles(
    _ profiles: [ProfileSearchProfile],
    query: String,
    remotePublicKeys: Set<String> = []
  ) -> [ProfileSearchResult] {
    let activePublicKey = activePublicKey
    let interactionScores = fetchInteractionScores(activePublicKey: activePublicKey)
    let watcherTerms = fetchWatcherTerms(activePublicKey: activePublicKey)
    let postSignals = fetchPostSignals(watcherTerms: watcherTerms)
    let followingPublicKeys = fetchFollowingPublicKeys(activePublicKey: activePublicKey)

    return profiles
      .compactMap { profile -> ProfileSearchResult? in
        guard profile.publicKey != activePublicKey else { return nil }
        guard !contentSafety.isBlocked(profile.publicKey) else { return nil }

        let npub = bech32_pubkey(profile.publicKey) ?? profile.publicKey
        let searchableText = [
          profile.name,
          profile.about,
          profile.nip05,
          profile.publicKey,
          npub,
          postSignals.profileText[profile.publicKey] ?? "",
        ]
        .joined(separator: " ")
        .lowercased()

        let isRemoteResult = remotePublicKeys.contains(profile.publicKey)
        guard query.isEmpty || searchableText.contains(query) || isRemoteResult else { return nil }

        var score = 0
        var reasons: [String] = []

        if !query.isEmpty {
          if profile.name.lowercased().contains(query) {
            score += 80
            reasons.append("Name")
          }
          if profile.nip05.lowercased().contains(query) {
            score += 100
            reasons.append("NIP-05")
          }
          if npub.lowercased().contains(query) || profile.publicKey.lowercased().contains(query) {
            score += 70
            reasons.append("Public Key")
          }
          if profile.about.lowercased().contains(query) {
            score += 45
            reasons.append("Bio")
          }
          if (postSignals.profileText[profile.publicKey] ?? "").lowercased().contains(query) {
            score += 35
            reasons.append("Posts")
          }
        }

        let interactionScore = interactionScores[profile.publicKey, default: 0]
        if interactionScore > 0 {
          score += 40 + min(interactionScore, 40)
          reasons.append("Interaction")
        }

        let likeScore = postSignals.likeScores[profile.publicKey, default: 0]
        if likeScore > 0 {
          score += min(likeScore, 50)
          reasons.append("Liked Posts")
        }

        if followingPublicKeys.contains(profile.publicKey) {
          score += 30
          reasons.append("Following")
        }

        if postSignals.watcherMatches.contains(profile.publicKey) {
          score += 25
          reasons.append("My Verse")
        }

        if isRemoteResult {
          score += 20
        }

        if profile.createdAt > .distantPast {
          score += 4
        }

        guard !query.isEmpty || score > 0 || profile.hasMetadata else { return nil }

        return ProfileSearchResult(
          publicKey: profile.publicKey,
          profile: profile,
          score: score,
          reason: reasons.first
            ?? (isRemoteResult ? "Search" : (profile.hasMetadata ? "Cached" : "Profile"))
        )
      }
      .sorted { lhs, rhs in
        if lhs.score == rhs.score {
          return profileSortTitle(lhs.profile, publicKey: lhs.publicKey)
            .localizedCaseInsensitiveCompare(
              profileSortTitle(rhs.profile, publicKey: rhs.publicKey)
            ) == .orderedAscending
        }

        return lhs.score > rhs.score
      }
  }

  private func fetchProfiles(limit: Int) -> [ProfileSearchProfile] {
    var descriptor = FetchDescriptor<RUserProfile>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    descriptor.fetchLimit = limit
    return ((try? modelContext.fetch(descriptor)) ?? [])
      .compactMap(ProfileSearchProfile.init(cachedProfile:))
  }

  private func mergedProfiles(
    cached: [ProfileSearchProfile],
    remote: [ProfileSearchProfile]
  ) -> [ProfileSearchProfile] {
    var profilesByPublicKey = Dictionary(uniqueKeysWithValues: cached.map { ($0.publicKey, $0) })

    for profile in remote {
      if let existing = profilesByPublicKey[profile.publicKey],
        existing.createdAt > profile.createdAt
      {
        continue
      }
      profilesByPublicKey[profile.publicKey] = profile
    }

    return Array(profilesByPublicKey.values)
  }

  private func fetchInteractionScores(activePublicKey: String?) -> [String: Int] {
    guard let activePublicKey else { return [:] }

    var scores: [String: Int] = [:]

    var messageDescriptor = FetchDescriptor<RDirectMessage>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    messageDescriptor.fetchLimit = 160

    for message in (try? modelContext.fetch(messageDescriptor)) ?? [] {
      guard let peerPublicKey = message.peerPublicKey(for: activePublicKey) else { continue }
      scores[peerPublicKey, default: 0] += 6
    }

    var reactionDescriptor = FetchDescriptor<RReaction>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    reactionDescriptor.fetchLimit = 240

    for reaction in (try? modelContext.fetch(reactionDescriptor)) ?? [] {
      if reaction.reactorPublicKey == activePublicKey {
        scores[reaction.targetPublicKey, default: 0] += 4
      } else if reaction.targetPublicKey == activePublicKey {
        scores[reaction.reactorPublicKey, default: 0] += 5
      }
    }

    var followDescriptor = FetchDescriptor<RFollowNotification>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    followDescriptor.fetchLimit = 120

    for notification in (try? modelContext.fetch(followDescriptor)) ?? []
      where notification.targetPublicKey == activePublicKey
    {
      scores[notification.followerPublicKey, default: 0] += 5
    }

    return scores
  }

  private struct PostSignals {
    var likeScores: [String: Int] = [:]
    var watcherMatches = Set<String>()
    var profileText: [String: String] = [:]
  }

  private func fetchPostSignals(watcherTerms: [String]) -> PostSignals {
    var noteDescriptor = FetchDescriptor<RTextNote>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    noteDescriptor.fetchLimit = 220
    let notes = (try? modelContext.fetch(noteDescriptor)) ?? []

    var likeScoresByEventID: [String: Int] = [:]
    var reactionDescriptor = FetchDescriptor<RReaction>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    reactionDescriptor.fetchLimit = 600

    for reaction in (try? modelContext.fetch(reactionDescriptor)) ?? [] where reaction.isLike {
      likeScoresByEventID[reaction.reactedEventId, default: 0] += 1
    }

    var signals = PostSignals()

    for note in notes where TextNoteFeedPolicy.accepts(content: note.content) {
      signals.likeScores[note.publicKey, default: 0] += likeScoresByEventID[note.eventId, default: 0]

      let normalizedContent = note.content.lowercased()
      if watcherTerms.contains(where: { normalizedContent.contains($0) }) {
        signals.watcherMatches.insert(note.publicKey)
      }

      if signals.profileText[note.publicKey, default: ""].count < 2_000 {
        signals.profileText[note.publicKey, default: ""].append(" \(normalizedContent)")
      }
    }

    return signals
  }

  private func fetchWatcherTerms(activePublicKey: String?) -> [String] {
    guard let activePublicKey else { return [] }

    let ownerPublicKey = activePublicKey
    let descriptor = FetchDescriptor<VerseWatcher>(
      predicate: #Predicate { $0.ownerPublicKey == ownerPublicKey && $0.isEnabled }
    )

    let watchers = (try? modelContext.fetch(descriptor)) ?? []
    return watchers.flatMap(\.terms)
  }

  private func fetchFollowingPublicKeys(activePublicKey: String?) -> Set<String> {
    guard let activePublicKey else { return [] }

    let ownerPublicKey = activePublicKey
    var descriptor = FetchDescriptor<RContactList>(
      predicate: #Predicate { $0.publicKey == ownerPublicKey }
    )
    descriptor.fetchLimit = 1

    guard let contactList = try? modelContext.fetch(descriptor).first else {
      return []
    }

    return Set(contactList.effectiveFollowingPublicKeys)
  }

  private func profile(for publicKey: String) -> ProfileSearchProfile? {
    let remoteProfile = remoteProfiles.first { $0.publicKey == publicKey }
    var descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == publicKey }
    )
    descriptor.fetchLimit = 1

    let cachedProfile = (try? modelContext.fetch(descriptor).first)
      .flatMap(ProfileSearchProfile.init(cachedProfile:))

    guard let remoteProfile else { return cachedProfile }
    guard let cachedProfile else { return remoteProfile }
    return remoteProfile.createdAt >= cachedProfile.createdAt ? remoteProfile : cachedProfile
  }

  private func profileSortTitle(_ profile: ProfileSearchProfile?, publicKey: String) -> String {
    if let name = profile?.name, name.isValidName() {
      return name
    }

    return bech32_pubkey(publicKey) ?? publicKey
  }

  private static let recommendedAccounts = [
    RecommendedAccount(
      publicKey: "4c27eda72e9371c065c3d69568152c87607e4f0862f749eefd58776b06163730",
      fallbackName: "Fer"
    ),
    RecommendedAccount(
      publicKey: "ac44a2bad2e5308a18f38170fa5e0d9a4604a5ad1e37184c0284e4e6ce8f0df5",
      fallbackName: "a social media"
    ),
  ]

  private static let recommendedPublicKeys = Set(recommendedAccounts.map(\.publicKey))
}

private struct RecommendedAccount: Identifiable {
  var id: String { publicKey }
  let publicKey: String
  let fallbackName: String
}

private struct ProfileSearchResult: Identifiable {
  var id: String { publicKey }
  let publicKey: String
  let profile: ProfileSearchProfile?
  let score: Int
  let reason: String
}

private struct SearchProfileRow: View {
  let publicKey: String
  let profile: ProfileSearchProfile?
  let reason: String

  var body: some View {
    HStack(spacing: 12) {
      AvatarView(publicKey: publicKey, url: profile?.avatarURL, size: 42)

      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(displayName)
            .font(.body.weight(.semibold))
            .foregroundColor(.primary)
            .lineLimit(1)

          Spacer(minLength: 8)

          Text(reason)
            .font(.caption.weight(.medium))
            .foregroundColor(.secondary)
            .lineLimit(1)
        }

        Text(shortPublicKey)
          .font(.caption)
          .foregroundColor(.secondary)
          .lineLimit(1)

        if let nip05Identifier {
          Text(nip05Identifier)
            .font(.caption)
            .foregroundColor(.secondary)
            .lineLimit(1)
        }

        if let about = profile?.about, !about.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          Text(about)
            .font(.subheadline)
            .foregroundColor(.secondary)
            .lineLimit(2)
        }
      }
    }
    .padding(.vertical, 4)
  }

  private var displayName: String {
    if let name = profile?.name, name.isValidName() {
      return name
    }

    return shortPublicKey
  }

  private var shortPublicKey: String {
    (bech32_pubkey(publicKey) ?? publicKey).accordionString(index: 10)
  }

  private var nip05Identifier: String? {
    guard let nip05 = profile?.nip05.trimmingCharacters(in: .whitespacesAndNewlines),
      !nip05.isEmpty
    else {
      return nil
    }

    return nip05
  }
}

private struct SearchEmptyState: View {
  let systemImage: String
  let title: String
  let message: String

  var body: some View {
    VStack(spacing: 12) {
      Image(systemName: systemImage)
        .font(.system(size: 34, weight: .regular))
        .foregroundColor(.secondary)

      Text(title)
        .font(.headline)

      Text(message)
        .font(.subheadline)
        .foregroundColor(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 300)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 28)
  }
}

struct SearchView_Previews: PreviewProvider {
  static var previews: some View {
    NavigationStack {
      SearchView()
        .environmentObject(KeyManager())
        .environmentObject(ContentSafetyStore())
        .environmentObject(AppNavigation())
        .environmentObject(Coordinator())
        .environmentObject(NostrData.shared.initPreview())
        .modelContainer(NostrData.shared.modelContainer)
    }
  }
}
