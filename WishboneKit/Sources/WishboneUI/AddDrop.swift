import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WishboneAPI
import WishboneSession

// A drop from another app starts an add. See "A drop from another app starts an add" in `docs/spec.md`, and the drop
// targets under Windows in `docs/screens/add.md`, `list.md`, `user.md` and `lists.md`.
//
// **The targets** are the Add screen, a list's page that the user can edit, and the items part of a person's page when
// the user can edit that list. A list's row is not one: a drop on a row is a move, with no form.
//
// **Only from another app.** A drag that starts in this app is never an add: an item's drag carries its store link and
// its title for other apps, and the app's own process sees them too. So a target refuses every drag while an item's
// drag is on its way (`ItemDrags`), and shows no highlight, and a drop from this app's own drag session does nothing.
//
// **One thing.** A drop of several is refused. The one thing is read as a share reads it (`SearchInput(shared:)`): a
// link or a text goes to `POST /search`, and an image goes as a photo. The form opens filled in: on the Add screen, on
// the screen's own list (the primary list in its place), and on a list's page, in the Add screen's sheet, fixed to
// that list, as its Add item row opens it. Nothing is made until the user taps Add.

/// One thing that a drop from another app holds, as the app reads it: an image as a photo, a web address as a link,
/// and a text. The drop asks for them in that order, so an image that comes with its address is a photo.
nonisolated public struct AddDropItem: Sendable, Transferable {
  public let dropped: DroppedThing

  public init(_ dropped: DroppedThing) {
    self.dropped = dropped
  }

  public static var transferRepresentation: some TransferRepresentation {
    // The file is there only while this runs, so the photo is made from it here, at the size that the app sends.
    FileRepresentation(importedContentType: .image) { received in
      let photo = Photo(fileAt: received.file, longestSide: Photo.longestSide, untitled: PhotoWords.untitled)
      return AddDropItem(photo.map { .thing(.photo($0)) } ?? .unreadablePhoto)
    }
    ProxyRepresentation(importing: { (url: URL) in AddDropItem(.thing(.link(url))) })
    ProxyRepresentation(importing: { (text: String) in AddDropItem(.thing(.text(text))) })
  }
}

/// A drop from another app that a target took: the thing, and the list that the form is fixed to. Pure: the target,
/// the drop, and the copy in; the add out. See "A drop from another app starts an add" in `docs/spec.md`.
public struct AddDrop: Equatable, Sendable {
  /// The list that the form is fixed to: the list's page's. Nil on the Add screen, whose form opens on the screen's
  /// own list: the primary list in its place, or the list of its sheet.
  public let fixedListID: String?

  /// What the drop holds.
  public let dropped: DroppedThing

  public init(fixedListID: String?, dropped: DroppedThing) {
    self.fixedListID = fixedListID
    self.dropped = dropped
  }

  /// A place that a drop from another app can land on.
  public enum Target: Equatable, Sendable {
    /// The Add screen, in its place or in a list's sheet.
    case addScreen

    /// A list's page, or the items part of a person's page, which shows the list's items.
    case listPage(listID: String)

    /// A list's row, in the Lists tab or the sidebar: never a target of a drop from another app.
    case listRow(listID: String)
  }

  /// Whether the target takes a drop from another app now, and so is enabled and shows its highlight. The Add screen
  /// does, and a list's page that the user can edit. A list's row never does. None does while an item's drag in the
  /// app is on its way (`references`, from `ItemDrags`): a drag in the app is never an add.
  @MainActor
  public static func takes(on target: Target, dragging references: [ItemReference], in copy: some ItemDropCopy) -> Bool
  {
    guard references.isEmpty else { return false }
    switch target {
    case .addScreen:
      return true
    case .listPage(let listID):
      return copy.canEditList(copy.serverID(of: listID))
    case .listRow:
      return false
    }
  }

  /// What the drop does on the target. Nil when the target refuses it: a target that takes no drop now, a drop from
  /// this app's own drag session, and a drop of several things or of none.
  ///
  /// - Parameters:
  ///   - things: What the drop gave, as the app read it.
  ///   - itemsInDrag: How many things the drag holds, also the ones that the app couldn't read.
  ///   - isFromAnotherApp: Whether the drag started in another app.
  @MainActor
  public static func drop(
    _ things: [DroppedThing], itemsInDrag: Int, isFromAnotherApp: Bool, on target: Target,
    dragging references: [ItemReference], in copy: some ItemDropCopy
  ) -> AddDrop? {
    guard isFromAnotherApp, itemsInDrag == 1, things.count == 1, let thing = things.first,
      takes(on: target, dragging: references, in: copy)
    else { return nil }
    switch target {
    case .addScreen:
      return AddDrop(fixedListID: nil, dropped: thing)
    case .listPage(let listID):
      return AddDrop(fixedListID: listID, dropped: thing)
    case .listRow:
      return nil
    }
  }

  /// The Add screen that a drop on a list's page opens in a sheet: fixed to the list. On the Add screen, the drop
  /// starts the search on the screen as it is.
  public var screen: AddScreenState {
    AddScreenState(fixedTo: fixedListID)
  }
}

extension View {
  /// The Add screen, a list's page, or the items part of a person's page, as the target of a drop from another app:
  /// one link, text or image, which `perform` opens the form with. It takes a drop only where `AddDrop` says, and shows
  /// no highlight elsewhere. Each drop has the haptic of a drop.
  func addDropTarget(
    _ target: AddDrop.Target, in session: SessionModel, perform: @escaping (AddDrop) -> Void
  ) -> some View {
    modifier(AddDropTarget(target: target, session: session, perform: perform))
  }

  /// The Add screen in a sheet, fixed to the list, for a drop on a list's page or on a person's items part. The sheet
  /// searches the drop as it opens.
  func addDropSheet(_ drop: Binding<AddDropSheet?>, in session: SessionModel) -> some View {
    sheet(item: drop) { AddSheet(session: session, drop: $0.drop) }
  }
}

/// A drop on a list's page, while its sheet shows.
struct AddDropSheet: Identifiable {
  let id = UUID()
  let drop: AddDrop
}

/// A target of a drop from another app. See `View.addDropTarget(_:in:perform:)`.
private struct AddDropTarget: ViewModifier {
  let target: AddDrop.Target
  let session: SessionModel
  let perform: (AddDrop) -> Void
  @Environment(\.itemDrags) private var drags
  @State private var drops = 0

  func body(content: Content) -> some View {
    content
      .dropDestination(
        for: AddDropItem.self, isEnabled: AddDrop.takes(on: target, dragging: drags.dragged, in: session)
      ) { items, drop in
        guard
          let made = AddDrop.drop(
            items.map(\.dropped), itemsInDrag: drop.itemsCount, isFromAnotherApp: drop.localSession == nil,
            on: target, dragging: drags.dragged, in: session)
        else { return }
        drops += 1
        perform(made)
      }
      .sensoryFeedback(.impact, trigger: drops)
  }
}
