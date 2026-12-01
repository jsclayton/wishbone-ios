import Foundation
import TestSupport
import Testing
import WishboneAPI
import WishboneSession

/// Groups, at the session model's seam, against the real server: the admin makes a group, puts users and other
/// groups in it, renames it, and deletes it. Every write waits for the server. See "Groups" and "Other writes that
/// wait for the server" in `docs/spec.md`, `docs/screens/group.md`, and New group in `docs/screens/people.md`.
///
/// Each test that signs the admin in has a server of its own, because the admin's first sync reads every user and
/// group on the instance, and on the shared server it grows with each test of the run.
@Suite("Groups", .timeLimit(.minutes(2)))
@MainActor
final class GroupsTests {
  typealias Route = NetworkConditioner.Route

  static let create = Route("POST", "/groups")
  static let addUser = Route("POST", "/groups/{id}/users")
  static let versions = Route("GET", "/versions")

  let instance: Instance

  init() async throws {
    instance = try await Instance(server: try await TestServer.start())
  }

  /// The admin, signed in, once the copy is in step with the server.
  private func signedInAdmin(diagnostics: RecordingDiagnostics? = nil) async throws -> SessionModel {
    let admin = instance.builder.admin
    let device = diagnostics.map { instance.device(diagnostics: $0) } ?? instance.device()
    await device.signIn(pasting: try await instance.loginLink(for: admin))
    let session = try #require(device.session)
    try await untilInStep(session, as: admin)
    return session
  }

  private var server: BearerSession {
    get throws { try instance.builder.admin.signedIn() }
  }

  /// The IDs of the users directly in the group, on the server.
  private func usersOnServer(inGroup id: String) async throws -> [String] {
    try await server.all("/groups/\(id)/users").compactMap { $0["id"].string }
  }

  /// The IDs of the groups directly inside the group, on the server.
  private func groupsOnServer(inGroup id: String) async throws -> [String] {
    try await server.all("/groups/\(id)/groups").compactMap { $0["id"].string }
  }

  /// The groups on the server with the name.
  private func groupsOnServer(named name: String) async throws -> [JSON] {
    try await server.all("/groups").filter { $0["name"].string == name }
  }

  @Test("New group makes the group from the name typed, and its page opens from the create's own answer")
  func newGroupOpensItsPage() async throws {
    let admin = try await signedInAdmin()
    let name = instance.builder.name("Cousins")

    // An empty name sends nothing.
    var empty = NewGroupDraft()
    empty.name = "   "
    #expect(await admin.createGroup(&empty) == .invalid)
    #expect(!instance.conditioner.requests.contains { $0.isOn(Self.create) })

    // No sync brings the group: its page opens from the create's own answer.
    let syncs = instance.conditioner.hold(Self.versions, at: .request)
    defer { syncs.release() }
    var draft = NewGroupDraft()
    draft.name = " \(name) "
    guard case .made(let id) = await admin.createGroup(&draft) else {
      Issue.record("Save didn't make the group")
      return
    }
    let sent = try #require(instance.conditioner.requests.last { $0.isOn(Self.create) })
    #expect(try JSON(parsing: sent.body) == ["name": .string(name)])
    #expect(sent.headers["idempotency-key"] != nil)
    #expect(try await groupsOnServer(named: name).compactMap { $0["id"].string } == [id])

    await until { admin.groupPage(id: id) != nil }
    let page = try #require(admin.groupPage(id: id))
    #expect(page.group.name == name)
    #expect(page.users.isEmpty)
    #expect(page.groupsInside.isEmpty)
    #expect(page.canAddUsers && page.canAddGroup && page.canRename && page.canDelete)
  }

