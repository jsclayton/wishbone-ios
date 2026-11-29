import CoreTransferable
import Foundation
import Testing
import UniformTypeIdentifiers
import WishboneAPI
import WishboneSession
import WishboneUI

/// A drag of an item within the app, and the drop's decision: which target takes which drag, and what a drop there
/// does. See "A drag between lists is a move", "Where an item can land", "One item for each drag" and "Dragging an
/// item out to another app" in `docs/spec.md`, and `ItemDrag.swift`. The session model's move and reorder, which a drop
/// makes, are tested against the real server in the package (`DropTests`, `ReorderTests`).
@Suite("Dragging an item", .timeLimit(.minutes(1)))
@MainActor
struct ItemDragTests {
  /// A copy with three lists: A (a1, a2, a3) and B (b1, b2), which the user can edit, and C (c1), which they can't.
  /// Move to… offers each item of A the list B, and each item of B the list A.
  final class Copy: ItemDropCopy {
    let session: Session
    let items: [String: DraggableItem]
    let editable: Set<String> = ["a", "b"]

    init() throws {
      session = Session(
        instance: try #require(InstanceAddress("https://wishbone.example")), token: "token", userID: "me")
      var items: [String: DraggableItem] = [:]
      for id in ["a1", "a2", "a3"] {
        items[id] = DraggableItem(id: id, listID: "a", moveTargets: ["b"])
      }
      for id in ["b1", "b2"] {
        items[id] = DraggableItem(id: id, listID: "b", moveTargets: ["a"])
      }
      self.items = items
    }

    func draggableItem(_ id: String) -> DraggableItem? { items[id] }
    func canEditList(_ id: String) -> Bool { editable.contains(id) }
    func serverID(of id: String) -> String { id }
  }

  private func reference(_ id: String, user: String = "me", instance: String = "https://wishbone.example")
    -> ItemReference
  {
    ItemReference(itemID: id, instance: instance, userID: user)
  }

  // MARK: - 1. The in-app reference

  @Test(
    """
    The in-app reference has the item's ID and the session's instance and user, and nothing else, as its own type \
    only. An item that the user can't edit, or that the copy doesn't hold, has none
    """
  )
  func inAppReference() async throws {
    let copy = try Copy()
    let made = try #require(ItemReference(item: "a2", in: copy))
    #expect(made == reference("a2"))

    // The fields equal an allow list exactly: no title, no claim state, no notes, no price.
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: String]
    #expect(encoded == ["itemID": "a2", "instance": "https://wishbone.example", "userID": "me"])

    // Only the app's own type, which the app declares, and only to this process: never text or a link, and nothing
    // that another app reads.
    #expect(ItemReference.exportedContentTypes(visibility: .ownProcess) == [.wishboneItemReference])
    #expect(ItemReference.exportedContentTypes(visibility: .all).isEmpty)
    #expect(ItemReference.exportedContentTypes(visibility: .team).isEmpty)
    #expect(UTType.wishboneItemReference.isDeclared)
    let data = try await made.exported(as: .wishboneItemReference)
    #expect(try JSONDecoder().decode(ItemReference.self, from: data) == made)

    #expect(ItemReference(item: "c1", in: copy) == nil)
    #expect(ItemReference(item: "z9", in: copy) == nil)
  }

  // MARK: - 2. Where it lands

