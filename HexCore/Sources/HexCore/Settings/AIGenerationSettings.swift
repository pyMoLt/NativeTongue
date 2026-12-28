import Foundation

/// Where AI post-processing runs.
public enum AISource: String, Codable, CaseIterable, Equatable, Sendable {
	/// Apple's on-device model through Foundation Models (no settings, no sampling).
	case appleIntelligence
	/// Models installed in the app (MLX).
	case app
	/// An OpenAI-compatible server on this Mac.
	case server
}

/// Which value set a model generates with.
public enum SamplingValueSet: String, Codable, CaseIterable, Equatable, Sendable {
	/// Greedy decoding with a repetition guard: faithful clean-ups without loops.
	case appDefault
	/// The values its developer recommends for the model family.
	case vendor
	/// The user's own values.
	case custom
	/// Server only: send no sampling values, the server decides.
	case serverDefault
}

/// Reasoning before the answer ("thinking").
public enum ThinkingChoice: String, Codable, CaseIterable, Equatable, Sendable {
	/// Server only: leave it to the server.
	case serverDefault
	case off
	case on
}

/// Sampling of one model (AI Post-Processing → Sampling parameters). Values outside the
/// chosen set are kept, so switching back to "Custom" restores them.
public struct ModelGenerationSettings: Codable, Equatable, Sendable {
	public var valueSet: SamplingValueSet
	public var temperature: Double
	public var topP: Double
	public var topK: Int
	public var minP: Double
	public var presencePenalty: Double?
	public var repetitionPenalty: Double?
	public var frequencyPenalty: Double?
	/// Tokens the penalties look back over.
	public var penaltyWindow: Int
	/// Upper bound for the answer; nil = derived from the text length and style.
	public var maxTokens: Int?
	public var thinking: ThinkingChoice
	/// Extra chat template variables, e.g. `enable_thinking` or `reasoning_effort`.
	public var templateKwargs: [String: String]
	/// Extra request fields sent to a server as they are (numbers and true/false are typed).
	public var extraParameters: [String: String]
	/// Long texts are split into sections; off = always one pass (very small models).
	public var splitLongTexts: Bool
	/// Texts from this many words on are split; nil = the app's default.
	public var splitFromWords: Int?
	/// Guide size of a section.
	public var sectionSize: SectionSize

	public init(
		valueSet: SamplingValueSet = .appDefault,
		temperature: Double = 0, topP: Double = 1, topK: Int = 0, minP: Double = 0,
		presencePenalty: Double? = 1.5, repetitionPenalty: Double? = nil, frequencyPenalty: Double? = nil,
		penaltyWindow: Int = 1_024, maxTokens: Int? = nil, thinking: ThinkingChoice = .off,
		templateKwargs: [String: String] = [:], extraParameters: [String: String] = [:],
		splitLongTexts: Bool = true, splitFromWords: Int? = nil, sectionSize: SectionSize = .automatic
	) {
		self.valueSet = valueSet
		self.temperature = temperature
		self.topP = topP
		self.topK = topK
		self.minP = minP
		self.presencePenalty = presencePenalty
		self.repetitionPenalty = repetitionPenalty
		self.frequencyPenalty = frequencyPenalty
		self.penaltyWindow = penaltyWindow
		self.maxTokens = maxTokens
		self.thinking = thinking
		self.templateKwargs = templateKwargs
		self.extraParameters = extraParameters
		self.splitLongTexts = splitLongTexts
		self.splitFromWords = splitFromWords
		self.sectionSize = sectionSize
	}

	/// Defaults for a server model: the server decides sampling and thinking.
	public static let serverDefault = ModelGenerationSettings(valueSet: .serverDefault, thinking: .serverDefault)

	private enum CodingKeys: String, CodingKey {
		case valueSet, temperature, topP, topK, minP, presencePenalty, repetitionPenalty, frequencyPenalty
		case penaltyWindow, maxTokens, thinking, templateKwargs, extraParameters
		case splitLongTexts, splitFromWords, sectionSize
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = ModelGenerationSettings()
		func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
			(try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
		}
		valueSet = value(.valueSet, d.valueSet)
		temperature = value(.temperature, d.temperature)
		topP = value(.topP, d.topP)
		topK = value(.topK, d.topK)
		minP = value(.minP, d.minP)
		presencePenalty = c.contains(.presencePenalty) ? (try? c.decodeIfPresent(Double.self, forKey: .presencePenalty)) ?? nil : d.presencePenalty
		repetitionPenalty = (try? c.decodeIfPresent(Double.self, forKey: .repetitionPenalty)) ?? nil
		frequencyPenalty = (try? c.decodeIfPresent(Double.self, forKey: .frequencyPenalty)) ?? nil
		penaltyWindow = value(.penaltyWindow, d.penaltyWindow)
		maxTokens = (try? c.decodeIfPresent(Int.self, forKey: .maxTokens)) ?? nil
		thinking = value(.thinking, d.thinking)
		templateKwargs = value(.templateKwargs, d.templateKwargs)
		extraParameters = value(.extraParameters, d.extraParameters)
		splitLongTexts = value(.splitLongTexts, d.splitLongTexts)
		splitFromWords = (try? c.decodeIfPresent(Int.self, forKey: .splitFromWords)) ?? nil
		sectionSize = value(.sectionSize, d.sectionSize)
	}

