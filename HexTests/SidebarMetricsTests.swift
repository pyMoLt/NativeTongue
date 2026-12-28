import XCTest

@testable import Hex

/// The sidebar edge snaps to three states: full width (resizable), icons only, closed.
final class SidebarMetricsTests: XCTestCase {
  private let metrics = FlowSidebar.Metrics(scale: 1)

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
    // A stored narrow width shows the icons only.
    XCTAssertEqual(metrics.shownWidth(Double(metrics.iconsOnly)), metrics.iconsOnly)
    // Further left than this closes the sidebar.
    XCTAssertLessThan(metrics.collapseBelow, metrics.iconsOnly)
  }
}
