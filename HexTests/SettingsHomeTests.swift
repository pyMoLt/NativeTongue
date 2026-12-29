import HexCore
import XCTest

@testable import Hex

/// Every stored setting has exactly one home page (or is marked internal), and a mirror is
/// never its own home, so the interface shows each setting in one place plus listed mirrors.
final class SettingsHomeTests: XCTestCase {
  func testEveryStoredSettingHasAHome() {
    let stored = Set(Mirror(reflecting: HexSettings()).children.compactMap(\.label))
    let listed = Set(SettingsHome.entries.keys)
    XCTAssertEqual(stored.subtracting(listed), [], "stored but without a home in SettingsHome")
    XCTAssertEqual(listed.subtracting(stored), [], "listed but not stored")
  }

  func testAMirrorIsNeverTheHome() {
    for (key, entry) in SettingsHome.entries {
      XCTAssertFalse(entry.mirrors.contains(entry.home), "\(key) lists its home as a mirror")
      XCTAssertEqual(entry.mirrors.count, Set(entry.mirrors).count, "\(key) lists a mirror twice")
      if entry.home == .internal { XCTAssertTrue(entry.mirrors.isEmpty, "\(key) is internal but shown") }
    }
  }
}
