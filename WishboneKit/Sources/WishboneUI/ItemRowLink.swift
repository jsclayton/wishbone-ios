import SwiftUI
import WishboneSession

/// An item's row that opens the item's page, on a list's page and on a user's page. Its context menu has I'll get
/// this for a giver, from `can_claim` while they have no open gift on the item, Move to… from the item's `can_edit`
/// when another list can take it, Copy link when the item has a store link, and Edit and Delete from the item's
/// `can_edit` and `can_delete`. VoiceOver offers Open, I'll get this, Move to…, Copy link, Edit and Delete as the
/// row's actions: Move to… is the way to move an item without a drag. See Actions and Accessibility in
/// `docs/screens/list.md`.
///
/// **The context menu is the list's, not the row's** (`View.itemRowMenus(in:)`). A menu of the row's own fights the
/// drag of the row in a narrow window, as on an iPhone: the long press opens the menu, and the drag never starts. The
/// list's menu and its drag share the press: the menu opens, and a move of the finger lifts the row. So the row is
/// tagged with its item (`ItemRowTag`), and can't be selected: a tap opens the item's page. The menu asks the
/// row for what it does (`ItemRowRequests`), so the row's sheets, its confirmation and its claim stay its own.
///
/// Edit and Move to… open their sheets over the page, and Delete asks first, as on the item's page.
///
/// A claim from the row waits for the server, as on the item's page. A claim that made no gift says why under the
/// row's text, and the result is announced.
struct ItemRowLink: View {
  let item: UserPage.Item

  /// The user whose color the tile takes: the list's first recipient.
  let tileUserID: String
  let session: SessionModel

  /// The window's pages on this tab: the row pushes the item's page.
  @Binding var pages: [Page]

  /// What the list's context menu asks of the rows.
  @Environment(\.itemRowRequests) private var requests

  @State private var isClaiming = false
  @State private var said: String?
  @State private var granted = 0

  /// Whether the Edit item sheet shows.
  @State private var isEditing = false

  /// Whether the confirmation of Delete shows.
  @State private var isConfirmingDelete = false

  /// Whether the Move to… sheet shows.
  @State private var isMoving = false

