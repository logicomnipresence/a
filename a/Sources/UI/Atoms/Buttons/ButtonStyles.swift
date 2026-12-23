// a

import SwiftUI

/// A text action in a status, placeholder, or content card.
struct InlineActionButtonStyle: ButtonStyle {
  var font: Font = .subheadline
  /// Takes only the height of its label, so it sits as close to its text as
  /// any other line of a post. The tappable area still reaches past it.
  var isCompact = false

  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(font.bold())
      .foregroundStyle(.tint)
      .frame(minWidth: 44, minHeight: isCompact ? nil : 44)
      .contentShape(Rectangle().inset(by: isCompact ? -12 : 0))
      .opacity(isEnabled ? (configuration.isPressed ? 0.65 : 1) : 0.45)
  }
}

extension ButtonStyle where Self == InlineActionButtonStyle {
  static var inlineAction: Self { Self() }
  /// For "Read More" under the text it expands.
  static var expandText: Self { Self(isCompact: true) }
}

struct aButton: View {
  @State var content: String
  var body: some View {
    ZStack {
      Button(action: {
      }) {
        Text(content)
          .bold()
          .font(.subheadline)
          .foregroundColor(.clear)
          .background(AnimatedBackground(blurRadius: 0))
          .mask(
            Text(content)
              .bold()
              .font(.caption)
          )
      }
      .buttonStyle(.borderedProminent)
      .tint(Color(UIColor.systemBackground))
      .background(AnimatedBackground(blurRadius: 5))

    }
  }
}

struct B_Previews: PreviewProvider {
  static var previews: some View {
    ZStack {
      let content = "Post"
      Button(action: {
      }) {
        Text(content)
          .bold()
          .font(.subheadline)
          .foregroundColor(.clear)
          .background(AnimatedBackground(blurRadius: 0))
          .mask(
            Text(content)
              .bold()
          )
          .font(.subheadline)
      }
      .buttonStyle(.borderedProminent)
      .tint(Color(UIColor.systemBackground))
      .background(AnimatedBackground(blurRadius: 5))

    }
  }
}