  @Test(
    """
    A drop on another list's page lands at the drop point: before the item that it lands before, with list_id and \
    that neighbour, and after the last item, or on the rest of the page, at the end, with list_id only. A drop on \
    its row goes to the end. A drop on the item's own list is a reorder, beside the item next to the drop point
    """
  )
  func landing() throws {
    let copy = try Copy()
    let page = ItemDrop.Target.listPage(listID: "b", sort: .listOrder)
    let onB = ["b1", "b2"]
    func drop(_ id: String, on target: ItemDrop.Target, before point: String?, shown: [String]) -> ItemDrop? {
      ItemDrop.drop([reference(id)], on: target, before: point, shown: shown, in: copy)
    }

    // A list's page: at the drop point.
    #expect(ItemDrop.accepts([reference("a2")], on: page, in: copy))
    #expect(drop("a2", on: page, before: "b1", shown: onB) == .move(itemID: "a2", toList: "b", beside: .before("b1")))
    #expect(drop("a2", on: page, before: "b2", shown: onB) == .move(itemID: "a2", toList: "b", beside: .before("b2")))
    // After the last item, on an empty page, and before an item that the page doesn't show: the end.
    #expect(drop("a2", on: page, before: nil, shown: onB) == .move(itemID: "a2", toList: "b", beside: nil))
    #expect(drop("a2", on: page, before: nil, shown: []) == .move(itemID: "a2", toList: "b", beside: nil))
    #expect(drop("a2", on: page, before: "b9", shown: onB) == .move(itemID: "a2", toList: "b", beside: nil))

    // A list's row: list_id only.
    let row = ItemDrop.Target.listRow(listID: "b")
    #expect(ItemDrop.accepts([reference("a2")], on: row, in: copy))
    #expect(drop("a2", on: row, before: nil, shown: []) == .move(itemID: "a2", toList: "b", beside: nil))

    // Its own list: a reorder, position only, beside the item next to the drop point.
    let own = ItemDrop.Target.listPage(listID: "a", sort: .listOrder)
    let onA = ["a1", "a2", "a3"]
    #expect(ItemDrop.accepts([reference("a3")], on: own, in: copy))
    #expect(drop("a3", on: own, before: "a1", shown: onA) == .reorder(itemID: "a3", beside: .before("a1")))
    #expect(drop("a1", on: own, before: nil, shown: onA) == .reorder(itemID: "a1", beside: .after("a3")))
    #expect(drop("a1", on: own, before: "a3", shown: onA) == .reorder(itemID: "a1", beside: .after("a2")))
    // Where it is already: nothing to do.
    #expect(drop("a1", on: own, before: "a2", shown: onA) == nil)
    #expect(drop("a3", on: own, before: nil, shown: onA) == nil)
  }

  @Test(
    """
    A drop on the top half of an item's row lands before its item, and one on the bottom half before the next item, \
    or after the last one
    """
  )
  func pointOnARow() {
    let shown = ["b1", "b2", "b3"]
    #expect(ItemDrop.point(onRow: "b2", at: 0, height: 60, shown: shown) == "b2")
    #expect(ItemDrop.point(onRow: "b2", at: 29.9, height: 60, shown: shown) == "b2")
    #expect(ItemDrop.point(onRow: "b2", at: 30, height: 60, shown: shown) == "b3")
    #expect(ItemDrop.point(onRow: "b2", at: 60, height: 60, shown: shown) == "b3")
    #expect(ItemDrop.point(onRow: "b3", at: 45, height: 60, shown: shown) == nil)
    #expect(ItemDrop.point(onRow: "b1", at: 10, height: 60, shown: shown) == "b1")
    // A drop just outside the row's frame, as the system reports one at its edge, still counts for its side.
    #expect(ItemDrop.point(onRow: "b1", at: -4, height: 60, shown: shown) == "b1")
    #expect(ItemDrop.point(onRow: "b1", at: 64, height: 60, shown: shown) == "b2")
  }

  // MARK: - 3. What is refused

  @Test(
    """
    A drop is refused, with no highlight, on a target that the user can't edit, of an item that they can't edit, \
    from another session, of a second item, and on a person's row
    """
  )
  func refused() throws {
    let copy = try Copy()
    func isRefused(_ references: [ItemReference], on target: ItemDrop.Target) -> Bool {
      !ItemDrop.accepts(references, on: target, in: copy)
        && ItemDrop.drop(references, on: target, before: nil, shown: ["b1"], in: copy) == nil
    }
    // A target that the user can't edit.
    #expect(isRefused([reference("a1")], on: .listPage(listID: "c", sort: .listOrder)))
    #expect(isRefused([reference("a1")], on: .listRow(listID: "c")))
    // An item on a list that the user can't edit, and one that the copy doesn't hold.
    #expect(isRefused([reference("c1")], on: .listPage(listID: "b", sort: .listOrder)))
    #expect(isRefused([reference("c1")], on: .listRow(listID: "b")))
    #expect(isRefused([reference("z9")], on: .listRow(listID: "b")))
    // Another session: another user, or another instance.
    #expect(isRefused([reference("a1", user: "you")], on: .listRow(listID: "b")))
    #expect(isRefused([reference("a1", instance: "https://other.example")], on: .listRow(listID: "b")))
    #expect(isRefused([reference("a1", user: "you")], on: .listPage(listID: "a", sort: .listOrder)))
    // A second item, from one list or from two.
    #expect(isRefused([reference("a1"), reference("a2")], on: .listRow(listID: "b")))
    #expect(isRefused([reference("a1"), reference("b1")], on: .listPage(listID: "b", sort: .listOrder)))
    // A person's row, and a list's row of the item's own list.
    #expect(isRefused([reference("a1")], on: .personRow))
    #expect(isRefused([reference("a1")], on: .listRow(listID: "a")))
    // No drag at all.
    #expect(isRefused([], on: .listRow(listID: "b")))
  }

