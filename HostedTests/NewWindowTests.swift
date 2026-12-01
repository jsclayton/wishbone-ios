import Foundation
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
import WishboneAPI
import WishboneSession
import WishboneUI

/// Open in New Window, a row dragged to the edge of the screen, and what each window restores. See "Opening a window"
/// and "What a window remembers" in `docs/spec.md`, ADR 0001, and Windows in `docs/screens/lists.md`, `home.md`,
/// `people.md`, `tabs-and-sidebar.md`, `list.md` and `user.md`.
///
/// The gate's simulator is an iPhone, where only one window shows, so these tests hold what a window opened for a page
/// shows, and what the command and the drag carry. Several windows side by side are checked by hand.
@Suite("Opening a window", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct NewWindowTests {
  /// A device with an empty copy: the bundle has no test server, so nothing that a page names is in it.
  let device: Device
  let session: SessionModel

  init() throws {
    let instance = try #require(InstanceAddress("http://127.0.0.1:9"))
    let kept = Session(instance: instance, token: "a-token-for-the-test", userID: "7")
    device = Device(
      Device.Setup(
        userAgent: UserAgent(version: "1.0", isPad: false), keychain: KeptSession(session: kept),
        marker: WrittenMarker(), storage: .memory))
    session = try #require(device.session)
  }

  /// The pages opened, as a `NewWindow`'s action got them.
  final class Opened {
    var activities: [NSUserActivity] = []
    var pages: [Page] { activities.compactMap(Page.init(newWindowActivity:)) }
  }

  /// A `NewWindow` that records what it opens, where the system allows several windows or not.
  private func newWindow(isAllowed: Bool, into opened: Opened) -> NewWindow {
    NewWindow(isAllowed: isAllowed) { opened.activities.append($0) }
  }

  @Test(
    "A window opened for a page starts with Home selected and that page on top. Lists and Gifts are at their first screens"
  )
  func opensOnTopOfHome() async throws {
    let opened = Opened()
    let open = newWindow(isAllowed: true, into: opened)
    open(.list(id: "3"))
    open(.user(id: "8"))
    #expect(opened.pages == [.list(id: "3"), .user(id: "8")])

    // The window that the activity opens takes its page on top of Home.
    for page in opened.pages {
      let place = WindowPlace(opening: page)
      #expect(place.tab == .home)
      #expect(place[pagesOn: .home] == [page])
      #expect(place[pagesOn: .lists].isEmpty)
      #expect(place[pagesOn: .gifts].isEmpty)
      #expect(place[pagesOn: .add].isEmpty)
      #expect(place.giftsPart == .giving)
    }

    // The frame shows it so: the Home tab, with the page pushed on Home's first screen.
    let window = try FrameWindow(session: session)
    window.place = WindowPlace(opening: .user(id: "8"))
    await until { window.tabs?.selectedTab?.title == "Home" && window.pagesThatShow == 1 }
    #expect(window.place.tab == .home)

    // The system's own new window opens at Home, with nothing pushed.
    #expect(WindowPlace(restoring: nil, for: session.session) { _ in true } == WindowPlace())
  }

  @Test("The command shows only where several windows are allowed, on a list or a person")
  func onlyWhereAllowed() {
    let pages: [Page] = [
      .list(id: "3"), .user(id: "8"), .item(id: "41"), .gift(id: "5"), .people, .allUsers, .allGroups,
      .deactivatedUsers, .group(id: "4"), .occasions, .sharedOccasion(id: "6"),
    ]

    // Where several windows are allowed: a list's page and a user's page.
    let opened = Opened()
    let allowed = newWindow(isAllowed: true, into: opened)
    #expect(pages.filter(allowed.offers) == [.list(id: "3"), .user(id: "8")])
    for page in pages { allowed(page) }
    #expect(opened.pages == [.list(id: "3"), .user(id: "8")])

    // Where only one window shows, nothing has it, and nothing opens.
    let none = Opened()
    let refused = newWindow(isAllowed: false, into: none)
    #expect(pages.filter(refused.offers).isEmpty)
    for page in pages { refused(page) }
    #expect(none.activities.isEmpty)

    // A window that the app gave none, and the share extension, offer nothing.
    #expect(EnvironmentValues().newWindow.isAllowed == false)
    #expect(pages.filter(NewWindow.none.offers).isEmpty)
  }

  @Test("A list's row and a person's row carry a new window in their drag, by ID only. An item's drag does not")
  func dragOpensAWindow() async throws {
    let allowed = newWindow(isAllowed: true, into: Opened())
    for page in [Page.list(id: "3"), .user(id: "8")] {
      let provider = try #require(allowed.dragItem(for: page))
      #expect(provider.canLoadObject(ofClass: NSUserActivity.self))
      let activity = try await userActivity(from: provider)
      #expect(Page(newWindowActivity: activity) == page)

      // The activity's fields equal an allow list exactly: the page, by ID. No title, no address, no link, and no
      // search, prediction, or Handoff.
      #expect(activity.activityType == "com.codemonkeylabs.wishbone.open-page")
      #expect(Set((activity.userInfo ?? [:]).keys.compactMap { $0 as? String }) == ["page"])
      let saved = try #require(activity.userInfo?["page"] as? Data)
      let fields = try #require(JSONSerialization.jsonObject(with: saved) as? [String: [String: String]])
      #expect(fields.count == 1)
      #expect(fields.values.first.map { Set($0.keys) } == ["id"])
      #expect(activity.title == nil)
      #expect(activity.webpageURL == nil)
      #expect(activity.targetContentIdentifier == nil)
      #expect(!activity.isEligibleForSearch)
      #expect(!activity.isEligibleForPrediction)
      #expect(!activity.isEligibleForHandoff)
      #expect(!activity.isEligibleForPublicIndexing)
    }

    // An item's page opens no window, and neither does a row where only one window shows.
    #expect(allowed.dragItem(for: .item(id: "41")) == nil)
    #expect(newWindow(isAllowed: false, into: Opened()).dragItem(for: .list(id: "3")) == nil)

    // An item's drag carries its in-app reference only, never a user activity, so a drop at the edge opens nothing.
    let rowTypes = Set(try #require(allowed.dragItem(for: .list(id: "3"))).registeredTypeIdentifiers)
    #expect(!rowTypes.isEmpty)
    for visibility in [TransferRepresentationVisibility.ownProcess, .team, .all] {
      let itemTypes = Set(ItemReference.exportedContentTypes(visibility: visibility).map(\.identifier))
      #expect(rowTypes.isDisjoint(with: itemTypes))
    }
    // An activity of another type opens nothing.
    #expect(Page(newWindowActivity: NSUserActivity(activityType: "com.codemonkeylabs.wishbone.other")) == nil)
  }

  @Test("Two windows are each restored to their own place: the tab, the pages, and the Gifts part")
  func eachWindowRestored() {
    let session = session.session

    // One window opened for a list, which then went to Gifts' Given part.
    var first = WindowPlace(opening: .list(id: "3"))
    first.select(.gifts)
    first.giftsPart = .given
    // Another opened for a person, which then pushed a list on Lists.
    var second = WindowPlace(opening: .user(id: "8"))
    second.select(.lists)
    second[pagesOn: .lists] = [.list(id: "4")]
    let saved = (first: first.saved(for: session), second: second.saved(for: session))

    let restored = (
      first: WindowPlace(restoring: saved.first, for: session) { _ in true },
      second: WindowPlace(restoring: saved.second, for: session) { _ in true }
    )
    #expect(restored.first == first)
    #expect(restored.second == second)
    #expect(restored.first.tab == .gifts)
    #expect(restored.first.giftsPart == .given)
    #expect(restored.first[pagesOn: .home] == [.list(id: "3")])
    #expect(restored.second.tab == .lists)
    #expect(restored.second.giftsPart == .giving)
    #expect(restored.second[pagesOn: .home] == [.user(id: "8")])
    #expect(restored.second[pagesOn: .lists] == [.list(id: "4")])
    // A restored window is where it was, not opened for its page again.
    #expect(restored.first != WindowPlace(opening: .list(id: "3")))
  }

  @Test("A page that is gone when its window opens shows the \"not found\" page on top of Home")
  func goneShowsNotFound() async throws {
    #expect(Page.list(id: "3").content(in: session) == .notFound)

    let window = try FrameWindow(session: session)
    window.place = WindowPlace(opening: .list(id: "3"))

    // The page stays, as the "not found" page on top of Home. A restore drops such a page; an opening keeps it.
    await until { window.tabs?.selectedTab?.title == "Home" && window.pagesThatShow == 1 }
    #expect(window.place[pagesOn: .home] == [.list(id: "3")])
    #expect(window.place.tab == .home)
    #expect(window.place[pagesOn: .lists].isEmpty)

    // Back goes to Home.
    window.goBack()
    await until { window.place[pagesOn: .home].isEmpty }
    #expect(window.place.tab == .home)
  }

  /// The user activity that a drag's item provider carries.
  private func userActivity(from provider: NSItemProvider) async throws -> NSUserActivity {
    try await withCheckedThrowingContinuation { continuation in
      _ = provider.loadObject(ofClass: NSUserActivity.self) { object, error in
        if let activity = object as? NSUserActivity {
          nonisolated(unsafe) let activity = activity
          continuation.resume(returning: activity)
        } else {
          continuation.resume(throwing: error ?? CocoaError(.featureUnsupported))
        }
      }
    }
  }
}
