// a

import AVFoundation
import Foundation

/// Answers AVFoundation's requests for one remote video from disk where it can
/// and from the network, storing what arrives, where it cannot.
///
/// AVFoundation asks for byte ranges (first the content information, then data,
/// often several at once, and it cancels the ones it no longer needs). Each
/// request is a `Job` that walks forward through its range: stored bytes are
/// handed over a chunk at a time, a gap starts (or joins) a ranged download.
///
/// Every request this loader cannot serve faithfully is redirected to the
/// original URL, so AVFoundation loads it natively exactly as it did before the
/// cache existed. All state is confined to `queue`.
final class RemoteVideoResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
  let queue: DispatchQueue

  private final class Job {
    let request: AVAssetResourceLoadingRequest
    var nextOffset: Int64
    var endOffset: Int64?
    var isFinished = false
    var isScheduled = false
    var didRespond = false
    var didFillInformation = false

    init(_ request: AVAssetResourceLoadingRequest) {
      self.request = request
      self.nextOffset = request.dataRequest?.requestedOffset ?? 0
    }
  }

  private final class Fetch {
    let task: URLSessionDataTask
    let isProbe: Bool
    var writeOffset: Int64
    var endOffset: Int64
    var isValidated = false
    var isCancelled = false

    init(task: URLSessionDataTask, range: Range<Int64>, isProbe: Bool) {
      self.task = task
      self.isProbe = isProbe
      self.writeOffset = range.lowerBound
      self.endOffset = range.upperBound
    }
  }

  private let originalURL: URL
  private let cache: RemoteVideoCache
  private let entryKey: String
  private let dataURL: URL
  private let metadataURL: URL

  private var metadata: RemoteVideoMetadata?
  private var lastPersistedMetadata: RemoteVideoMetadata?
  private var didLoadStoredMetadata = false
  private var isUnsupported = false
  private var file: FileHandle?
  private var jobs: [Job] = []
  private var fetches: [Fetch] = []
  private var unreportedByteCount: Int64 = 0

  init(originalURL: URL, cache: RemoteVideoCache) {
    let key = RemoteVideoCache.entryKey(for: originalURL)
    self.originalURL = originalURL
    self.cache = cache
    self.entryKey = key
    self.dataURL = cache.dataURL(forKey: key)
    self.metadataURL = cache.metadataURL(forKey: key)
    self.queue = DispatchQueue(label: "a.remote-video-loader.\(key.prefix(8))", qos: .userInitiated)
    super.init()
    cache.markActive(key)
  }

  deinit {
    for fetch in fetches {
      fetch.task.cancel()
    }
    persistMetadata()
    try? file?.close()
    cache.markInactive(entryKey)
  }

  // MARK: - AVAssetResourceLoaderDelegate (called on `queue`)

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
  ) -> Bool {
    guard let url = loadingRequest.request.url,
      RemoteVideoCache.originalURL(from: url) == originalURL
    else {
      return false
    }

    let job = Job(loadingRequest)
    jobs.append(job)
    schedule(job)
    return true
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    didCancel loadingRequest: AVAssetResourceLoadingRequest
  ) {
    guard let job = jobs.first(where: { $0.request === loadingRequest }) else { return }
    job.isFinished = true
    remove(job)
  }

  // MARK: - Download callbacks (hop onto `queue`)

  func fetchDidReceive(response: URLResponse, taskID: Int) {
    queue.async { [self] in
      guard let fetch = activeFetch(for: taskID), !fetch.isCancelled else { return }
      guard let http = response as? HTTPURLResponse else {
        fail(fetch, with: URLError(.badServerResponse))
        return
      }
      if fetch.isProbe {
        validateProbe(http, fetch)
      } else {
        validateRange(http, fetch)
      }
    }
  }

  func fetchDidReceive(data: Data, taskID: Int) {
    queue.async { [self] in
      guard let fetch = activeFetch(for: taskID), fetch.isValidated, !fetch.isCancelled else { return }
      let remaining = fetch.endOffset - fetch.writeOffset
      guard remaining > 0, !data.isEmpty else { return }
      let chunk = Int64(data.count) > remaining ? data.prefix(Int(remaining)) : data

      do {
        let handle = try openFile()
        try handle.seek(toOffset: UInt64(fetch.writeOffset))
        try handle.write(contentsOf: chunk)
      } catch {
        markUnsupported("could not write: \(error)")
        return
      }

      let stored = fetch.writeOffset..<(fetch.writeOffset + Int64(chunk.count))
      metadata?.ranges.insert(stored)
      fetch.writeOffset = stored.upperBound
      unreportedByteCount += Int64(chunk.count)
      scheduleAll()
    }
  }

  func fetchDidComplete(taskID: Int, error: Error?) {
    queue.async { [self] in
      guard let index = fetches.firstIndex(where: { $0.task.taskIdentifier == taskID }) else { return }
      let fetch = fetches.remove(at: index)
      persistMetadata()
      if unreportedByteCount > 0 {
        cache.noteBytesWritten(unreportedByteCount)
        unreportedByteCount = 0
      }

      let wasCancelled = fetch.isCancelled || (error as NSError?)?.code == NSURLErrorCancelled
      if !wasCancelled {
        if let error {
          failJobs(waitingOn: fetch, with: error)
        } else if fetch.isValidated, fetch.writeOffset < fetch.endOffset {
          failJobs(waitingOn: fetch, with: URLError(.networkConnectionLost))
        }
        RemoteVideoCache.log("fetch finished \(fetch.writeOffset) of \(fetch.endOffset) \(originalURL.lastPathComponent)")
      }
      scheduleAll()
    }
  }

  // MARK: - Jobs

  private func schedule(_ job: Job) {
    guard !job.isScheduled, !job.isFinished else { return }
    job.isScheduled = true
    queue.async { [self] in
      job.isScheduled = false
      advance(job)
    }
  }

  private func scheduleAll() {
    for job in jobs {
      schedule(job)
    }
  }

  private func advance(_ job: Job) {
    guard !job.isFinished else { return }
    if job.request.isCancelled || job.request.isFinished {
      job.isFinished = true
      remove(job)
      return
    }
    if isUnsupported {
      fallBack(job)
      return
    }

    if metadata == nil {
      loadStoredMetadata()
    }
    guard let metadata else {
      startProbeIfNeeded()
      return
    }

    if !job.didFillInformation, let information = job.request.contentInformationRequest {
      information.contentType = metadata.contentTypeIdentifier
      information.contentLength = metadata.contentLength
      information.isByteRangeAccessSupported = true
    }
    job.didFillInformation = true

    guard let dataRequest = job.request.dataRequest else {
      finish(job)
      return
    }

    let length = metadata.contentLength
    let start = dataRequest.requestedOffset
    let requested = Int64(dataRequest.requestedLength)
    let end = (dataRequest.requestsAllDataToEndOfResource || requested >= length - start) ? length : start + requested
    job.endOffset = end
    guard job.nextOffset < end else {
      finish(job)
      return
    }

    let plan = RemoteVideoServingPlan.next(
      offset: job.nextOffset,
      limit: end,
      contentLength: length,
      stored: metadata.ranges,
      // A download that has not answered yet still claims its range, or two
      // readers at the same offset would each start one.
      inFlight: fetches.filter { !$0.isCancelled }.map { $0.writeOffset..<$0.endOffset }
    )
    switch plan {
    case .serve(let range):
      serve(range, to: job, dataRequest: dataRequest)
    case .wait:
      break
    case .fetch(let range):
      startFetch(range, isProbe: false)
    }
  }

  private func serve(_ range: Range<Int64>, to job: Job, dataRequest: AVAssetResourceLoadingDataRequest) {
    do {
      let data = try readStoredBytes(range)
      dataRequest.respond(with: data)
      job.didRespond = true
      job.nextOffset = range.lowerBound + Int64(data.count)
      schedule(job)
    } catch {
      // The stored bytes cannot be read back, so they are not trusted. Fetching
      // them again could repeat forever on a failing disk; stream instead and
      // let the next asset for this URL start from nothing.
      markUnsupported("stored bytes unreadable: \(error)", discardingStoredEntry: true)
    }
  }

  private func finish(_ job: Job) {
    guard !job.isFinished else { return }
    job.isFinished = true
    job.request.finishLoading()
    remove(job)
  }

  private func fail(_ job: Job, with error: Error) {
    guard !job.isFinished else { return }
    RemoteVideoCache.log("request failed \(RemoteVideoCache.describe(error)) \(originalURL.lastPathComponent)")
    job.isFinished = true
    job.request.finishLoading(with: error)
    remove(job)
  }

  /// Hands the request back to AVFoundation as a plain load of the original
  /// URL. Once bytes were handed over that is no longer possible mid-request.
  private func fallBack(_ job: Job) {
    guard !job.isFinished else { return }
    if job.didRespond {
      fail(job, with: URLError(.cannotParseResponse))
      return
    }
    job.isFinished = true
    job.request.redirect = URLRequest(url: originalURL)
    job.request.response = HTTPURLResponse(
      url: originalURL,
      statusCode: 302,
      httpVersion: nil,
      headerFields: nil
    )
    job.request.finishLoading()
    remove(job)
  }

  private func remove(_ job: Job) {
    jobs.removeAll { $0 === job }
    cancelUnneededFetches()
  }

  private func failJobs(waitingOn fetch: Fetch, with error: Error) {
    for job in jobs where !job.isFinished {
      let waits = fetch.isProbe || (job.nextOffset >= fetch.writeOffset && job.nextOffset < fetch.endOffset)
      if waits {
        fail(job, with: error)
      }
    }
  }

  // MARK: - Downloads

  private func activeFetch(for taskID: Int) -> Fetch? {
    fetches.first(where: { $0.task.taskIdentifier == taskID })
  }

  private func startProbeIfNeeded() {
    guard !fetches.contains(where: { $0.isProbe }) else { return }
    startFetch(0..<RemoteVideoServingPlan.minimumFetchByteCount, isProbe: true)
  }

  private func startFetch(_ range: Range<Int64>, isProbe: Bool) {
    var request = URLRequest(url: originalURL)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
    // A compressed body would not line up with the byte offsets being stored.
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

    let task = cache.session.dataTask(with: request)
    fetches.append(Fetch(task: task, range: range, isProbe: isProbe))
    cache.router.register(self, for: task)
    RemoteVideoCache.log("fetch \(isProbe ? "probe " : "")\(range.lowerBound)..<\(range.upperBound) \(originalURL.lastPathComponent)")
    task.resume()
  }

  private func cancelUnneededFetches() {
    for fetch in fetches where !fetch.isCancelled {
      let isNeeded = jobs.contains { job in
        guard !job.isFinished else { return false }
        if fetch.isProbe { return true }
        return job.nextOffset < fetch.endOffset && (job.endOffset ?? .max) > fetch.writeOffset
      }
      if !isNeeded {
        fetch.isCancelled = true
        fetch.task.cancel()
      }
    }
  }

  private func fail(_ fetch: Fetch, with error: Error) {
    fetch.isCancelled = true
    fetch.task.cancel()
    failJobs(waitingOn: fetch, with: error)
  }

  private func validateProbe(_ http: HTTPURLResponse, _ fetch: Fetch) {
    if http.statusCode == 206,
      let header = http.value(forHTTPHeaderField: "Content-Range").flatMap(ContentRangeHeader.init),
      header.range.lowerBound == 0,
      let total = header.total
    {
      fetch.isValidated = true
      fetch.endOffset = min(fetch.endOffset, header.range.upperBound)
      metadata = RemoteVideoMetadata(
        sourceURL: originalURL.absoluteString,
        contentLength: total,
        contentTypeIdentifier: RemoteVideoMetadata.typeIdentifier(
          mimeType: http.mimeType,
          pathExtension: originalURL.pathExtension
        ),
        validator: Self.validator(of: http),
        ranges: ByteRangeSet()
      )
      RemoteVideoCache.log("probe ok length=\(total) type=\(metadata?.contentTypeIdentifier ?? "-") \(originalURL.lastPathComponent)")
      scheduleAll()
    } else if (200..<300).contains(http.statusCode) {
      // The host ignores Range, so there is nothing to cache by ranges.
      markUnsupported("host answered \(http.statusCode) to a range request")
    } else {
      fail(fetch, with: URLError(.badServerResponse))
    }
  }

  private func validateRange(_ http: HTTPURLResponse, _ fetch: Fetch) {
    guard let metadata else {
      fail(fetch, with: URLError(.badServerResponse))
      return
    }
    guard http.statusCode == 206,
      let header = http.value(forHTTPHeaderField: "Content-Range").flatMap(ContentRangeHeader.init),
      header.range.lowerBound == fetch.writeOffset,
      header.total == metadata.contentLength
    else {
      if (200..<300).contains(http.statusCode) {
        markUnsupported("unexpected \(http.statusCode) for a stored file", discardingStoredEntry: true)
      } else {
        fail(fetch, with: URLError(.badServerResponse))
      }
      return
    }
    if let stored = metadata.validator, let current = Self.validator(of: http), stored != current {
      markUnsupported("file changed on the server", discardingStoredEntry: true)
      return
    }
    fetch.isValidated = true
    fetch.endOffset = min(fetch.endOffset, header.range.upperBound)
  }

  private static func validator(of response: HTTPURLResponse) -> String? {
    response.value(forHTTPHeaderField: "ETag") ?? response.value(forHTTPHeaderField: "Last-Modified")
  }

  /// This loader stops caching: what it has not answered yet is handed back to
  /// AVFoundation to load natively. A changed file is also forgotten, so the
  /// next asset for the URL starts clean.
  private func markUnsupported(_ reason: String, discardingStoredEntry: Bool = false) {
    RemoteVideoCache.log("falling back to plain streaming: \(reason) \(originalURL.lastPathComponent)")
    isUnsupported = true
    for fetch in fetches where !fetch.isCancelled {
      fetch.isCancelled = true
      fetch.task.cancel()
    }
    if discardingStoredEntry {
      try? file?.close()
      file = nil
      metadata = nil
      lastPersistedMetadata = nil
      try? FileManager.default.removeItem(at: dataURL)
      try? FileManager.default.removeItem(at: metadataURL)
    }
    for job in jobs {
      fallBack(job)
    }
  }

  // MARK: - Storage

  private func openFile() throws -> FileHandle {
    if let file { return file }
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: cache.directory, withIntermediateDirectories: true)
    if !fileManager.fileExists(atPath: dataURL.path) {
      guard fileManager.createFile(atPath: dataURL.path, contents: nil) else {
        throw CocoaError(.fileWriteUnknown)
      }
    }
    let handle = try FileHandle(forUpdating: dataURL)
    file = handle
    return handle
  }

  private func readStoredBytes(_ range: Range<Int64>) throws -> Data {
    let expected = Int(range.upperBound - range.lowerBound)
    let handle = try openFile()
    try handle.seek(toOffset: UInt64(range.lowerBound))
    guard let data = try handle.read(upToCount: expected), data.count == expected else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return data
  }

  /// Picks up what an earlier asset for this URL left on disk, as long as it is
  /// recent and its bytes are really there.
  private func loadStoredMetadata() {
    guard !didLoadStoredMetadata else { return }
    didLoadStoredMetadata = true

    let fileManager = FileManager.default
    guard let data = try? Data(contentsOf: metadataURL),
      var stored = try? JSONDecoder().decode(RemoteVideoMetadata.self, from: data),
      stored.sourceURL == originalURL.absoluteString,
      stored.contentLength > 0,
      let storedAt = (try? fileManager.attributesOfItem(atPath: metadataURL.path))?[.modificationDate] as? Date,
      Date().timeIntervalSince(storedAt) < RemoteVideoCache.maximumEntryAge
    else {
      return
    }

    let fileSize = ((try? fileManager.attributesOfItem(atPath: dataURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
    stored.ranges.clamp(to: min(stored.contentLength, fileSize))
    metadata = stored
    lastPersistedMetadata = stored
    // Opening a video counts as using it, so recently watched ones are evicted last.
    try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: dataURL.path)
    RemoteVideoCache.log("stored copy \(stored.ranges.byteCount) of \(stored.contentLength) bytes \(originalURL.lastPathComponent)")
  }

  private func persistMetadata() {
    guard let metadata, metadata != lastPersistedMetadata else { return }
    do {
      // The bytes are on disk before the ranges that vouch for them.
      try file?.synchronize()
      try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
      try JSONEncoder().encode(metadata).write(to: metadataURL, options: .atomic)
      lastPersistedMetadata = metadata
    } catch {
      RemoteVideoCache.log("could not store metadata: \(error)")
    }
  }
}
