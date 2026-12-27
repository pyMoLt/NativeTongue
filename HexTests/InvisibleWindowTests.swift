import AppKit
import XCTest
@testable import Hex

/// The recording indicator panel sits at the top centre of the screen with the mouse.
final class InvisibleWindowTests: XCTestCase {
  func testPanelIsTopCentredOnTheScreen() {
    let main = NSRect(x: 0, y: 0, width: 1_512, height: 982)
    let frame = InvisibleWindow.frame(on: main)
    XCTAssertEqual(frame.midX, main.midX)
    XCTAssertEqual(frame.maxY, main.maxY)
    XCTAssertEqual(frame.size, InvisibleWindow.panelSize)
  }

  func testPanelFollowsASecondScreenLeftOfTheMainScreen() {
    let left = NSRect(x: -2_560, y: 120, width: 2_560, height: 1_440)
    let frame = InvisibleWindow.frame(on: left)
    XCTAssertEqual(frame.midX, left.midX)
    XCTAssertEqual(frame.maxY, left.maxY)
    XCTAssertTrue(left.contains(frame))
  }
}
