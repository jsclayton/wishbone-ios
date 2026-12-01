import SwiftUI
import WishboneSession

/// The People page: everyone whom the user sees, by group. "Your children", then "Your parents", then one part for
/// each of the user's groups, with "through {group}" for a group that the user is in by nesting. A tap on a row
/// pushes the user's page. For the admin, "For the admin" follows, with rows that push All users, All groups, and
/// Deactivated. Deactivated is hidden when nobody is deactivated. The admin also gets an add menu in the toolbar, with
/// New user and New group, whose sheets push the new user's or the new group's page after Save. For the admin, a
/// group's heading pushes the group's page. See `docs/screens/people.md`.
///
/// Its states are the ones that every screen shares. "Nobody to see" says so, as Home does, after a sync that found
/// nobody.
///
/// A row is one element: the name with the last name, then "Deactivated" when it applies. A group's heading is a
/// button for the admin, and plain text for anyone else. Both are headings for the VoiceOver rotor.
///
/// **Provisional.** Plain default: a system list in one column of readable width. Each part is a section, and each
/// row has the avatar, then the name with the last name.
struct PeopleScreen: View {
  let session: SessionModel

  /// The window's pages on the tab. Save in New user pushes the new user's page.
  @Binding var pages: [Page]

  @State private var isMakingUser = false
  @State private var isMakingGroup = false

  /// The width of the window, for the list's column of readable width.
  @State private var width: CGFloat = 0
  @ScaledMetric(relativeTo: .body) private var readableWidth: CGFloat = 640

  var body: some View {
    let page = session.peoplePage
    List {
      ForEach(page.parts) { part in
        Section {
          ForEach(part.users) { user in
            NavigationLink(value: Page.user(id: user.id)) {
              PeopleRow(user: user)
            }
            // Open in New Window, and a drag to the edge of the screen, where several windows are allowed.
            .opensInNewWindow(.user(id: user.id))
          }
        } header: {
          heading(of: part, opensGroups: page.opensGroups)
        }
      }
      if let forAdmin = page.forAdmin {
        Section {
          NavigationLink(value: Page.allUsers) {
            Text("All users", bundle: #bundle)
          }
          NavigationLink(value: Page.allGroups) {
            Text("All groups", bundle: #bundle)
          }
          if !forAdmin.deactivated.isEmpty {
            NavigationLink(value: Page.deactivatedUsers) {
              Text("Deactivated", bundle: #bundle)
            }
          }
        } header: {
          Text("For the admin", bundle: #bundle)
            .font(.headline)
            .foregroundStyle(.primary)
            .textCase(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        }
      }
    }
    .contentMargins(.horizontal, max(0, (width - readableWidth) / 2), for: .scrollContent)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      width = $0
    }
    .sharedStates(of: session, hasRows: !page.isEmpty) {
      ContentUnavailableView {
        Text("Nobody is here yet. The admin adds people to your groups.", bundle: #bundle)
      }
    }
    .navigationTitle(Text("People", bundle: #bundle))
    .toolbar {
      // The add menu, for the admin only. Its symbol differs from the tab bar's plus.
      if page.hasAddMenu {
        ToolbarItem(placement: .primaryAction) {
          Menu {
            Button {
              isMakingUser = true
            } label: {
              Label {
                Text("New user", bundle: #bundle)
              } icon: {
                Image(systemName: "person.badge.plus")
              }
            }
            Button {
              isMakingGroup = true
            } label: {
              Label {
                Text("New group", bundle: #bundle)
              } icon: {
                Image(systemName: "person.3")
              }
            }
          } label: {
            Label {
              Text("Add", bundle: #bundle)
            } icon: {
              Image(systemName: "person.badge.plus")
            }
          }
        }
      }
    }
    .sheet(isPresented: $isMakingUser) {
      NewUserSheet(session: session) { id in pages.append(.user(id: id)) }
        // The sheet takes the keyboard, so Escape cancels it.
        .takesTheKeyboard()
    }
    .sheet(isPresented: $isMakingGroup) {
      GroupNameSheet(session: session, purpose: .new) { id in pages.append(.group(id: id)) }
        // The sheet takes the keyboard, so Escape cancels it.
        .takesTheKeyboard()
    }
  }

  /// A part's heading. For the admin, a group's heading is a button that pushes the group's page. For anyone else,
  /// it is plain text. Both are headings for the VoiceOver rotor.
  @ViewBuilder
  private func heading(of part: PeoplePart, opensGroups: Bool) -> some View {
    if opensGroups, case .group(let group, _) = part.kind {
      Button {
        pages.append(.group(id: group.id))
      } label: {
        PartHeading(part: part)
      }
      .buttonStyle(.plain)
    } else {
      PartHeading(part: part)
    }
  }
}

/// A user's row on the People page: the avatar, then the name with the last name, and "Deactivated" when it
/// applies. It is one element, whose words are the ones that show.
struct PeopleRow: View {
  let user: UserRow

  var body: some View {
    HStack(spacing: 12) {
      PersonAvatar(user: user)
      VStack(alignment: .leading, spacing: 2) {
        Text(user.fullName)
          .fixedSize(horizontal: false, vertical: true)
        if user.isDeactivated {
          Text("Deactivated", bundle: #bundle)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .accessibilityElement(children: .combine)
  }
}
