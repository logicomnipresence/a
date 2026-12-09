// a

import Combine
import Foundation
import SwiftData

enum FeedOlderPageState: Equatable {
  case available
  case loading
  /// Several pages in a row found nothing new; waits for the person to ask again.
  case paused
  case reachedEnd
  case hidden
}

@MainActor
final class HomeFeedController: ObservableObject {
  private(set) var modelContainer: ModelContainer?
  private(set) weak var nostrData: NostrData?

  @Published private(set) var visibleItems: [FeedItem] = []
  @Published private(set) var pendingNewerCount = 0
  /// The oldest post of the batch revealed last; the feed draws a "new posts"
  /// line under it, so the user sees where the posts just added end.
  @Published private(set) var newPostsBoundaryID: String?
  /// Posts each tap on the new-posts pill adds to the top.
  nonisolated static let newPostsRevealStep = 10
  @Published private(set) var isLoadingOlder = false
  @Published private(set) var isLoadingNewer = false
  @Published private(set) var hasReachedOlderEnd = false
  @Published private(set) var isOlderSearchPaused = false
  @Published private(set) var liveCollectionState: HomeLiveCollectionState =
    .inactive(needsRebase: false)

  private var visibleIds = Set<String>()
  private var pendingNewerIds = Set<String>()
  private var admissionPendingCount = 0
  private var olderCursor: FeedCursor?
  private var olderBuffer: [FeedItem] = []
  private var olderBufferSource = "none"
  private var observerID: UUID?
  private var homeLiveObserverID: UUID?
  private var scope: FeedScope = .global
  private var feedGeneration = 0
  private var olderLoadSequence = 0
  private var latestScrollOffsetPoints = 0
  private var isViewportActive = true
  private var consecutiveEmptyOlderPages = 0
  /// Automatic follow-up requests allowed after a page that adds nothing,
  /// before the search pauses instead of walking history unattended.
  private let maximumEmptyOlderPages = 3

  let initialPageSize = 12
  private let memoryWarningVisibleItemLimit = 8
  private let olderPresentationBatchSize = 20
  private let olderPrefetchPageSize = 20
  private let relayFetchPageSize = 20
  private let latestRelayFetchPageSize = 24
  private let maximumPendingNewerNotes = 100
  private let debugLoggingEnabled = true

  var oldestVisible: Date? {
    visibleItems.last?.createdAt
  }

  var newestVisible: Date? {
    visibleItems.first?.createdAt
  }

  var canLoadOlder: Bool {
    !olderBuffer.isEmpty || !hasReachedOlderEnd
  }

  var olderPageState: FeedOlderPageState {
    if canLoadOlder {
      if isLoadingOlder { return .loading }
      return isOlderSearchPaused ? .paused : .available
    }
    return hasReachedOlderEnd ? .reachedEnd : .hidden
  }

  var needsLatestRebase: Bool {
    switch liveCollectionState {
    case .inactive(needsRebase: true), .saturated, .refreshFailed:
      return true
    case .inactive, .collecting, .refreshing:
      return false
    }
  }

  func configure(modelContainer: ModelContainer, nostrData: NostrData) {
    guard self.modelContainer == nil else { return }

    self.modelContainer = modelContainer
    self.nostrData = nostrData
    observerID = nostrData.observePersistedTextNotes { [weak self] summaries in
      Task { @MainActor in
        self?.receivePersistedTextNotes(summaries)
      }
    }
    homeLiveObserverID = nostrData.observeHomeLiveCollection { [weak self] snapshot in
      Task { @MainActor in
        self?.receiveHomeLiveSnapshot(snapshot)
      }
    }
    _ = nostrData.activateHomeLiveCollection()
  }

  @discardableResult
  func setScope(_ scope: FeedScope, bootstrapImmediately: Bool = true) -> Bool {
    guard self.scope != scope else { return false }

    self.scope = scope
    reset(bootstrapImmediately: bootstrapImmediately)
    return true
  }

  func bootstrap() {
    guard visibleItems.isEmpty, !isLoadingOlder else { return }

    let initialItems = fetchCachedItems(through: nil, limit: initialPageSize)
    appendInitialVisibleItems(initialItems)
    hasReachedOlderEnd = false

    if initialItems.isEmpty {
      loadOlder(trigger: "bootstrap")
    }
  }

