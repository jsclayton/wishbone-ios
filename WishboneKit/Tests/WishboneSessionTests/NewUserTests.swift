import Foundation
import TestSupport
import Testing
import WishboneAPI
import WishboneSession

/// New user, at the session model's seam, against the real server: the admin makes a user with their parents and
/// their groups, and Save waits for the server. See "New user" and "Other writes that wait for the server" in
/// `docs/spec.md`, and `docs/screens/new-user.md`.
///
/// Each test that signs the admin in has a server of its own, because the admin's first sync reads every user on the
/// instance, and on the shared server it grows with each test of the run.
@Suite("New user", .timeLimit(.minutes(2)))
@MainActor
final class NewUserTests {
  typealias Route = NetworkConditioner.Route

  static let create = Route("POST", "/users")
  static let addToGroup = Route("POST", "/groups/{id}/users")
  static let versions = Route("GET", "/versions")

  let instance: Instance

  init() async throws {
    instance = try await Instance(server: try await TestServer.start())
  }

  /// The admin, signed in, once the copy is in step with the server: it has the users and the groups to pick.
  private func signedInAdmin(diagnostics: RecordingDiagnostics? = nil) async throws -> SessionModel {
    let admin = instance.builder.admin
    let device = diagnostics.map { instance.device(diagnostics: $0) } ?? instance.device()
    await device.signIn(pasting: try await instance.loginLink(for: admin))
    let session = try #require(device.session)
    try await untilInStep(session, as: admin)
    return session
  }

  /// A filled-in draft, with a name that has this test's tag.
  private func draft(_ name: String) -> NewUserDraft {
    var draft = NewUserDraft()
    draft.name = " \(instance.builder.name(name)) "
    draft.month = 2
    draft.day = 29
    return draft
  }

  /// The users on the server with the name, as the admin reads them.
  private func usersOnServer(named name: String) async throws -> [JSON] {
    try await instance.builder.admin.signedIn().all("/users").filter { $0["name"].string == name }
  }

  /// The IDs of the users directly in the group, on the server.
  private func usersOnServer(inGroup id: String) async throws -> [String] {
    try await instance.builder.admin.signedIn().all("/groups/\(id)/users").compactMap { $0["id"].string }
  }

  @Test("Save makes the user with the name, the birthday and the parents, with no time zone, and their page opens")
  func makesTheUser() async throws {
    let parent = try await instance.builder.person("Morgan", signedIn: false)
    let admin = try await signedInAdmin()
    // Every user can be picked as a parent, the admin too.
    #expect(admin.parentChoices.contains { $0.id == parent.id })
    #expect(admin.parentChoices.contains { $0.id == admin.session.userID })

    var draft = draft("Ava")
    draft.lastName = " Stone "
    draft.year = 2020
    draft.parentIDs = [parent.id]
    let name = instance.builder.name("Ava")

    // No sync brings the user: their page opens from the create's own answer.
    let syncs = instance.conditioner.hold(Self.versions, at: .request)
    defer { syncs.release() }

    guard case .made(let id) = await admin.createUser(&draft) else {
      Issue.record("Save didn't make the user")
      return
    }

    // The body has the fields typed, with no space at either end, and no time zone.
    let sent = try #require(instance.conditioner.requests.last { $0.isOn(Self.create) })
    #expect(
      try JSON(parsing: sent.body)
        == [
          "name": .string(name), "last_name": "Stone",
          "birthday": ["month": 2, "day": 29, "year": 2020], "parent_ids": [.string(parent.id)],
        ])
    #expect(sent.headers["idempotency-key"] != nil)

    // The server has the user with their parent, and no time zone.
    let made = try await instance.builder.admin.signedIn().get("/users/\(id)")
    #expect(made["name"].string == name)
    #expect(made["parents"].array?.compactMap { $0["id"].string } == [parent.id])
    #expect(made["timezone"] == nil)

