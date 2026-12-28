import XCTest
@testable import HexCore

final class LocalEndpointTests: XCTestCase {
	func testOnlyAddressesOnThisMacAreAllowed() {
		for allowed in ["http://localhost:1234", "http://127.0.0.1:8072", "https://127.10.0.3/v1", "http://[::1]:11434", "http://LOCALHOST:8080"] {
			XCTAssertNotNil(LoopbackAddress.url(from: allowed), allowed)
		}
		for refused in ["http://192.168.1.10:1234", "https://api.example.com", "http://localhost.example.com", "http://127.0.0.1.example.com",
		                "ftp://localhost", "http://user:pw@localhost:1234", "http://10.0.0.1", "http://128.0.0.1", "http://127.0.0.256", "localhost:1234", ""] {
			XCTAssertNil(LoopbackAddress.url(from: refused), refused)
		}
	}

	func testKeyIsObfuscatedNotPlain() {
		var endpoint = LocalEndpointSettings()
		endpoint.apiKey = "sk-local-123"
		XCTAssertTrue(endpoint.obfuscatedKey.hasPrefix("obf1:"))
		XCTAssertFalse(endpoint.obfuscatedKey.contains("sk-local"))
		XCTAssertEqual(endpoint.apiKey, "sk-local-123")
		endpoint.apiKey = ""
		XCTAssertEqual(endpoint.obfuscatedKey, "")
		XCTAssertEqual(LocalEndpointKey.reveal("plain"), "")
	}

	func testExportLeavesTheKeyOutAndImportKeepsTheLocalKey() throws {
		var settings = HexSettings()
		settings.postProcessing.endpoint.apiKey = "secret-key"
		let transfer = SettingsTransfer(settings: settings, userLexicon: UserLexicon())
		let json = String(decoding: try transfer.encoded(), as: UTF8.self)
		XCTAssertFalse(json.contains(LocalEndpointKey.obfuscate("secret-key")))
		XCTAssertEqual(transfer.settings.postProcessing.endpoint.obfuscatedKey, "")
		let applied = try SettingsTransfer.decode(transfer.encoded()).settingsToApply(onto: settings)
		XCTAssertEqual(applied.postProcessing.endpoint.apiKey, "secret-key")
	}

