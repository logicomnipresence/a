// a

import SDWebImageSwiftUI
import SwiftData
import SwiftUI

struct FollowersView: View {

  @EnvironmentObject var nostrData: NostrData
  @EnvironmentObject private var contentSafety: ContentSafetyStore
  let publicKey: String
  @Query var userProfiles: [RUserProfile]
  @Query var contactLists: [RContactList]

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

  var followedBy: [RUserProfile] {
    if let contactList = contactLists.first {
      return contactList.followedBy
        .filter { !contentSafety.isBlocked($0.publicKey) }
        .sorted { $0.name > $1.name }
    }
    return []
  }

  var body: some View {
    List {

      Section("Followers") {

        ForEach(followedBy) { userProfile in

          NavigationLink(value: AppNavigation.Route.profile(publicKey: userProfile.publicKey)) {
            UserProfileListViewRow(userProfile: userProfile)
          }
          .id(userProfile.publicKey)
        }

      }

    }
    .listStyle(.plain)
    .task {
      nostrData.fetchContactList(forPublicKey: publicKey)
    }
    .navigationTitle("")
    .toolbar {
      ToolbarItem(placement: .principal) {
        UserProfileNavigationTitle(userProfile: userProfile)
      }
    }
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
