import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WishboneAPI
import WishboneSession

// A drag of an item between the app's windows, and where it can land. See "A drag between lists is a move", "Where an
// item can land", "One item for each drag" and "Dragging an item out to another app" in `docs/spec.md`, and the drop
// targets under Windows in `docs/screens/list.md`, `lists.md`, `tabs-and-sidebar.md` and `user.md`.
//
// **Within the app, the drag is a reference.** It carries the item's ID with this session's instance and user, and no
// content: no title, no claim state, no notes, no price. It is visible to this process only, so no other app reads it,
// and a drop from another session is refused. A drop is always a move, never a copy: the session model's Move to…, to
// the drop point or the end of another list, or its Reorder. Nothing asks first, and nothing says anything about gifts.
//
// **To another app, it is a link and a title** (`ItemDrag`). The same drag carries the item's first store link as a
// URL, and its title as text, for every app, and nothing else. Any item that the copy holds has them, so any item can
// be dragged out, also one that the user can't drag within the app: that one has no reference, and every in-app target
// refuses it.
//
// **A drop on a list's page lands at its point.** Each item's row is a target of its own: a drop on its top half lands
// before its item, and on its bottom half after it. The rest of the page takes a drop at the end. A person's page takes
// no item's drop yet (a drop from another app is `AddDrop`). See "Where an item can land" in `docs/spec.md`.
//
// **A target that refuses shows no highlight.** The drag that is on its way is known to every window (`ItemDrags`), so
// each target is a drop target only for a drag that it takes. It takes none from another session, of an item that the
// user can't edit, or of two items or more.

/// The in-app reference that a drag of an item carries: the item's ID, and the session's instance and user. Other
/// apps never read it: it is visible to this process only. See "Dragging an item out to another app" in
/// `docs/spec.md`.
nonisolated public struct ItemReference: Codable, Hashable, Identifiable, Sendable, Transferable {
  /// The item, by the ID that the copy has for it.
  public let itemID: String

  /// The session's instance address.
  public let instance: String

  /// The session's user.
  public let userID: String

  public var id: String { itemID }

  public init(itemID: String, instance: String, userID: String) {
    self.itemID = itemID
    self.instance = instance
    self.userID = userID
  }

  /// The reference to the item for a drag within the app. Nil when the item can't be dragged within the app: the copy
  /// doesn't hold it, or the user can't edit it or its list.
  @MainActor
  public init?(item id: String, in copy: some ItemDropCopy) {
    guard let item = copy.draggableItem(id) else { return nil }
    self.init(itemID: item.id, instance: copy.session.instance.text, userID: copy.session.userID)
  }

  /// Whether the reference is of the session: the same instance, and the same user.
  public func isOf(_ session: Session) -> Bool {
    instance == session.instance.text && userID == session.userID
  }

  public static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: .wishboneItemReference)
      .visibility(.ownProcess)
  }
}

/// What a drag of an item carries: to the app's own targets, its in-app reference, and to another app, its first store
/// link as a URL and its title as text (`ItemDragOut`). See "Dragging an item out to another app" in `docs/spec.md`.
///
/// - The in-app reference is visible to this process only, and only an item that the user can drag within the app has
///   one. An in-app target reads the reference and nothing else, so it decides as it did before the drag went out.
/// - The URL and the text are for every app. The URL is there only when the item has a store link. Neither holds the
///   instance's address, claim state, notes, a price, or a gift.
nonisolated public struct ItemDrag: Equatable, Identifiable, Sendable, Transferable {
  /// The item, by the ID of its row in the drag's container. Only the drag's container reads it: no representation
  /// carries it.
  public let id: String

  /// The in-app reference. Nil when the user can't drag the item within the app.
  public let reference: ItemReference?

  /// What another app gets.
  public let out: ItemDragOut

  public init(id: String, reference: ItemReference?, out: ItemDragOut) {
    self.id = id
    self.reference = reference
    self.out = out
  }

  /// The drag of an item that the copy holds. Nil when it doesn't hold it, and then there is no drag.
  @MainActor
  public init?(item id: String, in session: SessionModel) {
    guard let out = session.dragOut(ofItem: id) else { return nil }
    self.init(id: id, reference: ItemReference(item: id, in: session), out: out)
  }

  /// A representation that the drag has no value for throws Foundation's "no value", with no error type of the app's.
  /// Its condition keeps it from being asked for.
  public static var transferRepresentation: some TransferRepresentation {
    // The app's own targets: the reference, to this process only, as `ItemReference` gives it.
    ProxyRepresentation { (drag: ItemDrag) throws -> ItemReference in
      guard let reference = drag.reference else { throw CocoaError(.coderValueNotFound) }
      return reference
    }
    .visibility(.ownProcess)
    .exportingCondition { $0.reference != nil }
    // Another app: the first store link, as a URL, when there is one, then the title, as text. The link is the web
    // address type only, as URL's own representation gives it, so the drag never offers a file's address.
    DataRepresentation(exportedContentType: .url) { (drag: ItemDrag) async throws -> Data in
      guard let link = drag.out.link else { throw CocoaError(.coderValueNotFound) }
      return try await link.exported(as: .url)
    }
    .exportingCondition { $0.out.link != nil }
    ProxyRepresentation(exporting: \.out.title)
  }
}

