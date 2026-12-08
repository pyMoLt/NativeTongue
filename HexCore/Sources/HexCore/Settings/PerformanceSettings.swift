import Foundation

/// Global speed profile for dictation and AI post-processing (Overview → Performance).
public enum PerformanceMode: String, Codable, CaseIterable, Equatable, Sendable {
	/// Default: one worker, low memory and low peak power.
	case balanced
	/// Power adapter → maximum speed, battery → balanced.
	case autoPower
	/// Maximum speed for speech recognition and AI post-processing.
	case maxSpeed

	public var displayName: String {
		switch self {
		case .balanced: "Balanced"
		case .autoPower: "Auto"
		case .maxSpeed: "Max"
		}
	}
}

/// The profile that is actually in effect once `autoPower` is resolved.
public enum EffectivePerformance: String, Codable, Equatable, Sendable {
	case balanced
	case maxSpeed
}

/// AI post-processing may run with its own profile.
public enum LLMPerformanceOverride: String, Codable, CaseIterable, Equatable, Sendable {
	case followGlobal
	case balanced
	case maxSpeed

	public var displayName: String {
		switch self {
		case .followGlobal: "Follow"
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

/// How long texts are processed by the local language model in chunks.
public enum LLMChunkAcceleration: String, Codable, CaseIterable, Equatable, Sendable {
	/// Balanced: sequential; Max Speed: the best measured strategy.
	case automatic
	case sequential
	case batched
	case concurrent

	public var displayName: String {
		switch self {
		case .automatic: "Auto"
		case .sequential: "Sequential"
		case .batched: "Batched"
		case .concurrent: "Concurrent"
		}
	}
}

/// Speed settings (3.5). Every field decodes with a default, so older settings files stay valid.
public struct PerformanceSettings: Codable, Equatable, Sendable {
	public var mode: PerformanceMode = .balanced
	public var llmOverride: LLMPerformanceOverride = .followGlobal
	public var asrParallelWorkers: WorkerCountPreference = .automatic
	public var whisperGPUMel: TriStatePreference = .automatic
	/// Cohere: asynchronous token pipelining (no extra memory). Only used at max speed.
	public var cohereFastDecode = true
	/// Keep the AI system prompt in the KV cache between dictations.
	public var llmPromptKVCache = true
	/// Prompt Lookup speculative decoding for AI editing styles (no extra memory). Only used at max speed.
	public var llmFastDecode = true
	public var llmChunkAcceleration: LLMChunkAcceleration = .automatic
	/// 0 = automatic (512 balanced / 2048 max speed).
	public var llmPrefillStepSize = 0
	public var llmQuantizedKVCache: TriStatePreference = .automatic

	/// Allowed explicit prefill step sizes (0 = automatic).
	public static let prefillStepSizes = [0, 512, 1024, 2048]

	public init() {}

	public func effectiveASRMode(onACPower: Bool) -> EffectivePerformance {
		switch mode {
		case .balanced: .balanced
		case .maxSpeed: .maxSpeed
		case .autoPower: onACPower ? .maxSpeed : .balanced
		}
	}

	public func effectiveLLMMode(onACPower: Bool) -> EffectivePerformance {
		switch llmOverride {
		case .followGlobal: effectiveASRMode(onACPower: onACPower)
		case .balanced: .balanced
		case .maxSpeed: .maxSpeed
		}
	}

	/// Workers for chunked speech recognition: explicit value, else 1 (balanced) or 4 (max speed).
	public func resolvedASRWorkers(onACPower: Bool) -> Int {
		if asrParallelWorkers != .automatic { return asrParallelWorkers.rawValue }
		return effectiveASRMode(onACPower: onACPower) == .maxSpeed ? 4 : 1
	}

	/// Whisper mel spectrogram on the GPU: only when chosen explicitly. Automatic
	/// keeps it on the CPU in every mode: the GPU was not faster and changed some
	/// transcripts (WP5 benchmark).
	public func resolvedWhisperGPUMel(onACPower: Bool) -> Bool {
		whisperGPUMel == .enabled
	}

	/// Cohere/Whisper MLX token pipelining: only at max speed (balanced keeps the original decoder).
	public func resolvedCohereFastDecode(onACPower: Bool) -> Bool {
		cohereFastDecode && effectiveASRMode(onACPower: onACPower) == .maxSpeed
	}

	/// Prompt Lookup speculative decoding draft window for local LLMs:
	/// 10 tokens in max speed (balanced uses standard 1-token decode for lower peak GPU power).
	public func resolvedLLMFastDecodeDraftTokens(onACPower: Bool) -> Int {
		llmFastDecode && effectiveLLMMode(onACPower: onACPower) == .maxSpeed ? 10 : 0
	}

	/// Aggressive post-task memory relief for local LLMs in Balanced mode.
	public func resolvedLLMLowMemoryMode(onACPower: Bool) -> Bool {
		effectiveLLMMode(onACPower: onACPower) == .balanced
	}

	/// Prefill step size for the language model. Auto is 512 in every mode:
	/// larger steps were not faster on dictation-sized prompts (WP4 benchmark).
	public func resolvedPrefillStepSize(onACPower: Bool) -> Int {
		llmPrefillStepSize > 0 ? llmPrefillStepSize : 512
	}

	/// 8-bit KV cache only when chosen explicitly: it was slower and saved no
	/// memory at the text lengths the app sends (WP4 benchmark).
	public func resolvedQuantizedKVCache(inputCharacters: Int) -> Bool {
		llmQuantizedKVCache == .enabled
	}

	private enum CodingKeys: String, CodingKey {
		case mode, llmOverride, asrParallelWorkers, whisperGPUMel, cohereFastDecode
		case llmPromptKVCache, llmFastDecode, llmChunkAcceleration, llmPrefillStepSize, llmQuantizedKVCache
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = PerformanceSettings()
		mode = (try? c.decodeIfPresent(PerformanceMode.self, forKey: .mode)) ?? d.mode
		llmOverride = (try? c.decodeIfPresent(LLMPerformanceOverride.self, forKey: .llmOverride)) ?? d.llmOverride
		asrParallelWorkers = (try? c.decodeIfPresent(WorkerCountPreference.self, forKey: .asrParallelWorkers)) ?? d.asrParallelWorkers
		whisperGPUMel = (try? c.decodeIfPresent(TriStatePreference.self, forKey: .whisperGPUMel)) ?? d.whisperGPUMel
		cohereFastDecode = (try? c.decodeIfPresent(Bool.self, forKey: .cohereFastDecode)) ?? d.cohereFastDecode
		llmPromptKVCache = (try? c.decodeIfPresent(Bool.self, forKey: .llmPromptKVCache)) ?? d.llmPromptKVCache
		llmFastDecode = (try? c.decodeIfPresent(Bool.self, forKey: .llmFastDecode)) ?? d.llmFastDecode
		llmChunkAcceleration = (try? c.decodeIfPresent(LLMChunkAcceleration.self, forKey: .llmChunkAcceleration)) ?? d.llmChunkAcceleration
		let step = (try? c.decodeIfPresent(Int.self, forKey: .llmPrefillStepSize)) ?? d.llmPrefillStepSize
		llmPrefillStepSize = Self.prefillStepSizes.contains(step) ? step : 0
		llmQuantizedKVCache = (try? c.decodeIfPresent(TriStatePreference.self, forKey: .llmQuantizedKVCache)) ?? d.llmQuantizedKVCache
	}
}
