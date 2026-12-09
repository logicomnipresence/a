// a

import Kingfisher
import NostrKit
import SwiftData
import SDWebImageSwiftUI
import SwiftUI

struct ProfileDetailView: View {
  // QRVIEW PARAMETERS
  @EnvironmentObject var nostrData: NostrData
  @EnvironmentObject var navigation: AppNavigation
  @EnvironmentObject var keyManager: KeyManager
  @EnvironmentObject var contentSafety: ContentSafetyStore
  @EnvironmentObject private var coordinator: Coordinator
  @EnvironmentObject private var mediaPresenter: EventMediaPresenter
  @Environment(\.modelContext) private var modelContext

  // SWIFT DATA OBJECTS
  let publicKey: String
  @Query var userProfiles: [RUserProfile]
  @Query var contactLists: [RContactList]

  @State private var principalOpacity: Double = 1.0
  @State private var yOffset: CGFloat = 0
  @State private var isPublishingFollow = false
  @State private var followStateOverride: Bool?
  @State private var showKeyGenerator = false
  @State private var showPublishedRelays = false
  @State private var showBlockConfirmation = false
  @State private var showProfileReportDialog = false
  @State private var isPublishingModeration = false
  @State private var profileMetadataRequest: ProfileSearchRequest?
  @State private var selectedFeedFilter: ProfileFeedFilter = .all
  /// Automatic loads in a row that added nothing to the selected tab. Tabs like
  /// Replies can hide whole pages, so after a few the profile stops searching.
  @State private var emptyFilteredLoadStreak = 0
  @State private var filteredCountAtLoadStart: Int?
  @StateObject private var profileFeedController = HomeFeedController()
  @StateObject private var supplementStore = FeedEventSupplementStore()
  @StateObject private var eventPresenter = FeedEventPresenter()
  @StateObject private var pullRefresh = FeedPullRefresh()

