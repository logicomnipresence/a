// a

import Kingfisher
import SwiftData
import SwiftUI

enum HomeSessionLifecycle {
  static func canStart(
    viewIsVisible: Bool,
    navigationIsAtRoot: Bool,
    initialLoadIsAllowed: Bool
  ) -> Bool {
    viewIsVisible && navigationIsAtRoot && initialLoadIsAllowed
  }
}
// MARK: - Home View

struct HomeView: View {

  // MARK: - Properties

  private static let mediaPrefetchNoteLimit = 8
  private static let mediaPrefetchURLLimit = 4
  let accessState: AppAccessState
  var isLaunchComplete = true
  var canStartInitialLoad = true
  var onInitialContentReady: (() -> Void)? = nil
  var onMenuTap: (() -> Void)? = nil
  var onMessagesTap: (() -> Void)? = nil
  var onNotificationsTap: (() -> Void)? = nil
  var onRelaysTap: (() -> Void)? = nil
  var onWelcomeCompleted: (() -> Void)? = nil

  @State private var textNotesFilter: TextNotesFilter = .global
  @State private var viewIsVisible = false
  @State private var mediaPrefetcher: ImagePrefetcher?
  @State private var prefetchedMediaURLs: [URL] = []
  @StateObject private var feedController = HomeFeedController()
  @StateObject private var supplementStore = FeedEventSupplementStore()
  @StateObject private var toolbarState = ToolbarState()
  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject var nostrData: NostrData
  @EnvironmentObject var navigation: AppNavigation
  @EnvironmentObject var keyManager: KeyManager
  @EnvironmentObject var coordinator: Coordinator
  @EnvironmentObject var contentSafety: ContentSafetyStore
  @ObservedObject private var storedRelays = NostrData.shared.storedRelays
  @Environment(\.modelContext) private var modelContext
  @State private var guestWelcomeDetent: PresentationDetent = .medium
  @State private var isWelcomePresented = false
  @State private var welcomeFlowMode: WelcomeFlowMode?
  @State private var onboardingPreviewInterests = Set<String>()
  @State private var showKeyGenerator = false
  @State private var showVerseInterestsEditor = false
  @State private var didBootstrapRelays = false
  @State private var isToolbarCollapsed = false
  @StateObject private var pullRefresh = FeedPullRefresh()
  @State private var feedScrollState = FeedScrollState(offset: 0)
  @State private var scrollToTopRequestID = 0
  /// Puts the "New posts above" line near the top after each tap on the pill.
  @State private var newPostsAnchorRequest: FeedRowAnchorRequest?
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
  @State private var isLoadingNewPosts = false
  /// The active account's follow list is being fetched; an empty Crew then
  /// means "not known yet", not "follows nobody".
  @State private var isRefreshingFollowList = false
  @State private var followListRefreshToken = 0
  @StateObject private var eventPresenter = FeedEventPresenter()
  @EnvironmentObject private var mediaPresenter: EventMediaPresenter

  @Query var contactLists: [RContactList]
  @Query var verseWatchers: [VerseWatcher]

  /// Text Notes Filter
  enum TextNotesFilter: String {
    case global = "Global"
    case verse = "My Verse"
    case crew = "Crew"

    var systemImage: String {
      switch self {
      case .global: return "globe.americas"
      case .verse: return "sparkles"
      case .crew: return "person.3"
      }
    }
  }

  var textNotes: [FeedItem] {
    feedController.visibleItems.filter { item in
      !contentSafety.shouldHide(
        eventID: item.eventId,
        authorPublicKey: item.pubkey,
        actorPublicKey: item.repost?.publicKey
      )
    }
  }

  private var warmTextNotes: [FeedItem] {
    Array(textNotes.prefix(Self.mediaPrefetchNoteLimit))
  }

  private var relayInterestSuggestions: [String] {
    var counts: [String: Int] = [:]

    for item in feedController.visibleItems.prefix(24) {
      for rawHashtag in item.hashtags {
        let hashtag = rawHashtag
          .trimmingCharacters(in: .whitespacesAndNewlines)
          .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
          .lowercased()
        guard hashtag.count >= 2, hashtag.count <= 32 else { continue }
        counts[hashtag, default: 0] += 1
      }
    }

    return counts
      .sorted { lhs, rhs in
        lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
      }
      .prefix(8)
      .map(\.key)
  }

  private var visibleItemIDs: [String] {
    textNotes.map(\.id)
  }

  private var shouldShowWelcome: Bool {
    welcomeFlowMode != nil
  }

  private var welcomeCanPresent: Bool {
    isLaunchComplete
      && navigation.isAtRoot
      && shouldShowWelcome
      && welcomePreviewIsReady
  }

  private var welcomePreviewIsReady: Bool {
    !textNotes.isEmpty
      || (!feedController.isLoadingOlder && feedController.hasReachedOlderEnd)
  }

  private var initialContentIsReady: Bool {
    !feedController.visibleItems.isEmpty
      || (!feedController.isLoadingOlder && feedController.hasReachedOlderEnd)
  }

  private var canSignEvents: Bool {
    keyManager.selectedPrivateKeyHex != nil
  }

  private var allowsPrimaryChrome: Bool {
    accessState.allowsPrimaryChrome
  }

  private var isPreviewMode: Bool {
    accessState.requiresSetup
  }

  private var currentUserPublicKey: String? {
    keyManager.selectedPublicKeyHex
  }

  private var verseOwnerPublicKey: String? {
    currentUserPublicKey ?? PublicKeyIdentity.publicKeyHex(from: keyManager.pendingPublicKey)
  }

  private var currentUserContactList: RContactList? {
    guard let currentUserPublicKey else { return nil }
    return contactLists.first { $0.publicKey == currentUserPublicKey }
  }

  private var crewPublicKeys: Set<String> {
    Set(currentUserContactList?.effectiveFollowingPublicKeys ?? [])
  }

  private var currentVerseWatchers: [VerseWatcher] {
    guard let verseOwnerPublicKey else { return [] }
    return verseWatchers.filter {
      $0.ownerPublicKey == verseOwnerPublicKey && $0.isEnabled
    }
  }

  private var currentFeedScope: FeedScope {
    if isPreviewMode, welcomeFlowMode?.showsInterestStep == true {
      return OnboardingFeedPreview.scope(for: onboardingPreviewInterests)
    }

    switch textNotesFilter {
    case .global:
      return .global
    case .verse:
      return compiledVerseScope
    case .crew:
      return .crew(pubkeys: crewPublicKeys)
    }
  }

  private var compiledVerseScope: FeedScope {
    let authors = Set(currentVerseWatchers.flatMap(\.publicKeys))
    let hashtags = Set(currentVerseWatchers.flatMap(\.hashtags))
    return .verse(authors: authors, hashtags: hashtags)
  }

  private var hasActiveVerseFilters: Bool {
    currentVerseWatchers.contains {
      !$0.publicKeys.isEmpty || !$0.hashtags.isEmpty
    }
  }

  private var hasSavedRelays: Bool {
    !storedRelays.relayItems.isEmpty
  }

  private var hasActiveRelays: Bool {
    !storedRelays.activeRelayAddresses.isEmpty
  }

  private var shouldShowRelayResolutionState: Bool {
    !shouldShowWelcome
      && storedRelays.isResolvingActiveOwner
      && !hasActiveRelays
  }

  private var shouldShowRelayEmptyState: Bool {
    !shouldShowWelcome
      && !storedRelays.isResolvingActiveOwner
      && !hasActiveRelays
  }

  private var shouldShowFeedEmptyState: Bool {
    !shouldShowRelayResolutionState
      && !shouldShowRelayEmptyState
      && !shouldShowWelcome
      && textNotes.isEmpty
      && !feedController.isLoadingOlder
      && feedController.hasReachedOlderEnd
  }

  var body: some View {
    homeContent
      .onChange(of: coordinator.hideGeneralContentWarnings) { _, _ in
        prefetchWarmMedia()
      }
  }

