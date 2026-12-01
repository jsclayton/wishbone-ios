import Foundation
import WishboneAPI

// The profile screen: a user's name, photo, birthday, good to know, and their occasions, for the user and for anyone
// who acts for them. See `docs/screens/profile.md`, and in `docs/spec.md`: "The For {name} part", "The admin's For
// {name} part", "Settings: a sheet from the avatar", and "Unsent changes".
//
// **Each field is an unsent change of its own.** It shows at once, in every window, and a sync sends it, now or when
// the instance answers, as `PATCH /users/{id}` with only that field. A refusal rolls it back, and shows once (see
// `UnsentChanges.swift`). A new photo is uploaded first: its upload is an unsent change of its own, just before the
// edit, which names the photo by a stand-in ID until the upload's answer gives the server's.
//
// **An edit never sends a time zone, and never confirms the profile.** So a child whose parent filled in the profile
// still meets the profile gate at their first sign-in. The time zone is the session's own user's, and only the app
// reports it (see `TimeZoneSource`).
//
// **Secrecy:** none. The profile is seen by everyone who can see the user. Nothing here reads a gift.

/// What the profile screen shows. The session model builds it from the copy: see `SessionModel.profilePage(id:)`.
public struct ProfilePage: Equatable, Sendable {
  /// The user, in full, with every edit that waits shown over the row.
  public let user: UserRow

  /// The user's record.
  public let record: UserRow.Record

  /// Whether this is the session's user's own profile: the screen says "Your profile".
  public let isOwn: Bool

  /// The user's occasions: the birthday, then the custom occasions, then the shared occasions that apply to them,
  /// each kind by its next date.
  public let occasions: [Occasion]

  /// An occasion's row: its name, and its next date's month and day.
  public struct Occasion: Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: OccasionKind

    /// The occasion's own name. A birthday's words come from its kind.
    public let name: String
    public let month: Int
    public let day: Int

    /// Whether the user can edit the occasion: a custom occasion's `can_edit`.
    public let canEdit: Bool

    public init(id: String, kind: OccasionKind, name: String, month: Int, day: Int, canEdit: Bool) {
      self.id = id
      self.kind = kind
      self.name = name
      self.month = month
      self.day = day
      self.canEdit = canEdit
    }
  }
}

/// One field of the profile screen, as it is saved when it loses focus.
public enum ProfileField: Sendable, Equatable {
  /// The first name. A blank one can't be saved.
  case name(String)

  /// The last name. A blank one clears it.
  case lastName(String)

  /// The birthday's month and day, and its year when there is one.
  case birthday(PartialDate)

  /// Good to know, as markdown. A blank one clears it.
  case goodToKnow(String)

  /// A new photo, as the bytes of the JPEG that the device made of it, to upload and use as the avatar.
  case photo(Data)

  /// Remove: the avatar goes.
  case removePhoto
}

extension SessionModel {
  /// The longest name and last name, in characters, as the server takes them.
  nonisolated public static let userNameLimit = 100

  /// The longest good to know, in characters, as the server takes it.
  nonisolated public static let goodToKnowLimit = 2000

  /// The profile screen for the user, from the copy. Nil when the screen is the "not found" page: the user is not in
  /// the copy in full, or is someone else whom the session's user can't edit, or who is deactivated. The For row is
  /// hidden then, so nobody reaches the screen for them.
  public func profilePage(id: String) -> ProfilePage? {
    guard !hasEnded, let user = user(id: id), let record = user.record else { return nil }
    let isOwn = id == session.userID
    guard isOwn || canEditProfile(ofUser: id) else { return nil }
    return ProfilePage(user: user, record: record, isOwn: isOwn, occasions: profileOccasions(of: user))
  }

  /// Whether a user's page has the For row Edit {name}'s profile: the user is someone else, whom the copy holds in
  /// full, whose `can_edit` is true, and who is not deactivated. The user's own page never has it: the same screen
  /// is in Settings. See "The For {name} part" and "A deactivated child" in `docs/spec.md`.
  public func canEditProfile(ofUser id: String) -> Bool {
    guard id != session.userID, let user = user(id: id), let record = user.record else { return false }
    return record.canEdit && !user.isDeactivated
  }

