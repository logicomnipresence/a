// a

import Kingfisher
import SwiftUI
import UIKit
import WebKit

// MARK: - YouTube links

/// A YouTube video linked from a note: watch, youtu.be, shorts, live, embed
/// and music links, with an optional start time (`t=` / `start=`).
struct YouTubeEmbed: Hashable, Sendable {
  let videoID: String
  let startSeconds: Int?
  let isShort: Bool
  /// The link as written, opened when the user leaves for YouTube.
  let sourceURL: URL

  init?(url: URL) {
    guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      var host = url.host?.lowercased()
    else { return nil }
    for prefix in ["www.", "m.", "music."] where host.hasPrefix(prefix) {
      host.removeFirst(prefix.count)
    }

    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    let query = components?.queryItems ?? []
    let path = url.pathComponents.filter { $0 != "/" }
    var candidate: String?
    var isShort = false

    switch host {
    case "youtu.be":
      candidate = path.first
    case "youtube.com", "youtube-nocookie.com":
      if path.first == "watch" {
        candidate = query.first { $0.name == "v" }?.value
      } else if path.count >= 2, ["shorts", "live", "embed", "v"].contains(path[0]) {
        candidate = path[1]
        isShort = path[0] == "shorts"
      }
    default:
      return nil
    }

    guard let videoID = candidate, Self.isValidVideoID(videoID) else { return nil }
    self.videoID = videoID
    self.isShort = isShort
    self.sourceURL = url
    self.startSeconds = query.first { ["t", "start"].contains($0.name) }?.value
      .flatMap(Self.seconds(fromTimestamp:))
  }

  /// YouTube ids are 11 characters of `[A-Za-z0-9_-]`.
  static func isValidVideoID(_ id: String) -> Bool {
    id.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
  }

  /// `90`, `90s`, `1m30s` or `1h2m3s` → seconds.
  static func seconds(fromTimestamp text: String) -> Int? {
    if let plain = Int(text) { return plain > 0 ? plain : nil }
    var total = 0
    var number = ""
    for character in text.lowercased() {
      if character.isNumber {
        number.append(character)
        continue
      }
      guard let value = Int(number) else { return nil }
      switch character {
      case "h": total += value * 3600
      case "m": total += value * 60
      case "s": total += value
      default: return nil
      }
      number = ""
    }
    guard number.isEmpty, total > 0 else { return nil }
    return total
  }

  var thumbnailURL: URL {
    URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")!
  }

  /// The privacy-enhanced player, started by the user's tap.
  var playerURL: URL {
    var components = URLComponents(string: "https://www.youtube-nocookie.com/embed/\(videoID)")!
    var items = [
      URLQueryItem(name: "playsinline", value: "1"),
      URLQueryItem(name: "autoplay", value: "1"),
      URLQueryItem(name: "rel", value: "0"),
    ]
    if let startSeconds { items.append(URLQueryItem(name: "start", value: String(startSeconds))) }
    components.queryItems = items
    return components.url!
  }

  var aspectRatio: CGFloat {
    isShort ? 9 / 16 : 16 / 9
  }

  /// YouTube asks apps that embed its player in a web view to identify
  /// themselves with an `https://<bundle id>` referrer; without one the
  /// player refuses to start (error 153).
  static var embedderOrigin: URL {
    URL(string: "https://\((Bundle.main.bundleIdentifier ?? "app").lowercased())")!
  }

  var iframeHTML: String {
    """
    <!DOCTYPE html>
    <html><head>
    <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
    <style>html,body{margin:0;padding:0;height:100%;background:#000;overflow:hidden}
    iframe{position:absolute;inset:0;width:100%;height:100%;border:0}</style>
    </head><body>
    <iframe src="\(playerURL.absoluteString)" title="YouTube video player"
      allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
      referrerpolicy="strict-origin-when-cross-origin" allowfullscreen></iframe>
    </body></html>
    """
  }
}

// MARK: - Player

/// A YouTube video in a note: a native thumbnail with a play button, replaced
/// by YouTube's player when tapped. Feeds stay light because no web view
/// exists until the user asks for one.
struct YouTubeEventPlayer: View {
  let embed: YouTubeEmbed

  @EnvironmentObject private var coordinator: Coordinator
  @Environment(\.openURL) private var openURL
  @State private var isPlaying = false

