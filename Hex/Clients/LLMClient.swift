import Dependencies
import DependenciesMacros
import Foundation
import HexCore
import LocalLLM
import Sharing

private let llmLogger = HexLog.llm

/// One AI post-processing job.
struct PolishRequest: Sendable {
  var text: String
  /// The AI style (instruction, example, strictness, budget).
  var style: AIStyle
  var modelID: String
  var settings: PostProcessingSettings
  /// Vocabulary terms in the text that must survive (safety check).
  var protectedTerms: [String] = []
  /// Reference context for the model (app name, selection, text before the
  /// cursor). Never edited, never checked, never stored or logged.
  var context: String?
  /// Overrides the style's paragraph splitting (e.g. long files).
  var chunked: Bool?
  /// Overrides `settings.timeoutSeconds` (long files).
  var timeoutSeconds: Int?
  /// Acceleration settings; nil = the app's current Performance settings.
  var performance: PerformanceSettings?
  /// Where the request comes from: decides how strict the check is and whether it is retried.
  var purpose: PolishPurpose = .normalDictation
  /// Sampling of the retry; nil = the model's own settings.
  var samplingOverride: ResolvedSampling?
}

extension PerformanceSettings {
  /// Engine options for one job: prompt cache, prefill step, 8-bit cache and memory policy.
  func llmOptions(onACPower: Bool, inputCharacters: Int) -> LocalLLMGenerationOptions {
    LocalLLMGenerationOptions(
      reusePromptPrefix: llmPromptKVCache,
      prefillStepSize: resolvedPrefillStepSize(onACPower: onACPower),
      kvBits: resolvedQuantizedKVCache(inputCharacters: inputCharacters) ? 8 : nil,
      lowMemoryMode: resolvedLLMLowMemoryMode(onACPower: onACPower),
      cacheLimitBytes: resolvedMLXCacheBytes(onACPower: onACPower)
    )
  }
}

/// Result of a job. `text` is what should be used: the AI text, or the
/// original when the safety check (automatic mode) or the model failed.
struct PolishOutcome: Equatable, Sendable {
  var text: String
  var original: String
  var aiText: String?
  var issues: [PolishGuardIssue]
  var failed: Bool

  /// Shown as ⚠︎ in the pill: the AI failed or the safety check found issues.
  var hasWarning: Bool { failed || !issues.isEmpty }
}

enum PolishFailure: Error, LocalizedError {
  case modelNotInstalled
  case timedOut
  case reasoningOnly

  var errorDescription: String? {
    switch self {
    case .modelNotInstalled: String(localized: "The selected AI model is not installed.")
    case .timedOut: String(localized: "The AI model took too long.")
    case .reasoningOnly: String(localized: "The AI model returned only its reasoning.")
    }
  }
}

