// a

import SwiftUI
import UIKit

// MARK: - Main Coordinator

class Coordinator: ObservableObject {

  // MARK: - Properties

  // Each stored key (account) has its own settings, saved under
  // "settings.<public key hex>.<name>". A key's first use starts from the
  // device-wide values earlier versions saved under "<name>"; with no key
  // selected, those device-wide values are used and edited.

  @Published var blurredImages: Bool = true { didSet { save(blurredImages, Setting.blurredImages) } }  //  TODO: Load images only when unblurred
  @Published var autoplayVideos: Bool = true { didSet { save(autoplayVideos, Setting.autoplayVideos) } }
  @Published var hideGeneralContentWarnings: Bool = true {
    didSet { save(hideGeneralContentWarnings, Setting.hideGeneralContentWarnings) }
  }
  @Published var attachmentLoadingMode: Int = AttachmentLoadingMode.automatically.rawValue {
    didSet { save(attachmentLoadingMode, Setting.attachmentLoadingMode) }
  }
  @Published var themeMode: Int = 0 { didSet { save(themeMode, Setting.themeMode) } }
  @Published var accentColor: Int = AccentColorOption.blue.rawValue { didSet { save(accentColor, Setting.accentColor) } }
  @Published var saturationColor: Double = 0.99 { didSet { save(saturationColor, Setting.saturationColor) } }
  /// Works on main app saturation, focus mode should work on independent mode
  @Published var notifyMeAbout: Int = 0 { didSet { save(notifyMeAbout, Setting.notifyMeAbout) } }
  @Published var selectedFontSize: FontSize = .medium { didSet { save(selectedFontSize.rawValue, Setting.selectedFontSize) } }

  /// The defaults names, kept from when these were device-wide `@AppStorage`.
  enum Setting {
    static let blurredImages = "blurredImages"
    static let autoplayVideos = "autoplayVideos"
    static let hideGeneralContentWarnings = "hideGeneralContentWarnings"
    static let attachmentLoadingMode = "attachmentLoadingMode"
    static let themeMode = "themeMode"
    static let accentColor = "systemTintColor"
    static let saturationColor = "saturationColor"
    static let notifyMeAbout = "notifyMeAbout"
    static let selectedFontSize = "selectedFontSize"
  }

  private let defaults: UserDefaults
  /// The public key whose settings are shown, or nil for device-wide ones.
  private(set) var settingsPublicKeyHex: String?
  private var isLoadingSettings = false

  // MARK: - Coordinator Initializer

  init(defaults: UserDefaults = .standard, publicKeyHex: String? = nil) {
    self.defaults = defaults
    loadSettings(for: publicKeyHex)
  }

  /// Shows and edits the settings of `publicKeyHex` (the selected key).
  func activateSettings(for publicKeyHex: String?) {
    let publicKeyHex = publicKeyHex?.lowercased()
    guard publicKeyHex != settingsPublicKeyHex else { return }
    loadSettings(for: publicKeyHex)
  }

  static func storageKey(_ name: String, publicKeyHex: String?) -> String {
    publicKeyHex.map { "settings.\($0).\(name)" } ?? name
  }

  private func loadSettings(for publicKeyHex: String?) {
    settingsPublicKeyHex = publicKeyHex?.lowercased()
    isLoadingSettings = true
    defer {
      isLoadingSettings = false
      applySystemAppearance()
    }
    blurredImages = value(Setting.blurredImages) ?? true
    autoplayVideos = value(Setting.autoplayVideos) ?? true
    hideGeneralContentWarnings = value(Setting.hideGeneralContentWarnings) ?? true
    attachmentLoadingMode = value(Setting.attachmentLoadingMode) ?? AttachmentLoadingMode.automatically.rawValue
    themeMode = value(Setting.themeMode) ?? 0
    accentColor = value(Setting.accentColor) ?? AccentColorOption.blue.rawValue
    saturationColor = value(Setting.saturationColor) ?? 0.99
    notifyMeAbout = value(Setting.notifyMeAbout) ?? 0
    selectedFontSize = (value(Setting.selectedFontSize) as String?).flatMap(FontSize.init(rawValue:)) ?? .medium
  }

  /// The key's own value, else the device-wide one.
  private func value<Value>(_ name: String) -> Value? {
    defaults.object(forKey: Self.storageKey(name, publicKeyHex: settingsPublicKeyHex)) as? Value
      ?? defaults.object(forKey: name) as? Value
  }

  private func save(_ value: Any, _ name: String) {
    guard !isLoadingSettings else { return }
    defaults.set(value, forKey: Self.storageKey(name, publicKeyHex: settingsPublicKeyHex))
  }