  private var homeContent: some View {
    homeStateDrivenContent
      // MARK: - Title

      .navigationTitle(allowsPrimaryChrome ? textNotesFilter.rawValue : "")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar(allowsPrimaryChrome ? .visible : .hidden, for: .navigationBar)
      .toolbarVisibility(allowsPrimaryChrome ? .visible : .hidden, for: .navigationBar)
      .toolbarBackground(.visible, for: .navigationBar)
      .toolbarTitleMenu {
        if allowsPrimaryChrome {
          Picker("Feed", selection: $textNotesFilter) {
            feedFilterLabel(.global)
              .tag(TextNotesFilter.global)
            feedFilterLabel(.crew)
              .tag(TextNotesFilter.crew)
            feedFilterLabel(.verse)
              .tag(TextNotesFilter.verse)
          }
          .pickerStyle(.inline)

          Divider()

          Button {
            openVerseInterestsEditor()
          } label: {
            Label("Edit My Verse", systemImage: "slider.horizontal.3")
          }
        }
      }
      .toolbar {
        if allowsPrimaryChrome {
          ToolbarItem(placement: .navigationBarTrailing) {
            Button(action: openSearch) {
              Image(systemName: "safari.fill")
            }
            .accessibilityLabel("Search")
          }

          ToolbarItem(placement: .navigationBarTrailing) {
            Button(action: openNotifications) {
              Image(systemName: "heart.fill")
            }
            .accessibilityLabel("Activity")
          }
        }
      }
  }

  private var homeStack: some View {
    ZStack(alignment: .bottom) {
      refreshableFeed
      floatingToolbar
    }
  }

  private var refreshableFeed: some View {
    FeedRefreshContainer(pullRefresh: pullRefresh) {
      feedContent
        .onDisappear(perform: handleFeedDisappear)
        .onAppear(perform: handleFeedAppear)
        .onChange(of: canStartInitialLoad) { _, canStart in
          guard canStart else { return }
          startHomeSessionIfReady()
        }
        .onChange(of: scenePhase) { _, newPhase in
          handleScenePhaseChange(newPhase)
        }
        .accessibilityAction(named: "Refresh Feed", requestPullRefresh)
        .onChange(of: scrollToTopRequestID) { _, _ in
          expandToolbar()
        }
    }
  }

  @ViewBuilder
  private var floatingToolbar: some View {
    // MARK: - Floating Toolbar

    if allowsPrimaryChrome {
      floatingToolbarView(
        toolbarState: toolbarState,
        canInteract: canSignEvents,
        onInteractionRequiresKey: requestKeySetup,
        onMenuTap: openMenu,
        onProfileTap: openCurrentProfile,
        onMessagesTap: openMessages,
        isCollapsed: isToolbarCollapsed
      )
      .padding(.horizontal)
      .padding(.bottom, 8)
    }
  }

  private var homePresentationContent: some View {
    homeStack
      .feedEventPresentations(eventPresenter)
      .sheet(
        isPresented: $isWelcomePresented
      ) {
        if let welcomeFlowMode {
          WelcomeView(
            mode: welcomeFlowMode,
            relayInterestSuggestions: relayInterestSuggestions,
            onConfirmRelays: confirmWelcomeRelays,
            onInterestsChange: updateOnboardingPreviewInterests,
            onStart: completeWelcome,
            onFinish: completeWelcomeNavigation
          )
          .id(welcomeFlowMode)
          .presentationDetents(
            [.medium, .large],
            selection: $guestWelcomeDetent
          )
          .presentationContentInteraction(.scrolls)
          .presentationDragIndicator(.visible)
          .presentationBackground {
            WelcomeSheetSurface()
          }
          .presentationBackgroundInteraction(.enabled(upThrough: .medium))
          .interactiveDismissDisabled()
        }
      }
      .sheet(isPresented: $showKeyGenerator) {
        NavigationStack {
          KeyGen(initialMode: .generate)
            .environmentObject(keyManager)
        }
      }
      .sheet(isPresented: $showVerseInterestsEditor) {
        if let currentUserPublicKey {
          VerseWatchersEditor(
            ownerPublicKey: currentUserPublicKey,
            onChange: {
              applyFeedScope()
            }
          )
        }
      }
  }

  private var homeAccountStateContent: some View {
    homePresentationContent
      .onChange(of: accessState) { _, _ in
        let isFinishingFullWelcome =
          !accessState.requiresSetup
          && welcomeFlowMode?.showsInterestStep == true
          && isWelcomePresented
        if !isFinishingFullWelcome {
          syncWelcomeFlow()
        }
        syncPreviewRelay()
        if !accessState.requiresSetup {
          showKeyGenerator = false
        }
      }
      .onChange(of: isWelcomePresented) { _, isPresented in
        guard !isPresented, !accessState.requiresSetup else { return }
        welcomeFlowMode = nil
        onboardingPreviewInterests.removeAll()
      }
      .onChange(of: navigation.path) { _, path in
        syncFeedViewportActivity()
        if path.isEmpty {
          startHomeSessionIfReady()
          presentWelcomeWhenReady()
        } else {
          isWelcomePresented = false
        }
      }
      .onChange(of: welcomeCanPresent) { _, canPresent in
        if canPresent {
          isWelcomePresented = true
        }
      }
      .onChange(of: keyManager.selectedKey) { _, _ in
        storedRelays.activate(ownerPublicKey: currentUserPublicKey)
        supplementStore.updateSelectionPublicKey(currentUserPublicKey)
        // Names requested from the previous account's relays may never
        // arrive; ask again from this account's.
        supplementStore.resetProfileRequests()
        restorePersistedFeedFilter()
        applyFeedScope(resettingForIdentityChange: true)
        refreshCurrentUserFollowList(bypassCooldown: true)
      }
      .onChange(of: storedRelays.activeRelayAddresses) { oldRelays, newRelays in
        guard oldRelays != newRelays else { return }
        feedController.reset()
        syncPreviewRelay()
        // A fetch made before these relays existed found nothing to ask.
        supplementStore.resetProfileRequests()
        refreshCurrentUserFollowList(bypassCooldown: true)
      }
      .onChange(of: storedRelays.isResolvingActiveOwner) { _, isResolving in
        guard !isResolving else { return }
        refreshCurrentUserFollowList(bypassCooldown: true)
      }
  }

  private var homeStateDrivenContent: some View {
    homeAccountStateContent
      .onChange(of: textNotesFilter) { _, newValue in
        persistFeedFilter(newValue)
        applyFeedScope()
      }
      .onChange(of: currentFeedScope) { _, _ in
        applyFeedScope()
      }
      .onChange(of: coordinator.attachmentLoadingMode) { _, _ in
        prefetchWarmMedia()
      }
      .onChange(of: visibleItemIDs) { _, _ in
        refreshVisibleSupplements()
        prefetchWarmMedia()
      }
      .onChange(of: initialContentIsReady) { _, isReady in
        guard isReady else { return }
        onInitialContentReady?()
      }
      .onChange(of: currentUserPublicKey) { _, newValue in
        supplementStore.updateSelectionPublicKey(newValue)
      }
      .onChange(of: feedController.liveCollectionState) { _, state in
        if case .inactive(needsRebase: true) = state {
          stopMediaPrefetch()
        }
      }

      .overlay(alignment: .top) {
        Group {
          if isNewPostsCounterVisible {
            NewPostsCounterButton(
              count: feedController.pendingNewerCount,
              action: { loadNewPostsFromCounter() },
              loadAllAction: { loadNewPostsFromCounter(all: true) }
            )
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
          }
        }
        .animation(
          .spring(response: 0.24, dampingFraction: 0.86),
          value: isNewPostsCounterVisible
        )
      }
  }

  private func handleFeedDisappear() {
    viewIsVisible = false
    syncFeedViewportActivity()
    mediaPrefetcher?.stop()
    mediaPrefetcher = nil
    prefetchedMediaURLs.removeAll()
    nostrData.setPreviewRelayEnabled(false)
    pullRefresh.reset()
  }

  private func handleFeedAppear() {
    viewIsVisible = true
    syncFeedViewportActivity()
    startHomeSessionIfReady()
  }

  private func handleScenePhaseChange(_ newPhase: ScenePhase) {
    logLifecycle(
      "scene=\(newPhase) visible=\(viewIsVisible) atRoot=\(navigation.isAtRoot)"
    )
    syncFeedViewportActivity(for: newPhase)
    guard viewIsVisible, navigation.isAtRoot else { return }

    switch newPhase {
    case .active:
      syncPreviewRelay()
      let needsLatestRebase = feedController.setActive(true)
      if needsLatestRebase {
        Task {
          await returnToLatest()
        }
      }
    case .inactive, .background:
      feedController.setActive(false)
      stopMediaPrefetch()
    @unknown default:
      break
    }
  }

