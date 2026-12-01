import SwiftUI
import WishboneAPI
import WishboneSession

/// The New user form: the admin adds a person to the instance. Name, Last name, Birthday with an optional year,
/// Parents and Groups. Parents and Groups each push a picker inside the sheet. Save waits for the server: after it,
/// the sheet closes, and the new user's page is pushed. See `docs/screens/new-user.md`, and "New user" in
/// `docs/spec.md`.
///
/// The form sends no time zone: the user's own device reports it.
///
/// **Provisional.** Plain default: a system form in a sheet, with Cancel and Save in the toolbar, as New list is. A
/// swipe down doesn't close the sheet while it has typed changes: Cancel asks first, and so does the window before it
/// closes.
struct NewUserSheet: View {
  let session: SessionModel

  /// What Save calls with the new user's ID, after the sheet closes: the People page pushes the user's page.
  let saved: (String) -> Void

  /// What the form holds, with the create's key, so a second Save after a lost answer makes one user.
  @State private var draft = NewUserDraft()

  /// How the last Save ended. Nil before the first, and while one runs.
  @State private var outcome: NewUserOutcome?
  @State private var isSaving = false
  @State private var isConfirmingDiscard = false

  /// The picker pushed inside the sheet.
  @State private var picker: PickedList?

  @Environment(\.dismiss) private var dismiss

  /// A picker inside the sheet.
  enum PickedList: Hashable {
    case parents
    case groups
  }