  /// The user's occasions, as the profile shows them: the birthday, then the custom occasions, then the shared
  /// occasions that apply to them, each kind by its next date. Only what the copy holds: so the admin, who sees a
  /// user only through the admin's access, gets no custom occasion of theirs. An occasion with no next date left
  /// is left out.
  ///
  /// The birthday's date is the user's birthday as the profile has it, with an edit that waits, so a new birthday
  /// shows at once.
  private func profileOccasions(of user: UserRow) -> [ProfilePage.Occasion] {
    guard let record = user.record else { return [] }
    let soonest: (OccasionRow, OccasionRow) -> Bool = { first, second in
      let dates = (first.nextDate ?? "", second.nextDate ?? "")
      return dates.0 != dates.1 ? dates.0 < dates.1 : first.name.lowercased() < second.name.lowercased()
    }
    let birthday = occasions.first { $0.kind == .birthday && $0.userID == user.id }
    let custom = occasions.filter { $0.kind == .custom && $0.userID == user.id && $0.nextDate != nil }
    let shared = occasions.filter { occasion in
      guard occasion.kind == .shared, occasion.nextDate != nil else { return false }
      return occasion.isEveryone == true || (members(.usersOfOccasion, of: occasion.id) ?? []).contains(user.id)
    }
    var rows = [
      ProfilePage.Occasion(
        id: birthday?.id ?? "birthday-\(user.id)", kind: .birthday, name: birthday?.name ?? "",
        month: record.birthday.month, day: record.birthday.day, canEdit: false)
    ]
    for occasion in custom.sorted(by: soonest) + shared.sorted(by: soonest) {
      guard let date = occasion.nextDate.flatMap(Self.monthAndDay) else { continue }
      rows.append(
        ProfilePage.Occasion(
          id: occasion.id, kind: occasion.kind, name: occasion.name, month: date.month, day: date.day,
          canEdit: occasion.kind == .custom && occasion.canEdit))
    }
    return rows
  }

  /// The month and day of a date written `YYYY-MM-DD`. Nil for any other text.
  nonisolated private static func monthAndDay(_ date: String) -> (month: Int, day: Int)? {
    let parts = date.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return (parts[1], parts[2])
  }

  /// Saves one field of the profile, as an unsent change, when it loses focus. It shows at once, in every window,
  /// and a sync sends it as a patch of only that field. A name is trimmed and cut to the server's limit, and a blank
  /// one saves nothing. A blank last name or good to know clears it. A new photo is uploaded first, as an unsent
  /// change of its own, and shows at once from the session's image cache.
  ///
  /// It does nothing for a user whose profile screen the session's user can't open (`profilePage(id:)`), and for a
  /// field that is as the profile has it, with the edits that wait. It returns whether it saved a change. It returns
  /// when the change is in the journal and published, and doesn't wait for the sync.
  @discardableResult
  public func editProfile(ofUser id: String, _ field: ProfileField) async -> Bool {
    guard let page = profilePage(id: id) else { return false }
    let user = page.user
    let profile = page.record
    var changes = UserChanges()
    var upload: LocalDatabase.NewChange?
    switch field {
    case .name(let typed):
      let name = String(typed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.userNameLimit))
      guard !name.isEmpty, name != user.name else { return false }
      changes.name = name
    case .lastName(let typed):
      let trimmed = String(typed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.userNameLimit))
      let lastName: String? = trimmed.isEmpty ? nil : trimmed
      guard lastName != profile.lastName else { return false }
      changes.lastName = .some(lastName)
    case .birthday(let birthday):
      guard birthday != profile.birthday else { return false }
      changes.birthday = birthday
    case .goodToKnow(let typed):
      let goodToKnow: String? =
        typed.allSatisfy(\.isWhitespace) ? nil : String(typed.prefix(Self.goodToKnowLimit))
      guard goodToKnow != profile.goodToKnow else { return false }
      changes.goodToKnow = .some(goodToKnow)
    case .photo(let file):
      let standIn = StandIn.make()
      // The new avatar shows at once, in every window, from the cache, and with no connection too.
      await images.keep(file, for: StandIn.avatar(standIn))
      guard !hasEnded else { return false }
      upload = .init(.uploadImage(imageID: standIn), title: user.name, file: file)
      changes.avatarImageID = .some(standIn)
    case .removePhoto:
      guard user.avatar != nil else { return false }
      changes.avatarImageID = .some(nil)
    }
    let edit = UserEdit(userID: user.id, userName: user.name, isOwn: page.isOwn, changes: changes)
    await record((upload.map { [$0] } ?? []) + [.init(.editUser(edit), title: user.name)])
    return true
  }
}
