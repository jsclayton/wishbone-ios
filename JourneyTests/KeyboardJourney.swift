import TestSupport
import XCTest

/// The journey of a person with a hardware keyboard, against a real test server: Command-2 selects Lists, Command-N
/// opens the Add screen and the typed words go into its field, Command-1 selects Home, Command-R syncs, and
/// Command-comma opens Settings, behind which a key of the frame's does nothing. See "Keyboard shortcuts"
/// in `docs/screens/README.md`, and Actions in `docs/screens/tabs-and-sidebar.md` and `docs/screens/settings.md`.
///
/// XCTest presses the keys as a hardware keyboard does. XCTest's Escape never reaches the app on the simulator, as a
/// press or as a key command, so the hosted `KeyboardShortcutsTests` hold Escape. The system's list of shortcuts,
/// which shows while Command is held, is checked by hand. The journey audits no screen: each one it reaches has its
/// audit in another journey.
nonisolated final class KeyboardJourney: JourneyTestCase {
  @MainActor
  func testKeyboardShortcuts() async {
    continueAfterFailure = false
    // XCTest reports an error that a test throws at the place of the last error thrown anywhere, even one that
    // was caught. So the journey catches its own error, and fails with it here.
    do {
      try await useTheKeys()
    } catch {
      XCTFail("\(error)")
    }
  }

  @MainActor
  private func useTheKeys() async throws {
    let server = try await TestServer.shared()
    let builder = try await FixtureBuilder(server: server)
    let kai = try await builder.person("Kai")
    // A user who confirmed their profile, so the app shows them no profile gate.
    try await builder.confirmProfile(of: kai)
    let list = try await builder.list("Games", of: kai)
    let first = try await builder.item(builder.name("Chess set"), on: list, as: kai)

    let app = Audit.app()
    app.launchEnvironment["WISHBONE_JOURNEY_START_SIGNED_OUT"] = "1"
    app.launchEnvironment["WISHBONE_JOURNEY_LOGIN_LINK"] = try await builder.loginLink(for: kai).absoluteString
    // The timer waits an hour, so it never syncs during the journey: only Command-R brings the new item below.
    app.launchEnvironment["WISHBONE_JOURNEY_TIMER_SECONDS"] = "3600"
    app.launch()
    let tabs = app.tabBars.firstMatch
    let home = tabs.buttons[Audit.words("Home")]
    let lists = tabs.buttons[Audit.words("Lists")]
    XCTAssertTrue(lists.waitForExistence(timeout: 60), "The tabs didn't show after the sign-in.")
    XCTAssertTrue(wait(until: home, isSelected: true), "The window didn't open on Home.")

    // Command-2: Lists.
    app.typeKey("2", modifierFlags: .command)
    XCTAssertTrue(wait(until: lists, isSelected: true), "Command-2 didn't select Lists.")

    // Command-N: the Add screen, with its field ready. The typed words go into it, with no tap.
    app.typeKey("n", modifierFlags: .command)
    let field = app.searchFields[Audit.words("Paste a link or type what you want")]
    XCTAssertTrue(field.waitForExistence(timeout: 30), "Command-N didn't open the Add screen.")
    waitForKeyboardFocus(of: field, "Command-N didn't ready the Add screen's field.")
    app.typeText("Socks")
    XCTAssertEqual(field.value as? String, "Socks", "The typed words didn't go into the Add screen's field.")

    // Command-1: Home. Command-2: Lists again, and the list's page.
    app.typeKey("1", modifierFlags: .command)
    XCTAssertTrue(wait(until: home, isSelected: true), "Command-1 didn't select Home.")
    app.typeKey("2", modifierFlags: .command)
    XCTAssertTrue(wait(until: lists, isSelected: true), "Command-2 didn't select Lists again.")
    // A list's row reads words made from a format, which the double-length pseudo-language puts after its places.
    let listRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", list.name)).firstMatch
    XCTAssertTrue(listRow.waitForExistence(timeout: 30), "The Lists tab has no row for the list.")
    listRow.tap()
    let row = { (title: String) in
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
    XCTAssertTrue(row(first.title).waitForExistence(timeout: 30), "The list's page has no row for its item.")

    // Command-R: Sync now. An item added on the server shows on the page, with nothing touched.
    let added = try await builder.item(builder.name("Dominoes"), on: list, as: kai)
    app.typeKey("r", modifierFlags: .command)
    XCTAssertTrue(row(added.title).waitForExistence(timeout: 30), "Command-R didn't bring the new item.")

    // Command-comma: Settings. A key of the frame's does nothing behind it. XCTest's Escape doesn't reach the app on
    // the simulator, so Done closes Settings here: the hosted `KeyboardShortcutsTests` press Escape.
    app.typeKey(",", modifierFlags: .command)
    let settings = app.navigationBars[Audit.words("Settings")]
    XCTAssertTrue(settings.waitForExistence(timeout: 30), "Command-comma didn't open Settings.")
    app.typeKey("1", modifierFlags: .command)
    settings.buttons[Audit.words("Done")].tap()
    XCTAssertTrue(settings.waitForNonExistence(timeout: 30), "Done didn't close Settings.")
    XCTAssertTrue(lists.isSelected, "Command-1 changed the tab behind Settings.")
    XCTAssertTrue(row(added.title).exists, "The list's page didn't stay behind Settings.")
    app.terminate()
  }

  /// Waits until the tab is selected, or not. Returns whether it came to be.
  @MainActor
  private func wait(until tab: XCUIElement, isSelected: Bool) -> Bool {
    let selected = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "isSelected == %@", NSNumber(value: isSelected)), object: tab)
    return XCTWaiter.wait(for: [selected], timeout: 30) == .completed
  }
}
