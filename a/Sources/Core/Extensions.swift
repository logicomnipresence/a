// a

import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension String {

  //CORROBORATE IS A VALID NAME
  func isValidName() -> Bool {
    if self.isEmpty {
      return false
    }
    return self.range(of: #"^[\w+\-]*$"#, options: [.regularExpression]) != nil
  }

  func removingUrls() -> String {
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    else {
      return self
    }
    return detector.stringByReplacingMatches(
      in: self, options: [], range: NSRange(location: 0, length: self.utf16.count), withTemplate: ""
    )
  }
    
    
    func accordionString(index: Int) -> String { // <--- Cambia a String
            let safeIndex = min(index, self.count / 2)
            
            let startIndex = self.startIndex
            let endIndex = self.index(startIndex, offsetBy: safeIndex)
            let lastStartIndex = self.index(self.endIndex, offsetBy: -safeIndex)
            
            let lead = String(self[startIndex..<endIndex])
            let trail = String(self[lastStartIndex..<self.endIndex])
            
            // Retorna un String, NO una vista Text
            if self.count > 2 * safeIndex {
               return "\(lead)...\(trail)" // <--- Retorna el String acortado
            } else {
               return self
            }
        }
}

// EXTENSIONS IDENTIFIER
extension URL {
  public func isImageType(mimeType: String? = nil) -> Bool {
    if let contentType = Self.contentType(forMIMEType: mimeType),
      contentType.conforms(to: .image)
    {
      return true
    }

    return UTType(filenameExtension: pathExtension)?.conforms(to: .image) == true
  }

  public func isVideoType(mimeType: String? = nil) -> Bool {
    if let normalizedMIMEType = mimeType?
      .split(separator: ";", maxSplits: 1)
      .first?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased(),
      normalizedMIMEType.hasPrefix("video/")
    {
      return true
    }

    if let contentType = Self.contentType(forMIMEType: mimeType),
      contentType.conforms(to: .movie)
    {
      return true
    }

    let normalizedExtension = pathExtension.lowercased()
    if normalizedExtension == "m3u8" {
      return true
    }
    return UTType(filenameExtension: normalizedExtension)?.conforms(to: .movie) == true
  }

  private static func contentType(forMIMEType mimeType: String?) -> UTType? {
    guard let normalized = mimeType?
      .split(separator: ";", maxSplits: 1)
      .first?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !normalized.isEmpty
    else {
      return nil
    }
    return UTType(mimeType: normalized)
  }
}

enum SkeletonTone {
  /// Peak brightness. The shimmer mask holds the resting tone near the previous gray and lets this same color pass through as a soft band.
  static let strong = Color.primary.opacity(0.34)
  static let medium = Color.primary.opacity(0.28)
  static let soft = Color.primary.opacity(0.22)
}

struct SkeletonShimmer: ViewModifier {
  var isActive: Bool = true

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isAtRest = true

  private let bandSize: CGFloat = 0.5
  private let restingMaskOpacity: CGFloat = 0.55

  func body(content: Content) -> some View {
    content
      .mask {
        if isActive, !reduceMotion {
          LinearGradient(
            gradient: Gradient(colors: [
              Color.black.opacity(restingMaskOpacity),
              Color.black,
              Color.black.opacity(restingMaskOpacity),
            ]),
            startPoint: isAtRest
              ? UnitPoint(x: -bandSize, y: -bandSize)
              : UnitPoint(x: 1, y: 1),
            endPoint: isAtRest
              ? UnitPoint(x: 0, y: 0)
              : UnitPoint(x: 1 + bandSize, y: 1 + bandSize)
          )
        } else if isActive {
          Color.black.opacity(restingMaskOpacity)
        } else {
          Rectangle()
        }
      }
      .onAppear(perform: play)
      .onChange(of: isActive) { _, _ in
        play()
      }
      .onChange(of: reduceMotion) { _, _ in
        play()
      }
  }

  private func play() {
    guard isActive, !reduceMotion else {
      isAtRest = true
      return
    }

    isAtRest = true
    withAnimation(.linear(duration: 1.35).delay(0.15).repeatForever(autoreverses: false)) {
      isAtRest = false
    }
  }
}

extension View {
  func skeletonShimmer(isActive: Bool = true) -> some View {
    modifier(SkeletonShimmer(isActive: isActive))
  }
}

extension Int {
  /// Social counts such as `14K` or `1.2M`. The app's copy is English, so the
  /// suffixes are too, whatever the device region.
  var compactFormatted: String {
    formatted(
      .number
        .notation(.compactName)
        .precision(.fractionLength(0...1))
        .locale(Locale(identifier: "en_US"))
    )
  }
}