  @discardableResult
  func bootstrapLatestPage() async -> Int {
    guard isViewportActive else { return 0 }
    guard !isLoadingOlder else { return 0 }
    guard visibleItems.count <= initialPageSize else { return visibleItems.count }
    guard let nostrData else {
      bootstrap()
      return visibleItems.count
    }

    if visibleItems.isEmpty {
      let cachedItems = fetchCachedItems(through: nil, limit: initialPageSize)
      appendInitialVisibleItems(cachedItems)
    }

    isLoadingOlder = true
    hasReachedOlderEnd = false
    let generation = feedGeneration
    let requestedScope = scope
    let page = await nostrData.fetchLatestFeedPage(
      scope: requestedScope,
      limit: relayFetchPageSize
    )

    guard generation == feedGeneration, requestedScope == scope else { return 0 }
    guard isViewportActive else {
      isLoadingOlder = false
      return 0
    }

    let presentation = Self.initialPagePresentation(
      cachedItems: visibleItems + olderBuffer,
      relayItems: page.items,
      visibleLimit: initialPageSize,
      bufferLimit: olderPrefetchPageSize,
      includeReplies: scope.includesReplies
    )
    visibleItems = presentation.visibleItems
    visibleIds = Set(presentation.visibleItems.map(\.id))
    olderBuffer = presentation.bufferedItems
    olderBufferSource = olderBuffer.isEmpty ? "none" : "relay"
    updateOlderCursor()
    isLoadingOlder = false

    if visibleItems.isEmpty, let cursor = page.cursor {
      olderCursor = cursor
      loadOlder(trigger: "bootstrap-filtered-page")
    }

    logDebug(
      "latest bootstrap scope=\(scope.debugDescription) relay=\(page.items.count) rendered=\(visibleItems.count) buffer=\(olderBuffer.count)"
    )
    return visibleItems.count
  }

  func reset(bootstrapImmediately: Bool = true) {
    feedGeneration += 1
    newPostsBoundaryID = nil
    visibleItems.removeAll()
    visibleIds.removeAll()
    clearPendingNewer()
    olderCursor = nil
    clearOlderBuffer()
    isLoadingOlder = false
    isLoadingNewer = false
    hasReachedOlderEnd = false
    resumeOlderSearch()
    nostrData?.resetHomeLiveCollection(collecting: true)
    if bootstrapImmediately {
      bootstrap()
    }
  }

  /// Moves to the new account's scope and resets once, so the feed never
  /// refills from the previous account's scope (its Crew, its My Verse).
  func resetForIdentityChange(scope: FeedScope) {
    self.scope = scope
    reset()
  }

  func recordScrollOffset(points: Int) {
    latestScrollOffsetPoints = points
  }

  func setViewportActive(_ isActive: Bool) {
    guard isViewportActive != isActive else { return }

    isViewportActive = isActive
    if !isActive {
      feedGeneration += 1
      if isLoadingNewer {
        nostrData?.failHomeLatestRefresh()
      }
      isLoadingOlder = false
    }
    logDebug(
      "viewport active=\(isActive) rendered=\(visibleItems.count) buffer=\(olderBuffer.count) pending=\(pendingNewerCount)"
    )
  }

  @discardableResult
  func setActive(_ isActive: Bool) -> Bool {
    guard let nostrData else { return false }
    if isActive {
      return nostrData.activateHomeLiveCollection()
    }

    nostrData.deactivateHomeLiveCollection()
    return false
  }

  func receivePersistedTextNotes(_ summaries: [PersistedTextNoteSummary]) {
    let now = Date()
    let matchingItems = summaries
      .map { ($0, FeedItem(summary: $0)) }
      .filter {
        scope.accepts($0.1)
          && scope.textNoteFeedScope.matches($0.1)
          && TextNoteFeedPolicy.accepts(createdAt: $0.1.createdAt, now: now)
      }
    guard !matchingItems.isEmpty else { return }

    if visibleItems.isEmpty {
      guard isViewportActive else { return }
      bootstrap()
      return
    }

    for (summary, item) in matchingItems {
      guard !visibleIds.contains(item.id),
        !pendingNewerIds.contains(item.id)
      else {
        continue
      }

      guard item.createdAt > (newestVisible ?? .distantPast) else { continue }
      guard summary.origin != .historicalRelay else { continue }
      guard case .collecting = liveCollectionState else { continue }
      pendingNewerIds.insert(item.id)
    }

    if pendingNewerIds.count > maximumPendingNewerNotes {
      pendingNewerIds = Set(pendingNewerIds.prefix(maximumPendingNewerNotes))
    }
    updatePendingNewerCount()
  }

