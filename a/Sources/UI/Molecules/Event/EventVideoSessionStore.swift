// a

import AVFoundation
import Foundation
import Network

/// What a viewer left behind in a video, kept per video URL so coming back to a
/// post (from a comment thread, a profile, full screen) continues from the same
/// minute instead of starting over, and one sound preference for every video.
///
/// Three things are remembered, from cheapest to most expensive:
/// - the position (small, long lived);
/// - a few paused players, so the same frame is on screen immediately;
/// - the bytes, through `RemoteVideoCache`, once a player was released.
@MainActor
final class EventVideoSessionStore {
  static let shared = EventVideoSessionStore()

  static let parkedPlayerLimit = 2
  static let snapshotLimit = 64
  /// How much of a prepared video is buffered ahead: enough to start on a
  /// ready frame and play through the first seconds, not the whole file.
  static let preparedBufferDuration: TimeInterval = 4

  /// One switch for every video, as in the other big feeds: unmute a video and
  /// the next ones play with sound until someone mutes again. It starts muted
  /// each launch.
  var prefersSound = false

  private var positions: [URL: Double] = [:]
  private var positionOrder: [URL] = []
  private var parkedPlayers: [(url: URL, player: AVPlayer)] = []
  private var prepared: (url: URL, player: AVPlayer, readiness: NSKeyValueObservation?)?
  private let pathMonitor: NWPathMonitor = {
    let monitor = NWPathMonitor()
    monitor.start(queue: DispatchQueue(label: "a.video-prefetch.path"))
    return monitor
  }()

  /// Whether a video was playing when the viewer moved to another screen that
  /// shows the same video.
  enum PlaybackIntent: Equatable {
    case playing
    case paused
  }

  private var handoffProviders: [URL: (token: UUID, provider: () -> PlaybackIntent)] = [:]
  private var handoffIntents: [URL: PlaybackIntent] = [:]

  init() {}

  /// A surface showing `url` (a reel page) offers to hand its player over. The
  /// provider parks the player, so the next surface takes the same frame and
  /// position, and says whether it was playing.
  func registerHandoff(for url: URL, token: UUID, provider: @escaping () -> PlaybackIntent) {
    handoffProviders[url] = (token, provider)
  }

  func unregisterHandoff(for url: URL, token: UUID) {
    guard handoffProviders[url]?.token == token else { return }
    handoffProviders[url] = nil
  }

  /// Called right before navigating to another screen of the same video (the
  /// post's thread), so that screen continues it without a jump: the player
  /// is parked now, before the new screen appears, rather than when the old
  /// one disappears after the transition.
  func handOff(_ url: URL) {
    guard let entry = handoffProviders[url] else { return }
    handoffIntents[url] = entry.provider()
  }

  /// What the previous screen was doing with `url`, once.
  func takeHandoffIntent(for url: URL) -> PlaybackIntent? {
    handoffIntents.removeValue(forKey: url)
  }

  /// Loads the beginning of the video the viewer is most likely to watch next
  /// (the next page of a reel) into a paused, muted player, so swiping to it
  /// starts on a ready frame. One video at a time: preparing another releases
  /// the previous one. Skipped in Low Data Mode and offline. The bytes it reads
  /// go through `RemoteVideoCache` like any playback. Callers decide whether
  /// attachments may load at all.
  func prepare(_ url: URL) {
    guard prepared?.url != url else { return }
    releasePrepared()
    guard !parkedPlayers.contains(where: { $0.url == url }) else { return }

    let path = pathMonitor.currentPath
    guard path.status == .satisfied, !path.isConstrained else { return }

    let player = RemoteVideoCache.shared.makePlayer(for: url)
    player.isMuted = true
    player.currentItem?.preferredForwardBufferDuration = Self.preparedBufferDuration
    // Prerolling fills the decoders once the item can play; it is a request to
    // buffer, not to play, so the player stays paused.
    let readiness = player.currentItem?.observe(\.status, options: [.initial, .new]) {
      [weak self, weak player] item, _ in
      switch item.status {
      case .readyToPlay:
        DispatchQueue.main.async {
          guard let player, player.rate == 0 else { return }
          player.preroll(atRate: 1)
        }
      case .failed:
        // The next video does not play: it is checked before the viewer gets
        // there, and a permanent failure takes it out of the list ahead.
        let error = item.error
        Task { @MainActor in
          if let error {
            VideoPlayabilityStore.shared.recordFailure(error, for: url)
          }
          if self?.prepared?.url == url {
            self?.releasePrepared()
          }
        }
      default:
        break
      }
    }
    prepared = (url, player, readiness)
  }

  /// Stops buffering the prepared video, when the reel closes.
  func releasePrepared() {
    guard let prepared else { return }
    prepared.readiness?.invalidate()
    discard(prepared.player)
    self.prepared = nil
  }

  func position(for url: URL) -> Double? {
    positions[url]
  }

  /// A nil position forgets the video's place, so it starts from the beginning.
  func setPosition(_ position: Double?, for url: URL) {
    positionOrder.removeAll { $0 == url }
    guard let position else {
      positions[url] = nil
      return
    }
    positions[url] = position
    positionOrder.append(url)
    while positionOrder.count > Self.snapshotLimit {
      positions[positionOrder.removeFirst()] = nil
    }
  }

  /// Keeps a paused player for the next appearance of `url`; the oldest parked
  /// player is released when there are too many.
  func park(_ player: AVPlayer, position: Double?, for url: URL) {
    setPosition(position, for: url)

    if let index = parkedPlayers.firstIndex(where: { $0.url == url }) {
      let previous = parkedPlayers.remove(at: index).player
      if previous !== player { discard(previous) }
    }
    parkedPlayers.append((url, player))
    while parkedPlayers.count > Self.parkedPlayerLimit {
      discard(parkedPlayers.removeFirst().player)
    }
  }

  /// Hands the parked player for `url` to whoever is showing it now.
  func takeParkedPlayer(for url: URL) -> AVPlayer? {
    if let prepared, prepared.url == url {
      prepared.readiness?.invalidate()
      self.prepared = nil
      // Watching now: back to the system's own buffering.
      prepared.player.currentItem?.preferredForwardBufferDuration = 0
      return prepared.player
    }
    guard let index = parkedPlayers.firstIndex(where: { $0.url == url }) else { return nil }
    return parkedPlayers.remove(at: index).player
  }

  /// Players hold decoders and buffered media; positions and preferences are
  /// tiny and stay.
  func releaseParkedPlayers() {
    for entry in parkedPlayers {
      discard(entry.player)
    }
    parkedPlayers.removeAll()
    releasePrepared()
  }

  func removeAll() {
    releaseParkedPlayers()
    positions.removeAll()
    positionOrder.removeAll()
  }

  /// Where `player` is, or nil when it is at the start or has finished, so a
  /// video that was watched to the end replays from the beginning.
  static func resumablePosition(of player: AVPlayer) -> Double? {
    let seconds = player.currentTime().seconds
    guard seconds.isFinite, seconds > 0.5 else { return nil }
    if let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0,
      seconds >= duration - 0.25
    {
      return nil
    }
    return seconds
  }

  private func discard(_ player: AVPlayer) {
    player.pause()
    player.replaceCurrentItem(with: nil)
  }
}