  init(publicKey: String) {
    self.publicKey = publicKey

    let profilePublicKey = publicKey
    var profileDescriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == profilePublicKey }
    )
    profileDescriptor.fetchLimit = 1
    _userProfiles = Query(profileDescriptor)
  }

  init(userProfile: RUserProfile) {
    self.init(publicKey: userProfile.publicKey)
  }

  var userProfile: RUserProfile {
    userProfiles.first ?? RUserProfile.createEmpty(withPublicKey: publicKey)
  }

  var contactList: RContactList? {
    return contactLists.first { $0.publicKey == self.publicKey }
  }

  var currentUserPublicKey: String? {
    keyManager.publicKeyHex(for: keyManager.selectedKey)
  }

  var currentUserSigningPublicKey: String? {
    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else { return nil }
    return privkey_to_pubkey(privkey: privateKeyHex)
  }

  var currentUserContactList: RContactList? {
    guard let currentUserPublicKey else { return nil }
    return contactLists.first { $0.publicKey == currentUserPublicKey }
  }

  var isCurrentUserProfile: Bool {
    currentUserPublicKey == publicKey
  }

  var isFollowing: Bool {
    if let followStateOverride {
      return followStateOverride
    }

    return currentUserContactList?.isFollowing(publicKey) ?? false
  }

  var isFollowedByViewedProfile: Bool {
    guard let currentUserPublicKey, currentUserPublicKey != publicKey else { return false }

    return contactList?.isFollowing(currentUserPublicKey) ?? false
  }

  // EVENTS OF USER
  var textNotes: [FeedItem] {
    profileFeedController.visibleItems.filter { item in
      selectedFeedFilter.matches(item)
        && !contentSafety.shouldHide(
          eventID: item.eventId,
          authorPublicKey: item.pubkey,
          actorPublicKey: item.repost?.publicKey
        )
    }
  }

  private var profileFeedItemIDs: [String] {
    profileFeedController.visibleItems.map(\.id)
  }

  private var isProfileBlocked: Bool {
    !isCurrentUserProfile && contentSafety.isBlocked(publicKey)
  }

  var profilePublicKeyBech32: String {
    bech32_pubkey(publicKey) ?? publicKey
  }

  var body: some View {
    let avatarUrl = userProfile.avatarUrl
    let username = profileDisplayTitle
    let pubkey = publicKey

    Group {
      if isProfileBlocked {
        blockedProfileContent
      } else {
        profileFeed
      }
    }
    .feedEventPresentations(eventPresenter)

    // FETCH
    .task(id: publicKey) {
      profileFeedController.configure(modelContainer: nostrData.modelContainer, nostrData: nostrData)
      profileFeedController.setViewportActive(true)
      supplementStore.configure(modelContainer: nostrData.modelContainer, nostrData: nostrData)
      profileFeedController.setScope(
        .profile(pubkey: publicKey),
        bootstrapImmediately: false
      )
      refreshDisplayedProfileMetadata()
      nostrData.fetchContactList(forPublicKey: publicKey)
      if let currentUserPublicKey {
        nostrData.fetchContactList(forPublicKey: currentUserPublicKey)
      }
      await profileFeedController.bootstrapLatestPage()
      refreshFeedSupplements()
    }
    .task(id: "\(publicKey)|\(userProfile.nip05)") {
      await verifyDisplayedProfileNIP05IfNeeded()
    }
    .onChange(of: profileFeedItemIDs) { _, _ in
      refreshFeedSupplements()
    }
    .onChange(of: currentUserPublicKey) { _, publicKey in
      supplementStore.updateSelectionPublicKey(publicKey)
    }
    .onChange(of: selectedFeedFilter) { _, _ in
      emptyFilteredLoadStreak = 0
      filteredCountAtLoadStart = nil
      if textNotes.isEmpty {
        loadOlderProfilePosts(userInitiated: true)
      }
    }
    .onAppear {
      profileFeedController.setViewportActive(true)
    }
    .onDisappear {
      pullRefresh.reset()
      profileFeedController.setViewportActive(false)
      profileMetadataRequest?.cancel()
      profileMetadataRequest = nil
    }
    .sheet(isPresented: $showKeyGenerator) {
      NavigationStack {
        KeyGen(initialMode: .generate)
          .environmentObject(keyManager)
      }
    }
    .sheet(isPresented: $showPublishedRelays) {
      NavigationStack {
        ProfilePublishedRelaysView(publicKey: publicKey)
          .environmentObject(nostrData)
      }
    }
    .confirmationDialog(
      "Report Account",
      isPresented: $showProfileReportDialog,
      titleVisibility: .visible
    ) {
      if ModerationConfiguration.current.isConfigured {
        Button("Report to a") {
          navigation.push(.safetyReport(target: .profile(publicKey: publicKey)))
        }
      }
      Button("Spam", role: .destructive) {
        reportProfile(type: .spam)
      }
      Button("Nudity", role: .destructive) {
        reportProfile(type: .nudity)
      }
      Button("Impersonation", role: .destructive) {
        reportProfile(type: .impersonation)
      }
      Button("Abusive Content", role: .destructive) {
        reportProfile(type: .profanity)
      }
      Button("Illegal Content", role: .destructive) {
        reportProfile(type: .illegal)
      }
      Button("Other", role: .destructive) {
        reportProfile(type: .other)
      }
      if let reportURL = AppSafetyContact.reportURL(target: .profile(publicKey: publicKey)) {
        Link("Email Safety Support", destination: reportURL)
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(ModerationConfiguration.current.isConfigured
        ? "The account is blocked immediately. Selecting a public report reason sends your signed report to your active relays and to a's safety team. Report to a submits privately without publishing to relays."
        : "The account is blocked immediately. Selecting a reason publishes a public Nostr report to your active relays when signing is available. Email Safety Support contacts Logic separately.")
    }
    .confirmationDialog(
      "Block Account?",
      isPresented: $showBlockConfirmation,
      titleVisibility: .visible
    ) {
      Button("Block Account", role: .destructive) {
        blockProfile()
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Posts, activity, search results, and messages from this account will be hidden for the active key.")
    }
    .navigationTitle("")

    .toolbar {
      //UserProfileNavigationTitle(userProfile: userProfile)

      ToolbarItem(placement: .principal) {
        HStack {
          // AVATAR
          AvatarView(publicKey: pubkey, url: avatarUrl, size: 32)
          VStack(alignment: .leading) {
            // USERNAME
            HStack(spacing: 2) {
              Text(username)
                .font(.subheadline)
                .lineLimit(1)

                if userProfile.nip05VerificationStatus == .verified {
                  Image(systemName: "checkmark.seal.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Verified NIP-05")
                }
            }
            //PUBKEY
            HStack(alignment: .center, spacing: 2) {
              Text("\(Text(pubkey.prefix(8)))...")
              Image(systemName: "key.horizontal")
            }
            .font(.caption)
            .foregroundColor(.secondary)
          }
        }
        .opacity(principalOpacity)
      }

      //QR CODE
      ToolbarItem(placement: .navigationBarTrailing) {
        Button {
          navigation.push(.qr(publicKey: publicKey))
        } label: {
          Image(systemName: "qrcode")
        }
        .accessibilityLabel("QR Code")
      }

      //ACTION BUTTONS
      ToolbarItem(placement: .navigationBarTrailing) {
        Menu {
          Button {
            copyProfilePublicKey()
          } label: {
            Label("Copy npub", systemImage: "doc.on.doc")
          }

          Button {
            copyProfilePublicKeyHex()
          } label: {
            Label("Copy public key", systemImage: "key.horizontal")
          }

          Button {
            showPublishedRelays = true
          } label: {
            Label("See Relays", systemImage: "dot.radiowaves.left.and.right")
          }

          if !isCurrentUserProfile {
            Divider()

            if isProfileBlocked {
              Button {
                unblockProfile()
              } label: {
                Label("Unblock Account", systemImage: "person.crop.circle.badge.checkmark")
              }
            } else {
              Button {
                showProfileReportDialog = true
              } label: {
                Label("Report Account", systemImage: "exclamationmark.bubble")
              }

              Button(role: .destructive) {
                showBlockConfirmation = true
              } label: {
                Label("Block Account", systemImage: "hand.raised")
              }
            }
          }
        } label: {
          Image(systemName: "ellipsis")
        }
        .disabled(isPublishingModeration)
        .accessibilityLabel("More")
      }
    }
  }

  private var blockedProfileContent: some View {
    ContentUnavailableView {
      Label("Account Blocked", systemImage: "person.crop.circle.badge.xmark")
    } description: {
      Text("This account and its content are hidden for the active key.")
    } actions: {
      Button("Unblock") {
        unblockProfile()
      }
      .buttonStyle(.borderedProminent)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var profileFeed: some View {
    FeedRefreshContainer(pullRefresh: pullRefresh) {
      profileFeedList
    }
    .accessibilityAction(named: "Refresh Profile", refreshProfile)
  }

  private var profileFeedList: some View {
    FeedCollectionView(
      header: profileHeaderState,
      rows: textNotes.map { item in
        ProfileFeedRow(item: item, supplement: supplementStore.supplement(for: item))
      },
      footer: ProfileFeedFooterState(
        pageState: profileFooterPageState,
        filter: selectedFeedFilter,
        isEmpty: textNotes.isEmpty,
        loadedCount: profileFeedController.visibleItems.count
      ),
      rowSpacing: 20,
      contentInsets: NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 16, trailing: 0),
      headerContent: { state in
        VStack(spacing: 0) {
          if let bannerURL = state.bannerURL {
            ProfileBannerView(url: bannerURL, accessibilityDescription: state.bannerAlt)
          }
          profileHeader(
            username: state.username,
            avatarUrl: state.avatarURL,
            publicKey: publicKey,
            overlapsBanner: state.bannerURL != nil
          )
          profileFeedPicker
          Divider()
        }
        .feedCellEnvironment(cellEnvironment)
      },
      rowContent: { row in
        VStack(spacing: 20) {
          FeedEventView(feedItem: row.item, supplement: row.supplement)
            .equatable()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
          Divider()
        }
        .feedCellEnvironment(cellEnvironment)
      },
      footerContent: { state in
        olderProfileFeedLoader(state)
          .feedCellEnvironment(cellEnvironment)
      },
      onNearEnd: { loadOlderProfilePosts() },
      onScrollOffsetChange: { offset in
        updatePrincipalOpacity(offset: -offset)
      },
      onPull: pullRefresh.updatePull,
      onDragEnded: {
        if pullRefresh.dragEnded() {
          refreshProfile()
        }
      }
    )
    .ignoresSafeArea(.container, edges: .vertical)
  }

  /// Unlike opening the profile, a pull rescans every follower instead of
  /// waiting for the weekly scan.
  private func refreshProfile() {
    pullRefresh.refresh {
      refreshDisplayedProfileMetadata()
      nostrData.fetchContactList(forPublicKey: publicKey, force: true, rescanFollowers: true)
      await profileFeedController.refreshScopedLatest()
      refreshFeedSupplements()
    }
  }

  private var profileHeaderState: ProfileHeaderState {
    ProfileHeaderState(
      username: profileDisplayTitle,
      avatarURL: userProfile.avatarUrl,
      bannerURL: userProfile.bannerURL,
      bannerAlt: userProfile.bannerAlt,
      about: userProfile.about,
      nip05: userProfile.nip05,
      nip05VerificationStatus: userProfile.nip05VerificationStatusRaw,
      nip05VerificationURL: userProfile.nip05VerificationURLString,
      followingCount: contactList?.visibleFollowingCount ?? 0,
      followedByCount: contactList?.visibleFollowedByCount ?? 0,
      isFollowing: isFollowing,
      isFollowedByViewedProfile: isFollowedByViewedProfile,
      isPublishingFollow: isPublishingFollow,
      isCurrentUserProfile: isCurrentUserProfile,
      canSign: keyManager.selectedPrivateKeyHex != nil,
      selectedFeedFilter: selectedFeedFilter
    )
  }

  private var cellEnvironment: FeedCellEnvironment {
    FeedCellEnvironment(
      nostrData: nostrData,
      navigation: navigation,
      keyManager: keyManager,
      coordinator: coordinator,
      contentSafety: contentSafety,
      mediaPresenter: mediaPresenter,
      eventPresenter: eventPresenter,
      modelContext: modelContext
    )
  }

  @ViewBuilder
  private func olderProfileFeedLoader(_ state: ProfileFeedFooterState) -> some View {
    switch state.pageState {
    case .available where state.isEmpty:
      OlderSearchPausedFooter(message: state.filter.loadedEmptyMessage) {
        loadOlderProfilePosts(userInitiated: true)
      }
    case .paused:
      OlderSearchPausedFooter(
        message: state.isEmpty ? state.filter.loadedEmptyMessage : "No more found further back."
      ) {
        loadOlderProfilePosts(userInitiated: true)
      }
    case .available, .loading:
      // Reaching this footer starts the next page (see FeedCollectionView), so
      // the idle state already looks like loading.
      ProfileEventSkeletonBatch(count: 1)
        .opacity(0.9)
    case .reachedEnd:
      Text(state.isEmpty ? state.filter.emptyMessage : state.filter.endMessage)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    case .hidden:
      EmptyView()
    }
  }

  private static let maximumEmptyFilteredLoads = 5

  /// The controller's page state, paused as well when the selected tab has
  /// gone several automatic loads without gaining a post.
  private var profileFooterPageState: FeedOlderPageState {
    let state = profileFeedController.olderPageState
    if state == .available, emptyFilteredLoadStreak >= Self.maximumEmptyFilteredLoads {
      return .paused
    }
    return state
  }

  private func loadOlderProfilePosts(userInitiated: Bool = false) {
    // Settle the previous load (which may have completed synchronously from the
    // controller's buffer): did it add anything to the selected tab?
    if let startCount = filteredCountAtLoadStart, !profileFeedController.isLoadingOlder {
      filteredCountAtLoadStart = nil
      emptyFilteredLoadStreak = textNotes.count > startCount ? 0 : emptyFilteredLoadStreak + 1
    }

    if userInitiated {
      emptyFilteredLoadStreak = 0
    } else if emptyFilteredLoadStreak >= Self.maximumEmptyFilteredLoads {
      return
    }

    // The controller ignores requests while the profile is off screen.
    guard profileFeedController.canLoadOlder,
      !profileFeedController.isLoadingOlder
    else {
      return
    }

    filteredCountAtLoadStart = textNotes.count
    profileFeedController.loadOlder(
      trigger: userInitiated ? "profile-search-earlier" : "profile-near-end",
      userInitiated: userInitiated
    )
  }

  private var profileFeedPicker: some View {
    Picker("Profile activity", selection: $selectedFeedFilter) {
      ForEach(ProfileFeedFilter.allCases) { filter in
        Text(filter.title).tag(filter)
      }
    }
    .pickerStyle(.segmented)
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
  }

  private var profileDisplayTitle: String {
    if userProfile.name.isValidName() {
      return userProfile.name
    }

    return profilePublicKeyBech32.accordionString(index: 10)
  }

  private func refreshFeedSupplements() {
    supplementStore.update(
      items: profileFeedController.visibleItems,
      selectedPublicKeyHex: currentUserPublicKey
    )
  }

  @ViewBuilder
  private func profileHeader(
    username: String,
    avatarUrl: URL?,
    publicKey: String,
    overlapsBanner: Bool
  ) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .top, spacing: 16) {
        VStack(alignment: .leading, spacing: 5) {
          Text(username)
            .font(.largeTitle.weight(.bold))
            .lineLimit(2)
            .minimumScaleFactor(0.78)
            .fixedSize(horizontal: false, vertical: true)

          profileVerificationLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        AvatarView(publicKey: publicKey, url: avatarUrl, size: 88)
          .overlay {
            if overlapsBanner {
              Circle().strokeBorder(Color(.systemBackground), lineWidth: 4)
            }
          }
          // With a banner, lift the avatar so it straddles the banner's edge.
          .padding(.top, overlapsBanner ? -44 : 2)
      }

      if let about = userProfile.aboutFormatted {
        Text(about)
          .font(.body)
          .lineSpacing(3)
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)
          .lineLimit(8)
      }

      profileStatsRow
      profileActionSection
    }
    .padding(.horizontal, 16)
    .padding(.top, 12)
    .padding(.bottom, 16)
  }

  @ViewBuilder
  private var profileVerificationLine: some View {
    if let verifiedIdentifier = userProfile.verifiedNIP05 {
      HStack(alignment: .center, spacing: 5) {
        if let verificationURL = userProfile.nip05VerificationURL ?? verifiedIdentifier.url {
          Link(destination: verificationURL) {
            Text(verifiedIdentifier.displayDomain)
              .font(.headline.weight(.semibold))
              .lineLimit(1)
          }
          .accessibilityLabel("Verified by \(verifiedIdentifier.displayIdentifier)")
        } else {
          Text(verifiedIdentifier.displayDomain)
            .font(.headline.weight(.semibold))
            .lineLimit(1)
        }

        Image(systemName: "checkmark.seal.fill")
          .font(.subheadline.weight(.semibold))
          .accessibilityLabel("Verified NIP-05")
      }
      .foregroundStyle(.tint)
    }
  }

  @ViewBuilder
  private var profileStatsRow: some View {
    let followingCount = contactList?.visibleFollowingCount ?? 0
    let followedByCount = contactList?.visibleFollowedByCount ?? 0

    HStack(spacing: 6) {
      Button {
        if followedByCount > 0 {
          navigation.push(.followers(publicKey: publicKey))
        }
      } label: {
        Text("\(followedByCount.compactFormatted) \(Self.followersLabel(for: followedByCount))")
      }
      .disabled(followedByCount == 0)

      Text("•")

      Button {
        navigation.push(.following(publicKey: publicKey))
      } label: {
        if followingCount > 0 || contactList?.followingEventID != nil {
          Text("\(followingCount.compactFormatted) following")
        } else {
          Text("Following")
        }
      }
    }
    .buttonStyle(.plain)
    .font(.subheadline.weight(.semibold))
    .foregroundStyle(.secondary)
  }

  private static func followersLabel(for count: Int) -> String {
    count == 1 ? "follower" : "followers"
  }

  private func updatePrincipalOpacity(offset: CGFloat) {
    let maxOpacity: Double = 1.0
    let minOpacity: Double = 0.0

    let opacity: Double
    if offset >= 0 && offset <= 100 {
      opacity = minOpacity
    } else if offset < -100 {
      opacity = maxOpacity
    } else {
      let progress = Double((offset + 100) / 100)
      opacity = maxOpacity - progress * (maxOpacity - minOpacity)
    }
    guard principalOpacity != opacity else { return }
    principalOpacity = opacity
  }

  @MainActor
  private func verifyDisplayedProfileNIP05IfNeeded() async {
    let identifier = userProfile.nip05.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !identifier.isEmpty, NIP05.parse(identifier) != nil else { return }

    await nostrData.verifyNIP05IfNeeded(forPublicKey: publicKey, identifier: identifier)
  }

  @MainActor
  private func refreshDisplayedProfileMetadata() {
    profileMetadataRequest?.cancel()

    let requestedPublicKey = publicKey.lowercased()
    let repository = NostrProfileSearchRepository(nostrData: nostrData)
    profileMetadataRequest = repository.search(
      mode: .publicKey(requestedPublicKey),
      limit: 1
    ) { profiles in
      let resolvedProfile = profiles.first { $0.publicKey == requestedPublicKey }
      Task { @MainActor in
        profileMetadataRequest = nil
        guard let resolvedProfile else { return }

        let identifier = resolvedProfile.nip05.trimmingCharacters(in: .whitespacesAndNewlines)
        guard NIP05.parse(identifier) != nil else { return }
        await nostrData.verifyNIP05IfNeeded(
          forPublicKey: requestedPublicKey,
          identifier: identifier
        )
      }
    }
  }

  @ViewBuilder
  private var messageButton: some View {
    if keyManager.selectedPrivateKeyHex == nil {
      Button {
        showKeyGenerator = true
      } label: {
        profileActionLabel("Message")
      }
      .buttonStyle(ProfileActionButtonStyle(kind: .secondary))
    } else {
      Button {
        navigation.push(.chat(publicKey: publicKey))
      } label: {
        profileActionLabel("Message")
      }
      .buttonStyle(ProfileActionButtonStyle(kind: .secondary))
    }
  }

  @ViewBuilder
  private var profileActionSection: some View {
    HStack(spacing: 12) {
      if isCurrentUserProfile {
        Button {
          navigation.push(.editProfile(publicKey: publicKey))
        } label: {
          profileActionLabel("Edit Profile")
        }
        .buttonStyle(ProfileActionButtonStyle(kind: .primary))
        .frame(maxWidth: .infinity)

        ShareLink(item: profileShareText) {
          profileActionLabel("Share Profile")
        }
        .buttonStyle(ProfileActionButtonStyle(kind: .secondary))
        .frame(maxWidth: .infinity)
      } else {
        Button(action: toggleFollow) {
          Group {
            if isPublishingFollow {
              ProgressView()
                .tint(isFollowing ? Color.primary : Color(uiColor: .systemBackground))
            } else {
              Text(followButtonTitle)
            }
          }
          .frame(maxWidth: .infinity, minHeight: ProfileActionButtonStyle.height)
        }
        .buttonStyle(ProfileActionButtonStyle(kind: isFollowing ? .secondary : .primary))
        .disabled(isPublishingFollow)
        .frame(maxWidth: .infinity)

        messageButton
          .frame(maxWidth: .infinity)
      }
    }
  }

  private func profileActionLabel(_ title: String) -> some View {
    Text(title)
      .font(.subheadline.weight(.semibold))
      .frame(maxWidth: .infinity, minHeight: ProfileActionButtonStyle.height)
  }

  private var followButtonTitle: String {
    if isFollowing { return "Following" }
    return isFollowedByViewedProfile ? "Follow Back" : "Follow"
  }

  private var profileShareText: String {
    let title = userProfile.name.isValidName() ? userProfile.name : "Nostr profile"
    return "\(title)\nnostr:\(profilePublicKeyBech32)"
  }

  private func copyProfilePublicKey() {
    UIPasteboard.general.string = profilePublicKeyBech32
    EfimerousManager.shared.showMessage("Copied")
  }

  private func copyProfilePublicKeyHex() {
    UIPasteboard.general.string = publicKey
    EfimerousManager.shared.showMessage("Copied")
  }

  private func blockProfile() {
    guard !isCurrentUserProfile else { return }
    guard contentSafety.block(publicKey) else { return }

    publishCurrentMuteList(mutation: .block(publicKey)) { result in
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

  private func unblockProfile() {
    guard contentSafety.unblock(publicKey) else { return }

    publishCurrentMuteList(mutation: .unblock(publicKey)) { result in
      switch result {
      case .completed(let acceptedRelayCount, _):
        EfimerousManager.shared.showMessage(
          acceptedRelayCount > 0 ? "Account unblocked" : "Unblocked on this device"
        )
      case .notAttempted, .couldNotCreateEvent, .remoteMuteListUnavailable:
        EfimerousManager.shared.showMessage("Unblocked on this device")
      }
    }
  }

  private func reportProfile(type: NIP56.ReportType) {
    guard !isCurrentUserProfile, !isPublishingModeration else { return }

    contentSafety.block(publicKey)
    isPublishingModeration = true

    publishCurrentMuteList(mutation: .block(publicKey)) { _ in }
    NostrModerationService().publishReport(
      target: .profile(publicKey: publicKey),
      type: type,
      privateKeyHex: keyManager.selectedPrivateKeyHex,
      relayURLs: activeRelayURLs
    ) { result in
      isPublishingModeration = false
      EfimerousManager.shared.showMessage(result.message(localAction: "Account blocked"))
    }
  }

  private func publishCurrentMuteList(
    mutation: MuteListMutation,
    completion: @escaping (ModerationPublicationResult) -> Void
  ) {
    NostrModerationService().reconcileAndPublishMuteList(
      mutation: mutation,
      localBlockedPublicKeys: contentSafety.blockedPublicKeys,
      privateKeyHex: keyManager.selectedPrivateKeyHex,
      nostrData: nostrData,
      relayURLs: activeRelayURLs,
      completion: completion
    )
  }

  private var activeRelayURLs: [URL] {
    nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:))
  }

  private func toggleFollow() {
    guard !isPublishingFollow else { return }

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex,
      let currentUserSigningPublicKey = currentUserSigningPublicKey
    else {
      showKeyGenerator = true
      return
    }

    guard currentUserSigningPublicKey != publicKey else { return }

    let shouldFollow = !isFollowing
    let relayUrls = activeRelayURLs
    guard !relayUrls.isEmpty else {
      EfimerousManager.shared.showMessage("Select at least one relay")
      return
    }

    isPublishingFollow = true
    Task { @MainActor in
      defer { isPublishingFollow = false }
      do {
        let result = try await NIP02FollowListCoordinator.shared.mutate(
          ownerPublicKey: currentUserSigningPublicKey,
          targetPublicKey: publicKey,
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

/// Everything the profile header shows. The header lives in a collection view
/// cell, which is reconfigured only when this value changes.
private struct ProfileHeaderState: Equatable {
  let username: String
  let avatarURL: URL?
  let bannerURL: URL?
  let bannerAlt: String
  let about: String
  let nip05: String
  let nip05VerificationStatus: String
  let nip05VerificationURL: String
  let followingCount: Int
  let followedByCount: Int
  let isFollowing: Bool
  let isFollowedByViewedProfile: Bool
  let isPublishingFollow: Bool
  let isCurrentUserProfile: Bool
  let canSign: Bool
  let selectedFeedFilter: ProfileFeedFilter
}

enum ProfileFeedFilter: String, CaseIterable, Identifiable {
  /// Everything the profile published, newest first: its real activity.
  case all
  case posts
  case replies
  case reposts
  case mentions

  var id: String { rawValue }

  var title: String {
    switch self {
    case .all: return "All"
    case .posts: return "Notes"
    case .replies: return "Replies"
    case .reposts: return "Reposts"
    case .mentions: return "Mentions"
    }
  }

  var emptyMessage: String {
    switch self {
    case .all: return "No activity"
    case .posts: return "No posts"
    case .replies: return "No replies"
    case .reposts: return "No reposts"
    case .mentions: return "No mentions"
    }
  }

  var loadedEmptyMessage: String {
    switch self {
    case .all: return "No activity in loaded history"
    case .posts: return "No posts in loaded history"
    case .replies: return "No replies in loaded history"
    case .reposts: return "No reposts in loaded history"
    case .mentions: return "No mentions in loaded history"
    }
  }

  var endMessage: String {
    switch self {
    case .all: return "No earlier activity"
    case .posts: return "No earlier posts"
    case .replies: return "No earlier replies"
    case .reposts: return "No earlier reposts"
    case .mentions: return "No earlier mentions"
    }
  }

  func matches(_ item: FeedItem) -> Bool {
    switch self {
    case .all:
      return true
    case .posts:
      return item.repost == nil && !item.isReply && !isMention(item)
    case .replies:
      return item.repost == nil && item.isReply
    case .reposts:
      return item.repost != nil
    case .mentions:
      return item.repost == nil && !item.isReply && isMention(item)
    }
  }

  private func isMention(_ item: FeedItem) -> Bool {
    item.tags.contains {
      $0.id.lowercased() == "p" && $0.values.first?.isEmpty == false
    } || !NIP27.profileMentionPublicKeys(in: item.content).isEmpty
  }
}

private struct ProfileFeedFooterState: Equatable {
  let pageState: FeedOlderPageState
  let filter: ProfileFeedFilter
  let isEmpty: Bool
  /// Everything loaded, including items the selected tab hides. A load that
  /// only adds hidden items still changes the footer, which lets the feed ask
  /// for the next page instead of waiting on a row change that never comes.
  let loadedCount: Int
}

private struct ProfileFeedRow: Identifiable, Equatable {
  let item: FeedItem
  let supplement: FeedEventSupplement?

  var id: String { item.id }
}

private enum ProfileActionButtonKind {
  case primary
  case secondary
}

private struct ProfilePublishedRelaysView: View {
  @EnvironmentObject private var nostrData: NostrData
  @Environment(\.dismiss) private var dismiss

  let publicKey: String

  @State private var currentOutboxAd: PublishedRelayListEvent?
  @State private var currentInboxAd: PublishedRelayListEvent?
  @State private var isRefreshing = false
  @State private var didFinishDiscovery = false

  private var relayItems: [PublishedRelayDisplayItem] {
    PublishedRelayDisplayPolicy.items(
      outboxEvent: currentOutboxAd,
      inboxEvent: currentInboxAd
    )
  }

  var body: some View {
    Group {
      if relayItems.isEmpty {
        emptyContent
      } else {
        relayList
      }
    }
    .navigationTitle("Published Relays")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Done") {
          dismiss()
        }
      }

      ToolbarItem(placement: .primaryAction) {
        Button {
          Task { await refreshRelayList() }
        } label: {
          if isRefreshing {
            ProgressView()
          } else {
            Label("Refresh", systemImage: "arrow.clockwise")
          }
        }
        .disabled(isRefreshing)
      }
    }
    .task(id: publicKey) {
      loadStoredRelayList()
      await refreshRelayList()
    }
  }

  private var relayList: some View {
    Form {
      Section {
        ForEach(relayItems) { item in
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
              Text(item.url.absoluteString)
                .lineLimit(1)
              Text(roleSummary(for: item))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
              copy(item.url.absoluteString)
            } label: {
              Image(systemName: "doc.on.doc")
                .frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Copy \(item.url.absoluteString)")
          }
          .accessibilityElement(children: .contain)
        }
      } header: {
        Text("Relays")
      } footer: {
        Text("Read and Write come from the latest kind 10002 (NIP-65). DM Inbox comes from the latest kind 10050.")
      }

      Section {
        Button {
          copyAllRelays()
        } label: {
          Label("Copy All Relays", systemImage: "doc.on.doc")
        }
      }
    }
    .refreshable {
      await refreshRelayList()
    }
  }

  @ViewBuilder
  private var emptyContent: some View {
    if isRefreshing && !didFinishDiscovery {
      ProgressView("Looking for relays…")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if didFinishDiscovery {
      ContentUnavailableView {
        Label("No Relay List Found", systemImage: "dot.radiowaves.left.and.right")
      } description: {
        Text("a could not find a NIP-65 relay list for this profile.")
      } actions: {
        Button("Try Again") {
          Task { await refreshRelayList() }
        }
        .buttonStyle(.borderedProminent)
      }
    } else {
      ContentUnavailableView {
        Label("Couldn’t Load Relays", systemImage: "wifi.exclamationmark")
      } description: {
        Text("Check your connection and try again.")
      } actions: {
        Button("Try Again") {
          Task { await refreshRelayList() }
        }
        .buttonStyle(.borderedProminent)
      }
    }
  }

  private func roleSummary(for item: PublishedRelayDisplayItem) -> String {
    [
      item.isRead ? "Read" : nil,
      item.isWrite ? "Write" : nil,
      item.isDMInbox ? "DM Inbox" : nil,
    ]
    .compactMap { $0 }
    .joined(separator: " · ")
  }

  @MainActor
  private func loadStoredRelayList() {
    let events = PublishedRelayListStore.events(
      ownerPublicKey: publicKey,
      in: ModelContext(nostrData.modelContainer)
    )
    currentOutboxAd = PublishedRelayListPolicy.currentAd(
      in: events,
      kind: PublishedRelayListPolicy.outboxKind
    )
    currentInboxAd = PublishedRelayListPolicy.currentAd(
      in: events,
      kind: PublishedRelayListPolicy.inboxKind
    )
  }

  @MainActor
  private func refreshRelayList() async {
    guard !isRefreshing else { return }
    isRefreshing = true
    defer { isRefreshing = false }

    let discoveryRelayURLs = nostrData.nostrRelays.compactMap {
      PublishedRelayListPolicy.normalizedRelayURL($0.urlString)
    }
    let result = await PublishedRelayListCoordinator.shared.harvest(
      publicKey: publicKey,
      discoveryRelayURLs: discoveryRelayURLs,
      modelContainer: nostrData.modelContainer
    )
    loadStoredRelayList()
    didFinishDiscovery = result.didComplete
  }

  private func copyAllRelays() {
    copy(PublishedRelayDisplayPolicy.copyAllText(for: relayItems))
  }

  private func copy(_ value: String) {
    UIPasteboard.general.string = value
    EfimerousManager.shared.showMessage("Copied")
  }
}

private struct ProfileActionButtonStyle: ButtonStyle {
  static let height: CGFloat = 40

  let kind: ProfileActionButtonKind
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(foregroundColor)
      .background(backgroundShape(for: configuration))
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }

  @ViewBuilder
  private func backgroundShape(for configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    switch kind {
    case .primary:
      shape
        .fill(Color.primary)
    case .secondary:
      shape
        .fill(Color.clear)
        .overlay {
          shape.stroke(Color.secondary.opacity(colorScheme == .dark ? 0.38 : 0.3), lineWidth: 1)
        }
    }
  }

  private var foregroundColor: Color {
    switch kind {
    case .primary:
      return Color(uiColor: .systemBackground)
    case .secondary:
      return .primary
    }
  }
}

