import XCTest
@testable import HexCore

final class DictationBoxSettingsTests: XCTestCase {
	func testOlderSettingsFileGetsDictationBoxDefaults() throws {
		let data = #"{"selectedModel":"cohere-transcribe-2-8bit-mlx"}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(HexSettings.self, from: data)
		XCTAssertEqual(decoded.dictationBoxConfig, DictationBoxConfig())
		XCTAssertEqual(decoded.dictationBoxConfig.buttonLabels, .iconsOnly)
		XCTAssertEqual(decoded.dictationBoxConfig.windowBehavior, .alwaysOnTop)
		XCTAssertEqual(decoded.dictationBoxConfig.confirmKey, .commandReturn)
		XCTAssertEqual(decoded.dictationBoxConfig.escapeBehavior, .closeEmptyOrPrompt)
		XCTAssertFalse(decoded.dictationBoxConfig.copyClosesBox)
		XCTAssertTrue(decoded.dictationBoxConfig.toolbar.showFormattingBar)
	}

	func testDictationBoxConfigRoundTripAndTolerantDecoding() throws {
		var settings = HexSettings()
		settings.dictationBoxConfig.buttonLabels = .iconsAndLabels
		settings.dictationBoxConfig.windowBehavior = .normalWindow
		settings.dictationBoxConfig.confirmKey = .returnKey
		settings.dictationBoxConfig.escapeBehavior = .popoversOnly
		settings.dictationBoxConfig.copyClosesBox = true
		settings.dictationBoxConfig.toolbar.showFormattingBar = false
		settings.dictationBoxConfig.toolbar.showFontControls = false
		let data = try JSONEncoder().encode(settings)
		let decoded = try JSONDecoder().decode(HexSettings.self, from: data)
		XCTAssertEqual(decoded.dictationBoxConfig, settings.dictationBoxConfig)

		let bogus = #"{"dictationBoxConfig":{"buttonLabels":"invalid","confirmKey":"returnKey","toolbar":{"showFormattingBar":false}}}"#.data(using: .utf8)!
		let partial = try JSONDecoder().decode(HexSettings.self, from: bogus).dictationBoxConfig
		XCTAssertEqual(partial.buttonLabels, .iconsOnly)
		XCTAssertEqual(partial.confirmKey, .returnKey)
		XCTAssertFalse(partial.toolbar.showFormattingBar)
		XCTAssertTrue(partial.toolbar.showWordCount)
	}
}
