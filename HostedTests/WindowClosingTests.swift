import SwiftUI
import Testing
import UIKit
import WishboneAPI
import WishboneSession
import WishboneUI

/// A window asks before it closes only while it holds an add or edit form with typed changes that are not saved. See
/// "Closing a window" in `docs/spec.md`, "Forms and pickers" in `docs/screens/README.md`, and Windows in
/// `docs/screens/add-form.md`.
///
/// A test opens each form through its own button or search in the window's tab frame, and types as the keyboard does.
/// It reads the window's forms (`UnsavedForms`), whose question the app gives the window scene as its confirmation
/// (`WindowClosing.swift`). That the system shows the confirmation when a window closes is checked by hand: the gate's
/// simulator is an iPhone, whose one window doesn't close.
///
/// Edit list opens from a toolbar menu, whose items SwiftUI gives only when the system shows the menu, which a test
/// can't do. A journey (`EditListJourney`) opens it from the menu, and holds that a typed Edit list keeps its sheet
/// from a swipe down: the same mark makes its window ask. A fitness scan (`TypedChangesTests`) holds it, and every
/// later form, to the one way that a form says it has typed changes.
@Suite("Closing a window", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct WindowClosingTests {
  @Test("A window with a changed add form asks. A window with an unchanged form, or with none, closes at once")
  func addFormAsks() async throws {
    let (instance, session) = try await Self.signedIn()
    defer { withExtendedLifetime(instance) {} }
    let window = try FrameWindow(session: session)
    defer { window.close() }
    await until { window.tabs?.selectedTab?.title == "Home" }

    // A window with no form closes at once.
    #expect(window.forms.closingQuestion == nil)

    // A search opens the add form, filled in with what the search found. Nothing is typed yet: it closes at once.
    try await window.searchOnAddScreen("Socks")
    let title = try #require(window.textInput(holding: "Socks"))
    #expect(window.forms.closingQuestion == nil)

    // A typed title: the window asks, with the add form's own question.
    title.type(" with stripes")
    await until { window.forms.closingQuestion != nil }
    #expect(window.forms.closingQuestion?.title == "Discard this item?")
    #expect(window.forms.closingQuestion?.discard == "Discard")
    #expect(window.forms.closingQuestion?.keepEditing == "Keep editing")

    // On another tab, the window still holds the form and its changes: it still asks. This step holds only that a
    // change of tab doesn't take the question away. It can't tell a mark that lives with the form's own state, as
    // `holdsTypedChanges` keeps it, from one cleared when the form's screen goes (`onDisappear`): both pass it.
    window.place.select(.lists)
    await until { window.tabs?.selectedTab?.title == "Lists" }
    #expect(window.forms.closingQuestion?.title == "Discard this item?")

    // The text as it opened again: nothing is changed, and it closes at once.
    window.place.select(.add)
    await until { window.tabs?.selectedTab is UISearchTab }
    let changed = try #require(window.textInput(holding: "Socks with stripes"))
    changed.type(nil, replacingAll: "Socks")
    await until { window.forms.closingQuestion == nil }

    // Back leaves the form, which then holds nothing.
    changed.type("!")
    await until { window.forms.closingQuestion != nil }
    window.goBack()
    await until { window.pagesThatShow == 0 && window.forms.closingQuestion == nil }
  }

  @Test("Edit item and New list each make their window ask")
  func editFormsAsk() async throws {
    let (instance, session) = try await Self.signedIn()
    defer { withExtendedLifetime(instance) {} }
    // The instance is away, so the list and the item that the test makes wait in the journal, and show at once.
    instance.isAway = true
    var newList = session.newListDraft()
    newList.name = "Birthday"
    let listID = try #require(await session.createList(newList))
    var screen = AddScreenState(text: "Socks")
    let filled = screen.fillItInMyself()
    var draft = try #require(filled).fixed(to: listID)
    guard case .added(let item) = await session.add(&draft) else {
      Issue.record("The item wasn't added.")
      return
    }

    let window = try FrameWindow(session: session)
    defer { window.close() }
    await until { window.tabs?.selectedTab?.title == "Home" }

    // New list, from the Lists tab's toolbar.
    window.place.select(.lists)
    await until { window.tabs?.selectedTab?.title == "Lists" && window.barItem("New list") != nil }
    try window.press(#require(window.barItem("New list")))
    await until { window.navigationTitles.contains("New list") && window.textInput(holding: "", inSheet: true) != nil }
    #expect(window.forms.closingQuestion == nil)
    try #require(window.textInput(holding: "", inSheet: true)).type("Holidays")
    await until { window.forms.closingQuestion?.title == "Discard your changes?" }
    try await window.closeSheet()

    // Edit item, from the item's page.
    window.place.open(.item(id: item.id))
    await until { window.pagesThatShow == 1 && window.barItem("Edit") != nil }
    try window.press(#require(window.barItem("Edit")))
    await until {
      window.navigationTitles.contains("Edit item") && window.textInput(holding: "Socks", inSheet: true) != nil
    }
    #expect(window.forms.closingQuestion == nil)
    try #require(window.textInput(holding: "Socks", inSheet: true)).type(" with stripes")
    await until { window.forms.closingQuestion?.title == "Discard your changes?" }
    try await window.closeSheet()
  }

  @Test("A changed add form and a changed New list at once ask the edit forms' question")
  func bothKindsAsk() async throws {
    let (instance, session) = try await Self.signedIn()
    defer { withExtendedLifetime(instance) {} }
    let window = try FrameWindow(session: session)
    defer { window.close() }
    await until { window.tabs?.selectedTab?.title == "Home" }

    // A typed add form on the Add tab: the add form's own question.
    try await window.searchOnAddScreen("Socks")
    try #require(window.textInput(holding: "Socks")).type(" with stripes")
    await until { window.forms.closingQuestion != nil }
    #expect(window.forms.closingQuestion?.title == "Discard this item?")

    // A typed New list on the Lists tab, while the add form keeps its changes: both kinds hold changes, and the window
    // asks "Discard your changes?".
    window.place.select(.lists)
    await until { window.tabs?.selectedTab?.title == "Lists" && window.barItem("New list") != nil }
    try window.press(#require(window.barItem("New list")))
    await until { window.navigationTitles.contains("New list") && window.textInput(holding: "", inSheet: true) != nil }
    #expect(window.forms.closingQuestion?.title == "Discard this item?")
    try #require(window.textInput(holding: "", inSheet: true)).type("Holidays")
    await until { window.forms.closingQuestion?.title == "Discard your changes?" }
    #expect(window.forms.closingQuestion?.title == "Discard your changes?")
    #expect(window.forms.closingQuestion?.discard == "Discard")
    #expect(window.forms.closingQuestion?.keepEditing == "Keep editing")

    // Without New list, only the add form holds changes: the add form's question again.
    try #require(window.presented).dismiss(animated: false)
    await until { window.presented == nil && window.forms.closingQuestion?.title == "Discard this item?" }
    #expect(window.forms.closingQuestion?.title == "Discard this item?")
  }

  @Test("After Discard, the typed text is gone, and is not restored")
  func discardedIsNotRestored() async throws {
    let (instance, session) = try await Self.signedIn()
    defer { withExtendedLifetime(instance) {} }
    var window: FrameWindow? = try FrameWindow(session: session)
    try await #require(window).searchOnAddScreen("Socks")
    try #require(window?.textInput(holding: "Socks")).type(" with stripes")
    let forms = try #require(window?.forms)
    await until { forms.closingQuestion != nil }

    // Discard closes the window: what it saved for its scene is all that a window restores.
    let saved = try #require(window?.place).saved(for: session.session)
    window?.close()
    window = nil
    await until { forms.closingQuestion == nil }

    // A window restored from what it saved shows the Add screen with no form, and nothing that was typed.
    let restored = try FrameWindow(session: session)
    defer { restored.close() }
    restored.place = WindowPlace(restoring: saved, for: session.session) { _ in true }
    await until { restored.tabs?.selectedTab is UISearchTab }
    #expect(restored.place.tab == .add)
    #expect(restored.place[pagesOn: .add].isEmpty)
    #expect(restored.pagesThatShow == 0)
    #expect(restored.textInput(holding: "Socks with stripes") == nil)
    #expect(restored.ownSearchField?.text?.isEmpty ?? true)
    #expect(restored.forms.closingQuestion == nil)

    // Nothing was added.
    #expect(session.lists.allSatisfy { session.items(onList: $0.id).isEmpty })
  }

  /// A device signed in to a stand-in instance that holds the user, after its first sync.
  static func signedIn() async throws -> (StandInInstance, SessionModel) {
    let instance = try await StandInInstance.start()
    instance.user = Self.user
    let device = try signedInDevice(on: instance)
    let session = try #require(device.session)
    await session.syncNow()
    await until("the first sync to end with the user") { session.user != nil && !session.isSyncing }
    return (instance, session)
  }

  /// The user with the ID 7, whose profile is confirmed, as `GET /users/{id}` gives them to themselves.
  static let user = #"""
    {"id":"7","name":"Sam","birthday":{"month":5,"day":4},"is_admin":false,"parents":[],"children":[],\#
    "timezone":"UTC","profile_confirmed_at":"2026-01-01T00:00:00Z","deactivated_at":null,\#
    "created_at":"2026-01-01T00:00:00Z","can_edit":true,"can_edit_parents":false,"can_make_login_link":false,\#
    "can_manage_sessions":true,"can_deactivate":false,"can_reactivate":false,"can_confirm_profile":false,\#
    "can_add_occasion":true,"can_create_list":true}
    """#
}

extension FrameWindow {
  /// Searches the words on the Add screen, as a person types them in its field and presses Return, and waits for the
  /// add form that the search pushes.
  func searchOnAddScreen(_ words: String) async throws {
    place.select(.add)
    await until { tabs?.selectedTab is UISearchTab && ownSearchField != nil }
    let field = try #require(ownSearchField)
    field.insertText(words)
    field.insertText("\n")
    await until { pagesThatShow == 1 && textInput(holding: words) != nil }
  }

  /// The system search field that has the keyboard in this window. Another test's window can still have one.
  var ownSearchField: UISearchTextField? {
    RootWindow.views(UISearchTextField.self, in: window).first(where: \.isFirstResponder)
  }

  /// The field or text view whose text is the text, on the selected tab's screen or in the window's sheet. An empty
  /// text finds the first empty one.
  func textInput(holding text: String, inSheet: Bool = false) -> (any TextEntry)? {
    let root: UIView? = inSheet ? presented?.view : tabs?.selectedViewController?.view
    guard let root else { return nil }
    return RootWindow.views(UIView.self, in: root).lazy
      .compactMap { $0 as? any TextEntry }
      .first { !($0 is UISearchTextField) && $0.currentText == text }
  }

  /// The navigation bar's button with the title, in the window's sheet or on the selected tab's screen.
  func barItem(_ title: String) -> UIBarButtonItem? {
    barItems.first { $0.title == title || $0.accessibilityLabel == title }
  }

  /// Presses the button, as a tap does.
  func press(_ item: UIBarButtonItem) throws {
    if let action = item.primaryAction {
      action.performWithSender(item, target: nil)
    } else {
      let action = try #require(item.action)
      UIApplication.shared.sendAction(action, to: item.target, from: item, for: nil)
    }
  }

  /// Closes the window as the system does once the person discarded: the window and everything in it go.
  func close() {
    window.isHidden = true
    window.rootViewController = nil
  }

  /// Closes the window's sheet with no question, as a test can, and waits until it is gone.
  func closeSheet() async throws {
    try #require(presented).dismiss(animated: false)
    await until { presented == nil && forms.closingQuestion == nil }
  }

  private var barItems: [UIBarButtonItem] {
    let root = presented?.view ?? tabs?.selectedViewController?.view
    guard let root else { return [] }
    // Only the screen on top: each bar keeps the items of the screens under it.
    return RootWindow.views(UINavigationBar.self, in: root).compactMap(\.topItem).flatMap(Self.barItems(of:))
  }

  private static func barItems(of item: UINavigationItem) -> [UIBarButtonItem] {
    var found: [UIBarButtonItem] = []
    found += item.leftBarButtonItems ?? []
    found += item.rightBarButtonItems ?? []
    for group in item.leadingItemGroups + item.trailingItemGroups { found += group.barButtonItems }
    return found
  }
}

/// A field or a text view, which a person types in.
@MainActor
protocol TextEntry: UIView, UITextInput {
  var currentText: String { get }
}

extension TextEntry {
  /// Types the text at the end, as the keyboard does, or first replaces all of the text.
  func type(_ text: String?, replacingAll replacement: String? = nil) {
    _ = becomeFirstResponder()
    if let replacement {
      selectedTextRange = textRange(from: beginningOfDocument, to: endOfDocument)
      insertText(replacement)
    }
    if let text {
      selectedTextRange = textRange(from: endOfDocument, to: endOfDocument)
      insertText(text)
    }
  }
}

extension UITextField: TextEntry {
  var currentText: String { text ?? "" }
}

extension UITextView: TextEntry {
  var currentText: String { text ?? "" }
}