  /// Shows the posts the live subscription has already saved locally, newest
  /// first above what's visible, with no relay round trip. Returns 0 when the
  /// backlog isn't complete (saturated, refresh failed, needs a rebase) so the
  /// caller can fall back to `refreshToLatest()`.
  /// Shows the next `newPostsRevealStep` collected posts, or all of them.
  @discardableResult
  func revealCollectedNewer(all: Bool = false) -> Int {
    guard let nostrData, isViewportActive, !isLoadingNewer, pendingNewerCount > 0 else { return 0 }
    guard case .collecting = liveCollectionState else { return 0 }

    let newestVisibleDate = newestVisible ?? .distantPast
    // Everything collected (newest first), so the step can take the oldest.
    let newerItems = fetchCachedItems(
      through: nil,
      limit: maximumPendingNewerNotes + initialPageSize
    )
    .filter { $0.createdAt > newestVisibleDate }
    guard !newerItems.isEmpty else { return 0 }

    // Commits the backlog: clears the admission count and advances relay cursors.
    _ = nostrData.completeHomeLatestRefresh(pageItems: newerItems)

    // One step: the oldest posts, right above the current top, so the
    // timeline stays continuous; the rest wait for the next tap.
    let (batch, remaining) = Self.newPostsStep(
      newerItems,
      step: all ? newerItems.count : Self.newPostsRevealStep
    )

    visibleItems.insert(contentsOf: batch, at: 0)
    visibleIds.formUnion(batch.map(\.id))
    pendingNewerIds = Set(remaining.map(\.id))
    admissionPendingCount = 0
    updatePendingNewerCount()
    newPostsBoundaryID = batch.last?.id
    if let newest = batch.first?.createdAt {
      nostrData.updateLastSeenDate(to: newest)
    }

    logDebug("revealed collected newer count=\(batch.count) remaining=\(remaining.count) visible=\(visibleItems.count)")
    return batch.count
  }

  @discardableResult
  func refreshToLatest() async -> Int {
    guard !isLoadingNewer else { return 0 }
    guard let nostrData else { return 0 }
    guard isViewportActive else { return 0 }

    isLoadingNewer = true
    defer { isLoadingNewer = false }
    let generation = feedGeneration
    nostrData.beginHomeLatestRefresh()

    let page = await nostrData.fetchLatestFeedPage(
      scope: scope,
      limit: latestRelayFetchPageSize
    )

    guard generation == feedGeneration else { return 0 }
    guard isViewportActive else {
      nostrData.failHomeLatestRefresh()
      return 0
    }

    guard !page.items.isEmpty else {
      nostrData.failHomeLatestRefresh()
      return 0
    }

    let committedItems = nostrData.completeHomeLatestRefresh(pageItems: page.items)
    let latestItems = Array(committedItems.prefix(initialPageSize))
    guard !latestItems.isEmpty else {
      nostrData.failHomeLatestRefresh()
      return 0
    }

    feedGeneration += 1
    // Keep the line where the posts the user had seen begin, if still shown.
    let previousTopID = visibleItems.first?.id
    visibleItems = latestItems
    visibleIds = Set(latestItems.map(\.id))
    if let previousTopID,
      let index = latestItems.firstIndex(where: { $0.id == previousTopID }),
      index > 0
    {
      newPostsBoundaryID = latestItems[index - 1].id
    } else {
      newPostsBoundaryID = nil
    }
    olderCursor = latestItems.last.map {
      FeedCursor(until: max(0, $0.createdAtTimestamp - 1))
    }
    clearPendingNewer()
    clearOlderBuffer()
    isLoadingOlder = false
    hasReachedOlderEnd = false

    if let newest = latestItems.first?.createdAt {
      nostrData.updateLastSeenDate(to: newest)
    }

    return latestItems.count
  }

