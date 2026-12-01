import Foundation
import TestSupport
import Testing
import WishboneAPI
import WishboneSession

/// The profile screen, at the session model's seam, against the real server: the user's own profile from Settings,
/// and another user's from the For {name} part of their page. Each field is an unsent change of its own: it shows at
/// once, in every window, and reaches the server as a patch of only that field. See `docs/screens/profile.md`, and
/// in `docs/spec.md`: "The For {name} part", "The admin's For {name} part", and "Unsent changes".
@Suite("Editing a profile", .timeLimit(.minutes(2)))
@MainActor
final class ProfileEditsTests {
  let instance: Instance

  /// The instances of the devices that the test signed in, kept for the whole test.
  private var others: [Instance] = []

  init() async throws {
    instance = try await Instance()
  }

  /// A device signed in as the person, with the first sync over and the copy in step. A test that reads the
  /// requests uses this test's own instance: its device goes through that conditioner. Otherwise the person signs in
  /// on another instance of the same server, because a device on the same one shares its session keychain.
  private func signedIn(as person: Fixture.Person, on instance: Instance? = nil) async throws -> SessionModel {
    let instance = if let instance { instance } else { try await Instance(server: self.instance.server) }
    others.append(instance)
    let device = instance.device()
    await device.signIn(pasting: try await instance.loginLink(for: person))
    let session = try #require(device.session)
    try await untilInStep(session, as: person)
    return session
  }

  /// The admin of a private server, signed in, with the copy in step.
  private func admin(of family: StandardFamily, on instance: Instance) async throws -> SessionModel {
    let device = instance.device()
    await device.signIn(pasting: try await instance.loginLink(for: family.admin))
    let session = try #require(device.session)
    try await untilInStep(session, as: family.admin)
    return session
  }

  /// The user as the viewer reads them from the server.
  private func onServer(_ person: Fixture.Person, as viewer: Fixture.Person) async throws -> JSON {
    try await viewer.signedIn().get("/users/\(person.id)")
  }

  /// The bodies of the edits of the user's profile that reached the server since `since`: `PATCH /users/{id}` with
  /// the user's own ID. The time zone's report is `PATCH /users/me`, and is not one of them.
  private func edits(of userID: String, on instance: Instance, since: Int = 0) throws -> [[String: JSON]] {
    let path = TestServer.apiPrefix + "/users/\(userID)"
    return try instance.conditioner.requests[since...]
      .filter { $0.method == "PATCH" && $0.target == path }
      .map { request in
        guard case .object(let fields) = try JSON(parsing: request.body) else { return [:] }
        return fields
      }
  }

  // MARK: - 1. The user's own profile

  @Test("An edit of the user's own name, birthday and good to know is one patch for each field, and shows at once")
  func ownFields() async throws {
    let person = try await instance.builder.person("Avery", birthday: (3, 4))
    let session = try await signedIn(as: person, on: instance)
    let me = person.id
    #expect(session.profilePage(id: me)?.isOwn == true)
    let sent = instance.conditioner.requests.count

    #expect(await session.editProfile(ofUser: me, .name("  Ava  ")))
    #expect(await session.editProfile(ofUser: me, .birthday(PartialDate(month: 3, day: 4, year: 1990))))
    #expect(await session.editProfile(ofUser: me, .goodToKnow("Size **M**.")))

    // At once, before the server has them: the profile, the user's page, and what Home and Settings read.
    #expect(session.user?.name == "Ava")
    #expect(session.userPage(id: me)?.user.name == "Ava")
    #expect(session.userPage(id: me)?.record.goodToKnow == "Size **M**.")
    #expect(session.profilePage(id: me)?.record.birthday == PartialDate(month: 3, day: 4, year: 1990))

    await until { session.unsentChangeCount == 0 }
    let bodies = try edits(of: me, on: instance, since: sent)
    #expect(bodies.map { Set($0.keys) } == [["name"], ["birthday"], ["good_to_know"]])
    let saved = try await onServer(person, as: person)
    #expect(saved["name"].string == "Ava")
    #expect(saved["birthday"]["year"].number == 1990)
    #expect(saved["good_to_know"].string == "Size **M**.")
    await until { session.user?.record?.goodToKnow == "Size **M**." && session.user?.name == "Ava" }

    // A blank good to know clears it, and a field that is as the profile has it saves nothing.
    #expect(await session.editProfile(ofUser: me, .goodToKnow("  ")))
    #expect(session.user?.record?.goodToKnow == nil)
    #expect(!(await session.editProfile(ofUser: me, .name("Ava"))))
    await until { session.unsentChangeCount == 0 }
    #expect(try await onServer(person, as: person)["good_to_know"].isNull)
  }