  /// Alerts are UIKit and don't inherit SwiftUI's color scheme or tint.
  private func applySystemAppearance() {
    let alertAppearance = UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self])
    alertAppearance.overrideUserInterfaceStyle = themeModeSwitcherUI
    alertAppearance.tintColor = UIColor(accentColorSwitcher)
  }

  /// Theme mode switcher (also override system UI to keep theme selection on pop up alerts)
  var themeModeSwitcherUI: UIUserInterfaceStyle {
    switch themeMode {
    case 1:
      return .light
    case 2:
      return .dark
    default:
      return .unspecified
    }
  }

  var preferredColorScheme: ColorScheme? {
    Self.preferredColorScheme(for: themeMode)
  }

  static func preferredColorScheme(for themeMode: Int) -> ColorScheme? {
    switch themeMode {
    case 1:
      return .light
    case 2:
      return .dark
    default:
      return nil
    }
  }

  /// Theme Mode Setter
  func setThemeMode(_ value: Int) {
    guard themeMode != value else { return }
    themeMode = value
    applySystemAppearance()
  }

  /// Accent Color Switcher
  var accentColorSwitcher: Color {
    selectedAccentColor.color
  }

  var selectedAccentColor: AccentColorOption {
    return AccentColorOption(rawValue: accentColor) ?? .blue
  }

  var accentColorTitle: String {
    selectedAccentColor.title
  }

  /// Tint Color Setter
  func setAccentColor(_ value: Int) {
    accentColor = value
    applySystemAppearance()
  }

  /// Get actual system font size
  func getSystemTextSize() -> CGFloat {
    let font = UIFont.preferredFont(forTextStyle: .body)
    let fontMetrics = UIFontMetrics(forTextStyle: .body)
    let scaledFont = fontMetrics.scaledFont(for: font)

    return scaledFont.pointSize
  }

  /// Saturation Color Setter
  func setSaturationColor(_ value: Double) {
    saturationColor = value
  }

  /// Notification filter
  func setNotifyMeAbout(_ value: Int) {
    notifyMeAbout = value
  }

  var selectedAttachmentLoadingMode: AttachmentLoadingMode {
    AttachmentLoadingMode(rawValue: attachmentLoadingMode) ?? .askFirst
  }

  var attachmentLoadingModeTitle: String {
    selectedAttachmentLoadingMode.title
  }

  func setAttachmentLoadingMode(_ value: Int) {
    attachmentLoadingMode = value
  }

  /// Return true if is an iPhone
  var isAnIphone: Bool {
    return
      !(UIDevice.current.userInterfaceIdiom == .mac || UIDevice.current.userInterfaceIdiom == .pad)
  }

  /// Selected font size
  var selectedFontSizeValue: CGFloat {
    get {
      CGFloat(FontSize.allCases.firstIndex(of: selectedFontSize) ?? 0)
    }
    set {
      selectedFontSize = FontSize.allCases[Int(newValue)]
    }
  }

  /// Font size cases
  enum FontSize: String, CaseIterable {
    case extraSmall = "Extra Small"
    case small = "Small"
    case medium = "Medium"
    case large = "Large"
    case extraLarge = "Extra Large"
    case extraExtraLarge = "Extra Extra Large"
    case extraExtraExtraLarge = "Extra Extra Extra Large"
    case accessibilityMedium = "Accessibility Medium"

    var fontSizeValue: CGFloat {
      switch self {
      case .extraSmall:
        return 10
      case .small:
        return 12
      case .medium:
        return 16
      case .large:
        return 20
      case .extraLarge:
        return 24
      case .extraExtraLarge:
        return 28
      case .extraExtraExtraLarge:
        return 32
      case .accessibilityMedium:
        return 36
      }
    }
  }

  enum AccentColorOption: Int, CaseIterable, Identifiable {
    case blue = 0
    case purple
    case pink
    case red
    case orange
    case yellow
    case green
    case graphite

    var id: Int {
      rawValue
    }

    var title: String {
      switch self {
      case .blue: return "Blue"
      case .purple: return "Purple"
      case .pink: return "Pink"
      case .red: return "Red"
      case .orange: return "Orange"
      case .yellow: return "Yellow"
      case .green: return "Green"
      case .graphite: return "Graphite"
      }
    }

    var color: Color {
      switch self {
      case .blue: return Color(uiColor: .systemBlue)
      case .purple: return Color(uiColor: .systemPurple)
      case .pink: return Color(uiColor: .systemPink)
      case .red: return Color(uiColor: .systemRed)
      case .orange: return Color(uiColor: .systemOrange)
      case .yellow: return Color(uiColor: .systemYellow)
      case .green: return Color(uiColor: .systemGreen)
      case .graphite: return Color(uiColor: .systemGray)
      }
    }
  }

  enum AttachmentLoadingMode: Int, CaseIterable, Identifiable {
    case automatically = 0
    case askFirst = 1

    var id: Int {
      rawValue
    }

    var title: String {
      switch self {
      case .automatically: return "Automatically"
      case .askFirst: return "Ask First"
      }
    }
  }

}
