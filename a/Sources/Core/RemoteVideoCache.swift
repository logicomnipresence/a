// a

import AVFoundation
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Plays remote videos through a disk cache that fills while the viewer watches.
///
/// `AVPlayer` keeps no disk cache for progressive files, so a video whose player
/// was released buffers from the network again. Playback is routed through an
/// `AVAssetResourceLoader` that serves the byte ranges AVFoundation asks for
/// from disk when it has them and from the network, storing them, when it does
/// not. Nothing is downloaded that was not played, and a clip that was watched
/// replays and seeks without touching the network.
///
/// Anything unusual falls back to plain streaming of the original URL, which is
/// how every video played before: hosts without byte ranges, unknown lengths,
/// playlists, a file that changed, a disk that cannot be written.
final class RemoteVideoCache: @unchecked Sendable {
  static let shared = RemoteVideoCache(
    directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("a-remote-videos", isDirectory: true)
  )

  static let defaultMaximumTotalByteCount: Int64 = 400 * 1_024 * 1_024
  /// A stored copy older than this is dropped and fetched again, so an edited
  /// file does not stay stale forever.
  static let maximumEntryAge: TimeInterval = 14 * 24 * 60 * 60
  private static let pruneThresholdByteCount: Int64 = 8 * 1_024 * 1_024
  private static let proxySchemePrefix = "a-video-cache-"

  let directory: URL
  let session: URLSession
  let router: RemoteVideoFetchRouter
  private let maximumTotalByteCount: Int64
  private let lock = NSLock()
  private var activeKeys: [String: Int] = [:]
  private var bytesWrittenSincePrune: Int64 = 0
  private var isPruning = false

  init(
    directory: URL,
    maximumTotalByteCount: Int64 = RemoteVideoCache.defaultMaximumTotalByteCount
  ) {
    self.directory = directory
    self.maximumTotalByteCount = maximumTotalByteCount

    let router = RemoteVideoFetchRouter()
    let configuration = URLSessionConfiguration.default
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = 30
    let delegateQueue = OperationQueue()
    delegateQueue.maxConcurrentOperationCount = 1
    delegateQueue.qualityOfService = .userInitiated
    self.router = router
    self.session = URLSession(configuration: configuration, delegate: router, delegateQueue: delegateQueue)
  }

  deinit {
    session.finishTasksAndInvalidate()
  }

  // MARK: - Playback

  /// Only plain HTTP(S) files are cached; playlists are streams, not files.
  static func isCacheable(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
      return false
    }
    return url.pathExtension.lowercased() != "m3u8"
  }

  func makePlayer(for url: URL) -> AVPlayer {
    AVPlayer(playerItem: AVPlayerItem(asset: asset(for: url)))
  }

  /// An asset for `url` that reads through the cache, or a plain one when the
  /// URL is not something the cache can hold.
  func asset(for url: URL) -> AVURLAsset {
    guard Self.isCacheable(url), let proxyURL = Self.proxyURL(for: url) else {
      return AVURLAsset(url: url)
    }
    return CachedVideoAsset(originalURL: url, proxyURL: proxyURL, cache: self)
  }

  /// AVFoundation hands every request for a scheme it does not know to the
  /// resource loader, so the cache plays a copy of the URL under its own scheme.
  static func proxyURL(for url: URL) -> URL? {
    guard isCacheable(url),
      let scheme = url.scheme?.lowercased(),
      var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else {
      return nil
    }
    components.scheme = proxySchemePrefix + scheme
    return components.url
  }

  static func originalURL(from proxyURL: URL) -> URL? {
    guard let scheme = proxyURL.scheme?.lowercased(), scheme.hasPrefix(proxySchemePrefix),
      var components = URLComponents(url: proxyURL, resolvingAgainstBaseURL: false)
    else {
      return nil
    }
    components.scheme = String(scheme.dropFirst(proxySchemePrefix.count))
    return components.url
  }

  // MARK: - Storage

  static func entryKey(for url: URL) -> String {
    SHA256.hash(data: Data(url.absoluteString.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
  }

  func dataURL(forKey key: String) -> URL {
    directory.appendingPathComponent(key).appendingPathExtension("data")
  }

  func metadataURL(forKey key: String) -> URL {
    directory.appendingPathComponent(key).appendingPathExtension("json")
  }

  func removeAll() {
    try? FileManager.default.removeItem(at: directory)
  }

  /// Entries with a loader alive are in use and are never evicted.
  func markActive(_ key: String) {
    lock.withLock { activeKeys[key, default: 0] += 1 }
  }

  func markInactive(_ key: String) {
    lock.withLock {
      guard let count = activeKeys[key] else { return }
      activeKeys[key] = count > 1 ? count - 1 : nil
    }
  }

  func noteBytesWritten(_ byteCount: Int64) {
    let shouldPrune = lock.withLock { () -> Bool in
      bytesWrittenSincePrune += byteCount
      guard bytesWrittenSincePrune >= Self.pruneThresholdByteCount, !isPruning else { return false }
      bytesWrittenSincePrune = 0
      isPruning = true
      return true
    }
    guard shouldPrune else { return }

    DispatchQueue.global(qos: .utility).async { [self] in
      prune()
      lock.withLock { isPruning = false }
    }
  }

  /// Removes the least recently used entries until the cache fits its limit.
  func prune() {
    guard
      let files = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return
    }

    var entries: [(key: String, byteCount: Int64, usedAt: Date)] = []
    var totalByteCount: Int64 = 0
    for file in files where file.pathExtension == "data" {
      let key = file.deletingPathExtension().lastPathComponent
      let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
      // What was stored, not the size of the file: a file written at an offset
      // is as long as its furthest byte, whatever is missing before it.
      let storedByteCount =
        (try? Data(contentsOf: metadataURL(forKey: key)))
        .flatMap { try? JSONDecoder().decode(RemoteVideoMetadata.self, from: $0) }
        .map { $0.ranges.byteCount }
        ?? Int64(values?.fileSize ?? 0)
      totalByteCount += storedByteCount
      entries.append((key, storedByteCount, values?.contentModificationDate ?? .distantPast))
    }

    guard totalByteCount > maximumTotalByteCount else { return }
    let active = lock.withLock { Set(activeKeys.keys) }
    for entry in entries.sorted(by: { $0.usedAt < $1.usedAt })
    where !active.contains(entry.key) && totalByteCount > maximumTotalByteCount
    {
      try? FileManager.default.removeItem(at: dataURL(forKey: entry.key))
      try? FileManager.default.removeItem(at: metadataURL(forKey: entry.key))
      totalByteCount -= entry.byteCount
    }
  }

  static func log(_ message: @autoclosure () -> String) {
    #if DEBUG
      print("[VideoCache] \(message())")
    #endif
  }

  /// An error and every error under it, as `domain code`, for the log.
  static func describe(_ error: Error) -> String {
    var parts: [String] = []
    var pending: [NSError] = [error as NSError]
    while let next = pending.popLast(), parts.count < 6 {
      parts.append("\(next.domain) \(next.code)")
      if let underlying = next.userInfo[NSUnderlyingErrorKey] as? NSError {
        pending.append(underlying)
      }
    }
    return parts.joined(separator: " <- ")
  }
}

