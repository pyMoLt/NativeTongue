import XCTest

@testable import Hex

/// The sidebar width follows the drag without steps; the labels fade out while it narrows,
/// below that only the icons show, and released near the edge it closes.
final class SidebarMetricsTests: XCTestCase {
  private let metrics = FlowSidebar.Metrics(scale: 1)

  func testTheStateSurvivesALargerTextSize() {
    let small = FlowSidebar.Metrics(scale: 0.9), large = FlowSidebar.Metrics(scale: 1.5)
    let wide = small.stored(small.standard * 1.2)
    XCTAssertEqual(large.shownWidth(wide), large.standard * 1.2, accuracy: 0.5)
  }

  func testStandardWidthWhenNothingIsStored() {
    XCTAssertEqual(metrics.shownWidth(0), metrics.standard)
  }

  func testIconsOnlyFromEarlierVersionsStillOpensAsIcons() {
    XCTAssertEqual(metrics.shownWidth(-1), metrics.iconsOnly)
  }

  func testTheWidthFollowsTheDragWithoutSteps() {
    // Every width between the edge and the maximum is shown as dragged; nothing snaps.
    for width in stride(from: CGFloat(0), through: metrics.maximum, by: 7) {
      XCTAssertEqual(metrics.clamped(width), width, accuracy: 0.001)
    }
    XCTAssertEqual(metrics.clamped(metrics.maximum * 2), metrics.maximum)
    XCTAssertEqual(metrics.clamped(-20), 0)
    // A released width comes back exactly.
    let width: CGFloat = 120
    XCTAssertEqual(metrics.shownWidth(metrics.stored(width)), width, accuracy: 0.5)
  }

  func testLabelsFadeThenIconsOnlyThenClose() {
    XCTAssertEqual(metrics.labelOpacity(metrics.standard), 1)
    XCTAssertEqual(metrics.labelOpacity(metrics.labelsHidden), 0)
    let halfway = (metrics.labelsHidden + metrics.labelsFull) / 2
    XCTAssertEqual(metrics.labelOpacity(halfway), 0.5, accuracy: 0.01)
    XCTAssertFalse(metrics.isCompact(metrics.labelsHidden + 1))
    XCTAssertTrue(metrics.isCompact(metrics.labelsHidden - 1))
    XCTAssertLessThan(metrics.collapseBelow, metrics.iconsOnly)
  }
}
