// a

import Combine
import Foundation
import SwiftData

enum FeedOlderPageState: Equatable {
  case available
  case loading
  case reachedEnd
  case hidden
}

enum HomeLatestRefreshOutcome: Equatable {
  case updated(newerCount: Int)
  case upToDate
  /// Posts were waiting and the relays returned none; the feed and the
  /// counter are kept.
  case failed
  case unavailable
}

@MainActor
final class HomeFeedController: ObservableObject {
  private(set) var modelContainer: ModelContainer?
  private(set) weak var nostrData: NostrData?

  @Published private(set) var visibleItems: [FeedItem] = []
  @Published private(set) var pendingNewerCount = 0
  @Published private(set) var isLoadingOlder = false
  @Published private(set) var isLoadingNewer = false
  @Published private(set) var hasReachedOlderEnd = false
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

  let initialPageSize = 12
  private let memoryWarningVisibleItemLimit = 8
  private let olderPresentationBatchSize = 20
  private let olderPrefetchPageSize = 20
  private let relayFetchPageSize = 20
  private let latestRelayFetchPageSize = 24
  private let maximumPendingNewerNotes = 100
  private let maximumAutomaticBoundaryAdvances = 1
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
      return isLoadingOlder ? .loading : .available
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
    visibleItems.removeAll()
    visibleIds.removeAll()
    clearPendingNewer()
    olderCursor = nil
    clearOlderBuffer()
    isLoadingOlder = false
    isLoadingNewer = false
    hasReachedOlderEnd = false
    nostrData?.resetHomeLiveCollection(collecting: true)
    if bootstrapImmediately {
      bootstrap()
    }
  }

  func resetForIdentityChange() {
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

  @discardableResult
  func refreshToLatest() async -> HomeLatestRefreshOutcome {
    guard !isLoadingNewer else { return .unavailable }
    guard let nostrData else { return .unavailable }
    guard isViewportActive else { return .unavailable }

    isLoadingNewer = true
    defer { isLoadingNewer = false }
    let generation = feedGeneration
    let requestedScope = scope
    let previouslyVisibleIDs = visibleIds
    let previousNewestTimestamp = visibleItems.first?.createdAtTimestamp
    let hadPendingNewer = pendingNewerCount > 0
    nostrData.beginHomeLatestRefresh()

    let page = await nostrData.fetchLatestFeedPage(
      scope: requestedScope,
      limit: latestRelayFetchPageSize
    )

    guard generation == feedGeneration, requestedScope == scope else {
      return .unavailable
    }
    guard isViewportActive else {
      nostrData.failHomeLatestRefresh()
      return .unavailable
    }

    // The posts the counter promised are already cached: they join the page,
    // so they show even when the relays answer slowly or not at all.
    let pageItems = Self.uniqued(page.items + cachedPendingNewerItems())
      .sorted(by: Self.sortNewestFirst)
    guard let committedItems = nostrData.completeHomeLatestRefresh(pageItems: pageItems) else {
      logDebug("latest refresh failed scope=\(scope.debugDescription) pending=\(pendingNewerCount)")
      return .failed
    }
    let newerCount = committedItems.reduce(into: 0) { count, item in
      guard !previouslyVisibleIDs.contains(item.id) else { return }
      guard let previousNewestTimestamp else {
        count += 1
        return
      }
      if item.createdAtTimestamp >= previousNewestTimestamp {
        count += 1
      }
    }

    guard !committedItems.isEmpty else {
      // Nothing came back although posts were promised: keep the counter.
      if hadPendingNewer {
        logDebug("latest refresh empty with pending=\(pendingNewerCount) scope=\(scope.debugDescription)")
        return .failed
      }
      clearPendingNewer()
      logDebug("latest refresh completed scope=\(scope.debugDescription) newer=0 received=0")
      return .upToDate
    }
    clearPendingNewer()
    let latestItems = Array(
      Self.uniqued(committedItems + visibleItems)
        .sorted(by: Self.sortNewestFirst)
        .prefix(initialPageSize)
    )

    feedGeneration += 1
    visibleItems = latestItems
    visibleIds = Set(latestItems.map(\.id))
    olderCursor = latestItems.last.map {
      FeedCursor(until: max(0, $0.createdAtTimestamp - 1))
    }
    clearOlderBuffer()
    isLoadingOlder = false
    hasReachedOlderEnd = false

    if let newest = latestItems.first?.createdAt {
      nostrData.updateLastSeenDate(to: newest)
    }

    logDebug(
      "latest refresh completed scope=\(scope.debugDescription) newer=\(newerCount) received=\(committedItems.count)"
    )
    // After promising new posts, never answer "nothing new": the feed was
    // rebuilt from the latest page either way.
    return newerCount > 0 || hadPendingNewer ? .updated(newerCount: newerCount) : .upToDate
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

  func loadOlder(
    trigger: String = "manual",
    automaticBoundaryAdvanceCount: Int = 0
  ) {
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
          generation: generation,
          requestID: requestID,
          trigger: trigger,
          automaticBoundaryAdvanceCount: automaticBoundaryAdvanceCount
        )
      }
    }
  }

  private func finishOlderLoad(
    page: FeedPage<FeedItem>,
    generation: Int,
    requestID: Int,
    trigger: String,
    automaticBoundaryAdvanceCount: Int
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

    logDebug(
      "older boundary advance request#\(requestID) received=\(page.items.count) unique=\(uniqueItems.count) visible=0 scope=\(scope.debugDescription)"
    )
    isLoadingOlder = false
    guard automaticBoundaryAdvanceCount < maximumAutomaticBoundaryAdvances else {
      logDebug(
        "older boundary advance paused request#\(requestID) reason=automatic-limit scope=\(scope.debugDescription)"
      )
      return
    }
    loadOlder(
      trigger: "boundary-advance",
      automaticBoundaryAdvanceCount: automaticBoundaryAdvanceCount + 1
    )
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

  private func updatePendingNewerCount() {
    pendingNewerCount = min(
      max(pendingNewerIds.count, admissionPendingCount),
      maximumPendingNewerNotes
    )
  }

  /// The waiting posts the counter shows, read back from the cache with the
  /// same scope rules as every other cached row.
  private func cachedPendingNewerItems() -> [FeedItem] {
    guard let modelContainer, !pendingNewerIds.isEmpty else { return [] }
    return Self.cachedItems(in: modelContainer, scope: scope, ids: pendingNewerIds)
  }

  static func cachedItems(
    in modelContainer: ModelContainer,
    scope: FeedScope,
    ids: Set<String>
  ) -> [FeedItem] {
    guard !ids.isEmpty else { return [] }
    let context = ModelContext(modelContainer)
    let notes = (try? context.fetch(
      FetchDescriptor<RTextNote>(predicate: #Predicate { ids.contains($0.eventId) })
    )) ?? []
    let reposts = (try? context.fetch(
      FetchDescriptor<RRepost>(predicate: #Predicate { ids.contains($0.eventId) })
    )) ?? []

    return (notes.map(FeedItem.init(textNote:)) + reposts.compactMap(FeedItem.init(repost:)))
      .filter { ids.contains($0.id) }
      .filter { scope.accepts($0) && scope.textNoteFeedScope.matches($0) }
      .sorted(by: Self.sortNewestFirst)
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
