import Foundation
import WishboneAPI

// Groups: the admin makes a group, puts users and other groups in it, renames it, and deletes it. Groups decide who
// sees whom. See "Groups" and "Other writes that wait for the server" in `docs/spec.md`, `docs/screens/group.md`,
// and New group in `docs/screens/people.md`.

/// A group's page, for the admin only: the users directly in the group, and the groups directly inside it. It holds
/// users and groups only.
public struct GroupPage: Equatable, Sendable {
  public let group: GroupRow

  /// The users directly in the group, by name. A deactivated member has no Remove.
  public let users: [Member]

  /// The groups directly inside the group, by name: everyone in them is in this group too.
  public let groupsInside: [GroupRow]

  /// What Add users offers: the active users who are not directly in the group, by name.
  public let userChoices: [UserRow]

  /// What Add group offers: the other groups, by name, but not the ones directly inside already.
  public let groupChoices: [GroupRow]

  /// A user directly in the group.
  public struct Member: Equatable, Sendable, Identifiable {
    public let user: UserRow

    /// Whether the member has Remove: the admin can take users out, and the member is not deactivated. The server
    /// refuses to take out a deactivated user, because deactivation changes no group.
    public let canRemove: Bool

    public var id: String { user.id }
  }

  /// Whether the page has Add users, and Remove on its users: from `can_add_user`.
  public var canAddUsers: Bool { group.canAddUser }

  /// Whether the page has Add group, and Remove on its groups inside: from `can_add_group`.
  public var canAddGroup: Bool { group.canAddGroup }

  /// Whether the toolbar's menu has Rename: from `can_edit`.
  public var canRename: Bool { group.canEdit }

  /// Whether the page has Delete group: from `can_delete`.
  public var canDelete: Bool { group.canDelete }
}

/// What the New group sheet holds, as the admin typed it, with the create's `Idempotency-Key`. A second Save after a
/// lost answer makes one group.
public struct NewGroupDraft: Sendable, Equatable {
  /// The name. Required.
  public var name = ""

  /// The create's key, and the name that it was made for. Another name gets a new key: the server refuses a key
  /// again with another body.
  private var key: (value: String, name: String)?

  public init() {}

  /// The name with no space at either end, cut to the server's limit. Save needs one that is not empty.
  public var trimmedName: String {
    SessionModel.groupName(name)
  }

  /// Whether the admin typed anything. The sheet asks before it closes with typed changes.
  public var hasTypedChanges: Bool {
    !name.isEmpty
  }

  /// The key for the name: the one kept, when the name is the same, or a new one.
  mutating func key(for name: String) -> String {
    if let key, key.name == name { return key.value }
    let value = UUID().uuidString
    key = (value, name)
    return value
  }

  /// Two drafts are equal when their names are: the key is not one of them.
  public static func == (lhs: NewGroupDraft, rhs: NewGroupDraft) -> Bool {
    lhs.name == rhs.name
  }
}

/// How Save in New group ended. See New group under "States" in `docs/screens/people.md`.
public enum NewGroupOutcome: Sendable, Equatable {
  /// The server made the group, with the ID. The copy holds it, so its page opens.
  case made(id: String)

  /// The name is empty. Nothing was sent.
  case invalid

  /// The instance can't be reached. No group is made that the app knows of, and the sheet stays open as typed.
  case unreachable

  /// The server refused the group.
  case refused(APIError.Refusal)

  /// A fault of the app, such as an answer that it can't read, or a session that ended.
  case failed
}

/// How a write on a group's page ended: Add users, Add group, Remove, Rename, or Delete group. See "States" in
/// `docs/screens/group.md`.
public enum GroupWriteOutcome: Sendable, Equatable {
  /// The server made the change, and the copy holds it.
  case done

  /// A rename to an empty name. Nothing was sent.
  case invalid

  /// The instance can't be reached. Nothing changes.
  case unreachable

  /// The server refused, such as a group that would be inside itself (422 `group_loop`), whose `detail` the page
  /// shows.
  case refused(APIError.Refusal)

  /// A fault of the app, such as an answer that it can't read, or a session that ended.
  case failed
}

extension SessionModel {
  /// The server's limit of a group's name.
  nonisolated public static let groupNameLimit = 100

  /// The name as it is sent: no space at either end, and cut to the server's limit.
  nonisolated static func groupName(_ typed: String) -> String {
    String(typed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(groupNameLimit))
  }

