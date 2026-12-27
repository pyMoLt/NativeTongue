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
		XCTAssertEqual((omlx["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"], false)
		XCTAssertEqual(omlx["gpu_power_limit_w"] as? Int, 10)
		XCTAssertEqual(omlx["temperature"] as? Int, 0)
		XCTAssertEqual(omlx["stream"] as? Bool, true)
		let studio = LocalEndpointProtocol.requestBody(preset: .lmStudio, model: "m", system: "s", user: "u", maxTokens: 64, gpuPowerLimitWatts: 10)
		XCTAssertNil(studio["gpu_power_limit_w"])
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
		XCTAssertFalse(decoded.endpoint.enabled)
		let endpoint = try JSONDecoder().decode(LocalEndpointSettings.self, from: Data(#"{"timeoutSeconds":1,"preset":"unknown"}"#.utf8))
		XCTAssertEqual(endpoint.timeoutSeconds, 5)
		XCTAssertEqual(endpoint.preset, .omlx)
		XCTAssertFalse(endpoint.isUsable)
	}
}
