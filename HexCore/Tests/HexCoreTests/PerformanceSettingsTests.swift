import XCTest
@testable import HexCore

final class PerformanceSettingsTests: XCTestCase {
	private var savedEnvironment = PerformanceEnvironment()

	override func setUp() {
		super.setUp()
		savedEnvironment = PerformanceEnvironment.current
		PerformanceEnvironment.current = PerformanceEnvironment(physicalMemoryGB: 48)
	}

	override func tearDown() {
		PerformanceEnvironment.current = savedEnvironment
		super.tearDown()
	}

	func testOlderSettingsFileGetsPerformanceDefaults() throws {
		let data = #"{"selectedModel":"cohere-transcribe-2-8bit-mlx"}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(HexSettings.self, from: data)
		XCTAssertEqual(decoded.performance, PerformanceSettings())
		XCTAssertEqual(decoded.performance.mode, .balanced)
		XCTAssertTrue(decoded.performance.llmPromptKVCache)
		XCTAssertTrue(decoded.performance.llmFastDecode)
		XCTAssertTrue(decoded.performance.cohereFastDecode)
		XCTAssertTrue(decoded.performance.followSystemLowPower)
		XCTAssertTrue(decoded.performance.powerLimitEnabled)
		XCTAssertEqual(decoded.performance.powerLimitWatts, 10)
		// Prompt lookup runs in every mode.
		XCTAssertEqual(decoded.performance.resolvedLLMFastDecodeDraftTokens(onACPower: true), 10)
		XCTAssertTrue(decoded.performance.resolvedLLMLowMemoryMode(onACPower: true))
	}

	func testPerformanceRoundTripAndTolerantDecoding() throws {
		var settings = HexSettings()
		settings.performance.mode = .autoPower
		settings.performance.asrParallelWorkers = .two
		settings.performance.llmPrefillStepSize = 1024
		settings.performance.maxTuning.asrWorkers = 6
		settings.performance.lowEnergyASRModel = "parakeet-ultra-coreml"
		settings.performance.liveSystemStyle = .gauges
		let data = try JSONEncoder().encode(settings)
		XCTAssertEqual(try JSONDecoder().decode(HexSettings.self, from: data).performance, settings.performance)

		let partial = #"{"performance":{"mode":"maxSpeed","whisperGPUMel":"bogus","llmPrefillStepSize":333,"powerLimitWatts":500}}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(HexSettings.self, from: partial).performance
		XCTAssertEqual(decoded.mode, .maxSpeed)
		XCTAssertEqual(decoded.whisperGPUMel, .automatic)
		XCTAssertEqual(decoded.llmPrefillStepSize, 0)
		XCTAssertEqual(decoded.powerLimitWatts, 40)
		XCTAssertTrue(decoded.llmPromptKVCache)
	}

	func testUnusedChunkSettingCarriesOverAsBatchedChunks() throws {
		let old = #"{"performance":{"mode":"maxSpeed","llmChunkAcceleration":"batched"}}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(HexSettings.self, from: old).performance
		XCTAssertEqual(decoded.maxTuning.batchedChunks, true)
		let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
		XCTAssertFalse(encoded.contains("llmChunkAcceleration"))
	}

