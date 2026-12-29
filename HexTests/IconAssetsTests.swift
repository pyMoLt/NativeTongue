import AppKit
import HexCore
import XCTest

@testable import Hex

/// Every icon choice has its images in the app: the app icons, and all four states of each
/// menu bar set as template images.
final class IconAssetsTests: XCTestCase {
  func testEveryMenuBarSetHasAllFourStates() {
    for choice in MenuBarIconChoice.allCases {
      for state in MenuBarIconChoice.State.allCases {
        let name = choice.assetName(state)
        XCTAssertNotNil(NSImage(named: name), "\(name) is missing")
      }
    }
  }

  func testEveryAppIconChoiceHasAnImage() {
    for choice in AppIconChoice.allCases {
      guard let name = choice.assetName else { continue }
      let image = NSImage(named: name)
      XCTAssertNotNil(image, "\(name) is missing")
      XCTAssertEqual(image?.size.width ?? 0, image?.size.height ?? 1, "\(name) is square")
    }
  }
}
