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
		XCTAssertTrue(decoded.performance.llmUnloadSoonerInLowEnergy)
		XCTAssertTrue(decoded.performance.followSystemLowPower)
		XCTAssertTrue(decoded.performance.powerLimitEnabled)
		XCTAssertEqual(decoded.performance.powerLimitWatts, 10)
		XCTAssertTrue(decoded.performance.resolvedLLMLowMemoryMode(onACPower: true))
	}

	func testPerformanceRoundTripAndTolerantDecoding() throws {
		var settings = HexSettings()
		settings.performance.mode = .autoPower
		settings.performance.llmPrefillStepSize = 1024
		settings.performance.maxTuning.mlxCacheMB = 128
		settings.performance.llmUnloadSoonerInLowEnergy = false
		settings.performance.lowEnergyASRModel = "parakeet-ultra-coreml"
		settings.performance.liveSystemStyle = .gauges
		let data = try JSONEncoder().encode(settings)
		XCTAssertEqual(try JSONDecoder().decode(HexSettings.self, from: data).performance, settings.performance)

		let partial = #"{"performance":{"mode":"maxSpeed","whisperGPUMel":"bogus","llmPrefillStepSize":333,"powerLimitWatts":500}}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(HexSettings.self, from: partial).performance
		XCTAssertEqual(decoded.mode, .maxSpeed)
		XCTAssertFalse(decoded.resolvedWhisperGPUMel(onACPower: true))
		XCTAssertEqual(decoded.llmPrefillStepSize, 0)
		XCTAssertEqual(decoded.powerLimitWatts, 40)
	}

	func testEarlierControlsAreCarriedOverAndNoLongerWritten() throws {
		let old = #"""
		{"mode":"maxSpeed","cohereFastDecode":false,"asrParallelWorkers":4,"whisperGPUMel":"enabled","llmPromptKVCache":false,
		 "powerLimitEnabled":false,"lowEnergyTuning":{"gpuTargetWatts":15,"llmUnloadMinutes":0,"asrWorkers":2},
		 "maxTuning":{"asrWorkers":8,"llmUnloadMinutes":0}}
		"""#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(PerformanceSettings.self, from: old)
		for mode in EffectivePerformance.allCases {
			XCTAssertEqual(decoded.tuning(for: mode).fastDecode, false, "global fast decode off → every mode off")
		}
		XCTAssertTrue(decoded.powerLimitEnabled)
		XCTAssertEqual(decoded.powerLimitWatts, 15)
		XCTAssertEqual(decoded.powerLimitScope, .lowEnergyOnly)
		XCTAssertFalse(decoded.llmUnloadSoonerInLowEnergy, "Low Energy was set to never unload")
		XCTAssertFalse(decoded.resolvedWhisperGPUMel(onACPower: true))
		XCTAssertEqual(decoded.resolvedASRWorkers(onACPower: true), 4, "workers follow the mode, not the old values")
		let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
		for key in ["cohereFastDecode", "asrParallelWorkers", "whisperGPUMel", "llmPromptKVCache", "gpuTargetWatts", "llmUnloadMinutes", "asrWorkers"] {
			XCTAssertFalse(encoded.contains(key), "\(key) is no longer written")
		}
		XCTAssertEqual(try JSONDecoder().decode(PerformanceSettings.self, from: Data(encoded.utf8)), decoded)
	}

	func testGPUTargetsInSeveralModesBecomeOneLimitForAllModes() throws {
		let old = #"{"balancedTuning":{"gpuTargetWatts":20},"maxTuning":{"gpuTargetWatts":25},"lowEnergyTuning":{"gpuTargetWatts":0}}"#
		let decoded = try JSONDecoder().decode(PerformanceSettings.self, from: Data(old.utf8))
		XCTAssertTrue(decoded.powerLimitEnabled)
		XCTAssertEqual(decoded.powerLimitWatts, 20)
		XCTAssertEqual(decoded.powerLimitScope, .always)
		XCTAssertTrue(decoded.llmUnloadSoonerInLowEnergy, "no Low Energy unload value → the default")
	}

	func testUnusedChunkSettingIsDropped() throws {
		let old = #"{"performance":{"mode":"maxSpeed","llmChunkAcceleration":"batched"}}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(HexSettings.self, from: old).performance
		XCTAssertEqual(decoded.mode, .maxSpeed)
		XCTAssertTrue(decoded.maxTuning.isAutomatic)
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
		XCTAssertFalse(p.resolvedLLMLowMemoryMode(onACPower: true))
		XCTAssertTrue(p.resolvedLLMLowMemoryMode(onACPower: false))
		p.maxTuning.fastDecode = false
		XCTAssertFalse(p.resolvedCohereFastDecode(onACPower: true))

		p.autoOnAdapter = .balanced
		p.autoOnBattery = .lowEnergy
		XCTAssertEqual(p.effectiveASRMode(onACPower: true), .balanced)
		XCTAssertEqual(p.effectiveASRMode(onACPower: false), .lowEnergy)
	}

	func testExplicitOverridesWin() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		p.llmOverride = .balanced
		XCTAssertEqual(p.effectiveLLMMode(onACPower: true), .balanced)
		XCTAssertTrue(p.resolvedLLMLowMemoryMode(onACPower: true))
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true), 4, "workers follow the speech mode (Max)")
		p.llmPrefillStepSize = 1024
		XCTAssertEqual(p.resolvedPrefillStepSize(onACPower: false), 1024)
		p.mode = .balanced
		p.llmOverride = .maxSpeed
		XCTAssertEqual(p.effectiveLLMMode(onACPower: false), .maxSpeed)
		XCTAssertFalse(p.resolvedLLMLowMemoryMode(onACPower: false))
	}

	func testLowEnergyDefaults() {
		var p = PerformanceSettings()
		p.mode = .lowEnergy
		XCTAssertEqual(p.effectiveASRMode(onACPower: true), .lowEnergy)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true), 1)
		XCTAssertFalse(p.resolvedCohereFastDecode(onACPower: true))
		XCTAssertEqual(p.resolvedMLXCacheBytes(onACPower: true), 32 * 1_048_576)
		XCTAssertEqual(p.resolvedGPUTargetMilliwatts(onACPower: true), 10_000)
		XCTAssertEqual(p.resolvedLLMUnloadMinutes(onACPower: true), 2)
		XCTAssertEqual(p.resolvedPriority(onACPower: true), .low)
		XCTAssertFalse(p.resolvedOverlapFiles(onACPower: true))
		p.powerLimitEnabled = false
		XCTAssertNil(p.resolvedGPUTargetMilliwatts(onACPower: true))
		p.llmUnloadSoonerInLowEnergy = false
		XCTAssertNil(p.resolvedLLMUnloadMinutes(onACPower: true), "the memory setting alone decides")
		p.mode = .balanced
		p.llmUnloadSoonerInLowEnergy = true
		XCTAssertNil(p.resolvedLLMUnloadMinutes(onACPower: true), "only in Low Energy")
	}

	func testPowerLimitScope() {
		var p = PerformanceSettings()
		p.mode = .maxSpeed
		XCTAssertNil(p.resolvedGPUTargetMilliwatts(onACPower: true))
		p.powerLimitScope = .always
		p.powerLimitWatts = 12
		XCTAssertEqual(p.resolvedGPUTargetMilliwatts(onACPower: true), 12_000)
		p.powerLimitWatts = 1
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
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true, environment: PerformanceEnvironment(physicalMemoryGB: 128)), 6)
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true, environment: PerformanceEnvironment(physicalMemoryGB: 192, chipDies: 2)), 12)
		p.mode = .balanced
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true, environment: PerformanceEnvironment(physicalMemoryGB: 192, chipDies: 2)), 4)
		p.mode = .maxSpeed
		p.memoryClassOverride = 16
		XCTAssertEqual(p.resolvedASRWorkers(onACPower: true, environment: PerformanceEnvironment(physicalMemoryGB: 48)), 3)
	}

	func testUltraChipsCountTwoDies() {
		XCTAssertEqual(PerformanceEnvironment.dies(forChipName: "Apple M3 Ultra"), 2)
		XCTAssertEqual(PerformanceEnvironment.dies(forChipName: "Apple M5 Pro"), 1)
		XCTAssertEqual(PerformanceEnvironment.dies(forChipName: ""), 1)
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

	func testSettingsWithTheFormerPromptLookupSwitchesStillLoad() throws {
		let data = #"{"llmFastDecode":false,"balancedTuning":{"promptLookup":false,"asrWorkers":2,"mlxCacheMB":128}}"#.data(using: .utf8)!
		let decoded = try JSONDecoder().decode(PerformanceSettings.self, from: data)
		XCTAssertEqual(decoded.balancedTuning.mlxCacheMB, 128)
	}
}
