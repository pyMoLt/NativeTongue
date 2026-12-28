import XCTest
@testable import HexCore

final class AIGenerationSettingsTests: XCTestCase {
	func testAppDefaultIsGreedyWithPresencePenaltyOnGeneratedTokens() {
		let resolved = ModelGenerationSettings().resolved(family: .qwen, isServer: false)
		XCTAssertEqual(resolved.temperature, 0)
		XCTAssertEqual(resolved.presencePenalty, 1.5)
		XCTAssertEqual(resolved.penaltyWindow, 1_024)
		XCTAssertTrue(resolved.penaltiesOnGeneratedTokens)
		XCTAssertEqual(resolved.thinking, false)
		XCTAssertTrue(resolved.sendsSampling)
	}

	func testVendorValuesFollowTheFamily() {
		var settings = ModelGenerationSettings()
		settings.valueSet = .vendor
		XCTAssertEqual(settings.resolved(family: .qwen, isServer: false).temperature, 0.7)
		XCTAssertEqual(settings.resolved(family: .qwen, isServer: false).topK, 20)
		XCTAssertEqual(settings.resolved(family: .gemma, isServer: false).topK, 64)
		XCTAssertNil(settings.resolved(family: .gemma, isServer: false).presencePenalty)
		XCTAssertEqual(settings.resolved(family: .lfm, isServer: false).repetitionPenalty, 1.05)
		// Without a known family the app default values apply.
		XCTAssertEqual(settings.resolved(family: nil, isServer: false).temperature, 0)
	}

	func testCustomValuesAreClamped() {
		let settings = ModelGenerationSettings(valueSet: .custom, temperature: -1, topP: 3, topK: -5, minP: 2, penaltyWindow: 2)
		let resolved = settings.resolved(family: nil, isServer: false)
		XCTAssertEqual(resolved.temperature, 0)
		XCTAssertEqual(resolved.topP, 1)
		XCTAssertEqual(resolved.topK, 0)
		XCTAssertEqual(resolved.minP, 1)
		XCTAssertEqual(resolved.penaltyWindow, 16)
	}

	func testServerDefaultSendsNothingAndLeavesThinkingToTheServer() {
		let resolved = ModelGenerationSettings.serverDefault.resolved(family: .qwen, isServer: true)
		XCTAssertFalse(resolved.sendsSampling)
		XCTAssertNil(resolved.thinking)
		// A built-in model never uses the server default.
		XCTAssertTrue(ModelGenerationSettings.serverDefault.resolved(family: .qwen, isServer: false).sendsSampling)
		XCTAssertEqual(ModelGenerationSettings.serverDefault.resolved(family: .qwen, isServer: false).thinking, false)
	}

	func testExtraParametersOnlyGoToServers() {
		let settings = ModelGenerationSettings(valueSet: .custom, extraParameters: ["seed": "4"])
		XCTAssertEqual(settings.resolved(family: nil, isServer: true).extraParameters, ["seed": "4"])
		XCTAssertTrue(settings.resolved(family: nil, isServer: false).extraParameters.isEmpty)
	}

	func testFamilyDetection() {
		XCTAssertEqual(SamplingFamily.of("qwen35-0.8b-8bit"), .qwenSmall)
		XCTAssertEqual(SamplingFamily.of("mlx-community/Qwen3.5-2B-MLX-8bit"), .qwenSmall)
		XCTAssertEqual(SamplingFamily.of("qwen35-4b-nvfp4"), .qwen)
		XCTAssertEqual(SamplingFamily.of("Qwen3.5-122B-A10B"), .qwen)
		XCTAssertEqual(SamplingFamily.of("medgemma2-e4b-mxfp4"), .gemma)
		XCTAssertEqual(SamplingFamily.of("lfm25-1.2b-8bit"), .lfm)
		XCTAssertEqual(SamplingFamily.of("minicpm5-15b-a2.5b-4bit"), .miniCPM)
		XCTAssertNil(SamplingFamily.of("llama32-3b-8bit"))
	}

	func testRetryDefaults() {
		let retry = AIRetrySettings()
		XCTAssertFalse(retry.allowsRetry(for: .normalDictation))
		XCTAssertTrue(retry.allowsRetry(for: .literalDictation))
		XCTAssertTrue(retry.allowsRetry(for: .file))
	}

