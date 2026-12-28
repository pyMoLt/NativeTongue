import Darwin
import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

public enum LocalLLMError: Error, LocalizedError {
	case notLoaded
	case missingWeights(URL)

	public var errorDescription: String? {
		switch self {
		case .notLoaded: "No AI post-processing model is loaded."
		case let .missingWeights(url): "The AI model files are missing in \(url.lastPathComponent)."
		}
	}
}

/// Speed options for one generation (Overview → Performance → Acceleration).
public struct LocalLLMGenerationOptions: Equatable, Sendable {
	/// Keep the processed system prompt and reuse it while it stays the same.
	public var reusePromptPrefix: Bool
	/// Tokens per prefill forward; nil = the model's default (512).
	public var prefillStepSize: Int?
	/// Quantize the attention cache to this many bits (long inputs); nil = full precision.
	public var kvBits: Int?
	/// Prompt Lookup Speculative Decoding draft window (0 = off / standard decode).
	/// Active in Max speed for faster greedy editing on existing models with zero extra weights.
	public var promptLookupDraftTokens: Int
	/// Keep MLX buffer cache tightly capped (64 MB) and flush after every run (Balanced),
	/// or retain warm Metal buffers while loaded for lower latency (Max speed).
	public var lowMemoryMode: Bool
	/// Tokens per verification round with the loaded drafter (multi-token prediction); 0 = off.
	/// Takes precedence over prompt lookup when a drafter is loaded.
	public var drafterBlockSize: Int
	/// MLX buffer cache limit while generating (Performance mode).
	public var cacheLimitBytes: Int
	/// Lets models that support it reason before answering (chat template `enable_thinking`).
	public var thinking: Bool
	/// Sampling and repetition penalties; the default is greedy decoding without penalties.
	public var sampling: LocalLLMSampling
	/// Stops a generation that keeps repeating itself (reported in `LocalLLMGenerationStats.loopDetected`).
	public var loopGuard: Bool
	/// Extra chat template variables (e.g. `enable_thinking`); string values "true"/"false" and numbers are typed.
	public var templateKwargs: [String: String]

	public init(
		reusePromptPrefix: Bool = true,
		prefillStepSize: Int? = nil,
		kvBits: Int? = nil,
		promptLookupDraftTokens: Int = 0,
		lowMemoryMode: Bool = true,
		drafterBlockSize: Int = 0,
		cacheLimitBytes: Int = 64 * 1_048_576,
		thinking: Bool = false,
		sampling: LocalLLMSampling = .init(),
		loopGuard: Bool = false,
		templateKwargs: [String: String] = [:]
	) {
		self.sampling = sampling
		self.loopGuard = loopGuard
		self.templateKwargs = templateKwargs
		self.reusePromptPrefix = reusePromptPrefix
		self.prefillStepSize = prefillStepSize
		self.kvBits = kvBits
		self.promptLookupDraftTokens = promptLookupDraftTokens
		self.lowMemoryMode = lowMemoryMode
		self.drafterBlockSize = drafterBlockSize
		self.cacheLimitBytes = cacheLimitBytes
		self.thinking = thinking
	}
}

/// Sampling settings of one generation.
public struct LocalLLMSampling: Equatable, Sendable {
	public var temperature: Float
	public var topP: Float
	public var topK: Int
	public var minP: Float
	public var presencePenalty: Float?
	public var repetitionPenalty: Float?
	public var frequencyPenalty: Float?
	/// Tokens the penalties look back over.
	public var penaltyWindow: Int
	/// Penalties count only generated tokens; otherwise the end of the prompt counts too,
	/// which penalises copying the dictation.
	public var generatedOnly: Bool
	public var seed: UInt64?

