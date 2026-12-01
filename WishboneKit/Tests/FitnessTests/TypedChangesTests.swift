import Testing

/// A form says that it has typed changes in one way: `holdsTypedChanges(_:as:)` in `TypedChanges.swift`. So a form
/// that asks before it closes also makes its window ask, and keeps its sheet from a swipe down. See "Closing a window"
/// in `docs/spec.md`, and "Forms and pickers" in `docs/screens/README.md`.
///
/// A form asks before it closes with a discard question, whose state is `isConfirmingDiscard`. The hosted tests open
/// the add form, Edit item and New list, and check that each makes its window ask. Edit list opens from a toolbar
/// menu, whose items SwiftUI gives only when the system shows the menu, which a hosted test can't do. So this scan
/// holds it, and every later form, to the one way.
enum TypedChangesScan {
  /// The one file that keeps a sheet from a swipe down: the form's mark.
  static let mark = Repo.module("WishboneUI") + "/TypedChanges.swift"

  static func findings(in files: [SourceFile]) -> [Finding] {
    files.flatMap { file -> [Finding] in
      var findings: [Finding] = []
      if file.path != mark {
        findings += file.findings(
          of: #"\.interactiveDismissDisabled\s*\("#, as: "keeps a sheet open with no word to its window")
      }
      let asks = file.matches(of: #"\bisConfirmingDiscard\b"#)
      if let first = asks.first, file.matches(of: #"\.holdsTypedChanges\s*\("#).isEmpty {
        findings.append(file.finding(at: first.lowerBound, "asks before it closes, and doesn't hold typed changes"))
      }
      return findings
    }
  }
}

@Suite("A form says it has typed changes in one way", .timeLimit(.minutes(1)))
struct TypedChangesTests {
  @Test("Each form that asks before it closes holds typed changes, and only the mark keeps a sheet open")
  func oneWay() throws {
    let files = try Repo.swiftFiles(under: Repo.shipped)
    #expect(files.contains { $0.path == TypedChangesScan.mark })
    // The forms that exist: the add form, Edit item, Edit list, New list, New user, and New group with Rename.
    let forms = ["AddFormScreen", "EditItemSheet", "EditListSheet", "NewListSheet", "NewUserSheet", "GroupNameSheet"]
    for form in forms {
      let path = Repo.module("WishboneUI") + "/\(form).swift"
      let file = try #require(files.first { $0.path == path })
      #expect(!file.matches(of: #"\bisConfirmingDiscard\b"#).isEmpty, "\(form) asks before it closes")
    }
    let findings = TypedChangesScan.findings(in: files)
    #expect(findings.isEmpty, "\(findings.report)")
  }

  @Test(
    "The scan catches a form that asks and holds nothing, and a sheet kept open on its own",
    arguments: [
      "@State private var isConfirmingDiscard = false",
      "content.interactiveDismissDisabled(hasChanges)",
      ".interactiveDismissDisabled (true)",
    ]
  )
  func scanCatches(source: String) {
    #expect(TypedChangesScan.findings(in: [SourceFile(path: "Planted.swift", source: source)]).count == 1)
  }

  @Test("The scan allows a form that holds its typed changes, the mark's own file, and words in comments and strings")
  func scanAllows() {
    let form = """
      @State private var isConfirmingDiscard = false
      var body: some View { Form {}.holdsTypedChanges(draft != opened, as: .changes) }
      // .interactiveDismissDisabled(true) is the mark's.
      let words = "isConfirmingDiscard"
      """
    #expect(TypedChangesScan.findings(in: [SourceFile(path: "Planted.swift", source: form)]).isEmpty)
    let mark = SourceFile(path: TypedChangesScan.mark, source: "content.interactiveDismissDisabled(holds)")
    #expect(TypedChangesScan.findings(in: [mark]).isEmpty)
  }
}
