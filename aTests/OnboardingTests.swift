import SwiftData
import XCTest

@testable import a

@MainActor
final class OnboardingTests: XCTestCase {
  func testEmptyRelaySelectionRemainsEmptyUntilExplicitActivation() throws {
    try withIsolatedStoredRelayDefaults { ownerPublicKey in
      let storedRelays = try makeStoredRelays()
      storedRelays.activate(ownerPublicKey: ownerPublicKey)
      storedRelays.deleteAllItems()

      storedRelays.loadData()
      XCTAssertTrue(storedRelays.relayItems.isEmpty)
      XCTAssertTrue(storedRelays.activeRelayAddresses.isEmpty)

      let recommendedRelay = try XCTUnwrap(NostrData.recommendedRelayURLs.first)
      XCTAssertTrue(storedRelays.activateOrAdd(address: recommendedRelay))
      XCTAssertEqual(storedRelays.activeRelayAddresses, [recommendedRelay])

      XCTAssertTrue(storedRelays.activateOrAdd(address: recommendedRelay))
      XCTAssertEqual(storedRelays.relayItems.count, 1)
    }
  }

  func testCustomRelayUsesTheSameNormalizationAndPersistencePath() throws {
    try withIsolatedStoredRelayDefaults { ownerPublicKey in
      let storedRelays = try makeStoredRelays()
      storedRelays.activate(ownerPublicKey: ownerPublicKey)
      storedRelays.deleteAllItems()

      XCTAssertTrue(storedRelays.activateOrAdd(address: " Relay.Example.COM "))
      XCTAssertEqual(storedRelays.activeRelayAddresses, ["wss://relay.example.com"])

      XCTAssertFalse(storedRelays.activateOrAdd(address: "http://relay.example.com"))
      XCTAssertEqual(storedRelays.relayItems.count, 1)
    }
  }

  func testCommaSeparatedRelayInputNormalizesAndDeduplicatesValidRelays() {
    let relays = PublishedRelayListPolicy.normalizedRelayURLs(
      from: " Relay.One.COM, https://relay.two.com/, ws://insecure.example, relay.one.com "
    )

    XCTAssertEqual(
      relays.map(\.absoluteString),
      ["wss://relay.one.com", "wss://relay.two.com"]
    )
  }

  func testStarterWatcherTermsAreNormalizedAndScopedByIdentity() {
    let ownerPublicKey = String(repeating: "a", count: 64)
    let watcher = VerseWatcher(
      id: VerseWatcher.defaultID(forPublicKey: ownerPublicKey),
      ownerPublicKey: ownerPublicKey,
      title: "My Interests",
      termsText: "#BTC #cars #btc"
    )

    XCTAssertEqual(watcher.ownerPublicKey, ownerPublicKey)
    XCTAssertEqual(watcher.hashtags, ["btc", "cars"])
    XCTAssertEqual(watcher.id, "default:\(ownerPublicKey)")
  }

  func testEmptyOnboardingInterestsKeepGlobalPreview() {
    XCTAssertEqual(OnboardingFeedPreview.scope(for: []), .global)
  }

  func testOnboardingInterestsCreateNormalizedVersePreview() {
    XCTAssertEqual(
      OnboardingFeedPreview.scope(for: ["#BTC", " cars ", "btc"]),
      .verse(authors: [], hashtags: ["btc", "cars"])
    )
  }

  private func makeStoredRelays() throws -> StoredRelays {
    let schema = Schema([RelayItem.self])
    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [configuration])
    return StoredRelays(modelContainer: container)
  }

  private func withIsolatedStoredRelayDefaults<T>(
    operation: (_ ownerPublicKey: String) throws -> T
  ) rethrows -> T {
    let ownerPublicKey = String(repeating: "c", count: 64)
    let keys = [
      "storedRelays.items.v1",
      "storedRelays.items.v1.owner",
      "storedRelays.activeOwner.v2",
      "storedRelays.items.v2.\(ownerPublicKey)",
      "storedRelays.adoptedPublishedRelayOwners.v1",
    ]
    let defaults = UserDefaults.standard
    let savedValues = keys.map { (key: $0, value: defaults.object(forKey: $0)) }

    keys.forEach(defaults.removeObject(forKey:))
    defer {
      for (key, value) in savedValues {
        if let value {
          defaults.set(value, forKey: key)
        } else {
          defaults.removeObject(forKey: key)
        }
      }
    }

    return try operation(ownerPublicKey)
  }
}

@MainActor
final class NavigationContractTests: XCTestCase {
  func testThemeModeMapsAutoLightAndDarkWithoutAStaleFallback() {
    XCTAssertNil(Coordinator.preferredColorScheme(for: 0))
    XCTAssertEqual(Coordinator.preferredColorScheme(for: 1), .light)
    XCTAssertEqual(Coordinator.preferredColorScheme(for: 2), .dark)
    XCTAssertNil(Coordinator.preferredColorScheme(for: 99))
  }

  func testAccessNavigationResetsOnlyWhenReadyStateBecomesIncomplete() {
    XCTAssertTrue(
      AppAccessState.shouldResetNavigation(
        from: .readySigned,
        to: .onboarding(needsRelay: true, needsIdentity: false)
      )
    )
    XCTAssertFalse(
      AppAccessState.shouldResetNavigation(
        from: .onboarding(needsRelay: true, needsIdentity: true),
        to: .onboarding(needsRelay: false, needsIdentity: true)
      )
    )
    XCTAssertFalse(
      AppAccessState.shouldResetNavigation(
        from: .readySigned,
        to: .readyReadOnly
      )
    )
  }

  func testPrimaryChromeRequiresRelayAndIdentitySetupToBeComplete() {
    XCTAssertFalse(
      AppAccessState.onboarding(needsRelay: true, needsIdentity: false).allowsPrimaryChrome
    )
    XCTAssertFalse(
      AppAccessState.onboarding(needsRelay: false, needsIdentity: true).allowsPrimaryChrome
    )
    XCTAssertTrue(AppAccessState.readyReadOnly.allowsPrimaryChrome)
    XCTAssertTrue(AppAccessState.readySigned.allowsPrimaryChrome)
  }

  func testCompactSidebarDestinationsUseTypedRoutesOverHome() {
    XCTAssertNil(SelectedView.home.compactRoute)
    XCTAssertEqual(SelectedView.notifications.compactRoute, .notifications)
    XCTAssertEqual(SelectedView.keyManager.compactRoute, .keyManager)
    XCTAssertEqual(SelectedView.relays.compactRoute, .relays)
    XCTAssertEqual(SelectedView.settings.compactRoute, .settings)
  }

  func testPoppingCompactDestinationReturnsToHomeRoot() {
    let navigation = AppNavigation()

    navigation.push(.messages)
    XCTAssertFalse(navigation.isAtRoot)

    navigation.popToRoot()
    XCTAssertTrue(navigation.isAtRoot)
  }

  func testProfileOnTopIsRecognizedWhateverTheKeyCase() {
    let navigation = AppNavigation()
    let publicKey = String(repeating: "ab", count: 32)

    XCTAssertFalse(navigation.isShowingProfile(publicKey))

    navigation.push(.profile(publicKey: publicKey))
    XCTAssertTrue(navigation.isShowingProfile(publicKey.uppercased()))
    XCTAssertFalse(navigation.isShowingProfile(String(repeating: "cd", count: 32)))

    navigation.push(.messages)
    XCTAssertFalse(navigation.isShowingProfile(publicKey))
  }
}
