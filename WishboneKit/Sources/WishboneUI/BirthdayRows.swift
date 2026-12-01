import SwiftUI
import WishboneAPI
import WishboneSession

/// The birthday's rows of a form: Month, Day, and "Year (optional)", each a system picker in a menu. The profile
/// gate, the profile screen, and New user share them. See "Accessibility" in `docs/screens/new-user.md`: the
/// birthday uses system pickers.
///
/// A month or a day that is not picked yet reads "Choose", as New user starts. A day that the new month doesn't have
/// becomes its last.
struct BirthdayRows: View {
  @Binding var month: Int?
  @Binding var day: Int?
  @Binding var year: Int?

  /// Whether a pick of the month also sets the day, when the month doesn't have it. False for a whole date, whose
  /// month sets the day in the same change: a profile saves each change, and reads it back only later.
  private let monthSetsDay: Bool

  /// The rows of a birthday that has its month and day already, such as a profile's. Each pick sets the whole date
  /// once.
  init(date: Binding<PartialDate>) {
    _month = Binding {
      date.wrappedValue.month
    } set: { month in
      guard let month else { return }
      let old = date.wrappedValue
      date.wrappedValue = PartialDate(
        month: month, day: min(old.day, NewUserDraft.days(in: month)), year: old.year)
    }
    _day = Binding {
      date.wrappedValue.day
    } set: { day in
      guard let day else { return }
      let old = date.wrappedValue
      date.wrappedValue = PartialDate(month: old.month, day: day, year: old.year)
    }
    _year = Binding {
      date.wrappedValue.year
    } set: { year in
      let old = date.wrappedValue
      date.wrappedValue = PartialDate(month: old.month, day: old.day, year: year)
    }
    monthSetsDay = false
  }

  /// The rows of a birthday whose month and day may not be picked yet, such as New user's.
  init(month: Binding<Int?>, day: Binding<Int?>, year: Binding<Int?>) {
    _month = month
    _day = day
    _year = year
    monthSetsDay = true
  }

  var body: some View {
    MenuRow(label: Text("Month", bundle: #bundle), value: month.map { Text(Self.monthName($0)) } ?? Self.choose) {
      Picker(selection: monthPick) {
        if month == nil {
          Self.choose.tag(Int?.none)
        }
        ForEach(1...12, id: \.self) { month in
          Text(Self.monthName(month)).tag(Int?.some(month))
        }
      } label: {
        Text("Month", bundle: #bundle)
      }
    }
    MenuRow(label: Text("Day", bundle: #bundle), value: day.map { Text($0, format: .number) } ?? Self.choose) {
      Picker(selection: $day) {
        if day == nil {
          Self.choose.tag(Int?.none)
        }
        ForEach(1...NewUserDraft.days(in: month ?? 1), id: \.self) { day in
          Text(day, format: .number).tag(Int?.some(day))
        }
      } label: {
        Text("Day", bundle: #bundle)
      }
    }
    MenuRow(label: Text("Year (optional)", bundle: #bundle), value: yearWords) {
      Picker(selection: $year) {
        Text("No year", bundle: #bundle).tag(Int?.none)
        ForEach(Self.years, id: \.self) { year in
          Text(year, format: .number.grouping(.never)).tag(Int?.some(year))
        }
      } label: {
        Text("Year (optional)", bundle: #bundle)
      }
    }
  }

  /// The month, which brings a day that the new month doesn't have to its last.
  private var monthPick: Binding<Int?> {
    Binding {
      month
    } set: { month in
      self.month = month
      if monthSetsDay, let month, let day, day > NewUserDraft.days(in: month) {
        self.day = NewUserDraft.days(in: month)
      }
    }
  }

  /// A month or a day not picked yet.
  private static var choose: Text {
    Text("Choose", bundle: #bundle, comment: "A birthday's month or day that is not picked yet")
  }

  /// The year, or "No year".
  private var yearWords: Text {
    if let year {
      Text(year, format: .number.grouping(.never))
    } else {
      Text("No year", bundle: #bundle)
    }
  }

  /// The month's name in the person's language, such as "June".
  private static func monthName(_ month: Int) -> String {
    let names = Calendar.current.standaloneMonthSymbols
    return names.indices.contains(month - 1) ? names[month - 1] : ""
  }

  /// The years that a birthday can have, the latest first.
  private static var years: [Int] {
    let now = Calendar.current.component(.year, from: .now)
    return Array((now - 120...now).reversed())
  }
}