  // MARK: - 4. A list in another order

  @Test(
    """
    On a list shown by price or by newest, a drop from another list goes to the end, wherever it lands, and a \
    reorder is refused
    """
  )
  func sorted() throws {
    let copy = try Copy()
    for sort in [ListSort.price, .newest] {
      let page = ItemDrop.Target.listPage(listID: "b", sort: sort)
      #expect(ItemDrop.accepts([reference("a2")], on: page, in: copy))
      let drop = ItemDrop.drop([reference("a2")], on: page, before: "b1", shown: ["b2", "b1"], in: copy)
      #expect(drop == .move(itemID: "a2", toList: "b", beside: nil))

      let own = ItemDrop.Target.listPage(listID: "b", sort: sort)
      #expect(!ItemDrop.accepts([reference("b2")], on: own, in: copy))
      #expect(ItemDrop.drop([reference("b2")], on: own, before: "b1", shown: ["b2", "b1"], in: copy) == nil)
    }
  }

  // MARK: - 5. The drag on its way, and each target's highlight

  @Test(
    """
    A target is enabled, and shows its highlight, only for the drag on its way that it takes: never with no drag, \
    never for two items, and no longer once the drag ended
    """
  )
  func highlight() throws {
    let copy = try Copy()
    let drags = ItemDrags()
    let row = ItemDrop.Target.listRow(listID: "b")
    let page = ItemDrop.Target.listPage(listID: "b", sort: .listOrder)
    let own = ItemDrop.Target.listPage(listID: "a", sort: .listOrder)
    func lit() -> [Bool] {
      [
        drags.takes(on: row, in: copy), drags.takesAMove(onPage: page, in: copy),
        drags.takesAMove(onPage: own, in: copy), drags.takes(on: .listRow(listID: "c"), in: copy),
        drags.takes(on: .personRow, in: copy),
      ]
    }
    // No drag: nothing is enabled.
    #expect(drags.dragged.isEmpty)
    #expect(lit() == [false, false, false, false, false])

    // One item: another list's row and page take it. Its own list's page takes it as a reorder through `onMove`,
    // never as a move. A list that the user can't edit, and a person's row, refuse it.
    drags.update("drag", holding: [reference("a1")])
    #expect(drags.dragged == [reference("a1")])
    #expect(lit() == [true, true, false, false, false])

    // A second item joins the drag: every target refuses it.
    drags.update("drag", holding: [reference("a1"), reference("a2")])
    #expect(drags.dragged.count == 2)
    #expect(lit() == [false, false, false, false, false])

    // The drag ends: it is taken out, and nothing is enabled.
    drags.ended("drag")
    #expect(drags.dragged.isEmpty)
    #expect(lit() == [false, false, false, false, false])
  }

  @Test(
    """
    Only the latest drag counts: a drag whose end never came can't refuse the drags after it, and an older drag \
    counts again once a newer one ended
    """
  )
  func staleDrag() throws {
    let copy = try Copy()
    let drags = ItemDrags()
    let row = ItemDrop.Target.listRow(listID: "b")
    // A drag of two items whose end never came, as when its source went away during it.
    drags.update("stale", holding: [reference("a1"), reference("a2")])
    #expect(!drags.takes(on: row, in: copy))

    // The next drag takes its place.
    drags.update("next", holding: [reference("a3")])
    #expect(drags.dragged == [reference("a3")])
    #expect(drags.takes(on: row, in: copy))
    // A change to the older drag doesn't take the place of the newer one.
    drags.update("stale", holding: [reference("a1")])
    #expect(drags.dragged == [reference("a3")])

    // The newer drag ends: the older one counts again, until a drag after it starts.
    drags.ended("next")
    #expect(drags.dragged == [reference("a1")])
    drags.update("last", holding: [reference("b1")])
    #expect(drags.dragged == [reference("b1")])
    #expect(drags.takes(on: .listRow(listID: "a"), in: copy))
    #expect(!drags.takes(on: row, in: copy))
  }

