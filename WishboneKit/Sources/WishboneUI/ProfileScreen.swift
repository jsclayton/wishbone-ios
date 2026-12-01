import PhotosUI
import SwiftUI
import WishboneAPI
import WishboneSession

/// The profile screen: a user's photo, name, last name, birthday, good to know, and their occasions. The same screen
/// for the user, pushed from Your profile in Settings, and for a parent or the admin, pushed from Edit {name}'s
/// profile on the user's page. See `docs/screens/profile.md`.
///
/// Each field saves when it loses focus, as an unsent change of its own, so the screen has no Save button. A picker
/// saves when it picks. A new photo shows at once, and is uploaded when the instance answers. The screen has no time
/// zone field, and an edit never confirms the profile.
///
/// New occasion, the occasion form, and the edit and delete of an occasion come later: Occasions is read only.
///
/// **Provisional.** Plain default: a system form.
struct ProfileScreen: View {
  let page: ProfilePage
  let session: SessionModel

  /// The text fields as the person types them. Each takes the profile's value again when it changes elsewhere,
  /// while the field doesn't have the focus.
  @State private var name: String
  @State private var lastName: String
  @State private var goodToKnow: String
  @FocusState private var focused: Field?

  /// The field and the text that the screen last saved, until the field takes the focus again. As the screen goes,
  /// the focus change and the disappearance can both save the focused field: the second one saves nothing.
  @State private var lastSaved: (field: Field, text: String)?

  /// Whether the name lost the focus empty: the field is marked, and nothing is saved.
  @State private var isNameMissing = false

  /// The words when the device can't read a chosen file as an image. The old photo stays.
  @State private var photoRefused = false

  @State private var isChoosingPhoto = false
  @State private var isTakingPhoto = false
  @State private var chosenPhoto: PhotosPickerItem?

  /// The width of the window, for the form's column of readable width.
  @State private var width: CGFloat = 0

  /// The text fields of the form.
  private enum Field: Hashable {
    case name, lastName, goodToKnow
  }

  init(page: ProfilePage, session: SessionModel) {
    self.page = page
    self.session = session
    _name = State(initialValue: page.user.name)
    _lastName = State(initialValue: page.record.lastName ?? "")
    _goodToKnow = State(initialValue: page.record.goodToKnow ?? "")
  }