  var body: some View {
    let copyLink = session.copyLink(ofItem: item.id)
    let offersClaim = session.offersClaim(onItem: item.id) && !isClaiming
    let row = session.item(id: item.id)
    let offersMove = session.moveTargets(ofItem: item.id) != nil
    NavigationLink(value: Page.item(id: item.id)) {
      VStack(alignment: .leading, spacing: 4) {
        ItemRowView(item: item, tileUserID: tileUserID)
        if isClaiming {
          Text("Claiming", bundle: #bundle)
        } else if let said {
          Text(said)
        }
      }
      .accessibilityElement(children: .combine)
    }
    // A drag within the app moves the item, from a list that the user can edit, and a drag to another app carries its
    // first store link and its title. The list of rows is the drag's container (`View.itemDragContainer(in:)`). See
    // `ItemDrag.swift`.
    .draggable(containerItemID: item.id)
    // A tap opens the item's page, and never selects the row. The list's context menu finds the row by its tag,
    // which the list gives it (`ItemRowTag`).
    .selectionDisabled()
    .onChange(of: requests?.request) { _, request in
      guard let request, request.itemID == item.id else { return }
      switch request.action {
      case .claim: Task { await claim() }
      case .move: isMoving = true
      case .edit: isEditing = true
      case .delete: isConfirmingDelete = true
      }
    }
    .accessibilityAction(named: Text("Open", bundle: #bundle)) {
      pages.append(.item(id: item.id))
    }
    .accessibilityActions {
      if offersClaim {
        ClaimButton { Task { await claim() } }
      }
      if offersMove {
        MoveToButton { isMoving = true }
      }
      if let copyLink {
        CopyLinkButton(url: copyLink)
      }
      if row?.canEdit == true {
        EditItemButton { isEditing = true }
      }
      if row?.canDelete == true {
        DeleteItemButton(title: item.row.title) { isConfirmingDelete = true }
      }
    }
    .sensoryFeedback(.success, trigger: granted)
    .sheet(isPresented: $isEditing) {
      if let row {
        EditItemSheet(item: row, session: session)
          // The sheet takes the keyboard, so Escape cancels it.
          .takesTheKeyboard()
      }
    }
    .sheet(isPresented: $isMoving) {
      MoveToSheet(itemID: item.id, session: session)
        .takesTheKeyboard()
    }
    .alert(DeleteItemWords.title(item: item.row.title), isPresented: $isConfirmingDelete) {
      Button(role: .destructive) {
        Task { await session.deleteItem(item.id) }
      } label: {
        DeleteItemWords.action(item: item.row.title)
      }
      Button(role: .cancel) {
      } label: {
        Text("Cancel", bundle: #bundle)
      }
    } message: {
      DeleteItemWords.message
    }
  }

  private func claim() async {
    guard !isClaiming else { return }
    isClaiming = true
    // The list's menu offers no I'll get this while the claim waits, as the row's own actions don't. The requests are
    // read once, before the claim waits: a row that left the screen meanwhile reads none, and the item would stay in
    // `claiming`, with no I'll get this in the menu.
    let requests = self.requests
    requests?.claimStarted(on: item.id)
    defer { requests?.claimEnded(on: item.id) }
    said = nil
    let outcome = await session.claim(item: item.id)
    isClaiming = false
    let words: String?
    if outcome == .claimed {
      granted += 1
      words = session.itemPage(id: item.id)?.claims.first.map(ClaimWords.line)
    } else {
      let recipients = session.item(id: item.id).flatMap { session.list(id: $0.listID) }?.recipientIDs ?? []
      said = ClaimWords.result(
        of: outcome, address: session.session.instance, recipients: recipients.compactMap { session.user(id: $0) })
      words = said
    }
    if let words { AccessibilityNotification.Announcement(words).post() }
  }
}

/// The tag of an item's row, by which the list's context menu finds the item (`View.itemRowMenus(in:)`). It is a type
/// of its own, so that no other row of the list, such as an invitation's, is taken for an item.
struct ItemRowTag: Hashable, Sendable {
  let itemID: String
}

/// What the list's context menu asks of an item's row: each request names the item and the action, and the row with
/// that item does it, with its own sheets, its confirmation and its claim. Each request is new, even for the same
/// action on the same item again.
@MainActor
@Observable
final class ItemRowRequests {
  /// An action of the menu, for the row to do.
  enum Action: Equatable {
    case claim, move, edit, delete
  }

  struct Request: Equatable {
    let itemID: String
    let action: Action
    fileprivate let serial: Int
  }

  /// The latest request.
  private(set) var request: Request?

  /// The items whose row's claim waits for the server. The menu offers no I'll get this on them.
  private(set) var claiming: Set<String> = []

  private var serial = 0

  /// The row of the item started a claim, which waits for the server.
  func claimStarted(on itemID: String) {
    claiming.insert(itemID)
  }

  /// The row's claim ended, with a gift or without one.
  func claimEnded(on itemID: String) {
    claiming.remove(itemID)
  }

  /// Asks the item's row to do the action.
  func ask(_ action: Action, of itemID: String) {
    serial += 1
    request = Request(itemID: itemID, action: action, serial: serial)
  }
}

extension EnvironmentValues {
  /// What the list's context menu asks of its item rows. Nil outside a list of item rows.
  @Entry var itemRowRequests: ItemRowRequests? = nil
}

extension View {
  /// The context menu of a list's item rows (`ItemRowLink`), as the list's own, so that it shares the press with the
  /// drag of a row in every window. A row's menu has I'll get this, Move to…, Copy link, Edit and Delete, as each is
  /// offered. Rows that aren't items have no menu from it.
  ///
  /// The list must take a selection for the menu to show: give it `List(selection: .constant(nil as ItemRowTag?))`.
  /// No item row can be selected.
  func itemRowMenus(in session: SessionModel) -> some View {
    modifier(ItemRowMenus(session: session))
  }
}

/// The context menu of a list's item rows. See `View.itemRowMenus(in:)`.
private struct ItemRowMenus: ViewModifier {
  let session: SessionModel
  @State private var requests = ItemRowRequests()

  func body(content: Content) -> some View {
    content
      .contextMenu(forSelectionType: ItemRowTag.self) { tags in
        // A row's menu is for one item. A selection of several is never made.
        if tags.count == 1, let tag = tags.first {
          ItemRowMenu(itemID: tag.itemID, session: session, requests: requests)
        }
      }
      .environment(\.itemRowRequests, requests)
  }
}

/// The context menu of one item's row.
private struct ItemRowMenu: View {
  let itemID: String
  let session: SessionModel
  let requests: ItemRowRequests

  var body: some View {
    let row = session.item(id: itemID)
    if session.offersClaim(onItem: itemID) && !requests.claiming.contains(itemID) {
      ClaimButton { requests.ask(.claim, of: itemID) }
    }
    if session.moveTargets(ofItem: itemID) != nil {
      MoveToButton { requests.ask(.move, of: itemID) }
    }
    if let copyLink = session.copyLink(ofItem: itemID) {
      CopyLinkButton(url: copyLink)
    }
    if row?.canEdit == true {
      EditItemButton { requests.ask(.edit, of: itemID) }
    }
    if let row, row.canDelete {
      DeleteItemButton(title: row.title) { requests.ask(.delete, of: itemID) }
    }
  }
}

/// I'll get this, on an item's row.
private struct ClaimButton: View {
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label {
        Text("I'll get this", bundle: #bundle)
      } icon: {
        Image(systemName: "gift")
      }
    }
  }
}

/// Edit, on an item's row.
private struct EditItemButton: View {
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label {
        Text("Edit", bundle: #bundle)
      } icon: {
        Image(systemName: "pencil")
      }
    }
  }
}

/// Delete, on an item's row: it asks first. Its label reads the action in full.
private struct DeleteItemButton: View {
  let title: String
  let action: () -> Void

  var body: some View {
    Button(role: .destructive, action: action) {
      Label {
        Text("Delete", bundle: #bundle)
      } icon: {
        Image(systemName: "trash")
      }
    }
    .accessibilityLabel(DeleteItemWords.action(item: title))
  }
}

/// Copy link: it copies an item's first store link, and nothing else.
struct CopyLinkButton: View {
  let url: URL

  var body: some View {
    Button {
      Pasteboard.copy(url)
    } label: {
      Label {
        Text("Copy link", bundle: #bundle)
      } icon: {
        Image(systemName: "link")
      }
    }
  }
}