  // MARK: - 2. A parent's edit of a child

  @Test("A parent's edit of a child leaves the child's profile not confirmed, and sends no time zone")
  func parentEditsChild() async throws {
    let builder = instance.builder
    let parent = try await builder.person("Morgan")
    let child = try await builder.person("Robin", birthday: (7, 21), birthYear: 2015, parents: [parent])
    let session = try await signedIn(as: parent, on: instance)
    #expect(session.canEditProfile(ofUser: child.id))
    #expect(session.profilePage(id: child.id)?.isOwn == false)
    let sent = instance.conditioner.requests.count

    #expect(await session.editProfile(ofUser: child.id, .birthday(PartialDate(month: 7, day: 21, year: 2016))))
    #expect(await session.editProfile(ofUser: child.id, .name("Robbie")))
    // At once, on Home's people and on the child's page.
    #expect(session.people.flatMap(\.users).contains { $0.id == child.id && $0.name == "Robbie" })
    #expect(session.userPage(id: child.id)?.record.birthday.year == 2016)

    await until { session.unsentChangeCount == 0 }
    let bodies = try edits(of: child.id, on: instance, since: sent)
    #expect(bodies.map { Set($0.keys) } == [["birthday"], ["name"]])
    #expect(bodies.allSatisfy { $0["timezone"] == nil })
    let saved = try await onServer(child, as: parent)
    #expect(saved["birthday"]["year"].number == 2016)
    #expect(saved["name"].string == "Robbie")
    #expect(saved["profile_confirmed_at"].isNull)
    #expect(saved["timezone"].isNull)
    // The child still meets the profile gate.
    let asChild = try await onServer(child, as: child)
    #expect(asChild["can_confirm_profile"].bool == true)
  }

  // MARK: - 3. The photo

  @Test("A photo is uploaded and becomes the avatar, and Remove clears it")
  func photo() async throws {
    let person = try await instance.builder.person("Avery")
    let session = try await signedIn(as: person, on: instance)
    let me = person.id

    #expect(await session.editProfile(ofUser: me, .photo(FixtureBuilder.onePixelPNG)))
    // At once, from the session's image cache, before the upload.
    let shown = try #require(session.user?.avatar)
    #expect(session.images.cached(shown) == FixtureBuilder.onePixelPNG)

    await until { session.unsentChangeCount == 0 }
    let imageID = try #require(try await onServer(person, as: person)["avatar"]["id"].string)
    await until { session.user?.avatar?.id == imageID }

    #expect(await session.editProfile(ofUser: me, .removePhoto))
    #expect(session.user?.avatar == nil)
    await until { session.unsentChangeCount == 0 }
    #expect(try await onServer(person, as: person)["avatar"].isNull)
    // No avatar: Remove saves nothing more.
    #expect(!(await session.editProfile(ofUser: me, .removePhoto)))
  }

  @Test("A file that is not an image is refused late with its code, and the old photo stays")
  func photoRefused() async throws {
    let person = try await instance.builder.person("Avery")
    let old = try await instance.builder.avatar(for: person)
    let session = try await signedIn(as: person, on: instance)
    let me = person.id
    #expect(session.user?.avatar?.id == old)

    // Bytes that the server can't read as an image stand in for a photo that it refuses.
    #expect(await session.editProfile(ofUser: me, .photo(Data("not a photo".utf8))))
    await until { session.unsentChangeCount == 0 }
    await until { session.lateRefusals.count == 1 }
    #expect(session.lateRefusals.first?.refusal.code == .imageInvalid)
    #expect(session.user?.avatar?.id == old)
    #expect(try await onServer(person, as: person)["avatar"]["id"].string == old)
  }

  // MARK: - 4. The For row

