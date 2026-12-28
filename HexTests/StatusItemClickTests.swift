@testable import Hex
import XCTest

/// Menu bar icon: an open settings window comes to the front instead of the menu panel.
final class StatusItemClickTests: XCTestCase {
  func testVisibleWindowComesForwardInsteadOfThePanel() {
    XCTAssertTrue(StatusItemController.bringsWindowForward(panelShown: false, windowVisible: true, windowMinimized: false))
  }

  func testWithoutAVisibleWindowThePanelOpens() {
    XCTAssertFalse(StatusItemController.bringsWindowForward(panelShown: false, windowVisible: false, windowMinimized: false))
    XCTAssertFalse(StatusItemController.bringsWindowForward(panelShown: false, windowVisible: true, windowMinimized: true))
  }

  func testAnOpenPanelClosesOnTheNextClick() {
    XCTAssertFalse(StatusItemController.bringsWindowForward(panelShown: true, windowVisible: true, windowMinimized: false))
  }
}