	public init(
		temperature: Float = 0, topP: Float = 1, topK: Int = 0, minP: Float = 0,
		presencePenalty: Float? = nil, repetitionPenalty: Float? = nil, frequencyPenalty: Float? = nil,
		penaltyWindow: Int = 1_024, generatedOnly: Bool = true, seed: UInt64? = nil
	) {
		self.temperature = temperature
		self.topP = topP
		self.topK = topK
		self.minP = minP
		self.presencePenalty = presencePenalty
		self.repetitionPenalty = repetitionPenalty
		self.frequencyPenalty = frequencyPenalty
		self.penaltyWindow = penaltyWindow
		self.generatedOnly = generatedOnly
		self.seed = seed
	}

	var hasPenalties: Bool { presencePenalty != nil || repetitionPenalty != nil || frequencyPenalty != nil }

	/// Prompt lookup verifies drafts greedily and applies only a presence penalty on generated tokens.
	var allowsPromptLookup: Bool {
		temperature == 0 && repetitionPenalty == nil && frequencyPenalty == nil && (presencePenalty == nil || generatedOnly)
	}
}

/// Penalties over generated tokens only: the prompt is never loaded into the window.
struct GeneratedOnlyPenalty: LogitProcessor {
	var inner: PenaltyProcessor
	mutating func prompt(_ prompt: MLXArray) {}
	func process(logits: MLXArray) -> MLXArray { inner.process(logits: logits) }
	mutating func didSample(token: MLXArray) { inner.didSample(token: token) }
	mutating func didEmit(token: Int) { inner.didEmit(token: token) }
}

/// Detects a generation stuck in a loop: the same block (20–2000 characters) three times in a row
/// at the end, or one line of 20+ characters three times and more often than in the input.
public enum LocalLLMLoopDetector {
	public static func isLooping(_ text: String, input: String) -> Bool {
		let bytes = Array(text.utf8)
		let n = bytes.count
		if n >= 120 {
			for period in 20 ... min(2_000, n / 3) {
				let a = n - period, b = n - 2 * period, c = n - 3 * period
				if bytes[a ..< n].elementsEqual(bytes[b ..< a]), bytes[b ..< a].elementsEqual(bytes[c ..< b]) { return true }
			}
		}
		var counts: [String: Int] = [:]
		for line in text.split(separator: "\n") {
			let key = line.trimmingCharacters(in: .whitespaces).lowercased()
			guard key.count >= 20 else { continue }
			counts[key, default: 0] += 1
		}
		guard let (line, count) = counts.max(by: { $0.value < $1.value }), count >= 3 else { return false }
		let inInput = input.lowercased().components(separatedBy: line).count - 1
		return count > inInput
	}
}

/// How a model is built: the text model (default) or the vision-language build, whose
/// shared attention cache the Gemma 4 assistant drafters read.
public enum LocalLLMArchitecture: Sendable {
	case text
	case vision
}

/// Timings of the last generation (benchmarks and the Activity card).
public struct LocalLLMGenerationStats: Equatable, Sendable {
	public var promptTokens: Int
	/// Prompt tokens taken from the kept system-prompt cache.
	public var reusedPromptTokens: Int
	public var generatedTokens: Int
	/// Seconds until the first generated token.
	public var timeToFirstToken: Double
	public var totalSeconds: Double
	/// Prompt Lookup Speculative Decoding counters when active.
	public var speculative: LocalLLMSpeculativeStats?
	/// Characters of reasoning the library separated from the answer (thinking models).
	public var reasoningCharacters: Int
	/// The loop guard stopped the generation.
	public var loopDetected = false

	public init(
		promptTokens: Int,
		reusedPromptTokens: Int,
		generatedTokens: Int,
		timeToFirstToken: Double,
		totalSeconds: Double,
		speculative: LocalLLMSpeculativeStats? = nil,
		reasoningCharacters: Int = 0
	) {
		self.promptTokens = promptTokens
		self.reusedPromptTokens = reusedPromptTokens
		self.generatedTokens = generatedTokens
		self.timeToFirstToken = timeToFirstToken
		self.totalSeconds = totalSeconds
		self.speculative = speculative
		self.reasoningCharacters = reasoningCharacters
	}
}