  var body: some View {
    NavigationStack {
      Form {
        if let message {
          Section {
            Text(message)
          }
        }
        names
        birthday
        Section {
          pickerRow(.parents, label: Text("Parents", bundle: #bundle), count: draft.parentIDs.count)
        }
        Section {
          pickerRow(.groups, label: Text("Groups", bundle: #bundle), count: draft.groupIDs.count)
          // A row, not the section's footer: a form draws a footer in the system's secondary gray, below 4.5:1.
          groupsHelp
            .font(.footnote)
        }
      }
      .disabled(isSaving)
      .navigationTitle(Text("New user", bundle: #bundle))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .navigationDestination(item: $picker) { picker in
        switch picker {
        case .parents:
          ChoicesPicker(
            title: Text("Parents", bundle: #bundle), choices: session.parentChoices.map(Choice.init),
            picked: $draft.parentIDs)
        case .groups:
          ChoicesPicker(
            title: Text("Groups", bundle: #bundle), choices: session.groupChoices.map(Choice.init),
            picked: Binding(
              get: { draft.groupIDs }, set: { draft.pickGroups($0, from: session.groupChoices) }))
        }
      }
      .holdsTypedChanges(draft.hasTypedChanges, as: .newUser)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            if draft.hasTypedChanges { isConfirmingDiscard = true } else { dismiss() }
          } label: {
            Text("Cancel", bundle: #bundle)
          }
          // Escape cancels the sheet, and asks first when the form has typed changes.
          .keyboardShortcut(.cancelAction)
          .disabled(isSaving)
          .confirmationDialog(
            Text("Discard this user?", bundle: #bundle), isPresented: $isConfirmingDiscard,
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
          .disabled(isSaving)
          .accessibilityLabel(Text("Save", bundle: #bundle))
        }
      }
    }
  }

  // MARK: - The fields

  private var names: some View {
    Section {
      FormRow(label: Text("Name", bundle: #bundle)) {
        TextField(text: limited($draft.name), prompt: Self.noPrompt) {
          Text("Name", bundle: #bundle)
        }
        .accessibilityLabel(Text("Name", bundle: #bundle))
        #if os(iOS)
          .textContentType(.givenName)
        #endif
        .onChange(of: draft.name) { unmark(.name) }
      }
      if isMarked(.name) {
        FieldMark(words: Text("Enter a name.", bundle: #bundle))
      }
      FormRow(label: Text("Last name", bundle: #bundle)) {
        TextField(text: limited($draft.lastName), prompt: Self.noPrompt) {
          Text("Last name", bundle: #bundle)
        }
        .accessibilityLabel(Text("Last name", bundle: #bundle))
        #if os(iOS)
          .textContentType(.familyName)
        #endif
      }
    }
  }

  private var birthday: some View {
    Section {
      // The section's title is a row: a form draws a header in the system's secondary gray, below 4.5:1.
      Text("Birthday", bundle: #bundle)
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      BirthdayRows(month: $draft.month, day: $draft.day, year: $draft.year)
      if isMarked(.birthday) {
        FieldMark(words: Text("Choose a month and day.", bundle: #bundle))
      }
    }
    .onChange(of: draft.birthday) { unmark(.birthday) }
  }

  /// The help under Groups, with the typed name when there is one.
  @ViewBuilder
  private var groupsHelp: some View {
    let name = draft.trimmedName
    if name.isEmpty {
      Text(
        "Groups decide who sees this user's lists. A user in no group is seen only by their parents and by you.",
        bundle: #bundle)
    } else {
      Text(
        "Groups decide who sees \(name)'s lists. A user in no group is seen only by their parents and by you.",
        bundle: #bundle)
    }
  }

  /// The row of Parents or Groups: it pushes its picker, and reads how many are picked, as "Parents, 2 selected".
  private func pickerRow(_ picker: PickedList, label: Text, count: Int) -> some View {
    Button {
      self.picker = picker
    } label: {
      HStack {
        label
        Spacer()
        Text("\(count) selected", bundle: #bundle)
        Image(systemName: "chevron.forward")
          .imageScale(.small)
          .accessibilityHidden(true)
      }
      .contentShape(Rectangle())
    }
    .foregroundStyle(.primary)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
    .accessibilityValue(Text("\(count) selected", bundle: #bundle))
    .accessibilityAddTraits(.isButton)
  }

  /// A text field shows no placeholder. Its label is above it, and the system's placeholder gray is far below 4.5:1.
  private static let noPrompt = Text(String())

  /// The name, cut to the server's limit as it is typed.
  private func limited(_ text: Binding<String>) -> Binding<String> {
    Binding {
      text.wrappedValue
    } set: {
      text.wrappedValue = String($0.prefix(SessionModel.userNameLimit))
    }
  }

  // MARK: - Save

  /// Save: makes the user, closes the sheet, then pushes the user's page. Anything else keeps the form as typed.
  private func save() async {
    guard !isSaving else { return }
    isSaving = true
    outcome = nil
    // The draft keeps the create's key, for a second Save after a lost answer.
    var sent = draft
    let ended = await session.createUser(&sent)
    draft = sent
    isSaving = false
    if case .made(let id) = ended {
      dismiss()
      saved(id)
    } else {
      outcome = ended
    }
  }

  private func isMarked(_ field: NewUserDraft.Field) -> Bool {
    if case .invalid(let fields) = outcome { return fields.contains(field) }
    return false
  }

  /// Takes the mark off a field that the admin changed.
  private func unmark(_ field: NewUserDraft.Field) {
    guard case .invalid(var fields) = outcome, fields.contains(field) else { return }
    fields.remove(field)
    outcome = fields.isEmpty ? nil : .invalid(fields)
  }

  /// The words of the last Save's outcome, other than the fields' marks. Nil when it has none to show.
  private var message: String? {
    switch outcome {
    case nil, .made, .invalid:
      nil
    case .unreachable:
      String(localized: "Can't reach \(session.session.instance.text)", bundle: #bundle)
    case .refused(let refusal):
      ErrorWords.words(for: refusal) ?? ErrorWords.fault
    case .failed:
      ErrorWords.fault
    }
  }
}

/// A user or a group that a picker of New user offers.
private struct Choice: Identifiable {
  let id: String
  let name: String

  init(_ user: UserRow) {
    id = user.id
    name = user.fullName
  }

  init(_ group: GroupRow) {
    id = group.id
    name = group.name
  }
}

/// A picker of any number of users or groups, by name, pushed inside the New user sheet. A tap on a row picks it, or
/// takes the pick off.
///
/// **Provisional.** Plain default: a system list with a checkmark on each row picked.
private struct ChoicesPicker: View {
  let title: Text
  let choices: [Choice]
  @Binding var picked: Set<String>

  var body: some View {
    List(choices) { choice in
      let isPicked = picked.contains(choice.id)
      Button {
        if isPicked { picked.remove(choice.id) } else { picked.insert(choice.id) }
      } label: {
        HStack {
          Text(choice.name)
            .fixedSize(horizontal: false, vertical: true)
          Spacer()
          if isPicked {
            Image(systemName: "checkmark")
              .foregroundStyle(.tint)
              .accessibilityHidden(true)
          }
        }
        .contentShape(Rectangle())
      }
      .foregroundStyle(.primary)
      .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
    .navigationTitle(title)
  }
}
