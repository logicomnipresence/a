// a

import SwiftData
import SwiftUI

struct FollowersView: View {

  @EnvironmentObject var nostrData: NostrData
  @EnvironmentObject private var contentSafety: ContentSafetyStore
  let publicKey: String
  @Query var contactLists: [RContactList]
  @State private var rowLimit = ContactProfileListContent.pageSize

  init(publicKey: String) {
    self.publicKey = publicKey

    let profilePublicKey = publicKey
    var contactListDescriptor = FetchDescriptor<RContactList>(
      predicate: #Predicate { $0.publicKey == profilePublicKey }
    )
    contactListDescriptor.fetchLimit = 1
    _contactLists = Query(contactListDescriptor)
  }

  init(userProfile: RUserProfile) {
    self.init(publicKey: userProfile.publicKey)
  }

  private var contactList: RContactList? {
    contactLists.first
  }

  private var followerKeys: [String] {
    (contactList?.effectiveFollowedByPublicKeys ?? [])
      .filter { !contentSafety.isBlocked($0) }
  }

  var body: some View {
    let keys = followerKeys
    Group {
      if contactList?.hasResolvedFollowers != true {
        ContactProfileListLoadingView(title: "Loading followers")
      } else if keys.isEmpty {
        ContentUnavailableView(
          "No Followers",
          systemImage: "person.2",
          description: Text("No followers were found for this account.")
        )
      } else {
        ContactProfileListContent(
          keys: Array(keys.prefix(rowLimit)),
          prefetchKeys: Array(keys.dropFirst(rowLimit).prefix(ContactProfileListContent.pageSize)),
          totalCount: keys.count,
          onRequestNextPage: {
            rowLimit = min(rowLimit + ContactProfileListContent.pageSize, keys.count)
          }
        )
      }
    }
    .task(id: publicKey) {
      nostrData.fetchContactList(forPublicKey: publicKey)
    }
    .navigationTitle("Followers")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct FollowersView_Previews: PreviewProvider {
  static var previews: some View {
    FollowersView(publicKey: "abc")
      .environmentObject(NostrData.shared)
      .environmentObject(ContentSafetyStore())
      .modelContainer(NostrData.shared.modelContainer)
  }
}