  private func feedFilterLabel(_ filter: TextNotesFilter) -> some View {
    Label(filter.rawValue, systemImage: filter.systemImage)
  }

  @ViewBuilder
  private var relayEmptyState: some View {
    ContentUnavailableView {
      Label(
        hasSavedRelays ? "No Active Relays" : "No Relays",
        systemImage: "antenna.radiowaves.left.and.right"
      )
    } description: {
      Text(
        hasSavedRelays
          ? "Turn on at least one relay to load posts."
          : "Add a relay to start loading posts."
      )
    } actions: {
      Button(hasSavedRelays ? "Manage Relays" : "Choose a Relay") {
        if accessState.requiresSetup && !hasSavedRelays {
          presentWelcome(expand: true)
        } else {
          onRelaysTap?()
        }
      }
      .buttonStyle(.borderedProminent)
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 96)
  }

  private var relayResolutionState: some View {
    ContentUnavailableView {
      Label("Finding Your Relays", systemImage: "antenna.radiowaves.left.and.right")
    } description: {
      Text("Checking your published relay list for this account.")
    } actions: {
      ProgressView()
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 96)
  }

  @ViewBuilder
  private var feedEmptyState: some View {
    ContentUnavailableView {
      Label(feedEmptyStateTitle, systemImage: feedEmptyStateSystemImage)
    } description: {
      Text(feedEmptyStateDescription)
    } actions: {
      switch textNotesFilter {
      case .verse where !hasActiveVerseFilters:
        Button("Edit My Verse", systemImage: "slider.horizontal.3", action: openVerseInterestsEditor)
          .buttonStyle(.borderedProminent)
      case .crew:
        Button("Search", systemImage: "magnifyingglass", action: openSearch)
          .buttonStyle(.borderedProminent)
      default:
        EmptyView()
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 96)
  }

  private var feedEmptyStateTitle: String {
    switch textNotesFilter {
    case .global:
      return "No Posts Yet"
    case .verse:
      return hasActiveVerseFilters ? "No My Verse Posts" : "No Active Watchers"
    case .crew:
      return "No Crew Posts"
    }
  }

  private var feedEmptyStateDescription: String {
    switch textNotesFilter {
    case .global:
      return "No recent posts were returned by your active relays."
    case .verse:
      return hasActiveVerseFilters
        ? "No recent posts match your active watchers."
        : "Add a watcher to build your My Verse feed."
    case .crew:
      return "Follow people to build your Crew feed."
    }
  }

  private var feedEmptyStateSystemImage: String {
    switch textNotesFilter {
    case .global:
      return "message"
    case .verse:
      return "sparkles"
    case .crew:
      return "person.3"
    }
  }

  private func requestKeySetup() {
    if accessState.requiresSetup {
      presentWelcome(expand: true)
      return
    }

    showKeyGenerator = true
  }

  private func confirmWelcomeRelays(_ roles: LocalRelayRoles) async -> Bool {
    let ownerPublicKey = keyManager.publicKeyHex(for: keyManager.selectedKey)
    guard nostrData.storedRelays.replaceActiveConfiguration(
      ownerPublicKey: ownerPublicKey,
      roles: roles
    ) else {
      return false
    }

    nostrData.bootstrapConfiguredRelays()
    didBootstrapRelays = true
    feedController.reset()

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex,
      let ownerPublicKey
    else {
      return true
    }

    do {
      try await PublishedRelayListCoordinator.shared.publishAdvertisedLists(
        privateKeyHex: privateKeyHex,
        publicKey: ownerPublicKey,
        roles: roles,
        modelContainer: nostrData.modelContainer,
        messagingService: MessagingService(),
        includeOutbox: true,
        includeInbox: true
      )
      return true
    } catch {
      return false
    }
  }

  private func completeWelcome(key: String, interests: Set<String>) -> Bool {
    guard let normalizedKey = keyManager.normalizedKey(key),
      let ownerPublicKey = keyManager.publicKeyHex(for: normalizedKey)
    else {
      return false
    }

    let didSelectKey: Bool
    if keyManager.storedKeys.contains(normalizedKey) {
      keyManager.selectKey(normalizedKey)
      didSelectKey = keyManager.selectedKey == normalizedKey
    } else {
      didSelectKey = keyManager.saveKey(normalizedKey)
    }

    guard didSelectKey else { return false }

    if keyManager.normalizedKey(keyManager.pendingKeypair.privkey_bech32 ?? "") == normalizedKey {
      keyManager.regeneratePendingKeypair()
    }
    saveWelcomeInterests(interests, ownerPublicKey: ownerPublicKey)
    onboardingPreviewInterests.removeAll()
    return true
  }

  private func completeWelcomeNavigation() {
    onWelcomeCompleted?()
  }

  private func updateOnboardingPreviewInterests(_ interests: Set<String>) {
    onboardingPreviewInterests = interests
  }

  private func saveWelcomeInterests(
    _ interests: Set<String>,
    ownerPublicKey: String
  ) {
    let normalizedInterests = Set(
      interests.compactMap { interest -> String? in
        let normalized = interest
          .trimmingCharacters(
            in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)
          )
          .lowercased()
        return normalized.isEmpty ? nil : normalized
      }
    ).sorted()
    guard !normalizedInterests.isEmpty else {
      HomeFeedFilterPreferences.setFilter(.global, for: ownerPublicKey)
      textNotesFilter = .global
      return
    }

    let watcherID = VerseWatcher.defaultID(forPublicKey: ownerPublicKey)
    let existingWatcher = verseWatchers.first { $0.id == watcherID }
    let watcher = existingWatcher ?? VerseWatcher(
      id: watcherID,
      ownerPublicKey: ownerPublicKey,
      title: "My Interests"
    )

    watcher.title = "My Interests"
    watcher.termsText = normalizedInterests.map { "#\($0)" }.joined(separator: " ")
    watcher.isEnabled = true
    watcher.updatedAt = Date()

    if existingWatcher == nil {
      modelContext.insert(watcher)
    }

    do {
      try modelContext.save()
      HomeFeedFilterPreferences.setFilter(.verse, for: ownerPublicKey)
      textNotesFilter = .verse
    } catch {
      EfimerousManager.shared.showMessage("Could not save interests")
    }
  }

  private func returnToLatest() async {
    guard viewIsVisible, navigation.isAtRoot else {
      logLifecycle(
        "refresh-to-latest ignored visible=\(viewIsVisible) atRoot=\(navigation.isAtRoot)"
      )
      return
    }

    guard await feedController.refreshToLatest() > 0 else { return }

    prefetchWarmMedia()
    guard viewIsVisible, navigation.isAtRoot else {
      logLifecycle(
        "refresh completed without presentation visible=\(viewIsVisible) atRoot=\(navigation.isAtRoot)"
      )
      return
    }

    expandToolbar()
    scrollToTopRequestID += 1
  }

  private func logLifecycle(_ message: @autoclosure () -> String) {
    #if DEBUG
      print("[HomeLifecycle] \(message())")
    #endif
  }

  private func syncFeedViewportActivity(for phase: ScenePhase? = nil) {
    let resolvedPhase = phase ?? scenePhase
    feedController.setViewportActive(
      viewIsVisible && navigation.isAtRoot && resolvedPhase == .active
    )
  }

  private func openMessages() {
    guard allowsPrimaryChrome else {
      presentWelcome(expand: true)
      return
    }

    guard canSignEvents else {
      requestKeySetup()
      return
    }

    onMessagesTap?()
  }

  private func updateToolbarCollapseState(from previousState: FeedScrollState, to scrollState: FeedScrollState) {
    guard viewIsVisible, !shouldShowWelcome else {
      expandToolbar()
      return
    }

    guard scrollState.isBeyondToolbarCollapseOffset else {
      expandToolbar()
      return
    }

    if scrollState.scrollOffsetBucket < previousState.scrollOffsetBucket {
      expandToolbar()
    } else if scrollState.scrollOffsetBucket > previousState.scrollOffsetBucket {
      setToolbarCollapsed(true)
    }
  }

