import Foundation
import MLX
import MLXLMCommon

/// Draft length of prompt lookup when a model has it switched on.
public enum LocalLLMPromptLookupDefaults {
	public static let draftTokens = 10
}

/// N-gram lookup matcher over the user's dictation tokens for Prompt Lookup
/// Speculative Decoding (PLD). Proposes continuations directly from the input
/// text (zero extra model weights, exact greedy verification), adapts its
/// draft window to the local edit rate, and disables itself automatically when
/// the task rewrites or translates instead of editing in place.
struct PromptLookupMatcher {
	let source: [Int]
	let stopTokenIds: Set<Int>
	let minDraft: Int
	let maxDraft: Int
	var currentDraft: Int
	var cursor: Int = 0
	var rounds: Int = 0
	var draftedTotal: Int = 0
	var acceptedTotal: Int = 0
	var consecutiveMisses: Int = 0
	var disabled: Bool = false

	init(source: [Int], stopTokenIds: Set<Int>, minDraft: Int = 4, maxDraft: Int = 10) {
		self.source = source
		self.stopTokenIds = stopTokenIds
		self.minDraft = max(2, minDraft)
		self.maxDraft = max(self.minDraft, maxDraft)
		self.currentDraft = self.minDraft
	}

	/// Extracts the dictation body wrapped by `PolishPrompt.user(_:)` (`<<<\n...\n>>>`),
	/// falling back to the full user message if no delimiters are present.
	static func extractBody(from user: String) -> String {
		guard let startRange = user.range(of: "<<<\n"),
			let endRange = user.range(of: "\n>>>", options: .backwards),
			startRange.upperBound < endRange.lowerBound
		else {
			return user
		}
		return String(user[startRange.upperBound..<endRange.lowerBound])
	}

	/// Proposes up to `min(currentDraft, remaining)` tokens continuing from the suffix of `emitted`.
	mutating func propose(emitted: [Int], remaining: Int) -> (tokens: [Int], matchStart: Int)? {
		let limitCount = min(currentDraft, remaining)
		guard !disabled, limitCount >= 2, !emitted.isEmpty, source.count >= 4 else { return nil }
		let maxN = min(3, emitted.count)
		// Allow 1-gram matching strictly within a small forward window near `cursor`
		// so editing a single word (e.g. capitalization or typo fix) resumes drafting
		// on the very next unchanged token.
		let minN = (emitted.count <= 2 || cursor > 0) ? 1 : 2
		for n in stride(from: maxN, through: minN, by: -1) {
			if let matchEnd = findMatch(suffixLength: n, emitted: emitted, nearCursorOnly: n == 1) {
				let start = matchEnd + 1
				guard start < source.count else { continue }
				var draft: [Int] = []
				draft.reserveCapacity(limitCount)
				let limit = min(source.count, start + limitCount)
				for idx in start..<limit {
					let token = source[idx]
					if stopTokenIds.contains(token) { break }
					draft.append(token)
				}
				if draft.count >= 2 {
					consecutiveMisses = 0
					return (draft, start)
				}
			}
		}
		consecutiveMisses += 1
		// Translation / free rewrite produces no n-gram matches: bail out quickly
		// into the pipelined 1-token loop so non-copying tasks pay virtually zero overhead.
		if consecutiveMisses >= 6 {
			disabled = true
		}
		return nil
	}

	mutating func record(drafted: Int, accepted: Int, matchStart: Int) {
		rounds += 1
		draftedTotal += drafted
		acceptedTotal += accepted
		if accepted > 0 {
			cursor = min(source.count, matchStart + accepted)
		}
		// Adaptive draft window: ramp up during clean verbatim spans, contract right after an edit.
		if accepted == drafted {
			currentDraft = min(maxDraft, currentDraft + 2)
		} else {
			currentDraft = max(minDraft, currentDraft - 2)
		}
		// Adaptive circuit breaker: if a style rewrites or translates (low copy ratio),
		// stop speculating after 3 rounds and fall back to pipelined 1-token decode.
		if rounds >= 3, Double(acceptedTotal) / Double(rounds) < 0.85 {
			disabled = true
		}
	}

