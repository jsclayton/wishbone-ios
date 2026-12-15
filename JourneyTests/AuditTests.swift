import CoreGraphics
import XCTest

/// Where the audit finds the bottom bar, for its exception of content that scrolls under the bar. See
/// `Audit.bottomBarTop`. These tests launch no app.
nonisolated final class AuditTests: JourneyTestCase {
  func testTheBottomBarIsTheTabBarOrASearchFieldInTheBottomHalf() {
    let window = CGRect(x: 0, y: 0, width: 402, height: 874)
    // The frames that iOS 27.3 gave on the Add screen in its search state, on 2026-12-14.
    let tabBar = CGRect(x: 0, y: 767, width: 402, height: 107)
    let bottomSearchField = CGRect(x: 88, y: 767, width: 226, height: 79)
    let topSearchField = CGRect(x: 16, y: 110, width: 370, height: 36)
    XCTAssertEqual(Audit.bottomBarTop(tabBar: tabBar, searchField: nil, in: window), 767)
    XCTAssertEqual(Audit.bottomBarTop(tabBar: tabBar, searchField: topSearchField, in: window), 767)
    XCTAssertEqual(Audit.bottomBarTop(tabBar: nil, searchField: bottomSearchField, in: window), 767)
    // A search field in a navigation bar, at the top, is not the bottom bar, and no bar is none.
    XCTAssertNil(Audit.bottomBarTop(tabBar: nil, searchField: topSearchField, in: window))
    XCTAssertNil(Audit.bottomBarTop(tabBar: nil, searchField: nil, in: window))
  }
}
