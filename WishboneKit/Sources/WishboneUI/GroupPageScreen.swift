import SwiftUI
import WishboneAPI
import WishboneSession

/// A group's page, for the admin only: the users directly in the group, each with Remove, then the groups inside it,
/// under "Everyone in these groups is in {group}", each with Remove. Then Add users, Add group, and Delete group.
/// Rename is in the toolbar's menu. Every write here waits for the server, and Add and Remove ask for no
/// confirmation. See `docs/screens/group.md`, and "Groups" in `docs/spec.md`.
///
/// A row is one element, which opens the user's or the group's page, with the action Remove. Remove is a swipe
/// action, a context menu item, and an accessibility action, so it is never only a swipe. A deactivated member shows
/// "Deactivated", and has no Remove.
///
/// The page shows users and groups only. The Delete confirmation says what a delete does to who sees whom.
///
/// **Provisional.** Plain default: a system list in one column of readable width, with a section for users and one
/// for groups.
struct GroupPageScreen: View {
  let page: GroupPage
  let session: SessionModel

  /// The window's pages on the tab. Delete group closes this page.
  @Binding var pages: [Page]

  /// Whether a write waits for the server. The page's other writes wait for it.
  @State private var isWriting = false

  /// The words of the last write that didn't work. Nil when there are none to show.
  @State private var message: String?

  @State private var sheet: Sheet?
  @State private var isConfirmingDelete = false

  /// The width of the window, for the list's column of readable width.
  @State private var width: CGFloat = 0
  @ScaledMetric(relativeTo: .body) private var readableWidth: CGFloat = 640

  /// A sheet that the page opens.
  enum Sheet: String, Identifiable {
    case addUsers
    case addGroup
    case rename

    var id: String { rawValue }
  }

