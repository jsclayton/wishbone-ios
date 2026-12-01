import Foundation
import WishboneAPI
import WishboneSession

/// The words of the one alert, "Some changes couldn't be saved": a line for each late refusal, "{what}: {reason}",
/// with the reason in the app's words for the error code. See "Late refusals" in `docs/spec.md`.
///
/// **Provisional.** The words of each line are drafts.
public enum LateRefusalWords {
  /// The alert's message: a line for each refusal, in the order they came.
  public static func message(_ refusals: [LateRefusal]) -> String {
    refusals.map(line).joined(separator: lineBreak)
  }

  /// What parts the lines: a line break, which shows no words.
  private static let lineBreak = "\n"

  /// One refusal's line: what the change did, then why the server refused it, in the app's words for the code.
  public static func line(_ refusal: LateRefusal) -> String {
    let reason =
      switch (refusal.refusal.code, refusal.action) {
      case (.listHasOtherRecipients, _): ErrorWords.otherRecipients(of: refusal.title)
      case (.cannotEditTargetList, .moveItem(let move)): ErrorWords.cannotAddTo(move.toListName)
      // A list for a child whom the admin deactivated meanwhile names the child.
      case (.userDeactivated, .createList(let list)): ErrorWords.deactivated(list.recipientName)
      // An invite of a user whom the admin deactivated meanwhile names the user.
      case (.userDeactivated, .createInvitation(let invitation)): ErrorWords.deactivated(invitation.userName)
      // An edit of the profile of a user whom the admin deactivated meanwhile names the user.
      case (_, .editUser(let edit)):
        ErrorWords.words(for: refusal.refusal, person: edit.userName) ?? ErrorWords.fault
      // An item filled in by hand keeps the link that the user gave as its store link.
      case (.storeBlocked, .createItem(let item)) where !item.storeLinks.isEmpty:
        ErrorWords.blocked(item.storeLinks[0].store)
      default: ErrorWords.words(for: refusal.refusal) ?? ErrorWords.fault
      }
    switch refusal.action {
    // A refused move or reorder: "{title} couldn't be moved.", then the words for the code. No word about gifts.
    case .moveItem, .reorderItem:
      return String(
        localized: "\(refusal.title) couldn't be moved. \(reason)", bundle: #bundle,
        comment: "A late refusal of Move to…: the item's title, then why the item wasn't moved")
    case .createItem:
      return String(
        localized: "Adding \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of an item added by hand: the item's title, then why it wasn't added")
    case .createList:
      return String(
        localized: "Making \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of New list: the list's name, then why the list wasn't made")
    case .uploadImage:
      return String(
        localized: "Your photo for \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of the photo of an item added by hand: the item's title, then why it wasn't saved")
    // A store link's price edit and its Remove are saved with Edit item, so a refusal names the item's edit.
    case .editList, .editItem, .editStoreLink, .deleteStoreLink:
      return String(
        localized: "Editing \(refusal.title): \(reason)", bundle: #bundle,
        comment:
          "A late refusal of Edit list or Edit item: the list's name or the item's title, then why the change wasn't saved"
      )
    case .deleteList, .deleteItem:
      return String(
        localized: "Deleting \(refusal.title): \(reason)", bundle: #bundle,
        comment:
          "A late refusal of Delete list or Delete item: the list's name or the item's title, then why the change wasn't saved"
      )
    case .acceptInvitation:
      return String(
        localized: "Accepting the invitation to \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of Accept: the list's name, then why the change wasn't saved")
    case .declineInvitation:
      return String(
        localized: "Declining the invitation to \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of Decline: the list's name, then why the change wasn't saved")
    case .createInvitation(let invitation):
      return String(
        localized: "Inviting \(invitation.userName) to \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of Invite: the invited user's name, the list's name, then why nobody was invited")
    case .withdrawInvitation(let withdrawn):
      return String(
        localized: "Withdrawing the invitation of \(withdrawn.userName) to \(refusal.title): \(reason)",
        bundle: #bundle,
        comment:
          "A late refusal of Withdraw: the invited user's name, the list's name, then why the invitation wasn't withdrawn"
      )
    case .markBought(_, true):
      return String(
        localized: "Marking \(refusal.title) bought: \(reason)", bundle: #bundle,
        comment: "A late refusal: the item's title, then why the change wasn't saved")
    case .markBought(_, false):
      return String(
        localized: "Marking \(refusal.title) not bought: \(reason)", bundle: #bundle,
        comment: "A late refusal: the item's title, then why the change wasn't saved")
    case .setFromLabel:
      return String(
        localized: "The from label of \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal: the item's title, then why the change wasn't saved")
    case .setNote:
      return String(
        localized: "The note on \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal: the item's title, then why the change wasn't saved")
    case .lowerQuantity:
      return String(
        localized: "How many of \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal: the item's title, then why the change wasn't saved")
    case .unclaim:
      return String(
        localized: "I won't get \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of I won't get this: the item's title, then why the change wasn't saved")
    case .acknowledge(_, "removed"):
      return String(
        localized: "Keeping \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of Keep it: the item's title, then why the change wasn't saved")
    case .setOccasion:
      return String(
        localized: "The occasion of \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of a pick of the gift's occasion: the item's title, then why the change wasn't saved")
    case .acknowledge:
      return String(
        localized: "The change to \(refusal.title): \(reason)", bundle: #bundle,
        comment: "A late refusal of OK on a gift's flag: the item's title, then why the change wasn't saved")
    case .editUser(let edit) where edit.isOwn:
      return String(
        localized: "Editing your profile: \(reason)", bundle: #bundle,
        comment: "A late refusal of an edit of the user's own profile: why the change wasn't saved")
    case .editUser(let edit):
      return String(
        localized: "Editing \(edit.userName)'s profile: \(reason)", bundle: #bundle,
        comment:
          "A late refusal of an edit of another user's profile: the user's name, then why the change wasn't saved")
    }
  }
}