	func testAutoPowerFollowsPowerSource() {
		var p = PerformanceSettings()
		p.mode = .autoPower
		XCTAssertEqual(p.effectiveASRMode(onACPower: true), .maxSpeed)
		XCTAssertEqual(p.effectiveASRMode(onACPower: false), .balanced)
		XCTAssertEqual(p.resolution(onACPower: true).reason, .powerAdapter)
		XCTAssertEqual(p.resolution(onACPower: false).reason, .battery)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true), 4)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: false), 2)
		XCTAssertEqual(p.resolvedPrefillStepSize(onACPower: true), 512)
		XCTAssertEqual(p.resolvedPrefillStepSize(onACPower: false), 512)
		XCTAssertFalse(p.resolvedWhisperGPUMel(onACPower: true))
		XCTAssertFalse(p.resolvedWhisperGPUMel(onACPower: false))
		XCTAssertTrue(p.resolvedCohereFastDecode(onACPower: true))
		XCTAssertTrue(p.resolvedCohereFastDecode(onACPower: false))
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: true), 10)
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: false), 10)
		XCTAssertFalse(p.resolvedLLMLowMemoryMode(onACPower: true))
		XCTAssertTrue(p.resolvedLLMLowMemoryMode(onACPower: false))
		p.cohereFastDecode = false
		XCTAssertFalse(p.resolvedCohereFastDecode(onACPower: true))
		p.llmFastDecode = false
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: true), 0)

		p.autoOnAdapter = .balanced
		p.autoOnBattery = .lowEnergy
		XCTAssertEqual(p.effectiveASRMode(onACPower: true), .balanced)
		XCTAssertEqual(p.effectiveASRMode(onACPower: false), .lowEnergy)
	}

	func testExplicitOverridesWin() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		p.llmOverride = .balanced
		p.asrParallelWorkers = .one
		p.whisperGPUMel = .disabled
		XCTAssertEqual(p.effectiveLLMMode(onACPower: true), .balanced)
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: true), 10)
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
		p.balancedTuning.promptLookup = false
		p.llmOverride = .followGlobal
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: false), 0)
	}

	func testLowEnergyDefaults() {
		var p = PerformanceSettings()
		p.mode = .lowEnergy
		XCTAssertEqual(p.effectiveASRMode(onACPower: true), .lowEnergy)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true), 1)
		XCTAssertFalse(p.resolvedCohereFastDecode(onACPower: true))
		XCTAssertEqual(p.resolvedLLMFastDecodeDraftTokens(onACPower: true), 10)
		XCTAssertEqual(p.resolvedMLXCacheBytes(onACPower: true), 32 * 1_048_576)
		XCTAssertEqual(p.resolvedGPUTargetMilliwatts(onACPower: true), 10_000)
		XCTAssertEqual(p.resolvedLLMUnloadMinutes(onACPower: true), 2)
		XCTAssertEqual(p.resolvedPriority(onACPower: true), .low)
		XCTAssertFalse(p.resolvedOverlapFiles(onACPower: true))
		p.powerLimitEnabled = false
		XCTAssertNil(p.resolvedGPUTargetMilliwatts(onACPower: true))
		p.lowEnergyTuning.gpuTargetWatts = 15
		XCTAssertEqual(p.resolvedGPUTargetMilliwatts(onACPower: true), 15_000)
	}

	func testPowerLimitScope() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		XCTAssertNil(p.resolvedGPUTargetMilliwatts(onACPower: true))
		p.powerLimitScope = .always
		p.powerLimitWatts = 12
		XCTAssertEqual(p.resolvedGPUTargetMilliwatts(onACPower: true), 12_000)
		p.maxTuning.gpuTargetWatts = 0
		XCTAssertNil(p.resolvedGPUTargetMilliwatts(onACPower: true))
		p.powerLimitWatts = 1
		p.maxTuning.gpuTargetWatts = nil
		XCTAssertEqual(p.resolvedGPUTargetMilliwatts(onACPower: true), 5_000)
	}

	func testSystemLowPowerModeSwitchesToLowEnergy() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		let lowPower = PerformanceEnvironment(systemLowPower: true, physicalMemoryGB: 48)
		XCTAssertEqual(p.resolution(onACPower: true, environment: lowPower), PerformanceResolution(mode: .lowEnergy, reason: .systemLowPower))
		var ignored = lowPower
		ignored.ignoresSystemLowPower = true
		XCTAssertEqual(p.resolution(onACPower: true, environment: ignored).mode, .maxSpeed)
		p.followSystemLowPower = false
		XCTAssertEqual(p.resolution(onACPower: true, environment: lowPower).mode, .maxSpeed)

		p.followSystemLowPower = true
		PerformanceEnvironment.current = lowPower
		XCTAssertEqual(p.effectiveASRMode(onACPower: true), .lowEnergy)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true), 1)
	}

	func testHeatStepsDown() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		let serious = PerformanceEnvironment(thermal: .serious, physicalMemoryGB: 48)
		let critical = PerformanceEnvironment(thermal: .critical, physicalMemoryGB: 48)
		XCTAssertEqual(p.resolution(onACPower: true, environment: serious), PerformanceResolution(mode: .balanced, reason: .heat))
		XCTAssertEqual(p.resolution(onACPower: true, environment: critical), PerformanceResolution(mode: .lowEnergy, reason: .heat))
		p.mode = .balanced
		XCTAssertEqual(p.resolution(onACPower: true, environment: serious).mode, .lowEnergy)
		p.stepDownWhenHot = false
		XCTAssertEqual(p.resolution(onACPower: true, environment: critical).mode, .balanced)
	}

	func testMaxWorkersFollowMemoryClass() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true, environment: PerformanceEnvironment(physicalMemoryGB: 8)), 2)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true, environment: PerformanceEnvironment(physicalMemoryGB: 18)), 3)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true, environment: PerformanceEnvironment(physicalMemoryGB: 48)), 4)
		p.memoryClassOverride = 16
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true, environment: PerformanceEnvironment(physicalMemoryGB: 48)), 3)
		p.maxTuning.asrWorkers = 8
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true), 8)
	}

	func testWiredMemoryOnlyInMaxOnLargeMacs() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		let weights = 6 * 1_073_741_824
		XCTAssertEqual(p.resolvedWiredBytes(onACPower: true, activeWeightsBytes: weights, environment: PerformanceEnvironment(physicalMemoryGB: 48)), weights)
		XCTAssertNil(p.resolvedWiredBytes(onACPower: true, activeWeightsBytes: weights, environment: PerformanceEnvironment(physicalMemoryGB: 16)))
		p.maxTuning.wiredMemoryGB = 0
		XCTAssertNil(p.resolvedWiredBytes(onACPower: true, activeWeightsBytes: weights, environment: PerformanceEnvironment(physicalMemoryGB: 48)))
		p.mode = .balanced
		p.balancedTuning.wiredMemoryGB = 2
		XCTAssertEqual(p.resolvedWiredBytes(onACPower: true, activeWeightsBytes: weights), 2 * 1_073_741_824)
	}

	func testMemoryClassMapping() {
		XCTAssertEqual(PerformanceEnvironment.memoryClass(forPhysicalGB: 8), 8)
		XCTAssertEqual(PerformanceEnvironment.memoryClass(forPhysicalGB: 18), 16)
		XCTAssertEqual(PerformanceEnvironment.memoryClass(forPhysicalGB: 24), 24)
		XCTAssertEqual(PerformanceEnvironment.memoryClass(forPhysicalGB: 36), 32)
		XCTAssertEqual(PerformanceEnvironment.memoryClass(forPhysicalGB: 48), 48)
		XCTAssertEqual(PerformanceEnvironment.memoryClass(forPhysicalGB: 128), 64)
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
