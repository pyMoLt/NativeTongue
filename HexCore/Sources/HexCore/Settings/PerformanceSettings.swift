import Foundation

/// Global speed profile for dictation and AI post-processing (Overview and Performance page).
public enum PerformanceMode: String, Codable, CaseIterable, Equatable, Sendable {
	/// Lowest energy: one worker, efficient cores, optional GPU power limit.
	case lowEnergy
	/// Default: fast at the best performance per watt.
	case balanced
	/// Maximum speed for speech recognition and AI post-processing.
	case maxSpeed
	/// Follows the power source rules (`autoOnAdapter`, `autoOnBattery`).
	case autoPower

	public var displayName: String {
		switch self {
		case .lowEnergy: "Low Energy"
		case .balanced: "Balanced"
		case .maxSpeed: "Max"
		case .autoPower: "Auto"
		}
	}
}

/// The profile that is actually in effect once Auto, macOS Low Power Mode and heat are resolved.
public enum EffectivePerformance: String, Codable, CaseIterable, Equatable, Sendable {
	case lowEnergy
	case balanced
	case maxSpeed

	public var displayName: String {
		switch self {
		case .lowEnergy: "Low Energy"
		case .balanced: "Balanced"
		case .maxSpeed: "Max"
		}
	}

	/// One step towards lower power.
	var steppedDown: EffectivePerformance {
		switch self {
		case .maxSpeed: .balanced
		case .balanced, .lowEnergy: .lowEnergy
		}
	}
}

/// AI post-processing may run with its own profile.
public enum LLMPerformanceOverride: String, Codable, CaseIterable, Equatable, Sendable {
	case followGlobal
	case lowEnergy
	case balanced
	case maxSpeed

	public var displayName: String {
		switch self {
		case .followGlobal: "Follow"
		case .lowEnergy: "Low"
		case .balanced: "Balanced"
		case .maxSpeed: "Max"
		}
	}
}

/// Parallel workers for long recordings and files.
public enum TriStatePreference: String, Codable, CaseIterable, Equatable, Sendable {
	case automatic
	case enabled
	case disabled
}

/// How the live system values are drawn (Overview and Performance page).
public enum LiveSystemStyle: String, Codable, CaseIterable, Equatable, Sendable {
	case timeline
	case gauges
}

/// Where the power limit applies.
public enum PowerLimitScope: String, Codable, CaseIterable, Equatable, Sendable {
	case lowEnergyOnly
	case always
}

/// Per-mode overrides from Performance → Advanced. `nil` means automatic (from mode and Mac).
public struct ModeTuning: Codable, Equatable, Sendable {
	/// MLX speech engines prepare the next token while the current one is read.
	public var fastDecode: Bool?
	/// Files: speaker separation runs next to the transcription.
	public var overlapFiles: Bool?
	/// MLX buffer cache limit in MB.
	public var mlxCacheMB: Int?

	public init() {}

	/// Allowed MLX cache sizes in the picker (MB).
	public static let mlxCacheOptions = [32, 64, 128, 256, 512]

	public var isAutomatic: Bool { self == ModeTuning() }
}

/// Per-mode values found in older settings files. They are read once and never written:
/// worker counts follow the mode, the GPU target maps to the power limit, and the text-model
/// unload delay maps to `llmUnloadSoonerInLowEnergy`.
private struct LegacyModeTuning: Decodable {
	var gpuTargetWatts: Int?
	var llmUnloadMinutes: Int?
}

/// Speed settings. Every field decodes with a default, so older settings files stay valid.
public struct PerformanceSettings: Codable, Equatable, Sendable {
	public var mode: PerformanceMode = .balanced
	/// Auto: mode on the power adapter and on battery.
	public var autoOnAdapter: EffectivePerformance = .maxSpeed
	public var autoOnBattery: EffectivePerformance = .balanced
	/// macOS Low Power Mode switches to Low Energy.
	public var followSystemLowPower = true
	/// Serious heat steps down one mode, critical heat switches to Low Energy.
	public var stepDownWhenHot = true

	public var llmOverride: LLMPerformanceOverride = .followGlobal
	/// Low Energy unloads the local text model two minutes after its last job, unless the
	/// memory setting is stricter (unload after each task).
	public var llmUnloadSoonerInLowEnergy = true
	/// 0 = automatic (512).
	public var llmPrefillStepSize = 0
	public var llmQuantizedKVCache: TriStatePreference = .automatic

