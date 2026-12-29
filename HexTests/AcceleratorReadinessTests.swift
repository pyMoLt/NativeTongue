import Foundation
import LocalLLM
import XCTest

/// Gemma assistant drafters run on the vision-language build, which needs the model's processor
/// file; installs before that file was downloaded lack it, so their drafter counts as not ready.
final class AcceleratorReadinessTests: XCTestCase {
  func testProcessorFileDecidesWhetherTheVisionBuildCanLoad() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("accelerator-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let repository = "example/gemma-test"
    let folder = LLMModelInstaller.localDirectory(repository: repository, baseDirectory: base)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    XCTAssertFalse(LLMModelInstaller.hasProcessorFiles(repository: repository, baseDirectory: base))
    try Data("{}".utf8).write(to: folder.appendingPathComponent("processor_config.json"))
    XCTAssertTrue(LLMModelInstaller.hasProcessorFiles(repository: repository, baseDirectory: base))
  }
}