  /// For scopes other than the home feed, which has no live admission: posts
  /// newer than the first visible one go above it and the rest stay in place.
  @discardableResult
  func refreshScopedLatest() async -> Int {
    guard !isLoadingNewer, let nostrData, isViewportActive else { return 0 }

    isLoadingNewer = true
    defer { isLoadingNewer = false }
    let generation = feedGeneration
    let requestedScope = scope
    let page = await nostrData.fetchLatestFeedPage(
      scope: requestedScope,
      limit: relayFetchPageSize
    )
    guard generation == feedGeneration, requestedScope == scope, isViewportActive else { return 0 }

    let newestVisible = visibleItems.first?.createdAtTimestamp ?? .min
    var seenIDs = visibleIds
    let newerItems = page.items
      .filter { $0.createdAtTimestamp > newestVisible && seenIDs.insert($0.id).inserted }
      .sorted { $0.createdAtTimestamp > $1.createdAtTimestamp }
    guard !newerItems.isEmpty else { return 0 }

    visibleItems.insert(contentsOf: newerItems, at: 0)
    visibleIds.formUnion(newerItems.map(\.id))
    return newerItems.count
  }

  /// Clears a paused older-page search so automatic loading can continue.
  func resumeOlderSearch() {
    isOlderSearchPaused = false
    consecutiveEmptyOlderPages = 0
  }

  /// `userInitiated` (an explicit "Load earlier" tap) resumes a paused search;
  /// automatic triggers such as reaching the end of the list do not.
  func loadOlder(trigger: String = "manual", userInitiated: Bool = false) {
    if userInitiated {
      resumeOlderSearch()
    } else if isOlderSearchPaused {
      logDebug("older demand ignored reason=paused trigger=\(trigger)")
      return
    }

    logDebug(
      "older demand trigger=\(trigger) offset~\(latestScrollOffsetPoints)pt rendered=\(visibleItems.count) buffer=\(olderBuffer.count) loading=\(isLoadingOlder) exhausted=\(hasReachedOlderEnd) cursor=\(Self.debugDate(olderCursor?.date ?? oldestVisible))"
    )

    guard isViewportActive else {
      logDebug("older demand ignored reason=viewport-inactive trigger=\(trigger)")
      return
    }
    guard !isLoadingOlder else {
      logDebug("older demand ignored reason=in-flight trigger=\(trigger)")
      return
    }
    guard canLoadOlder else {
      logDebug("older demand ignored reason=exhausted trigger=\(trigger)")
      return
    }

    if consumeBufferedOlderBatch(trigger: trigger) > 0 {
      return
    }

    olderLoadSequence += 1
    let requestID = olderLoadSequence

    if !prefersRelayPagination,
      consumeCachedOlderPage(trigger: trigger, requestID: requestID) > 0
    {
      return
    }

    guard let nostrData else {
      hasReachedOlderEnd = true
      return
    }

    isLoadingOlder = true

    let generation = feedGeneration
    let requestedScope = scope
    let requestedCursor = olderCursor ?? oldestVisible.map(FeedCursor.init(date:))

    logDebug(
      "older request#\(requestID) trigger=\(trigger) source=relay scope=\(requestedScope.debugDescription) cursor=\(Self.debugDate(requestedCursor?.date)) presentationLimit=\(olderPresentationBatchSize) relayLimit=\(relayFetchPageSize) visible=\(visibleItems.count)"
    )

    Task {
      let page = await nostrData.fetchOlderFeedPage(
        scope: requestedScope,
        cursor: requestedCursor,
        limit: relayFetchPageSize
      )

      await MainActor.run {
        finishOlderLoad(
          page: page,
          requestedCursor: requestedCursor,
          generation: generation,
          requestID: requestID,
          trigger: trigger
        )
      }
    }
  }

