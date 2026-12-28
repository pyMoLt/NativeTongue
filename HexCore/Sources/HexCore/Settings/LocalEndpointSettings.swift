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

/// One server on this Mac (AI Post-Processing → Server). Several profiles (e.g. oMLX and
/// LM Studio) can be kept; each remembers its model and the model list it last fetched.
public struct EndpointProfile: Codable, Equatable, Identifiable, Sendable {
	public var id: String
	public var name: String
	public var preset: LocalEndpointPreset
	public var address: String
	public var model: String
	/// API key, lightly obfuscated (see `LocalEndpointKey`). Never exported.
	public var obfuscatedKey: String
	public var timeoutSeconds: Int
	/// Model names the server listed at the last fetch.
	public var knownModels: [String]
	/// Sections of a long text are sent at the same time; the server processes them together.
	public var batching: Bool

	public init(
		id: String = UUID().uuidString, name: String? = nil, preset: LocalEndpointPreset = .omlx, address: String? = nil,
		model: String = "", obfuscatedKey: String = "", timeoutSeconds: Int = 30, knownModels: [String] = [], batching: Bool = false
	) {
		self.id = id
		self.name = name ?? preset.displayName
		self.preset = preset
		self.address = address ?? preset.defaultAddress
		self.model = model
		self.obfuscatedKey = obfuscatedKey
		self.timeoutSeconds = timeoutSeconds
		self.knownModels = knownModels
		self.batching = batching
	}

	public var apiKey: String {
		get { LocalEndpointKey.reveal(obfuscatedKey) }
		set { obfuscatedKey = LocalEndpointKey.obfuscate(newValue) }
	}

	/// Pointed at this Mac and a model is chosen.
	public var isUsable: Bool {
		!model.isEmpty && LoopbackAddress.url(from: address) != nil
	}

	private enum CodingKeys: String, CodingKey {
		case id, name, preset, address, model, obfuscatedKey, timeoutSeconds, knownModels, batching
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let preset = (try? c.decodeIfPresent(LocalEndpointPreset.self, forKey: .preset)) ?? .omlx
		id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
		self.preset = preset
		name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? preset.displayName
		address = (try? c.decodeIfPresent(String.self, forKey: .address)) ?? preset.defaultAddress
		model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? ""
		obfuscatedKey = (try? c.decodeIfPresent(String.self, forKey: .obfuscatedKey)) ?? ""
		timeoutSeconds = min(600, max(5, (try? c.decodeIfPresent(Int.self, forKey: .timeoutSeconds)) ?? 30))
		knownModels = (try? c.decodeIfPresent([String].self, forKey: .knownModels)) ?? []
		batching = (try? c.decodeIfPresent(Bool.self, forKey: .batching)) ?? false
	}
}

/// Servers on this Mac for AI post-processing (AI Post-Processing → Source → Server).
/// Every field decodes with a default, so older settings files stay valid; a former single
/// endpoint becomes the profile "default".
public struct LocalEndpointSettings: Codable, Equatable, Sendable {
	public var profiles: [EndpointProfile]
	public var activeProfileID: String
	/// The former on/off switch of the single endpoint (read from older files only; the source
	/// decides now).
	public private(set) var legacyEnabled = false

	public init() {
		let profile = EndpointProfile(id: Self.firstProfileID)
		profiles = [profile]
		activeProfileID = profile.id
	}

	/// Id of the first profile; older single-endpoint settings keep it, so per-model settings stay attached.
	public static let firstProfileID = "default"

	/// The selected profile (the first one when the id is unknown).
	public var active: EndpointProfile {
		get { profiles.first { $0.id == activeProfileID } ?? profiles.first ?? EndpointProfile(id: Self.firstProfileID) }
		set {
			if let index = profiles.firstIndex(where: { $0.id == newValue.id }) {
				profiles[index] = newValue
			} else {
				profiles.append(newValue)
			}
			activeProfileID = newValue.id
		}
	}

	public var preset: LocalEndpointPreset {
		get { active.preset }
		set { active.preset = newValue }
	}
	public var address: String {
		get { active.address }
		set { active.address = newValue }
	}
	public var model: String {
		get { active.model }
		set { active.model = newValue }
	}
	public var obfuscatedKey: String {
		get { active.obfuscatedKey }
		set { active.obfuscatedKey = newValue }
	}
	public var timeoutSeconds: Int {
		get { active.timeoutSeconds }
		set { active.timeoutSeconds = newValue }
	}
	public var apiKey: String {
		get { active.apiKey }
		set { active.apiKey = newValue }
	}

	/// Key of the active profile in per-model settings.
	public var profileID: String { active.id }

	/// The active profile points at this Mac and has a model.
	public var isUsable: Bool { active.isUsable }

	/// Adds a profile for `preset` and selects it.
	@discardableResult
	public mutating func addProfile(preset: LocalEndpointPreset) -> EndpointProfile {
		let sameKind = profiles.filter { $0.preset == preset }.count
		let profile = EndpointProfile(name: sameKind == 0 ? preset.displayName : "\(preset.displayName) \(sameKind + 1)", preset: preset)
		profiles.append(profile)
		activeProfileID = profile.id
		return profile
	}

	/// Removes a profile; the last one stays (reset to defaults).
	public mutating func removeProfile(id: String) {
		profiles.removeAll { $0.id == id }
		if profiles.isEmpty { profiles = [EndpointProfile(id: Self.firstProfileID)] }
		if !profiles.contains(where: { $0.id == activeProfileID }) { activeProfileID = profiles[0].id }
	}

	/// Removes every stored key (settings export).
	public mutating func clearKeys() {
		for index in profiles.indices { profiles[index].obfuscatedKey = "" }
	}

	private enum CodingKeys: String, CodingKey {
		case profiles, activeProfileID
		// Single endpoint of older versions.
		case enabled, preset, address, model, obfuscatedKey, timeoutSeconds
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		legacyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
		if let stored = try? c.decodeIfPresent([EndpointProfile].self, forKey: .profiles), !stored.isEmpty {
			profiles = stored
		} else {
			let single = try EndpointProfile(from: decoder)
			profiles = [EndpointProfile(
				id: Self.firstProfileID, preset: single.preset, address: single.address, model: single.model,
				obfuscatedKey: single.obfuscatedKey, timeoutSeconds: single.timeoutSeconds
			)]
		}
		let stored = (try? c.decodeIfPresent(String.self, forKey: .activeProfileID)) ?? ""
		activeProfileID = profiles.contains { $0.id == stored } ? stored : profiles[0].id
	}

	public func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(profiles, forKey: .profiles)
		try c.encode(activeProfileID, forKey: .activeProfileID)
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
