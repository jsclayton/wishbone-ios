import SwiftUI
import WishboneSession

/// A pushed page: a list's page, a user's page, an item's page, a gift's page, the People page, one of the admin's
/// lists on it, a group's page, the Occasions screen, a shared occasion's page, or another user's profile.
/// A page whose thing is not in the copy is the "not found" page, also when the thing goes away while the page shows.
struct PageScreen: View {
  let page: Page
  let session: SessionModel

  /// The window's pages on the tab, for a page that pushes another from a link in its text.
  @Binding var pages: [Page]

  /// The given gift's page that this window shows while its own I didn't get this waits and the page closes, so the
  /// copy dropping the gift never shows the "not found" page here.
  @State private var restoring: GivenGiftPage?

  var body: some View {
    switch page.content(in: session) {
    case .list(let id):
      if let list = session.listPage(id: id) {
        ListPageScreen(page: list, session: session, pages: $pages)
      } else {
        NotFoundPage()
      }
    case .user(let id):
      if let user = session.userPage(id: id) {
        UserPageScreen(page: user, session: session, pages: $pages)
      } else {
        NotFoundPage()
      }
    case .item(let id):
      if let item = session.itemPage(id: id) {
        ItemPageScreen(page: item, session: session, pages: $pages)
      } else {
        NotFoundPage()
      }
    case .gift(let id):
      if let gift = session.giftPage(id: id) {
        GiftPageScreen(page: gift, session: session, pages: $pages)
      } else if let gift = session.givenGiftPage(id: id) ?? restoring {
        GivenGiftPageScreen(page: gift, session: session, pages: $pages, restoring: $restoring)
      } else {
        NotFoundPage()
      }
    case .people: PeopleScreen(session: session, pages: $pages)
    case .forAdmin(let page): ForAdminScreen(page: page, session: session)
    case .group(let id):
      if let group = session.groupPage(id: id) {
        GroupPageScreen(page: group, session: session, pages: $pages)
      } else {
        NotFoundPage()
      }
    case .occasions: OccasionsScreen(session: session)
    case .sharedOccasion(let id):
      if session.sharedOccasionPage(id: id) != nil {
        SharedOccasionScreen(id: id, session: session)
      } else {
        NotFoundPage()
      }
    case .profile(let id):
      if let profile = session.profilePage(id: id) {
        ProfileScreen(page: profile, session: session)
      } else {
        NotFoundPage()
      }
    case .notFound: NotFoundPage()
    }
  }
}
