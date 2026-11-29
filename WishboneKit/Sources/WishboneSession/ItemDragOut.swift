import Foundation

/// What a drag of an item carries to another app: its first store link, in the session's user's order, and its title.
/// Nothing else: no claim state, no notes, no price, no gift, and no address on the instance. Whoever gets the drop
/// sees it, so it is a system surface in effect, and the secrecy suite holds its fields to an allow list. See
/// "Dragging an item out to another app" and "The rule for system surfaces" in `docs/spec.md`.
///
/// For the app's own targets, the same drag also carries the in-app reference (`ItemReference`, in `WishboneUI`), which
/// no other app reads.
public struct ItemDragOut: Hashable, Sendable {
  /// The item's first store link, in the session's user's order, as Copy link copies it. Nil when it has none, and
  /// then the drag carries the title only.
  public let link: URL?

  /// The item's title.
  public let title: String

  public init(link: URL?, title: String) {
    self.link = link
    self.title = title
  }
}

extension ItemPage {
  /// What a drag of the item's title carries to another app: the same as a drag of its row.
  public var dragOut: ItemDragOut {
    ItemDragOut(link: copyLink, title: item.title)
  }
}

extension SessionModel {
  /// What a drag of the item carries to another app. Any item that the copy holds can be dragged out, from a list that
  /// the user can edit or not. Nil when the copy doesn't hold it.
  public func dragOut(ofItem id: String) -> ItemDragOut? {
    guard let item = item(id: id) else { return nil }
    return ItemDragOut(link: copyLink(ofItem: item.id), title: item.title)
  }
}