	/// Power limit (GPU power target where the Mac supports it).
	public var powerLimitEnabled = true
	public var powerLimitWatts = 10
	public var powerLimitScope: PowerLimitScope = .lowEnergyOnly

	/// Speech model used in Low Energy (nil = the usual model). Only offered, never set automatically.
	public var lowEnergyASRModel: String?
	public var liveSystemStyle: LiveSystemStyle = .timeline
	/// Memory class in GB (nil = detected).
	public var memoryClassOverride: Int?

	public var lowEnergyTuning = ModeTuning()
	public var balancedTuning = ModeTuning()
	public var maxTuning = ModeTuning()

	/// Speed benchmarks only: a fixed worker count to compare against the mode's choice.
	nonisolated(unsafe) public static var benchmarkWorkerOverride: Int?

	/// Allowed explicit prefill step sizes (0 = automatic).
	public static let prefillStepSizes = [0, 512, 1024, 2048]
	/// Allowed power limit range in watts.
	public static let powerLimitRange = 5 ... 40
	/// Memory classes offered in the picker (GB).
	public static let memoryClasses = [8, 16, 24, 32, 48, 64]

	public init() {}

	public func tuning(for mode: EffectivePerformance) -> ModeTuning {
		switch mode {
		case .lowEnergy: lowEnergyTuning
		case .balanced: balancedTuning
		case .maxSpeed: maxTuning
		}
	}

	public mutating func setTuning(_ tuning: ModeTuning, for mode: EffectivePerformance) {
		switch mode {
		case .lowEnergy: lowEnergyTuning = tuning
		case .balanced: balancedTuning = tuning
		case .maxSpeed: maxTuning = tuning
		}
	}

	// MARK: Resolution

	/// Mode in effect for speech recognition with the current system state.
	public func effectiveASRMode(onACPower: Bool, environment: PerformanceEnvironment = .current) -> EffectivePerformance {
		resolution(onACPower: onACPower, environment: environment).mode
	}

	/// Mode and the reason it is in effect.
	public func resolution(onACPower: Bool, environment: PerformanceEnvironment = .current) -> PerformanceResolution {
		var base: EffectivePerformance
		var reason: PerformanceResolution.Reason
		switch mode {
		case .lowEnergy: (base, reason) = (.lowEnergy, .manual)
		case .balanced: (base, reason) = (.balanced, .manual)
		case .maxSpeed: (base, reason) = (.maxSpeed, .manual)
		case .autoPower:
			base = onACPower ? autoOnAdapter : autoOnBattery
			reason = onACPower ? .powerAdapter : .battery
		}
		if followSystemLowPower, environment.systemLowPower, !environment.ignoresSystemLowPower, base != .lowEnergy {
			(base, reason) = (.lowEnergy, .systemLowPower)
		}
		if stepDownWhenHot {
			switch environment.thermal {
			case .critical where base != .lowEnergy:
				(base, reason) = (.lowEnergy, .heat)
			case .serious where base != .lowEnergy:
				(base, reason) = (base.steppedDown, .heat)
			default:
				break
			}
		}
		return PerformanceResolution(mode: base, reason: reason)
	}

	public func effectiveLLMMode(onACPower: Bool) -> EffectivePerformance {
		switch llmOverride {
		case .followGlobal: effectiveASRMode(onACPower: onACPower)
		case .lowEnergy: .lowEnergy
		case .balanced: .balanced
		case .maxSpeed: .maxSpeed
		}
	}

	/// Workers for chunked speech recognition, from the mode and this Mac: 1 (Low Energy),
	/// 2 (Balanced) or by memory class (Max), doubled on chips with two dies (Ultra: two
	/// Neural Engines and twice the GPU). Not user-settable: the mode is the choice.
	public func resolvedASRWorkers(onACPower: Bool, environment: PerformanceEnvironment = .current) -> Int {
		if let override = Self.benchmarkWorkerOverride { return max(1, override) }
		let mode = effectiveASRMode(onACPower: onACPower, environment: environment)
		switch mode {
		case .lowEnergy: return 1
		// Parakeet with 2–4 workers needs about the same energy per minute of audio and finishes sooner.
		case .balanced: return 2 * environment.chipDies
		case .maxSpeed:
			// One Neural Engine was saturated at 4 workers on a 48 GB Pro chip; larger chips get more.
			let perDie = switch environment.memoryClassGB(override: memoryClassOverride) {
			case ..<12: 2
			case ..<20: 3
			case ..<64: 4
			default: 6
			}
			return perDie * environment.chipDies
		}
	}