  var body: some View {
    let name = page.group.name
    List {
      if session.isInstanceUnreachable || message != nil {
        Section {
          Text(message ?? CantReach.words(for: session.session.instance))
        }
      }
      Section {
        if page.users.isEmpty {
          Text("No users are directly in \(name).", bundle: #bundle)
        }
        ForEach(page.users) { member in
          userRow(member)
        }
      } header: {
        heading(Text("Users", bundle: #bundle))
      }
      Section {
        Text("Everyone in these groups is in \(name)", bundle: #bundle)
        if page.groupsInside.isEmpty {
          Text("No groups are inside \(name).", bundle: #bundle)
        }
        ForEach(page.groupsInside) { group in
          groupRow(group)
        }
      } header: {
        heading(Text("Groups inside", bundle: #bundle))
      }
      if page.canAddUsers || page.canAddGroup {
        Section {
          if page.canAddUsers {
            Button {
              sheet = .addUsers
            } label: {
              Text("Add users", bundle: #bundle)
            }
          }
          if page.canAddGroup {
            Button {
              sheet = .addGroup
            } label: {
              Text("Add group", bundle: #bundle)
            }
          }
        }
        .disabled(isWriting)
      }
      if page.canDelete {
        Section {
          Button(role: .destructive) {
            isConfirmingDelete = true
          } label: {
            Text("Delete group", bundle: #bundle)
          }
          .disabled(isWriting)
          .accessibilityLabel(Text("Delete \(name)", bundle: #bundle))
          .confirmationDialog(
            Text("Delete \(name)?", bundle: #bundle), isPresented: $isConfirmingDelete, titleVisibility: .visible
          ) {
            Button(role: .destructive) {
              Task { await delete() }
            } label: {
              Text("Delete \(name)", bundle: #bundle)
            }
            Button(role: .cancel) {
            } label: {
              Text("Cancel", bundle: #bundle)
            }
          } message: {
            Text(
              "Its users and the groups inside it stay. People who see each other only through \(name) will stop seeing each other's lists.",
              bundle: #bundle)
          }
        }
      }
    }
    .contentMargins(.horizontal, max(0, (width - readableWidth) / 2), for: .scrollContent)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      width = $0
    }
    .navigationTitle(Text(name))
    .toolbar {
      if page.canRename {
        ToolbarItem(placement: .primaryAction) {
          Menu {
            Button {
              sheet = .rename
            } label: {
              Label {
                Text("Rename", bundle: #bundle)
              } icon: {
                Image(systemName: "pencil")
              }
            }
          } label: {
            Label {
              Text("More", bundle: #bundle)
            } icon: {
              Image(systemName: "ellipsis.circle")
            }
          }
          .disabled(isWriting)
        }
      }
    }
    .sheet(item: $sheet) { sheet in
      Group {
        switch sheet {
        case .addUsers: AddUsersSheet(page: page, session: session)
        case .addGroup: AddGroupSheet(page: page, session: session)
        case .rename: GroupNameSheet(session: session, purpose: .rename(page.group))
        }
      }
      // The sheet takes the keyboard, so Escape cancels it.
      .takesTheKeyboard()
    }
  }

  /// A section's heading, in the label color: the system's secondary gray of a header is below 4.5:1.
  private func heading(_ text: Text) -> some View {
    text
      .font(.headline)
      .foregroundStyle(.primary)
      .textCase(nil)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
  }

  /// A member's row: it opens the user's page, and has Remove unless the member is deactivated.
  @ViewBuilder
  private func userRow(_ member: GroupPage.Member) -> some View {
    let link = NavigationLink(value: Page.user(id: member.user.id)) {
      PeopleRow(user: member.user)
    }
    if member.canRemove {
      link.removable(disabled: isWriting) {
        await write {
          await session.removeUser(member.user.id, fromGroup: page.group.id)
        } person: {
          member.user.name
        }
      }
    } else {
      link
    }
  }

  /// A group's row: it opens the group's page, and has Remove.
  @ViewBuilder
  private func groupRow(_ group: GroupRow) -> some View {
    let link = NavigationLink(value: Page.group(id: group.id)) {
      Text(group.name)
        .fixedSize(horizontal: false, vertical: true)
    }
    if page.canAddGroup {
      link.removable(disabled: isWriting) {
        await write { await session.removeGroup(group.id, fromGroup: page.group.id) }
      }
    } else {
      link
    }
  }

  /// Runs a write that waits for the server, one at a time, and says why one didn't work.
  private func write(
    _ run: () async -> GroupWriteOutcome, person: () -> String? = { nil }
  ) async {
    guard !isWriting else { return }
    isWriting = true
    message = nil
    let ended = await run()
    isWriting = false
    message = Self.words(for: ended, session: session, person: person())
  }

  /// Deletes the group, and waits for the server. After it, the page closes in this window, which shows what was
  /// under it. Every other window that shows the page shows the "not found" page.
  private func delete() async {
    let id = page.group.id
    await write { await session.deleteGroup(id) }
    guard session.groupPage(id: id) == nil, let index = pages.lastIndex(of: .group(id: id)) else { return }
    pages.removeSubrange(index...)
  }

  /// The words for a write's outcome. Nil for one that worked. `person` names the user whom the write was for, for
  /// `user_deactivated`.
  static func words(for outcome: GroupWriteOutcome, session: SessionModel, person: String? = nil) -> String? {
    switch outcome {
    case .done, .invalid: nil
    case .unreachable: CantReach.words(for: session.session.instance)
    // A refused loop shows the server's `detail`.
    case .refused(let refusal): ErrorWords.words(for: refusal, person: person) ?? ErrorWords.fault
    case .failed: ErrorWords.fault
    }
  }
}

extension View {
  /// Remove on a row: a swipe action, a context menu item, and an accessibility action, so it is never only a swipe.
  /// It asks for no confirmation.
  fileprivate func removable(disabled: Bool, _ remove: @escaping @MainActor () async -> Void) -> some View {
    let button = Button(role: .destructive) {
      Task { await remove() }
    } label: {
      Text("Remove", bundle: #bundle)
    }
    .disabled(disabled)
    return
      self
      .swipeActions {
        button
      }
      .contextMenu {
        button
      }
      .accessibilityAction(named: Text("Remove", bundle: #bundle)) {
        guard !disabled else { return }
        Task { await remove() }
      }
  }
}

/// Add users: a picker of the active users who are not directly in the group, by name. It takes several at once. Add
/// waits for the server, and adds each user picked, with no confirmation. See "Add users, and Add group" in
/// `docs/screens/group.md`.
///
/// **Provisional.** Plain default: the picker of New user in a sheet, with Cancel and Add in the toolbar.
private struct AddUsersSheet: View {
  let page: GroupPage
  let session: SessionModel

  @State private var picked: Set<String> = []
  @State private var isAdding = false
  @State private var message: String?

  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Group {
        if page.userChoices.isEmpty {
          ContentUnavailableView {
            Text("Every active user is already in \(page.group.name).", bundle: #bundle)
          }
        } else {
          ChoicesPicker(
            title: Text("Add users", bundle: #bundle), choices: page.userChoices.map(Choice.init), picked: $picked)
        }
      }
      .safeAreaInset(edge: .top) {
        if let message {
          Text(message)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.background)
        }
      }
      .disabled(isAdding)
      .navigationTitle(Text("Add users", bundle: #bundle))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            dismiss()
          } label: {
            Text("Cancel", bundle: #bundle)
          }
          .keyboardShortcut(.cancelAction)
          .disabled(isAdding)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await add() }
          } label: {
            if isAdding {
              ProgressView()
            } else {
              Text("Add", bundle: #bundle)
            }
          }
          .keyboardShortcut(.defaultAction)
          .disabled(isAdding || picked.isEmpty)
          .accessibilityLabel(Text("Add", bundle: #bundle))
        }
      }
    }
  }

  private func add() async {
    guard !isAdding, !picked.isEmpty else { return }
    isAdding = true
    message = nil
    let ended = await session.addUsers(picked, toGroup: page.group.id)
    isAdding = false
    if ended == .done {
      dismiss()
    } else {
      let person = picked.count == 1 ? picked.first.flatMap { session.user(id: $0)?.name } : nil
      message = GroupPageScreen.words(for: ended, session: session, person: person)
    }
  }
}

/// Add group: a picker of the other groups, by name. A tap on a group puts it inside this one, with no confirmation,
/// and waits for the server. A refused loop shows the server's `detail`, and nothing is added. See "Add users, and
/// Add group" in `docs/screens/group.md`.
///
/// **Provisional.** Plain default: a system list in a sheet, with Cancel in the toolbar.
private struct AddGroupSheet: View {
  let page: GroupPage
  let session: SessionModel

  /// The group whose add waits for the server.
  @State private var adding: String?
  @State private var message: String?

  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        if let message {
          Section {
            Text(message)
          }
        }
        Section {
          if page.groupChoices.isEmpty {
            Text("There are no other groups.", bundle: #bundle)
          }
          ForEach(page.groupChoices) { group in
            Button {
              Task { await add(group) }
            } label: {
              HStack {
                Text(group.name)
                  .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if adding == group.id { ProgressView() }
              }
              .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .disabled(adding != nil)
          }
        }
      }
      .navigationTitle(Text("Add group", bundle: #bundle))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            dismiss()
          } label: {
            Text("Cancel", bundle: #bundle)
          }
          .keyboardShortcut(.cancelAction)
          .disabled(adding != nil)
        }
      }
    }
  }

  private func add(_ group: GroupRow) async {
    guard adding == nil else { return }
    adding = group.id
    message = nil
    let ended = await session.addGroup(group.id, toGroup: page.group.id)
    adding = nil
    if ended == .done {
      dismiss()
    } else {
      message = GroupPageScreen.words(for: ended, session: session)
    }
  }
}