  private func updateFeedScroll(offset: CGFloat) {
    let scrollState = FeedScrollState(offset: offset)
    guard scrollState != feedScrollState else { return }

    let previousState = feedScrollState
    feedScrollState = scrollState
    feedController.recordScrollOffset(
      points: scrollState.scrollOffsetBucket * Int(FeedScrollState.scrollDirectionBucketSize)
    )
    updateToolbarCollapseState(from: previousState, to: scrollState)
  }

  private var isNewPostsCounterVisible: Bool {
    feedController.pendingNewerCount > 0
      && !isLoadingNewPosts
      && allowsPrimaryChrome
      && pullRefresh.progress == 0
      && !pullRefresh.isRefreshing
  }

  private func loadNewPostsFromCounter(all: Bool = false) {
    guard !isLoadingNewPosts, !pullRefresh.isRefreshing else { return }

    // The counted posts are usually already saved; show the next batch (or
    // all of them) now.
    if viewIsVisible, navigation.isAtRoot, feedController.revealCollectedNewer(all: all) > 0 {
      prefetchWarmMedia()
      expandToolbar()
      scrollToNewPostsBoundary()
      return
    }

    isLoadingNewPosts = true
    scrollToTopRequestID += 1
    pullRefresh.refresh(revealingHeader: true) {
      await returnToLatest()
      isLoadingNewPosts = false
    }
  }

  /// Places the "New posts above" line near the top of the feed: the posts
  /// just added are above it, the ones already seen right below. The line
  /// stays clear of the pill while more posts wait.
  private func scrollToNewPostsBoundary() {
    let rows = textNotes
    guard let boundaryID = feedController.newPostsBoundaryID,
      let index = rows.firstIndex(where: { $0.id == boundaryID }),
      rows.indices.contains(index + 1)
    else {
      scrollToTopRequestID += 1
      return
    }
    newPostsAnchorRequest = FeedRowAnchorRequest(
      rowID: rows[index + 1].id,
      offsetFromTop: feedController.pendingNewerCount > 0 ? 104 : 60,
      token: (newPostsAnchorRequest?.token ?? 0) + 1,
      animated: !accessibilityReduceMotion
    )
  }

  private func finishPullGesture() {
    if pullRefresh.dragEnded() {
      requestPullRefresh()
    }
  }

  private func requestPullRefresh() {
    guard viewIsVisible,
      navigation.isAtRoot,
      !shouldShowWelcome
    else {
      return
    }

    pullRefresh.refresh {
      await returnToLatest()
    }
  }

  private func expandToolbar() {
    setToolbarCollapsed(false)
  }

  private func setToolbarCollapsed(_ isCollapsed: Bool) {
    guard isToolbarCollapsed != isCollapsed else { return }
    isToolbarCollapsed = isCollapsed
  }

  private func requestOlderFeedPage(reason: String, userInitiated: Bool = false) {
    guard viewIsVisible,
      navigation.isAtRoot,
      !shouldShowRelayEmptyState,
      !shouldShowFeedEmptyState,
      feedController.canLoadOlder
    else {
      return
    }

    guard !feedController.isLoadingOlder else { return }

    feedController.loadOlder(trigger: reason, userInitiated: userInitiated)
  }

  private func openMenu() {
    guard allowsPrimaryChrome else {
      presentWelcome(expand: true)
      return
    }

    onMenuTap?()
  }

  private func openSearch() {
    guard allowsPrimaryChrome else {
      presentWelcome(expand: true)
      return
    }

    navigation.popToRoot(reason: "home-search")
    navigation.push(.search)
  }

  private func openNotifications() {
    guard allowsPrimaryChrome else {
      presentWelcome(expand: true)
      return
    }

    guard currentUserPublicKey != nil else {
      requestKeySetup()
      return
    }

    onNotificationsTap?()
  }

  private func openCurrentProfile() {
    guard allowsPrimaryChrome else {
      presentWelcome(expand: true)
      return
    }

    guard let currentUserPublicKey else {
      requestKeySetup()
      return
    }

    navigation.popToRoot(reason: "home-current-profile")
    navigation.push(.profile(publicKey: currentUserPublicKey))
  }

  private func openVerseInterestsEditor() {
    guard allowsPrimaryChrome else {
      presentWelcome(expand: true)
      return
    }

    guard currentUserPublicKey != nil else {
      requestKeySetup()
      return
    }

    showVerseInterestsEditor = true
  }

  private func fetchCurrentUserFollowList() {
    refreshCurrentUserFollowList(bypassCooldown: false)
  }

  /// Fetches the active account's follow list; Crew follows it through
  /// `contactLists` once it is stored.
  private func refreshCurrentUserFollowList(bypassCooldown: Bool) {
    guard let currentUserPublicKey else {
      isRefreshingFollowList = false
      return
    }
    followListRefreshToken += 1
    let token = followListRefreshToken
    isRefreshingFollowList = true
    nostrData.fetchContactList(forPublicKey: currentUserPublicKey, bypassCooldown: bypassCooldown) {
      // A newer refresh (another switch) owns the flag now.
      guard token == followListRefreshToken else { return }
      isRefreshingFollowList = false
    }
  }

  private var feedContent: some View {
    let placeholder = feedPlaceholder
    return FeedCollectionView(
      header: placeholder,
      rows: feedRows,
      footer: placeholder == nil ? feedController.olderPageState : .hidden,
      scrollToTopRequest: scrollToTopRequestID,
      anchorRequest: newPostsAnchorRequest,
      rowSpacing: 20,
      contentInsets: NSDirectionalEdgeInsets(top: 16, leading: 0, bottom: 112, trailing: 0),
      headerContent: { placeholder in
        feedPlaceholderView(placeholder)
          .feedCellEnvironment(cellEnvironment)
      },
      rowContent: feedCell,
      footerContent: { state in
        olderFeedLoader(state)
          .padding(.horizontal)
      },
      onNearEnd: {
        requestOlderFeedPage(reason: "near-end")
      },
      onScrollOffsetChange: updateFeedScroll,
      onPull: pullRefresh.updatePull,
      onDragEnded: finishPullGesture
    )
    .ignoresSafeArea(.container, edges: .vertical)
  }

  private var feedPlaceholder: HomeFeedPlaceholder? {
    if shouldShowRelayResolutionState {
      return .resolvingRelays
    }
    if shouldShowRelayEmptyState {
      return .noRelays(hasSavedRelays: hasSavedRelays)
    }
    guard textNotes.isEmpty else { return nil }
    if feedController.isLoadingNewer || feedController.isLoadingOlder {
      return .skeleton(count: feedController.isLoadingNewer ? 10 : 3)
    }
    // The follow list isn't known yet; empty doesn't mean "follows nobody".
    if textNotesFilter == .crew, crewPublicKeys.isEmpty, isRefreshingFollowList {
      return .skeleton(count: 3)
    }
    if shouldShowFeedEmptyState {
      return .noPosts(filter: textNotesFilter, hasActiveVerseFilters: hasActiveVerseFilters)
    }
    return nil
  }