/// What is known about a remote file, stored next to its bytes.
struct RemoteVideoMetadata: Codable, Equatable {
  var sourceURL: String
  var contentLength: Int64
  /// A uniform type identifier, which is what AVFoundation expects, not a MIME type.
  var contentTypeIdentifier: String
  /// The server's `ETag` or `Last-Modified`, to notice that the file changed.
  var validator: String?
  var ranges: ByteRangeSet

  static func typeIdentifier(mimeType: String?, pathExtension: String) -> String {
    if let mimeType, let type = UTType(mimeType: mimeType), type.conforms(to: .audiovisualContent) {
      return type.identifier
    }
    // Hosts often send application/octet-stream for video.
    switch pathExtension.lowercased() {
    case "mov": return UTType.quickTimeMovie.identifier
    default: return UTType.mpeg4Movie.identifier
    }
  }
}

/// The asset owns its resource loader: AVFoundation holds a loader's delegate
/// weakly, so the loader lives exactly as long as the asset that reads through it.
final class CachedVideoAsset: AVURLAsset, @unchecked Sendable {
  private let loader: RemoteVideoResourceLoader

  init(originalURL: URL, proxyURL: URL, cache: RemoteVideoCache) {
    loader = RemoteVideoResourceLoader(originalURL: originalURL, cache: cache)
    super.init(url: proxyURL, options: nil)
    resourceLoader.setDelegate(loader, queue: loader.queue)
  }
}

/// Receives every download callback of the cache's session and hands it to the
/// loader that started the task.
final class RemoteVideoFetchRouter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private struct Target {
    weak var loader: RemoteVideoResourceLoader?
  }

  private let lock = NSLock()
  private var targets: [Int: Target] = [:]

  func register(_ loader: RemoteVideoResourceLoader, for task: URLSessionTask) {
    lock.withLock { targets[task.taskIdentifier] = Target(loader: loader) }
  }

  private func loader(for task: URLSessionTask) -> RemoteVideoResourceLoader? {
    lock.withLock { targets[task.taskIdentifier]?.loader }
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    completionHandler(.allow)
    loader(for: dataTask)?.fetchDidReceive(response: response, taskID: dataTask.taskIdentifier)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    loader(for: dataTask)?.fetchDidReceive(data: data, taskID: dataTask.taskIdentifier)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let loader = lock.withLock { targets.removeValue(forKey: task.taskIdentifier)?.loader }
    loader?.fetchDidComplete(taskID: task.taskIdentifier, error: error)
  }
}
