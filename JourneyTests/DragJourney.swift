import TestSupport
import XCTest

/// The journey of a person who drags items, against a real test server: the journeys' one drag test of an item. See
/// "A drag between lists is a move", "Where an item can land" and "One item for each drag" in `docs/spec.md`, and the
/// drop targets under Windows in `docs/screens/list.md` and `docs/screens/tabs-and-sidebar.md`.
///
/// In a window with the sidebar, as on an iPad in landscape: a drag onto a person's row, or onto the row of the item's
/// own list, changes nothing, because those rows refuse it. On the list's page, a drag of an item above another puts
/// it there, and the server has the same order. A drag of an item onto another list's row in the sidebar moves it to
/// the end of that list, and the item leaves the page. With the list sorted by price, a drag to another place on the
/// page changes nothing: a list in another order takes no reorder.
///
/// **It skips itself where no sidebar shows,** as on the gate's iPhone: there no screen shows an item and another
/// list's row together, and the iPhone's lists start no item drag yet (see "Where an item can land" in
/// `docs/spec.md`). The gate allows the skip (`allowedSkips` in `scripts/gate/steps.mjs`), and the hosted
/// `ItemDragTests` hold the drop's decisions there.
nonisolated final class DragJourney: JourneyTestCase {
  @MainActor
  func testDrag() async throws {
    continueAfterFailure = false
    // XCTest reports an error that a test throws at the place of the last error thrown anywhere, even one that
    // was caught. So the journey catches its own error, and fails with it here. A skip is not a failure.
    do {
      try await drag()
    } catch let skip as XCTSkip {
      throw skip
    } catch {
      XCTFail("\(error)")
    }
  }

  @MainActor
  private func drag() async throws {
    let server = try await TestServer.shared()
    let builder = try await FixtureBuilder(server: server)
    let farOff = FixtureBuilder.monthAndDay(daysFromNow: Audit.farOff)
    let dana = try await builder.person("Dana", birthday: farOff)
    // A user who confirmed their profile, so the app shows them no profile gate.
    try await builder.confirmProfile(of: dana)
    // A person in a group with Dana, so the sidebar has a person's row.
    let jordan = try await builder.person("Jordan", birthday: farOff)
    _ = try await builder.group(builder.name("Pair"), users: [dana, jordan])
    let primary = try await builder.primaryList(of: dana)
    let toys = try await builder.list("Toys", of: dana)
    var items: [Fixture.Item] = []
    for title in ["Ball", "Cap", "Kite"] {
      items.append(try await builder.item(builder.name(title), on: primary, as: dana))
    }
    let (ball, cap, kite) = (items[0], items[1], items[2])
    let doll = try await builder.item(builder.name("Doll"), on: toys, as: dana)

    // An iPad in landscape shows the sidebar beside the page. The journey puts the device back as it was.
    let device = XCUIDevice.shared
    let orientation = device.orientation
    if UIDevice.current.userInterfaceIdiom == .pad { device.orientation = .landscapeLeft }
    defer { device.orientation = orientation }

    let app = Audit.app()
    app.launchEnvironment["WISHBONE_JOURNEY_START_SIGNED_OUT"] = "1"
    app.launchEnvironment["WISHBONE_JOURNEY_LOGIN_LINK"] = try await builder.loginLink(for: dana).absoluteString
    app.launch()
    let row = { (item: Fixture.Item) in
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", item.title)).firstMatch
    }

    // Dana's list's page, from the sidebar's row. The sidebar's row of a list reads only its name, and no other row
    // does. A narrow window has a tab bar in its place.
    let sidebarRow = { (name: String) in app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch }
    let tabBar = app.tabBars.firstMatch
    for _ in 0..<120 where !sidebarRow(primary.name).exists && !tabBar.exists {
      try await Task.sleep(for: .milliseconds(500))
    }
    guard sidebarRow(primary.name).exists else {
      app.terminate()
      throw XCTSkip(
        "The window has no sidebar, so no screen shows an item and another list's row together, and the iPhone's "
          + "lists start no item drag yet. See \"Where an item can land\" in docs/spec.md.")
    }
    sidebarRow(primary.name).tap()
    XCTAssertTrue(row(kite).waitForExistence(timeout: 30), "The list's page has no row for the last item.")

    // The rows that refuse the drag: a person's row, and the row of the item's own list. Nothing changes on the
    // server, which the reorder after them shows: the journal sends in order.
    XCTAssertTrue(sidebarRow(jordan.name).exists, "The sidebar has no row for the person in Dana's group.")
    drag(row(ball), to: sidebarRow(jordan.name))
    drag(row(ball), to: sidebarRow(primary.name))

    // A drag of Cap onto the top of Ball puts Cap first, at once and on the server.
    drag(row(cap), to: row(ball).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
    let isAbove = await isShown(cap, above: ball, in: app, row: row)
    XCTAssertTrue(isAbove, "The dragged item isn't above the other on the page.")
    var expected = [cap.title, ball.title, kite.title]
    var order = try await self.order(on: primary.id, as: dana, until: expected)
    XCTAssertEqual(order, expected, "The server's order isn't the page's.")

    // A drag of Kite onto the Toys row in the sidebar moves it to the end of Toys, and it leaves the page.
    drag(row(kite), to: sidebarRow(toys.name))
    XCTAssertTrue(row(kite).waitForNonExistence(timeout: 10), "The moved item is still on the list's page.")
    expected = [cap.title, ball.title]
    order = try await self.order(on: primary.id, as: dana, until: expected)
    XCTAssertEqual(order, expected, "The server still has the moved item on its old list.")
    let onToys = try await self.order(on: toys.id, as: dana, until: [doll.title, kite.title])
    XCTAssertEqual(onToys, [doll.title, kite.title], "The server doesn't have the item at the end of Toys.")

    // Sorted by price, the list takes no reorder: a drag of Ball onto the top of Cap changes nothing.
    let bar = app.navigationBars[primary.name]
    let edit = bar.buttons.matching(NSPredicate(format: "label IN %@", ["Edit", "Edit Edit"])).firstMatch
    XCTAssertTrue(edit.waitForExistence(timeout: 10), "The list's page has no Edit button in List order.")
    try sortByPrice(in: app, bar: bar, edit: edit)
    let isBallAbove = row(ball).frame.minY < row(cap).frame.minY
    drag(row(ball), to: row(cap).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
    // The app would send a reorder within a moment of the drop.
    try await Task.sleep(for: .seconds(3))
    XCTAssertEqual(
      row(ball).frame.minY < row(cap).frame.minY, isBallAbove, "A drag on a list sorted by price changed the page.")
    order = try await self.order(on: primary.id, as: dana, until: nil)
    XCTAssertEqual(order, expected, "A drag on a list sorted by price changed the server's order.")
    app.terminate()
  }

  /// Drags the element onto the target: a press long enough to lift it, a slow drag, and a hold over the target, so
  /// that the target has time to take it.
  @MainActor
  private func drag(_ element: XCUIElement, to target: XCUIElement) {
    drag(element, to: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
  }

  @MainActor
  private func drag(_ element: XCUIElement, to target: XCUICoordinate) {
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
      forDuration: 1.2, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1)
  }

  /// Whether the page shows the item above the other within a while.
  @MainActor
  private func isShown(
    _ item: Fixture.Item, above other: Fixture.Item, in app: XCUIApplication,
    row: (Fixture.Item) -> XCUIElement
  ) async -> Bool {
    for _ in 0..<20 {
      if row(item).exists, row(other).exists, row(item).frame.minY < row(other).frame.minY { return true }
      try? await Task.sleep(for: .milliseconds(500))
    }
    return false
  }

  /// Chooses Price in the menu's Sort, and waits until Edit is gone. It taps Price at the point where it was, as
  /// `ReorderJourney` does.
  @MainActor
  private func sortByPrice(in app: XCUIApplication, bar: XCUIElement, edit: XCUIElement) throws {
    let more = bar.buttons[Audit.words("More")].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 10), "The list's page has no menu.")
    more.tap()
    let sort = app.buttons[Audit.words("Sort")].firstMatch
    XCTAssertTrue(sort.waitForExistence(timeout: 10), "The menu has no Sort.")
    sort.tap()
    let price = app.buttons[Audit.words("Price")].firstMatch
    let hittable = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == true AND hittable == true"), object: price)
    XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 30), .completed, "Sort has no Price to tap.")
    let frame = try price.snapshot().frame
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    XCTAssertTrue(edit.waitForNonExistence(timeout: 10), "Price didn't sort the list by price.")
  }

  /// The titles of the list's items, in the list's order, as the server has them. The app sends a change behind the
  /// drop, so with an order given this asks until the server has it, and gives up after a long time. With none, it
  /// reads the order once.
  @MainActor
  private func order(on list: String, as person: Fixture.Person, until expected: [String]?) async throws -> [String] {
    let session = try person.signedIn()
    var titles: [String] = []
    for _ in 0..<60 {
      titles = try await session.all("/lists/\(list)/items").compactMap { $0["title"].string }
      if titles == expected ?? titles { return titles }
      try await Task.sleep(for: .milliseconds(500))
    }
    return titles
  }
}