  /// The group's page, from the copy. Nil for anyone but the admin, and for a group that the copy doesn't hold, such
  /// as one deleted from another device: the window shows the "not found" page.
  ///
  /// A membership that the copy doesn't hold yet shows as empty: the sync that brings it fills the page.
  public func groupPage(id: String) -> GroupPage? {
    guard isAdmin, let group = groups.first(where: { $0.id == id }) else { return nil }
    let userIDs = members(.groupUsers, of: id) ?? []
    let inside = Set(members(.groupGroups, of: id) ?? [])
    let users = userIDs.compactMap { user(id: $0) }.filter { !$0.isSummary }.sorted(by: Self.byName)
    let direct = Set(userIDs)
    return GroupPage(
      group: group,
      users: users.map { .init(user: $0, canRemove: group.canAddUser && !$0.isDeactivated) },
      groupsInside: groups.filter { inside.contains($0.id) }.sorted(by: Self.byName),
      userChoices: self.users.filter { !$0.isSummary && !$0.isDeactivated && !direct.contains($0.id) }
        .sorted(by: Self.byName),
      groupChoices: groups.filter { $0.id != id && !inside.contains($0.id) }.sorted(by: Self.byName)
    )
  }

  private static func byName(_ first: UserRow, _ second: UserRow) -> Bool {
    first.fullName.localizedStandardCompare(second.fullName) == .orderedAscending
  }

  private static func byName(_ first: GroupRow, _ second: GroupRow) -> Bool {
    first.name.localizedStandardCompare(second.name) == .orderedAscending
  }

  // MARK: - The writes. Each waits for the server, and is never an unsent change.

  /// Save in New group: makes the group with `POST /groups`. The draft keeps the create's key, so a second Save after
  /// a lost answer makes one group. The copy holds the group from the answer, so its page opens at once.
  ///
  /// Diagnostics: a 422 is captured by the client, as the route and the code. Nothing else here.
  public func createGroup(_ draft: inout NewGroupDraft) async -> NewGroupOutcome {
    guard !hasEnded else { return .failed }
    let name = draft.trimmedName
    guard !name.isEmpty else { return .invalid }
    let made: Versioned<Group>
    do {
      made = try await client.createGroup(named: name, key: draft.key(for: name))
      guard !hasEnded else { return .failed }
      try await database.saveGroupAnswer(made)
    } catch {
      switch await outcome(ofGroupWrite: error) {
      case .unreachable: return .unreachable
      case .refused(let refusal): return .refused(refusal)
      case .done, .invalid, .failed: return .failed
      }
    }
    await readMembersAgain(of: made.resource.id, [.groupUsers, .groupGroups])
    return .made(id: made.resource.id)
  }

  /// Rename: a merge patch of the group's name, with `PATCH /groups/{id}`.
  public func renameGroup(_ id: String, to typed: String) async -> GroupWriteOutcome {
    guard !hasEnded else { return .failed }
    let name = Self.groupName(typed)
    guard !name.isEmpty else { return .invalid }
    do {
      let renamed = try await client.renameGroup(id, to: name)
      guard !hasEnded else { return .failed }
      try await database.saveGroupAnswer(renamed)
      syncAgainIfSyncing()
      return .done
    } catch {
      return await outcome(ofGroupWrite: error)
    }
  }

  /// Delete group, after its confirmation: `DELETE /groups/{id}`. The users in it, and the groups inside it, stay.
  /// The group leaves the copy, so every window that shows its page shows the "not found" page. A group that is gone
  /// already (a 404) is deleted.
  public func deleteGroup(_ id: String) async -> GroupWriteOutcome {
    guard !hasEnded else { return .failed }
    do {
      do {
        try await client.deleteGroup(id)
      } catch APIError.refused(let refusal) where refusal.status == 404 {
        // Someone else deleted it first.
      }
      guard !hasEnded else { return .failed }
      try await database.removeGroupAnswer(id)
    } catch {
      return await outcome(ofGroupWrite: error)
    }
    // Who sees whom changed. A sync brings every group and user that it touched.
    Task { await syncNow() }
    return .done
  }

  /// Add users: adds each user picked directly to the group, with `POST /groups/{id}/users`, in the order of their
  /// names, with no confirmation. A user who is in it already (409 `already_in_group`) counts as added. The first
  /// add that fails stops the rest, and is the outcome.
  public func addUsers(_ userIDs: Set<String>, toGroup groupID: String) async -> GroupWriteOutcome {
    guard !hasEnded else { return .failed }
    let ordered = userIDs.sorted { first, second in
      switch (user(id: first), user(id: second)) {
      case (let first?, let second?): Self.byName(first, second)
      default: first < second
      }
    }
    var ended = GroupWriteOutcome.done
    var added = false
    for userID in ordered {
      do {
        do {
          _ = try await client.addUser(userID, toGroup: groupID)
        } catch APIError.refused(let refusal) where refusal.code.isSuccess {
          // They were in it already.
        }
        added = true
      } catch {
        ended = await outcome(ofGroupWrite: error)
        break
      }
    }
    if added { await readMembersAgain(of: groupID, [.groupUsers]) }
    return ended
  }

