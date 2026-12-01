import TestSupport
import XCTest

/// The journey of a person who edits their list's name, against a real test server. From the Lists tab, their own
/// list's page, whose toolbar menu opens Edit list. With nothing typed, a swipe down closes the sheet. With a typed
/// name, the sheet holds its changes: a swipe down doesn't close it, and Cancel asks "Discard your changes?" first.
/// See "Closing a window" in `docs/spec.md`, "Forms and pickers" in `docs/screens/README.md`, and Edit list in
/// `docs/screens/list.md`.
///
/// Edit list has no hosted test: SwiftUI gives the toolbar menu's items only when the system shows the menu, which a
/// hosted test can't do. So this journey holds that Edit list says it has typed changes (`holdsTypedChanges`), the
/// same mark that makes its window ask before it closes.
nonisolated final class EditListJourney: JourneyTestCase {
  @MainActor
  func testEditListHoldsTypedChanges() async {
    continueAfterFailure = false
    // XCTest reports an error that a test throws at the place of the last error thrown anywhere, even one that
    // was caught. So the journey catches its own error, and fails with it here.
    do {
      try await editList()
    } catch {
      XCTFail("\(error)")
    }
  }

  @MainActor
  private func editList() async throws {
    let server = try await TestServer.shared()
    let builder = try await FixtureBuilder(server: server)
    let farOff = FixtureBuilder.monthAndDay(daysFromNow: Audit.farOff)
    let kit = try await builder.person("Kit", birthday: farOff)
    // A user who confirmed their profile, so the app shows them no profile gate.
    try await builder.confirmProfile(of: kit)
    let list = try await builder.list("Games", of: kit)

    let app = Audit.app()
    app.launchEnvironment["WISHBONE_JOURNEY_START_SIGNED_OUT"] = "1"
    app.launchEnvironment["WISHBONE_JOURNEY_LOGIN_LINK"] = try await builder.loginLink(for: kit).absoluteString
    app.launch()
    let lists = app.tabBars.firstMatch.buttons[Audit.words("Lists")]
    XCTAssertTrue(lists.waitForExistence(timeout: 60), "The tabs didn't show after the sign-in.")

    // The Lists tab, then the list's page.
    lists.tap()
    // A list's row reads words made from a format, which the double-length pseudo-language puts after its places.
    let listRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", list.name)).firstMatch
    XCTAssertTrue(listRow.waitForExistence(timeout: 30), "The Lists tab has no row for the list.")
    listRow.tap()
    let more = app.navigationBars.firstMatch.buttons[Audit.words("More")].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 30), "The list's page has no menu.")

    // Edit list with nothing typed: a swipe down closes the sheet.
    let sheet = openEditList(in: app, more: more)
    swipeDown(sheet, in: app)
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "A swipe down didn't close Edit list with nothing typed.")

    // Edit list with a typed name: a swipe down leaves the sheet, with the name as it was typed.
    let typedSheet = openEditList(in: app, more: more)
    let name = app.textFields.matching(NSPredicate(format: "value == %@", list.name)).firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 10), "Edit list has no field with the list's name.")
    name.tap()
    name.typeText(" night")
    let typed = app.textFields.matching(NSPredicate(format: "value ENDSWITH %@", " night")).firstMatch
    XCTAssertTrue(typed.waitForExistence(timeout: 10), "The typed name didn't show in Edit list.")
    swipeDown(typedSheet, in: app)
    XCTAssertFalse(
      typedSheet.waitForNonExistence(timeout: 5), "A swipe down closed Edit list, which held typed changes.")
    XCTAssertTrue(typed.exists, "Edit list lost the typed name after a swipe down.")

    // Cancel asks first. Discard closes the sheet.
    typedSheet.buttons[Audit.words("Cancel")].firstMatch.tap()
    let discard = app.buttons[Audit.words("Discard")].firstMatch
    XCTAssertTrue(discard.waitForExistence(timeout: 10), "Cancel didn't ask before it closed Edit list.")
    XCTAssertTrue(
      app.staticTexts[Audit.words("Discard your changes?")].exists, "Cancel's question isn't Edit list's own.")
    discard.tap()
    XCTAssertTrue(typedSheet.waitForNonExistence(timeout: 10), "Discard didn't close Edit list.")
    app.terminate()
  }

  /// Opens Edit list from the list page's menu, and gives the sheet's navigation bar.
  @MainActor
  private func openEditList(in app: XCUIApplication, more: XCUIElement) -> XCUIElement {
    more.tap()
    let editList = app.buttons[Audit.words("Edit list")].firstMatch
    XCTAssertTrue(editList.waitForExistence(timeout: 10), "The list page's menu has no Edit list.")
    editList.tap()
    let sheet = app.navigationBars[Audit.words("Edit list")]
    XCTAssertTrue(sheet.waitForExistence(timeout: 10), "Edit list didn't open.")
    return sheet
  }

  /// Swipes the sheet down from its navigation bar to the bottom of the screen, as a person closes a sheet.
  @MainActor
  private func swipeDown(_ sheet: XCUIElement, in app: XCUIApplication) {
    let start = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
  }
}