	/// Whisper mel spectrogram on the GPU: never. It stays on the CPU in every mode because
	/// the GPU was not faster and changed some transcripts (benchmarked).
	public func resolvedWhisperGPUMel(onACPower: Bool) -> Bool {
		false
	}

	/// Cohere/Whisper MLX token pipelining. Off in Low Energy (lower peak power); on in
	/// Balanced and Max, where it was faster at equal or lower energy per minute of audio.
	public func resolvedCohereFastDecode(onACPower: Bool) -> Bool {
		let mode = effectiveASRMode(onACPower: onACPower)
		return tuning(for: mode).fastDecode ?? (mode != .lowEnergy)
	}

	/// Aggressive post-task memory relief for local LLMs outside Max.
	public func resolvedLLMLowMemoryMode(onACPower: Bool) -> Bool {
		effectiveLLMMode(onACPower: onACPower) != .maxSpeed
	}

	/// Prefill step size for the language model. Auto is 512 in every mode:
	/// larger steps were not faster on dictation-sized prompts (benchmarked).
	public func resolvedPrefillStepSize(onACPower: Bool) -> Int {
		llmPrefillStepSize > 0 ? llmPrefillStepSize : 512
	}

	/// 8-bit KV cache only when chosen explicitly: it was slower and saved no
	/// memory at the text lengths the app sends (benchmarked).
	public func resolvedQuantizedKVCache(inputCharacters: Int) -> Bool {
		llmQuantizedKVCache == .enabled
	}

	/// MLX buffer cache limit in bytes: 32 MB (Low Energy) or 64 MB, which was the fastest
	/// size for the speech and language models (benchmarked).
	public func resolvedMLXCacheBytes(onACPower: Bool) -> Int {
		let mode = effectiveASRMode(onACPower: onACPower)
		let megabytes = tuning(for: mode).mlxCacheMB ?? (mode == .lowEnergy ? 32 : 64)
		return max(16, megabytes) * 1_048_576
	}

	/// GPU power target in milliwatts while the app's own jobs run, nil when off.
	public func resolvedGPUTargetMilliwatts(onACPower: Bool) -> Int? {
		let mode = effectiveASRMode(onACPower: onACPower)
		guard powerLimitEnabled else { return nil }
		switch powerLimitScope {
		case .always: return Self.clampedPowerLimit(powerLimitWatts) * 1000
		case .lowEnergyOnly: return mode == .lowEnergy ? Self.clampedPowerLimit(powerLimitWatts) * 1000 : nil
		}
	}

	/// Minutes until the local text model is unloaded because Low Energy is in effect;
	/// nil = follow the memory setting.
	public func resolvedLLMUnloadMinutes(onACPower: Bool) -> Int? {
		guard llmUnloadSoonerInLowEnergy else { return nil }
		return effectiveLLMMode(onACPower: onACPower) == .lowEnergy ? 2 : nil
	}

	/// Scheduling class of engine work.
	public func resolvedPriority(onACPower: Bool) -> PerformancePriority {
		switch effectiveASRMode(onACPower: onACPower) {
		case .lowEnergy: .low
		case .balanced: .normal
		case .maxSpeed: .high
		}
	}

	/// Files: speaker separation next to the transcription (on in Max).
	public func resolvedOverlapFiles(onACPower: Bool) -> Bool {
		let mode = effectiveASRMode(onACPower: onACPower)
		return tuning(for: mode).overlapFiles ?? (mode == .maxSpeed)
	}

	static func clampedPowerLimit(_ watts: Int) -> Int {
		min(powerLimitRange.upperBound, max(powerLimitRange.lowerBound, watts))
	}

	// MARK: Coding

