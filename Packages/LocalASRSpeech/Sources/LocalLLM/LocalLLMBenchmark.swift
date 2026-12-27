import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

/// Measurement helpers for the acceleration benchmark. The app does not
/// call them; they answer whether batched or concurrent decoding of several
/// paragraphs beats the sequential path on this Mac.
extension LocalLLMEngine {
	public struct DecodeMeasurement: Sendable {
		public var outputs: [String]
		public var seconds: Double
		public var generatedTokens: Int
		/// Prompt tokens and prefill seconds summed over all prompts (speculative measurements only).
		public var promptTokens = 0
		public var promptSeconds = 0.0
		/// Pure decode seconds summed over all prompts (speculative measurements only).
		public var decodeSeconds = 0.0
		/// Draft tokens proposed and accepted (speculative variants only).
		public var proposedDraftTokens = 0
		public var acceptedDraftTokens = 0
	}

	/// Paragraphs one after another, each on a copy of the shared prompt prefix.
	public func benchmarkSequential(system: String, users: [String], maxTokens: Int) async throws -> DecodeMeasurement {
		try await benchmarkConcurrent(system: system, users: users, maxTokens: maxTokens, workers: 1)
	}

	/// `workers` tasks, each on its own MLX stream and cache copy, share the
	/// paragraphs round-robin. Workers = 1 is the sequential baseline.
	public func benchmarkConcurrent(system: String, users: [String], maxTokens: Int, workers: Int) async throws -> DecodeMeasurement {
		guard let container = currentContainer else { throw LocalLLMError.notLoaded }
		return try await container.perform { context in
			let box = ContextBox(context: context)
			let prompts = try users.map { try Self.promptTokens(system: system, user: $0, tokenizer: context.tokenizer) }
			let started = Date()
			let results = try await withThrowingTaskGroup(of: [(Int, String, Int)].self) { group in
				for worker in 0..<max(workers, 1) {
					let indices = Array(stride(from: worker, to: prompts.count, by: max(workers, 1)))
					group.addTask {
						try await Stream.withNewDefaultStream {
							try indices.map { index in
								let (text, count) = try Self.greedyDecode(prompts[index], maxTokens: maxTokens, context: box.context)
								return (index, text, count)
							}
						}
					}
				}
				var all: [(Int, String, Int)] = []
				for try await part in group { all += part }
				return all.sorted { $0.0 < $1.0 }
			}
			return DecodeMeasurement(
				outputs: results.map(\.1),
				seconds: Date().timeIntervalSince(started),
				generatedTokens: results.map(\.2).reduce(0, +)
			)
		}
	}

	/// Upper bound for batched decoding: `batch` copies of the same prompt in
	/// one forward pass per step, fixed `steps` (no padding, no early stop).
	/// Returns decode tokens per second over all rows.
	public func benchmarkBatchedDecode(system: String, user: String, batch: Int, steps: Int) async throws -> (prefillSeconds: Double, tokensPerSecond: Double, identicalRows: Bool) {
		guard let container = currentContainer else { throw LocalLLMError.notLoaded }
		return try await container.perform { context in
			let ids = try Self.promptTokens(system: system, user: user, tokenizer: context.tokenizer)
			let row = MLXArray(ids.map(Int32.init))[.newAxis]
			let input = concatenated(Array(repeating: row, count: max(batch, 1)), axis: 0)
			let cache = try context.model.newCache(parameters: nil)
			let prefillStart = Date()
			var logits = context.model(input, cache: cache)
			var next = logits[0..., -1, 0...].argMax(axis: -1)
			eval(next)
			let prefillSeconds = Date().timeIntervalSince(prefillStart)
			var rows: [[Int32]] = Array(repeating: [], count: max(batch, 1))
			let decodeStart = Date()
			for _ in 0..<steps {
				logits = context.model(next[0..., .newAxis], cache: cache)
				let current = next
				next = logits[0..., -1, 0...].argMax(axis: -1)
				asyncEval(next)
				let values = current.asType(.int32).asArray(Int32.self)
				for (index, value) in values.enumerated() { rows[index].append(value) }
			}
			eval(next)
			let seconds = Date().timeIntervalSince(decodeStart)
			let identical = rows.allSatisfy { $0 == rows[0] }
			return (prefillSeconds, Double(max(batch, 1) * steps) / max(seconds, 1e-6), identical)
		}
	}

	/// Speculative decoding variants measured against plain greedy decoding through the same
	/// mlx-swift-lm generate loop.
	public enum SpeculativeVariant: Sendable {
		/// Plain greedy decoding (reference).
		case plain
		/// The model's multi-token-prediction drafter; `blockSize` tokens per verification round.
		case mtp(drafterDirectory: URL, blockSize: Int)
		/// A smaller model with the same tokenizer drafts `draftTokens` tokens per round.
		case draftModel(directory: URL, draftTokens: Int)
	}