    // Their page opens from the copy, with no sync since Save.
    await until { admin.userPage(id: id) != nil }
    let page = try #require(admin.userPage(id: id))
    #expect(page.user.name == name)
    #expect(page.record.lastName == "Stone")
    #expect(page.record.parentIDs == [parent.id])
    #expect(page.birthday.month == 2 && page.birthday.day == 29)
    #expect(page.groupsThatDidntTake.isEmpty)
  }

  @Test("A birthday with no year sends the year as null, and a draft with no name or birthday sends nothing")
  func noYearAndInvalid() async throws {
    let admin = try await signedInAdmin()

    var empty = NewUserDraft()
    empty.name = "  "
    #expect(await admin.createUser(&empty) == .invalid([.name, .birthday]))
    #expect(!instance.conditioner.requests.contains { $0.isOn(Self.create) })

    var draft = draft("Noyear")
    guard case .made = await admin.createUser(&draft) else {
      Issue.record("Save didn't make the user")
      return
    }
    let sent = try #require(instance.conditioner.requests.last { $0.isOn(Self.create) })
    let body = try JSON(parsing: sent.body)
    #expect(body["birthday"] == ["month": 2, "day": 29, "year": .null])
    #expect(body["parent_ids"] == nil)
    #expect(body["last_name"] == nil)
  }

  @Test("The user is added to each group picked")
  func addsToEachGroup() async throws {
    let household = try await instance.builder.group("Household")
    let cousins = try await instance.builder.group("Cousins")
    let admin = try await signedInAdmin()
    #expect(Set(admin.groupChoices.map(\.id)).isSuperset(of: [household.id, cousins.id]))

    var draft = draft("Ava")
    draft.pickGroups([household.id, cousins.id], from: admin.groupChoices)
    guard case .made(let id) = await admin.createUser(&draft) else {
      Issue.record("Save didn't make the user")
      return
    }

    #expect(try await usersOnServer(inGroup: household.id).contains(id))
    #expect(try await usersOnServer(inGroup: cousins.id).contains(id))
    let adds = instance.conditioner.requests.filter { $0.isOn(Self.addToGroup) }
    #expect(adds.count == 2)
    #expect(Set(adds.compactMap { $0.headers["idempotency-key"] }).count == 2)
    await until { admin.userPage(id: id) != nil }
    #expect(admin.userPage(id: id)?.groupsThatDidntTake.isEmpty == true)
  }

  @Test("One group fails: the user is still made, and their page names the group")
  func oneGroupFails() async throws {
    let household = try await instance.builder.group("Household")
    let gone = try await instance.builder.group("Gone")
    let admin = try await signedInAdmin()
    let goneRow = try #require(admin.groupChoices.first { $0.id == gone.id })

    // Another admin window deletes the group after this one's copy has it.
    _ = try await instance.builder.admin.signedIn().send("DELETE", "/groups/\(gone.id)").expecting(204)

    var draft = draft("Ava")
    draft.pickGroups([household.id, gone.id], from: admin.groupChoices)
    guard case .made(let id) = await admin.createUser(&draft) else {
      Issue.record("A group that didn't take the user kept the user from being made")
      return
    }

    // The user is made, and in the group that took them.
    #expect(try await usersOnServer(named: instance.builder.name("Ava")).count == 1)
    #expect(try await usersOnServer(inGroup: household.id).contains(id))

    // Their page names the group that didn't take them, and still does after a sync takes the group from the copy.
    await until { admin.userPage(id: id) != nil }
    #expect(admin.userPage(id: id)?.groupsThatDidntTake == [PickedGroup(goneRow)])
    await admin.syncNow()
    await until { !admin.groups.contains { $0.id == gone.id } }
    #expect(admin.userPage(id: id)?.groupsThatDidntTake.map(\.name) == [goneRow.name])
  }

  @Test("A group picked that left the copy before Save is named on the user's page, by the name it was picked by")
  func groupGoneBeforeSave() async throws {
    let household = try await instance.builder.group("Household")
    let gone = try await instance.builder.group("Gone")
    let admin = try await signedInAdmin()

    // The admin picks the group. Another admin window deletes it, and a sync takes it from the copy before Save.
    var draft = draft("Ava")
    draft.pickGroups([household.id, gone.id], from: admin.groupChoices)
    _ = try await instance.builder.admin.signedIn().send("DELETE", "/groups/\(gone.id)").expecting(204)
    await admin.syncNow()
    await until { !admin.groups.contains { $0.id == gone.id } }
    // A pick after that, in the picker that no longer lists the group, keeps it with its name.
    draft.pickGroups(draft.groupIDs, from: admin.groupChoices)
    #expect(
      draft.groups == [PickedGroup(id: household.id, name: household.name), PickedGroup(id: gone.id, name: gone.name)])

    guard case .made(let id) = await admin.createUser(&draft) else {
      Issue.record("A group that left the copy kept the user from being made")
      return
    }
    #expect(try await usersOnServer(inGroup: household.id).contains(id))
    await until { admin.userPage(id: id) != nil }
    #expect(admin.userPage(id: id)?.groupsThatDidntTake == [PickedGroup(id: gone.id, name: gone.name)])
  }

  @Test("A sync after Save brings the parents' records and the groups' members")
  func syncsAfterSave() async throws {
    let parent = try await instance.builder.person("Morgan", signedIn: false)
    let household = try await instance.builder.group("Household")
    let admin = try await signedInAdmin()
    #expect(admin.userPage(id: parent.id)?.record.childIDs.isEmpty == true)

    var draft = draft("Ava")
    draft.parentIDs = [parent.id]
    draft.pickGroups([household.id], from: admin.groupChoices)
    guard case .made(let id) = await admin.createUser(&draft) else {
      Issue.record("Save didn't make the user")
      return
    }

    // The test starts no sync: Save's own brings the parent's new child and the group's new member.
    await until {
      admin.userPage(id: parent.id)?.record.childIDs.contains(id) == true
        && admin.members(.groupUsers, of: household.id)?.contains(id) == true
    }
  }

  @Test("The line for a group goes once the copy holds the user directly in it")
  func lineGoesWhenAdded() async throws {
    let household = try await instance.builder.group("Household")
    let admin = try await signedInAdmin()
    // The server refuses the add this once.
    instance.conditioner.answer(
      Route("POST", "/groups/\(household.id)/users"), with: try .problem(403, code: "forbidden"))

    var draft = draft("Ava")
    draft.pickGroups([household.id], from: admin.groupChoices)
    guard case .made(let id) = await admin.createUser(&draft) else {
      Issue.record("Save didn't make the user")
      return
    }
    await until { admin.userPage(id: id) != nil }
    #expect(admin.userPage(id: id)?.groupsThatDidntTake.map(\.id) == [household.id])

    // The admin adds them from the group's page later. A sync brings the group's members, and the line goes.
    instance.conditioner.passEverything()
    try await instance.builder.admin.signedIn().post("/groups/\(household.id)/users", ["user_id": .string(id)])
    await admin.syncNow()
    await until { admin.userPage(id: id)?.groupsThatDidntTake.isEmpty == true }
  }

  @Test("A refused parent keeps the form as typed, with the refusal's code, which is captured")
  func refusedParent() async throws {
    let diagnostics = RecordingDiagnostics()
    let admin = try await signedInAdmin(diagnostics: diagnostics)

    var draft = draft("Ava")
    draft.parentIDs = ["999999"]
    let typed = draft
    guard case .refused(let refusal) = await admin.createUser(&draft) else {
      Issue.record("A parent who doesn't exist was not refused")
      return
    }
    #expect(refusal.code == .referenceNotFound)
    #expect(refusal.status == 422)
    #expect(draft == typed)
    #expect(try await usersOnServer(named: instance.builder.name("Ava")).isEmpty)
    #expect(diagnostics.faults.contains(.refusedWrite(.createUser, code: "reference_not_found")))
  }

  @Test("With the network dropped, the form stays as typed, and a second Save after a lost answer makes one user")
  func lostAnswerMakesOneUser() async throws {
    let household = try await instance.builder.group("Household")
    let admin = try await signedInAdmin()
    var draft = draft("Ava")
    draft.pickGroups([household.id], from: admin.groupChoices)
    let typed = draft
    let name = instance.builder.name("Ava")

    // With no network, nothing is made, and the form keeps what was typed.
    instance.conditioner.dropEverything()
    #expect(await admin.createUser(&draft) == .unreachable)
    #expect(draft == typed)
    instance.conditioner.passEverything()
    #expect(try await usersOnServer(named: name).isEmpty)

    // The server makes the user, and the answer is lost on its way back.
    let hold = instance.conditioner.hold(Self.create, at: .answer)
    let first = Task {
      var sent = draft
      let outcome = await admin.createUser(&sent)
      return (outcome, sent)
    }
    await hold.waitUntilHeld()
    instance.conditioner.dropEverything()
    let (outcome, kept) = await first.value
    #expect(outcome == .unreachable)
    #expect(kept == typed)

    // Save again, with the network back: the server made one user, and both creates carried one key.
    instance.conditioner.passEverything()
    var again = kept
    guard case .made(let id) = await admin.createUser(&again) else {
      Issue.record("The second Save didn't make the user")
      return
    }
    let made = try await usersOnServer(named: name)
    #expect(made.count == 1)
    #expect(made.first?["id"].string == id)
    // Every Save of the same form carried one key.
    let creates = instance.conditioner.requests.filter { $0.isOn(Self.create) }
    #expect(creates.count >= 2)
    #expect(Set(creates.compactMap { $0.headers["idempotency-key"] }).count == 1)
    #expect(try await usersOnServer(inGroup: household.id).contains(id))
  }

  @Test("A changed form gets a new key, and the same form keeps its key")
  func changedFormNewKey() async throws {
    let admin = try await signedInAdmin()
    var draft = draft("Ava")
    // The connection is lost each time, with the client's one resend: the server never gets the user.
    instance.conditioner.loseConnection(Self.create, count: 6)
    #expect(await admin.createUser(&draft) == .unreachable)
    #expect(await admin.createUser(&draft) == .unreachable)
    draft.lastName = "Stone"
    #expect(await admin.createUser(&draft) == .unreachable)
    let keys = instance.conditioner.requests.filter { $0.isOn(Self.create) }.compactMap {
      $0.headers["idempotency-key"]
    }
    #expect(keys.count == 6)
    #expect(Set(keys.prefix(4)).count == 1)
    #expect(Set(keys).count == 2)
  }

  @Test("The add menu shows only for the admin")
  func addMenuOnlyForTheAdmin() async throws {
    let admin = try await signedInAdmin()
    #expect(admin.peoplePage.hasAddMenu)

    // Someone who isn't the admin, on another instance: a device on the same one shares its session keychain.
    let other = try await Instance()
    let robin = try await other.person("Robin")
    let device = other.device()
    await device.signIn(pasting: try await other.loginLink(for: robin))
    let session = try #require(device.session)
    try await untilInStep(session, as: robin)
    #expect(!session.peoplePage.hasAddMenu)
    // The server refuses them anyway.
    var draft = draft("Nope")
    guard case .refused(let refusal) = await session.createUser(&draft) else {
      Issue.record("Someone who isn't the admin made a user")
      return
    }
    #expect(refusal.status == 403)
  }
}
