import Foundation
import SwiftUI

// Open in New Window, and a row dragged to the edge of the screen. See "Opening a window" and "What a window
// remembers" in `docs/spec.md`, ADR 0001, and Windows and Actions in `docs/screens/list.md`, `user.md`, `lists.md`,
// `home.md`, `people.md` and `tabs-and-sidebar.md`.
//
// **Both carry the same user activity.** It names the page by ID only, and the window that it opens takes the page on
// top of Home, as a link from outside does. The command asks iOS for a window with the activity, and a list's row or a
// person's row carries it in its drag, so iOS opens a window when the row is dropped at the edge of the screen. An
// item's drag never carries it.
//
// **Only where several windows are allowed.** The app gives every window its `NewWindow`, which knows whether the
// system allows several windows of the app. The share extension, and a window with none, offer neither.

/// Opening a list's page or a user's page in a window of its own. The app gives one to every window, because asking
/// iOS for a window needs the app itself.
public struct NewWindow: Sendable {
  /// Whether the system allows several windows of the app: an iPad, or an iPhone Duo, say. Never by the device.
  public let isAllowed: Bool

  private let open: @MainActor @Sendable (NSUserActivity) -> Void

  /// `open` asks iOS for a new window, with the user activity of the page.
  public init(isAllowed: Bool, open: @escaping @MainActor @Sendable (NSUserActivity) -> Void) {
    self.isAllowed = isAllowed
    self.open = open
  }

  /// No new window: the share extension's, and a window's that the app gave none.
  public static let none = NewWindow(isAllowed: false) { _ in }

  /// Whether the page has Open in New Window, and a drag that opens a window: a list's page or a user's page, where
  /// several windows are allowed.
  public func offers(_ page: Page) -> Bool {
    isAllowed && page.opensInNewWindow
  }

  /// Opens a window with the page on top of Home. Nothing, where the page isn't offered.
  @MainActor
  public func callAsFunction(_ page: Page) {
    guard offers(page) else { return }
    open(page.newWindowActivity)
  }

  /// What a row's drag carries, so that a drop at the edge of the screen opens a window with the page: the page's user
  /// activity. Nil where the page isn't offered.
  public func dragItem(for page: Page) -> NSItemProvider? {
    guard offers(page) else { return nil }
    let provider = NSItemProvider()
    #if os(iOS)
      // iOS reads the activity to open the window, so it is visible beyond the app's process. It names the page by ID
      // only. The package's macOS build, for its tests, opens no window.
      provider.registerObject(page.newWindowActivity, visibility: .all)
    #endif
    return provider
  }
}

extension Page {
  /// The type of the user activity that opens a page in a new window. The app's `Info.plist` lists it.
  public static let newWindowActivityType = "com.codemonkeylabs.wishbone.open-page"

  /// The key of the page in the user activity's `userInfo`.
  static let newWindowActivityKey = "page"

  /// Whether the page can open in a window of its own: a list's page, or a user's page.
  public var opensInNewWindow: Bool {
    switch self {
    case .list, .user: true
    // A group's page has no Open in New Window.
    case .item, .gift, .people, .allUsers, .allGroups, .deactivatedUsers, .group, .occasions, .sharedOccasion,
      .profile:
      false
    }
  }

  /// The user activity that opens the page in a new window. It holds the page by ID only, and no title, no address,
  /// and no link. It is eligible for no search, no prediction, and no Handoff: see "Privacy from the system" in
  /// `docs/spec.md`.
  public var newWindowActivity: NSUserActivity {
    let activity = NSUserActivity(activityType: Self.newWindowActivityType)
    // A page is a few short strings, which always encode.
    let page = (try? JSONEncoder().encode(self)) ?? Data()
    activity.addUserInfoEntries(from: [Self.newWindowActivityKey: page])
    activity.isEligibleForSearch = false
    #if os(iOS)
      activity.isEligibleForPrediction = false
    #endif
    activity.isEligibleForHandoff = false
    activity.isEligibleForPublicIndexing = false
    return activity
  }

  /// The page that a user activity opens in a new window. Nil for an activity of another type, and for a page that
  /// doesn't open in a window of its own.
  public init?(newWindowActivity activity: NSUserActivity) {
    guard activity.activityType == Self.newWindowActivityType,
      let data = activity.userInfo?[Self.newWindowActivityKey] as? Data,
      let page = try? JSONDecoder().decode(Page.self, from: data), page.opensInNewWindow
    else { return nil }
    self = page
  }
}

extension WindowPlace {
  /// The place of a window opened for a page: Home, with the page on top of it, as a link from outside opens it. Lists
  /// and Gifts are at their first screens. A page whose thing is gone shows the "not found" page there.
  public init(opening page: Page) {
    self.init()
    self[pagesOn: .home] = [page]
  }
}

extension EnvironmentValues {
  /// Opening a page in a new window. Only the app gives one that opens a window.
  @Entry public var newWindow = NewWindow.none
}

extension View {
  /// A list's row or a person's row, which opens the page in a new window: Open in New Window in its context menu and
  /// as an accessibility action, and a drag that opens a window at the edge of the screen. Only where several windows
  /// are allowed. Elsewhere, the row is as it was.
  func opensInNewWindow(_ page: Page) -> some View {
    modifier(OpensInNewWindow(page: page))
  }
}

/// A row that opens its page in a new window. See `View.opensInNewWindow(_:)`.
private struct OpensInNewWindow: ViewModifier {
  let page: Page
  @Environment(\.newWindow) private var newWindow

  func body(content: Content) -> some View {
    if newWindow.offers(page) {
      content
        .contextMenu {
          OpenInNewWindowButton(page: page)
        }
        .onDrag { newWindow.dragItem(for: page) ?? NSItemProvider() }
        .accessibilityAction(named: Text("Open in New Window", bundle: #bundle)) {
          newWindow(page)
        }
    } else {
      content
    }
  }
}

/// Open in New Window, as a menu's item: in a row's context menu, and in the toolbar's menu of a list's page and of a
/// user's page. Nothing, where the page isn't offered.
///
/// **Provisional.** Plain default: a system menu item, with the SF Symbol of a new window.
struct OpenInNewWindowButton: View {
  let page: Page
  @Environment(\.newWindow) private var newWindow

  var body: some View {
    if newWindow.offers(page) {
      Button {
        newWindow(page)
      } label: {
        Label {
          Text("Open in New Window", bundle: #bundle)
        } icon: {
          Image(systemName: "macwindow.badge.plus")
        }
      }
    }
  }
}