	/// Greedy decoding of each prompt with `variant`; outputs and token counts are
	/// comparable with `.plain` because sampling is greedy in every variant.
	public func benchmarkSpeculative(system: String, users: [String], maxTokens: Int, variant: SpeculativeVariant) async throws -> DecodeMeasurement {
		guard let container = currentContainer else { throw LocalLLMError.notLoaded }
		var helper: ModelBox?
		switch variant {
		case .plain:
			break
		case let .mtp(directory, _):
			// Drafter types (Qwen 3.5 MTP, LFM2.5 DSpark, Gemma 4 assistants) are registered on request, not at launch.
			await Qwen35TextMTPRegistration.register()
			await LFM2DSparkRegistration.register()
			await Gemma4AssistantRegistration.register()
			let drafter = try await MTPDrafterModelFactory.shared.loadContainer(from: directory, using: LocalTokenizerLoader())
			helper = await drafter.perform { ModelBox(model: $0.model) }
		case let .draftModel(directory, _):
			let draft = try await LLMModelFactory.shared.loadContainer(from: directory, using: LocalTokenizerLoader())
			helper = await draft.perform { ModelBox(model: $0.model) }
		}
		let box = helper
		return try await container.perform { context in
			let parameters = GenerateParameters(maxTokens: maxTokens, temperature: 0)
			let started = Date()
			var outputs: [String] = []
			var generated = 0
			var promptTokens = 0
			var promptSeconds = 0.0
			var decodeSeconds = 0.0
			var proposed = 0
			var accepted = 0
			for user in users {
				let ids = try Self.promptTokens(system: system, user: user, tokenizer: context.tokenizer)
				let input = LMInput(tokens: MLXArray(ids.map(Int32.init)))
				let stream: AsyncStream<Generation>
				switch (variant, box) {
				case let (.mtp(_, blockSize), box?):
					guard let drafter = box.model as? any MTPDrafterModel else { throw LocalLLMError.notLoaded }
					stream = try MLXLMCommon.generate(input: input, parameters: parameters, context: context, mtpDrafter: drafter, blockSize: blockSize)
				case let (.draftModel(_, draftTokens), box?):
					guard let draft = box.model as? any LanguageModel else { throw LocalLLMError.notLoaded }
					stream = try MLXLMCommon.generate(input: input, parameters: parameters, context: context, draftModel: draft, numDraftTokens: draftTokens)
				default:
					stream = try MLXLMCommon.generate(input: input, parameters: parameters, context: context)
				}
				var text = ""
				for await item in stream {
					switch item {
					case let .chunk(chunk): text += chunk
					case let .info(info):
						generated += info.generationTokenCount
						promptTokens += info.promptTokenCount
						promptSeconds += info.promptTime
						decodeSeconds += info.generateTime
						proposed += info.proposedDraftTokens ?? 0
						accepted += info.acceptedDraftTokens ?? 0
					default: break
					}
				}
				outputs.append(text)
			}
			var result = DecodeMeasurement(outputs: outputs, seconds: Date().timeIntervalSince(started), generatedTokens: generated)
			result.promptTokens = promptTokens
			result.promptSeconds = promptSeconds
			result.decodeSeconds = decodeSeconds
			result.proposedDraftTokens = proposed
			result.acceptedDraftTokens = accepted
			return result
		}
	}

	/// Plain greedy loop (prefill, then one token per step) used by the measurements.
	static func greedyDecode(_ ids: [Int], maxTokens: Int, context: ModelContext) throws -> (String, Int) {
		let cache = try context.model.newCache(parameters: nil)
		let stopIDs = Set(
			["<|im_end|>", "<end_of_turn>", "<|eot_id|>", "<turn|>", context.tokenizer.eosToken ?? ""]
				.compactMap { context.tokenizer.convertTokenToId($0) }
		)
		// Pipelined like mlx-swift-lm: the next step is queued before the
		// current token is read back, so the GPU does not wait for the CPU.
		let logits = context.model(MLXArray(ids.map(Int32.init))[.newAxis], cache: cache)
		var current = logits[0..., -1, 0...].argMax(axis: -1)
		asyncEval(current)
		var tokens: [Int] = []
		for _ in 0..<maxTokens {
			let nextLogits = context.model(current[0..., .newAxis], cache: cache)
			let next = nextLogits[0..., -1, 0...].argMax(axis: -1)
			asyncEval(next)
			let token = current.item(Int.self)
			if stopIDs.contains(token) { break }
			tokens.append(token)
			current = next
		}
		return (context.tokenizer.decode(tokenIds: tokens), tokens.count)
	}
}

/// The model context is read-only during these measurements; each worker
/// owns its cache, so sharing it across tasks is safe.
private struct ContextBox: @unchecked Sendable {
	let context: ModelContext
}

/// A drafter or draft model handed from its container to the main model's container;
/// it is only read while the main container runs one measurement at a time.
private struct ModelBox: @unchecked Sendable {
	let model: Any
}