	func testOldEndpointSelectionBecomesTheServerSource() throws {
		let json = #"{"enabled":true,"autoModel":"local-endpoint","endpoint":{"enabled":true,"preset":"omlx","address":"http://127.0.0.1:8072","model":"m"}}"#
		let settings = try JSONDecoder().decode(PostProcessingSettings.self, from: Data(json.utf8))
		XCTAssertEqual(settings.source, .server)
		XCTAssertEqual(try JSONDecoder().decode(PostProcessingSettings.self, from: Data(#"{"enabled":true}"#.utf8)).source, .app)
	}

	func testOldThinkingSwitchMovesToTheSelectedModels() throws {
		let json = #"{"autoModel":"qwen35-4b-nvfp4","boxModel":"gemma4-e4b-4bit","allowThinking":true}"#
		let settings = try JSONDecoder().decode(PostProcessingSettings.self, from: Data(json.utf8))
		XCTAssertEqual(settings.generationSettings(forKey: "qwen35-4b-nvfp4").thinking, .on)
		XCTAssertEqual(settings.generationSettings(forKey: "gemma4-e4b-4bit").thinking, .on)
		XCTAssertEqual(settings.generationSettings(forKey: "llama32-3b-8bit").thinking, .off)
	}

	func testNewFieldsRoundTrip() throws {
		var settings = PostProcessingSettings()
		settings.source = .appleIntelligence
		settings.promptLookupModels = ["qwen35-2b-8bit"]
		settings.retry.normalDictation = true
		settings.modelSettings["server:p1:m"] = ModelGenerationSettings(valueSet: .custom, temperature: 0.3, thinking: .serverDefault, templateKwargs: ["reasoning_effort": "low"])
		let decoded = try JSONDecoder().decode(PostProcessingSettings.self, from: JSONEncoder().encode(settings))
		XCTAssertEqual(decoded, settings)
		XCTAssertEqual(decoded.generationSettings(forKey: "server:p2:x"), .serverDefault)
	}

	func testCustomizingStartsFromTheValuesInUse() {
		let vendor = ModelGenerationSettings(valueSet: .vendor).customized(family: .gemma)
		XCTAssertEqual(vendor.valueSet, .custom)
		XCTAssertEqual(vendor.temperature, 1.0)
		XCTAssertEqual(vendor.topK, 64)
		XCTAssertNil(vendor.presencePenalty)
		let app = ModelGenerationSettings(valueSet: .appDefault, thinking: .on).customized(family: .gemma)
		XCTAssertEqual(app.temperature, 0)
		XCTAssertEqual(app.presencePenalty, 1.5)
		XCTAssertEqual(app.thinking, .on)
		var own = ModelGenerationSettings(valueSet: .custom)
		own.temperature = 0.3
		XCTAssertEqual(own.customized(family: .qwen), own)
	}

	func testPairsParseAndFormat() {
		let pairs = ModelGenerationSettings.parsePairs("enable_thinking=false, reasoning_effort = low\nbroken, =x")
		XCTAssertEqual(pairs, ["enable_thinking": "false", "reasoning_effort": "low"])
		XCTAssertEqual(ModelGenerationSettings.formatPairs(pairs), "enable_thinking=false, reasoning_effort=low")
	}

	func testSavedTextDefaultsAndOlderSettings() throws {
		let defaults = HexSettings().historyText
		XCTAssertEqual(defaults.choice(for: .normal), .beforeAI)
		XCTAssertEqual(defaults.choice(for: .literal), .beforeAI)
		XCTAssertEqual(defaults.dictationBox, .asInserted)
		let older = try JSONDecoder().decode(HexSettings.self, from: Data("{}".utf8))
		XCTAssertEqual(older.historyText, defaults)
		let partial = try JSONDecoder().decode(HistoryTextSettings.self, from: Data(#"{"literalDictation":"asInserted","dictationBox":"unknown"}"#.utf8))
		XCTAssertEqual(partial.literalDictation, .asInserted)
		XCTAssertEqual(partial.dictationBox, .asInserted)
		XCTAssertEqual(partial.normalDictation, .beforeAI)
	}
}