	public func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(valueSet, forKey: .valueSet)
		try c.encode(temperature, forKey: .temperature)
		try c.encode(topP, forKey: .topP)
		try c.encode(topK, forKey: .topK)
		try c.encode(minP, forKey: .minP)
		try c.encode(presencePenalty, forKey: .presencePenalty)
		try c.encode(repetitionPenalty, forKey: .repetitionPenalty)
		try c.encode(frequencyPenalty, forKey: .frequencyPenalty)
		try c.encode(penaltyWindow, forKey: .penaltyWindow)
		try c.encodeIfPresent(maxTokens, forKey: .maxTokens)
		try c.encode(thinking, forKey: .thinking)
		try c.encode(templateKwargs, forKey: .templateKwargs)
		try c.encode(extraParameters, forKey: .extraParameters)
		try c.encode(splitLongTexts, forKey: .splitLongTexts)
		try c.encodeIfPresent(splitFromWords, forKey: .splitFromWords)
		try c.encode(sectionSize, forKey: .sectionSize)
	}
}

extension ModelGenerationSettings {
	/// These settings with the value set `.custom`, the fields filled from the set in use, so
	/// editing starts from the values the model ran with.
	public func customized(family: SamplingFamily?) -> ModelGenerationSettings {
		var source = self
		switch valueSet {
		case .custom: return self
		case .vendor: source = family?.vendorValues ?? ModelGenerationSettings()
		case .appDefault, .serverDefault: source = ModelGenerationSettings()
		}
		var result = self
		result.valueSet = .custom
		result.temperature = source.temperature
		result.topP = source.topP
		result.topK = source.topK
		result.minP = source.minP
		result.presencePenalty = source.presencePenalty
		result.repetitionPenalty = source.repetitionPenalty
		result.frequencyPenalty = source.frequencyPenalty
		result.penaltyWindow = source.penaltyWindow
		return result
	}

	/// `key=value` pairs separated by commas or new lines (template and extra parameters).
	public static func parsePairs(_ text: String) -> [String: String] {
		var result: [String: String] = [:]
		for part in text.split(whereSeparator: { $0 == "," || $0 == "\n" }) {
			let pieces = part.split(separator: "=", maxSplits: 1)
			guard pieces.count == 2 else { continue }
			let key = pieces[0].trimmingCharacters(in: .whitespaces)
			let value = pieces[1].trimmingCharacters(in: .whitespaces)
			if !key.isEmpty { result[key] = value }
		}
		return result
	}

	/// The pairs as `key=value, key=value`, sorted by key.
	public static func formatPairs(_ pairs: [String: String]) -> String {
		pairs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
	}
}

/// Model families with developer-recommended sampling values (model cards, non-thinking use).
public enum SamplingFamily: String, Equatable, Sendable {
	case qwenSmall, qwen, gemma, lfm, miniCPM

	/// The family of a catalog model or server model name; nil when no recommendation is known.
	public static func of(_ identifier: String) -> SamplingFamily? {
		let id = identifier.lowercased()
		if id.contains("qwen") {
			// 0.8B and 2B, but not 12B or 122B.
			let small = id.range(of: #"(?<![0-9.])(0[._]8|2)b"#, options: .regularExpression) != nil
			return small ? .qwenSmall : .qwen
		}
		if id.contains("gemma") { return .gemma }
		if id.contains("lfm") { return .lfm }
		if id.contains("minicpm") { return .miniCPM }
		return nil
	}

	/// Developer values for this family.
	public var vendorValues: ModelGenerationSettings {
		switch self {
		case .qwenSmall:
			ModelGenerationSettings(valueSet: .vendor, temperature: 1.0, topP: 1.0, topK: 20, minP: 0, presencePenalty: 2.0)
		case .qwen, .miniCPM:
			ModelGenerationSettings(valueSet: .vendor, temperature: 0.7, topP: 0.8, topK: 20, minP: 0, presencePenalty: 1.5)
		case .gemma:
			ModelGenerationSettings(valueSet: .vendor, temperature: 1.0, topP: 0.95, topK: 64, minP: 0, presencePenalty: nil)
		case .lfm:
			ModelGenerationSettings(valueSet: .vendor, temperature: 0.1, topP: 1.0, topK: 50, minP: 0, presencePenalty: nil, repetitionPenalty: 1.05)
		}
	}
}

/// The values one request generates with.
public struct ResolvedSampling: Equatable, Sendable {
	public var temperature: Double
	public var topP: Double
	public var topK: Int
	public var minP: Double
	public var presencePenalty: Double?
	public var repetitionPenalty: Double?
	public var frequencyPenalty: Double?
	public var penaltyWindow: Int
	/// Penalties count only generated tokens (built-in models).
	public var penaltiesOnGeneratedTokens: Bool
	/// False: a server gets no sampling fields at all.
	public var sendsSampling: Bool
	/// nil: thinking is left to the server.
	public var thinking: Bool?
	public var maxTokens: Int?
	public var templateKwargs: [String: String]
	public var extraParameters: [String: String]

