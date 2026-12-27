import HexCore
import XCTest
@testable import Hex

/// Catalog drafters (model card → Acceleration): offered only where measured, off by default.
final class LLMAcceleratorTests: XCTestCase {
  func testBundledDraftersAreComplete() {
    let accelerated = LLMModelCatalog.bundled.filter { $0.accelerator != nil }
    XCTAssertFalse(accelerated.isEmpty)
    for model in accelerated {
      let accelerator = model.accelerator!
      XCTAssertEqual(accelerator.revision.count, 40, model.id)
      XCTAssertGreaterThanOrEqual(accelerator.blockSize, 2, model.id)
      XCTAssertGreaterThan(accelerator.ramGB, 0, model.id)
      XCTAssertTrue((1 ... 3).contains(accelerator.gain), model.id)
    }
  }

  func testAccelerationIsOffByDefaultAndFollowsTheSetting() throws {
    let model = try XCTUnwrap(LLMModelCatalog.bundled.first { $0.accelerator != nil })
    var settings = PostProcessingSettings()
    XCTAssertFalse(LLMModelCatalog.isAccelerated(model, settings: settings))
    settings.acceleratedModels = [model.id]
    XCTAssertTrue(LLMModelCatalog.isAccelerated(model, settings: settings))
    let plain = try XCTUnwrap(LLMModelCatalog.bundled.first { $0.accelerator == nil })
    settings.acceleratedModels.append(plain.id)
    XCTAssertFalse(LLMModelCatalog.isAccelerated(plain, settings: settings))
  }
}
