import XCTest

@testable import Hex

/// The sidebar edge snaps to three states: full width (resizable), icons only, closed.
final class SidebarMetricsTests: XCTestCase {
  private let metrics = FlowSidebar.Metrics(scale: 1)

  func testTheStateSurvivesALargerTextSize() {
    let small = FlowSidebar.Metrics(scale: 0.9), large = FlowSidebar.Metrics(scale: 1.5)
    let wide = small.stored(small.standard * 1.2)
    XCTAssertEqual(large.shownWidth(wide), large.standard * 1.2, accuracy: 0.5)
    XCTAssertEqual(large.shownWidth(small.stored(small.iconsOnly)), large.iconsOnly)
  }

  func testStandardWidthWhenNothingIsStored() {
    XCTAssertEqual(metrics.shownWidth(0), metrics.standard)
  }

  func testDraggingSnapsToFullIconsOrClosed() {
    // Wider than the text minimum: the width follows the drag, up to the maximum.
    XCTAssertEqual(metrics.snapped(metrics.standard * 1.2), metrics.standard * 1.2, accuracy: 0.5)
    XCTAssertEqual(metrics.snapped(metrics.standard * 3), metrics.maximum)
    // Between icons and the text minimum: the nearer of the two.
    XCTAssertEqual(metrics.snapped(metrics.minimum - 5), metrics.minimum)
    XCTAssertEqual(metrics.snapped(metrics.iconsOnly + 5), metrics.iconsOnly)
    // Icons only is stored as a negative value; a width as a share of the standard width.
    XCTAssertEqual(metrics.shownWidth(metrics.stored(metrics.iconsOnly)), metrics.iconsOnly)
    XCTAssertEqual(metrics.shownWidth(metrics.stored(metrics.standard * 1.3)), metrics.standard * 1.3, accuracy: 0.5)
    // Further left than this closes the sidebar.
    XCTAssertLessThan(metrics.collapseBelow, metrics.iconsOnly)
  }
}
