import HexCore
import XCTest

@testable import Hex

/// Only translating styles may answer in another language; "Never translate" in a style's
/// instruction does not make it one.
final class TranslateDetectionTests: XCTestCase {
  func testOnlyTheTranslateStyleTranslates() {
    for style in AIStyleCatalog.builtIns {
      XCTAssertEqual(LLMHost.translates(style), style.id == AIStyleCatalog.translateID, style.id)
    }
  }

  func testCustomStylesThatTranslateAreRecognised() {
    var style = AIStyleCatalog.clean
    style.id = "custom"
    style.instruction = "Übersetze den Text ins Französische."
    XCTAssertTrue(LLMHost.translates(style))
    style.instruction = "Fasse den Text zusammen. Nicht übersetzen."
    XCTAssertFalse(LLMHost.translates(style))
  }
}
