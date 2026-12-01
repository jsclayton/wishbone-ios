import SwiftUI
import WishboneAPI
import WishboneSession

/// The sheet with a group's name: New group, from the People page's add menu, and Rename, from a group's page. Save
/// waits for the server. After New group's Save, the sheet closes, and the new group's page is pushed. With no
/// connection, the sheet says "Can't reach {address}", and stays open as typed. See New group in
/// `docs/screens/people.md`, and Rename in `docs/screens/group.md`.
///
/// **Provisional.** Plain default: a system form in a sheet, with Cancel and Save in the toolbar, as New list is. A
/// swipe down doesn't close the sheet while it has typed changes: Cancel asks first, and so does the window before it
/// closes.
struct GroupNameSheet: View {
  /// New group, or Rename of the group.
  enum Purpose {
    case new
    case rename(GroupRow)
  }

  let session: SessionModel
  let purpose: Purpose

  /// What Save calls with the group's ID, after the sheet closes: New group's pushes the group's page.
  let saved: (String) -> Void

  /// What the sheet holds, with New group's key, so a second Save after a lost answer makes one group.
  @State private var draft: NewGroupDraft

  /// The words of the last Save that didn't work. Nil when there are none to show.
  @State private var message: String?
  @State private var isSaving = false
  @State private var isConfirmingDiscard = false

  @Environment(\.dismiss) private var dismiss

  init(session: SessionModel, purpose: Purpose, saved: @escaping (String) -> Void = { _ in }) {
    self.session = session
    self.purpose = purpose
    self.saved = saved
    var draft = NewGroupDraft()
    if case .rename(let group) = purpose { draft.name = group.name }
    _draft = State(initialValue: draft)
  }

  /// The name that the sheet opened with: empty for New group, the group's name for Rename.
  private var opened: String {
    if case .rename(let group) = purpose { return group.name }
    return ""
  }

  private var hasTypedChanges: Bool {
    draft.name != opened
  }

  private var hasName: Bool {
    !draft.trimmedName.isEmpty
  }

  var body: some View {
    NavigationStack {
      Form {
        if let message {
          Section {
            Text(message)
          }
        }
        Section {
          TextField(text: limited($draft.name), prompt: Text("Name", bundle: #bundle)) {
            Text("Name", bundle: #bundle)
          }
          .submitLabel(.done)
          .onSubmit { Task { await save() } }
        } header: {
          Text("Name", bundle: #bundle)
        } footer: {
          // An empty name is said in words, as well as by Save being off.
          if !hasName {
            Text("Give the group a name.", bundle: #bundle)
          }
        }
      }
      .disabled(isSaving)
      .navigationTitle(title)
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .holdsTypedChanges(hasTypedChanges, as: .changes)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            if hasTypedChanges { isConfirmingDiscard = true } else { dismiss() }
          } label: {
            Text("Cancel", bundle: #bundle)
          }
          // Escape cancels the sheet, and asks first when the form has typed changes.
          .keyboardShortcut(.cancelAction)
          .disabled(isSaving)
          .confirmationDialog(
            Text("Discard your changes?", bundle: #bundle), isPresented: $isConfirmingDiscard,
            titleVisibility: .visible
          ) {
            Button(role: .destructive) {
              dismiss()
            } label: {
              Text("Discard", bundle: #bundle)
            }
            Button(role: .cancel) {
            } label: {
              Text("Keep editing", bundle: #bundle)
            }
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await save() }
          } label: {
            if isSaving {
              ProgressView()
            } else {
              Text("Save", bundle: #bundle)
            }
          }
          .keyboardShortcut(.defaultAction)
          .disabled(isSaving || !hasName)
          .accessibilityLabel(Text("Save", bundle: #bundle))
        }
      }
    }
  }

  private var title: Text {
    switch purpose {
    case .new: Text("New group", bundle: #bundle)
    case .rename: Text("Rename group", bundle: #bundle)
    }
  }

  /// Save: makes or renames the group, and waits for the server. After it, the sheet closes. Anything else keeps the
  /// sheet open as typed, and says why.
  private func save() async {
    guard !isSaving, hasName else { return }
    isSaving = true
    message = nil
    switch purpose {
    case .new:
      // The draft keeps the create's key, for a second Save after a lost answer.
      var sent = draft
      let ended = await session.createGroup(&sent)
      draft = sent
      isSaving = false
      switch ended {
      case .made(let id):
        dismiss()
        saved(id)
      case .invalid:
        break
      case .unreachable:
        message = CantReach.words(for: session.session.instance)
      case .refused(let refusal):
        message = ErrorWords.words(for: refusal) ?? ErrorWords.fault
      case .failed:
        message = ErrorWords.fault
      }
    case .rename(let group):
      let ended = await session.renameGroup(group.id, to: draft.name)
      isSaving = false
      if ended == .done {
        dismiss()
        saved(group.id)
      } else {
        message = GroupPageScreen.words(for: ended, session: session)
      }
    }
  }

  /// The name, cut to the server's limit as it is typed.
  private func limited(_ text: Binding<String>) -> Binding<String> {
    Binding {
      text.wrappedValue
    } set: {
      text.wrappedValue = String($0.prefix(SessionModel.groupNameLimit))
    }
  }
}
