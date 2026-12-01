import SwiftUI
import Testing
import UIKit
import WishboneAPI
import WishboneSession
import WishboneUI

/// The keyboard's shortcuts behind the tabs: Command-N, Command-1, Command-2, Command-3, Command-R and Command-comma,
/// and Escape in Settings. See "Keyboard shortcuts" in `docs/screens/README.md`, and Actions in
/// `docs/screens/tabs-and-sidebar.md` and `docs/screens/settings.md`.
///
/// A test presses a key as iOS does with a hardware keyboard: it finds the key command that the window's responders
/// have for the keys, from what has the keyboard or from the sheet on top, and performs it. So it reaches the same
/// commands that the system's list of shortcuts shows. That a real keyboard reaches them is checked by hand.
@Suite("Keyboard shortcuts", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct KeyboardShortcutsTests {
  /// Each key of the frame's shortcuts, with Command.
  static let frameKeys = ["n", "1", "2", "3", "r", ","]

  @Test("Each shortcut does its action at the window's place: the Add screen with its field ready, the tabs, Settings")
  func eachShortcut() async throws {
    let device = try emptyDevice()
    let session = try #require(device.session)
    let window = try FrameWindow(session: session, device: device)
    await until { window.tabs?.selectedTab?.title == "Home" }
    let keys = Keys(window: window.window)

    // Command-2 and Command-3 select Lists and Gifts. Command-1 selects Home.
    try keys.press("2")
    await until { window.tabs?.selectedTab?.title == "Lists" }
    #expect(window.place.tab == .lists)
    try keys.press("3")
    await until { window.tabs?.selectedTab?.title == "Gifts" }
    #expect(window.place.tab == .gifts)

    // The tab shows at its place: the key keeps its pushed page, where a tap on the selected tab pops it.
    window.place.open(.people)
    await until { window.tabs?.selectedTab?.title == "Home" && window.pagesThatShow == 1 }
    try keys.press("1")
    try keys.press("2")
    try keys.press("1")
    await until { window.tabs?.selectedTab?.title == "Home" }
    #expect(window.place[pagesOn: .home] == [.people])
    #expect(window.pagesThatShow == 1)

    // Command-N: the Add screen, with its field ready.
    try keys.press("n")
    await until { window.tabs?.selectedTab is UISearchTab && window.ownSearchField != nil }
    #expect(window.place.tab == .add)

    // The field keeps its text when the window leaves the Add screen. Command-N readies it again, with the text.
    let field = try #require(window.ownSearchField)
    field.insertText("Socks")
    try keys.press("2")
    await until { window.tabs?.selectedTab?.title == "Lists" && window.ownSearchField == nil }
    try keys.press("n")
    await until { window.tabs?.selectedTab is UISearchTab && window.ownSearchField != nil }
    #expect(window.ownSearchField?.text == "Socks")

    // Command-comma: Settings, as a sheet. Escape closes it.
    try keys.press(",")
    await until { window.navigationTitles.contains("Settings") }
    // Settings takes the keyboard from the Add screen's field, which had it: Escape is Settings' own.
    await until { keys.has(UIKeyCommand.inputEscape, modifiers: []) }
    try keys.press(UIKeyCommand.inputEscape, modifiers: [])
    await until { window.presented == nil }
  }

  @Test("Command-R starts one sync, as pull to refresh does")
  func syncNow() async throws {
    let instance = try await StandInInstance.start()
    let device = try signedInDevice(on: instance)
    let session = try #require(device.session)
    let window = try FrameWindow(session: session)
    await until { window.tabs?.selectedTab?.title == "Home" && !session.isSyncing }
    let keys = Keys(window: window.window)

    let before = instance.pullCount
    try keys.press("r")
    await until { instance.pullCount == before + 1 && !session.isSyncing }

    // One sync more, asked for here, is the next one: the key asked for no other.
    await session.syncNow()
    await until { !session.isSyncing }
    #expect(instance.pullCount == before + 2)
  }

  @Test("No shortcut does anything while a sheet covers the tabs: Settings, here")
  func coveredBySheet() async throws {
    let instance = try await StandInInstance.start()
    let device = try signedInDevice(on: instance)
    let session = try #require(device.session)
    let window = try FrameWindow(session: session, device: device)
    await until { window.tabs?.selectedTab?.title == "Home" && !session.isSyncing }
    let keys = Keys(window: window.window)

    try keys.press(",")
    await until { window.presented != nil }
    let settings = try #require(window.presented)
    let before = instance.pullCount

    // iOS finds the frame's key commands from the sheet: each key reaches the frame's command, and does nothing.
    #expect(keys.frameCommands.sorted() == Self.frameKeys.sorted())
    for key in Self.frameKeys { try keys.press(key) }
    // The sheet's own key, Escape, still works, and every action above would have shown by the time it ends.
    try keys.press(UIKeyCommand.inputEscape, modifiers: [])
    await until { window.presented == nil }
    #expect(window.place.tab == .home)
    #expect(window.place[pagesOn: .home].isEmpty)
    #expect(instance.pullCount == before)
    #expect(window.presented == nil && settings.presentingViewController == nil)
  }

  @Test("No shortcut does anything while a sheet covers the tabs and a field behind it has the keyboard")
  func coveredWithAFieldBehind() async throws {
    let device = try emptyDevice()
    let session = try #require(device.session)
    let window = try FrameWindow(session: session, device: device)
    await until { window.tabs?.selectedTab?.title == "Home" }
    let keys = Keys(window: window.window)
    try keys.press("n")
    await until { window.tabs?.selectedTab is UISearchTab && window.ownSearchField != nil }

    // A sheet over the frame, which leaves the keyboard with the Add screen's field, as one that a page opens can.
    let sheet = UIViewController()
    window.window.rootViewController?.present(sheet, animated: false)
    await until { window.presented === sheet }
    #expect(window.ownSearchField != nil)

    // Each key reaches the frame from the field, and does nothing behind the sheet.
    for key in Self.frameKeys { try keys.press(key) }
    #expect(window.place.tab == .add)
    #expect(window.presented === sheet)
    sheet.dismiss(animated: false)
    await until { window.presented == nil }
  }

  @Test("In a wide window, the shortcuts work from the Add screen's field, as in a narrow one")
  func wideWindow() async throws {
    let device = try emptyDevice()
    let session = try #require(device.session)
    let window = try FrameWindow(session: session, device: device, sizeClass: .regular)
    defer { window.close() }
    await until { window.tabs?.selectedTab?.title == "Home" }
    let keys = Keys(window: window.window)
    // Command-N: the Add screen. Where the system shows the field as a button, a tap on it gives the field the
    // keyboard.
    try keys.press("n")
    await until {
      window.tabs?.selectedTab is UISearchTab && !RootWindow.views(UISearchTextField.self, in: window.window).isEmpty
    }
    _ = RootWindow.views(UISearchTextField.self, in: window.window).first?.becomeFirstResponder()
    await until { window.ownSearchField != nil }

    // The field's search covers nothing: the keys reach the frame.
    #expect(window.presented == nil)
    try keys.press("2")
    await until { window.tabs?.selectedTab?.title == "Lists" }
    #expect(window.place.tab == .lists)
  }

  @Test(
    "A sheet takes the keyboard as it opens, and never from its own field when its views come into the window again")
  func sheetKeepsItsFieldsKeyboard() async throws {
    let (instance, session) = try await WindowClosingTests.signedIn()
    defer { withExtendedLifetime(instance) {} }
    let window = try FrameWindow(session: session)
    defer { window.close() }
    let keys = Keys(window: window.window)

    // New list, from the Lists tab's toolbar. The sheet takes the keyboard as it opens.
    window.place.select(.lists)
    await until("the Lists tab with New list") {
      window.tabs?.selectedTab?.title == "Lists" && window.barItem("New list") != nil
    }
    try window.press(#require(window.barItem("New list")))
    await until("the sheet's keyboard taker to have the keyboard") { window.keyboardTaker?.isFirstResponder == true }
    let taker = try #require(window.keyboardTaker)
    // With no typed changes, Escape closes the sheet by itself.
    #expect(window.sheetClosesOnEscape)

    // A name typed in the sheet's field: the field has the keyboard.
    let field = try #require(window.textInput(holding: "", inSheet: true))
    field.type("Holi")
    #expect(field.isFirstResponder)

    // SwiftUI hosts the sheet's views again, as when the size class changes: the field keeps the keyboard, mid-word.
    taker.comeIntoTheWindowAgain()
    // The taker asks for a turn when it comes into the window. A turn asked for after it runs after it.
    await Task { @MainActor in }.value
    #expect(field.isFirstResponder)
    #expect(!taker.isFirstResponder)
    field.type("days")
    #expect(field.currentText == "Holidays")

    // Escape from the field, on the form with typed changes, asks first, and the sheet stays. While a sheet holds no
    // typed changes, SwiftUI gives its presentation an Escape of its own, which closes it. It takes that away in an
    // update after the one that holds the changes, and a person's next key comes after it. A test presses keys with no
    // update between them, so it waits for that update first.
    let sheet = try #require(window.presented)
    await until("the sheet to have no Escape of its own") { !window.sheetClosesOnEscape }
    try keys.press(UIKeyCommand.inputEscape, modifiers: [])
    await until("the sheet's question") {
      (sheet.presentedViewController as? UIAlertController)?.title == "Discard your changes?"
    }
    #expect(window.presented === sheet)
    #expect(window.forms.closingQuestion?.title == "Discard your changes?")

    // A test can't tap Keep editing or Discard. The window takes the sheet and its question away, as a test can.
    window.window.rootViewController?.dismiss(animated: false)
    await until("the sheet and its question to go") { window.presented == nil }
  }

  @Test("No shortcut does anything on the signed-out screen, a version block, or the profile gate")
  func inFrontOfTheTabs() async throws {
    // Signed out.
    let signedOut = Device(
      Device.Setup(
        userAgent: UserAgent(version: "1.0", isPad: false), keychain: NoSession(), marker: WrittenMarker(),
        storage: .memory))
    #expect(signedOut.session == nil)
    var window = try RootWindow(device: signedOut)
    // The signed-out screen has the system's paste button.
    await until { window.has(UIPasteControl.self) }
    #expect(Keys(window: window.window).frameCommands.isEmpty)

    // A version block: the instance is older than the app's minimum.
    let old = try await StandInInstance.start()
    old.version = "2.0.0"
    old.isRefusing = true
    let blocked = try signedInDevice(on: old)
    let blockedSession = try #require(blocked.session)
    window = try RootWindow(device: blocked)
    // The sync's refused versions make the session check the instance's version.
    await blockedSession.syncNow()
    await until { blockedSession.versionBlock != nil && !window.hasTabs && window.hasContent }
    #expect(Keys(window: window.window).frameCommands.isEmpty)

    // The profile gate: the user's profile is not confirmed.
    let gate = try await StandInInstance.start()
    gate.user = Self.unconfirmedUser
    let gated = try signedInDevice(on: gate)
    let gatedSession = try #require(gated.session)
    window = try RootWindow(device: gated)
    await gatedSession.syncNow()
    // The profile gate is a form in a navigation stack, with no tabs around it.
    await until { gatedSession.needsProfileGate && !window.hasTabs && window.has(UINavigationBar.self) }
    #expect(Keys(window: window.window).frameCommands.isEmpty)

    // Behind the tabs, the same window root has every one of them.
    let open = try await StandInInstance.start()
    let signedIn = try signedInDevice(on: open)
    window = try RootWindow(device: signedIn)
    await until { window.hasTabs }
    let keys = Keys(window: window.window)
    #expect(keys.frameCommands.sorted() == Self.frameKeys.sorted())

    // Each shows in the system's list of shortcuts with its action's name.
    let names = ["n": "Add item", "1": "Home", "2": "Lists", "3": "Gifts", "r": "Sync now", ",": "Settings"]
    for (key, name) in names { #expect(keys.name(of: key) == name, "Command-\(key)") }
  }

  /// The user with the ID 7, whose profile is not confirmed yet, as `GET /users/{id}` gives them to themselves.
  static let unconfirmedUser = #"""
    {"id":"7","name":"Sam","birthday":{"month":5,"day":4},"is_admin":false,"parents":[],"children":[],\#
    "timezone":"UTC","profile_confirmed_at":null,"deactivated_at":null,"created_at":"2026-01-01T00:00:00Z",\#
    "can_edit":true,"can_edit_parents":false,"can_make_login_link":false,"can_manage_sessions":true,\#
    "can_deactivate":false,"can_reactivate":false,"can_confirm_profile":true,"can_add_occasion":true,\#
    "can_create_list":true}
    """#

  /// A device with an empty copy, signed in to an address where nothing answers.
  private func emptyDevice() throws -> Device {
    try signedInDevice(at: "http://127.0.0.1:9")
  }
}

/// The keys of a window, as a hardware keyboard presses them.
@MainActor
struct Keys {
  let window: UIWindow

  struct NoCommand: Error, CustomStringConvertible {
    let input: String
    var description: String { "No responder in the window has a key command for \(input)." }
  }

  /// Presses the key with the modifiers: performs the first key command for them that the responders have, from what
  /// has the keyboard, or from the top of what the window presents. Throws when none has one.
  func press(_ input: String, modifiers: UIKeyModifierFlags = .command) throws {
    guard let (command, target) = performer(of: input, modifiers: modifiers), let action = command.action else {
      throw NoCommand(input: input)
    }
    UIApplication.shared.sendAction(action, to: target, from: command, for: nil)
  }

  /// Whether a press of the key with the modifiers does something: a responder has an enabled key command for them,
  /// and a responder performs its action.
  func has(_ input: String, modifiers: UIKeyModifierFlags = .command) -> Bool {
    performer(of: input, modifiers: modifiers) != nil
  }

  /// The first enabled key command for the key that the responders have, and its target: the responder that performs
  /// its action, as iOS finds it from the first responder.
  private func performer(of input: String, modifiers: UIKeyModifierFlags) -> (UIKeyCommand, Any)? {
    let responders = responders
    for responder in responders {
      for command in responder.keyCommands ?? []
      where command.input == input && command.modifierFlags == modifiers && !command.attributes.contains(.disabled) {
        if let action = command.action, let target = responders.first?.target(forAction: action, withSender: command) {
          return (command, target)
        }
      }
    }
    return nil
  }

  /// The name that the system's list of shortcuts shows for the key with Command.
  func name(of input: String) -> String? {
    responders.flatMap { $0.keyCommands ?? [] }
      .first { $0.input == input && $0.modifierFlags == .command }
      .map { $0.discoverabilityTitle ?? $0.title }
  }

  /// The keys of the frame's shortcuts that the responders have a key command for, with Command.
  var frameCommands: [String] {
    let inputs = responders.flatMap { $0.keyCommands ?? [] }
      .filter { $0.modifierFlags == .command }
      .compactMap(\.input)
    return Array(Set(inputs).intersection(KeyboardShortcutsTests.frameKeys))
  }

  /// The responders that a key press asks, in order: from what has the keyboard, anywhere in the window, or else
  /// from the view at the top of what the window presents, to the application.
  private var responders: [UIResponder] {
    var top = window.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    var first: UIResponder? = Self.firstResponder(in: window) ?? top.flatMap { Self.deepest($0.view) }
    var chain: [UIResponder] = []
    while let responder = first {
      chain.append(responder)
      first = responder.next
    }
    return chain
  }

  private static func firstResponder(in view: UIView) -> UIView? {
    if view.isFirstResponder { return view }
    return view.subviews.lazy.compactMap { firstResponder(in: $0) }.first
  }

  private static func deepest(_ view: UIView) -> UIView {
    view.subviews.first.map(deepest) ?? view
  }
}

extension FrameWindow {
  /// The sheet that the window presents, if any.
  var presented: UIViewController? {
    window.rootViewController?.presentedViewController
  }

  /// The titles of the navigation bars that show in the window's sheet.
  var navigationTitles: [String] {
    guard let presented else { return [] }
    return RootWindow.views(UINavigationBar.self, in: presented.view).compactMap { $0.topItem?.title }
  }
}

extension FrameWindow {
  /// The view with no size that takes the keyboard for the window's sheet (`View.takesTheKeyboard()`).
  var keyboardTaker: UIView? {
    guard let presented else { return nil }
    return RootWindow.views(UIView.self, in: presented.view).first { "\(type(of: $0))" == "TakerView" }
  }
}

extension FrameWindow {
  /// Whether the window's sheet closes by itself on Escape: SwiftUI's presentation has a key command for Escape that
  /// it performs. It has one while the sheet holds no typed changes.
  var sheetClosesOnEscape: Bool {
    guard let presented else { return false }
    return (presented.keyCommands ?? []).contains { command in
      guard command.input == UIKeyCommand.inputEscape, let action = command.action else { return false }
      return presented.canPerformAction(action, withSender: command)
    }
  }
}

extension UIView {
  /// Takes the view out of the window and puts it back in the same place, as SwiftUI does when it hosts the view
  /// again.
  func comeIntoTheWindowAgain() {
    guard let parent = superview, let index = parent.subviews.firstIndex(of: self) else { return }
    removeFromSuperview()
    parent.insertSubview(self, at: index)
  }
}

/// A window of the app that shows the window root for a device, as each window of the app does.
@MainActor
final class RootWindow {
  let window: UIWindow

  init(device: Device) throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    window = UIWindow(windowScene: scene)
    let root = UIHostingController(rootView: WindowRoot().environment(device))
    root.traitOverrides.horizontalSizeClass = .compact
    window.rootViewController = root
    window.makeKeyAndVisible()
  }

  deinit {
    let window = window
    Task { @MainActor in window.isHidden = true }
  }

  /// Whether the window shows the tabs: the tab frame.
  var hasTabs: Bool {
    window.rootViewController.map(Self.hasTabs(under:)) ?? false
  }

  /// Whether the window shows a view of the kind.
  func has<View: UIView>(_ type: View.Type) -> Bool {
    !Self.views(type, in: window).isEmpty
  }

  /// Whether the window root has drawn anything.
  var hasContent: Bool {
    window.rootViewController?.view.subviews.isEmpty == false
  }

  private static func hasTabs(under controller: UIViewController) -> Bool {
    controller is UITabBarController || controller.children.contains(where: hasTabs(under:))
  }

  static func views<View: UIView>(_ type: View.Type, in view: UIView) -> [View] {
    var found: [View] = []
    if let view = view as? View { found.append(view) }
    for subview in view.subviews { found += views(type, in: subview) }
    return found
  }
}

/// A session keychain with no session in it, so a device starts signed out.
struct NoSession: SessionKeychain {
  func read() throws(SessionKeychainError) -> Session? { nil }
  func save(_ session: Session) throws(SessionKeychainError) {}
  func delete() throws(SessionKeychainError) {}
}