extension UTType {
  /// The type of the in-app reference to an item. The app's `Info.plist` exports it.
  nonisolated public static let wishboneItemReference = UTType(exportedAs: "com.codemonkeylabs.wishbone.item-reference")
}

/// What the drop of an item reads from the session's copy. The session model gives it, and a test can give its own.
@MainActor
public protocol ItemDropCopy {
  /// The session that the copy is of.
  var session: Session { get }

  /// The item, when the user can drag it within the app: the copy holds it, and the user can edit it and its list.
  func draggableItem(_ id: String) -> DraggableItem?

  /// Whether the user can edit the list.
  func canEditList(_ id: String) -> Bool

  /// The server's ID for an ID that may be a stand-in's.
  func serverID(of id: String) -> String
}

/// An item that the user can drag within the app, as a drop reads it.
public struct DraggableItem: Equatable, Sendable {
  /// The item, by the server's ID.
  public let id: String

  /// Its list, by the server's ID.
  public let listID: String

  /// The lists that Move to… offers it, by the server's ID.
  public let moveTargets: Set<String>

  public init(id: String, listID: String, moveTargets: Set<String>) {
    self.id = id
    self.listID = listID
    self.moveTargets = moveTargets
  }
}

extension SessionModel: ItemDropCopy {
  public func draggableItem(_ id: String) -> DraggableItem? {
    guard let item = item(id: id), item.canEdit, list(id: item.listID)?.canEdit == true else { return nil }
    let targets = moveTargets(ofItem: item.id)?.targets.map(\.id) ?? []
    return DraggableItem(id: item.id, listID: item.listID, moveTargets: Set(targets))
  }

  public func canEditList(_ id: String) -> Bool {
    list(id: id)?.canEdit == true
  }
}

/// What a drop of an item does on a target, or whether the target takes the drag at all. Pure: the references in the
/// drag, the target, and the copy in; the move or the reorder out.
public enum ItemDrop: Equatable, Sendable {
  /// A move to another list: beside the neighbour, an item on that list, or at the end with none.
  case move(itemID: String, toList: String, beside: ItemNeighbour?)

  /// A reorder on the item's own list, beside an item that the page shows.
  case reorder(itemID: String, beside: ItemNeighbour)

  /// A place that takes a drag of an item, or refuses it.
  public enum Target: Equatable, Sendable {
    /// A list's page, or the items part of a person's page, which shows the list's items in the order given.
    case listPage(listID: String, sort: ListSort)

    /// A list's row, in the Lists tab or the sidebar.
    case listRow(listID: String)

    /// A person's row: never a target, because a person can have several lists.
    case personRow
  }