  /// Add group: puts the group picked directly inside this one, with `POST /groups/{id}/groups`, with no
  /// confirmation. One that is inside already (409 `already_in_group`) counts as added. One that would put a group
  /// inside itself is refused (422 `group_loop`), with the server's `detail`, and nothing is added.
  public func addGroup(_ innerID: String, toGroup outerID: String) async -> GroupWriteOutcome {
    guard !hasEnded else { return .failed }
    do {
      do {
        _ = try await client.addGroup(innerID, toGroup: outerID)
      } catch APIError.refused(let refusal) where refusal.code.isSuccess {
        // It was inside already.
      }
    } catch {
      return await outcome(ofGroupWrite: error)
    }
    await readMembersAgain(of: outerID, [.groupGroups])
    return .done
  }

  /// Remove, on a user: takes the user out of the group, with `DELETE /groups/{id}/users/{user_id}`, with no
  /// confirmation. A user who is not in it any more (a 404) is removed. A deactivated user is refused (403
  /// `user_deactivated`): the page offers them no Remove.
  public func removeUser(_ userID: String, fromGroup groupID: String) async -> GroupWriteOutcome {
    guard !hasEnded else { return .failed }
    do {
      do {
        try await client.removeUser(userID, fromGroup: groupID)
      } catch APIError.refused(let refusal) where refusal.status == 404 {
        // Someone else took them out first.
      }
    } catch {
      return await outcome(ofGroupWrite: error)
    }
    await readMembersAgain(of: groupID, [.groupUsers])
    return .done
  }

  /// Remove, on a group inside: takes it out of this one, with `DELETE /groups/{id}/groups/{group_id}`, with no
  /// confirmation. A group that is not inside any more (a 404) is removed.
  public func removeGroup(_ innerID: String, fromGroup outerID: String) async -> GroupWriteOutcome {
    guard !hasEnded else { return .failed }
    do {
      do {
        try await client.removeGroup(innerID, fromGroup: outerID)
      } catch APIError.refused(let refusal) where refusal.status == 404 {
        // Someone else took it out first.
      }
    } catch {
      return await outcome(ofGroupWrite: error)
    }
    await readMembersAgain(of: outerID, [.groupGroups])
    return .done
  }

  /// Reads the group's direct members again after a write that changed them, and saves them with the version that
  /// their answers carried, so the page shows the change once the write returns. Then a sync brings the rest: the
  /// users in each group by nesting, and who sees whom. It also mends a membership that a pull which read it before
  /// the write put back. An instance that can't be reached now leaves the copy to that sync.
  private func readMembersAgain(of groupID: String, _ kinds: [MembershipRow.Kind]) async {
    for kind in kinds {
      let read: Versioned<[String]>?
      switch kind {
      case .groupUsers: read = try? await client.userIDs(directlyInGroup: groupID)
      case .groupGroups: read = try? await client.groupIDs(directlyInGroup: groupID)
      case .usersInGroup, .usersOfOccasion, .occasionGroups: read = nil
      }
      guard let read, !hasEnded else { break }
      do {
        try await database.save([
          MembershipRow(kind: kind, ownerID: groupID, memberIDs: read.resource, version: read.version)
        ])
      } catch {
        Log.fault(.session, "The copy can't take the group's members.", detail: "\(error)")
      }
    }
    // A sync that runs now asked before the write, so `syncNow()` waits for it to end and starts the next.
    Task { await syncNow() }
  }

  /// The outcome of a write on a group that didn't work, after the session has done what the error asks: the API's
  /// own 401 ends the session, and its 410 shows the block.
  private func outcome(ofGroupWrite error: any Error) async -> GroupWriteOutcome {
    switch error {
    case let error as APIError:
      if let refusal = await outcome(of: error) { return .refused(refusal) }
      if case .unreachable = error { return .unreachable }
      return .failed
    case is CancellationError:
      return .failed
    default:
      Log.fault(.session, "The copy can't take the group's change.", detail: "\(error)")
      return .failed
    }
  }
}