  @Test("The page has the users directly in the group and the groups inside it, and only the admin gets it")
  func directMembersAndOnlyTheAdmin() async throws {
    let inside = try await instance.builder.person("Ines", signedIn: false)
    let direct = try await instance.builder.person("Dana", signedIn: false)
    let gone = try await instance.builder.deactivate(try await instance.builder.person("Gus", signedIn: false))
    let inner = try await instance.builder.group("Inner", users: [inside])
    let outer = try await instance.builder.group("Outer", users: [direct], groups: [inner])
    let other = try await instance.builder.group("Other")
    let admin = try await signedInAdmin()
    #expect(admin.peoplePage.opensGroups)

    let page = try #require(admin.groupPage(id: outer.id))
    // Only the users directly in it: Ines is in it through Inner.
    #expect(page.users.map(\.id) == [direct.id])
    #expect(page.groupsInside.map(\.id) == [inner.id])
    // Add users offers the active users who are not directly in it, Ines too. Add group offers the other groups.
    let choices = Set(page.userChoices.map(\.id))
    #expect(choices.contains(inside.id))
    #expect(!choices.contains(direct.id))
    #expect(!choices.contains(gone.id))
    #expect(page.groupChoices.map(\.id) == [other.id])

    // Someone who isn't the admin, on the same server, sees the group's heading on People, and gets no page.
    let elsewhere = try await Instance(server: instance.server)
    let robin = try await instance.builder.person("Robin")
    try await server.post("/groups/\(outer.id)/users", ["user_id": .string(robin.id)])
    let device = elsewhere.device()
    await device.signIn(pasting: try await elsewhere.loginLink(for: robin))
    let session = try #require(device.session)
    try await untilInStep(session, as: robin)
    #expect(session.groups.contains { $0.id == outer.id })
    #expect(!session.peoplePage.opensGroups)
    #expect(session.groupPage(id: outer.id) == nil)
  }

  @Test("Add users, Add group and Remove each change the group once the server answers")
  func addAndRemove() async throws {
    let ava = try await instance.builder.person("Ava", signedIn: false)
    let ben = try await instance.builder.person("Ben", signedIn: false)
    let group = try await instance.builder.group("Household")
    let inner = try await instance.builder.group("Cousins")
    let admin = try await signedInAdmin()

    // The page stays as it is while the server's answer to the first add waits.
    let held = instance.conditioner.hold(Self.addUser, at: .answer)
    let adding = Task { await admin.addUsers([ava.id, ben.id], toGroup: group.id) }
    await held.waitUntilHeld()
    #expect(admin.groupPage(id: group.id)?.users.isEmpty == true)
    held.release()
    #expect(await adding.value == .done)
    #expect(Set(try await usersOnServer(inGroup: group.id)) == [ava.id, ben.id])
    // Each add has a key of its own.
    let adds = instance.conditioner.requests.filter { $0.isOn(Self.addUser) }
    #expect(Set(adds.compactMap { $0.headers["idempotency-key"] }).count == 2)
    await until { admin.groupPage(id: group.id)?.users.map(\.id) == [ava.id, ben.id] }

    // A user who is in it already counts as added.
    #expect(await admin.addUsers([ava.id], toGroup: group.id) == .done)

    #expect(await admin.addGroup(inner.id, toGroup: group.id) == .done)
    #expect(try await groupsOnServer(inGroup: group.id) == [inner.id])
    await until { admin.groupPage(id: group.id)?.groupsInside.map(\.id) == [inner.id] }
    // A group that is inside already counts as added.
    #expect(await admin.addGroup(inner.id, toGroup: group.id) == .done)

    #expect(await admin.removeUser(ava.id, fromGroup: group.id) == .done)
    #expect(try await usersOnServer(inGroup: group.id) == [ben.id])
    await until { admin.groupPage(id: group.id)?.users.map(\.id) == [ben.id] }

    #expect(await admin.removeGroup(inner.id, fromGroup: group.id) == .done)
    #expect(try await groupsOnServer(inGroup: group.id).isEmpty)
    await until { admin.groupPage(id: group.id)?.groupsInside.isEmpty == true }
  }

