import Foundation
import XCTest

/// Apple Intelligence runs only with the on-device model: no server model of Foundation Models
/// and no Writing Tools in the app's own text fields.
final class AppleIntelligenceSourceTests: XCTestCase {
	private var appSources: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent() // HexCoreTests
			.deletingLastPathComponent() // Tests
			.deletingLastPathComponent() // HexCore
			.deletingLastPathComponent() // repository
			.appendingPathComponent("Hex")
	}

	private func swiftFiles() throws -> [(name: String, text: String)] {
		let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: appSources, includingPropertiesForKeys: nil))
		return try enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map {
			($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8))
		}
	}

	func testNoServerModelOfFoundationModelsIsUsed() throws {
		let files = try swiftFiles()
		XCTAssertFalse(files.isEmpty)
		for file in files {
			XCTAssertFalse(file.text.contains("PrivateCloudCompute"), "\(file.name) uses a server model")
		}
	}

	func testTheOnDeviceModelIsUsedAndWritingToolsAreOff() throws {
		let files = try swiftFiles()
		let client = try XCTUnwrap(files.first { $0.name == "AppleIntelligenceClient.swift" })
		XCTAssertTrue(client.text.contains("SystemLanguageModel("))
		for name in ["HexAppDelegate.swift", "DictationBoxPanel.swift", "StatusItemController.swift"] {
			let file = try XCTUnwrap(files.first { $0.name == name })
			XCTAssertTrue(file.text.contains(".writingToolsBehavior(.disabled)"), "\(name) offers Writing Tools")
		}
		let editor = try XCTUnwrap(files.first { $0.name == "BoxTextEditor.swift" })
		XCTAssertTrue(editor.text.contains("writingToolsBehavior = .none"))
	}
}