  /// Whether the target takes the drag, and so shows its highlight. It takes one item, by a reference of this
  /// session, that the user can edit on a list that they can edit:
  ///
  /// - A list's page takes it from another list that Move to… offers it, and from its own list in List order only,
  ///   as a reorder.
  /// - A list's row takes it from another list that Move to… offers it.
  /// - A person's row takes nothing.
  @MainActor
  public static func accepts(_ references: [ItemReference], on target: Target, in copy: some ItemDropCopy) -> Bool {
    guard let item = item(of: references, in: copy) else { return false }
    switch target {
    case .personRow:
      return false
    case .listRow(let listID):
      return item.moveTargets.contains(copy.serverID(of: listID))
    case .listPage(let listID, let sort):
      let listID = copy.serverID(of: listID)
      guard item.listID == listID else { return item.moveTargets.contains(listID) }
      return sort == .listOrder && copy.canEditList(listID)
    }
  }

  /// What a drop of the drag on the target does. Nil when the target refuses it, and for a reorder that leaves the
  /// item where it is.
  ///
  /// `point` is the item that the drop landed before, among `shown`, the IDs of the items that the page shows, in its
  /// order, and nil is after the last of them. A drop from another list on a list's page in List order lands there,
  /// before that item, with `list_id` and the neighbour. After the last item, on a page in another order, and on a
  /// list's row, it goes to the end, with `list_id` only. A drop from the list itself is a reorder, beside the item next
  /// to the point. See "Where an item can land" in `docs/spec.md`.
  @MainActor
  public static func drop(
    _ references: [ItemReference], on target: Target, before point: String?, shown: [String],
    in copy: some ItemDropCopy
  ) -> ItemDrop? {
    guard accepts(references, on: target, in: copy), let item = item(of: references, in: copy) else { return nil }
    switch target {
    case .personRow:
      return nil
    case .listRow(let listID):
      return .move(itemID: item.id, toList: copy.serverID(of: listID), beside: nil)
    case .listPage(let listID, let sort):
      let listID = copy.serverID(of: listID)
      let shown = shown.map(copy.serverID(of:))
      let point = point.flatMap { shown.firstIndex(of: copy.serverID(of: $0)) }
      guard item.listID == listID else {
        // In List order, before the item at the drop point. After the last item, and in another order, at the end.
        let neighbour = sort == .listOrder ? point.map { ItemNeighbour.before(shown[$0]) } : nil
        return .move(itemID: item.id, toList: listID, beside: neighbour)
      }
      guard sort == .listOrder, let index = shown.firstIndex(of: item.id),
        let neighbour = ItemNeighbour(movingFrom: index, to: point ?? shown.count, in: shown)
      else { return nil }
      return .reorder(itemID: item.id, beside: neighbour)
    }
  }

  /// The item that the drag holds, when it can be dropped at all: one reference, of this session, to an item that the
  /// user can drag within the app.
  @MainActor
  private static func item(of references: [ItemReference], in copy: some ItemDropCopy) -> DraggableItem? {
    guard references.count == 1, let reference = references.first, reference.isOf(copy.session) else { return nil }
    return copy.draggableItem(reference.itemID)
  }

  /// Makes the drop: the session model's Move to…, or its Reorder. A refusal from the server
  /// shows in `window`, the window of the drop.
  @MainActor
  func make(in session: SessionModel, from window: UUID?) async {
    switch self {
    case .move(let itemID, let listID, let neighbour):
      await session.moveItem(itemID, toList: listID, beside: neighbour, from: window)
    case .reorder(let itemID, let neighbour):
      await session.reorderItem(itemID, beside: neighbour, from: window)
    }
  }
}

/// The drag of an item that is on its way, in every window of the app: what each target reads to know whether it takes
/// the drag, so that a target that refuses it shows no highlight. A source's container gives the references of the
/// items in its drag when the drag starts, and again when the drag changes, and takes them out when it ends. A drag
/// that holds two items or more has a reference for each, and every target refuses it.
///
/// **Only the latest drag counts.** Targets read the drag that started last, of those that haven't ended. So a drag
/// whose end never came, as when its source went away during it, can't refuse the drags after it: the next drag that
/// starts takes its place. A timer would refuse every drag until it ran out, and a source that goes away can't tell
/// whether its drag goes on in another window. A drop decides from what the drag carries, not from this, so a target
/// that a stale drag left enabled can't make a wrong move.
@MainActor
@Observable
public final class ItemDrags {
  /// The one for the app: a drag goes from one window to another.
  public static let app = ItemDrags()