@DependencyClient
struct LLMClient {
  /// Runs the job. `onText` streams partial output (dictation box).
  /// `keepAIResultOnIssues`: box = true (marks issues), automatic = false (uses original).
  var polish: @Sendable (_ request: PolishRequest, _ keepAIResultOnIssues: Bool, _ onText: (@Sendable (String) -> Void)?) async -> PolishOutcome = { request, _, _ in
    PolishOutcome(text: request.text, original: request.text, aiText: nil, issues: [], failed: true)
  }
  var preload: @Sendable (_ modelID: String, _ settings: PostProcessingSettings) async -> Void = { _, _ in }
  var unload: @Sendable () async -> Void = {}
  /// Loaded language model, load time and pending idle unload (Overview → Activity).
  var status: @Sendable () async -> ModelHostSnapshot = { ModelHostSnapshot() }
  var isInstalled: @Sendable (_ descriptor: LLMModelDescriptor) -> Bool = { _ in false }
  var install: @Sendable (_ descriptor: LLMModelDescriptor, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
  var remove: @Sendable (_ descriptor: LLMModelDescriptor) async throws -> Void
  /// Drafter of a model (model card → Acceleration).
  var isAcceleratorInstalled: @Sendable (_ accelerator: LLMAccelerator) -> Bool = { _ in false }
  var installAccelerator: @Sendable (_ accelerator: LLMAccelerator, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
  /// Loads or drops the drafter of the loaded model after the switch changed.
  var refreshAccelerator: @Sendable (_ settings: PostProcessingSettings) async -> Void = { _ in }
  var remoteInfo: @Sendable (_ linkOrID: String) async throws -> LLMRemoteInfo
}

extension LLMClient: DependencyKey {
  static var liveValue: Self {
    let host = LLMHost()
    return Self(
      polish: { await host.polish($0, keepAIResultOnIssues: $1, onText: $2) },
      preload: { await host.preload(modelID: $0, settings: $1) },
      unload: { await host.unload() },
      status: { await host.statusSnapshot() },
      isInstalled: {
        $0.isEndpoint || ($0.isAppleIntelligence && AppleIntelligence.state().isAvailable)
          || LLMModelInstaller.isInstalled(repository: $0.repository, baseDirectory: LLMHost.baseDirectory)
      },
      install: { descriptor, progress in
        _ = try await LLMModelInstaller.download(
          repository: descriptor.repository,
          revision: descriptor.revision,
          baseDirectory: LLMHost.baseDirectory,
          progress: progress
        )
      },
      remove: { descriptor in
        await host.unloadIfUsing(modelID: descriptor.id)
        let directory = LLMModelInstaller.localDirectory(repository: descriptor.repository, baseDirectory: LLMHost.baseDirectory)
        if FileManager.default.fileExists(atPath: directory.path) {
          try FileManager.default.removeItem(at: directory)
        }
        // The drafter goes with the last installed model that uses it.
        if let accelerator = descriptor.accelerator {
          let stillUsed = LLMModelCatalog.bundled.contains {
            $0.id != descriptor.id && $0.accelerator?.repository == accelerator.repository
              && LLMModelInstaller.isInstalled(repository: $0.repository, baseDirectory: LLMHost.baseDirectory)
          }
          let drafter = LLMModelInstaller.localDirectory(repository: accelerator.repository, baseDirectory: LLMHost.baseDirectory)
          if !stillUsed, FileManager.default.fileExists(atPath: drafter.path) {
            try FileManager.default.removeItem(at: drafter)
          }
        }
      },
      isAcceleratorInstalled: { LLMModelInstaller.isInstalled(repository: $0.repository, baseDirectory: LLMHost.baseDirectory) },
      installAccelerator: { accelerator, progress in
        _ = try await LLMModelInstaller.download(
          repository: accelerator.repository,
          revision: accelerator.revision,
          baseDirectory: LLMHost.baseDirectory,
          progress: progress
        )
      },
      refreshAccelerator: { await host.refreshAccelerator(settings: $0) },
      remoteInfo: { text in
        let repository = try LLMModelInstaller.repositoryID(from: text)
        return try await LLMModelInstaller.remoteInfo(repository: repository)
      }
    )
  }

  /// Inert client for tests and previews: nothing installed, polishing
  /// returns the original text. Tests override what they need.
  static var testValue: Self {
    Self(
      polish: { request, _, _ in PolishOutcome(text: request.text, original: request.text, aiText: nil, issues: [], failed: true) },
      preload: { _, _ in },
      unload: {},
      status: { ModelHostSnapshot() },
      isInstalled: { _ in false },
      install: { _, _ in },
      remove: { _ in },
      isAcceleratorInstalled: { _ in false },
      installAccelerator: { _, _ in },
      refreshAccelerator: { _ in },
      remoteInfo: { _ in throw PolishFailure.modelNotInstalled }
    )
  }

  static var previewValue: Self { testValue }
}

extension DependencyValues {
  var llm: LLMClient {
    get { self[LLMClient.self] }
    set { self[LLMClient.self] = newValue }
  }
}

/// Owns the loaded language model and its memory policy
/// (after each task / after idle time / keep loaded).
actor LLMHost {
  static var baseDirectory: URL {
    ((try? URL.hexModelsDirectory) ?? URL.hexModelsDirectoryPath).appendingPathComponent("llm", isDirectory: true)
  }

  private let engine: LocalLLMEngine
  /// Derived from the engine after each load, never assumed.
  private(set) var loadedModelID: String? {
    didSet { if loadedModelID != oldValue { loadedAt = loadedModelID == nil ? nil : Date() } }
  }
  private var loadedAt: Date?
  private var idleTimer = IdleUnloadTimer()
  /// Preloads and polish jobs in flight; the idle unload waits for them.
  private var activeJobs = 0
  private let idleDelayForTesting: Duration?

  init(engine: LocalLLMEngine = LocalLLMEngine(), idleDelayForTesting: Duration? = nil) {
    self.engine = engine
    self.idleDelayForTesting = idleDelayForTesting
  }

  func preload(modelID: String, settings: PostProcessingSettings) async {
    if modelID == AppleIntelligenceModel.id {
      AppleIntelligence.prewarm()
      return
    }
    guard let descriptor = LLMModelCatalog.descriptor(id: modelID, settings: settings), !descriptor.isEndpoint,
          LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: Self.baseDirectory)
    else { return }
    guard loadedModelID != descriptor.id else { return }
    beginJob()
    defer { endJob(settings, afterPreload: true) }
    do {
      try await load(descriptor, settings: settings)
    } catch {
      llmLogger.error("AI model preload failed: \(error.localizedDescription, privacy: .private)")
    }
  }

  func unload() async {
    idleTimer.cancel()
    await engine.unload()
    loadedModelID = nil
  }

  func unloadIfUsing(modelID: String) async {
    guard loadedModelID == modelID else { return }
    await unload()
  }

  func polish(_ request: PolishRequest, keepAIResultOnIssues: Bool, onText: (@Sendable (String) -> Void)?) async -> PolishOutcome {
    let original = request.text
    let fallback = PolishOutcome(text: original, original: original, aiText: nil, issues: [], failed: true)
    // Exactly the model the user selected; a missing or uninstalled model
    // fails visibly (original text, ⚠︎) instead of switching models.
    if request.modelID == AppleIntelligenceModel.id {
      return await polishWithAppleIntelligence(request, keepAIResultOnIssues: keepAIResultOnIssues, onText: onText)
    }
    guard var descriptor = LLMModelCatalog.descriptor(id: request.modelID, settings: request.settings) else { return fallback }
    var request = request
    if descriptor.isEndpoint {
      if let outcome = await polishWithEndpoint(request, keepAIResultOnIssues: keepAIResultOnIssues, onText: onText) { return outcome }
      // Failed or timed out: the built-in model, otherwise the original text.
      guard let local = LLMModelCatalog.endpointFallback(settings: request.settings, isInstalled: {
        LLMModelInstaller.isInstalled(repository: $0.repository, baseDirectory: Self.baseDirectory)
      }) else { return fallback }
      descriptor = local
      request.modelID = local.id
    }
    beginJob()
    defer { endJob(request.settings, afterPreload: false) }
    do {
      try await load(descriptor, settings: request.settings)
      let started = Date()
      let priority = Self.performance(for: request).resolvedPriority(onACPower: PowerSourceMonitor.shared.isOnACPower)
      let timeout = request.timeoutSeconds ?? request.settings.timeoutSeconds
      // The time limit applies to each section, so long texts are not cut off as a whole.
      var (ai, looped) = try await EnginePriority.run(priority) { [engine] in
        try await Self.generate(request, engine: engine, sectionTimeout: timeout, onText: onText)
      }
      guard !Task.isCancelled else { return fallback }
      var issues = Self.issues(of: ai, looped: looped, request: request)
      if Self.shouldRetry(request, issues: issues) {
        var retry = request
        retry.samplingOverride = Self.retrySampling(for: request)
        if let second = try? await EnginePriority.run(priority, { [engine] in
          try await Self.generate(retry, engine: engine, sectionTimeout: timeout, onText: onText)
        }), !Task.isCancelled {
          let secondIssues = Self.issues(of: second.text, looped: second.looped, request: request)
          llmLogger.notice("AI result retried once; issues \(issues.count) -> \(secondIssues.count)")
          if secondIssues.count < issues.count { (ai, looped, issues) = (second.text, second.looped, secondIssues) }
        }
      }
      guard !Task.isCancelled else { return fallback }
      let elapsed = Date().timeIntervalSince(started)
      @Dependency(\.usageStats) var usageStats
      await usageStats.recordPolish()
      await usageStats.recordRun(LastRunMetric(timestamp: Date(), kind: .llm, modelName: descriptor.id, elapsedSeconds: elapsed))
      llmLogger.notice("AI post-processing finished; style=\(request.style.isBuiltIn ? request.style.id : "custom") issues=\(issues.count)")
      let useAI = issues.isEmpty || keepAIResultOnIssues
      return PolishOutcome(text: useAI ? ai : original, original: original, aiText: ai, issues: issues, failed: false)
    } catch {
      llmLogger.error("AI post-processing failed: \(error.localizedDescription, privacy: .private)")
      return fallback
    }
  }

  /// Apple's on-device model. When it is not available the text stays as it is, as if there were
  /// no AI post-processing (the callers hide the step in that case).
  private func polishWithAppleIntelligence(
    _ request: PolishRequest, keepAIResultOnIssues: Bool, onText: (@Sendable (String) -> Void)?
  ) async -> PolishOutcome {
    let original = request.text
    guard AppleIntelligence.state().isAvailable else {
      return PolishOutcome(text: original, original: original, aiText: nil, issues: [], failed: false)
    }
    let system = PolishPrompt.system(for: request.style, settings: request.settings, context: request.context)
    let timeout = request.timeoutSeconds ?? request.settings.timeoutSeconds
    let factor = request.style.outputFactor
    do {
      let started = Date()
      let splits = request.chunked ?? request.style.chunked
      var ai = try await AppleIntelligence.generate(
        system: system, text: original, factor: factor, splits: splits, retry: false, sectionTimeout: timeout, onText: onText
      )
      guard !Task.isCancelled else { return PolishOutcome(text: original, original: original, aiText: nil, issues: [], failed: true) }
      var issues = Self.issues(of: ai, looped: false, request: request)
      if Self.shouldRetry(request, issues: issues),
         let second = try? await AppleIntelligence.generate(
           system: system, text: original, factor: factor, splits: splits, retry: true, sectionTimeout: timeout, onText: onText
         ), !Task.isCancelled {
        let secondIssues = Self.issues(of: second, looped: false, request: request)
        if secondIssues.count < issues.count { (ai, issues) = (second, secondIssues) }
      }
      @Dependency(\.usageStats) var usageStats
      await usageStats.recordPolish()
      await usageStats.recordRun(LastRunMetric(timestamp: Date(), kind: .llm, modelName: AppleIntelligenceModel.id, elapsedSeconds: Date().timeIntervalSince(started)))
      llmLogger.notice("AI post-processing finished with Apple Intelligence; issues=\(issues.count)")
      let useAI = issues.isEmpty || keepAIResultOnIssues
      return PolishOutcome(text: useAI ? ai : original, original: original, aiText: ai, issues: issues, failed: false)
    } catch {
      llmLogger.error("Apple Intelligence failed: \(error.localizedDescription, privacy: .private)")
      return PolishOutcome(text: original, original: original, aiText: nil, issues: [], failed: true)
    }
  }

  /// The external endpoint; nil when it failed (the caller falls back).
  private func polishWithEndpoint(_ request: PolishRequest, keepAIResultOnIssues: Bool, onText: (@Sendable (String) -> Void)?) async -> PolishOutcome? {
    let original = request.text
    do {
      let started = Date()
      // The profile's limit, or longer when the request asks for more (long files).
      let timeout = max(request.settings.endpoint.timeoutSeconds, request.timeoutSeconds ?? 0)
      var (ai, _) = try await Self.generate(request, engine: nil, sectionTimeout: timeout, onText: onText)
      guard !Task.isCancelled else { return nil }
      var issues = Self.issues(of: ai, looped: false, request: request)
      if Self.shouldRetry(request, issues: issues) {
        var retry = request
        retry.samplingOverride = Self.retrySampling(for: request)
        if let second = try? await Self.generate(retry, engine: nil, sectionTimeout: timeout, onText: onText),
           !Task.isCancelled {
          let secondIssues = Self.issues(of: second.text, looped: false, request: request)
          if secondIssues.count < issues.count { (ai, issues) = (second.text, secondIssues) }
        }
      }
      @Dependency(\.usageStats) var usageStats
      await usageStats.recordPolish()
      await usageStats.recordRun(LastRunMetric(timestamp: Date(), kind: .llm, modelName: LLMModelCatalog.endpointModelID, elapsedSeconds: Date().timeIntervalSince(started)))
      llmLogger.notice("AI post-processing finished on the local server; issues=\(issues.count)")
      let useAI = issues.isEmpty || keepAIResultOnIssues
      return PolishOutcome(text: useAI ? ai : original, original: original, aiText: ai, issues: issues, failed: false)
    } catch {
      llmLogger.error("Local server failed: \(error.localizedDescription, privacy: .private)")
      return nil
    }
  }

  /// Check findings of a result. A detected loop always counts; the rest only while the check is on.
  /// Results the user still sees (Literal mode, Dictation Box, files) are checked leniently.
  static func issues(of result: String, looped: Bool, request: PolishRequest) -> [PolishGuardIssue] {
    // With the safety check off, empty answers, refusals and repetitions are still caught.
    let guardOn = request.settings.guardEnabled
    var issues = PolishGuard.check(
      original: request.text, result: result, strictness: guardOn ? request.style.strictness : .off,
      lengthTolerancePercent: request.style.lengthTolerancePercent, protectedTerms: guardOn ? request.protectedTerms : [],
      lenient: request.purpose != .normalDictation, outputFactor: guardOn ? request.style.outputFactor : nil
    )
    if looped, !issues.contains(where: { $0.kind == .repetition }) { issues.append(PolishGuardIssue(kind: .repetition)) }
    // Small models sometimes return the example from the instructions instead of the text.
    let system = PolishPrompt.system(for: request.style, settings: request.settings, context: request.context)
    if !issues.contains(where: { $0.kind == .metaAnswer }), echoesInstructions(result, system: system, input: request.text) {
      issues.append(PolishGuardIssue(kind: .metaAnswer))
    }
    return issues
  }

  /// True when the result is text from the instructions (an example) that the input does not contain.
  static func echoesInstructions(_ result: String, system: String, input: String) -> Bool {
    func normalized(_ text: String) -> String {
      text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
        .split(separator: " ").joined(separator: " ")
    }
    let answer = normalized(result)
    guard answer.count >= 24 else { return false }
    return normalized(system).contains(answer) && !normalized(input).contains(answer)
  }

  /// One retry when the result failed and the user allows retries for this purpose.
  static func shouldRetry(_ request: PolishRequest, issues: [PolishGuardIssue]) -> Bool {
    !issues.isEmpty && request.samplingOverride == nil && request.settings.retry.allowsRetry(for: request.purpose)
  }

  /// True when the request goes to the external endpoint.
  static func isServerRequest(_ request: PolishRequest) -> Bool {
    request.modelID == LLMModelCatalog.endpointModelID
  }

  /// The family whose developer values apply to the request's model.
  static func samplingFamily(for request: PolishRequest) -> SamplingFamily? {
    if isServerRequest(request) { return SamplingFamily.of(request.settings.endpoint.model) }
    let descriptor = LLMModelCatalog.descriptor(id: request.modelID, settings: request.settings)
    return SamplingFamily.of(descriptor?.repository ?? request.modelID)
  }

  /// The settings key of the request's model.
  static func generationKey(for request: PolishRequest) -> String {
    isServerRequest(request)
      ? PostProcessingSettings.generationKey(server: request.settings.endpoint.profileID, model: request.settings.endpoint.model)
      : PostProcessingSettings.generationKey(modelID: request.modelID)
  }

  /// Sampling of a request: the model's settings for its family; a retry overrides them.
  static func sampling(for request: PolishRequest) -> ResolvedSampling {
    if let override = request.samplingOverride { return override }
    return request.settings.generationSettings(forKey: generationKey(for: request))
      .resolved(family: samplingFamily(for: request), isServer: isServerRequest(request))
  }

  /// Values of the retry: a greedy result would only repeat itself, so the retry samples with the
  /// family's developer values (fixed seed) or a mild default, and keeps a presence penalty.
  static func retrySampling(for request: PolishRequest) -> ResolvedSampling {
    let current = sampling(for: request)
    let isServer = isServerRequest(request)
    var retry = samplingFamily(for: request).map { $0.vendorValues.resolved(family: $0, isServer: isServer) }
      ?? ModelGenerationSettings(valueSet: .custom, temperature: 0.6, topP: 0.95, topK: 40).resolved(family: nil, isServer: isServer)
    retry.presencePenalty = max(retry.presencePenalty ?? 0, 1.5)
    retry.sendsSampling = true
    retry.thinking = current.thinking
    retry.maxTokens = current.maxTokens
    retry.templateKwargs = current.templateKwargs
    retry.extraParameters = current.extraParameters
    return retry
  }

  /// The request's Performance settings, or the app's current ones.
  private static func performance(for request: PolishRequest?) -> PerformanceSettings {
    if let performance = request?.performance { return performance }
    @Shared(.hexSettings) var hexSettings: HexSettings
    return hexSettings.performance
  }

  /// Runs the style on the built-in engine, or on the external endpoint when `engine` is nil.
  /// `looped` is true when the loop guard stopped a part.
  /// Runs the style section by section; `sectionTimeout` (seconds) applies to each section.
  private static func generate(
    _ request: PolishRequest, engine: LocalLLMEngine?, sectionTimeout: Int, onText: (@Sendable (String) -> Void)?
  ) async throws -> (text: String, looped: Bool) {
    let system = PolishPrompt.system(for: request.style, settings: request.settings, context: request.context)
    let factor = request.style.outputFactor
    let split = (request.chunked ?? request.style.chunked)
      ? PolishChunker.split(request.text)
      : PolishChunker.Split(chunks: [request.text], separators: [""])
    let separators = split.separators
    let performance = performance(for: request)
    var options = performance.llmOptions(onACPower: PowerSourceMonitor.shared.isOnACPower, inputCharacters: request.text.count)
    // Only the fixed style prompt is cached. Text-field context changes with
    // every dictation, so caching it would only hold memory.
    if !(request.context ?? "").isEmpty { options.reusePromptPrefix = false }
    let sampling = sampling(for: request)
    options.sampling = LocalLLMSampling(
      temperature: Float(sampling.temperature), topP: Float(sampling.topP), topK: sampling.topK, minP: Float(sampling.minP),
      presencePenalty: sampling.presencePenalty.map(Float.init), repetitionPenalty: sampling.repetitionPenalty.map(Float.init),
      frequencyPenalty: sampling.frequencyPenalty.map(Float.init), penaltyWindow: sampling.penaltyWindow,
      generatedOnly: sampling.penaltiesOnGeneratedTokens, seed: request.samplingOverride == nil ? nil : 7
    )
    options.loopGuard = true
    options.templateKwargs = sampling.templateKwargs
    // Thinking: reasoning first, so the answer needs a larger token budget.
    let thinking = sampling.thinking ?? false
    options.thinking = thinking
    let thinkingBudget = thinking ? 3_072 : 0
    // Prompt lookup (model card → Acceleration). Translation changes language, so input-token
    // lookup cannot match; with thinking it would not keep the reasoning apart; a retry samples.
    let lookup = request.settings.isPromptLookupOn(request.modelID) && request.style.id != AIStyleCatalog.translateID
      && !thinking && request.samplingOverride == nil
    options.promptLookupDraftTokens = lookup ? LocalLLMPromptLookupDefaults.draftTokens : 0
    // A loaded drafter takes precedence over prompt lookup (faster in every built-in style).
    if let descriptor = LLMModelCatalog.descriptor(id: request.modelID, settings: request.settings),
       LLMModelCatalog.isAccelerated(descriptor, settings: request.settings), let accelerator = descriptor.accelerator {
      options.drafterBlockSize = accelerator.blockSize
    }
    // Power limit (GPU power target) only while the model writes; oMLX also gets it per request.
    let powerMilliwatts = performance.resolvedGPUTargetMilliwatts(onACPower: PowerSourceMonitor.shared.isOnACPower)
    let powerLimitWatts = powerMilliwatts.map { $0 / 1000 }
    let powerJob = GPUPowerTargetController.shared.begin(milliwatts: powerMilliwatts)
    defer { GPUPowerTargetController.shared.end(powerJob) }
    var done: [String] = []
    var looped = false
    for part in split.chunks {
      let budget = sampling.maxTokens ?? PolishPrompt.maxTokens(for: part, factor: factor)
      let prefix = PolishChunker.join(done, separators: separators)
      let finished = done
      let stream: @Sendable (String) -> Void = { partial in
        let current = PolishOutputSanitizer.clean(partial, input: part)
        onText?(prefix.isEmpty ? current : PolishChunker.join(finished + [current], separators: separators))
      }
      let raw: String
      let sectionOptions = options
      if let engine {
        raw = try await withTimeout(seconds: sectionTimeout) {
          try await engine.generate(
            system: system,
            user: PolishPrompt.user(part),
            maxTokens: budget + thinkingBudget,
            stopSequences: PolishOutputSanitizer.generationStopSequences,
            options: sectionOptions,
            onText: stream
          )
        }
        if await engine.lastStats?.loopDetected == true { looped = true }
      } else {
        let endpoint = request.settings.endpoint
        raw = try await withTimeout(seconds: sectionTimeout) {
          try await LocalEndpointClient.generate(
            endpoint,
            system: system,
            user: PolishPrompt.user(part),
            maxTokens: budget + thinkingBudget,
            stopSequences: PolishOutputSanitizer.generationStopSequences,
            gpuPowerLimitWatts: powerLimitWatts,
            sampling: sampling,
            onText: stream
          )
        }
      }
      // Reasoning cut off, or nothing but reasoning: the original text is used (marked as failed).
      let reasoning = PolishReasoning.strip(raw)
      let separatedReasoning = engine != nil ? (await engine?.lastStats?.reasoningCharacters ?? 0) : 0
      let answerIsEmpty = reasoning.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      if reasoning.unclosed || ((reasoning.found || separatedReasoning > 0) && answerIsEmpty) {
        llmLogger.notice("AI model returned only reasoning")
        throw PolishFailure.reasoningOnly
      }
      try Task.checkCancellation()
      done.append(PolishOutputSanitizer.clean(raw, input: part))
    }
    return (PolishChunker.join(done, separators: separators), looped)
  }

  private func load(_ descriptor: LLMModelDescriptor, settings: PostProcessingSettings) async throws {
    let directory = LLMModelInstaller.localDirectory(repository: descriptor.repository, baseDirectory: Self.baseDirectory)
    guard LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: Self.baseDirectory) else {
      throw PolishFailure.modelNotInstalled
    }
    if loadedModelID != descriptor.id { await engine.unload() }
    let drafter = Self.drafterDirectory(for: descriptor, settings: settings)
    // Gemma assistants read the shared attention cache of the vision-language build.
    let architecture: LocalLLMArchitecture = drafter != nil && descriptor.accelerator?.kind == .assistant ? .vision : .text
    try await engine.load(directory: directory, architecture: architecture)
    // Another call may have unloaded the engine while it was loading.
    loadedModelID = await engine.loadedDirectory == directory ? descriptor.id : nil
    guard loadedModelID != nil else { throw LocalLLMError.notLoaded }
    await applyAccelerator(drafter)
  }

