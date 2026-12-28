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

  /// Short instructions for the built-in clean-up styles: with the block layout written for the
  /// app models, Apple's on-device model returns the dictation almost unchanged, while a few plain
  /// sentences and the bare text work. Lists and minutes keep the full instruction, which it
  /// follows well. Edited and custom styles keep their own instruction.
  static func instruction(for style: AIStyle, fallback: String) -> (text: String, plain: Bool) {
    guard let builtIn = AIStyleCatalog.builtIn(id: style.id), builtIn.instruction == style.instruction,
          let short = shortInstructions[style.id] else { return (fallback, false) }
    return (short + " Answer in the language of the text.", true)
  }

  private static let shortInstructions: [String: String] = [
    AIStyleCatalog.cleanID: "You correct dictated text. Add punctuation and capital letters, fix obvious recognition errors and remove filler words such as \"ähm\". Keep every other word, every number and the meaning. Answer with the corrected text only.",
    AIStyleCatalog.cleanSentencesID: "Turn the dictated text into clean written sentences. Remove fillers, repetitions and false starts. Keep every fact, number, name and negation. Answer with the text only.",
  ]

  /// Runs one section on Apple's model; it must fit the on-device context (`maxWordsPerPart`).
  /// `retry` samples instead of decoding greedily, so a second attempt can differ. `timeout`
  /// (seconds) applies to this section.
  static func respond(system: String, text: String, factor: Double, retry: Bool, timeout: Int, plain: Bool = false) async throws -> String {
    let instructions = system + "\n\nThe person's locale is \(Locale.current.identifier). Answer in the language of the text."
    try Task.checkCancellation()
    let content = try await withTimeout(seconds: timeout) {
      let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
      let session = LanguageModelSession(model: model, instructions: instructions)
      let options = GenerationOptions(
        sampling: retry ? .random(top: 40, seed: 7) : .greedy,
        temperature: retry ? 0.6 : nil,
        maximumResponseTokens: PolishPrompt.maxTokens(for: text, factor: factor)
      )
      // With a short instruction the bare text: the model treats the bracketed frame as text to keep.
      return try await session.respond(to: plain ? text : PolishPrompt.user(text), options: options).content
    }
    return PolishOutputSanitizer.clean(content, input: text)
  }
}

extension PostProcessingSettings {
  /// AI post-processing is on and its source can run. With Apple Intelligence chosen but not
  /// available the app behaves as if AI post-processing were off (no AI step, no AI buttons).
  var isAIAvailable: Bool {
    enabled && (source != .appleIntelligence || AppleIntelligence.state().isAvailable)
  }
}