	private enum CodingKeys: String, CodingKey {
		case mode, autoOnAdapter, autoOnBattery, followSystemLowPower, stepDownWhenHot
		case llmOverride, llmUnloadSoonerInLowEnergy, llmPrefillStepSize, llmQuantizedKVCache
		// Read once to carry earlier values over; no longer written.
		case asrParallelWorkers, whisperGPUMel, cohereFastDecode, llmPromptKVCache
		case powerLimitEnabled, powerLimitWatts, powerLimitScope
		case lowEnergyASRModel, liveSystemStyle, memoryClassOverride
		case lowEnergyTuning, balancedTuning, maxTuning
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = PerformanceSettings()
		func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
			(try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
		}
		mode = value(.mode, d.mode)
		autoOnAdapter = value(.autoOnAdapter, d.autoOnAdapter)
		autoOnBattery = value(.autoOnBattery, d.autoOnBattery)
		followSystemLowPower = value(.followSystemLowPower, d.followSystemLowPower)
		stepDownWhenHot = value(.stepDownWhenHot, d.stepDownWhenHot)
		llmOverride = value(.llmOverride, d.llmOverride)
		let step = value(.llmPrefillStepSize, d.llmPrefillStepSize)
		llmPrefillStepSize = Self.prefillStepSizes.contains(step) ? step : 0
		llmQuantizedKVCache = value(.llmQuantizedKVCache, d.llmQuantizedKVCache)
		powerLimitEnabled = value(.powerLimitEnabled, d.powerLimitEnabled)
		powerLimitWatts = Self.clampedPowerLimit(value(.powerLimitWatts, d.powerLimitWatts))
		powerLimitScope = value(.powerLimitScope, d.powerLimitScope)
		lowEnergyASRModel = value(.lowEnergyASRModel, d.lowEnergyASRModel)
		liveSystemStyle = value(.liveSystemStyle, d.liveSystemStyle)
		memoryClassOverride = value(.memoryClassOverride, d.memoryClassOverride)
		lowEnergyTuning = value(.lowEnergyTuning, d.lowEnergyTuning)
		balancedTuning = value(.balancedTuning, d.balancedTuning)
		maxTuning = value(.maxTuning, d.maxTuning)
		try carryOverEarlierValues(from: c)
	}

	/// Maps values from older settings files (the global fast-decode switch, the per-mode GPU
	/// target and the per-mode text-model unload delay) onto the controls that remain.
	private mutating func carryOverEarlierValues(from c: KeyedDecodingContainer<CodingKeys>) throws {
		if (try? c.decodeIfPresent(Bool.self, forKey: .cohereFastDecode)) == false {
			for mode in EffectivePerformance.allCases {
				var tuning = tuning(for: mode)
				tuning.fastDecode = false
				setTuning(tuning, for: mode)
			}
		}
		func legacy(_ key: CodingKeys) -> LegacyModeTuning? {
			(try? c.decodeIfPresent(LegacyModeTuning.self, forKey: key)) ?? nil
		}
		let low = legacy(.lowEnergyTuning)
		let targets = [legacy(.lowEnergyTuning), legacy(.balancedTuning), legacy(.maxTuning)]
			.map { $0?.gpuTargetWatts ?? 0 }
		let set = targets.filter { $0 > 0 }
		if !set.isEmpty {
			powerLimitEnabled = true
			powerLimitWatts = Self.clampedPowerLimit(set.min() ?? powerLimitWatts)
			powerLimitScope = targets[0] > 0 && set.count == 1 ? .lowEnergyOnly : .always
		}
		if !c.contains(.llmUnloadSoonerInLowEnergy) {
			llmUnloadSoonerInLowEnergy = low?.llmUnloadMinutes != 0
		} else {
			llmUnloadSoonerInLowEnergy = value(.llmUnloadSoonerInLowEnergy, true, in: c)
		}
	}