	private func findMatch(suffixLength n: Int, emitted: [Int], nearCursorOnly: Bool) -> Int? {
		guard source.count >= n + 2, emitted.count >= n else { return nil }
		let suffixStart = emitted.count - n
		let lastIndex = source.count - 2 // need at least 1 token after matchEnd

		if nearCursorOnly {
			let lo = max(n - 1, cursor - 4)
			let hi = min(lastIndex, cursor + 16)
			if lo <= hi {
				for end in lo...hi where matches(end: end, n: n, emitted: emitted, suffixStart: suffixStart) {
					return end
				}
			}
			return nil
		}

		// Search forward near/after `cursor` first so repeated phrases stay aligned.
		let forwardStart = max(n - 1, cursor - 6)
		if forwardStart <= lastIndex {
			for end in forwardStart...lastIndex where matches(end: end, n: n, emitted: emitted, suffixStart: suffixStart) {
				return end
			}
		}
		if forwardStart > n - 1 {
			for end in (n - 1)..<forwardStart where matches(end: end, n: n, emitted: emitted, suffixStart: suffixStart) {
				return end
			}
		}
		return nil
	}

	@inline(__always)
	private func matches(end: Int, n: Int, emitted: [Int], suffixStart: Int) -> Bool {
		let srcStart = end - n + 1
		for offset in 0..<n {
			if source[srcStart + offset] != emitted[suffixStart + offset] {
				return false
			}
		}
		return true
	}
}

/// Telemetry for Prompt Lookup Speculative Decoding (benchmarks and tests).
public struct LocalLLMSpeculativeStats: Equatable, Sendable {
	public var rounds: Int = 0
	public var draftedTokens: Int = 0
	public var acceptedTokens: Int = 0
	public var disabledByFallback: Bool = false

	public init(rounds: Int = 0, draftedTokens: Int = 0, acceptedTokens: Int = 0, disabledByFallback: Bool = false) {
		self.rounds = rounds
		self.draftedTokens = draftedTokens
		self.acceptedTokens = acceptedTokens
		self.disabledByFallback = disabledByFallback
	}
}

extension LocalLLMEngine {
	/// Builds the exact EOS stop-token set used by `MLXLMCommon.generate`.
	static func buildStopTokenIds(context: ModelContext) -> Set<Int> {
		var stop = context.configuration.eosTokenIds
		if let eos = context.tokenizer.eosTokenId {
			stop.insert(eos)
		}
		for token in context.configuration.extraEOSTokens {
			if let id = context.tokenizer.convertTokenToId(token) {
				stop.insert(id)
			}
		}
		return stop
	}