	/// Greedy decoding with a presence penalty on generated tokens: no loops, faithful clean-ups.
	public static let appDefault = ResolvedSampling(
		temperature: 0, topP: 1, topK: 0, minP: 0, presencePenalty: 1.5, repetitionPenalty: nil, frequencyPenalty: nil,
		penaltyWindow: 1_024, penaltiesOnGeneratedTokens: true, sendsSampling: true, thinking: false, maxTokens: nil,
		templateKwargs: [:], extraParameters: [:]
	)
}

extension ModelGenerationSettings {
	/// What a request uses for these settings: the app default, the family's developer values or
	/// the user's own; for a server optionally nothing (server default).
	public func resolved(family: SamplingFamily?, isServer: Bool) -> ResolvedSampling {
		var thinkingValue: Bool? {
			switch thinking {
			case .serverDefault: isServer ? nil : false
			case .off: false
			case .on: true
			}
		}
		var result: ResolvedSampling
		switch valueSet {
		case .appDefault:
			result = .appDefault
		case .vendor:
			let vendor = family?.vendorValues ?? ModelGenerationSettings()
			result = vendor.values(isServer: isServer)
		case .custom:
			result = values(isServer: isServer)
		case .serverDefault:
			result = .appDefault
			result.sendsSampling = !isServer
		}
		result.thinking = thinkingValue
		result.maxTokens = maxTokens
		result.templateKwargs = templateKwargs
		result.extraParameters = isServer ? extraParameters : [:]
		return result
	}

	private func values(isServer: Bool) -> ResolvedSampling {
		ResolvedSampling(
			temperature: max(0, temperature), topP: min(max(topP, 0), 1), topK: max(topK, 0), minP: min(max(minP, 0), 1),
			presencePenalty: presencePenalty, repetitionPenalty: repetitionPenalty, frequencyPenalty: frequencyPenalty,
			penaltyWindow: max(penaltyWindow, 16), penaltiesOnGeneratedTokens: true, sendsSampling: true,
			thinking: nil, maxTokens: nil, templateKwargs: [:], extraParameters: [:]
		)
	}
}

/// One retry of an AI result that failed the check or looped (AI Post-Processing → Sampling parameters).
public struct AIRetrySettings: Codable, Equatable, Sendable {
	/// Automatic post-processing of Normal-mode dictations.
	public var normalDictation = false
	/// Literal mode and the Dictation Box.
	public var literalDictation = true
	/// File transcriptions.
	public var files = true

	public init(normalDictation: Bool = false, literalDictation: Bool = true, files: Bool = true) {
		self.normalDictation = normalDictation
		self.literalDictation = literalDictation
		self.files = files
	}

	private enum CodingKeys: String, CodingKey { case normalDictation, literalDictation, files }

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		normalDictation = (try? c.decodeIfPresent(Bool.self, forKey: .normalDictation)) ?? false
		literalDictation = (try? c.decodeIfPresent(Bool.self, forKey: .literalDictation)) ?? true
		files = (try? c.decodeIfPresent(Bool.self, forKey: .files)) ?? true
	}
}

/// Where an AI request comes from: decides the retry rule and how strict the check is.
public enum PolishPurpose: String, Equatable, Sendable {
	/// Automatic post-processing of a Normal-mode dictation: the text is inserted unseen, so the
	/// check is strict.
	case normalDictation
	/// Automatic post-processing in Literal mode or the Dictation Box: the text stays visible.
	case literalDictation
	/// AI on a file transcription.
	case file
}

extension AIRetrySettings {
	/// Whether a failed result of this purpose is generated once more.
	public func allowsRetry(for purpose: PolishPurpose) -> Bool {
		switch purpose {
		case .normalDictation: normalDictation
		case .literalDictation: literalDictation
		case .file: files
		}
	}
}