private struct ProfileEventSkeletonView: View {
  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Circle()
        .fill(SkeletonTone.strong)
        .frame(width: 44, height: 44)

      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Capsule()
            .fill(SkeletonTone.strong)
            .frame(width: 132, height: 14)

          Capsule()
            .fill(SkeletonTone.soft)
            .frame(width: 36, height: 12)

          Spacer()
        }

        Capsule()
          .fill(SkeletonTone.medium)
          .frame(maxWidth: .infinity, minHeight: 13, maxHeight: 13)

        Capsule()
          .fill(SkeletonTone.soft)
          .frame(maxWidth: 260, minHeight: 13, maxHeight: 13)
      }
    }
    .skeletonShimmer()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Loading")
    .padding(.vertical, 2)
  }
}

private struct ProfileEventSkeletonBatch: View {
  let count: Int

  var body: some View {
    ForEach(0..<count, id: \.self) { _ in
      ProfileEventSkeletonView()
        .padding(.horizontal)
      Divider()
        .frame(maxWidth: .infinity)
    }
  }
}

/// Full-width profile banner (kind-0 `banner`). The frame has a fixed height so
/// the header doesn't jump while the image loads or if it fails to load.
private struct ProfileBannerView: View {
  let url: URL
  let accessibilityDescription: String

