import Foundation
import HexCore
import XCTest
@testable import Hex

/// External endpoint against a stubbed server (offline): loopback rule, streaming, errors.
final class LocalEndpointClientTests: XCTestCase {
  final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
      Self.requests.append(request)
      let (status, body) = Self.handler?(request) ?? (500, Data())
      let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: body)
      client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
  }

  private var session: URLSession!

  override func setUp() {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    session = URLSession(configuration: configuration)
    StubProtocol.requests = []
    StubProtocol.handler = nil
  }

  private func settings(address: String = "http://127.0.0.1:8072", preset: LocalEndpointPreset = .omlx) -> LocalEndpointSettings {
    var endpoint = LocalEndpointSettings()
    endpoint.preset = preset
    endpoint.address = address
    endpoint.model = "test-model"
    endpoint.apiKey = "k-123"
    return endpoint
  }

  func testRemoteAddressIsRefusedBeforeAnyRequest() async {
    do {
      _ = try await LocalEndpointClient.generate(settings(address: "https://api.example.com"), system: "s", user: "u", maxTokens: 8,
                                                  stopSequences: [], gpuPowerLimitWatts: nil, session: session, onText: nil)
      XCTFail("A remote address must be refused")
    } catch {
      XCTAssertTrue(StubProtocol.requests.isEmpty)
    }
  }

  func testStreamedReplyStopsAtStopSequenceAndSendsKeyAndBody() async throws {
    StubProtocol.handler = { _ in
      let lines = [
        #"data: {"choices":[{"delta":{"content":"Guten "}}]}"#,
        #"data: {"choices":[{"delta":{"content":"Tag.<end>rest"}}]}"#,
        "data: [DONE]",
      ]
      return (200, Data((lines.joined(separator: "\n\n") + "\n\n").utf8))
    }
    let text = try await LocalEndpointClient.generate(settings(), system: "s", user: "u", maxTokens: 8,
                                                      stopSequences: ["<end>"], gpuPowerLimitWatts: 10, session: session, onText: nil)
    XCTAssertEqual(text, "Guten Tag.")
    let request = try XCTUnwrap(StubProtocol.requests.first)
    XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:8072/v1/chat/completions")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k-123")
  }

  func testServerErrorAndEmptyReplyFail() async {
    StubProtocol.handler = { _ in (503, Data()) }
    await XCTAssertThrowsAsync(try await LocalEndpointClient.generate(self.settings(), system: "s", user: "u", maxTokens: 8,
                                                                    stopSequences: [], gpuPowerLimitWatts: nil, session: self.session, onText: nil))
    StubProtocol.handler = { _ in (200, Data("data: [DONE]\n\n".utf8)) }
    await XCTAssertThrowsAsync(try await LocalEndpointClient.generate(self.settings(), system: "s", user: "u", maxTokens: 8,
                                                                    stopSequences: [], gpuPowerLimitWatts: nil, session: self.session, onText: nil))
  }

  func testModelListUsesTheV1PathOnce() async throws {
    StubProtocol.handler = { _ in (200, Data(#"{"data":[{"id":"b"},{"id":"a"}]}"#.utf8)) }
    let models = try await LocalEndpointClient.models(settings(address: "http://localhost:1234/v1", preset: .lmStudio), session: session)
    XCTAssertEqual(models, ["a", "b"])
    XCTAssertEqual(StubProtocol.requests.first?.url?.absoluteString, "http://localhost:1234/v1/models")
  }

  func testConnectionTestReturnsTheModelsAndTheTime() async throws {
    StubProtocol.handler = { _ in (200, Data(#"{"data":[{"id":"m"}]}"#.utf8)) }
    let result = try await LocalEndpointClient.test(settings(), session: session)
    XCTAssertEqual(result.models, ["m"])
    XCTAssertGreaterThanOrEqual(result.milliseconds, 0)
  }

  func testAppleIntelligenceAppearsOnlyAsItsOwnSource() {
    var post = PostProcessingSettings()
    XCTAssertFalse(LLMModelCatalog.all(settings: post).contains { $0.isAppleIntelligence })
    post.source = .appleIntelligence
    XCTAssertEqual(post.effectiveBoxModel, AppleIntelligenceModel.id)
    XCTAssertTrue(LLMModelCatalog.all(settings: post).contains { $0.isAppleIntelligence })
  }

  /// Opt-in against a real server on this Mac: `LOCAL_ASR_ENDPOINT_URL` (and optionally `LOCAL_ASR_ENDPOINT_PRESET`).
  func testRealLocalServerWhenConfigured() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let address = env["LOCAL_ASR_ENDPOINT_URL"] else { throw XCTSkip("Set LOCAL_ASR_ENDPOINT_URL to test a running local server") }
    var endpoint = LocalEndpointSettings()
    endpoint.preset = LocalEndpointPreset(rawValue: env["LOCAL_ASR_ENDPOINT_PRESET"] ?? "") ?? .openAI
    endpoint.address = address
    let models = try await LocalEndpointClient.models(endpoint)
    endpoint.model = try XCTUnwrap(env["LOCAL_ASR_ENDPOINT_MODEL"] ?? models.first)
    let style = AIStyleCatalog.builtIns.first { $0.id == AIStyleCatalog.cleanID }!
    let text = try await LocalEndpointClient.generate(
      endpoint, system: PolishPrompt.system(for: style, settings: PostProcessingSettings()),
      user: PolishPrompt.user("also ich wollte nur kurz sagen dass das meeting morgen um zehn uhr ist"),
      maxTokens: 80, stopSequences: PolishOutputSanitizer.generationStopSequences, gpuPowerLimitWatts: nil, onText: nil
    )
    XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    XCTAssertFalse(text.contains("<think>"))
  }

  func testEndpointAppearsAsModelChoiceOnlyWhenUsable() {
    var post = PostProcessingSettings()
    XCTAssertFalse(LLMModelCatalog.all(settings: post).contains { $0.isEndpoint })
    post.endpoint = settings()
    // Only with the Server source.
    XCTAssertFalse(LLMModelCatalog.all(settings: post).contains { $0.isEndpoint })
    post.source = .server
    XCTAssertEqual(post.effectiveAutoModel, LLMModelCatalog.endpointModelID)
    let choice = LLMModelCatalog.all(settings: post).first { $0.isEndpoint }
    XCTAssertEqual(choice?.displayName, "Local server · test-model")
    post.endpoint.address = "http://192.168.0.2:8072"
    XCTAssertFalse(LLMModelCatalog.all(settings: post).contains { $0.isEndpoint })
  }
}

private func XCTAssertThrowsAsync<T>(_ expression: @autoclosure () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async {
  do {
    _ = try await expression()
    XCTFail("Expected an error", file: file, line: line)
  } catch {}
}