  var body: some View {
    // The shape comes from the video, never from the thumbnail (YouTube's
    // thumbnails are 4:3 with the video letterboxed inside).
    Color.black
      .aspectRatio(embed.aspectRatio, contentMode: .fit)
      .overlay { content }
      .clipped()
      .frame(maxWidth: embed.isShort ? 280 : .infinity)
      .frame(maxWidth: .infinity, alignment: .leading)
      .clipShape(RoundedRectangle(cornerRadius: 12))
      .overlay {
        RoundedRectangle(cornerRadius: 12)
          .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
      }
      .contextMenu {
        Button("Open in YouTube", systemImage: "arrow.up.right.square") {
          openURL(embed.sourceURL)
        }
        ShareLink(item: embed.sourceURL)
      }
      .accessibilityAction(named: "Open in YouTube") {
        openURL(embed.sourceURL)
      }
  }

  @ViewBuilder
  private var content: some View {
    ZStack {
      if isPlaying {
        YouTubeWebPlayer(embed: embed) { url in
          openURL(url)
        }
      } else {
        Button {
          isPlaying = true
        } label: {
          poster
        }
        .buttonStyle(.plain)
        .accessibilityLabel(embed.isShort ? "YouTube Short" : "YouTube video")
        .accessibilityHint("Plays the video")
      }
    }
  }

  private var poster: some View {
    ZStack {
      Color.black
      // "Ask First" keeps remote media, thumbnails included, until a tap.
      if coordinator.selectedAttachmentLoadingMode == .automatically {
        Color.clear
          .overlay {
            KFImage(embed.thumbnailURL)
              .resizable()
              .scaledToFill()
          }
          .clipped()
          .accessibilityHidden(true)
      }
      Image(systemName: "play.fill")
        .font(.title2.weight(.semibold))
        .foregroundStyle(.white)
        .frame(width: 64, height: 44)
        .background(Color.red, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }
    .overlay(alignment: .bottomLeading) {
      Label("YouTube", systemImage: "play.rectangle.fill")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.black.opacity(0.55), in: Capsule())
        .padding(8)
        .accessibilityHidden(true)
    }
    .contentShape(Rectangle())
  }
}

/// YouTube's embed player. SwiftUI has no web view, so WKWebView is wrapped;
/// navigation stays inside the player and links out (logo, title, "Watch on
/// YouTube") open outside the app.
private struct YouTubeWebPlayer: UIViewRepresentable {
  let embed: YouTubeEmbed
  let openExternally: (URL) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(openExternally: openExternally)
  }

  func makeUIView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.allowsInlineMediaPlayback = true
    configuration.allowsPictureInPictureMediaPlayback = true
    // The tap on the poster is the user's request to play.
    configuration.mediaTypesRequiringUserActionForPlayback = []
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.navigationDelegate = context.coordinator
    webView.uiDelegate = context.coordinator
    webView.scrollView.isScrollEnabled = false
    webView.scrollView.bounces = false
    webView.scrollView.contentInsetAdjustmentBehavior = .never
    webView.isOpaque = false
    webView.backgroundColor = .black
    webView.allowsLinkPreview = false
    return webView
  }

  func updateUIView(_ webView: WKWebView, context: Context) {
    context.coordinator.openExternally = openExternally
    guard context.coordinator.loadedVideoID != embed.videoID else { return }
    context.coordinator.loadedVideoID = embed.videoID
    webView.loadHTMLString(embed.iframeHTML, baseURL: YouTubeEmbed.embedderOrigin)
  }

  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    var loadedVideoID: String?
    var openExternally: (URL) -> Void

    init(openExternally: @escaping (URL) -> Void) {
      self.openExternally = openExternally
    }

    func webView(
      _ webView: WKWebView,
      decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      // The player's own frame and its resources load freely; only the page
      // itself leaving the player is sent outside.
      guard navigationAction.targetFrame?.isMainFrame == true,
        navigationAction.navigationType == .linkActivated,
        let url = navigationAction.request.url
      else {
        decisionHandler(.allow)
        return
      }
      decisionHandler(.cancel)
      openExternally(url)
    }

    /// Links that ask for a new window ("Watch on YouTube").
    func webView(
      _ webView: WKWebView,
      createWebViewWith configuration: WKWebViewConfiguration,
      for navigationAction: WKNavigationAction,
      windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
      if let url = navigationAction.request.url { openExternally(url) }
      return nil
    }
  }
}
