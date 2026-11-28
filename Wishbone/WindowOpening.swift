import UIKit
import WishboneAPI
import WishboneUI

extension NewWindow {
  /// The app's Open in New Window: it asks iOS for a new window of the whole app, with the page's user activity, which
  /// the window takes as its page on top of Home. It is offered only where the system allows several windows of the
  /// app. See "Opening a window" in `docs/spec.md`.
  ///
  /// It needs `UIApplication.shared`, which the package's modules can't call, so it is in the app target.
  static var app: NewWindow {
    NewWindow(isAllowed: UIApplication.shared.supportsMultipleScenes) { activity in
      var request = UISceneSessionActivationRequest(role: .windowApplication)
      request.userActivity = activity
      UIApplication.shared.activateSceneSession(for: request) { @Sendable _ in
        // iOS refused the window, as when the system has no room for another. The person can try again, so it goes to
        // the log only.
        Log.notice(.session, "iOS didn't open a new window.")
      }
    }
  }
}
