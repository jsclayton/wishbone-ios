import SwiftUI
import WishboneSession

/// A user or a group that a picker offers: in New user, and in Add users and Add group on a group's page.
struct Choice: Identifiable {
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

/// A picker of any number of users or groups, by name, pushed inside a sheet: New user's Parents and Groups, and a
/// group's Add users. A tap on a row picks it, or takes the pick off. VoiceOver reads each name with "selected" or not.
///
/// **Provisional.** Plain default: a system list with a checkmark on each row picked.
struct ChoicesPicker: View {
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