  /// Loads or drops the drafter of the loaded model after the switch changed. While a job runs
  /// the change waits for the next load, which happens before every job.
  func refreshAccelerator(settings: PostProcessingSettings) async {
    guard activeJobs == 0, let loadedModelID, let descriptor = LLMModelCatalog.descriptor(id: loadedModelID, settings: settings) else { return }
    beginJob()
    defer { endJob(settings, afterPreload: true) }
    do {
      try await load(descriptor, settings: settings)
    } catch {
      llmLogger.error("AI model reload failed: \(error.localizedDescription, privacy: .private)")
    }
  }

  /// The installed drafter of `descriptor` when its Acceleration switch is on.
  private static func drafterDirectory(for descriptor: LLMModelDescriptor, settings: PostProcessingSettings) -> URL? {
    guard LLMModelCatalog.isAccelerated(descriptor, settings: settings), let accelerator = descriptor.accelerator,
          LLMModelInstaller.isInstalled(repository: accelerator.repository, baseDirectory: baseDirectory)
    else { return nil }
    return LLMModelInstaller.localDirectory(repository: accelerator.repository, baseDirectory: baseDirectory)
  }

  /// The drafter is loaded and unloaded with its model; without it generation runs as before.
  private func applyAccelerator(_ directory: URL?) async {
    do {
      try await engine.setDrafter(directory: directory)
    } catch {
      llmLogger.error("AI model acceleration unavailable: \(error.localizedDescription, privacy: .private)")
      try? await engine.setDrafter(directory: nil)
    }
  }

