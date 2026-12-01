import Foundation
import WishboneAPI

// New user: the admin adds a person to the instance, with their parents and their groups. See "New user" and "Other
// writes that wait for the server" in `docs/spec.md`, and `docs/screens/new-user.md`.

/// What the New user form holds, as the admin typed it. The form keeps it as its own state, with the create's
/// `Idempotency-Key`, so a second Save after a lost answer makes one user.
public struct NewUserDraft: Sendable, Equatable {
  /// The first name. Required.
  public var name = ""

  /// The last name. Empty is none.
  public var lastName = ""

  /// The birthday's month, 1 to 12. Nil until the admin picks one: the month and the day are required.
  public var month: Int?

  /// The birthday's day. Nil until the admin picks one.
  public var day: Int?

  /// The birthday's year. Nil is none: the year is optional.
  public var year: Int?

  /// The IDs of the users picked as the new user's parents.
  public var parentIDs: Set<String> = []

  /// The groups picked for the new user, each with its name as the copy had it at the pick. A group that leaves the
  /// copy before Save keeps its name here, so the user's page can name it if it doesn't take the user.
  public var groups: Set<PickedGroup> = []

  /// The IDs of the groups picked for the new user.
  public var groupIDs: Set<String> {
    Set(groups.map(\.id))
  }

  /// The create's `Idempotency-Key`, and the body that it was made for. Another body gets a new key: the server
  /// refuses a key again with another body.
  private var key: (value: String, user: NewUser)?

  public init() {}

  /// Picks the groups with the IDs, as the Groups picker does: a group still picked keeps its name, and a group
  /// newly picked takes its name from the choices.
  public mutating func pickGroups(_ ids: Set<String>, from choices: [GroupRow]) {
    groups = groups.filter { ids.contains($0.id) }
    let kept = groupIDs
    for choice in choices where ids.contains(choice.id) && !kept.contains(choice.id) {
      groups.insert(PickedGroup(choice))
    }
  }

  /// The name with no space at either end. Save needs one that is not empty.
  public var trimmedName: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The birthday, once the month and the day are picked. A day that the month doesn't have becomes its last.
  public var birthday: PartialDate? {
    guard let month, let day else { return nil }
    return PartialDate(month: month, day: min(day, Self.days(in: month)), year: year)
  }

  /// Whether the admin typed or picked anything. The form asks before it closes with typed changes.
  public var hasTypedChanges: Bool {
    !name.isEmpty || !lastName.isEmpty || month != nil || day != nil || year != nil || !parentIDs.isEmpty
      || !groups.isEmpty
  }

  /// The fields that Save finds not valid, which the form marks. Empty when Save can send the user.
  public var invalidFields: Set<Field> {
    var fields: Set<Field> = []
    if trimmedName.isEmpty { fields.insert(.name) }
    if birthday == nil { fields.insert(.birthday) }
    return fields
  }

  /// A field that the form marks.
  public enum Field: Sendable, Hashable {
    case name
    case birthday
  }

  /// The days that a birthday can have in the month, with February 29.
  public static func days(in month: Int) -> Int {
    switch month {
    case 2: 29
    case 4, 6, 9, 11: 30
    default: 31
    }
  }

  /// The body of `POST /users`, with no time zone. Nil while a field is not valid. The parents go in one order, so
  /// the same picks are the same body.
  var newUser: NewUser? {
    guard invalidFields.isEmpty, let birthday else { return nil }
    let last = String(lastName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(SessionModel.userNameLimit))
    return NewUser(
      name: String(trimmedName.prefix(SessionModel.userNameLimit)), lastName: last.isEmpty ? nil : last,
      birthday: birthday, parentIDs: parentIDs.sorted())
  }

  /// The key for the body: the one kept, when the body is the same, or a new one.
  mutating func key(for user: NewUser) -> String {
    if let key, key.user == user { return key.value }
    let value = UUID().uuidString
    key = (value, user)
    return value
  }

  /// Two drafts are equal when the admin's fields are: the key is not one of them.
  public static func == (lhs: NewUserDraft, rhs: NewUserDraft) -> Bool {
    (lhs.name, lhs.lastName, lhs.month, lhs.day, lhs.year) == (rhs.name, rhs.lastName, rhs.month, rhs.day, rhs.year)
      && lhs.parentIDs == rhs.parentIDs && lhs.groups == rhs.groups
  }
}

/// A group picked in New user: its ID, and its name as the copy had it at the pick. The user's page names a group
/// that didn't take the user by it, even once the group has left the copy.
public struct PickedGroup: Sendable, Hashable, Identifiable {
  public let id: String
  public let name: String

  public init(id: String, name: String) {
    self.id = id
    self.name = name
  }

