import Foundation
import FoundationModels
import NaturalLanguage
import ComposableArchitecture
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

  /// Words per request. Longer requests come back unchanged instead of edited (a translation
  /// stops at about 500 words), so a part holds at most 450 words, and less when the on-device
  /// context is small: instructions, text and answer share it, about two tokens per word for the
  /// text and as much again for the answer.
  static var maxWordsPerPart: Int {
    let context = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations).contextSize
    return min(450, max(200, (context - 800) / 6))
  }

  /// Names the language of the text: told the person's locale, or given German examples, the
  /// model writes in that language and so translates English text. A translation names the target.
  /// Meeting minutes get their headings in that language (the instruction names both sets).
  static func languageNote(for text: String, translating: Bool, minutes: Bool = false) -> String {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    guard let language = recognizer.dominantLanguage, (recognizer.languageHypotheses(withMaximum: 2)[language] ?? 0) >= 0.6 else { return "" }
    let headings = minutes
      ? (language == .german
        ? " Use the headings ## Zusammenfassung, ## Entscheidungen, ## Aufgaben and ## Offene Punkte."
        : " Use the headings ## Summary, ## Decisions, ## Action items and ## Open points.")
      : ""
    switch (language, translating) {
    case (.german, false): return "\n\nThe text is German. Write the whole answer in German." + headings
    case (.english, false): return "\n\nThe text is English. Write the whole answer in English." + headings
    case (.german, true): return "\n\nThe text is German. Write the whole answer in English."
    case (.english, true): return "\n\nThe text is English. Write the whole answer in German."
    default: return ""
    }
  }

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
  static func respond(
    system: String, text: String, factor: Double, retry: Bool, timeout: Int, plain: Bool = false, translating: Bool = false,
    minutes: Bool = false
  ) async throws -> String {
    let instructions = system + languageNote(for: text, translating: translating, minutes: minutes)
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

// MARK: - Apple Intelligence in the AI pipeline

private let appleLogger = HexLog.llm

/// Everything Apple-specific runs here and never from the user's model settings: parts sized
/// for the on-device model, short instructions for the built-in clean-up styles, the language
/// of the text named in the instructions. Styles, check and time limits are the shared ones.
extension LLMHost {
  /// Apple's on-device model. When it is not available the text stays as it is, as if there were
  /// no AI post-processing (the callers hide the step in that case).
  func polishWithAppleIntelligence(
    _ request: PolishRequest, keepAIResultOnIssues: Bool, onText: (@Sendable (String) -> Void)?
  ) async -> PolishOutcome {
    let original = request.text
    guard AppleIntelligence.state().isAvailable else {
      return PolishOutcome(text: original, original: original, aiText: nil, issues: [], failed: false)
    }
    let (system, plain) = AppleIntelligence.instruction(
      for: request.style, fallback: PolishPrompt.system(for: request.style, settings: request.settings, context: request.context)
    )
    let timeout = request.timeoutSeconds ?? request.settings.timeLimit(for: request.purpose)
    do {
      let started = Date()
      // The on-device context holds about 500 words: forms that may split do so; a style that
      // needs the whole text fails visibly when the text does not fit.
      let plan = SplitPlan.make(
        text: original, form: request.style.longTextForm, contextWords: AppleIntelligence.maxWordsPerPart, pauses: request.pauses
      )
      if !plan.isSplit, original.split(whereSeparator: \.isWhitespace).count > AppleIntelligence.maxWordsPerPart {
        throw AppleIntelligence.Failure.textTooLong
      }
      let factor = request.style.outputFactor
      let write: SectionWriter = { job, partial in
        let text = try await AppleIntelligence.respond(
          system: job.system ?? system, text: job.input, factor: job.factor ?? factor, retry: job.retry,
          timeout: timeout, plain: plain && job.system == nil,
          translating: job.system == nil && request.style.id == AIStyleCatalog.translateID,
          minutes: request.style.id == AIStyleCatalog.meetingMinutesID
        )
        partial(text)
        return (text, false)
      }
      let (ai, issues) = try await Self.run(request, plan: plan, keepAIResultOnIssues: keepAIResultOnIssues, timeout: timeout, write: write, onText: onText)
      guard !Task.isCancelled else { return PolishOutcome(text: original, original: original, aiText: nil, issues: [], failed: true) }
      @Dependency(\.usageStats) var usageStats
      await usageStats.recordPolish()
      await usageStats.recordRun(LastRunMetric(timestamp: Date(), kind: .llm, modelName: AppleIntelligenceModel.id, elapsedSeconds: Date().timeIntervalSince(started)))
      appleLogger.notice("AI post-processing finished with Apple Intelligence; issues=\(issues.count)")
      let useAI = issues.isEmpty || keepAIResultOnIssues
      return PolishOutcome(text: useAI ? ai : original, original: original, aiText: ai, issues: issues, failed: false)
    } catch let failure as AppleIntelligence.Failure {
      // A text too long for the on-device model in a style that needs it whole: say so.
      appleLogger.notice("Apple Intelligence: text too long for this style")
      return PolishOutcome(text: original, original: original, aiText: nil, issues: [], failed: true, notice: failure.localizedDescription)
    } catch {
      appleLogger.error("Apple Intelligence failed: \(error.localizedDescription, privacy: .private)")
      return PolishOutcome(text: original, original: original, aiText: nil, issues: [], failed: true)
    }
  }
}
