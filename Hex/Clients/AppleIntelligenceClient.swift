import Foundation
import FoundationModels
import HexCore

/// Whether Apple's on-device model can run (AI Post-Processing → Source → Apple Intelligence).
enum AppleIntelligenceState: Equatable, Sendable {
  case available
  /// Apple Intelligence is switched off in System Settings.
  case notEnabled
  /// The model is not downloaded or not ready yet (also reported while Apple Intelligence is off).
  case notReady
  /// This Mac cannot run Apple Intelligence.
  case deviceNotEligible
  /// The system language is not supported.
  case languageNotSupported
  case unavailable

  var isAvailable: Bool { self == .available }

  /// What the source picker shows when the model cannot be used.
  var message: String {
    switch self {
    case .available: "Apple Intelligence runs on this Mac; nothing is sent to a server."
    case .notEnabled: "Apple Intelligence is turned off. Turn it on in System Settings, then restart NativeTongue, or choose another source."
    case .notReady: "Apple Intelligence is not ready. Turn it on in System Settings and wait for the model download, then restart NativeTongue, or choose another source."
    case .deviceNotEligible: "This Mac cannot run Apple Intelligence. Choose models in the app or a server."
    case .languageNotSupported: "Apple Intelligence does not support the system language. Choose models in the app or a server."
    case .unavailable: "Apple Intelligence is not available. Choose models in the app or a server."
    }
  }
}

/// Apple's on-device language model through Foundation Models. Only `SystemLanguageModel`
/// is used, never a server model, so every request stays on this Mac.
enum AppleIntelligence {
  /// The current availability (read fresh on every call).
  static func state() -> AppleIntelligenceState {
    let model = SystemLanguageModel.default
    switch model.availability {
    case .available:
      return model.supportsLocale(Locale.current) ? .available : .languageNotSupported
    case let .unavailable(reason):
      switch reason {
      case .appleIntelligenceNotEnabled: return .notEnabled
      case .modelNotReady: return .notReady
      case .deviceNotEligible: return .deviceNotEligible
      @unknown default: return .unavailable
      }
    }
  }

  /// Loads the on-device model ahead of the first request (dictation start), when it is available.
  static func prewarm() {
    guard state().isAvailable else { return }
    LanguageModelSession(model: SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)).prewarm()
  }

  /// Words per request: the on-device context holds about 4,000 tokens for instructions,
  /// text and answer together.
  static let maxWordsPerPart = 500

  enum Failure: Error, LocalizedError {
    /// The style works on the whole text, and the text does not fit the on-device context.
    case textTooLong

    var errorDescription: String? {
      String(localized: "The text is too long for Apple Intelligence in this style.")
    }
  }

  /// Runs the style on Apple's model. Styles that work section by section (`splits`) are split
  /// into parts that fit the context; any other style needs the whole text to fit. `retry` samples
  /// instead of decoding greedily, so a second attempt can differ. `sectionTimeout` (seconds)
  /// applies to each part.
  static func generate(
    system: String, text: String, factor: Double, splits: Bool, retry: Bool, sectionTimeout: Int,
    onText: (@Sendable (String) -> Void)?
  ) async throws -> String {
    let instructions = system + "\n\nThe person's locale is \(Locale.current.identifier). Answer in the language of the text."
    let split: PolishChunker.Split
    if splits {
      split = PolishChunker.split(text, maxWords: maxWordsPerPart * 7 / 10, hardMaxWords: maxWordsPerPart)
    } else {
      guard text.split(whereSeparator: \.isWhitespace).count <= maxWordsPerPart else { throw Failure.textTooLong }
      split = PolishChunker.Split(chunks: [text], separators: [""])
    }
    var done: [String] = []
    for part in split.chunks {
      try Task.checkCancellation()
      let content = try await withTimeout(seconds: sectionTimeout) {
        let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: instructions)
        let options = GenerationOptions(
          sampling: retry ? .random(top: 40, seed: 7) : .greedy,
          temperature: retry ? 0.6 : nil,
          maximumResponseTokens: PolishPrompt.maxTokens(for: part, factor: factor)
        )
        return try await session.respond(to: PolishPrompt.user(part), options: options).content
      }
      done.append(PolishOutputSanitizer.clean(content, input: part))
      onText?(PolishChunker.join(done, separators: split.separators))
    }
    return PolishChunker.join(done, separators: split.separators)
  }
}

extension PostProcessingSettings {
  /// AI post-processing is on and its source can run. With Apple Intelligence chosen but not
  /// available the app behaves as if AI post-processing were off (no AI step, no AI buttons).
  var isAIAvailable: Bool {
    enabled && (source != .appleIntelligence || AppleIntelligence.state().isAvailable)
  }
}