  @Test("A loop is refused with the server's detail, nothing is added, and the code is captured")
  func loopIsRefused() async throws {
    let inner = try await instance.builder.group("Inner")
    let outer = try await instance.builder.group("Outer", groups: [inner])
    let diagnostics = RecordingDiagnostics()
    let admin = try await signedInAdmin(diagnostics: diagnostics)
    // The page never offers the group itself.
    #expect(admin.groupPage(id: inner.id)?.groupChoices.contains { $0.id == inner.id } == false)

    guard case .refused(let refusal) = await admin.addGroup(outer.id, toGroup: inner.id) else {
      Issue.record("A group inside itself was not refused")
      return
    }
    #expect(refusal.code == .groupLoop)
    #expect(refusal.status == 422)
    #expect(!refusal.detail.isEmpty)
    #expect(try await groupsOnServer(inGroup: inner.id).isEmpty)
    #expect(admin.groupPage(id: inner.id)?.groupsInside.isEmpty == true)
    #expect(diagnostics.faults.contains(.refusedWrite(.addGroupGroup, code: "group_loop")))
  }

  @Test("A deactivated member shows Deactivated and has no Remove")
  func deactivatedMember() async throws {
    let active = try await instance.builder.person("Ava", signedIn: false)
    let gus = try await instance.builder.person("Gus", signedIn: false)
    let group = try await instance.builder.group("Household", users: [active, gus])
    // Deactivation changes no group: Gus stays in it.
    let gone = try await instance.builder.deactivate(gus)
    let admin = try await signedInAdmin()

    let page = try #require(admin.groupPage(id: group.id))
    let members = Dictionary(uniqueKeysWithValues: page.users.map { ($0.id, $0) })
    #expect(members[gone.id]?.user.isDeactivated == true)
    #expect(members[gone.id]?.canRemove == false)
    #expect(members[active.id]?.canRemove == true)

    // The server refuses it anyway.
    guard case .refused(let refusal) = await admin.removeUser(gone.id, fromGroup: group.id) else {
      Issue.record("A deactivated member was removed")
      return
    }
    #expect(refusal.code == .userDeactivated)
    #expect(Set(try await usersOnServer(inGroup: group.id)) == [active.id, gone.id])
  }

  @Test("Rename changes the name, and an empty name sends nothing")
  func rename() async throws {
    let group = try await instance.builder.group("Household")
    let admin = try await signedInAdmin()
    let name = instance.builder.name("Home")

    #expect(await admin.renameGroup(group.id, to: "  ") == .invalid)
    #expect(!instance.conditioner.requests.contains { $0.isOn(Route("PATCH", "/groups/{id}")) })

    #expect(await admin.renameGroup(group.id, to: " \(name) ") == .done)
    #expect(try await server.get("/groups/\(group.id)")["name"].string == name)
    await until { admin.groupPage(id: group.id)?.group.name == name }
  }

  @Test("Delete takes the group from every window, and its users stay")
  func delete() async throws {
    let ava = try await instance.builder.person("Ava", signedIn: false)
    let inner = try await instance.builder.group("Inner")
    let group = try await instance.builder.group("Household", users: [ava], groups: [inner])
    let outer = try await instance.builder.group("Outer", groups: [group])
    let other = try await instance.builder.group("Other")
    let admin = try await signedInAdmin()
    #expect(admin.groupPage(id: group.id) != nil)

    #expect(await admin.deleteGroup(group.id) == .done)
    #expect(try await groupsOnServer(named: group.name).isEmpty)
    // Every window reads the page from the one copy, which no longer holds the group: each shows "not found".
    await until { admin.groupPage(id: group.id) == nil }
    #expect(admin.groupPage(id: outer.id)?.groupsInside.isEmpty == true)
    // Its users, and the groups inside it, stay.
    #expect(admin.userPage(id: ava.id) != nil)
    #expect(admin.groupPage(id: inner.id) != nil)

    // A group deleted from another device leaves the copy at the next sync.
    _ = try await server.send("DELETE", "/groups/\(other.id)").expecting(204)
    await admin.syncNow()
    await until { admin.groupPage(id: other.id) == nil }
    // A delete of a group that is gone already is done.
    #expect(await admin.deleteGroup(other.id) == .done)
  }