  private func beginJob() {
    activeJobs += 1
    idleTimer.cancel()
  }

  /// Applies the memory policy once no job is left. A hotkey preload stays
  /// for the imminent dictation: "after each task" applies after generation.
  private func endJob(_ settings: PostProcessingSettings, afterPreload: Bool) {
    activeJobs = max(0, activeJobs - 1)
    guard activeJobs == 0 else { return }
    let delay: Duration
    let modeMinutes = Self.performance(for: nil).resolvedLLMUnloadMinutes(onACPower: PowerSourceMonitor.shared.isOnACPower)
    switch (settings.unloadPolicy, modeMinutes) {
    case (_, 0?):
      return
    case (.afterEachTask, _):
      // The stricter memory setting wins over the mode's delay.
      if afterPreload { return }
      delay = .zero
    case let (_, minutes?):
      delay = idleDelayForTesting ?? .seconds(minutes * 60)
    case (.never, nil):
      return
    case (.afterIdle, nil):
      delay = idleDelayForTesting ?? .seconds(max(settings.idleUnloadMinutes, 1) * 60)
    }
    idleTimer.schedule(after: delay) { [weak self] generation in
      await self?.unloadIfIdle(generation: generation)
    }
  }

  private func unloadIfIdle(generation: UInt64) async {
    guard idleTimer.isCurrent(generation), activeJobs == 0 else { return }
    idleTimer.detach()
    await engine.unload()
    loadedModelID = nil
  }

  func statusSnapshot() -> ModelHostSnapshot {
    ModelHostSnapshot(modelID: loadedModelID, loadedAt: loadedAt, idleUnloadDeadline: idleTimer.deadline)
  }

  /// Test hook: the model the host believes is loaded.
  func currentModelID() -> String? { loadedModelID }
}

/// Runs `operation`, cancelling it after `seconds` (0 = no limit).
func withTimeout<T: Sendable>(seconds: Int, operation: @escaping @Sendable () async throws -> T) async throws -> T {
  guard seconds > 0 else { return try await operation() }
  return try await withThrowingTaskGroup(of: T.self) { group in
    group.addTask { try await operation() }
    group.addTask {
      try await Task.sleep(for: .seconds(seconds))
      throw PolishFailure.timedOut
    }
    defer { group.cancelAll() }
    return try await group.next()!
  }
}
