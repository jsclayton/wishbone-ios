import Foundation
import Testing
import WishboneAPI
import WishboneSession
import WishboneUI

/// A drop from another app starts an add: which targets take it, and the list that the form opens on. See "A drop
/// from another app starts an add" in `docs/spec.md`, and `AddDrop.swift`. What the search reads from the drop, and
/// that nothing is made until Add, are tested against the real server in the package (`DropToAddTests`).
@Suite("A drop from another app", .timeLimit(.minutes(1)))
@MainActor
struct AddDropTests {
  /// A copy with two lists: A, which the user can edit, and C, which they can't.
  final class Copy: ItemDropCopy {
    let session: Session

    init() throws {
      session = Session(
        instance: try #require(InstanceAddress("https://wishbone.example")), token: "token", userID: "me")
    }

    func draggableItem(_ id: String) -> DraggableItem? {
      id == "a1" ? DraggableItem(id: "a1", listID: "a", moveTargets: []) : nil
    }

    func canEditList(_ id: String) -> Bool { id == "a" }
    func serverID(of id: String) -> String { id }
  }

  private static let link = DroppedThing.thing(.link(URL(string: "https://shop.example/kite")!))
  private static let text = DroppedThing.thing(.text("A red kite"))

  private static func photo() -> DroppedThing {
    .thing(.photo(Photo(data: Data([0xFF, 0xD8, 0xFF]), untitled: "Photo from Jul 4, 2026")))
  }

  @Test(
    """
    The Add screen and an editable list's page take one link, one text, or one image from another app. A list's row, \
    a list that can't be edited, a drop of several, a drop from the app itself, and any drop while an item's drag is \
    on its way, take none
    """
  )
  func whichTargetsTakeIt() throws {
    let copy = try Copy()
    let photo = Self.photo()
    let page = AddDrop.Target.listPage(listID: "a")
    func drop(
      _ things: [DroppedThing], count: Int? = nil, fromAnotherApp: Bool = true, on target: AddDrop.Target,
      dragging: [ItemReference] = []
    ) -> AddDrop? {
      AddDrop.drop(
        things, itemsInDrag: count ?? things.count, isFromAnotherApp: fromAnotherApp, on: target, dragging: dragging,
        in: copy)
    }

    // One link, one text, or one image, on the Add screen and on a list's page that the user can edit.
    for thing in [Self.link, Self.text, photo] {
      #expect(drop([thing], on: .addScreen)?.dropped == thing)
      #expect(drop([thing], on: page)?.dropped == thing)
    }
    #expect(AddDrop.takes(on: .addScreen, dragging: [], in: copy))
    #expect(AddDrop.takes(on: page, dragging: [], in: copy))

    // A list's row, and a list that the user can't edit: no highlight, and no add.
    let row = AddDrop.Target.listRow(listID: "a")
    let other = AddDrop.Target.listPage(listID: "c")
    #expect(!AddDrop.takes(on: row, dragging: [], in: copy))
    #expect(!AddDrop.takes(on: other, dragging: [], in: copy))
    #expect(drop([Self.link], on: row) == nil)
    #expect(drop([Self.link], on: other) == nil)

    // A drop of several, also of several that the app read only one of, and a drop of nothing.
    #expect(drop([Self.link, Self.text], on: .addScreen) == nil)
    #expect(drop([photo, photo], on: page) == nil)
    #expect(drop([Self.link], count: 2, on: .addScreen) == nil)
    #expect(drop([], count: 1, on: page) == nil)

    // A drag in the app itself: an item's drag carries its link and its title for other apps, and is never an add.
    // While it is on its way, no target takes anything, so none shows a highlight. A drop from the app's own drag
    // session does nothing.
    let item = ItemReference(itemID: "a1", instance: "https://wishbone.example", userID: "me")
    #expect(!AddDrop.takes(on: .addScreen, dragging: [item], in: copy))
    #expect(!AddDrop.takes(on: page, dragging: [item], in: copy))
    #expect(drop([Self.link], on: page, dragging: [item]) == nil)
    #expect(drop([Self.link], fromAnotherApp: false, on: .addScreen) == nil)
    #expect(drop([Self.text], fromAnotherApp: false, on: page) == nil)
  }

  @Test("A drop on a list's page gives the form fixed to that list. A drop on the Add screen gives the primary list")
  func whichList() throws {
    let copy = try Copy()
    let found = SearchOutcome.form(ItemDraft())

    // A list's page: the Add screen's sheet, fixed to the list, searching the drop as it opens.
    let onPage = try #require(
      AddDrop.drop(
        [Self.link], itemsInDrag: 1, isFromAnotherApp: true, on: .listPage(listID: "a"), dragging: [], in: copy))
    #expect(onPage.fixedListID == "a")
    var sheet = onPage.screen
    #expect(sheet.fixedListID == "a")
    let start = sheet.startSearch(ofDrop: onPage.dropped)
    let started = try #require(start)
    #expect(started.input == .link("https://shop.example/kite", store: "shop.example"))
    let ended = sheet.searchEnded(started.id, with: found)
    let fixed = try #require(ended)
    #expect(fixed.listID == "a")
    #expect(fixed.isFixedToList)

    // The Add screen in its place: the form opens on the primary list (no list picked), as every add starts.
    let onScreen = try #require(
      AddDrop.drop([Self.text], itemsInDrag: 1, isFromAnotherApp: true, on: .addScreen, dragging: [], in: copy))
    #expect(onScreen.fixedListID == nil)
    var screen = AddScreenState(text: "kept")
    let search = screen.startSearch(ofDrop: onScreen.dropped)
    let searched = try #require(search)
    #expect(searched.input == .words("A red kite"))
    let answer = screen.searchEnded(searched.id, with: found)
    let primary = try #require(answer)
    #expect(primary.listID == nil)
    #expect(!primary.isFixedToList)
    #expect(screen.text == "kept")
  }
}