  /// The drags on their way, by the drag, the one that started last at the end, with the references of their items.
  private var drags: [(id: AnyHashable, references: [ItemReference])] = []

  public init() {}

  /// The references of the items in the latest drag on its way. Empty when there is none.
  public var dragged: [ItemReference] {
    drags.last?.references ?? []
  }

  /// A source's drag started, or its items changed. A drag that starts is the latest.
  public func update(_ drag: some Hashable & Sendable, holding references: [ItemReference]) {
    let id = AnyHashable(drag)
    if let index = drags.firstIndex(where: { $0.id == id }) {
      if drags[index].references != references { drags[index].references = references }
    } else {
      drags.append((id, references))
    }
  }

  /// A source's drag ended, with a drop or without one.
  public func ended(_ drag: some Hashable & Sendable) {
    let id = AnyHashable(drag)
    if drags.contains(where: { $0.id == id }) { drags.removeAll { $0.id == id } }
  }

  /// Whether a target takes the latest drag, and so is enabled and shows its highlight: a list's row, or a person's
  /// row. See `ItemDrop.accepts(_:on:in:)`.
  public func takes(on target: ItemDrop.Target, in copy: some ItemDropCopy) -> Bool {
    ItemDrop.accepts(dragged, on: target, in: copy)
  }

  /// Whether a list's page takes the latest drag, and so is enabled and shows its highlight: a move of an item from
  /// another list. A drag from the list itself is a reorder, which the page's `onMove` takes, never this target.
  public func takesAMove(onPage target: ItemDrop.Target, in copy: some ItemDropCopy) -> Bool {
    guard case .listPage(let listID, _) = target, ItemDrop.accepts(dragged, on: target, in: copy),
      let item = dragged.first.flatMap({ copy.draggableItem($0.itemID) })
    else { return false }
    return item.listID != copy.serverID(of: listID)
  }
}

extension EnvironmentValues {
  /// The drags of items on their way. Every window has the app's.
  @Entry var itemDrags: ItemDrags = .app
}

extension View {
  /// A list of item rows as a drag's source. Each row is `draggable(containerItemID:)` with its item's ID. The drag
  /// carries the item's first store link and its title to another app, and its in-app reference within the app, when
  /// the user can drag it within the app (`ItemDrag`). Every window knows while it is on its way.
  func itemDragContainer(in session: SessionModel) -> some View {
    modifier(ItemDragContainer(session: session))
  }

  /// A list's row, or a person's row, as a drop target. A list's row takes an item from another list that the user
  /// can edit, at the end, with the haptic of a drop. A person's row takes nothing, and shows no highlight.
  func itemDropTarget(_ target: ItemDrop.Target, in session: SessionModel) -> some View {
    modifier(ItemDropRow(target: target, session: session))
  }
}

/// The source of the drags of a list of item rows. See `View.itemDragContainer(in:)`.
private struct ItemDragContainer: ViewModifier {
  let session: SessionModel
  @Environment(\.itemDrags) private var drags

  func body(content: Content) -> some View {
    content
      .dragContainer(for: ItemDrag.self) { (ids: [String]) in
        // Every item that the copy holds can be dragged out. Only one that the user can drag within the app has a
        // reference.
        ids.compactMap { ItemDrag(item: $0, in: session) }
      }
      .onDragSessionUpdated { drag in
        switch drag.phase {
        case .initial, .active:
          // Every item of the drag, the ones that the user can't drag within the app too, so that a drag of two
          // items, or of an item that can't move, is refused.
          let references = drag.draggedItemIDs(for: String.self).map { id in
            ItemReference(itemID: id, instance: session.session.instance.text, userID: session.session.userID)
          }
          drags.update(drag.id, holding: references)
        default:
          drags.ended(drag.id)
        }
      }
  }
}

/// A row as a drop target. See `View.itemDropTarget(_:in:)`.
private struct ItemDropRow: ViewModifier {
  let target: ItemDrop.Target
  let session: SessionModel
  @Environment(\.itemDrags) private var drags
  @Environment(\.foregroundWindow) private var window
  @State private var drops = 0

