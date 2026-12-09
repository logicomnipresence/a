// a

import SwiftData
import SwiftUI

struct FollowingView: View {

  @EnvironmentObject var nostrData: NostrData
  @EnvironmentObject private var contentSafety: ContentSafetyStore
  let publicKey: String
  @Query var userProfiles: [RUserProfile]
  @Query var contactLists: [RContactList]
  @State private var refreshState = RefreshState.loading
  @State private var rowLimit = 40

  private enum RefreshState {
    case loading, finished, failed
  }

  init(publicKey: String) {
    self.publicKey = publicKey

    let profilePublicKey = publicKey
    var profileDescriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == profilePublicKey }
    )
    profileDescriptor.fetchLimit = 1
    _userProfiles = Query(profileDescriptor)

    var contactListDescriptor = FetchDescriptor<RContactList>(
      predicate: #Predicate { $0.publicKey == profilePublicKey }
    )
    contactListDescriptor.fetchLimit = 1
    _contactLists = Query(contactListDescriptor)
  }

  init(userProfile: RUserProfile) {
    self.init(publicKey: userProfile.publicKey)
  }

  var userProfile: RUserProfile {
    userProfiles.first ?? RUserProfile.createEmpty(withPublicKey: publicKey)
  }

  private var followingKeys: [String] {
    (contactLists.first?.effectiveFollowingPublicKeys ?? []).filter { !contentSafety.isBlocked($0) }
  }

  var body: some View {
    let keys = followingKeys
    let visibleKeys = Array(keys.prefix(rowLimit))
    FollowingListContent(keys: visibleKeys, refreshList: refresh) {
      if visibleKeys.count < keys.count {
        Button("Show More") { rowLimit += 40 }
          .onAppear {
            if rowLimit == visibleKeys.count { rowLimit += 40 }
          }
      }
      if refreshState == .failed {
        Text("Couldn’t refresh the following list.")
        Button("Try Again") { Task { await refresh() } }
      } else if keys.isEmpty {
        if refreshState == .loading {
          ProgressView("Loading following list")
        } else {
          Text("No accounts to show")
        }
      }
    }
    .task(id: publicKey) { await refresh() }
    .navigationTitle("")
    .toolbar {
      ToolbarItem(placement: .principal) {
        UserProfileNavigationTitle(userProfile: userProfile)
      }
    }
  }

  private func refresh() async {
    refreshState = .loading
    let result = await nostrData.refreshFollowingList(for: publicKey)
    guard !Task.isCancelled else { return }
    refreshState = result.snapshot != nil || result.didCompleteAllRelays ? .finished : .failed
  }
}

private struct FollowingListContent<Footer: View>: View {
  @EnvironmentObject private var nostrData: NostrData
  @Query private var profiles: [RUserProfile]
  let keys: [String]
  let refreshList: () async -> Void
  let footer: Footer

  init(keys: [String], refreshList: @escaping () async -> Void, @ViewBuilder footer: () -> Footer) {
    self.keys = keys
    self.refreshList = refreshList
    self.footer = footer()
    let keySet = Set(keys)
    _profiles = Query(filter: #Predicate<RUserProfile> { keySet.contains($0.publicKey) })
  }

  var body: some View {
    let byKey = Dictionary(profiles.map { ($0.publicKey, $0) }, uniquingKeysWith: { first, _ in first })
    List {
      Section("Following") {
        ForEach(keys, id: \.self) { key in
          NavigationLink(value: AppNavigation.Route.profile(publicKey: key)) {
            UserProfileListViewRow(userProfile: byKey[key] ?? .createEmpty(withPublicKey: key))
          }
        }
        footer
      }
    }
    .listStyle(.plain)
    .task(id: keys) {
      await hydrateMissingProfiles(force: false)
    }
    .refreshable {
      await refreshList()
      await hydrateMissingProfiles(force: true)
    }
  }

  private func hydrateMissingProfiles(force: Bool) async {
    guard nostrData.isNetworkEnabled else { return }
    let cached = Set(profiles.filter(\.hasFeedDisplayMetadata).map(\.publicKey))
    let missing = keys.filter { !cached.contains($0) }
    for start in stride(from: 0, to: missing.count, by: 40) {
      guard !Task.isCancelled else { return }
      await ProfileMetadataHydrator.shared.hydrate(
        publicKeys: Array(missing[start...].prefix(40)), nostrData: nostrData, force: force
      )
    }
  }
}

struct FollowingView_Previews: PreviewProvider {
  static var previews: some View {
    FollowingView(publicKey: "abc")
      .environmentObject(NostrData.shared)
      .environmentObject(ContentSafetyStore())
      .modelContainer(NostrData.shared.modelContainer)
  }
}