  @ViewBuilder
  private func feedPlaceholderView(_ placeholder: HomeFeedPlaceholder) -> some View {
    VStack(alignment: .leading, spacing: 20) {
      switch placeholder {
      case .resolvingRelays:
        relayResolutionState
      case .skeleton(let count):
        FeedSkeletonBatch(count: count)
      case .noRelays:
        relayEmptyState
          .padding(.horizontal)
      case .noPosts:
        feedEmptyState
          .padding(.horizontal)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var feedRows: [HomeFeedRow] {
    guard !shouldShowRelayResolutionState, !shouldShowRelayEmptyState else { return [] }
    return textNotes.map { item in
      HomeFeedRow(
        item: item,
        supplement: supplementStore.supplement(for: item),
        isPreviewMode: isPreviewMode,
        endsNewPosts: item.id == feedController.newPostsBoundaryID
          && item.id != textNotes.last?.id
      )
    }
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

  private func feedCell(_ row: HomeFeedRow) -> some View {
    VStack(spacing: 20) {
      feedEventRow(row)
        .padding(.horizontal)
      if row.endsNewPosts {
        NewPostsBoundary()
      } else {
        Divider()
      }
    }
    .feedCellEnvironment(cellEnvironment)
  }

  @ViewBuilder
  private func olderFeedLoader(_ state: FeedOlderPageState) -> some View {
    switch state {
    case .available, .loading:
      FeedOlderFooterLoader(isLoading: state == .loading)
    case .paused:
      OlderSearchPausedFooter {
        requestOlderFeedPage(reason: "search-earlier", userInitiated: true)
      }
    case .reachedEnd:
      Text("No earlier posts")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    case .hidden:
      EmptyView()
    }
  }

  @ViewBuilder
  private func feedEventRow(_ row: HomeFeedRow) -> some View {
    FeedEventView(
      feedItem: row.item,
      supplement: row.supplement,
      allowsFollow: textNotesFilter == .global || textNotesFilter == .verse,
      isFollowedByViewer: crewPublicKeys.contains(row.item.pubkey),
      onInteractionRequiresKey: requestKeySetup
    )
    .equatable()
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay {
      if row.isPreviewMode {
        Rectangle()
          .fill(Color.clear)
          .contentShape(Rectangle())
          .onTapGesture {
            presentWelcome(expand: true)
          }
          .accessibilityLabel("Finish setup to open this post")
      }
    }
  }

  private func presentWelcome(expand: Bool) {
    if welcomeFlowMode == nil {
      syncWelcomeFlow()
    }

    isWelcomePresented = welcomeFlowMode != nil
    if expand {
      guestWelcomeDetent = .large
    }
  }

  private func syncWelcomeFlow() {
    guard accessState.requiresSetup else {
      isWelcomePresented = false
      welcomeFlowMode = nil
      onboardingPreviewInterests.removeAll()
      return
    }

    guestWelcomeDetent = .medium

    let nextFlowMode: WelcomeFlowMode?
    switch (accessState.needsRelay, accessState.needsIdentity) {
    case (true, true):
      nextFlowMode = .full
    case (true, false):
      nextFlowMode = .relayOnly
    case (false, true):
      nextFlowMode = .identityOnly
    case (false, false):
      nextFlowMode = nil
    }

    welcomeFlowMode = nextFlowMode

    presentWelcomeWhenReady()
  }

  private func presentWelcomeWhenReady() {
    guard welcomeCanPresent else { return }
    isWelcomePresented = true
  }

  private func syncPreviewRelay() {
    nostrData.setPreviewRelayEnabled(accessState.requiresSetup && !hasActiveRelays)
  }

  /// - Parameter resettingForIdentityChange: The active account changed;
  ///   the feed resets even when the scope reads the same.
  private func applyFeedScope(resettingForIdentityChange: Bool = false) {
    let scope = currentFeedScope
    nostrData.updateTextNoteFeedScope(scope.textNoteFeedScope)
    let didChangeScope: Bool
    if resettingForIdentityChange {
      feedController.resetForIdentityChange(scope: scope)
      didChangeScope = true
    } else {
      didChangeScope = feedController.setScope(scope)
    }
    refreshVisibleSupplements()
    prefetchWarmMedia()
    if didChangeScope, viewIsVisible, navigation.isAtRoot, scenePhase == .active {
      Task {
        _ = await feedController.bootstrapLatestPage()
        refreshVisibleSupplements()
        prefetchWarmMedia()
      }
    }
  }

  @discardableResult
  private func restorePersistedFeedFilter() -> Bool {
    guard let verseOwnerPublicKey else {
      if textNotesFilter != .global {
        textNotesFilter = .global
        return true
      }
      return false
    }

    let persistedFilter = HomeFeedFilterPreferences.filter(for: verseOwnerPublicKey)
    guard textNotesFilter != persistedFilter else { return false }
    textNotesFilter = persistedFilter
    return true
  }

  private func persistFeedFilter(_ filter: TextNotesFilter) {
    guard let verseOwnerPublicKey else { return }
    HomeFeedFilterPreferences.setFilter(filter, for: verseOwnerPublicKey)
  }

  private func refreshVisibleSupplements() {
    supplementStore.update(
      items: feedController.visibleItems,
      selectedPublicKeyHex: currentUserPublicKey
    )
  }

  private func startHomeSessionIfReady() {
    guard HomeSessionLifecycle.canStart(
      viewIsVisible: viewIsVisible,
      navigationIsAtRoot: navigation.isAtRoot,
      initialLoadIsAllowed: canStartInitialLoad
    ) else {
      return
    }

    syncWelcomeFlow()
    syncPreviewRelay()
    restorePersistedFeedFilter()
    let needsInitialLatestPage = feedController.visibleItems.isEmpty
    feedController.configure(modelContainer: nostrData.modelContainer, nostrData: nostrData)
    supplementStore.configure(modelContainer: nostrData.modelContainer, nostrData: nostrData)
    let needsLatestRebase = scenePhase == .active ? feedController.setActive(true) : false
    applyFeedScope()
    feedController.bootstrap()
    if initialContentIsReady {
      onInitialContentReady?()
    }
    presentWelcomeWhenReady()
    if nostrData.isNetworkEnabled, !didBootstrapRelays {
      nostrData.bootstrapConfiguredRelays()
      didBootstrapRelays = true
    }
    fetchCurrentUserFollowList()
    refreshVisibleSupplements()
    prefetchWarmMedia()
    if needsLatestRebase {
      logLifecycle("latest rebase available after appear; refreshing automatically")
      Task {
        await returnToLatest()
      }
    } else if needsInitialLatestPage {
      Task {
        _ = await feedController.bootstrapLatestPage()
        refreshVisibleSupplements()
        prefetchWarmMedia()
      }
    }
  }

  private func prefetchWarmMedia() {
    var seenURLs = Set<URL>()
    var urls: [URL] = []

    for textNote in warmTextNotes where urls.count < Self.mediaPrefetchURLLimit {
      guard shouldPrefetchMedia(for: textNote) else { continue }

      for imageURL in EventRenderCache.shared.rendered(for: EventViewModel(feedItem: textNote)).imageUrls
        where seenURLs.insert(imageURL).inserted
      {
        urls.append(imageURL)
        if urls.count == Self.mediaPrefetchURLLimit {
          break
        }
      }
    }

    guard urls != prefetchedMediaURLs else { return }
    prefetchedMediaURLs = urls

    guard !urls.isEmpty else {
      mediaPrefetcher?.stop()
      mediaPrefetcher = nil
      return
    }

    mediaPrefetcher?.stop()
    mediaPrefetcher = ImagePrefetcher(
      urls: urls,
      options: [
        .processor(DownsamplingImageProcessor(size: CGSize(width: 1_024, height: 768)))
      ]
    )
    mediaPrefetcher?.start()
  }

  private func stopMediaPrefetch() {
    mediaPrefetcher?.stop()
    mediaPrefetcher = nil
    prefetchedMediaURLs.removeAll(keepingCapacity: false)
  }

  private func shouldPrefetchMedia(for textNote: FeedItem) -> Bool {
    guard ContentSafetyPolicy.allowsAttachmentDownload(
      isSensitive: textNote.isSensitiveContent,
      reason: textNote.sensitiveContentReason,
      hashtags: textNote.hashtags,
      tags: textNote.tags,
      hideGeneralWarnings: coordinator.hideGeneralContentWarnings
    ) else {
      return false
    }

    switch coordinator.selectedAttachmentLoadingMode {
    case .automatically:
      return true
    case .askFirst:
      return false
    }
  }
}
enum OnboardingFeedPreview {
  static func scope(for interests: Set<String>) -> FeedScope {
    let normalizedInterests = Set(
      interests.compactMap { interest -> String? in
        let normalized = interest
          .trimmingCharacters(
            in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)
          )
          .lowercased()
        return normalized.isEmpty ? nil : normalized
      }
    )

    guard !normalizedInterests.isEmpty else { return .global }
    return .verse(authors: [], hashtags: normalizedInterests)
  }
}

private struct FeedScrollState: Equatable {
  private static let toolbarCollapseOffset: CGFloat = 28
  static let scrollDirectionBucketSize: CGFloat = 12

  let isBeyondToolbarCollapseOffset: Bool
  let scrollOffsetBucket: Int

  init(offset: CGFloat) {
    isBeyondToolbarCollapseOffset = offset > Self.toolbarCollapseOffset
    scrollOffsetBucket = Int(max(0, offset) / Self.scrollDirectionBucketSize)
  }
}

/// What the feed shows while it has no posts. Its values are everything the
/// placeholder reads, so its cell is reconfigured whenever one changes.
private enum HomeFeedPlaceholder: Equatable {
  case resolvingRelays
  case skeleton(count: Int)
  case noRelays(hasSavedRelays: Bool)
  case noPosts(filter: HomeView.TextNotesFilter, hasActiveVerseFilters: Bool)
}

private struct HomeFeedRow: Identifiable, Equatable {
  let item: FeedItem
  let supplement: FeedEventSupplement?
  let isPreviewMode: Bool
  /// The last of the posts added by the latest tap on the new-posts pill.
  var endsNewPosts = false

  var id: String { item.id }
}

/// Replaces the row divider under the posts the new-posts pill just added:
/// above it is new, below it is what the user had already seen.
private struct NewPostsBoundary: View {
  var body: some View {
    HStack(spacing: 8) {
      Capsule().fill(.tint).frame(height: 2)
      Text("New posts above")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.tint)
        .fixedSize()
      Capsule().fill(.tint).frame(height: 2)
    }
    .padding(.horizontal)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("End of new posts")
  }
}


private struct FeedSkeletonBatch: View {
  let count: Int

  var body: some View {
    ForEach(0..<count, id: \.self) { _ in
      EventSkeletonView()
        .padding(.horizontal)
      Divider()
        .frame(maxWidth: .infinity)
    }
  }
}

/// Shown when several older pages in a row found nothing new, so the feed
/// stops searching on its own and lets the person decide to keep going.
struct OlderSearchPausedFooter: View {
  var message = "No new posts found further back."
  let action: () -> Void

  var body: some View {
    VStack(spacing: 10) {
      Text(message)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)

      Button("Search Earlier", action: action)
        .buttonStyle(.bordered)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 18)
  }
}

private struct FeedOlderFooterLoader: View {
  let isLoading: Bool

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Circle()
        .fill(SkeletonTone.strong)
        .frame(width: 44, height: 44)