  private func finishOlderLoad(
    page: FeedPage<FeedItem>,
    requestedCursor: FeedCursor?,
    generation: Int,
    requestID: Int,
    trigger: String
  ) {
    guard generation == feedGeneration else {
      if requestID == olderLoadSequence {
        isLoadingOlder = false
      }
      return
    }

    let oldestBefore = oldestVisible
    let uniqueItems = Self.uniqued(page.items)
    let bufferedIDs = Set(olderBuffer.map(\.id))
    let appendCandidates = uniqueItems.filter {
      !visibleIds.contains($0.id) && !bufferedIDs.contains($0.id)
    }
    let alreadyVisibleCount = uniqueItems.count - appendCandidates.count
    if let cursor = page.cursor {
      olderCursor = cursor
    }
    prepareOlderBuffer(appendCandidates, source: "relay", updateCursor: false)
    guard isViewportActive else {
      isLoadingOlder = false
      logDebug(
        "older append deferred reason=viewport-inactive request#\(requestID) buffer=\(olderBuffer.count)"
      )
      return
    }
    let wasEmpty = visibleItems.isEmpty
    let appendedCount = consumePreparedOlderItems(trigger: trigger)

    logOlderPage(
      requestID: requestID,
      trigger: trigger,
      source: "relay",
      receivedCount: page.items.count,
      uniqueCount: uniqueItems.count,
      alreadyVisibleCount: alreadyVisibleCount,
      appendLimit: wasEmpty ? initialPageSize : olderPresentationBatchSize,
      appendedCount: appendedCount,
      oldestBefore: oldestBefore,
      oldestAfter: oldestVisible
    )

    if appendedCount > 0 {
      consecutiveEmptyOlderPages = 0
      isLoadingOlder = false
      return
    }

    if page.exhausted {
      isLoadingOlder = false
      if consumeCachedOlderPage(
        trigger: trigger,
        requestID: requestID,
        source: "cache-fallback"
      ) > 0 {
        return
      }

      hasReachedOlderEnd = true
      logDebug("older eof request#\(requestID) scope=\(scope.debugDescription)")
      return
    }

    isLoadingOlder = false

    // Only walk further back if the cursor actually moved older; a relay that
    // ignores `until` would otherwise repeat the same request forever.
    let cursorMovedOlder = page.cursor.map { next in
      requestedCursor.map { next.until < $0.until } ?? true
    } ?? false
    consecutiveEmptyOlderPages += 1
    guard cursorMovedOlder, consecutiveEmptyOlderPages <= maximumEmptyOlderPages else {
      isOlderSearchPaused = true
      logDebug(
        "older search paused request#\(requestID) emptyPages=\(consecutiveEmptyOlderPages) cursorMoved=\(cursorMovedOlder) scope=\(scope.debugDescription)"
      )
      return
    }

    logDebug(
      "older boundary advance request#\(requestID) received=\(page.items.count) unique=\(uniqueItems.count) visible=0 emptyPages=\(consecutiveEmptyOlderPages) scope=\(scope.debugDescription)"
    )
    loadOlder(trigger: "boundary-advance")
  }

  @discardableResult
  private func appendInitialVisibleItems(_ items: [FeedItem]) -> Int {
    guard visibleItems.isEmpty else { return 0 }

    let initialItems = Array(
      Self.uniqued(items)
        .sorted(by: Self.sortNewestFirst)
        .prefix(initialPageSize)
    )
    guard !initialItems.isEmpty else { return 0 }

    visibleItems = initialItems
    visibleIds = Set(initialItems.map(\.id))
    updateOlderCursor()
    logDebug("initial presentation appended=\(initialItems.count)")
    return initialItems.count
  }

  private func prepareOlderBuffer(
    _ items: [FeedItem],
    source: String,
    updateCursor: Bool = true
  ) {
    let uniqueItems = Self.uniqued(items)
      .filter { !visibleIds.contains($0.id) }
      .sorted(by: Self.sortNewestFirst)
    olderBuffer = Array(uniqueItems.prefix(olderPrefetchPageSize))
    olderBufferSource = source

    if updateCursor, let oldestBufferedItem = olderBuffer.last {
      olderCursor = FeedCursor(until: max(0, oldestBufferedItem.createdAtTimestamp - 1))
    }

    logDebug(
      "older buffer prepared source=\(source) count=\(olderBuffer.count) cursor=\(Self.debugDate(olderCursor?.date)) first=\(Self.shortID(olderBuffer.first?.id)) last=\(Self.shortID(olderBuffer.last?.id))"
    )
  }

  @discardableResult
  private func consumePreparedOlderItems(trigger: String) -> Int {
    if visibleItems.isEmpty {
      return consumeInitialBufferedItems(trigger: trigger)
    }

    return consumeBufferedOlderBatch(trigger: trigger)
  }

