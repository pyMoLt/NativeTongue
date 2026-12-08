import XCTest
@testable import HexCore

final class PerformanceSettingsTests: XCTestCase {
	func testOlderSettingsFileGetsPerformanceDefaults() throws {
		let data = #"{"selectedModel":"cohere-transcribe-2-8bit-mlx"}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(HexSettings.self, from: data)
		XCTAssertEqual(decoded.performance, PerformanceSettings())
		XCTAssertEqual(decoded.performance.mode, .balanced)
		XCTAssertTrue(decoded.performance.llmPromptKVCache)
		XCTAssertTrue(decoded.performance.llmFastDecode)
		XCTAssertTrue(decoded.performance.cohereFastDecode)
		XCTAssertEqual(decoded.performance.resolvedLLMFastDecodeDraftTokens(onACPower: true), 0)
		XCTAssertTrue(decoded.performance.resolvedLLMLowMemoryMode(onACPower: true))
	}

	func testPerformanceRoundTripAndTolerantDecoding() throws {
		var settings = HexSettings()
		settings.performance.mode = .autoPower
		settings.performance.asrParallelWorkers = .two
		settings.performance.llmPrefillStepSize = 1024
		let data = try JSONEncoder().encode(settings)
		XCTAssertEqual(try JSONDecoder().decode(HexSettings.self, from: data).performance, settings.performance)

		let partial = #"{"performance":{"mode":"maxSpeed","whisperGPUMel":"bogus","llmPrefillStepSize":333}}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(HexSettings.self, from: partial).performance
		XCTAssertEqual(decoded.mode, .maxSpeed)
		XCTAssertEqual(decoded.whisperGPUMel, .automatic)
		XCTAssertEqual(decoded.llmPrefillStepSize, 0)
		XCTAssertTrue(decoded.llmPromptKVCache)
	}

	func testAutoPowerFollowsPowerSource() {
		var p = PerformanceSettings()
		p.mode = .autoPower
		XCTAssertEqual(p.effectiveASRMode(onACPower: true), .maxSpeed)
		XCTAssertEqual(p.effectiveASRMode(onACPower: false), .balanced)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true), 4)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: false), 1)
		XCTAssertEqual(p.resolvedPrefillStepSize(onACPower: true), 512)
		XCTAssertEqual(p.resolvedPrefillStepSize(onACPower: false), 512)
		XCTAssertFalse(p.resolvedWhisperGPUMel(onACPower: true))
		XCTAssertFalse(p.resolvedWhisperGPUMel(onACPower: false))
		XCTAssertTrue(p.resolvedCohereFastDecode(onACPower: true))
		XCTAssertFalse(p.resolvedCohereFastDecode(onACPower: false))
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: true), 10)
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: false), 0)
		XCTAssertFalse(p.resolvedLLMLowMemoryMode(onACPower: true))
		XCTAssertTrue(p.resolvedLLMLowMemoryMode(onACPower: false))
		p.cohereFastDecode = false
		XCTAssertFalse(p.resolvedCohereFastDecode(onACPower: true))
		p.llmFastDecode = false
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: true), 0)
	}

	func testExplicitOverridesWin() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		p.llmOverride = .balanced
		p.asrParallelWorkers = .one
		p.whisperGPUMel = .disabled
		XCTAssertEqual(p.effectiveLLMMode(onACPower: true), .balanced)
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: true), 0)
		XCTAssertTrue(p.resolvedLLMLowMemoryMode(onACPower: true))
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true), 1)
		XCTAssertFalse(p.resolvedWhisperGPUMel(onACPower: true))
		p.llmPrefillStepSize = 1024
		XCTAssertEqual(p.resolvedPrefillStepSize(onACPower: false), 1024)
		p.mode = .balanced
		p.llmOverride = .maxSpeed
		XCTAssertEqual(p.effectiveLLMMode(onACPower: false), .maxSpeed)
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: false), 10)
		XCTAssertFalse(p.resolvedLLMLowMemoryMode(onACPower: false))
	}

	func testQuantizedKVCacheOnlyWhenChosen() {
		var p = PerformanceSettings()
		XCTAssertFalse(p.resolvedQuantizedKVCache(inputCharacters: 800))
		XCTAssertFalse(p.resolvedQuantizedKVCache(inputCharacters: 50_000))
		p.llmQuantizedKVCache = .enabled
		XCTAssertTrue(p.resolvedQuantizedKVCache(inputCharacters: 800))
		p.llmQuantizedKVCache = .disabled
		XCTAssertFalse(p.resolvedQuantizedKVCache(inputCharacters: 50_000))
	}
}