	private func value<T: Decodable>(_ key: CodingKeys, _ fallback: T, in c: KeyedDecodingContainer<CodingKeys>) -> T {
		(try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
	}

	public func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(mode, forKey: .mode)
		try c.encode(autoOnAdapter, forKey: .autoOnAdapter)
		try c.encode(autoOnBattery, forKey: .autoOnBattery)
		try c.encode(followSystemLowPower, forKey: .followSystemLowPower)
		try c.encode(stepDownWhenHot, forKey: .stepDownWhenHot)
		try c.encode(llmOverride, forKey: .llmOverride)
		try c.encode(llmUnloadSoonerInLowEnergy, forKey: .llmUnloadSoonerInLowEnergy)
		try c.encode(llmPrefillStepSize, forKey: .llmPrefillStepSize)
		try c.encode(llmQuantizedKVCache, forKey: .llmQuantizedKVCache)
		try c.encode(powerLimitEnabled, forKey: .powerLimitEnabled)
		try c.encode(powerLimitWatts, forKey: .powerLimitWatts)
		try c.encode(powerLimitScope, forKey: .powerLimitScope)
		try c.encodeIfPresent(lowEnergyASRModel, forKey: .lowEnergyASRModel)
		try c.encode(liveSystemStyle, forKey: .liveSystemStyle)
		try c.encodeIfPresent(memoryClassOverride, forKey: .memoryClassOverride)
		try c.encode(lowEnergyTuning, forKey: .lowEnergyTuning)
		try c.encode(balancedTuning, forKey: .balancedTuning)
		try c.encode(maxTuning, forKey: .maxTuning)
	}
}

/// The mode in effect and why.
public struct PerformanceResolution: Equatable, Sendable {
	public enum Reason: String, Equatable, Sendable {
		case manual, powerAdapter, battery, systemLowPower, heat
	}

	public var mode: EffectivePerformance
	public var reason: Reason
}

/// Scheduling class for engine work.
public enum PerformancePriority: String, Equatable, Sendable {
	case low, normal, high
}

/// System state the resolution depends on besides the settings. The app updates the shared
/// snapshot from event-driven monitors; tests pass their own value.
public struct PerformanceEnvironment: Equatable, Sendable {
	public enum Thermal: Int, Equatable, Sendable {
		case nominal, fair, serious, critical
	}

	public var systemLowPower = false
	/// "Ignore this time" for macOS Low Power Mode, until it turns off or the app quits.
	public var ignoresSystemLowPower = false
	public var thermal: Thermal = .nominal
	/// Installed unified memory in GB.
	public var physicalMemoryGB = 16
	/// Dies of the chip: 2 on Ultra chips (two Neural Engines), else 1.
	public var chipDies = 1

	public init(
		systemLowPower: Bool = false, ignoresSystemLowPower: Bool = false, thermal: Thermal = .nominal,
		physicalMemoryGB: Int = 16, chipDies: Int = 1
	) {
		self.systemLowPower = systemLowPower
		self.ignoresSystemLowPower = ignoresSystemLowPower
		self.thermal = thermal
		self.physicalMemoryGB = physicalMemoryGB
		self.chipDies = max(1, chipDies)
	}

	/// 2 for chips whose name says Ultra (two fused dies), else 1.
	public static func dies(forChipName name: String) -> Int {
		name.localizedCaseInsensitiveContains("Ultra") ? 2 : 1
	}

	/// Memory class in GB: the override, else the installed memory rounded to a class.
	public func memoryClassGB(override: Int?) -> Int {
		if let override, override > 0 { return override }
		return Self.memoryClass(forPhysicalGB: physicalMemoryGB)
	}

	public static func memoryClass(forPhysicalGB gigabytes: Int) -> Int {
		switch gigabytes {
		case ..<13: 8
		case ..<21: 16
		case ..<31: 24
		case ..<41: 32
		case ..<57: 48
		default: 64
		}
	}

	private static let storage = SharedEnvironment()

	/// Process-wide snapshot used when callers do not pass an environment.
	public static var current: PerformanceEnvironment {
		get { storage.value }
		set { storage.value = newValue }
	}
}

private final class SharedEnvironment: @unchecked Sendable {
	private let lock = NSLock()
	private var stored = PerformanceEnvironment(
		physicalMemoryGB: Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded()),
		chipDies: PerformanceEnvironment.dies(forChipName: SharedEnvironment.chipName())
	)

	private static func chipName() -> String {
		var size = 0
		guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
		var buffer = [CChar](repeating: 0, count: size)
		guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "" }
		return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
	}

	var value: PerformanceEnvironment {
		get { lock.withLock { stored } }
		set { lock.withLock { stored = newValue } }
	}
}