  @Test("With the network dropped, no write changes anything")
  func networkDropped() async throws {
    let ava = try await instance.builder.person("Ava", signedIn: false)
    let ben = try await instance.builder.person("Ben", signedIn: false)
    let inner = try await instance.builder.group("Inner")
    let other = try await instance.builder.group("Other")
    let group = try await instance.builder.group("Household", users: [ava], groups: [inner])
    let admin = try await signedInAdmin()
    let before = try #require(admin.groupPage(id: group.id))

    instance.conditioner.dropEverything()
    var draft = NewGroupDraft()
    draft.name = instance.builder.name("Cousins")
    #expect(await admin.createGroup(&draft) == .unreachable)
    #expect(await admin.addUsers([ben.id], toGroup: group.id) == .unreachable)
    #expect(await admin.addGroup(other.id, toGroup: group.id) == .unreachable)
    #expect(await admin.removeUser(ava.id, fromGroup: group.id) == .unreachable)
    #expect(await admin.removeGroup(inner.id, fromGroup: group.id) == .unreachable)
    #expect(await admin.renameGroup(group.id, to: "Renamed") == .unreachable)
    #expect(await admin.deleteGroup(group.id) == .unreachable)
    #expect(admin.groupPage(id: group.id) == before)

    instance.conditioner.passEverything()
    #expect(try await groupsOnServer(named: draft.name).isEmpty)
    #expect(try await usersOnServer(inGroup: group.id) == [ava.id])
    #expect(try await groupsOnServer(inGroup: group.id) == [inner.id])
    #expect(try await server.get("/groups/\(group.id)")["name"].string == group.name)

    // A second Save of New group after a lost answer makes one group: every Save of the same name carries one key.
    let held = instance.conditioner.hold(Self.create, at: .answer)
    let first = Task {
      var sent = draft
      return (await admin.createGroup(&sent), sent)
    }
    await held.waitUntilHeld()
    instance.conditioner.dropEverything()
    let (outcome, kept) = await first.value
    #expect(outcome == .unreachable)
    instance.conditioner.passEverything()
    var again = kept
    guard case .made(let id) = await admin.createGroup(&again) else {
      Issue.record("The second Save didn't make the group")
      return
    }
    #expect(try await groupsOnServer(named: draft.name).compactMap { $0["id"].string } == [id])
    let keys = instance.conditioner.requests.filter { $0.isOn(Self.create) }.compactMap {
      $0.headers["idempotency-key"]
    }
    #expect(keys.count >= 2)
    #expect(Set(keys).count == 1)
  }

  @Test("After a sync, a user who now shares a group with someone shows in their people")
  func newMemberShowsAfterASync() async throws {
    let robin = try await instance.builder.person("Robin")
    let ava = try await instance.builder.person("Ava", signedIn: false)
    let group = try await instance.builder.group("Household", users: [robin])
    let admin = try await signedInAdmin()

    // Robin, on another device on the same server, sees nobody yet.
    let elsewhere = try await Instance(server: instance.server)
    let device = elsewhere.device()
    await device.signIn(pasting: try await elsewhere.loginLink(for: robin))
    let session = try #require(device.session)
    try await untilInStep(session, as: robin)
    #expect(!session.people.contains { $0.users.contains { $0.id == ava.id } })

    #expect(await admin.addUsers([ava.id], toGroup: group.id) == .done)

    // Robin's next sync brings Ava, in the group's part.
    await session.syncNow()
    await until {
      session.people.contains { part in
        guard case .group(let shared, _) = part.kind else { return false }
        return shared.id == group.id && part.users.contains { $0.id == ava.id }
      }
    }
  }
}
