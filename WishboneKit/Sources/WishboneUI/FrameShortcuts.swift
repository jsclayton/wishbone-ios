import SwiftUI

// The keyboard's shortcuts behind the tabs: Command-N, Command-1, Command-2, Command-3, Command-R and Command-comma.
// See "Keyboard shortcuts" in `docs/screens/README.md`, and Actions in `docs/screens/tabs-and-sidebar.md`.
//
// **They are the frame's.** Only the tab frame has them, so the signed-out screen, a version block and the profile
// gate, which show in its place, have none. Each repeats an action that has a button or a tab too: the plus, a tab,
// pull to refresh, and the avatar.
//
// **They are the window's.** Each is a key command of the window's own views, which iOS finds from what has the
// keyboard. So they work with any hardware keyboard, by what the window allows and never by device, and each shows
// in the system's list of shortcuts with its action's words.
//
// **Nothing covers the tabs.** While a sheet or an alert shows over the frame, a shortcut does nothing: it would
// change what is behind the sheet. Return and Escape are the sheet's own.

/// A shortcut of the frame, and its key. Each is the key with Command.
enum FrameShortcut: CaseIterable {
  /// Add item: the Add screen, with its field ready. The plus does the same.
  case addItem
  case home
  case lists
  case gifts

  /// Sync now, as pull to refresh does.
  case syncNow

  /// Settings, as the avatar does.
  case settings

  var key: KeyEquivalent {
    switch self {
    case .addItem: "n"
    case .home: "1"
    case .lists: "2"
    case .gifts: "3"
    case .syncNow: "r"
    case .settings: ","
    }
  }

  /// The words in the system's list of shortcuts: the action's own.
  ///
  /// **Provisional.** "Sync now" is a draft.
  var words: Text {
    switch self {
    case .addItem: Text("Add item", bundle: #bundle)
    case .home: Text("Home", bundle: #bundle)
    case .lists: Text("Lists", bundle: #bundle)
    case .gifts: Text("Gifts", bundle: #bundle)
    case .syncNow: Text("Sync now", bundle: #bundle)
    case .settings: Text("Settings", bundle: #bundle)
    }
  }
}

/// The frame's shortcuts, as buttons that show nothing and that VoiceOver never reads: only their keys reach them.
/// Each action has its own button or tab on the screen. `perform` does the shortcut's action.
///
/// iOS finds a key's command from what has the keyboard. While a sheet shows over the frame, that is the sheet, and
/// SwiftUI performs the key's action there, where no such button is. A field behind the sheet can still have the
/// keyboard, such as the Add screen's, which takes it back by itself: then the key reaches the frame, and `perform`
/// doesn't run.
struct FrameShortcutKeys: View {
  let perform: (FrameShortcut) -> Void

  /// The frame's own view in UIKit.
  @State private var frame = FrameView()

  var body: some View {
    ZStack {
      ForEach(FrameShortcut.allCases, id: \.self) { shortcut in
        Button {
          guard !frame.isCovered else { return }
          perform(shortcut)
        } label: {
          shortcut.words
        }
        .keyboardShortcut(shortcut.key, modifiers: .command)
      }
    }
    .frame(width: 0, height: 0)
    .hidden()
    #if os(iOS)
      .background { FrameViewProbe(frame: frame) }
    #endif
  }
}

/// The frame's view in UIKit: whether something covers it, and where the keyboard is.
@MainActor
final class FrameView {
  #if os(iOS)
    fileprivate weak var view: UIView?
  #endif

  /// Whether the window presents something over the frame: a sheet, or an alert. The Add screen's field presents
  /// nothing, in a narrow window and in a wide one.
  var isCovered: Bool {
    #if os(iOS)
      view?.window?.rootViewController?.presentedViewController != nil
    #else
      false
    #endif
  }
}

#if os(iOS)
  /// A view with no size in the frame, which hands its UIKit view to the frame's `FrameView`.
  private struct FrameViewProbe: UIViewRepresentable {
    let frame: FrameView

    func makeUIView(context: Context) -> UIView {
      let view = UIView()
      view.isUserInteractionEnabled = false
      view.isAccessibilityElement = false
      frame.view = view
      return view
    }

    func updateUIView(_ view: UIView, context: Context) {
      frame.view = view
    }
  }
#endif

extension View {
  /// A sheet that takes the keyboard when it shows: from a field behind it, such as the Add screen's, which keeps it
  /// under a sheet, or from nothing. So every key starts in the sheet, and Escape reaches its Cancel or Done. The
  /// sheet's own fields take the keyboard as they are tapped. A sheet whose field takes it as the sheet opens, such as
  /// the Add screen's, needs none. It never takes the keyboard from a view of the sheet itself, such as its field.
  func takesTheKeyboard() -> some View {
    #if os(iOS)
      background { KeyboardTaker() }
    #else
      self
    #endif
  }
}

#if os(iOS)
  /// A view with no size that takes the keyboard when it comes into a window, only when nothing in its sheet has it.
  ///
  /// SwiftUI can host the sheet's views again while it shows, as when the size class or the sheet's height changes,
  /// and the view then comes into the window again. A field of the sheet may have the keyboard then, mid-word, and
  /// keeps it.
  private struct KeyboardTaker: UIViewRepresentable {
    func makeUIView(context: Context) -> TakerView {
      TakerView()
    }

    func updateUIView(_ view: TakerView, context: Context) {}

    final class TakerView: UIView {
      override var canBecomeFirstResponder: Bool { true }

      override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        // After the sheet's own views are in the window, so the keys find its commands, and a field that takes the
        // keyboard as the sheet opens has it.
        Task { @MainActor [weak self] in
          guard let self, self.window != nil, !self.sheetHasTheKeyboard else { return }
          _ = self.becomeFirstResponder()
        }
      }

      /// Whether a view in the sheet, such as one of its fields, has the keyboard.
      var sheetHasTheKeyboard: Bool {
        guard let sheet else { return false }
        return Self.hasFirstResponder(in: sheet)
      }

      /// The sheet's view: the view of the outermost view controller that holds this view.
      private var sheet: UIView? {
        var responder: UIResponder? = next
        while let next = responder, !(next is UIViewController) { responder = next.next }
        var controller = responder as? UIViewController
        while let parent = controller?.parent { controller = parent }
        return controller?.view
      }

      private static func hasFirstResponder(in view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains(where: hasFirstResponder(in:))
      }
    }
  }
#endif
