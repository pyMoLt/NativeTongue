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
public enum WorkerCountPreference: Int, Codable, CaseIterable, Equatable, Sendable {
	case automatic = 0
	case one = 1
	case two = 2
	case four = 4
	case eight = 8

	public var displayName: String {
		self == .automatic ? "Auto" : "\(rawValue)"
	}
}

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
	/// Parallel workers for long recordings and files.
	public var asrWorkers: Int?
	/// MLX speech engines prepare the next token while the current one is read.
	public var fastDecode: Bool?
	/// Several audio chunks of a long recording in one batch.
	public var batchedChunks: Bool?
	/// Completed utterances are decoded while the user is still speaking.
	public var decodeWhileSpeaking: Bool?
	/// Files: transcription, speaker separation and AI post-processing overlap.
	public var overlapFiles: Bool?
	/// Prompt lookup speculative decoding for AI editing styles.
	public var promptLookup: Bool?
	/// MLX buffer cache limit in MB.
	public var mlxCacheMB: Int?
	/// Wired memory for model weights in GB; 0 = off.
	public var wiredMemoryGB: Int?
	/// GPU power target in watts; 0 = off.
	public var gpuTargetWatts: Int?
	/// Minutes until the AI model is unloaded; 0 = never.
	public var llmUnloadMinutes: Int?

	public init() {}

	/// Allowed MLX cache sizes in the picker (MB).
	public static let mlxCacheOptions = [32, 64, 128, 256, 512]
	/// Allowed worker counts in the picker.
	public static let workerOptions = [1, 2, 3, 4, 6, 8]

	public var isAutomatic: Bool { self == ModeTuning() }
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
	public var asrParallelWorkers: WorkerCountPreference = .automatic
	public var whisperGPUMel: TriStatePreference = .automatic
	/// Cohere and Whisper MLX: asynchronous token pipelining (no extra memory).
	public var cohereFastDecode = true
	/// Keep the AI system prompt in the KV cache between dictations.
	public var llmPromptKVCache = true
	/// Prompt Lookup speculative decoding for AI editing styles (no extra memory).
	public var llmFastDecode = true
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

	/// Workers for chunked speech recognition: global explicit value, per-mode override,
	/// else 1 (Low Energy), 2 (Balanced) or by memory class (Max).
	public func resolvedASRWorkers(onACPower: Bool, environment: PerformanceEnvironment = .current) -> Int {
		if asrParallelWorkers != .automatic { return asrParallelWorkers.rawValue }
		let mode = effectiveASRMode(onACPower: onACPower, environment: environment)
		if let explicit = tuning(for: mode).asrWorkers { return max(1, explicit) }
		switch mode {
		case .lowEnergy: return 1
		// Measured: Parakeet with 2–4 workers needs the same energy per minute of audio and is faster.
		case .balanced: return 2
		case .maxSpeed:
			switch environment.memoryClassGB(override: memoryClassOverride) {
			case ..<12: return 2
			case ..<20: return 3
			default: return 4
			}
		}
	}

	/// Whisper mel spectrogram on the GPU: only when chosen explicitly. Automatic
	/// keeps it on the CPU in every mode: the GPU was not faster and changed some
	/// transcripts (benchmarked).
	public func resolvedWhisperGPUMel(onACPower: Bool) -> Bool {
		whisperGPUMel == .enabled
	}

	/// Cohere/Whisper MLX token pipelining. Off in Low Energy (lower peak power); on in
	/// Balanced and Max, where it was faster at equal or lower energy per minute of audio.
	public func resolvedCohereFastDecode(onACPower: Bool) -> Bool {
		guard cohereFastDecode else { return false }
		let mode = effectiveASRMode(onACPower: onACPower)
		return tuning(for: mode).fastDecode ?? (mode != .lowEnergy)
	}

	/// Prompt Lookup draft window for local LLMs. On in every mode: fewer full forward
	/// passes made it faster and lower in energy per edit (benchmarked).
	public func resolvedLLMFastDecodeDraftTokens(onACPower: Bool) -> Int {
		guard llmFastDecode else { return 0 }
		let mode = effectiveLLMMode(onACPower: onACPower)
		return tuning(for: mode).promptLookup ?? true ? 10 : 0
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

	/// Wired memory for model weights in bytes, nil when off. Automatic: only in Max on Macs
	/// with at least 24 GB, sized from the loaded weights by the caller (`activeWeightsBytes`).
	public func resolvedWiredBytes(onACPower: Bool, activeWeightsBytes: Int, environment: PerformanceEnvironment = .current) -> Int? {
		let mode = effectiveASRMode(onACPower: onACPower, environment: environment)
		if let gigabytes = tuning(for: mode).wiredMemoryGB {
			return gigabytes > 0 ? gigabytes * 1_073_741_824 : nil
		}
		guard mode == .maxSpeed, environment.memoryClassGB(override: memoryClassOverride) >= 24, activeWeightsBytes > 0 else { return nil }
		return activeWeightsBytes
	}

	/// GPU power target in milliwatts while the app's own jobs run, nil when off.
	public func resolvedGPUTargetMilliwatts(onACPower: Bool) -> Int? {
		let mode = effectiveASRMode(onACPower: onACPower)
		if let watts = tuning(for: mode).gpuTargetWatts {
			return watts > 0 ? Self.clampedPowerLimit(watts) * 1000 : nil
		}
		guard powerLimitEnabled else { return nil }
		switch powerLimitScope {
		case .always: return Self.clampedPowerLimit(powerLimitWatts) * 1000
		case .lowEnergyOnly: return mode == .lowEnergy ? Self.clampedPowerLimit(powerLimitWatts) * 1000 : nil
		}
	}

	/// Minutes until the AI model is unloaded; nil = follow the AI memory setting, 0 = never.
	public func resolvedLLMUnloadMinutes(onACPower: Bool) -> Int? {
		let mode = effectiveLLMMode(onACPower: onACPower)
		return tuning(for: mode).llmUnloadMinutes ?? (mode == .lowEnergy ? 2 : nil)
	}

	/// Scheduling class of engine work.
	public func resolvedPriority(onACPower: Bool) -> PerformancePriority {
		switch effectiveASRMode(onACPower: onACPower) {
		case .lowEnergy: .low
		case .balanced: .normal
		case .maxSpeed: .high
		}
	}

	/// Files: transcription, speaker separation and AI overlap (on in Max).
	public func resolvedOverlapFiles(onACPower: Bool) -> Bool {
		let mode = effectiveASRMode(onACPower: onACPower)
		return tuning(for: mode).overlapFiles ?? (mode == .maxSpeed)
	}

	/// Several chunks of a long recording in one batch. Off until the engines support it.
	public func resolvedBatchedChunks(onACPower: Bool) -> Bool {
		tuning(for: effectiveASRMode(onACPower: onACPower)).batchedChunks ?? false
	}

	/// Decoding completed utterances while speaking. Off until it passed the accuracy check.
	public func resolvedDecodeWhileSpeaking(onACPower: Bool) -> Bool {
		tuning(for: effectiveASRMode(onACPower: onACPower)).decodeWhileSpeaking ?? false
	}

	static func clampedPowerLimit(_ watts: Int) -> Int {
		min(powerLimitRange.upperBound, max(powerLimitRange.lowerBound, watts))
	}

	// MARK: Coding

	private enum CodingKeys: String, CodingKey {
		case mode, autoOnAdapter, autoOnBattery, followSystemLowPower, stepDownWhenHot
		case llmOverride, asrParallelWorkers, whisperGPUMel, cohereFastDecode
		case llmPromptKVCache, llmFastDecode, llmPrefillStepSize, llmQuantizedKVCache
		case powerLimitEnabled, powerLimitWatts, powerLimitScope
		case lowEnergyASRModel, liveSystemStyle, memoryClassOverride
		case lowEnergyTuning, balancedTuning, maxTuning
		/// Read once from settings written by 3.5 and mapped to batched chunks in Max.
		case llmChunkAcceleration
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
		asrParallelWorkers = value(.asrParallelWorkers, d.asrParallelWorkers)
		whisperGPUMel = value(.whisperGPUMel, d.whisperGPUMel)
		cohereFastDecode = value(.cohereFastDecode, d.cohereFastDecode)
		llmPromptKVCache = value(.llmPromptKVCache, d.llmPromptKVCache)
		llmFastDecode = value(.llmFastDecode, d.llmFastDecode)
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
		// 3.5 stored an unused chunk setting; "batched" carries over as batched chunks in Max.
		if !c.contains(.maxTuning), value(.llmChunkAcceleration, "automatic") == "batched" {
			maxTuning.batchedChunks = true
		}
	}

	public func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(mode, forKey: .mode)
		try c.encode(autoOnAdapter, forKey: .autoOnAdapter)
		try c.encode(autoOnBattery, forKey: .autoOnBattery)
		try c.encode(followSystemLowPower, forKey: .followSystemLowPower)
		try c.encode(stepDownWhenHot, forKey: .stepDownWhenHot)
		try c.encode(llmOverride, forKey: .llmOverride)
		try c.encode(asrParallelWorkers, forKey: .asrParallelWorkers)
		try c.encode(whisperGPUMel, forKey: .whisperGPUMel)
		try c.encode(cohereFastDecode, forKey: .cohereFastDecode)
		try c.encode(llmPromptKVCache, forKey: .llmPromptKVCache)
		try c.encode(llmFastDecode, forKey: .llmFastDecode)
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

	public init(systemLowPower: Bool = false, ignoresSystemLowPower: Bool = false, thermal: Thermal = .nominal, physicalMemoryGB: Int = 16) {
		self.systemLowPower = systemLowPower
		self.ignoresSystemLowPower = ignoresSystemLowPower
		self.thermal = thermal
		self.physicalMemoryGB = physicalMemoryGB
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
		physicalMemoryGB: Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
	)

	var value: PerformanceEnvironment {
		get { lock.withLock { stored } }
		set { lock.withLock { stored = newValue } }
	}
}
