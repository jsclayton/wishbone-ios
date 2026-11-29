import TestSupport
import XCTest

/// The journey of a person who drags items, against a real test server: the journeys' one drag test of an item. See
/// "A drag between lists is a move", "Where an item can land" and "One item for each drag" in `docs/spec.md`, and the
/// drop targets under Windows in `docs/screens/list.md` and `docs/screens/tabs-and-sidebar.md`.
///
/// It does what the window and the system allow, never what the device is:
///
/// - **A window with the sidebar,** as on an iPad in landscape: a drag onto a person's row, or onto the row of the
///   item's own list, changes nothing, because those rows refuse it. On the list's page, a drag of an item above
///   another puts it there, and the server has the same order. A drag of an item onto another list's row in the
///   sidebar moves it to the end of that list, and the item leaves the page.
/// - **A window with the tab bar,** as on an iPhone: on the list's page, a tap on an item's row opens its page once,
///   a long press opens the row's context menu, whose Move to… opens the picker, and a drag of an item above another
///   puts it there. The menu and the drag share the press.
/// - Either way, with the list sorted by price, a drag to another place on the page changes nothing: a list in another
///   order takes no reorder.
/// - **Two windows side by side,** where the system has Windowed Apps (an iPad's Multitasking setting): the journey
///   tiles the app's window to the left, opens the other list in a new window, and tiles that to the right. An item
///   dragged from the right window onto the top half of a row on the left window's list lands before that row's item,
///   and one onto the bottom half lands after it, at once and on the server. At its end, the journey closes the new
///   window and fills the screen with the first again. Where the system has no window controls, as on an iPhone, it
///   says so and leaves this part out.
///
/// In a window of its own, until it is touched, XCTest reads every element's frame scaled and shifted, so after it
/// tiles a window the journey taps its top edge.
nonisolated final class DragJourney: JourneyTestCase {
  @MainActor
  func testDrag() async {
    continueAfterFailure = false
    // XCTest reports an error that a test throws at the place of the last error thrown anywhere, even one that
    // was caught. So the journey catches its own error, and fails with it here.
    do {
      try await drag()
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
    let egg = try await builder.item(builder.name("Egg"), on: toys, as: dana)

    // An iPad in landscape shows the sidebar beside the page. The journey puts the device back as it was.
    let device = XCUIDevice.shared
    let orientation = device.orientation
    if UIDevice.current.userInterfaceIdiom == .pad { device.orientation = .landscapeLeft }
    defer { device.orientation = orientation }

    let app = Audit.app()
    app.launchEnvironment["WISHBONE_JOURNEY_START_SIGNED_OUT"] = "1"
    app.launchEnvironment["WISHBONE_JOURNEY_LOGIN_LINK"] = try await builder.loginLink(for: dana).absoluteString
    app.launch()

    // The sidebar's row of a list reads only its name, and no other row does. A narrow window has a tab bar in its
    // place.
    let tabBar = app.tabBars.firstMatch
    for _ in 0..<120 where !sidebarRow(primary.name, in: app).exists && !tabBar.exists {
      try await Task.sleep(for: .milliseconds(500))
    }
    var expected: [String]
    if sidebarRow(primary.name, in: app).exists {
      try await dragWithTheSidebar(
        app, as: dana, jordan: jordan, primary: primary, toys: toys, items: items, doll: doll, egg: egg)
      expected = [cap.title, ball.title]
    } else {
      try await dragWithTheTabBar(app, as: dana, primary: primary, items: items)
      expected = [cap.title, ball.title, kite.title]
    }

    // Sorted by price, the list takes no reorder: a drag of Ball onto the top of Cap changes nothing.
    let bar = app.navigationBars[primary.name]
    let edit = bar.buttons.matching(NSPredicate(format: "label IN %@", ["Edit", "Edit Edit"])).firstMatch
    XCTAssertTrue(edit.waitForExistence(timeout: 10), "The list's page has no Edit button in List order.")
    try sortByPrice(in: app, bar: bar, edit: edit)
    let isBallAbove = row(ball, in: app).frame.minY < row(cap, in: app).frame.minY
    drag(row(ball, in: app), to: row(cap, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
    // The app would send a reorder within a moment of the drop.
    try await Task.sleep(for: .seconds(3))
    XCTAssertEqual(
      row(ball, in: app).frame.minY < row(cap, in: app).frame.minY, isBallAbove,
      "A drag on a list sorted by price changed the page.")
    let order = try await self.order(on: primary.id, as: dana, until: nil)
    XCTAssertEqual(order, expected, "A drag on a list sorted by price changed the server's order.")
    // Two windows side by side need the system's window controls, or its resize grabber on a window that fills the
    // screen.
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let tiles =
      springboard.buttons.matching(identifier: Self.windowControls).firstMatch.waitForExistence(timeout: 5)
      || springboard.otherElements["resize-grabber"].firstMatch.exists
    app.terminate()
    guard tiles else {
      print(
        "The system shows no window controls, as on an iPhone, so the journey drops at a point from another window "
          + "only where the system has Windowed Apps.")
      return
    }

    try await dragFromAnotherWindow(as: dana, primary: primary, toys: toys, order: expected, doll: doll, egg: egg)
  }

  /// In a window with the sidebar: the rows that refuse a drag, a reorder on the page, and a move onto another list's
  /// row. It leaves Dana's list's page in List order, with Cap and Ball.
  @MainActor
  private func dragWithTheSidebar(
    _ app: XCUIApplication, as dana: Fixture.Person, jordan: Fixture.Person, primary: Fixture.List,
    toys: Fixture.List,
    items: [Fixture.Item], doll: Fixture.Item, egg: Fixture.Item
  ) async throws {
    let (ball, cap, kite) = (items[0], items[1], items[2])
    sidebarRow(primary.name, in: app).tap()
    XCTAssertTrue(row(kite, in: app).waitForExistence(timeout: 30), "The list's page has no row for the last item.")

    // The rows that refuse the drag: a person's row, and the row of the item's own list. Nothing changes on the
    // server, which the reorder after them shows: the journal sends in order.
    XCTAssertTrue(sidebarRow(jordan.name, in: app).exists, "The sidebar has no row for the person in Dana's group.")
    drag(row(ball, in: app), to: sidebarRow(jordan.name, in: app))
    drag(row(ball, in: app), to: sidebarRow(primary.name, in: app))

    // A drag of Cap onto the top of Ball puts Cap first, at once and on the server.
    drag(row(cap, in: app), to: row(ball, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
    let isAbove = await isShown(cap, above: ball, in: app)
    XCTAssertTrue(isAbove, "The dragged item isn't above the other on the page.")
    var order = try await self.order(on: primary.id, as: dana, until: [cap.title, ball.title, kite.title])
    XCTAssertEqual(order, [cap.title, ball.title, kite.title], "The server's order isn't the page's.")

    // A drag of Kite onto the Toys row in the sidebar moves it to the end of Toys, and it leaves the page.
    drag(row(kite, in: app), to: sidebarRow(toys.name, in: app))
    XCTAssertTrue(row(kite, in: app).waitForNonExistence(timeout: 10), "The moved item is still on the list's page.")
    order = try await self.order(on: primary.id, as: dana, until: [cap.title, ball.title])
    XCTAssertEqual(order, [cap.title, ball.title], "The server still has the moved item on its old list.")
    let onToys = try await self.order(on: toys.id, as: dana, until: [doll.title, egg.title, kite.title])
    XCTAssertEqual(onToys, [doll.title, egg.title, kite.title], "The server doesn't have the item at the end of Toys.")
  }

  /// In a window with the tab bar: a tap opens an item's page once, a long press opens the row's context menu, and a
  /// drag reorders. It leaves Dana's list's page in List order, with Cap, Ball and Kite.
  @MainActor
  private func dragWithTheTabBar(
    _ app: XCUIApplication, as dana: Fixture.Person, primary: Fixture.List, items: [Fixture.Item]
  ) async throws {
    let (ball, cap, kite) = (items[0], items[1], items[2])
    try openList(primary, of: dana, in: app)

    // A tap opens the item's page, once: one Back shows the list's page again.
    try openAndGoBack(cap, on: primary, in: app)

    // A long press opens the row's context menu, and its Move to… opens the picker, as on the item's page. The menu is
    // the list's, and it asks the row to open its sheet: one action proves the way, which every action of the menu
    // shares. Cancel closes the picker, and nothing moves.
    row(ball, in: app).press(forDuration: 1.5)
    let moveTo = app.buttons[Audit.words("Move to…")].firstMatch
    XCTAssertTrue(moveTo.waitForExistence(timeout: 10), "A long press on an item's row didn't open its context menu.")
    moveTo.tap()
    let picker = app.navigationBars[Audit.words("Move to…")]
    XCTAssertTrue(picker.waitForExistence(timeout: 10), "Move to… in the row's context menu didn't open the picker.")
    picker.buttons[Audit.words("Cancel")].tap()
    XCTAssertTrue(picker.waitForNonExistence(timeout: 10), "Cancel didn't close the Move to… picker.")

    // A drag of Cap onto the top of Ball puts Cap first, at once and on the server: the menu doesn't stop the drag.
    drag(row(cap, in: app), to: row(ball, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
    let isAbove = await isShown(cap, above: ball, in: app)
    XCTAssertTrue(isAbove, "The dragged item isn't above the other on the page.")
    let order = try await self.order(on: primary.id, as: dana, until: [cap.title, ball.title, kite.title])
    XCTAssertEqual(order, [cap.title, ball.title, kite.title], "The server's order isn't the page's.")
  }

  /// Two windows side by side, where the system tiles them: Dana's list on the left, and Toys, opened in a new
  /// window, on the right. Egg onto the top half of the list's first item lands before it, and Doll onto the bottom
  /// half of the same item lands after it. At the end, the new window closes, and the first fills the screen again.
  /// `order` is the order of Dana's list before the drops.
  @MainActor
  private func dragFromAnotherWindow(
    as dana: Fixture.Person, primary: Fixture.List, toys: Fixture.List, order before: [String], doll: Fixture.Item,
    egg: Fixture.Item
  ) async throws {
    // In portrait, XCTest's coordinates and SpringBoard's agree.
    XCUIDevice.shared.orientation = .portrait
    let app = Audit.app()
    app.launch()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    defer { app.terminate() }
    let tiled = try await tile("Left", in: springboard, at: 0.25)
    // From here, the windows go back as they were however the journey ends, so the next journey doesn't start tiled.
    defer { closeAndFill(springboard) }
    XCTAssertTrue(tiled, "The system showed window controls, and then none.")
    XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "The window on the left has no tab bar.")
    // The Lists tab, by its keyboard shortcut. Then Toys in a new window, from its row's context menu.
    app.typeKey("2", modifierFlags: .command)
    let toysRow = listRow(toys, of: dana, in: app)
    XCTAssertTrue(toysRow.waitForExistence(timeout: 30), "The Lists tab has no row for Toys.")
    toysRow.press(forDuration: 1.5)
    let open = app.buttons[Audit.words("Open in New Window")].firstMatch
    XCTAssertTrue(open.waitForExistence(timeout: 10), "Toys's row has no Open in New Window.")
    open.tap()
    XCTAssertTrue(row(egg.title, in: app).waitForExistence(timeout: 30), "The new window doesn't show Toys.")
    _ = try await tile("Right", in: springboard, at: 0.75)
    try await touchTop(of: 0.25, in: springboard)

    // Dana's list in the window on the left.
    listRow(primary, of: dana, in: app).tap()
    let head = before[0]
    XCTAssertTrue(
      row(head, in: app).waitForExistence(timeout: 30), "The window on the left has no row for Dana's list.")

    // Egg onto the top half of the first item: before it.
    drag(row(egg.title, in: app), to: row(head, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)))
    var expected = [egg.title] + before
    var order = try await self.order(on: primary.id, as: dana, until: expected)
    XCTAssertEqual(order, expected, "An item dropped on the top half of a row didn't land before it.")
    // Doll onto the bottom half of the same item: after it.
    drag(row(doll.title, in: app), to: row(head, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)))
    expected = [egg.title, head, doll.title] + before.dropFirst()
    order = try await self.order(on: primary.id, as: dana, until: expected)
    XCTAssertEqual(order, expected, "An item dropped on the bottom half of a row didn't land after it.")
    let isAfter = await isShown(head, above: doll.title, in: app)
    XCTAssertTrue(isAfter, "The page doesn't show the dropped item after the row it was dropped on.")
  }

  /// Tiles the app's front window with the Zoom button's menu: "Left" or "Right". A window that fills the screen shows
  /// no controls, so the journey first makes it smaller with its resize grabber. Then it touches the window's top
  /// edge, at the share of the screen's width given. False when the system shows no window controls.
  @MainActor
  private func tile(_ place: String, in springboard: XCUIApplication, at share: CGFloat) async throws -> Bool {
    let controls = springboard.buttons.matching(identifier: Self.windowControls)
    if !controls.firstMatch.waitForExistence(timeout: 5) {
      let grabber = springboard.otherElements["resize-grabber"].firstMatch
      guard grabber.waitForExistence(timeout: 5) else { return false }
      grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
        forDuration: 0.5, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7)),
        withVelocity: .slow, thenHoldForDuration: 0.5)
    }
    let control = controls.allElementsBoundByIndex.max { $0.frame.minX < $1.frame.minX } ?? controls.firstMatch
    guard control.waitForExistence(timeout: 10) else { return false }
    control.tap()
    let zoom = springboard.buttons["Zoom-button"].firstMatch
    XCTAssertTrue(zoom.waitForExistence(timeout: 10), "The window controls have no Zoom button.")
    zoom.press(forDuration: 1.5)
    let item = springboard.buttons[place].firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 10), "The Zoom button's menu has no \(place).")
    item.tap()
    try await Task.sleep(for: .seconds(2))
    try await touchTop(of: share, in: springboard)
    return true
  }

  /// The identifier of SpringBoard's window controls of each of the app's windows.
  private static let windowControls = "window-controls:com.codemonkeylabs.wishbone"

  /// Touches the top edge of the window at the share of the screen's width, where a tap does nothing, so that XCTest
  /// reads its elements' frames as they are.
  @MainActor
  private func touchTop(of share: CGFloat, in springboard: XCUIApplication) async throws {
    springboard.coordinate(withNormalizedOffset: CGVector(dx: share, dy: 0.05)).tap()
    try await Task.sleep(for: .seconds(1))
  }

  /// Closes the window on the right, if there are two, and fills the screen with the one on the left, as the next
  /// journey expects.
  @MainActor
  private func closeAndFill(_ springboard: XCUIApplication) {
    let controls = springboard.buttons.matching(identifier: Self.windowControls)
    // With two windows, the one on the right closes. With one, as after a failure before the second opened, nothing
    // closes.
    let windows = controls.allElementsBoundByIndex
    if windows.count >= 2, let right = windows.max(by: { $0.frame.minX < $1.frame.minX }) {
      right.tap()
      let close = springboard.buttons["Close-button"].firstMatch
      if close.waitForExistence(timeout: 10) { close.tap() }
    }
    let left = controls.firstMatch
    guard left.waitForExistence(timeout: 10) else { return }
    left.tap()
    let zoom = springboard.buttons["Zoom-button"].firstMatch
    guard zoom.waitForExistence(timeout: 10) else { return }
    zoom.press(forDuration: 1.5)
    let fill = springboard.buttons["Fill"].firstMatch
    if fill.waitForExistence(timeout: 10) { fill.tap() }
  }

  /// The Lists tab, then the list's page.
  @MainActor
  private func openList(_ list: Fixture.List, of person: Fixture.Person, in app: XCUIApplication) throws {
    let lists = app.tabBars.firstMatch.buttons[Audit.words("Lists")]
    XCTAssertTrue(lists.waitForExistence(timeout: 60), "The tabs didn't show after the sign-in.")
    lists.tap()
    let listRow = listRow(list, of: person, in: app)
    XCTAssertTrue(listRow.waitForExistence(timeout: 30), "The Lists tab has no row for the list.")
    listRow.tap()
  }

  /// A tap on the item's row, then Back: the list's page shows again, so the tap pushed the item's page once.
  @MainActor
  private func openAndGoBack(_ item: Fixture.Item, on list: Fixture.List, in app: XCUIApplication) throws {
    XCTAssertTrue(row(item, in: app).waitForExistence(timeout: 30), "The list's page has no row for the item.")
    row(item, in: app).tap()
    let itemBar = app.navigationBars[item.title]
    XCTAssertTrue(itemBar.waitForExistence(timeout: 30), "A tap on an item's row didn't open its page.")
    itemBar.buttons.matching(identifier: "BackButton").firstMatch.tap()
    XCTAssertTrue(
      app.navigationBars[list.name].waitForExistence(timeout: 10),
      "One Back from the item's page didn't show the list's page: the tap pushed it more than once.")
  }

  /// An item's row. Its label starts with the item's title.
  @MainActor
  private func row(_ item: Fixture.Item, in app: XCUIApplication) -> XCUIElement {
    row(item.title, in: app)
  }

  @MainActor
  private func row(_ title: String, in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
  }

  /// A list's row in the Lists tab. It reads the list's name, then its recipients' names. In the double-length
  /// pseudo-language, iOS puts the format's places before the doubled words, so the journey finds the row by the words
  /// that it contains, as `MoveJourney` does.
  @MainActor
  private func listRow(_ list: Fixture.List, of person: Fixture.Person, in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "\(list.name), \(person.name)")).firstMatch
  }

  /// A row of the sidebar: it reads only its name.
  @MainActor
  private func sidebarRow(_ name: String, in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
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
  private func isShown(_ item: Fixture.Item, above other: Fixture.Item, in app: XCUIApplication) async -> Bool {
    await isShown(item.title, above: other.title, in: app)
  }

  @MainActor
  private func isShown(_ item: String, above other: String, in app: XCUIApplication) async -> Bool {
    for _ in 0..<20 {
      if row(item, in: app).exists, row(other, in: app).exists,
        row(item, in: app).frame.minY < row(other, in: app).frame.minY
      {
        return true
      }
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