  var body: some View {
    Form {
      photo
      names
      birthday
      goodToKnowSection
      occasions
    }
    .contentMargins(.horizontal, max(0, (width - Self.readableWidth) / 2), for: .scrollContent)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      width = $0
    }
    .cantReachLine(of: session)
    .navigationTitle(title)
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    // A field loses the focus when another takes it, when the keyboard goes, and when the screen goes.
    .onChange(of: focused) { left, taken in
      if let left { save(left) }
      if let taken, taken == lastSaved?.field { lastSaved = nil }
    }
    .onDisappear {
      if let focused { save(focused) }
    }
    .onChange(of: page.user.name) {
      if focused != .name { name = page.user.name }
    }
    .onChange(of: page.record.lastName) {
      if focused != .lastName { lastName = page.record.lastName ?? "" }
    }
    .onChange(of: page.record.goodToKnow) {
      if focused != .goodToKnow { goodToKnow = page.record.goodToKnow ?? "" }
    }
    // The system photo picker runs outside the app: it needs no photo library permission.
    .photosPicker(isPresented: $isChoosingPhoto, selection: $chosenPhoto, matching: .images)
    .task(id: chosenPhoto) { await takeChosenPhoto() }
    #if os(iOS)
      .fullScreenCover(isPresented: $isTakingPhoto) {
        CameraPicker { taken in
          // The camera's photo has no file yet. The JPEG at full quality keeps its orientation for the encoder.
          guard let file = taken.jpegData(compressionQuality: 1) else { return }
          Task { await use(file) }
        }
        .ignoresSafeArea()
      }
    #endif
  }

  /// The widest that the form's column gets in a wide window.
  private static let readableWidth: CGFloat = 640

  /// "Your profile", or "{name}'s profile".
  private var title: Text {
    page.isOwn
      ? Text("Your profile", bundle: #bundle) : Text("\(page.user.name)'s profile", bundle: #bundle)
  }

  // MARK: - Saving

  /// Saves the field that lost the focus. An empty name is marked, and saves nothing. A field that the screen saved
  /// already, with the same text, saves nothing again.
  private func save(_ field: Field) {
    let id = page.user.id
    let text = self.text(of: field)
    guard lastSaved?.field != field || lastSaved?.text != text else { return }
    lastSaved = (field, text)
    switch field {
    case .name:
      guard !name.allSatisfy(\.isWhitespace) else {
        isNameMissing = true
        return
      }
      Task { await session.editProfile(ofUser: id, .name(name)) }
    case .lastName:
      Task { await session.editProfile(ofUser: id, .lastName(lastName)) }
    case .goodToKnow:
      Task { await session.editProfile(ofUser: id, .goodToKnow(goodToKnow)) }
    }
  }

  private func text(of field: Field) -> String {
    switch field {
    case .name: name
    case .lastName: lastName
    case .goodToKnow: goodToKnow
    }
  }

  private func save(_ birthday: PartialDate) {
    let id = page.user.id
    Task { await session.editProfile(ofUser: id, .birthday(birthday)) }
  }

  // MARK: - The photo

  private var hasPhoto: Bool {
    page.user.avatar != nil
  }

  private var photo: some View {
    Section {
      Menu {
        #if os(iOS)
          if PhotoFile.canTakePhotos {
            Button {
              isTakingPhoto = true
            } label: {
              Label {
                Text("Take a photo", bundle: #bundle)
              } icon: {
                Image(systemName: "camera")
              }
            }
          }
        #endif
        Button {
          isChoosingPhoto = true
        } label: {
          Label {
            Text("Choose a photo", bundle: #bundle)
          } icon: {
            Image(systemName: "photo.on.rectangle")
          }
        }
        if hasPhoto {
          Button(role: .destructive) {
            photoRefused = false
            let id = page.user.id
            Task { await session.editProfile(ofUser: id, .removePhoto) }
          } label: {
            Label {
              Text("Remove", bundle: #bundle)
            } icon: {
              Image(systemName: "trash")
            }
          }
        }
      } label: {
        HStack(spacing: 12) {
          PersonAvatar(user: page.user)
          if hasPhoto {
            Text("Photo", bundle: #bundle)
          } else {
            Text("Add a photo", bundle: #bundle)
          }
        }
        .frame(minHeight: 44)
      }
      .accessibilityLabel(photoLabel)
      if photoRefused {
        FieldMark(words: Text(ErrorWords.notAnImage))
      }
    }
  }

  /// "Photo, {name}" or "Add a photo".
  private var photoLabel: Text {
    hasPhoto ? Text("Photo, \(page.user.name)", bundle: #bundle) : Text("Add a photo", bundle: #bundle)
  }

  /// Takes the photo that the person chose in the system photo picker.
  private func takeChosenPhoto() async {
    guard let chosenPhoto else { return }
    defer { self.chosenPhoto = nil }
    // A photo that can't be loaded changes nothing.
    guard let file = try? await chosenPhoto.loadTransferable(type: Data.self) else { return }
    await use(file)
  }

  /// Saves the photo as the new avatar. A file that the device can't read as an image is never sent: the words for
  /// `image_invalid` show, and the old photo stays.
  private func use(_ file: Data) async {
    guard let photo = await Self.photo(of: file) else {
      photoRefused = true
      return
    }
    photoRefused = false
    await session.editProfile(ofUser: page.user.id, .photo(photo.data))
  }

  /// The photo of the file, as a JPEG under the server's limit, made away from the main actor. Nil when the device
  /// can't read the file as an image. An avatar needs no title of its own.
  @concurrent nonisolated private static func photo(of file: Data) async -> Photo? {
    Photo(file: file) { _ in String() }
  }

  // MARK: - The names

  private var names: some View {
    Section {
      FormRow(label: Text("Name", bundle: #bundle)) {
        TextField(text: limited($name), prompt: Self.noPrompt) {
          Text("Name", bundle: #bundle)
        }
        .focused($focused, equals: .name)
        .onSubmit { focused = nil }
        .accessibilityLabel(Text("Name", bundle: #bundle))
        #if os(iOS)
          .textContentType(.givenName)
        #endif
        .onChange(of: name) { isNameMissing = false }
      }
      if isNameMissing {
        FieldMark(words: Text("Enter a name.", bundle: #bundle))
      }
      FormRow(label: Text("Last name", bundle: #bundle)) {
        TextField(text: limited($lastName), prompt: Self.noPrompt) {
          Text("Last name", bundle: #bundle)
        }
        .focused($focused, equals: .lastName)
        .onSubmit { focused = nil }
        .accessibilityLabel(Text("Last name", bundle: #bundle))
        #if os(iOS)
          .textContentType(.familyName)
        #endif
      }
    }
  }

  /// A text field shows no placeholder. Its label is above it, and the system's placeholder gray is far below
  /// 4.5:1. The field's label still names it for VoiceOver.
  private static let noPrompt = Text(String())

  /// The name, cut to the server's limit as it is typed.
  private func limited(_ text: Binding<String>) -> Binding<String> {
    Binding {
      text.wrappedValue
    } set: {
      text.wrappedValue = String($0.prefix(SessionModel.userNameLimit))
    }
  }

  // MARK: - The birthday

  private var birthday: some View {
    Section {
      // The section's title is a row: a form draws a header in the system's secondary gray, below 4.5:1.
      Text("Birthday", bundle: #bundle)
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      MenuRow(label: Text("Month", bundle: #bundle), value: Text(Self.monthName(date.month))) {
        Picker(selection: month) {
          ForEach(1...12, id: \.self) { month in
            Text(Self.monthName(month)).tag(month)
          }
        } label: {
          Text("Month", bundle: #bundle)
        }
      }
      MenuRow(label: Text("Day", bundle: #bundle), value: Text(date.day, format: .number)) {
        Picker(selection: day) {
          ForEach(1...Self.days(in: date.month), id: \.self) { day in
            Text(day, format: .number).tag(day)
          }
        } label: {
          Text("Day", bundle: #bundle)
        }
      }
      MenuRow(label: Text("Year (optional)", bundle: #bundle), value: yearWords) {
        Picker(selection: year) {
          Text("No year", bundle: #bundle).tag(Int?.none)
          ForEach(Self.years, id: \.self) { year in
            Text(year, format: .number.grouping(.never)).tag(Int?.some(year))
          }
        } label: {
          Text("Year (optional)", bundle: #bundle)
        }
      }
      // A row, not the section's footer: a form draws a footer in the system's secondary gray, below 4.5:1.
      Group {
        if page.isOwn {
          Text("With a year, your family sees the age you're turning.", bundle: #bundle)
        } else {
          Text("With a year, your family sees the age \(page.user.name) is turning.", bundle: #bundle)
        }
      }
      .font(.footnote)
    }
  }

  /// The birthday as the profile has it, with an edit that waits.
  private var date: PartialDate {
    page.record.birthday
  }

  /// The year, or "No year".
  private var yearWords: Text {
    if let year = date.year {
      Text(year, format: .number.grouping(.never))
    } else {
      Text("No year", bundle: #bundle)
    }
  }

  private var month: Binding<Int> {
    Binding {
      date.month
    } set: { month in
      // A day that the new month doesn't have becomes its last.
      save(PartialDate(month: month, day: min(date.day, Self.days(in: month)), year: date.year))
    }
  }

  private var day: Binding<Int> {
    Binding {
      date.day
    } set: { day in
      save(PartialDate(month: date.month, day: day, year: date.year))
    }
  }

  private var year: Binding<Int?> {
    Binding {
      date.year
    } set: { year in
      save(PartialDate(month: date.month, day: date.day, year: year))
    }
  }

  /// The month's name in the person's language, such as "June".
  private static func monthName(_ month: Int) -> String {
    let names = Calendar.current.standaloneMonthSymbols
    return names.indices.contains(month - 1) ? names[month - 1] : ""
  }

  /// The days that a birthday can have in the month, with February 29.
  private static func days(in month: Int) -> Int {
    switch month {
    case 2: 29
    case 4, 6, 9, 11: 30
    default: 31
    }
  }

  /// The years that a birthday can have, the latest first.
  private static var years: [Int] {
    let now = Calendar.current.component(.year, from: .now)
    return Array((now - 120...now).reversed())
  }

  // MARK: - Good to know

  /// Good to know: a text editor, with its label read first. Its help and the line on who sees it are rows, in the
  /// label color: a form draws a footer, and a field's placeholder, in a gray below 4.5:1.
  private var goodToKnowSection: some View {
    Section {
      VStack(alignment: .leading, spacing: 4) {
        Text("Good to know", bundle: #bundle)
          .font(.headline)
          .accessibilityHidden(true)
        Text("Sizes, favorite colors, allergies, or anything givers need", bundle: #bundle)
          .font(.footnote)
          .accessibilityHidden(true)
        TextField(text: limitedGoodToKnow, prompt: Self.noPrompt, axis: .vertical) {
          Text("Good to know", bundle: #bundle)
        }
        .lineLimit(3...)
        .focused($focused, equals: .goodToKnow)
        .accessibilityLabel(Text("Good to know", bundle: #bundle))
        .accessibilityHint(Text("Sizes, favorite colors, allergies, or anything givers need", bundle: #bundle))
      }
      Group {
        if page.isOwn {
          Text("Everyone who can see you sees this.", bundle: #bundle)
        } else {
          Text("Everyone who can see \(page.user.name) sees this.", bundle: #bundle)
        }
      }
      .font(.footnote)
    }
  }

  /// Good to know, cut to the server's limit as it is typed.
  private var limitedGoodToKnow: Binding<String> {
    Binding {
      goodToKnow
    } set: {
      goodToKnow = String($0.prefix(SessionModel.goodToKnowLimit))
    }
  }

  // MARK: - Occasions

  /// The birthday, the custom occasions, and the shared occasions that apply, each with its next date, to read.
  private var occasions: some View {
    Section {
      Text("Occasions", bundle: #bundle)
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      ForEach(page.occasions) { occasion in
        OccasionRowView(occasion: occasion)
      }
    }
  }
}

/// An occasion's row on the profile: its name and its next date, as one element. "Birthday · March 4",
/// "Graduation · June 12".
private struct OccasionRowView: View {
  let occasion: ProfilePage.Occasion

  var body: some View {
    let date = BirthdayWords.monthAndDay(occasion.month, occasion.day)
    Group {
      if occasion.kind == .birthday {
        Text("Birthday · \(date)", bundle: #bundle)
      } else {
        Text("\(occasion.name) · \(date)", bundle: #bundle)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}

/// The user's own profile, inside Settings: the profile screen for the session's user, from the copy.
struct OwnProfileScreen: View {
  let session: SessionModel

  var body: some View {
    if let page = session.profilePage(id: session.session.userID) {
      ProfileScreen(page: page, session: session)
    } else {
      NotFoundPage()
    }
  }
}