  @discardableResult
  private func consumeInitialBufferedItems(trigger: String) -> Int {
    let source = olderBufferSource
    let count = min(initialPageSize, olderBuffer.count)
    let items = Array(olderBuffer.prefix(count))
    olderBuffer.removeFirst(count)

    let renderedBefore = visibleItems.count
    let appendedCount = appendInitialVisibleItems(items)
    if olderBuffer.isEmpty {
      olderBufferSource = "none"
    }

    logDebug(
      "older presentation mode=initial trigger=\(trigger) source=\(source) requested=\(count) appended=\(appendedCount) rendered=\(renderedBefore)->\(visibleItems.count) bufferRemaining=\(olderBuffer.count) offset~\(latestScrollOffsetPoints)pt"
    )
    return appendedCount
  }

  @discardableResult
  private func consumeBufferedOlderBatch(trigger: String) -> Int {
    let source = olderBufferSource
    let renderedBefore = visibleItems.count
    let bufferedBefore = olderBuffer.count
    let appendedItems = IncrementalTailPresentation.appendBatch(
      from: &olderBuffer,
      limit: olderPresentationBatchSize,
      id: \.id,
      to: &visibleItems,
      visibleIDs: &visibleIds,
      belongsAfterTail: Self.belongsAfterVisibleTail
    )

    if olderBuffer.isEmpty {
      olderBufferSource = "none"
    }
    guard !appendedItems.isEmpty else { return 0 }

    updateOlderCursor()
    logDebug(
      "older presentation mode=batch trigger=\(trigger) source=\(source) appended=\(appendedItems.count) first=\(Self.shortID(appendedItems.first?.id)) last=\(Self.shortID(appendedItems.last?.id)) discarded=\(bufferedBefore - olderBuffer.count - appendedItems.count) rendered=\(renderedBefore)->\(visibleItems.count) bufferRemaining=\(olderBuffer.count) offset~\(latestScrollOffsetPoints)pt"
    )
    return appendedItems.count
  }

  private func clearOlderBuffer() {
    olderBuffer.removeAll(keepingCapacity: false)
    olderBufferSource = "none"
  }

  @discardableResult
  private func consumeCachedOlderPage(
    trigger: String,
    requestID: Int,
    source: String = "cache"
  ) -> Int {
    let localItems = fetchCachedItems(
      through: olderCursor?.date ?? oldestVisible,
      limit: olderPrefetchPageSize
    )
    guard !localItems.isEmpty else { return 0 }

    let oldestBefore = oldestVisible
    let wasEmpty = visibleItems.isEmpty
    prepareOlderBuffer(localItems, source: source)
    let appendedCount = consumePreparedOlderItems(trigger: trigger)
    logOlderPage(
      requestID: requestID,
      trigger: trigger,
      source: source,
      receivedCount: localItems.count,
      uniqueCount: localItems.count,
      alreadyVisibleCount: 0,
      appendLimit: wasEmpty ? initialPageSize : olderPresentationBatchSize,
      appendedCount: appendedCount,
      oldestBefore: oldestBefore,
      oldestAfter: oldestVisible
    )
    return appendedCount
  }

  private func updateOlderCursor() {

    if let oldest = visibleItems.last {
      olderCursor = FeedCursor(until: max(0, oldest.createdAtTimestamp - 1))
    } else {
      olderCursor = nil
    }
  }

  private func clearPendingNewer() {
    pendingNewerIds.removeAll(keepingCapacity: true)
    admissionPendingCount = 0
    pendingNewerCount = 0
  }

  private func receiveHomeLiveSnapshot(_ snapshot: HomeLiveAdmissionSnapshot) {
    let previousState = liveCollectionState
    liveCollectionState = snapshot.state
    admissionPendingCount = min(snapshot.pendingCount, maximumPendingNewerNotes)
    updatePendingNewerCount()

    if case .inactive(needsRebase: true) = snapshot.state,
      previousState != snapshot.state
    {
      applyMemoryPressureReset()
    }
  }

