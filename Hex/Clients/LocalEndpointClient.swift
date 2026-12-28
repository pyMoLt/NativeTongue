import Foundation
import HexCore

/// OpenAI-compatible server on this Mac (oMLX, LM Studio, Ollama, others) for AI post-processing.
/// Every request is checked against the loopback rule first; text is never logged.
enum LocalEndpointClient {
  enum Failure: Error, LocalizedError {
    case notLocal
    case noModel
    case server(Int)
    case emptyReply

    var errorDescription: String? {
      switch self {
      case .notLocal: String(localized: "Only servers on this Mac are allowed (localhost, 127.0.0.1 or ::1).")
      case .noModel: String(localized: "Choose a model of the local server.")
      case let .server(status): String(localized: "The local server answered with status \(status).")
      case .emptyReply: String(localized: "The local server sent no text.")
      }
    }
  }

  /// `path` below the server's OpenAI API (`…/v1/<path>`), refusing anything not on this Mac.
  static func url(_ settings: LocalEndpointSettings, path: String) throws -> URL {
    guard let base = LoopbackAddress.url(from: settings.address) else { throw Failure.notLocal }
    var url = base
    if url.lastPathComponent != "v1" { url.appendPathComponent("v1") }
    return url.appendingPathComponent(path)
  }

  private static func request(_ url: URL, settings: LocalEndpointSettings) -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: TimeInterval(settings.timeoutSeconds))
    let key = settings.apiKey
    if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    return request
  }

  /// Model ids the server offers.
  static func models(_ settings: LocalEndpointSettings, session: URLSession = .shared) async throws -> [String] {
    let (data, response) = try await session.data(for: request(try url(settings, path: "models"), settings: settings))
    if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw Failure.server(status) }
    return LocalEndpointProtocol.modelIDs(from: data)
  }

  /// Streams one completion; the text ends before the first stop sequence.
  /// Connection test: the model list and how long the server took to answer.
  static func test(_ settings: LocalEndpointSettings, session: URLSession = .shared) async throws -> (models: [String], milliseconds: Int) {
    let started = Date()
    let models = try await models(settings, session: session)
    return (models, Int(Date().timeIntervalSince(started) * 1000))
  }

  static func generate(
    _ settings: LocalEndpointSettings,
    system: String,
    user: String,
    maxTokens: Int,
    stopSequences: [String],
    gpuPowerLimitWatts: Int?,
    sampling: ResolvedSampling = .appDefault,
    session: URLSession = .shared,
    onText: (@Sendable (String) -> Void)?
  ) async throws -> String {
    guard !settings.model.isEmpty else { throw Failure.noModel }
    var request = request(try url(settings, path: "chat/completions"), settings: settings)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    request.httpBody = try JSONSerialization.data(withJSONObject: LocalEndpointProtocol.requestBody(
      preset: settings.preset, model: settings.model, system: system, user: user,
      maxTokens: maxTokens, gpuPowerLimitWatts: gpuPowerLimitWatts, sampling: sampling
    ))
    let (bytes, response) = try await session.bytes(for: request)
    if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw Failure.server(status) }
    var text = ""
    reading: for try await line in bytes.lines {
      try Task.checkCancellation()
      switch LocalEndpointProtocol.parse(line: line) {
      case let .text(chunk):
        text += chunk
        if let stop = stopSequences.compactMap({ text.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
          text = String(text[..<stop.lowerBound])
          break reading
        }
        onText?(text)
      case .done:
        break reading
      case nil:
        continue
      }
    }
    guard !text.isEmpty else { throw Failure.emptyReply }
    return text
  }
}