      VStack(alignment: .leading, spacing: 10) {
        Capsule()
          .fill(SkeletonTone.strong)
          .frame(width: 132, height: 14)

        VStack(alignment: .leading, spacing: 7) {
          Capsule()
            .fill(SkeletonTone.medium)
            .frame(maxWidth: .infinity, minHeight: 13, maxHeight: 13)
          Capsule()
            .fill(SkeletonTone.soft)
            .frame(maxWidth: 220, minHeight: 13, maxHeight: 13)
        }

        HStack(spacing: 28) {
          ForEach(0..<4, id: \.self) { _ in
            Circle()
              .fill(SkeletonTone.soft)
              .frame(width: 18, height: 18)
          }
        }
      }
    }
    .skeletonShimmer(isActive: isLoading)
    .opacity(isLoading ? 0.9 : 0.55)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 2)
    .animation(.easeInOut(duration: 0.16), value: isLoading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(isLoading ? "Loading older posts" : "More posts available")
  }
}

private struct VerseWatchersEditor: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.modelContext) private var modelContext

  let ownerPublicKey: String
  let onChange: () -> Void

  @Query private var watchers: [VerseWatcher]
  @State private var draft: VerseWatcherDraft?

  init(ownerPublicKey: String, onChange: @escaping () -> Void) {
    self.ownerPublicKey = ownerPublicKey
    self.onChange = onChange

    let owner = ownerPublicKey
    let descriptor = FetchDescriptor<VerseWatcher>(
      predicate: #Predicate { $0.ownerPublicKey == owner },
      sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
    )
    _watchers = Query(descriptor)
  }

  private var sortedWatchers: [VerseWatcher] {
    watchers.sorted {
      if $0.updatedAt == $1.updatedAt {
        return $0.title < $1.title
      }

      return $0.updatedAt > $1.updatedAt
    }
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          if sortedWatchers.isEmpty {
            ContentUnavailableView {
              Label("Make My Verse Yours", systemImage: "sparkles")
            } description: {
              Text("Watchers are little radars you tune to topics, hashtags, or people. My Verse uses them to bring the posts you care about into one feed.")
            }
          } else {
            ForEach(sortedWatchers, id: \.id) { watcher in
              VerseWatcherRow(
                watcher: watcher,
                isEnabled: Binding(
                  get: { watcher.isEnabled },
                  set: { setWatcher(watcher, isEnabled: $0) }
                ),
                onEdit: {
                  draft = VerseWatcherDraft(watcher: watcher)
                }
              )
              .swipeActions {
                Button(role: .destructive) {
                  deleteWatcher(watcher)
                } label: {
                  Label("Delete", systemImage: "trash")
                }
              }
            }
          }
        } header: {
          Text("Watchers")
        }

        Section {
          Button {
            draft = VerseWatcherDraft(ownerPublicKey: ownerPublicKey)
          } label: {
            Label("New Watcher", systemImage: "plus")
          }
        }
      }
      .navigationTitle("My Verse")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            dismiss()
          }
        }
      }
      .sheet(item: $draft) { draft in
        VerseWatcherDraftEditor(
          draft: draft,
          onCancel: {
            self.draft = nil
          },
          onSave: { savedDraft in
            saveDraft(savedDraft)
          }
        )
      }
    }
  }

  private func setWatcher(_ watcher: VerseWatcher, isEnabled: Bool) {
    watcher.isEnabled = isEnabled
    watcher.updatedAt = Date()
    saveChanges()
  }

  private func deleteWatcher(_ watcher: VerseWatcher) {
    withAnimation {
      modelContext.delete(watcher)
      saveChanges()
    }
  }

  private func saveDraft(_ draft: VerseWatcherDraft) {
    let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    let termsText = draft.termsText.trimmingCharacters(in: .whitespacesAndNewlines)

    guard !title.isEmpty || !termsText.isEmpty else {
      self.draft = nil
      return
    }

    let watcher = draft.watcher ?? VerseWatcher(ownerPublicKey: ownerPublicKey)
    watcher.title = title.isEmpty ? "Watcher" : title
    watcher.termsText = termsText
    watcher.isEnabled = draft.isEnabled
    watcher.updatedAt = Date()

    if draft.watcher == nil {
      modelContext.insert(watcher)
    }

    saveChanges()
    self.draft = nil
  }

  private func saveChanges() {
    try? modelContext.save()
    onChange()
  }
}

private struct VerseWatcherRow: View {
  let watcher: VerseWatcher
  @Binding var isEnabled: Bool
  let onEdit: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      Button(action: onEdit) {
        VStack(alignment: .leading, spacing: 4) {
          Text(watcher.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Watcher" : watcher.title)
            .font(.body)
            .foregroundStyle(.primary)

          Text(watcher.summaryText)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(.plain)

      Toggle("", isOn: $isEnabled)
        .labelsHidden()
    }
    .contentShape(Rectangle())
  }
}

private struct VerseWatcherDraft: Identifiable {
  let id: String
  let watcher: VerseWatcher?
  var title: String
  var termsText: String
  var isEnabled: Bool

  init(ownerPublicKey: String) {
    self.id = UUID().uuidString
    self.watcher = nil
    self.title = ""
    self.termsText = ""
    self.isEnabled = true
  }

  init(watcher: VerseWatcher) {
    self.id = watcher.id
    self.watcher = watcher
    self.title = watcher.title
    self.termsText = watcher.termsText
    self.isEnabled = watcher.isEnabled
  }
}

private struct VerseWatcherDraftEditor: View {
  @Environment(\.dismiss) private var dismiss

  @State private var title: String
  @State private var termsText: String
  @State private var isEnabled: Bool

  let draft: VerseWatcherDraft
  let onCancel: () -> Void
  let onSave: (VerseWatcherDraft) -> Void

  init(
    draft: VerseWatcherDraft,
    onCancel: @escaping () -> Void,
    onSave: @escaping (VerseWatcherDraft) -> Void
  ) {
    self.draft = draft
    self.onCancel = onCancel
    self.onSave = onSave
    _title = State(initialValue: draft.title)
    _termsText = State(initialValue: draft.termsText)
    _isEnabled = State(initialValue: draft.isEnabled)
  }

  private var canSave: Bool {
    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || !termsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name", text: $title)
            .textInputAutocapitalization(.words)
        }

        Section {
          TextField("#bitcoin, #nostr, npub1...", text: $termsText, axis: .vertical)
            .lineLimit(4...8)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        } header: {
          Text("Filters")
        }