  private func applyMemoryPressureReset() {
    feedGeneration += 1
    isLoadingOlder = false
    isLoadingNewer = false
    hasReachedOlderEnd = false
    pendingNewerIds.removeAll(keepingCapacity: false)
    clearOlderBuffer()
    admissionPendingCount = 0
    pendingNewerCount = 0

    guard visibleItems.count > memoryWarningVisibleItemLimit else {
      visibleIds = Set(visibleItems.map(\.id))
      updateOlderCursor()
      return
    }

    let retainedItems = Array(visibleItems.prefix(memoryWarningVisibleItemLimit))
    visibleItems = retainedItems
    visibleIds = Set(retainedItems.map(\.id))
    updateOlderCursor()
  }

  /// Counts only posts a tap can show: saved, not on screen, newer than the
  /// top row and accepted by this feed. The relay layer's admission count
  /// also includes events later dropped (a note a slower relay delivers after
  /// it's already shown, a repost whose note isn't available), and counting
  /// those made the pill promise posts that never appeared. Once admission
  /// saturates, live events stop being saved, so the pill shows its cap and
  /// a tap reloads from relays.
  private func updatePendingNewerCount() {
    pendingNewerCount = Self.newPostsCount(
      collected: pendingNewerIds.count,
      liveState: liveCollectionState,
      maximum: maximumPendingNewerNotes
    )
  }

  /// Splits posts newer than the top (newest first) into the batch one tap
  /// shows (the oldest `newPostsRevealStep`) and those left for later taps.
  nonisolated static func newPostsStep(
    _ newerItems: [FeedItem],
    step: Int = newPostsRevealStep
  ) -> (batch: [FeedItem], remaining: [FeedItem]) {
    let batch = Array(newerItems.suffix(step))
    return (batch, Array(newerItems.dropLast(batch.count)))
  }

  nonisolated static func newPostsCount(collected: Int, liveState: HomeLiveCollectionState, maximum: Int) -> Int {
    let count: Int
    if case .saturated(let displayCount) = liveState {
      count = max(collected, displayCount)
    } else {
      count = collected
    }
    return min(count, maximum)
  }

  private func fetchCachedItems(
    through date: Date?,
    limit: Int,
    excludingVisible: Bool = true
  ) -> [FeedItem] {
    guard let modelContainer else { return [] }

    let futureCutoff = Date().addingTimeInterval(TextNoteFeedPolicy.maximumFutureSkew)
    let cutoff = date.map { min($0, futureCutoff) } ?? futureCutoff
    return Self.cachedItems(
      in: modelContainer,
      scope: scope,
      through: cutoff,
      limit: limit,
      fetchLimit: fetchLimit(forPageSize: limit),
      excluding: excludingVisible ? visibleIds : []
    )
  }

  static func cachedItems(
    in modelContainer: ModelContainer,
    scope: FeedScope,
    through cutoff: Date,
    limit: Int,
    fetchLimit: Int,
    excluding excludedIDs: Set<String> = []
  ) -> [FeedItem] {
    let context = ModelContext(modelContainer)
    let notes: [RTextNote]
    let reposts: [RRepost]

    if case .profile(let publicKey) = scope {
      let targetPublicKey = publicKey
      var noteDescriptor = FetchDescriptor<RTextNote>(
        predicate: #Predicate {
          $0.createdAt <= cutoff && $0.publicKey == targetPublicKey
        },
        sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
      )
      noteDescriptor.fetchLimit = limit

      var repostDescriptor = FetchDescriptor<RRepost>(
        predicate: #Predicate {
          $0.createdAt <= cutoff && $0.publicKey == targetPublicKey
        },
        sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
      )
      repostDescriptor.fetchLimit = limit