  // MARK: - 6. A drag out to another app

  @Test(
    """
    Another app is offered only the item's first store link, as a URL, and its title, as text. The in-app reference \
    is offered only inside the app, and only for an item that the user can drag within the app
    """
  )
  func dragOut() async throws {
    let link = try #require(URL(string: "https://cheap.example/kite"))
    let reference = reference("a2")
    let full = ItemDrag(id: "a2", reference: reference, out: ItemDragOut(link: link, title: "Kite"))

    // The types, by who may read them. Another app, in the team or not, reads a URL and text only.
    let all = ItemDrag.exportedContentTypes(visibility: .all)
    #expect(all == [.url, .utf8PlainText])
    #expect(ItemDrag.exportedContentTypes(visibility: .team) == all)
    #expect(!all.contains(.wishboneItemReference))
    #expect(ItemDrag.exportedContentTypes(visibility: .ownProcess) == [.wishboneItemReference] + all)

    // What a drag holds, item by item, as the system's item provider has it: each type that the drag registers.
    func registered(_ drag: ItemDrag) -> [String] {
      let provider = NSItemProvider()
      provider.register(drag)
      return provider.registeredTypeIdentifiers
    }
    let types = (
      reference: UTType.wishboneItemReference.identifier, url: UTType.url.identifier,
      text: UTType.utf8PlainText.identifier
    )
    #expect(registered(full) == [types.reference, types.url, types.text])
    // An item that the user can't drag within the app has no reference. With no store link, only the title.
    let out = ItemDrag(id: "c1", reference: nil, out: ItemDragOut(link: link, title: "Kite"))
    #expect(registered(out) == [types.url, types.text])
    let titleOnly = ItemDrag(id: "c1", reference: nil, out: ItemDragOut(link: nil, title: "Mug"))
    #expect(registered(titleOnly) == [types.text])

    // What each type carries: the link, as the system archives a URL, the title, and the reference with its three
    // fields only.
    #expect(try await full.exported(as: .url) == (try await link.exported(as: .url)))
    #expect(String(decoding: try await full.exported(as: .utf8PlainText), as: UTF8.self) == "Kite")
    #expect(String(decoding: try await titleOnly.exported(as: .utf8PlainText), as: UTF8.self) == "Mug")
    let data = try await full.exported(as: .wishboneItemReference)
    #expect(try JSONDecoder().decode(ItemReference.self, from: data) == reference)
    let encoded = try JSONSerialization.jsonObject(with: data) as? [String: String]
    #expect(encoded == ["itemID": "a2", "instance": "https://wishbone.example", "userID": "me"])

    // An in-app target reads the reference from the drag, as from a drag of the reference alone.
    let provider = NSItemProvider()
    provider.register(full)
    #expect(try await load(ItemReference.self, from: provider) == reference)
    #expect(try await load(URL.self, from: provider) == link)
    #expect(try await load(String.self, from: provider) == "Kite")

    // Another app loads the link and the title as the system's own classes.
    #expect(try await object(NSURL.self, as: URL.self, from: provider) == link)
    #expect(try await object(NSString.self, as: String.self, from: provider) == "Kite")
  }

  /// The object of the class that the item provider holds, as another app loads it, as its Swift value.
  private func object<Value: Sendable>(
    _ type: any NSItemProviderReading.Type, as value: Value.Type, from provider: NSItemProvider
  ) async throws -> Value? {
    try await withCheckedThrowingContinuation { continuation in
      _ = provider.loadObject(ofClass: type) { object, error in
        if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: object as? Value) }
      }
    }
  }

  /// The value of the type that the item provider holds, as a drop target loads it.
  private func load<Value: Transferable & Sendable>(_ type: Value.Type, from provider: NSItemProvider) async throws
    -> Value
  {
    try await withCheckedThrowingContinuation { continuation in
      _ = provider.loadTransferable(type: type) { continuation.resume(with: $0) }
    }
  }
}