        Section {
          Toggle("Enabled", isOn: $isEnabled)
        }
      }
      .navigationTitle(draft.watcher == nil ? "New Watcher" : "Watcher")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            onCancel()
            dismiss()
          }
        }

        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            var savedDraft = draft
            savedDraft.title = title
            savedDraft.termsText = termsText
            savedDraft.isEnabled = isEnabled
            onSave(savedDraft)
            dismiss()
          }
          .disabled(!canSave)
        }
      }
    }
  }
}

private struct EventSkeletonView: View {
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

        VStack(alignment: .leading, spacing: 7) {
          Capsule()
            .fill(SkeletonTone.medium)
            .frame(maxWidth: .infinity, minHeight: 13, maxHeight: 13)
          Capsule()
            .fill(SkeletonTone.soft)
            .frame(maxWidth: 260, minHeight: 13, maxHeight: 13)
        }

        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(SkeletonTone.soft)
          .aspectRatio(4 / 3, contentMode: .fit)

        Capsule()
          .fill(SkeletonTone.soft)
          .frame(width: 58, height: 18)
      }
    }
    .skeletonShimmer()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Loading")
    .padding(.vertical, 2)
  }
}

struct HomeView_Previews: PreviewProvider {
  static var previews: some View {
    HomeView(accessState: .readySigned)
      .environmentObject(AppNavigation())
      .environmentObject(NostrData.shared.initPreview())
      .environmentObject(Coordinator())
      .environmentObject(KeyManager())
      .environmentObject(ContentSafetyStore())
      .modelContainer(NostrData.shared.modelContainer)
  }
}

private enum HomeFeedFilterPreferences {
  private static let defaultsKeyPrefix = "home.feed.filter"

  static func filter(for publicKey: String) -> HomeView.TextNotesFilter {
    let key = defaultsKey(for: publicKey)
    guard let rawValue = UserDefaults.standard.string(forKey: key),
      let filter = HomeView.TextNotesFilter(rawValue: rawValue)
    else {
      return .global
    }

    return filter
  }

  static func setFilter(_ filter: HomeView.TextNotesFilter, for publicKey: String) {
    UserDefaults.standard.set(filter.rawValue, forKey: defaultsKey(for: publicKey))
  }

  private static func defaultsKey(for publicKey: String) -> String {
    "\(defaultsKeyPrefix).\(publicKey.lowercased())"
  }
}

@MainActor
final class FeedEventSupplementStore: ObservableObject {
  @Published private(set) var supplements: [String: FeedEventSupplement] = [:]

  private var modelContainer: ModelContainer?
  private weak var nostrData: NostrData?
  private var textNoteObserverID: UUID?
  private var activityObserverID: UUID?
  private var profileObserverID: UUID?
  private var visibleItems: [FeedItem] = []
  private var selectedPublicKeyHex: String?
  private var profileMetadataRequests: [String: ProfileSearchRequest] = [:]
  private var lastProfileMetadataRequestAt: [String: Date] = [:]
  private let profileRefreshCooldown: TimeInterval = 30

  func configure(modelContainer: ModelContainer, nostrData: NostrData) {
    guard self.modelContainer == nil else { return }

    self.modelContainer = modelContainer
    self.nostrData = nostrData
    textNoteObserverID = nostrData.observePersistedTextNotes { [weak self] summaries in
      Task { @MainActor in
        self?.refreshIfAffected(by: summaries)
      }
    }
    activityObserverID = nostrData.observePersistedActivityItems { [weak self] items in
      Task { @MainActor in
        self?.refreshIfAffected(by: items)
      }
    }
    profileObserverID = nostrData.observePersistedProfiles { [weak self] in
      Task { @MainActor in
        self?.refresh()
      }
    }
  }

  func update(items: [FeedItem], selectedPublicKeyHex: String?) {
    let itemIDs = items.map(\.id)
    guard visibleItems.map(\.id) != itemIDs || self.selectedPublicKeyHex != selectedPublicKeyHex else {
      return
    }

    self.visibleItems = items
    self.selectedPublicKeyHex = selectedPublicKeyHex
    nostrData?.updateVisibleZapReceiptTargets(Set(items.map(\.eventId)))
    refresh()
  }

  /// Forgets profile requests and their cooldowns, so authors without a
  /// name are asked for again (from the relays now active).
  func resetProfileRequests() {
    profileMetadataRequests.values.forEach { $0.cancel() }
    profileMetadataRequests.removeAll()
    lastProfileMetadataRequestAt.removeAll()
    refresh()
  }

  func updateSelectionPublicKey(_ publicKey: String?) {
    guard selectedPublicKeyHex != publicKey else { return }
    selectedPublicKeyHex = publicKey
    refresh()
  }

  func supplement(for item: FeedItem) -> FeedEventSupplement? {
    supplements[item.id]
  }

  private func refreshIfAffected(by summaries: [PersistedTextNoteSummary]) {
    let targetEventIDs = Set(visibleItems.map(\.eventId))
    guard summaries.contains(where: { summary in
      targetEventIDs.contains(summary.eventId)
        || summary.replyEventId.map(targetEventIDs.contains) == true
    }) else {
      return
    }
    refresh()
  }

  private func refreshIfAffected(by items: [ActivityItem]) {
    let targetEventIDs = Set(visibleItems.map(\.eventId))
    guard items.contains(where: { item in
      item.relatedEventID.map(targetEventIDs.contains) == true
    }) else {
      return
    }
    refresh()
  }

  private func refresh() {
    guard let modelContainer else {
      supplements = [:]
      return
    }

    guard !visibleItems.isEmpty else {
      supplements = [:]
      return
    }

    let context = ModelContext(modelContainer)
    let authorPublicKeys = Set(visibleItems.map(\.pubkey))
    let reposterPublicKeys = Set(visibleItems.compactMap(\.repost?.publicKey))
    let mentionPublicKeysByItemID = Dictionary(
      uniqueKeysWithValues: visibleItems.map { item in
        (
          item.id,
          Array(NostrInlineText.profileMentionPublicKeys(in: item.content).prefix(8))
        )
      }
    )
    let mentionPublicKeys = Set(mentionPublicKeysByItemID.values.joined())
    let targetEventIDs = Set(visibleItems.map(\.eventId))
    let parentKeys = Set(visibleItems.map { "e:\($0.eventId)" })
    let zapReceiptsByEventID = fetchZapReceipts(
      for: targetEventIDs,
      in: context
    )
    let zapperPublicKeys = Set(
      zapReceiptsByEventID.values.joined().compactMap { receipt -> String? in
        receipt.isAnonymous ? nil : receipt.senderPublicKey
      }
    )
    let allProfileKeys = Array(
      authorPublicKeys
        .union(reposterPublicKeys)
        .union(zapperPublicKeys)
        .union(mentionPublicKeys)
    )

    let profilesByPublicKey = fetchProfiles(
      for: allProfileKeys,
      in: context
    )
    let reactionsByEventID = fetchReactions(
      for: targetEventIDs,
      in: context
    )
    let repostsByEventID = fetchReposts(
      for: targetEventIDs,
      in: context
    )
    let textRepliesByEventID = fetchTextReplies(
      for: targetEventIDs,
      in: context
    )
    let threadRepliesByParentKey = fetchThreadReplies(
      for: parentKeys,
      in: context
    )

    var updatedSupplements: [String: FeedEventSupplement] = [:]
    updatedSupplements.reserveCapacity(visibleItems.count)

    for item in visibleItems {
      let authorProfile = profilesByPublicKey[item.pubkey].map(FeedProfileSnapshot.init)
      let reposterProfile = item.repost.flatMap { repost in
        profilesByPublicKey[repost.publicKey].map(FeedProfileSnapshot.init)
      }

      let likerPublicKeys = Set(
        (reactionsByEventID[item.eventId] ?? [])
          .filter(\.isLike)
          .map(\.reactorPublicKey)
      )
      let reposterPublicKeySet = Set(
        (repostsByEventID[item.eventId] ?? [])
          .map(\.publicKey)
      )
      let textReplies = textRepliesByEventID[item.eventId] ?? []
      let threadReplies = threadRepliesByParentKey["e:\(item.eventId)"] ?? []
      let commentIDs = Set(textReplies.map(\.eventId)).union(threadReplies.map(\.eventId))
      let selectedKey = selectedPublicKeyHex?.lowercased()
      let isCommentedBySelectedKey = selectedKey.map { key in
        textReplies.contains { $0.publicKey.lowercased() == key }
          || threadReplies.contains {
            $0.threadItem()?.publicKey.lowercased() == key
          }
      } ?? false
      let zapReceipts = zapReceiptsByEventID[item.eventId] ?? []
      let zapAmountMillisatoshis = zapReceipts.reduce(Int64(0)) { partialResult, receipt in
        let sum = partialResult.addingReportingOverflow(receipt.amountMillisatoshis)
        return sum.overflow ? Int64.max : sum.partialValue
      }

      updatedSupplements[item.id] = FeedEventSupplement(
        authorProfile: authorProfile,
        reposterProfile: reposterProfile,
        mentionProfileNames: Dictionary(
          uniqueKeysWithValues: (mentionPublicKeysByItemID[item.id] ?? []).compactMap { publicKey in
            guard let name = profilesByPublicKey[publicKey]?.name else { return nil }
            return (publicKey, name)
          }
        ),
        likeCount: likerPublicKeys.count,
        commentCount: commentIDs.count,
        repostCount: reposterPublicKeySet.count,
        zapCount: zapReceipts.count,
        zapAmountMillisatoshis: zapAmountMillisatoshis,
        zapSenders: ZapSenderSummary.make(
          totals: ZapSenderAggregation.grouped(receipts: zapReceipts),
          profiles: profilesByPublicKey
        ),
        isLikedBySelectedKey: selectedPublicKeyHex.map(likerPublicKeys.contains) ?? false,
        isCommentedBySelectedKey: isCommentedBySelectedKey,
        isRepostedBySelectedKey: selectedPublicKeyHex.map(reposterPublicKeySet.contains) ?? false,
        isZappedBySelectedKey: selectedPublicKeyHex.map { publicKey in
          let key = publicKey.lowercased()
          return zapReceipts.contains { !$0.isAnonymous && $0.senderPublicKey.lowercased() == key }
        } ?? false
      )
    }

    if supplements != updatedSupplements {
      supplements = updatedSupplements
    }
    refreshVisibleProfilesIfNeeded(
      publicKeys: allProfileKeys,
      cachedProfilesByPublicKey: profilesByPublicKey
    )
  }