  func body(content: Content) -> some View {
    content
      .dropDestination(
        for: ItemReference.self, isEnabled: drags.takes(on: target, in: session)
      ) { references, _ in
        guard let drop = ItemDrop.drop(references, on: target, before: nil, shown: [], in: session) else { return }
        drops += 1
        Task { await drop.make(in: session, from: window) }
      }
      .sensoryFeedback(.impact, trigger: drops)
  }
}

extension View {
  /// A list's page as the target of a drag from another list, where no item's row takes it
  /// (`View.itemDropPoint(onRow:of:shown:in:)`): the item goes to the end of the list, as on its row. A person's page
  /// is no target yet: see "Where an item can land" in `docs/spec.md`. The page takes only a drag that it accepts, so a
  /// page that refuses it shows no highlight. Each drop has the haptic of a drop. A drag from the list itself is a
  /// reorder, which the page's `onMove` takes, where the list allows it.
  func itemDropTarget(page target: ItemDrop.Target, in session: SessionModel) -> some View {
    modifier(ItemDropPage(target: target, session: session))
  }
}

/// A page as a drop target. See `View.itemDropTarget(page:in:)`.
private struct ItemDropPage: ViewModifier {
  let target: ItemDrop.Target
  let session: SessionModel
  @Environment(\.itemDrags) private var drags
  @Environment(\.foregroundWindow) private var window
  @State private var drops = 0

  func body(content: Content) -> some View {
    content
      .dropDestination(for: ItemReference.self, isEnabled: drags.takesAMove(onPage: target, in: session)) {
        references, _ in
        guard let drop = ItemDrop.drop(references, on: target, before: nil, shown: [], in: session) else { return }
        drops += 1
        Task { await drop.make(in: session, from: window) }
      }
      .sensoryFeedback(.impact, trigger: drops)
  }
}

extension ItemDrop {
  /// The drop point of a drop on an item's row: the item that the drop lands before, among `shown`, the IDs of the
  /// items that the page shows, in its order. A drop on the top half of the row lands before its item, and one on the
  /// bottom half before the next item, or after the last one (nil). `y` is the drop's place in the row, from its top,
  /// and `height` the row's height.
  public static func point(onRow itemID: String, at y: CGFloat, height: CGFloat, shown: [String]) -> String? {
    guard y >= height / 2 else { return itemID }
    guard let index = shown.firstIndex(of: itemID), shown.indices.contains(index + 1) else { return nil }
    return shown[index + 1]
  }
}

extension View {
  /// An item's row on a list's page as the target of a drag from another list: the item lands at the drop point,
  /// beside this row's item (`ItemDrop.point(onRow:at:height:shown:)`). The row takes only a drag that the page takes
  /// as a move, so it refuses one that the page refuses, with no highlight, and leaves a drag from its own list to the
  /// page's `onMove`. Each drop has the haptic of a drop.
  func itemDropPoint(
    onRow itemID: String, of target: ItemDrop.Target, shown: [String], in session: SessionModel
  ) -> some View {
    modifier(ItemDropPoint(itemID: itemID, target: target, shown: shown, session: session))
  }
}

/// An item's row as the target of a drop at a point. See `View.itemDropPoint(onRow:of:shown:in:)`.
///
/// The drop's location is in the window's coordinate space, not the row's, so the row keeps its frame in the window
/// and reads the drop's place in the row from it.
private struct ItemDropPoint: ViewModifier {
  let itemID: String
  let target: ItemDrop.Target
  let shown: [String]
  let session: SessionModel
  @Environment(\.itemDrags) private var drags
  @Environment(\.foregroundWindow) private var window

  /// The row's frame in the window.
  @State private var frame = CGRect.zero
  @State private var drops = 0

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: {
        frame = $0
      }
      .dropDestination(for: ItemReference.self, isEnabled: drags.takesAMove(onPage: target, in: session)) {
        references, drop in
        let point = ItemDrop.point(
          onRow: itemID, at: drop.location.y - frame.minY, height: frame.height, shown: shown)
        guard let made = ItemDrop.drop(references, on: target, before: point, shown: shown, in: session) else {
          return
        }
        drops += 1
        Task { await made.make(in: session, from: window) }
      }
      .sensoryFeedback(.impact, trigger: drops)
  }
}