	func testRequestBodyTurnsThinkingOffPerPreset() {
		let ollama = LocalEndpointProtocol.requestBody(preset: .ollama, model: "m", system: "s", user: "u", maxTokens: 64)
		XCTAssertEqual(ollama["think"] as? Bool, false)
		XCTAssertNil(ollama["chat_template_kwargs"])
		let omlx = LocalEndpointProtocol.requestBody(preset: .omlx, model: "m", system: "s", user: "u", maxTokens: 64, gpuPowerLimitWatts: 10)
		XCTAssertEqual((omlx["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool, false)
		XCTAssertEqual(omlx["gpu_power_limit_w"] as? Int, 10)
		XCTAssertEqual(omlx["temperature"] as? Double, 0)
		XCTAssertEqual(omlx["presence_penalty"] as? Double, 1.5)
		XCTAssertEqual(omlx["stream"] as? Bool, true)
		let studio = LocalEndpointProtocol.requestBody(preset: .lmStudio, model: "m", system: "s", user: "u", maxTokens: 64, gpuPowerLimitWatts: 10)
		XCTAssertNil(studio["gpu_power_limit_w"])
	}

	func testServerDefaultSendsNoSamplingAndNoThinking() {
		let resolved = ModelGenerationSettings.serverDefault.resolved(family: .qwen, isServer: true)
		let body = LocalEndpointProtocol.requestBody(preset: .omlx, model: "m", system: "s", user: "u", maxTokens: 64, sampling: resolved)
		for key in ["temperature", "top_p", "top_k", "min_p", "presence_penalty", "repetition_penalty", "chat_template_kwargs"] {
			XCTAssertNil(body[key], key)
		}
		XCTAssertNil(LocalEndpointProtocol.requestBody(preset: .ollama, model: "m", system: "s", user: "u", maxTokens: 64, sampling: resolved)["think"])
	}

	func testSamplingFieldsPerServerType() {
		let settings = ModelGenerationSettings(
			valueSet: .custom, temperature: 0.7, topP: 0.8, topK: 20, minP: 0.05, presencePenalty: nil, repetitionPenalty: 1.1,
			thinking: .on, templateKwargs: ["reasoning_effort": "low"], extraParameters: ["seed": "7", "model": "other"]
		)
		let resolved = settings.resolved(family: nil, isServer: true)
		let studio = LocalEndpointProtocol.requestBody(preset: .lmStudio, model: "m", system: "s", user: "u", maxTokens: 64, sampling: resolved)
		XCTAssertEqual(studio["temperature"] as? Double, 0.7)
		XCTAssertEqual(studio["top_k"] as? Int, 20)
		XCTAssertEqual(studio["repeat_penalty"] as? Double, 1.1)
		XCTAssertEqual(studio["seed"] as? Int, 7)
		XCTAssertEqual(studio["model"] as? String, "m")
		let kwargs = studio["chat_template_kwargs"] as? [String: Any]
		XCTAssertEqual(kwargs?["enable_thinking"] as? Bool, true)
		XCTAssertEqual(kwargs?["reasoning_effort"] as? String, "low")
		let omlx = LocalEndpointProtocol.requestBody(preset: .omlx, model: "m", system: "s", user: "u", maxTokens: 64, sampling: resolved)
		XCTAssertEqual(omlx["repetition_penalty"] as? Double, 1.1)
		let ollama = LocalEndpointProtocol.requestBody(preset: .ollama, model: "m", system: "s", user: "u", maxTokens: 64, sampling: resolved)
		XCTAssertNil(ollama["top_k"])
		XCTAssertEqual(ollama["think"] as? Bool, true)
		XCTAssertNil(ollama["chat_template_kwargs"])
	}

	func testStreamLinesAndModelList() {
		XCTAssertEqual(LocalEndpointProtocol.parse(line: #"data: {"choices":[{"delta":{"content":"Hallo"},"finish_reason":null}]}"#), .text("Hallo"))
		XCTAssertEqual(LocalEndpointProtocol.parse(line: "data: [DONE]"), .done)
		XCTAssertEqual(LocalEndpointProtocol.parse(line: #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#), .done)
		XCTAssertNil(LocalEndpointProtocol.parse(line: ": keep-alive"))
		XCTAssertNil(LocalEndpointProtocol.parse(line: "data: {broken"))
		let list = Data(#"{"data":[{"id":"qwen"},{"id":"gemma"}]}"#.utf8)
		XCTAssertEqual(LocalEndpointProtocol.modelIDs(from: list), ["gemma", "qwen"])
	}

	func testOlderSettingsDecodeAndTimeoutIsClamped() throws {
		let decoded = try JSONDecoder().decode(PostProcessingSettings.self, from: Data(#"{"enabled":true}"#.utf8))
		XCTAssertEqual(decoded.source, .app)
		XCTAssertEqual(decoded.endpoint.profiles.count, 1)
		let endpoint = try JSONDecoder().decode(LocalEndpointSettings.self, from: Data(#"{"timeoutSeconds":1,"preset":"unknown"}"#.utf8))
		XCTAssertEqual(endpoint.timeoutSeconds, 5)
		XCTAssertEqual(endpoint.preset, .omlx)
		XCTAssertFalse(endpoint.isUsable)
	}

	func testFormerSingleEndpointBecomesTheDefaultProfile() throws {
		let json = #"{"enabled":true,"preset":"lmStudio","address":"http://localhost:1234","model":"qwen","obfuscatedKey":"obf1:AA==","timeoutSeconds":45}"#
		let endpoint = try JSONDecoder().decode(LocalEndpointSettings.self, from: Data(json.utf8))
		XCTAssertEqual(endpoint.profiles.count, 1)
		XCTAssertEqual(endpoint.profileID, LocalEndpointSettings.firstProfileID)
		XCTAssertEqual(endpoint.preset, .lmStudio)
		XCTAssertEqual(endpoint.model, "qwen")
		XCTAssertEqual(endpoint.timeoutSeconds, 45)
		XCTAssertTrue(endpoint.legacyEnabled)
		XCTAssertTrue(endpoint.isUsable)
	}

	func testProfilesRoundTripAndKeepTheirModels() throws {
		var endpoint = LocalEndpointSettings()
		endpoint.model = "medgemma"
		endpoint.active.knownModels = ["medgemma", "qwen"]
		let studio = endpoint.addProfile(preset: .lmStudio)
		endpoint.model = "gemma"
		XCTAssertEqual(endpoint.activeProfileID, studio.id)
		let decoded = try JSONDecoder().decode(LocalEndpointSettings.self, from: JSONEncoder().encode(endpoint))
		XCTAssertEqual(decoded, endpoint)
		var switched = decoded
		switched.activeProfileID = LocalEndpointSettings.firstProfileID
		XCTAssertEqual(switched.model, "medgemma")
		XCTAssertEqual(switched.active.knownModels, ["medgemma", "qwen"])
		switched.removeProfile(id: LocalEndpointSettings.firstProfileID)
		XCTAssertEqual(switched.activeProfileID, studio.id)
		switched.removeProfile(id: studio.id)
		XCTAssertEqual(switched.profiles.count, 1)
	}

	func testExportClearsTheKeysOfEveryProfile() {
		var settings = HexSettings()
		settings.postProcessing.endpoint.apiKey = "one"
		settings.postProcessing.endpoint.addProfile(preset: .ollama)
		settings.postProcessing.endpoint.apiKey = "two"
		let export = SettingsTransfer(settings: settings, userLexicon: UserLexicon())
		XCTAssertTrue(export.settings.postProcessing.endpoint.profiles.allSatisfy { $0.obfuscatedKey.isEmpty })
	}
}