/// Runs one small instruction-tuned MLX language model on this Mac.
///
/// Holds at most one model. Generation is greedy (temperature 0) and never
/// uses the network: weights and tokenizer come from an installed folder.
public actor LocalLLMEngine {
	/// The processed leading part of the last prompt (system turn and the
	/// start of the user turn). Reused only when a new prompt starts with
	/// exactly these tokens; each run works on a copy, so the kept state is
	/// never modified (also correct for convolution and state-space layers).
	// Only touched inside the actor and its serialized `perform` closures.
	private struct PromptPrefix: @unchecked Sendable {
		var tokens: [Int]
		var cache: [KVCache]
		var bytes: Int
	}

	/// A drafter handed from its own container to generation; it is only read while one
	/// generation runs at a time inside the actor.
	private struct Drafter: @unchecked Sendable {
		var model: any MTPDrafterModel
		var directory: URL
		var bytes: Int
	}

	private var container: ModelContainer?
	private var prefix: PromptPrefix?
	/// Size limit of the kept prefix for the loaded model (larger models get a larger budget).
	private var prefixLimitBytes = LocalLLMEngine.maxPrefixBytes
	/// The prefix of the loaded model was too large once: it is not built again for every run.
	private var prefixTooLarge = false
	private var drafter: Drafter?
	public private(set) var loadedDirectory: URL?
	public private(set) var loadedArchitecture: LocalLLMArchitecture = .text
	public private(set) var lastStats: LocalLLMGenerationStats?

	public init() {}

	public var isLoaded: Bool { container != nil }

	/// The loaded model (benchmark helpers in this module).
	var currentContainer: ModelContainer? { container }

	/// Number of prompt tokens currently kept for reuse (tests).
	public var keptPrefixTokenCount: Int { prefix?.tokens.count ?? 0 }

	/// Memory held by the kept prefix (tests, Activity).
	public var keptPrefixBytes: Int { prefix?.bytes ?? 0 }

	/// MLX buffer cache limit while an LLM is loaded. 64 MB keeps memory tight
	/// and also gave slightly faster latencies than 512 MB in benchmarks.
	public static let cacheLimitBytes = 64 * 1_024 * 1_024

	/// Loads the model in `directory` unless it is already loaded with the same architecture.
	public func load(directory: URL, architecture: LocalLLMArchitecture = .text) async throws {
		if container != nil, loadedDirectory == directory, loadedArchitecture == architecture { return }
		unload()
		let config = directory.appendingPathComponent("config.json")
		guard FileManager.default.fileExists(atPath: config.path) else {
			throw LocalLLMError.missingWeights(directory)
		}
		MLX.Memory.cacheLimit = Self.cacheLimitBytes
		// Explicit factories: with the vision module linked, the generic loader would build
		// Qwen 3.5 and Gemma as vision-language models.
		await MiniCPM5MoERegistration.register()
		switch architecture {
		case .text:
			container = try await LLMModelFactory.shared.loadContainer(from: directory, using: LocalTokenizerLoader())
		case .vision:
			container = try await VLMModelFactory.shared.loadContainer(from: directory, using: LocalTokenizerLoader())
		}
		loadedDirectory = directory
		loadedArchitecture = architecture
		// 2.5 % of the weights, at least 96 MB: e.g. a 12B model keeps its longer system prompts.
		let weightBytes = await container?.perform { context in
			context.model.parameters().flattened().reduce(0) { $0 + $1.1.nbytes }
		} ?? 0
		prefixLimitBytes = max(Self.maxPrefixBytes, weightBytes / 40)
		prefixTooLarge = false
		MLX.Memory.clearCache()
		malloc_zone_pressure_relief(nil, 0)
	}

	/// True when a drafter is loaded next to the model.
	public var isDrafterLoaded: Bool { drafter != nil }

	/// Memory held by the loaded drafter (Activity).
	public var drafterBytes: Int { drafter?.bytes ?? 0 }

	/// Loads the drafter in `directory` (multi-token prediction) next to the model, or removes
	/// it when `directory` is nil. Unknown drafter types throw and leave no drafter loaded.
	public func setDrafter(directory: URL?) async throws {
		guard let directory else {
			if drafter != nil {
				drafter = nil
				MLX.Memory.clearCache()
			}
			return
		}
		if drafter?.directory == directory { return }
		drafter = nil
		// Drafter types are registered on first use (Qwen 3.5 MTP, LFM2.5 DSpark, Gemma 4 assistants).
		await Qwen35TextMTPRegistration.register()
		await LFM2DSparkRegistration.register()
		await Gemma4AssistantRegistration.register()
		let loaded = try await MTPDrafterModelFactory.shared.loadContainer(from: directory, using: LocalTokenizerLoader())
		drafter = await loaded.perform { context in
			let bytes = context.model.parameters().flattened().reduce(0) { $0 + $1.1.nbytes }
			return Drafter(model: context.model, directory: directory, bytes: bytes)
		}
	}

	public func unload() {
		container = nil
		prefix = nil
		drafter = nil
		loadedDirectory = nil
		MLX.Memory.clearCache()
		malloc_zone_pressure_relief(nil, 0)
	}

	/// Drops the kept system-prompt cache (setting turned off).
	public func discardPromptCache() {
		guard prefix != nil else { return }
		prefix = nil
		MLX.Memory.clearCache()
	}

	/// Generates a reply for `system` + `user`. `onText` receives the text
	/// produced so far (for live display). Stops early on cancellation, on
	/// `stopSequences` or after `maxTokens`.
	public func generate(
		system: String,
		user: String,
		maxTokens: Int,
		stopSequences: [String] = [],
		options: LocalLLMGenerationOptions = .init(),
		onText: (@Sendable (String) -> Void)? = nil
	) async throws -> String {
		guard let container else { throw LocalLLMError.notLoaded }
		if !options.reusePromptPrefix { prefix = nil }
		let prefixLimit = prefixLimitBytes
		let skipPrefixBuild = prefixTooLarge
		MLX.Memory.cacheLimit = options.cacheLimitBytes
		let kept = prefix
		let loadedDrafter = drafter
		let started = Date()
		let (output, stats, newPrefix, prefixWasTooLarge) = try await container.perform { context in
			let ids = try Self.promptTokens(
				system: system, user: user, tokenizer: context.tokenizer, thinking: options.thinking, extra: options.templateKwargs
			)
			let sampling = options.sampling
			let libraryPenalties = !sampling.generatedOnly
			let parameters = GenerateParameters(
				maxTokens: maxTokens,
				kvBits: options.kvBits,
				temperature: sampling.temperature,
				topP: sampling.topP,
				topK: sampling.topK,
				minP: sampling.minP,
				repetitionPenalty: libraryPenalties ? sampling.repetitionPenalty : nil,
				repetitionContextSize: sampling.penaltyWindow,
				presencePenalty: libraryPenalties ? sampling.presencePenalty : nil,
				presenceContextSize: sampling.penaltyWindow,
				frequencyPenalty: libraryPenalties ? sampling.frequencyPenalty : nil,
				frequencyContextSize: sampling.penaltyWindow,
				prefill: PrefillParameters(stepSize: options.prefillStepSize),
				seed: sampling.seed
			)
			var components = GenerationComponents()
			if sampling.generatedOnly, sampling.hasPenalties {
				let window = sampling.penaltyWindow
				components = GenerationComponents(logitProcessorFactory: {
					GeneratedOnlyPenalty(inner: PenaltyProcessor(
						repetitionContext: sampling.repetitionPenalty.map { RepetitionContext(repetitionPenalty: $0, repetitionContextSize: window) },
						presenceContext: sampling.presencePenalty.map { PresencePenaltyContext(presencePenalty: $0, presenceContextSize: window) },
						frequencyContext: sampling.frequencyPenalty.map { FrequencyPenaltyContext(frequencyPenalty: $0, frequencyContextSize: window) }
					))
				})
			}
			var cache: [KVCache]?
			var input = ids
			var reused = 0
			var nextPrefix: PromptPrefix?
			var tooLarge = false
			if options.reusePromptPrefix {
				if let kept, ids.count > kept.tokens.count, ids.starts(with: kept.tokens) {
					nextPrefix = kept
				} else if !skipPrefixBuild {
					let built = try Self.buildPrefix(
						for: ids, system: system, user: user, context: context, stepSize: options.prefillStepSize,
						thinking: options.thinking, extra: options.templateKwargs, limit: prefixLimit
					)
					nextPrefix = built.prefix
					tooLarge = built.tooLarge
				}
				if let nextPrefix {
					cache = nextPrefix.cache.map { $0.copy() }
					input = Array(ids[nextPrefix.tokens.count...])
					reused = nextPrefix.tokens.count
				}
			}
			let drafter = options.drafterBlockSize >= 2 && options.kvBits == nil ? loadedDrafter : nil
			if drafter == nil, options.promptLookupDraftTokens >= 2, options.kvBits == nil, sampling.allowsPromptLookup {
				let workingCache = try cache ?? context.model.newCache(parameters: nil)
				let (result, stats) = try Self.generateWithPromptLookup(
					input: input,
					totalPromptTokens: ids.count,
					reusedPromptTokens: reused,
					user: user,
					maxTokens: maxTokens,
					stopSequences: stopSequences,
					options: options,
					cache: workingCache,
					context: context,
					started: started,
					onText: onText
				)
				return (result, stats, nextPrefix, tooLarge)
			}
			var result = ""
			var generated = 0
			var firstToken: Double?
			let longestStop = stopSequences.map(\.count).max() ?? 0
			let stream: AsyncStream<Generation>
			if let drafter {
				stream = try MLXLMCommon.generate(
					input: LMInput(tokens: MLXArray(input)), cache: cache, parameters: parameters, context: context,
					mtpDrafter: drafter.model, blockSize: options.drafterBlockSize, components: components
				)
			} else {
				stream = try MLXLMCommon.generate(
					input: LMInput(tokens: MLXArray(input)), cache: cache, parameters: parameters, context: context,
					components: components
				)
			}
			var reasoningCharacters = 0
			var loopDetected = false
			for await item in stream {
				if Task.isCancelled { break }
				// Reasoning the library recognised arrives apart from the answer and is never returned.
				if case let .reasoning(text) = item { reasoningCharacters += text.count }
				guard case let .chunk(chunk) = item else { continue }
				if firstToken == nil { firstToken = Date().timeIntervalSince(started) }
				generated += 1
				result += chunk
				// Only the new end can complete a stop sequence (was a scan of the whole text per token).
				if longestStop > 0, let range = Self.stopRange(in: result, stopSequences: stopSequences, window: longestStop + chunk.count) {
					result = String(result[..<range.lowerBound])
					break
				}
				if options.loopGuard, generated % 16 == 0, LocalLLMLoopDetector.isLooping(result, input: user) {
					loopDetected = true
					break
				}
				onText?(result)
			}
			let total = Date().timeIntervalSince(started)
			var stats = LocalLLMGenerationStats(
				promptTokens: ids.count, reusedPromptTokens: reused, generatedTokens: generated,
				timeToFirstToken: firstToken ?? total, totalSeconds: total, reasoningCharacters: reasoningCharacters
			)
			stats.loopDetected = loopDetected
			return (result, stats, nextPrefix, tooLarge)
		}
		// Keep the prefix only while the setting is on and the same model is loaded.
		if options.reusePromptPrefix, self.container != nil { prefix = newPrefix }
		if prefixWasTooLarge { prefixTooLarge = true }
		lastStats = stats
		// Release generation buffers right after each task (lower RAM and better cache locality).
		MLX.Memory.clearCache()
		if options.lowMemoryMode {
			malloc_zone_pressure_relief(nil, 0)
		}
		return output
	}

	/// Smallest upper bound for the kept prefix; larger prompts are not cached.
	public static let maxPrefixBytes = 96 * 1_048_576

	/// Processes only the fixed prompt: the system turn and the template's
	/// user header. The cut is taken from two probe prompts with different
	/// placeholder user texts, so no character of a dictation can end up in
	/// the kept cache, and never beyond where the real prompt diverges.
	private static func buildPrefix(
		for ids: [Int], system: String, user: String, context: ModelContext, stepSize: Int?, thinking: Bool,
		extra: [String: String], limit: Int
	) throws -> (prefix: PromptPrefix?, tooLarge: Bool) {
		let probeA = try promptTokens(system: system, user: "#", tokenizer: context.tokenizer, thinking: thinking, extra: extra)
		let probeB = try promptTokens(system: system, user: "§", tokenizer: context.tokenizer, thinking: thinking, extra: extra)
		let fixed = zip(probeA, probeB).prefix { $0 == $1 }.count
		var length = min(fixed, zip(ids, probeA).prefix { $0 == $1 }.count)
		// Keep at least one token for the generation step.
		length = min(length, ids.count - 1)
		guard length >= 16 else { return (nil, false) }
		let tokens = Array(ids[..<length])
		let cache = try context.model.newCache(parameters: nil)
		let step = max(stepSize ?? 512, 1)
		var start = 0
		while start < tokens.count {
			let end = min(start + step, tokens.count)
			_ = context.model(MLXArray(Array(tokens[start..<end]))[.newAxis], cache: cache)
			eval(cache)
			start = end
		}
		let bytes = cache.reduce(0) { $0 + $1.state.reduce(0) { $0 + $1.nbytes } }
		guard bytes <= limit else { return (nil, true) }
		return (PromptPrefix(tokens: tokens, cache: cache, bytes: bytes), false)
	}

	/// The earliest stop sequence that ends within the last `window` characters.
	static func stopRange(in text: String, stopSequences: [String], window: Int) -> Range<String.Index>? {
		let start = text.index(text.endIndex, offsetBy: -min(window, text.count))
		return stopSequences
			.compactMap { text.range(of: $0, range: start..<text.endIndex) }
			.min { $0.lowerBound < $1.lowerBound }
	}

	/// Types a template variable: "true"/"false" become Bool, integers Int, decimals Double.
	static func templateValue(_ value: String) -> any Sendable {
		let trimmed = value.trimmingCharacters(in: .whitespaces)
		switch trimmed.lowercased() {
		case "true": return true
		case "false": return false
		default:
			if let integer = Int(trimmed) { return integer }
			if let number = Double(trimmed) { return number }
			return trimmed
		}
	}

	/// Chat template with reasoning ("thinking") disabled unless asked for; models whose
	/// template rejects a system turn get the instructions inside the user turn.
	static func promptTokens(
		system: String, user: String, tokenizer: any MLXLMCommon.Tokenizer, thinking: Bool = false, extra: [String: String] = [:]
	) throws -> [Int] {
		var context: [String: any Sendable] = ["enable_thinking": thinking]
		for (key, value) in extra { context[key] = templateValue(value) }
		do {
			return try tokenizer.applyChatTemplate(
				messages: [["role": "system", "content": system], ["role": "user", "content": user]],
				tools: nil,
				additionalContext: context
			)
		} catch MLXLMCommon.TokenizerError.missingChatTemplate {
			return tokenizer.encode(text: "\(system)\n\n\(user)\n\n")
		} catch {
			return try tokenizer.applyChatTemplate(
				messages: [["role": "user", "content": "\(system)\n\n\(user)"]],
				tools: nil,
				additionalContext: context
			)
		}
	}
}