	/// Runs greedy generation with Prompt Lookup Speculative Decoding (PLD).
	/// Mathematically equivalent to greedy argmax decoding: every drafted block
	/// is verified against the target model's exact argmax predictions; rejected
	/// draft tokens are either trimmed in O(1) (attention / rewindable caches) or
	/// rolled back via zero-copy cache snapshot + folded into the next forward
	/// (Mamba / Gated-DeltaNet hybrid caches).
	static func generateWithPromptLookup(
		input: [Int],
		totalPromptTokens: Int,
		reusedPromptTokens: Int,
		user: String,
		maxTokens: Int,
		stopSequences: [String],
		options: LocalLLMGenerationOptions,
		cache initialCache: [KVCache],
		context: ModelContext,
		started: Date,
		onText: (@Sendable (String) -> Void)?
	) throws -> (String, LocalLLMGenerationStats) {
		var cache = initialCache
		let stopTokenIds = buildStopTokenIds(context: context)
		let unknownId = context.tokenizer.unknownTokenId

		// Prefill prompt suffix in chunks, yielding the first generated token.
		let step = max(options.prefillStepSize ?? 512, 1)
		var pos = 0
		while input.count - pos > step {
			try Task.checkCancellation()
			autoreleasepool {
				let end = pos + step
				let chunk = Array(input[pos..<end]).map(Int32.init)
				_ = context.model(MLXArray(chunk)[.newAxis], cache: cache)
				eval(cache.flatMap { $0.state })
				MLX.Memory.clearCache()
				pos = end
			}
		}
		let lastChunk = Array(input[pos..<input.count]).map(Int32.init)
		let prefillLogits = context.model(MLXArray(lastChunk)[.newAxis], cache: cache)
		let firstTokenArr = prefillLogits[0, -1, 0...].argMax(axis: -1)
		eval([firstTokenArr] + cache.flatMap { $0.state })
		var currentToken = firstTokenArr.item(Int.self)
		let firstTokenTime = Date().timeIntervalSince(started)

		let body = PromptLookupMatcher.extractBody(from: user)
		let sourceTokens = context.tokenizer.encode(text: body, addSpecialTokens: false)
		let isTrimmableCache = cache.allSatisfy { $0.isTrimmable(after: max(options.promptLookupDraftTokens, 4) + 1) }
		let maxDraft = max(options.promptLookupDraftTokens, 4)
		let minDraft = isTrimmableCache ? min(6, maxDraft) : min(4, maxDraft)
		var matcher = PromptLookupMatcher(source: sourceTokens, stopTokenIds: stopTokenIds, minDraft: minDraft, maxDraft: maxDraft)

		var detokenizer = context.tokenizer.makeStreamingDetokenizer()
		var emittedTokens: [Int] = []
		emittedTokens.reserveCapacity(min(maxTokens, 512))
		var result = ""
		var generated = 0
		let longestStop = stopSequences.map(\.count).max() ?? 0
		var hitStopSequence = false
		var loopDetected = false
		// Presence penalty over generated tokens: per-token counts of the last `window` emitted
		// tokens live on the GPU and are updated once per emitted token.
		let presence = options.sampling.presencePenalty
		let window = max(options.sampling.penaltyWindow, 1)
		let vocabulary = presence == nil ? 0 : (prefillLogits.dim(-1))
		var presenceCounts = presence == nil ? MLXArray(0) : MLXArray.zeros([vocabulary], type: Int32.self)
		var windowTokens: [Int] = []
		var windowCounts: [Int: Int] = [:]
		func remember(_ token: Int) {
			guard presence != nil, token >= 0, token < vocabulary else { return }
			presenceCounts = presenceCounts.at[MLXArray(Int32(token))].add(MLXArray(Int32(1)))
			windowCounts[token, default: 0] += 1
			windowTokens.append(token)
			if windowTokens.count > window {
				let dropped = windowTokens.removeFirst()
				presenceCounts = presenceCounts.at[MLXArray(Int32(dropped))].add(MLXArray(Int32(-1)))
				if let count = windowCounts[dropped], count > 1 { windowCounts[dropped] = count - 1 } else { windowCounts[dropped] = nil }
			}
		}
		/// Greedy choice per row of `logits` ([rows, vocabulary]) with the presence penalty applied in the
		/// logits' own type, as the library's penalty does; row r also counts `drafts[0..<r]`.
		func choose(_ logits: MLXArray, drafts: [Int] = []) -> MLXArray {
			guard let presence else { return logits.argMax(axis: -1) }
			let rows = logits.dim(0)
			let zero = MLXArray(Float(0)).asType(logits.dtype)
			let base = MLX.where(presenceCounts .> 0, MLXArray(presence).asType(logits.dtype), zero)
			var penalized = logits - base
			if rows > 1, !drafts.isEmpty {
				var flat: [Int32] = []
				for row in 1 ..< rows {
					var added = Set<Int>()
					for index in 0 ..< min(row, drafts.count) {
						let token = drafts[index]
						if token < vocabulary, windowCounts[token] == nil, added.insert(token).inserted {
							flat.append(Int32(row * vocabulary + token))
						}
					}
				}
				if !flat.isEmpty {
					let step = MLXArray.full([flat.count], values: MLXArray(-presence)).asType(logits.dtype)
					penalized = penalized.flattened().at[MLXArray(flat)].add(step).reshaped(rows, vocabulary)
				}
			}
			return penalized.argMax(axis: -1)
		}

		func isStop(_ token: Int) -> Bool {
			token == unknownId || stopTokenIds.contains(token)
		}

		func emit(_ token: Int) -> Bool {
			if Task.isCancelled || isStop(token) || generated >= maxTokens { return false }
			generated += 1
			emittedTokens.append(token)
			remember(token)
			detokenizer.append(token: token)
			if let chunk = detokenizer.next() {
				result += chunk
				if longestStop > 0,
					let range = LocalLLMEngine.stopRange(in: result, stopSequences: stopSequences, window: longestStop + chunk.count)
				{
					result = String(result[..<range.lowerBound])
					hitStopSequence = true
					return false
				}
				if options.loopGuard, generated % 16 == 0, LocalLLMLoopDetector.isLooping(result, input: user) {
					loopDetected = true
					return false
				}
				onText?(result)
			}
			return generated < maxTokens
		}

		// Tokens committed in `emittedTokens` whose state has not yet been written
		// into `cache` (used only after a partial rejection on non-trimmable caches
		// like Qwen3.5 MambaCache, and flushed on the immediately following forward).
		var uncommitted: [Int] = []

		while !Task.isCancelled {
			let shouldContinue = autoreleasepool { () -> Bool in
				if !emit(currentToken) { return false }

				if matcher.disabled, presence != nil {
					// 1-token fallback with the penalty (no pipelining: each choice needs the previous token).
					var seed = (uncommitted + [currentToken]).map(Int32.init)
					uncommitted.removeAll()
					while !Task.isCancelled {
						let stepLogits = context.model(MLXArray(seed)[.newAxis], cache: cache)
						let next = choose(stepLogits[0, (stepLogits.dim(1) - 1)..., 0...])[0]
						eval([next] + cache.flatMap { $0.state })
						let token = next.item(Int.self)
						if !emit(token) { break }
						seed = [Int32(token)]
					}
					return false
				}

				if matcher.disabled {
					// Pipelined 1-token fallback (overlaps GPU decode with CPU readback).
					let seed = (uncommitted + [currentToken]).map(Int32.init)
					uncommitted.removeAll()
					var pending = context.model(MLXArray(seed)[.newAxis], cache: cache)[0, -1, 0...].argMax(axis: -1)
					asyncEval([pending] + cache.flatMap { $0.state })
					while !Task.isCancelled {
						let previous = pending
						let stepLogits = context.model(previous.reshaped([1, 1]), cache: cache)
						pending = stepLogits[0, -1, 0...].argMax(axis: -1)
						asyncEval([pending] + cache.flatMap { $0.state })
						if !emit(previous.item(Int.self)) { break }
					}
					return false
				}

				if !uncommitted.isEmpty {
					// Commit rolled-back tokens + `currentToken` in one forward pass.
					let flushTokens = (uncommitted + [currentToken]).map(Int32.init)
					uncommitted.removeAll()
					let logits = context.model(MLXArray(flushTokens)[.newAxis], cache: cache)
					let nextArr = choose(logits[0, (logits.dim(1) - 1)..., 0...])[0]
					eval([nextArr] + cache.flatMap { $0.state })
					currentToken = nextArr.item(Int.self)
					return true
				}

				let remaining = maxTokens - generated
				if let proposal = matcher.propose(emitted: emittedTokens, remaining: remaining) {
					let canTrim = cache.allSatisfy { $0.isTrimmable(after: proposal.tokens.count + 1) }
					let backup: [KVCache]? = canTrim ? nil : cache.map { $0.copy() }
					let verifyTokens = [currentToken] + proposal.tokens
					let logits = context.model(MLXArray(verifyTokens.map(Int32.init))[.newAxis], cache: cache)
					let predictedArr = choose(logits[0, 0..., 0...], drafts: proposal.tokens).asType(.int32)
					eval([predictedArr] + cache.flatMap { $0.state })
					let preds = predictedArr.asArray(Int32.self).map(Int.init)

					var accepted = 0
					while accepted < proposal.tokens.count && preds[accepted] == proposal.tokens[accepted] {
						accepted += 1
					}
					matcher.record(drafted: proposal.tokens.count, accepted: accepted, matchStart: proposal.matchStart)

					for idx in 0..<accepted {
						if !emit(proposal.tokens[idx]) { return false }
					}

					let bonus = preds[accepted]
					let rejected = proposal.tokens.count - accepted
					if rejected > 0 {
						if canTrim {
							for layer in cache {
								layer.trim(rejected)
							}
						} else if let backup {
							cache = backup
							uncommitted = Array(verifyTokens.prefix(accepted + 1))
						}
					}
					currentToken = bonus
					return true
				}

				// Plain 1-token step when no n-gram matches yet.
				let logits = context.model(MLXArray([Int32(currentToken)])[.newAxis], cache: cache)
				let nextArr = choose(logits[0, (logits.dim(1) - 1)..., 0...])[0]
				eval([nextArr] + cache.flatMap { $0.state })
				currentToken = nextArr.item(Int.self)
				return true
			}
			if !shouldContinue { break }
		}

		if !hitStopSequence, let tail = detokenizer.finish(), !tail.isEmpty {
			result += tail
			if longestStop > 0,
				let range = LocalLLMEngine.stopRange(in: result, stopSequences: stopSequences, window: longestStop + tail.count)
			{
				result = String(result[..<range.lowerBound])
			}
			onText?(result)
		}

		let total = Date().timeIntervalSince(started)
		var stats = LocalLLMGenerationStats(
			promptTokens: totalPromptTokens,
			reusedPromptTokens: reusedPromptTokens,
			generatedTokens: generated,
			timeToFirstToken: firstTokenTime,
			totalSeconds: total,
			speculative: LocalLLMSpeculativeStats(
				rounds: matcher.rounds,
				draftedTokens: matcher.draftedTotal,
				acceptedTokens: matcher.acceptedTotal,
				disabledByFallback: matcher.disabled
			)
		)
		stats.loopDetected = loopDetected
		return (result, stats)
	}
}
