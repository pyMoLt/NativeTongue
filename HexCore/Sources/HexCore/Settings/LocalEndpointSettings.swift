import Foundation

/// Server presets for the external endpoint (servers on this Mac only).
public enum LocalEndpointPreset: String, Codable, CaseIterable, Equatable, Sendable {
	case omlx
	case lmStudio
	case ollama
	case openAI

	public var displayName: String {
		switch self {
		case .omlx: "oMLX"
		case .lmStudio: "LM Studio"
		case .ollama: "Ollama"
		case .openAI: "OpenAI format"
		}
	}

	public var defaultAddress: String {
		switch self {
		case .omlx: "http://127.0.0.1:8072"
		case .lmStudio: "http://localhost:1234"
		case .ollama: "http://localhost:11434"
		case .openAI: "http://127.0.0.1:8080"
		}
	}
}

/// External endpoint for AI post-processing: an OpenAI-compatible server on this Mac.
/// Every field decodes with a default, so older settings files stay valid.
public struct LocalEndpointSettings: Codable, Equatable, Sendable {
	public var enabled = false
	public var preset: LocalEndpointPreset = .omlx
	public var address = LocalEndpointPreset.omlx.defaultAddress
	public var model = ""
	/// API key, lightly obfuscated (see `LocalEndpointKey`). Never exported.
	public var obfuscatedKey = ""
	public var timeoutSeconds = 30

	public init() {}

	public var apiKey: String {
		get { LocalEndpointKey.reveal(obfuscatedKey) }
		set { obfuscatedKey = LocalEndpointKey.obfuscate(newValue) }
	}

	/// Only usable when switched on, pointed at this Mac and a model is chosen.
	/// Key of this endpoint in per-model settings.
	public var profileID: String { "default" }

	public var isUsable: Bool {
		enabled && !model.isEmpty && LoopbackAddress.url(from: address) != nil
	}

	private enum CodingKeys: String, CodingKey {
		case enabled, preset, address, model, obfuscatedKey, timeoutSeconds
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = LocalEndpointSettings()
		func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
			(try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
		}
		enabled = value(.enabled, d.enabled)
		preset = value(.preset, d.preset)
		address = value(.address, d.address)
		model = value(.model, d.model)
		obfuscatedKey = value(.obfuscatedKey, d.obfuscatedKey)
		timeoutSeconds = min(600, max(5, value(.timeoutSeconds, d.timeoutSeconds)))
	}
}

/// The endpoint key is stored in the settings file instead of the Keychain (no password prompt
/// after updates). It is XORed with a fixed app salt and Base64-encoded behind `obf1:` so it is
/// not readable at a glance. This is not encryption.
public enum LocalEndpointKey {
	public static let prefix = "obf1:"
	private static let salt = Array("NativeTongue·local-endpoint".utf8)

	public static func obfuscate(_ key: String) -> String {
		guard !key.isEmpty else { return "" }
		return prefix + Data(xor(Array(key.utf8))).base64EncodedString()
	}

	public static func reveal(_ stored: String) -> String {
		guard stored.hasPrefix(prefix), let data = Data(base64Encoded: String(stored.dropFirst(prefix.count))) else { return "" }
		return String(decoding: xor(Array(data)), as: UTF8.self)
	}

	private static func xor(_ bytes: [UInt8]) -> [UInt8] {
		bytes.enumerated().map { $0.element ^ salt[$0.offset % salt.count] }
	}
}

/// Addresses on this Mac only: `localhost`, `127.0.0.0/8` and `::1`, over http or https,
/// without user name or password in the address.
public enum LoopbackAddress {
	public static func url(from text: String) -> URL? {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let components = URLComponents(string: trimmed),
		      let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
		      components.user == nil, components.password == nil,
		      let host = components.host, isLoopback(host: host),
		      let url = components.url
		else { return nil }
		return url
	}

	public static func isLoopback(host: String) -> Bool {
		let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
		if host == "localhost" || host == "::1" || host == "0:0:0:0:0:0:0:1" { return true }
		let parts = host.split(separator: ".", omittingEmptySubsequences: false)
		guard parts.count == 4, parts[0] == "127" else { return false }
		return parts.allSatisfy { part in UInt8(part).map { String($0) == part } ?? false }
	}
}

/// OpenAI chat completion request and streamed reply (server-sent events).
public enum LocalEndpointProtocol {
	/// Request body: greedy, streamed, thinking off for the preset's server.
	/// Chat request body. Sampling fields are sent only when the model does not use the server
	/// default; servers built on llama.cpp or MLX (oMLX, LM Studio, OpenAI format) also get top-k,
	/// min-p and the repetition penalty. Thinking is left out when it is the server's choice.
	public static func requestBody(
		preset: LocalEndpointPreset, model: String, system: String, user: String, maxTokens: Int, gpuPowerLimitWatts: Int? = nil,
		sampling: ResolvedSampling = .appDefault
	) -> [String: Any] {
		var body: [String: Any] = [
			"model": model,
			"messages": [["role": "system", "content": system], ["role": "user", "content": user]],
			"stream": true,
			"max_tokens": maxTokens,
		]
		if sampling.sendsSampling {
			body["temperature"] = sampling.temperature
			if sampling.topP < 1 { body["top_p"] = sampling.topP }
			if let presence = sampling.presencePenalty { body["presence_penalty"] = presence }
			if let frequency = sampling.frequencyPenalty { body["frequency_penalty"] = frequency }
			if preset != .ollama {
				if sampling.topK > 0 { body["top_k"] = sampling.topK }
				if sampling.minP > 0 { body["min_p"] = sampling.minP }
				if let repetition = sampling.repetitionPenalty {
					body[preset == .lmStudio ? "repeat_penalty" : "repetition_penalty"] = repetition
				}
			}
		}
		var templateKwargs: [String: Any] = sampling.templateKwargs.mapValues(typedValue)
		if let thinking = sampling.thinking {
			if preset == .ollama { body["think"] = thinking } else { templateKwargs["enable_thinking"] = thinking }
		}
		if preset != .ollama, !templateKwargs.isEmpty { body["chat_template_kwargs"] = templateKwargs }
		if preset == .omlx, let gpuPowerLimitWatts { body["gpu_power_limit_w"] = gpuPowerLimitWatts }
		let reserved: Set<String> = ["model", "messages", "stream"]
		for (key, value) in sampling.extraParameters where !reserved.contains(key) { body[key] = typedValue(value) }
		return body
	}

	/// "true"/"false" become Bool, integers Int, decimals Double, anything else stays text.
	static func typedValue(_ value: String) -> Any {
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

	public enum StreamEvent: Equatable, Sendable {
		case text(String)
		case done
	}

	/// One line of the event stream: content of a `data:` chunk, `[DONE]`, or nothing.
	public static func parse(line: String) -> StreamEvent? {
		let trimmed = line.trimmingCharacters(in: .whitespaces)
		guard trimmed.hasPrefix("data:") else { return nil }
		let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
		if payload == "[DONE]" { return .done }
		guard let data = payload.data(using: .utf8),
		      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let choice = (object["choices"] as? [[String: Any]])?.first
		else { return nil }
		if let delta = choice["delta"] as? [String: Any], let content = delta["content"] as? String, !content.isEmpty {
			return .text(content)
		}
		if choice["finish_reason"] is String { return .done }
		return nil
	}

	/// Model ids from a `/v1/models` reply.
	public static func modelIDs(from data: Data) -> [String] {
		guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let list = object["data"] as? [[String: Any]]
		else { return [] }
		return list.compactMap { $0["id"] as? String }.sorted()
	}
}
