import Foundation
import TestSupport
import Testing
import WishboneAPI
import WishboneSession

/// A drop of an item at a point on another list's page, at the session model's seam, against the real server. It is
/// Move to…'s move with a place: an unsent change that shows beside the item it was dropped next to at once, in every
/// window, and reaches the server as `PATCH /items/{id}` with only `list_id` and `position`. The copy takes the
/// server's answer with its shift rule, and a refusal puts the item back. See "A drag between lists is a move",
/// "Where an item can land" and "What the windows show after a drop" in `docs/spec.md`.
///
/// The drop's decision, which target takes which drag, is in `WishboneUI`, and its tests are in the hosted tier.
@Suite("Dropping an item on another list", .timeLimit(.minutes(2)))
@MainActor
final class DropTests {
  typealias Route = NetworkConditioner.Route

  static let update = Route("PATCH", "/items/{id}")
  static let versions = Route("GET", "/versions")

  let instance: Instance

  /// The one window of the app, as it comes to the foreground.
  let window = UUID()

  init() async throws {
    instance = try await Instance()
  }

  /// A device signed in as the person, through this test's conditioner, with the copy in step with the instance.
  private func signedIn(as person: Fixture.Person, diagnostics: any DiagnosticsReporter = .none) async throws
    -> SessionModel
  {
    let device = instance.device(diagnostics: diagnostics)
    await device.signIn(pasting: try await instance.loginLink(for: person))
    let session = try #require(device.session)
    try await untilInStep(session, as: person)
    return session
  }

  /// A person with their primary list and a second list, "Toys", each with the items given, in order.
  private func person(_ name: String, primary: [String], toys: [String]) async throws -> (
    person: Fixture.Person, primary: Fixture.List, toys: Fixture.List, items: [String: Fixture.Item]
  ) {
    let builder = instance.builder
    let person = try await builder.person(name)
    let primaryList = try await builder.primaryList(of: person)
    let toysList = try await builder.list("Toys", of: person)
    var items: [String: Fixture.Item] = [:]
    for title in primary {
      items[title] = try await builder.item(title, on: primaryList, as: person)
    }
    for title in toys {
      items[title] = try await builder.item(title, on: toysList, as: person)
    }
    return (person, primaryList, toysList, items)
  }

  /// The titles of the list's items, in the list's order, as the server has them for the person.
  private func onServer(_ listID: String, as person: Fixture.Person) async throws -> [String] {
    try await person.signedIn().all("/lists/\(listID)/items").compactMap { $0["title"].string }
  }

  /// The titles of the list's items, in the list's order, as the copy shows them.
  private func inCopy(_ listID: String, of session: SessionModel) -> [String] {
    session.items(onList: listID).map(\.title)
  }