      notes = (try? context.fetch(noteDescriptor)) ?? []
      reposts = (try? context.fetch(repostDescriptor)) ?? []
    } else {
      var noteDescriptor = FetchDescriptor<RTextNote>(
        predicate: #Predicate { $0.createdAt <= cutoff },
        sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
      )
      noteDescriptor.fetchLimit = fetchLimit

      var repostDescriptor = FetchDescriptor<RRepost>(
        predicate: #Predicate { $0.createdAt <= cutoff },
        sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
      )
      repostDescriptor.fetchLimit = fetchLimit

      notes = (try? context.fetch(noteDescriptor)) ?? []
      reposts = (try? context.fetch(repostDescriptor)) ?? []
    }

    return
      (notes.map(FeedItem.init(textNote:)) + reposts.compactMap(FeedItem.init(repost:)))
      .sorted(by: Self.sortNewestFirst)
      .filter { scope.accepts($0) }
      .filter { !excludedIDs.contains($0.id) }
      .filter { scope.textNoteFeedScope.matches($0) }
      .prefix(limit)
      .map { $0 }
  }

  static func initialPagePresentation(
    cachedItems: [FeedItem],
    relayItems: [FeedItem],
    visibleLimit: Int,
    bufferLimit: Int,
    includeReplies: Bool = false
  ) -> (visibleItems: [FeedItem], bufferedItems: [FeedItem]) {
    let isEligible: (FeedItem) -> Bool = {
      TextNoteFeedPolicy.accepts(content: $0.content)
        && (includeReplies || $0.repost != nil || !$0.isReply)
    }
    let orderedRelayItems = Self.uniqued(relayItems.filter(isEligible))
      .sorted(by: Self.sortNewestFirst)
    let cachedItems = cachedItems.filter(isEligible)
    let eligibleCachedItems: [FeedItem]
    if let relayFrontier = orderedRelayItems.last {
      eligibleCachedItems = cachedItems.filter {
        $0.createdAtTimestamp >= relayFrontier.createdAtTimestamp
      }
    } else {
      eligibleCachedItems = cachedItems
    }

    let orderedItems = Self.uniqued(eligibleCachedItems + orderedRelayItems)
      .sorted(by: Self.sortNewestFirst)
    let visibleItems = Array(orderedItems.prefix(visibleLimit))
    let bufferedItems = Array(orderedItems.dropFirst(visibleItems.count).prefix(bufferLimit))
    return (visibleItems, bufferedItems)
  }

  private var prefersRelayPagination: Bool {
    if case .profile = scope {
      return true
    }

    return false
  }

  private func fetchLimit(forPageSize limit: Int) -> Int {
    scope == .global ? limit * 8 : max(limit * 24, 240)
  }

  private static func sortNewestFirst(_ lhs: FeedItem, _ rhs: FeedItem) -> Bool {
    if lhs.createdAtTimestamp == rhs.createdAtTimestamp {
      return lhs.id < rhs.id
    }

    return lhs.createdAtTimestamp > rhs.createdAtTimestamp
  }

  private static func belongsAfterVisibleTail(_ candidate: FeedItem, _ tail: FeedItem) -> Bool {
    candidate.createdAtTimestamp < tail.createdAtTimestamp
      || (
        candidate.createdAtTimestamp == tail.createdAtTimestamp
          && candidate.id > tail.id
      )
  }

  private static func uniqued(_ items: [FeedItem]) -> [FeedItem] {
    var seen = Set<String>()
    return items.filter { seen.insert($0.id).inserted }
  }

  private func logDebug(_ message: String) {
    guard debugLoggingEnabled else { return }
    print("HomeFeedController: \(message)")
  }

  private func logOlderPage(
    requestID: Int,
    trigger: String,
    source: String,
    receivedCount: Int,
    uniqueCount: Int,
    alreadyVisibleCount: Int,
    appendLimit: Int,
    appendedCount: Int,
    oldestBefore: Date?,
    oldestAfter: Date?
  ) {
    logDebug(
      "older page#\(requestID) trigger=\(trigger) source=\(source) scope=\(scope.debugDescription) received=\(receivedCount) unique=\(uniqueCount) alreadyVisible=\(alreadyVisibleCount) appendLimit=\(appendLimit) appended=\(appendedCount) oldestBefore=\(Self.debugDate(oldestBefore)) oldestAfter=\(Self.debugDate(oldestAfter))"
    )
  }

  private static func debugDate(_ date: Date?) -> String {
    guard let date else { return "nil" }
    return "\(Int64(date.timeIntervalSince1970))"
  }

  private static func shortID(_ id: String?) -> String {
    guard let id else { return "nil" }
    return String(id.prefix(8))
  }

  deinit {
    let nostrData = nostrData
    let observerID = observerID
    let homeLiveObserverID = homeLiveObserverID
    Task { @MainActor in
      if let observerID {
        nostrData?.removePersistedTextNoteObserver(observerID)
      }
      if let homeLiveObserverID {
        nostrData?.removeHomeLiveCollectionObserver(homeLiveObserverID)
      }
    }
  }
}
