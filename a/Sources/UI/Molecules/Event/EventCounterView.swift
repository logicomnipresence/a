// a

import SwiftUI

struct NewPostsCounterButton: View {
  let count: Int
  /// Tap: the next batch of posts.
  let action: () -> Void
  /// Touch and hold: every waiting post.
  var loadAllAction: (() -> Void)? = nil

  /// The button would also report the release of a hold as a tap.
  @State private var lastHoldDate: Date?
  @State private var holdCount = 0

  var body: some View {
    Button {
      if let lastHoldDate, Date().timeIntervalSince(lastHoldDate) < 1 {
        self.lastHoldDate = nil
        return
      }
      action()
    } label: {
      HStack(spacing: 7) {
        Text(displayCount)
          .monospacedDigit()
          .contentTransition(.numericText(value: Double(count)))

        Image(systemName: "arrow.up")
          .font(.system(size: 13, weight: .bold))
          .symbolRenderingMode(.hierarchical)
      }
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(Color.accentColor)
      .frame(minWidth: 58, minHeight: 36)
      .padding(.horizontal, 4)
      .background(.ultraThinMaterial, in: Capsule())
      .overlay {
        Capsule()
          .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
      }
      .shadow(color: Color.black.opacity(0.12), radius: 10, y: 5)
      .contentShape(Capsule())
      .animation(.spring(response: 0.24, dampingFraction: 0.86), value: count)
    }
    .buttonStyle(.plain)
    .simultaneousGesture(
      LongPressGesture(minimumDuration: 0.45).onEnded { _ in
        guard let loadAllAction else { return }
        lastHoldDate = Date()
        holdCount += 1
        loadAllAction()
      }
    )
    .sensoryFeedback(.impact(weight: .medium), trigger: holdCount)
    .frame(minHeight: 44)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityHint(loadAllAction == nil ? "Shows the newest posts" : "Shows the next posts. Touch and hold to show all.")
    .accessibilityAction(named: "Show All New Posts") {
      loadAllAction?()
    }
  }

  private var displayCount: String {
    count > 99 ? "99+" : "\(count)"
  }

  private var accessibilityLabel: String {
    if count > 99 {
      return "More than 99 new posts"
    }

    if count == 1 {
      return "1 new post"
    }

    return "\(count) new posts"
  }
}

#Preview {
  VStack(spacing: 18) {
    NewPostsCounterButton(count: 7) {}
    NewPostsCounterButton(count: 42) {}
    NewPostsCounterButton(count: 100) {}
  }
  .padding()
  .background(Color(uiColor: .systemGroupedBackground))
}
