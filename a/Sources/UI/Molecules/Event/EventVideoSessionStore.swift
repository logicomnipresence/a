// a

import AVFoundation
import Foundation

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

  /// One switch for every video, as in the other big feeds: unmute a video and
  /// the next ones play with sound until someone mutes again. It starts muted
  /// each launch.
  var prefersSound = false

  private var positions: [URL: Double] = [:]
  private var positionOrder: [URL] = []
  private var parkedPlayers: [(url: URL, player: AVPlayer)] = []

  init() {}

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
