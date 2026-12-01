import SwiftUI
import UIKit
import WishboneUI

extension View {
  /// The window's closing confirmation: the window asks before it closes while one of its forms holds typed changes
  /// that are not saved, and every other window closes at once. See "Closing a window" in `docs/spec.md`.
  ///
  /// Each window gets its own forms (`UnsavedForms`), which the forms of `WishboneUI` tell. The question is the
  /// system's own confirmation of the window scene (`closureConfirmation`), with Discard, which closes the window
  /// and keeps nothing, and Keep editing. It needs the window scene, so it is in the app target.
  func asksBeforeClosing() -> some View {
    modifier(AsksBeforeClosing())
  }
}

private struct AsksBeforeClosing: ViewModifier {
  @State private var forms = UnsavedForms()

  func body(content: Content) -> some View {
    content
      .environment(forms)
      .background {
        ClosureConfirmation(question: forms.closingQuestion)
          .accessibilityHidden(true)
      }
  }
}

/// Gives the window scene of the view's window the question, or takes it away.
private struct ClosureConfirmation: UIViewRepresentable {
  let question: ClosingQuestion?

  func makeUIView(context: Context) -> SceneView {
    SceneView()
  }

  func updateUIView(_ view: SceneView, context: Context) {
    view.question = question
  }

  final class SceneView: UIView {
    var question: ClosingQuestion? {
      didSet {
        if question != oldValue { confirm() }
      }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      confirm()
    }

    /// Sets the scene's confirmation from the question. Discard takes the place of the system's Close, and Keep
    /// editing the place of its Cancel.
    private func confirm() {
      guard let scene = window?.windowScene else { return }
      scene.closureConfirmation = question.map { question in
        UISceneClosureConfirmation(
          title: question.title, message: nil,
          actions: [
            UIAlertAction(title: question.discard, style: .destructive),
            UIAlertAction(title: question.keepEditing, style: .cancel),
          ])
      }
    }
  }
}
