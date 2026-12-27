import HexCore
import XCTest

@testable import Hex

/// Every persisted performance setting has exactly one control group on the Performance page,
/// so a setting cannot be added without a way to change it.
final class PerformanceSettingsMirrorTests: XCTestCase {
  func testEveryPerformanceSettingHasExactlyOneControlGroup() {
    let stored = Set(Mirror(reflecting: PerformanceSettings()).children.compactMap(\.label))
    let listed = PerformancePageView.settingsBuckets.flatMap(\.fields)
    XCTAssertEqual(listed.count, Set(listed).count, "a setting is listed in more than one group")
    XCTAssertEqual(Set(listed).subtracting(stored), [], "listed but not stored")
    XCTAssertEqual(stored.subtracting(listed), [], "stored but without a control group")
  }
}