  /// The list's items as the server has them for the person and as the copy has them agree: the same items, at the
  /// same places, and the list counts them as the server does. For a person who doesn't see every item, the places
  /// have gaps: `isWhole` is false.
  private func expectAgrees(
    _ listIDs: [String], of session: SessionModel, as person: Fixture.Person, isWhole: Bool = true,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async throws {
    for listID in listIDs {
      let rows = try await person.signedIn().all("/lists/\(listID)/items")
      let server = rows.map { "\($0["id"].string ?? "")@\($0["position"].number.map { Int($0) } ?? -1)" }
      let whole = rows.indices.map { "\(rows[$0]["id"].string ?? "")@\($0)" }
      #expect(!isWhole || server == whole, "The server's places are whole from 0", sourceLocation: sourceLocation)
      let copy = session.items(onList: listID).map { "\($0.id)@\($0.position)" }
      #expect(copy == server, "The copy has the server's places", sourceLocation: sourceLocation)
      let count = try await person.signedIn().get("/lists/\(listID)")["item_count"].number.map { Int($0) }
      #expect(session.list(id: listID)?.itemCount == count, sourceLocation: sourceLocation)
    }
  }

  /// The requests on the route that the conditioner saw, from the index on.
  private func seen(_ route: Route, from index: Int = 0) -> [NetworkConditioner.SeenRequest] {
    instance.conditioner.requests[index...].filter { $0.isOn(route) }
  }

  /// The names of the fields of a request's JSON body.
  private func fields(of request: NetworkConditioner.SeenRequest) throws -> Set<String> {
    guard case .object(let fields) = try JSON(parsing: request.body) else { return [] }
    return Set(fields.keys)
  }

  /// The ID of the item with the title on the list, as the copy shows it.
  private func id(of title: String, on listID: String, in session: SessionModel) throws -> String {
    try #require(session.items(onList: listID).first { $0.title == title }).id
  }

  // MARK: - 5. At the drop point

  @Test(
    """
    A drop before an item of another list puts the item there at once, and the other items shift on both lists. The \
    request has only list_id and position, and the copy and the server agree before the pull and after it
    """
  )
  func atThePoint() async throws {
    let robin = try await person("Robin", primary: ["Ball", "Bat", "Cap"], toys: ["Doll", "Eel"])
    let session = try await signedIn(as: robin.person)
    let doll = try id(of: "Doll", on: robin.toys.id, in: session)

    // Held at the request, so what shows at once can't be the server's answer.
    let hold = instance.conditioner.hold(Self.update, at: .request)
    await session.moveItem(
      doll, toList: robin.primary.id, beside: .before(try id(of: "Bat", on: robin.primary.id, in: session)))
    #expect(inCopy(robin.primary.id, of: session) == ["Ball", "Doll", "Bat", "Cap"])
    #expect(session.items(onList: robin.primary.id).map(\.position) == [0, 1, 2, 3])
    #expect(inCopy(robin.toys.id, of: session) == ["Eel"])
    #expect(session.items(onList: robin.toys.id).map(\.position) == [0])
    #expect(session.list(id: robin.primary.id)?.itemCount == 4)
    #expect(session.list(id: robin.toys.id)?.itemCount == 1)
    #expect(session.itemPage(id: doll)?.list.id == robin.primary.id)

    let pull = instance.conditioner.hold(Self.versions, at: .request)
    await hold.waitUntilHeld()
    hold.release()
    await pull.waitUntilHeld()
    await until { session.unsentChangeCount == 0 }
    let patch = try #require(seen(Self.update).first)
    #expect(seen(Self.update).count == 1)
    #expect(try fields(of: patch) == ["list_id", "position"])
    #expect(try JSON(parsing: patch.body)["list_id"].string == robin.primary.id)
    #expect(try JSON(parsing: patch.body)["position"].number == 1)
    #expect(patch.headers["idempotency-key"] != nil)
    #expect(patch.headers["if-match"] == nil)
    #expect(try await onServer(robin.primary.id, as: robin.person) == ["Ball", "Doll", "Bat", "Cap"])
    #expect(try await onServer(robin.toys.id, as: robin.person) == ["Eel"])
    // The answer and the shift rule left the server's places, before the pull.
    try await expectAgrees([robin.primary.id, robin.toys.id], of: session, as: robin.person)

    pull.release()
    try await untilInStep(session, as: robin.person)
    try await expectAgrees([robin.primary.id, robin.toys.id], of: session, as: robin.person)
    #expect(session.lateRefusals.isEmpty)
  }

  @Test(
    """
    A drop after the last item of another list puts the item last. A drop beside an item that isn't on that list, \
    and a drop with no neighbour, as on a list's row, put it at the end and send only list_id
    """
  )
  func atTheEnd() async throws {
    let robin = try await person("Robin", primary: ["Ball", "Bat"], toys: ["Doll", "Eel", "Fig"])
    let session = try await signedIn(as: robin.person)
    let ids = try ["Doll", "Eel", "Fig"].map { try id(of: $0, on: robin.toys.id, in: session) }
    let bat = try id(of: "Bat", on: robin.primary.id, in: session)

    await session.moveItem(ids[0], toList: robin.primary.id, beside: .after(bat))
    #expect(inCopy(robin.primary.id, of: session) == ["Ball", "Bat", "Doll"])
    // Fig is on Toys, not on the list it goes to.
    await session.moveItem(ids[1], toList: robin.primary.id, beside: .before(ids[2]))
    await session.moveItem(ids[2], toList: robin.primary.id)
    #expect(inCopy(robin.primary.id, of: session) == ["Ball", "Bat", "Doll", "Eel", "Fig"])
    await until { session.unsentChangeCount == 0 }
    #expect(try seen(Self.update).map(fields) == [["list_id", "position"], ["list_id"], ["list_id"]])
    #expect(try await onServer(robin.primary.id, as: robin.person) == ["Ball", "Bat", "Doll", "Eel", "Fig"])
    try await untilInStep(session, as: robin.person)
    try await expectAgrees([robin.primary.id, robin.toys.id], of: session, as: robin.person)
  }

  /// A child's primary list, A, B, Z, where Morgan claimed Z in full, so the parent, who isn't a recipient, sees only
  /// A and B, and the child's other list with Kite. Z is last on the server, so the server puts a created item after
  /// it.
  private func childsLists() async throws -> (
    parent: Fixture.Person, child: Fixture.Person, list: Fixture.List, other: Fixture.List, session: SessionModel
  ) {
    let builder = instance.builder
    let parent = try await builder.person("Pat")
    let child = try await builder.person("Emma", parents: [parent])
    let morgan = try await builder.person("Morgan")
    _ = try await builder.group("Family", users: [child, morgan, parent])
    let list = try await builder.primaryList(of: child)
    for title in ["A", "B"] {
      _ = try await builder.item(title, on: list, as: child)
    }
    let z = try await builder.item("Z", on: list, as: child)
    _ = try await builder.claim(z, as: morgan)
    let other = try await builder.list("Other", of: child)
    _ = try await builder.item("Kite", on: other, as: child)
    let session = try await signedIn(as: parent)
    #expect(session.list(id: list.id)?.canEdit == true)
    #expect(session.items(onList: list.id).map { "\($0.title)@\($0.position)" } == ["A@0", "B@1"])
    return (parent, child, list, other, session)
  }

  @Test(
    """
    A parent who isn't a recipient drops an item after one that they added with no connection, on a list whose last \
    item they don't see: the first send reads the place from the added item, and on the server and in the copy the \
    item lands after it
    """
  )
  func besideAnAddedItem() async throws {
    let (parent, child, list, other, session) = try await childsLists()
    instance.conditioner.dropEverything()
    var form = ItemDraft(given: .words("Ship"))
    form.listID = list.id
    guard case .added(let added) = await session.add(&form) else {
      Issue.record("The add gave no item")
      return
    }
    // The list guesses Ship's place, after B: the server will put it after Z.
    await session.moveItem(try id(of: "Kite", on: other.id, in: session), toList: list.id, beside: .after(added.id))
    #expect(inCopy(list.id, of: session) == ["A", "B", "Ship", "Kite"])
    #expect(inCopy(other.id, of: session).isEmpty)
    await until { session.isInstanceUnreachable }

    instance.conditioner.passEverything()
    let sent = instance.conditioner.requests.count
    let pull = instance.conditioner.hold(Self.versions, at: .request)
    let syncing = Task { await session.syncNow() }
    await pull.waitUntilHeld()
    await until { session.unsentChangeCount == 0 }
    #expect(try seen(Self.update, from: sent).map(fields) == [["list_id", "position"]])
    #expect(try await onServer(list.id, as: child) == ["A", "B", "Z", "Ship", "Kite"])
    #expect(inCopy(list.id, of: session) == ["A", "B", "Ship", "Kite"])
    try await expectAgrees([list.id, other.id], of: session, as: parent, isWhole: false)

    pull.release()
    _ = await syncing.value
    try await untilInStep(session, as: parent)
    #expect(inCopy(list.id, of: session) == ["A", "B", "Ship", "Kite"])
    try await expectAgrees([list.id, other.id], of: session, as: parent, isWhole: false)
    #expect(session.lateRefusals.isEmpty)
  }

  // MARK: - 6. A refusal

  @Test(
    """
    A drop that the server refuses with cannot_edit_target_list puts the item back in its place, and the other \
    items back in theirs, on both lists, in every window, and shows in the window of the drop
    """
  )
  func refused() async throws {
    let builder = instance.builder
    let robin = try await instance.person("Robin", items: ["Ball", "Bat", "Cap"])
    let morgan = try await builder.person("Morgan")
    _ = try await builder.group("Family", users: [robin, morgan])
    let lego = try await builder.list("Lego", of: morgan)
    for title in ["Brick", "Plate"] {
      _ = try await builder.item(title, on: lego, as: morgan)
    }
    try await builder.accept(try await builder.invite(robin, to: lego, as: morgan))
    let diagnostics = RecordingDiagnostics()
    let session = try await signedIn(as: robin, diagnostics: diagnostics)
    let primary = try #require(session.primaryList)
    let bat = try #require(session.items(onList: primary.id).first { $0.title == "Bat" })
    let before = session.items(onList: primary.id) + session.items(onList: lego.id)
    await session.cameToForeground(window: window)

    // Robin leaves Lego in a browser. They still see it, through the group, as a giver, and the copy doesn't know.
    try await robin.signedIn().send("DELETE", "/lists/\(lego.id)/recipients/\(robin.id)").expecting(204)
    let pull = instance.conditioner.hold(Self.versions, at: .request)
    await session.moveItem(
      bat.id, toList: lego.id, beside: .before(try id(of: "Plate", on: lego.id, in: session)), from: window)
    #expect(inCopy(lego.id, of: session) == ["Brick", "Bat", "Plate"])
    #expect(inCopy(primary.id, of: session) == ["Ball", "Cap"])

    // Rolled back before the pull: every item is back in its place, as the server has it.
    await pull.waitUntilHeld()
    await until { session.unsentChangeCount == 0 }
    #expect(session.items(onList: primary.id) + session.items(onList: lego.id) == before)
    #expect(session.list(id: primary.id)?.itemCount == 3)
    #expect(session.itemPage(id: bat.id)?.list.id == primary.id)
    pull.release()

    await until { session.lateRefusalAlert != nil }
    let alert = try #require(session.lateRefusalAlert)
    #expect(alert.window == window)
    #expect(alert.refusals.map(\.title) == ["Bat"])
    #expect(alert.refusals.first?.refusal.code == .cannotEditTargetList)
    #expect(diagnostics.faults == [.refusedWrite(.updateItem, code: "cannot_edit_target_list")])
    #expect(try await onServer(primary.id, as: robin) == ["Ball", "Bat", "Cap"])
  }
}