  @Test("The For row shows only from can_edit, is hidden for a deactivated child, and never on the user's own page")
  func forRow() async throws {
    let family = try await instance.builder.standardFamily()
    let parent = try await signedIn(as: family.parent)
    #expect(parent.canEditProfile(ofUser: family.child.id))
    #expect(!parent.canEditProfile(ofUser: family.deactivatedChild.id))
    #expect(parent.profilePage(id: family.deactivatedChild.id) == nil)
    #expect(!parent.canEditProfile(ofUser: family.parent.id))
    #expect(!(await parent.editProfile(ofUser: family.deactivatedChild.id, .name("Sam"))))

    let relative = try await signedIn(as: family.relative)
    #expect(relative.user(id: family.child.id)?.record?.canEdit == false)
    #expect(!relative.canEditProfile(ofUser: family.child.id))
    #expect(relative.profilePage(id: family.child.id) == nil)
    #expect(!(await relative.editProfile(ofUser: family.child.id, .name("Sam"))))
    #expect(relative.unsentChangeCount == 0)
  }

  // MARK: - 5. The admin

  @Test("The admin edits a user seen only through the admin's access, and gets no custom occasions for them")
  func admin() async throws {
    let instance = try await Instance(server: try await TestServer.start())
    others.append(instance)
    let family = try await instance.builder.standardFamily()
    let custom = try await instance.builder.customOccasion("Graduation", of: family.outsider)
    let admin = try await admin(of: family, on: instance)

    #expect(admin.canEditProfile(ofUser: family.outsider.id))
    let page = try #require(admin.profilePage(id: family.outsider.id))
    #expect(!page.occasions.contains { $0.id == custom.id })
    #expect(!page.occasions.contains { $0.kind == .custom })
    #expect(page.occasions.first?.kind == .birthday)

    #expect(await admin.editProfile(ofUser: family.outsider.id, .lastName("Lee")))
    #expect(admin.user(id: family.outsider.id)?.record?.lastName == "Lee")
    await until { admin.unsentChangeCount == 0 }
    #expect(admin.lateRefusals.isEmpty)
    #expect(try await onServer(family.outsider, as: family.outsider)["last_name"].string == "Lee")
  }

  // MARK: - 6. The name

  @Test("An empty name can't be saved")
  func emptyName() async throws {
    let person = try await instance.builder.person("Avery")
    let session = try await signedIn(as: person)
    let name = try #require(session.user?.name)

    #expect(!(await session.editProfile(ofUser: person.id, .name("   "))))
    #expect(session.unsentChangeCount == 0)
    #expect(session.user?.name == name)
  }

  // MARK: - 7. The occasions

  @Test("The occasions are the user's birthday, their custom occasions, and the shared ones that apply")
  func occasions() async throws {
    let builder = instance.builder
    let family = try await builder.standardFamily()
    let custom = try await builder.customOccasion("Graduation", of: family.child, month: 6, day: 12)
    let club = try await builder.group("Club")
    let outside = try await builder.sharedOccasion("Retreat", month: 9, day: 1, groups: [club])
    let session = try await signedIn(as: family.child)
    await until { session.occasions.contains { $0.id == custom.id } }

    let page = try #require(session.profilePage(id: family.child.id))
    let ids = page.occasions.map(\.id)
    #expect(page.occasions.first?.kind == .birthday)
    #expect(page.occasions.first?.month == 7 && page.occasions.first?.day == 21)
    #expect(page.occasions.filter { $0.kind == .birthday }.count == 1)
    #expect(ids.contains(custom.id))
    #expect(ids.contains(family.groupOccasion.id))
    #expect(ids.contains(family.everyoneOccasion.id))
    #expect(!ids.contains(outside.id))
    // The custom occasions come before the shared ones.
    let customIndex = try #require(ids.firstIndex(of: custom.id))
    let sharedIndex = try #require(ids.firstIndex(of: family.groupOccasion.id))
    #expect(customIndex < sharedIndex)
    #expect(page.occasions[customIndex].canEdit)
    #expect(page.occasions[customIndex].month == 6 && page.occasions[customIndex].day == 12)
    #expect(!page.occasions[sharedIndex].canEdit)

    // A new birthday shows at once in its row.
    #expect(await session.editProfile(ofUser: family.child.id, .birthday(PartialDate(month: 8, day: 2))))
    let birthday = session.profilePage(id: family.child.id)?.occasions.first
    #expect(birthday?.month == 8 && birthday?.day == 2)
  }
}
