import Foundation

// A drop from another app starts an add. See "A drop from another app starts an add" in `docs/spec.md`, and the drop
// targets under Windows in `docs/screens/add.md`, `list.md` and `user.md`.
//
// The drop is read as a share is: a link or a text goes to `POST /search` as a link (a text's first web link) or as
// words, and an image goes as a photo. Nothing is made until the user taps Add on the form. Where the drop lands, and
// which drags a target takes, is `AddDrop` in `WishboneUI`.

/// The one thing that a drop from another app holds, as the app read it: a link, a text or an image, as a share has
/// them, or an image that the device couldn't read.
public enum DroppedThing: Sendable, Equatable {
  /// A link, a text or a photo.
  case thing(SharedThing)

  /// An image file that the device couldn't read as an image. Nothing is sent, and the Add screen's line says why.
  case unreadablePhoto
}

extension AddScreenState {
  /// A search of a drop from another app starts, as a share's does: a web link as a link, a text's first web link,
  /// any other text as typed words, and an image as a photo. The field's text stays as it is. Nil when the drop holds
  /// nothing that Wishbone can use, and then nothing changes; and for an image that the device couldn't read, and
  /// then the line says why, as for a photo that the user chose.
  public mutating func startSearch(ofDrop dropped: DroppedThing) -> (id: UUID, input: SearchInput)? {
    switch dropped {
    case .thing(let thing):
      guard let input = SearchInput(shared: thing) else { return nil }
      return startSearch(input)
    case .unreadablePhoto:
      return startSearch(ofPhoto: nil)
    }
  }
}