  @ScaledMetric(relativeTo: .largeTitle) private var height: CGFloat = 150

  var body: some View {
    Rectangle()
      .fill(Color(.secondarySystemBackground))
      .frame(maxWidth: .infinity)
      .frame(height: min(height, 260))
      .overlay {
        KFImage(url)
          .setProcessor(DownsamplingImageProcessor(size: CGSize(width: 1_024, height: 768)))
          .resizable()
          .cancelOnDisappear(true)
          .fade(duration: 0.2)
          .scaledToFill()
      }
      .clipped()
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibilityDescription.isEmpty ? "Profile banner" : accessibilityDescription)
      .accessibilityAddTraits(.isImage)
      .accessibilityHidden(accessibilityDescription.isEmpty)
  }
}

// MARK: - Previews

#if DEBUG
  /// Hosts `ProfileDetailView` with the same environment `RootView` provides,
  /// so a real profile can be rendered in Xcode Previews against live relays.
  private struct ProfileDetailPreviewHost: View {
    let publicKey: String

    @StateObject private var navigation = AppNavigation()
    @StateObject private var coordinator = Coordinator()
    @StateObject private var keyManager = KeyManager()
    @StateObject private var contentSafety = ContentSafetyStore()
    @StateObject private var moderation = ModerationStore()
    @StateObject private var mediaPresenter = EventMediaPresenter()

    init(npubOrHex: String) {
      let publicKey = PublicKeyIdentity.publicKeyHex(from: npubOrHex) ?? npubOrHex
      self.publicKey = publicKey

      // Push the profile like the app does, so path-dependent UI (e.g. hiding
      // "Open Profile" in event menus) behaves the same as on device.
      let navigation = AppNavigation()
      navigation.path = [.profile(publicKey: publicKey)]
      _navigation = StateObject(wrappedValue: navigation)
    }

    var body: some View {
      NavigationStack(path: $navigation.path) {
        ProfilePrimaryView()
          .navigationDestination(for: AppNavigation.Route.self) { route in
            if case .profile(let publicKey) = route {
              ProfileDetailView(publicKey: publicKey)
            } else {
              ContentUnavailableView("Not available in preview", systemImage: "eye.slash")
            }
          }
      }
      .environmentObject(NostrData.shared)
      .environmentObject(navigation)
      .environmentObject(coordinator)
      .environmentObject(keyManager)
      .environmentObject(contentSafety)
      .environmentObject(moderation)
      .environmentObject(mediaPresenter)
      .modelContainer(NostrData.shared.modelContainer)
      // The preview sandbox has no saved relays; connect a recommended one so
      // the profile metadata and notes actually load.
      .task { NostrData.shared.setPreviewRelayEnabled(true) }
    }
  }

  #Preview("Profile – fiatjaf") {
    ProfileDetailPreviewHost(
      npubOrHex: "npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6"
    )
  }
#endif