  private func refreshVisibleProfilesIfNeeded(
    publicKeys: [String],
    cachedProfilesByPublicKey: [String: RUserProfile]
  ) {
    guard let nostrData else { return }

    for publicKey in Set(publicKeys.map { $0.lowercased() }) {
      let cachedProfile = cachedProfilesByPublicKey[publicKey]

      if shouldRequestProfileMetadata(for: publicKey, cachedProfile: cachedProfile) {
        requestProfileMetadata(for: publicKey, using: nostrData)
      }

      guard let cachedProfile else { continue }
      let identifier = cachedProfile.nip05.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
      guard !identifier.isEmpty, NIP05.parse(identifier) != nil else { continue }
      guard NIP05VerificationPolicy.shouldRefresh(
        status: cachedProfile.nip05VerificationStatus,
        lastCheckedAt: cachedProfile.nip05LastCheckedAt
      ) else {
        continue
      }

      Task {
        await nostrData.verifyNIP05IfNeeded(
          forPublicKey: publicKey,
          identifier: identifier
        )
      }
    }
  }

  private func shouldRequestProfileMetadata(
    for publicKey: String,
    cachedProfile: RUserProfile?
  ) -> Bool {
    guard profileMetadataRequests[publicKey] == nil else { return false }

    if let lastRequestAt = lastProfileMetadataRequestAt[publicKey],
      Date().timeIntervalSince(lastRequestAt) < profileRefreshCooldown
    {
      return false
    }

    guard let cachedProfile else { return true }
    return !cachedProfile.hasFeedDisplayMetadata
  }

  private func requestProfileMetadata(for publicKey: String, using nostrData: NostrData) {
    lastProfileMetadataRequestAt[publicKey] = Date()
    let repository = NostrProfileSearchRepository(nostrData: nostrData)
    profileMetadataRequests[publicKey] = repository.search(
      mode: .publicKey(publicKey),
      limit: 1
    ) { [weak self] profiles in
      Task { @MainActor in
        guard let self else { return }
        self.profileMetadataRequests[publicKey] = nil
        self.refresh()

        guard let profile = profiles.first(where: { $0.publicKey == publicKey }) else { return }
        let identifier = profile.nip05.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        guard !identifier.isEmpty, NIP05.parse(identifier) != nil else { return }

        await nostrData.verifyNIP05IfNeeded(
          forPublicKey: publicKey,
          identifier: identifier
        )
      }
    }
  }

  private func fetchProfiles(
    for publicKeys: [String],
    in context: ModelContext
  ) -> [String: RUserProfile] {
    guard !publicKeys.isEmpty else { return [:] }

    let keys = Set(publicKeys)
    let descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { keys.contains($0.publicKey) }
    )
    let profiles = (try? context.fetch(descriptor)) ?? []
    return Dictionary(
      profiles.map { ($0.publicKey, $0) },
      uniquingKeysWith: { first, _ in first }
    )
  }

  private func fetchReactions(
    for eventIDs: Set<String>,
    in context: ModelContext
  ) -> [String: [RReaction]] {
    guard !eventIDs.isEmpty else { return [:] }

    let descriptor = FetchDescriptor<RReaction>(
      predicate: #Predicate { eventIDs.contains($0.reactedEventId) }
    )
    let reactions = (try? context.fetch(descriptor)) ?? []
    return Dictionary(grouping: reactions, by: \.reactedEventId)
  }

  private func fetchZapReceipts(
    for eventIDs: Set<String>,
    in context: ModelContext
  ) -> [String: [RZapReceipt]] {
    guard !eventIDs.isEmpty else { return [:] }

    let descriptor = FetchDescriptor<RZapReceipt>(
      predicate: #Predicate { eventIDs.contains($0.targetEventId) }
    )
    let receipts = (try? context.fetch(descriptor)) ?? []
    return Dictionary(grouping: receipts, by: \.targetEventId)
  }

  private func fetchReposts(
    for eventIDs: Set<String>,
    in context: ModelContext
  ) -> [String: [RRepost]] {
    guard !eventIDs.isEmpty else { return [:] }

    let descriptor = FetchDescriptor<RRepost>(
      predicate: #Predicate { eventIDs.contains($0.targetEventId) }
    )
    let reposts = (try? context.fetch(descriptor)) ?? []
    return Dictionary(grouping: reposts, by: \.targetEventId)
  }

  private func fetchTextReplies(
    for eventIDs: Set<String>,
    in context: ModelContext
  ) -> [String: [RTextNote]] {
    guard !eventIDs.isEmpty else { return [:] }

    let descriptor = FetchDescriptor<RTextNote>(
      predicate: #Predicate { eventIDs.contains($0.replyEventId) }
    )
    let replies = (try? context.fetch(descriptor)) ?? []
    return Dictionary(grouping: replies, by: \.replyEventId)
  }

  private func fetchThreadReplies(
    for parentKeys: Set<String>,
    in context: ModelContext
  ) -> [String: [RThreadEvent]] {
    guard !parentKeys.isEmpty else { return [:] }

    let descriptor = FetchDescriptor<RThreadEvent>(
      predicate: #Predicate { parentKeys.contains($0.parentKey) }
    )
    let replies = (try? context.fetch(descriptor)) ?? []
    return Dictionary(grouping: replies, by: \.parentKey)
  }

  deinit {
    let nostrData = nostrData
    let textNoteObserverID = textNoteObserverID
    let activityObserverID = activityObserverID
    let profileObserverID = profileObserverID
    let profileMetadataRequests = profileMetadataRequests

    Task { @MainActor in
      if let textNoteObserverID {
        nostrData?.removePersistedTextNoteObserver(textNoteObserverID)
      }
      if let activityObserverID {
        nostrData?.removePersistedActivityObserver(activityObserverID)
      }
      if let profileObserverID {
        nostrData?.removePersistedProfileObserver(profileObserverID)
      }
      profileMetadataRequests.values.forEach { $0.cancel() }
    }
  }
}

