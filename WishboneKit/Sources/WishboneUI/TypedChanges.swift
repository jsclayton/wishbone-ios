import SwiftUI

/// The forms of one window that hold typed changes that are not saved: the add form, Edit item, Edit list and New
/// list. While any of them does, the window asks before it closes, and every other window closes at once. See
/// "Closing a window" in `docs/spec.md`, and "Forms and pickers" in `docs/screens/README.md`.
///
/// Each window has its own, in its environment. The app gives it to every window, and turns its question into the
/// window scene's own confirmation (`WindowClosing.swift`, in the app target). A view with none, as in the share
/// extension, asks nothing of its window.
///
/// A form tells it with `holdsTypedChanges(_:as:)`, the one way that a form says it has typed changes. A form that
/// goes away, after Add, Save, Cancel or Discard, holds nothing from then on.
@Observable
public final class UnsavedForms {
  /// What each form that holds typed changes is, by the form's mark.
  private var holding: [UUID: FormKind] = [:]

  public init() {}

  /// The question that the window asks before it closes, or nil when it closes at once.
  public var closingQuestion: ClosingQuestion? {
    guard !holding.isEmpty else { return nil }
    return ClosingQuestion(kinds: Set(holding.values))
  }

  /// Says that the form with the mark holds typed changes of the kind, or, for nil, none.
  fileprivate func set(_ mark: UUID, holding kind: FormKind?) {
    // An equal value is not set again, so the window's confirmation is not made again at each keystroke.
    guard holding[mark] != kind else { return }
    holding[mark] = kind
  }
}

/// What a form with typed changes is, for the words of the window's question.
public enum FormKind: Hashable, Sendable {
  /// The add form, wherever it opens: the Add screen, a list's sheet, a drop, or Add again.
  case newItem

  /// Edit item, Edit list, or New list.
  case changes

  /// The New user form.
  case newUser
}

/// The question that a window asks before it closes while a form holds typed changes, with its two buttons: Discard,
/// which closes the window and keeps nothing, and Keep editing, which keeps the window open. They are the words of the
/// forms' own questions.
///
/// **Provisional.** Plain default: the system's confirmation.
public struct ClosingQuestion: Equatable, Sendable {
  /// "Discard this item?" when only add forms hold changes, "Discard this user?" when only New user does, and
  /// "Discard your changes?" otherwise.
  public let title: String

  /// The button that closes the window.
  public let discard: String

  /// The button that keeps the window open.
  public let keepEditing: String

  init(kinds: Set<FormKind>) {
    title =
      switch kinds {
      case [.newItem]: String(localized: "Discard this item?", bundle: #bundle)
      case [.newUser]: String(localized: "Discard this user?", bundle: #bundle)
      default: String(localized: "Discard your changes?", bundle: #bundle)
      }
    discard = String(localized: "Discard", bundle: #bundle)
    keepEditing = String(localized: "Keep editing", bundle: #bundle)
  }
}

extension View {
  /// The one way that a form says it holds typed changes that are not saved. While it does, a swipe down doesn't
  /// close its sheet, and its window asks before it closes. The form's own Back or Cancel asks first too.
  func holdsTypedChanges(_ holds: Bool, as kind: FormKind) -> some View {
    modifier(TypedChangesMark(holds: holds, kind: kind))
  }
}

/// Tells the window's forms whether this form holds typed changes, for as long as the form is there.
private struct TypedChangesMark: ViewModifier {
  let holds: Bool
  let kind: FormKind

  @Environment(UnsavedForms.self) private var forms: UnsavedForms?

  /// The form's place in the window's forms. It goes with the form's own state, so a form that a tab hides still
  /// holds its changes, and a form that goes away holds none.
  @State private var mark: FormMark?

  func body(content: Content) -> some View {
    content
      .interactiveDismissDisabled(holds)
      .onChange(of: holds, initial: true) { _, holds in
        guard let forms else { return }
        let mark = mark ?? FormMark(forms: forms)
        self.mark = mark
        mark.say(holds ? kind : nil)
      }
  }
}

/// One form's place in its window's forms. When the form goes away, so does this, and the form holds nothing.
private final class FormMark {
  private let id = UUID()
  private weak var forms: UnsavedForms?

  init(forms: UnsavedForms) {
    self.forms = forms
  }

  func say(_ kind: FormKind?) {
    forms?.set(id, holding: kind)
  }

  isolated deinit {
    forms?.set(id, holding: nil)
  }
}