  public init(_ group: GroupRow) {
    self.init(id: group.id, name: group.name)
  }
}

/// How Save in the New user form ended. See "States" in `docs/screens/new-user.md`.
public enum NewUserOutcome: Sendable, Equatable {
  /// The server made the user, with the ID. The copy holds them, so their page opens. A group that didn't take them
  /// is on their page: see `UserPage.groupsThatDidntTake`.
  case made(id: String)

  /// A field is not valid. Nothing was sent, or the server refused the fields (422 `invalid_input`). The form marks
  /// the fields.
  case invalid(Set<NewUserDraft.Field>)

  /// The instance can't be reached. No user is made that the app knows of, and the form stays as typed. Save tries
  /// again with the same key.
  case unreachable

  /// The server refused the user, such as for a parent who doesn't exist (422 `reference_not_found`). The form
  /// stays open, with the words for the code.
  case refused(APIError.Refusal)

  /// A fault of the app, such as an answer that it can't read, or a session that ended.
  case failed
}

extension SessionModel {
  /// The users whom New user can pick as parents: every user in the admin's copy, by name, the admin and the
  /// deactivated ones too. A summary is left out, though the admin's copy holds every user in full.
  public var parentChoices: [UserRow] {
    users.filter { !$0.isSummary }.sorted {
      $0.fullName.localizedStandardCompare($1.fullName) == .orderedAscending
    }
  }

  /// The groups that New user can pick: every group in the admin's copy, by name.
  public var groupChoices: [GroupRow] {
    groups.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  /// Save in the New user form: makes the user with `POST /users`, then adds them to each group picked with
  /// `POST /groups/{id}/users`. It waits for the server, and is never an unsent change. It sends no time zone: the
  /// user's own device reports it. See "New user" and "Other writes that wait for the server" in `docs/spec.md`.
  ///
  /// The draft keeps the create's key, so a second Save after a lost answer makes one user. Once the user is made,
  /// a group that doesn't take them leaves them made: their page names it. A group that has them already (409
  /// `already_in_group`) took them.
  ///
  /// Diagnostics: a 422 is captured by the client, as the route and the code. Nothing else here.
  public func createUser(_ draft: inout NewUserDraft) async -> NewUserOutcome {
    guard !hasEnded else { return .failed }
    guard let newUser = draft.newUser else { return .invalid(draft.invalidFields) }
    let made: Versioned<User>
    do {
      made = try await client.createUser(newUser, key: draft.key(for: newUser))
      guard !hasEnded else { return .failed }
      try await database.save([made], answering: true)
    } catch APIError.refused(let refusal) where refusal.code == .invalidInput {
      // The server's limits are the form's, so only a fault reaches here. The form marks the fields it names.
      return .invalid(Self.fields(in: refusal))
    } catch let error as APIError {
      if let refusal = await outcome(of: error) { return .refused(refusal) }
      if case .unreachable = error { return .unreachable }
      return .failed
    } catch is CancellationError {
      return .failed
    } catch {
      Log.fault(.session, "The copy can't take the new user.", detail: "\(error)")
      return .failed
    }

    // Every group picked, by name, the ones that left the copy since the pick too: the server is the authority, and
    // a group it no longer has refuses the user, so the user's page names it.
    let id = made.resource.id
    var didntTake: [PickedGroup] = []
    let picked = draft.groups.sorted {
      switch $0.name.localizedStandardCompare($1.name) {
      case .orderedAscending: true
      case .orderedDescending: false
      case .orderedSame: $0.id < $1.id
      }
    }
    for group in picked {
      do {
        _ = try await client.addUser(id, toGroup: group.id)
      } catch APIError.refused(let refusal) where refusal.code.isSuccess {
        // The group has them already.
      } catch {
        // The API's own 401 still ends the session, and its 410 still shows the block.
        _ = await outcome(of: error)
        didntTake.append(group)
      }
    }
    if !didntTake.isEmpty { groupsThatDidntTake[id] = didntTake }
    // The parents' records and the groups' members changed on the server. A sync brings them. One that runs now
    // asked before the user was made, so `syncNow()` waits for it to end and starts the next.
    Task { await syncNow() }
    return .made(id: id)
  }

  /// The fields that a refusal's errors name, by their place in the body. Name when it names none that the form has.
  private static func fields(in refusal: APIError.Refusal) -> Set<NewUserDraft.Field> {
    var fields: Set<NewUserDraft.Field> = []
    for field in refusal.fields {
      if field == "birthday" { fields.insert(.birthday) }
      if field == "name" || field == "last_name" { fields.insert(.name) }
    }
    return fields.isEmpty ? [.name] : fields
  }
}
