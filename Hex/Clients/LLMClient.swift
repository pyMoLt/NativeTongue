import Dependencies
import DependenciesMacros
import Foundation
import os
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
  /// Overrides the time limit of the purpose (`PostProcessingSettings.timeLimit(for:)`).
  var timeoutSeconds: Int?
  /// Acceleration settings; nil = the app's current Performance settings.
  var performance: PerformanceSettings?
  /// Where the request comes from: decides how strict the check is and whether it is retried.
  var purpose: PolishPurpose = .normalDictation
  /// Sampling of the retry; nil = the model's own settings.
  var samplingOverride: ResolvedSampling?
  /// Seconds of silence after words of `text` (word index → seconds) from the speech engine's
  /// timestamps; a long pause is a preferred place to split. Never sent to the model.
  var pauses: [Int: Double] = [:]
  /// Called with (section being written, number of sections) while a split text runs (files).
  var onProgress: (@Sendable (_ section: Int, _ sections: Int) -> Void)?
}

extension PerformanceSettings {
  /// Engine options for one job: prompt cache (always reused: it made the first word faster),
  /// prefill step, 8-bit cache and memory policy.
  func llmOptions(onACPower: Bool, inputCharacters: Int) -> LocalLLMGenerationOptions {
    LocalLLMGenerationOptions(
      reusePromptPrefix: true,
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
  /// Why the AI could not run, when the user can act on it (shown instead of the generic failure).
  var notice: String?

  /// Shown as ⚠︎ in the pill: the AI failed or the safety check found issues.
  var hasWarning: Bool { failed || !issues.isEmpty }
}

enum PolishFailure: Error, LocalizedError {
  case modelNotInstalled
  case timedOut
  case reasoningOnly

  var errorDescription: String? {
    switch self {
    case .modelNotInstalled: String(localized: "The selected text model is not installed.")
    case .timedOut: String(localized: "The text model took too long.")
    case .reasoningOnly: String(localized: "The text model returned only its reasoning.")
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
  /// Stops the AI job in flight; it returns the original text without a warning.
  var stopCurrent: @Sendable () async -> Void = {}
  var preload: @Sendable (_ modelID: String, _ settings: PostProcessingSettings) async -> Void = { _, _ in }
  var unload: @Sendable () async -> Void = {}
  /// Loaded language model, load time and pending idle unload (Overview → Activity).
  var status: @Sendable () async -> ModelHostSnapshot = { ModelHostSnapshot() }
  var isInstalled: @Sendable (_ descriptor: LLMModelDescriptor) -> Bool = { _ in false }
  var install: @Sendable (_ descriptor: LLMModelDescriptor, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
  var remove: @Sendable (_ descriptor: LLMModelDescriptor) async throws -> Void
  /// Drafter of a model (model card → Acceleration).
  /// The drafter of `model` can run: it is installed, and a Gemma assistant also needs the
  /// processor files of its model.
  var isAcceleratorInstalled: @Sendable (_ model: LLMModelDescriptor) -> Bool = { _ in false }
  var installAccelerator: @Sendable (_ model: LLMModelDescriptor, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
  /// Loads or drops the drafter of the loaded model after the switch changed.
  var refreshAccelerator: @Sendable (_ settings: PostProcessingSettings) async -> Void = { _ in }
  var remoteInfo: @Sendable (_ linkOrID: String) async throws -> LLMRemoteInfo
}

extension LLMClient: DependencyKey {
  static var liveValue: Self {
    let host = LLMHost()
    return Self(
      polish: { await host.polish($0, keepAIResultOnIssues: $1, onText: $2) },
      stopCurrent: { await host.stopCurrent() },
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
      isAcceleratorInstalled: { LLMHost.isAcceleratorReady(for: $0) },
      installAccelerator: { model, progress in
        guard let accelerator = model.accelerator else { return }
        _ = try await LLMModelInstaller.download(
          repository: accelerator.repository,
          revision: accelerator.revision,
          baseDirectory: LLMHost.baseDirectory,
          progress: progress
        )
        if accelerator.kind == .assistant,
           !LLMModelInstaller.hasProcessorFiles(repository: model.repository, baseDirectory: LLMHost.baseDirectory) {
          try await LLMModelInstaller.downloadProcessorFiles(repository: model.repository, revision: model.revision, baseDirectory: LLMHost.baseDirectory)
        }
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
      stopCurrent: {},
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

/// When the last request to the local server ended and whether it worked (Overview card).
/// In memory only; nothing is stored and the server is never asked just for this.
enum LLMServerStatus {
  struct Last: Equatable, Sendable {
    var date: Date
    var succeeded: Bool
  }

  private static let lock = OSAllocatedUnfairLock<Last?>(initialState: nil)

  static func record(succeeded: Bool) { lock.withLock { $0 = Last(date: Date(), succeeded: succeeded) } }
  static var last: Last? { lock.withLock { $0 } }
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

  /// The AI job in flight, so the user can stop it (Escape) without cancelling the dictation.
  private var currentJob: Task<PolishOutcome, Never>?
  private var stoppedByUser = false

  func polish(_ request: PolishRequest, keepAIResultOnIssues: Bool, onText: (@Sendable (String) -> Void)?) async -> PolishOutcome {
    stoppedByUser = false
    let job = Task { await self.polishJob(request, keepAIResultOnIssues: keepAIResultOnIssues, onText: onText) }
    currentJob = job
    let outcome = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
    currentJob = nil
    // Stopped on purpose: the original text, without a warning.
    if stoppedByUser { return PolishOutcome(text: request.text, original: request.text, aiText: nil, issues: [], failed: false) }
    return outcome
  }

  func stopCurrent() {
    guard let currentJob else { return }
    stoppedByUser = true
    currentJob.cancel()
    llmLogger.notice("AI job stopped by the user")
  }

  private func polishJob(_ request: PolishRequest, keepAIResultOnIssues: Bool, onText: (@Sendable (String) -> Void)?) async -> PolishOutcome {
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
      let timeout = request.timeoutSeconds ?? request.settings.timeLimit(for: request.purpose)
      let plan = Self.plan(for: request)
      let powerJob = GPUPowerTargetController.shared.begin(milliwatts: Self.powerMilliwatts(for: request))
      defer { GPUPowerTargetController.shared.end(powerJob) }
      // The time limit applies to each section, so long texts are not cut off as a whole.
      let write: SectionWriter = { [engine] job, partial in
        try await Self.generate(request, job: job, engine: engine, sectionTimeout: timeout, onText: partial)
      }
      let (ai, issues) = try await EnginePriority.run(priority) {
        try await Self.run(request, plan: plan, keepAIResultOnIssues: keepAIResultOnIssues, timeout: timeout, write: write, onText: onText)
      }
      guard !Task.isCancelled else { return fallback }
      let elapsed = Date().timeIntervalSince(started)
      @Dependency(\.usageStats) var usageStats
      await usageStats.recordPolish()
      await usageStats.recordRun(LastRunMetric(
        timestamp: Date(), kind: .llm, modelName: descriptor.id, elapsedSeconds: elapsed, words: UsageStats.wordCount(of: original)
      ))
      llmLogger.notice("AI post-processing finished; style=\(request.style.isBuiltIn ? request.style.id : "custom") issues=\(issues.count)")
      let useAI = issues.isEmpty || keepAIResultOnIssues
      return PolishOutcome(text: useAI ? ai : original, original: original, aiText: ai, issues: issues, failed: false)
    } catch {
      llmLogger.error("AI post-processing failed: \(error.localizedDescription, privacy: .private)")
      return fallback
    }
  }

  /// The external endpoint; nil when it failed (the caller falls back).
  private func polishWithEndpoint(_ request: PolishRequest, keepAIResultOnIssues: Bool, onText: (@Sendable (String) -> Void)?) async -> PolishOutcome? {
    let original = request.text
    do {
      let started = Date()
      // The profile's limit, or the purpose's limit when that is longer (Literal, box, files).
      let timeout = max(request.settings.endpoint.timeoutSeconds, request.timeoutSeconds ?? request.settings.timeLimit(for: request.purpose))
      let plan = Self.plan(for: request)
      let powerJob = GPUPowerTargetController.shared.begin(milliwatts: Self.powerMilliwatts(for: request))
      defer { GPUPowerTargetController.shared.end(powerJob) }
      let write: SectionWriter = { job, partial in
        try await Self.generate(request, job: job, engine: nil, sectionTimeout: timeout, onText: partial)
      }
      let parallel = request.settings.endpoint.active.batching ? Self.serverBatchSize : 1
      let (ai, issues) = try await Self.run(
        request, plan: plan, keepAIResultOnIssues: keepAIResultOnIssues, timeout: timeout, parallel: parallel, write: write, onText: onText
      )
      guard !Task.isCancelled else { return nil }
      @Dependency(\.usageStats) var usageStats
      await usageStats.recordPolish()
      await usageStats.recordRun(LastRunMetric(
        timestamp: Date(), kind: .llm, modelName: LLMModelCatalog.endpointModelID,
        elapsedSeconds: Date().timeIntervalSince(started), words: UsageStats.wordCount(of: request.text)
      ))
      llmLogger.notice("AI post-processing finished on the local server; issues=\(issues.count)")
      LLMServerStatus.record(succeeded: true)
      let useAI = issues.isEmpty || keepAIResultOnIssues
      return PolishOutcome(text: useAI ? ai : original, original: original, aiText: ai, issues: issues, failed: false)
    } catch {
      llmLogger.error("Local server failed: \(error.localizedDescription, privacy: .private)")
      if !(error is CancellationError) { LLMServerStatus.record(succeeded: false) }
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
      lenient: request.purpose != .normalDictation, outputFactor: guardOn ? request.style.outputFactor : nil,
      allowsLanguageChange: translates(request.style),
      requiresLanguageChange: request.style.id == AIStyleCatalog.translateID
    )
    if looped, !issues.contains(where: { $0.kind == .repetition }) { issues.append(PolishGuardIssue(kind: .repetition)) }
    // Small models sometimes return the example from the instructions instead of the text.
    let system = PolishPrompt.system(for: request.style, settings: request.settings, context: request.context)
    if !issues.contains(where: { $0.kind == .metaAnswer }), echoesInstructions(result, system: system, input: request.text) {
      issues.append(PolishGuardIssue(kind: .metaAnswer))
    }
    return issues
  }

  /// Styles that are meant to change the language (the built-in translation or an own style
  /// whose instruction asks for one).
  /// The style translates, so its answer may be in another language. Built-in styles say
  /// "Never translate", which must not count as a translating instruction.
  static func translates(_ style: AIStyle) -> Bool {
    if style.id == AIStyleCatalog.translateID || style.strictness == .numbersOnly { return true }
    // Unchanged built-in styles: only "Translate" (meeting minutes translate their headings only).
    if let builtIn = AIStyleCatalog.builtIn(id: style.id), builtIn.instruction == style.instruction { return false }
    var instruction = style.instruction.lowercased()
    for phrase in ["never translate", "do not translate", "don't translate", "not translate", "nicht übersetzen", "nie übersetzen",
                   "niemals übersetzen", "keine übersetzung", "translate the section headings", "translate the headings"] {
      instruction = instruction.replacingOccurrences(of: phrase, with: "")
    }
    return instruction.contains("translat") || instruction.contains("übersetz")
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

  // MARK: Sections

  /// One model call: a section of the text, a retry of it, or the summary of split minutes
  /// (`system` and `factor` replace the style's).
  struct SectionJob: Sendable {
    var input: String
    var retry = false
    var system: String?
    var factor: Double?
  }

  /// Writes one job and streams its text; `looped` is true when the loop guard stopped it.
  typealias SectionWriter = @Sendable (_ job: SectionJob, _ onText: @escaping @Sendable (String) -> Void) async throws -> (text: String, looped: Bool)

  /// Sections sent to a server at the same time when its profile has Batching on.
  static let serverBatchSize = 4

  /// The sections of a request: the style's form with the model's split settings.
  static func plan(for request: PolishRequest) -> SplitPlan {
    SplitPlan.make(
      text: request.text, form: request.style.longTextForm,
      settings: request.settings.generationSettings(forKey: generationKey(for: request)), pauses: request.pauses
    )
  }

  /// The power limit (GPU power target) while the model writes.
  static func powerMilliwatts(for request: PolishRequest) -> Int? {
    performance(for: request).resolvedGPUTargetMilliwatts(onACPower: PowerSourceMonitor.shared.isOnACPower)
  }

  /// Runs a plan section by section and joins the results per form.
  ///
  /// Each section is checked on its own; a failed section is written once more (when retries
  /// are on for the purpose) without touching the others. The joined text is checked against
  /// the whole original; when that fails, the whole text is written once more, unless a
  /// dictation would be noticeably late. In Normal mode any failure leaves the issues for the
  /// caller, which then inserts the original. Where the result stays visible, a failed rewrite
  /// section is replaced by its original and a failed points or headings section by a marked
  /// block with its text, so nothing is silently dropped.
  static func run(
    _ request: PolishRequest, plan: SplitPlan, keepAIResultOnIssues: Bool, timeout: Int, parallel: Int = 1,
    write: @escaping SectionWriter, onText: (@Sendable (String) -> Void)?
  ) async throws -> (text: String, issues: [PolishGuardIssue]) {
    let started = Date()
    var (text, issues, retriedSections) = try await pass(
      request, plan: plan, retry: false, keepAIResultOnIssues: keepAIResultOnIssues, parallel: parallel, write: write, onText: onText
    )
    // A dictation must not arrive noticeably later: the whole-text retry only fits early enough.
    let inTime = request.purpose != .normalDictation || Date().timeIntervalSince(started) < Double(timeout) / 2
    if shouldRetry(request, issues: issues), !retriedSections, inTime {
      try Task.checkCancellation()
      let second = try await pass(
        request, plan: plan, retry: true, keepAIResultOnIssues: keepAIResultOnIssues, parallel: parallel, write: write, onText: onText
      )
      llmLogger.notice("AI result retried once; issues \(issues.count) -> \(second.issues.count)")
      if second.issues.count < issues.count { (text, issues) = (second.text, second.issues) }
    }
    return (text, issues)
  }

  /// One pass over all sections. `retriedSections` is true when single sections were retried.
  /// With `parallel` above 1 up to that many sections are written at the same time (server
  /// batching); the text still streams in order.
  private static func pass(
    _ request: PolishRequest, plan: SplitPlan, retry: Bool, keepAIResultOnIssues: Bool, parallel: Int,
    write: @escaping SectionWriter, onText: (@Sendable (String) -> Void)?
  ) async throws -> (text: String, issues: [PolishGuardIssue], retriedSections: Bool) {
    var outputs: [String] = []
    var looped: [Bool] = []
    if parallel > 1, plan.isSplit {
      var results: [Int: (text: String, looped: Bool)] = [:]
      try await withThrowingTaskGroup(of: (Int, String, Bool).self) { group in
        var next = 0
        while next < min(parallel, plan.chunks.count) {
          let index = next
          group.addTask { let r = try await write(SectionJob(input: plan.chunks[index], retry: retry)) { _ in }; return (index, r.text, r.looped) }
          next += 1
        }
        request.onProgress?(min(parallel, plan.chunks.count), plan.chunks.count)
        while let (index, text, loop) = try await group.next() {
          results[index] = (text, loop)
          request.onProgress?(min(results.count + 1, plan.chunks.count), plan.chunks.count)
          var ready: [String] = []
          while let done = results[ready.count] { ready.append(done.text) }
          if !ready.isEmpty {
            let preview = SplitPlan(form: plan.form, chunks: Array(plan.chunks.prefix(ready.count)), separators: plan.separators)
            onText?(PolishMerge.merge(ready, plan: preview))
          }
          if next < plan.chunks.count {
            let index = next
            group.addTask { let r = try await write(SectionJob(input: plan.chunks[index], retry: retry)) { _ in }; return (index, r.text, r.looped) }
            next += 1
          }
        }
      }
      outputs = plan.chunks.indices.map { results[$0]?.text ?? "" }
      looped = plan.chunks.indices.map { results[$0]?.looped ?? false }
    } else {
      for (index, part) in plan.chunks.enumerated() {
        try Task.checkCancellation()
        if plan.isSplit { request.onProgress?(index + 1, plan.chunks.count) }
        let finished = outputs
        let preview = SplitPlan(form: plan.form, chunks: Array(plan.chunks.prefix(index + 1)), separators: plan.separators)
        let result = try await write(SectionJob(input: part, retry: retry)) { partial in
          onText?(PolishMerge.merge(finished + [partial], plan: preview))
        }
        outputs.append(result.text)
        looped.append(result.looped)
      }
    }
    guard plan.isSplit else {
      return (outputs[0], issues(of: outputs[0], looped: looped[0], request: request), false)
    }

    var sectionIssues: [PolishGuardIssue] = []
    var retriedSections = false
    for index in outputs.indices {
      var found = Self.sectionIssues(outputs[index], looped: looped[index], part: plan.chunks[index], form: plan.form, request: request)
      guard !found.isEmpty else { continue }
      if !retry, request.settings.retry.allowsRetry(for: request.purpose), request.samplingOverride == nil {
        try Task.checkCancellation()
        retriedSections = true
        let second = try await write(SectionJob(input: plan.chunks[index], retry: true)) { _ in }
        let secondFound = Self.sectionIssues(second.text, looped: second.looped, part: plan.chunks[index], form: plan.form, request: request)
        if secondFound.count < found.count { (outputs[index], found) = (second.text, secondFound) }
      }
      guard !found.isEmpty else { continue }
      sectionIssues += found
      // Visible results never drop a section silently.
      if keepAIResultOnIssues || request.purpose != .normalDictation {
        outputs[index] = plan.form == .sections || plan.form == .whole
          ? plan.chunks[index]
          : String(localized: "⚠︎ Section \(index + 1) failed:") + "\n" + plan.chunks[index]
      }
    }

    var summary: String?
    if plan.form == .headings, PolishMerge.hasSummaryHeading(outputs) {
      summary = try? await summarize(PolishMerge.headingsWithoutSummary(outputs), request: request, write: write)
    }
    let text = PolishMerge.merge(outputs, plan: plan, summary: summary)
    onText?(text)
    var overall = issues(of: text, looped: false, request: request)
    for issue in sectionIssues where !overall.contains(issue) { overall.append(issue) }
    return (text, overall, retriedSections)
  }

  /// Findings of one section. Rewrites are checked like a whole text against their own part;
  /// points and headings only for structure (empty, refusal, repetition, rough length), since
  /// their content is checked once on the joined result.
  static func sectionIssues(_ result: String, looped: Bool, part: String, form: LongTextForm, request: PolishRequest) -> [PolishGuardIssue] {
    var sectionRequest = request
    sectionRequest.text = part
    if form != .sections, form != .whole, sectionRequest.style.strictness != .off {
      sectionRequest.style.strictness = .off
    }
    return issues(of: result, looped: looped, request: sectionRequest)
  }

  /// The one or two sentences on top of split minutes, written from their merged points.
  private static func summarize(_ points: String, request: PolishRequest, write: @escaping SectionWriter) async throws -> String? {
    guard !points.isEmpty else { return nil }
    let result = try await write(SectionJob(input: points, system: PolishPrompt.minutesSummary, factor: 0.2)) { _ in }
    let summary = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    let found = PolishGuard.check(original: points, result: summary, strictness: .off, lengthTolerancePercent: 100)
    return summary.isEmpty || !found.isEmpty || result.looped ? nil : summary
  }

  /// Writes one job on the built-in engine, or on the external endpoint when `engine` is nil;
  /// `sectionTimeout` (seconds) applies to this job.
  private static func generate(
    _ request: PolishRequest, job: SectionJob, engine: LocalLLMEngine?, sectionTimeout: Int, onText: @escaping @Sendable (String) -> Void
  ) async throws -> (text: String, looped: Bool) {
    var request = request
    if job.retry { request.samplingOverride = retrySampling(for: request) }
    let part = job.input
    let system = job.system ?? (PolishPrompt.system(for: request.style, settings: request.settings, context: request.context)
      + PolishPrompt.languageNote(for: part, translating: translates(request.style)))
    let factor = job.factor ?? request.style.outputFactor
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
      && !thinking && request.samplingOverride == nil && job.system == nil
    options.promptLookupDraftTokens = lookup ? LocalLLMPromptLookupDefaults.draftTokens : 0
    // A loaded drafter takes precedence over prompt lookup (faster in every built-in style).
    if let descriptor = LLMModelCatalog.descriptor(id: request.modelID, settings: request.settings),
       LLMModelCatalog.isAccelerated(descriptor, settings: request.settings), let accelerator = descriptor.accelerator {
      options.drafterBlockSize = accelerator.blockSize
    }
    let budget = job.system == nil ? (sampling.maxTokens ?? PolishPrompt.maxTokens(for: part, factor: factor)) : PolishPrompt.maxTokens(for: part, factor: factor)
    let stream: @Sendable (String) -> Void = { partial in onText(PolishOutputSanitizer.clean(partial, input: part)) }
    let limit = sectionTimeout
    let raw: String
    var looped = false
    let sectionOptions = options
    if let engine {
      raw = try await withTimeout(seconds: limit) {
        try await engine.generate(
          system: system,
          user: PolishPrompt.user(part),
          maxTokens: budget + thinkingBudget,
          stopSequences: PolishOutputSanitizer.generationStopSequences,
          options: sectionOptions,
          onText: stream
        )
      }
      looped = await engine.lastStats?.loopDetected == true
    } else {
      let endpoint = request.settings.endpoint
      let powerLimitWatts = powerMilliwatts(for: request).map { $0 / 1000 }
      raw = try await withTimeout(seconds: limit) {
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
    return (PolishOutputSanitizer.clean(raw, input: part), looped)
  }

  private func load(_ descriptor: LLMModelDescriptor, settings: PostProcessingSettings) async throws {
    let directory = LLMModelInstaller.localDirectory(repository: descriptor.repository, baseDirectory: Self.baseDirectory)
    guard LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: Self.baseDirectory) else {
      throw PolishFailure.modelNotInstalled
    }
    if loadedModelID != descriptor.id { await engine.unload() }
    var drafter = Self.drafterDirectory(for: descriptor, settings: settings)
    // Gemma assistants read the shared attention cache of the vision-language build. If that
    // build cannot load, the model runs as text without its drafter instead of failing.
    if drafter != nil, descriptor.accelerator?.kind == .assistant {
      do {
        try await engine.load(directory: directory, architecture: .vision)
      } catch {
        llmLogger.error("AI model acceleration unavailable: \(error.localizedDescription, privacy: .private)")
        drafter = nil
        try await engine.load(directory: directory, architecture: .text)
      }
    } else {
      try await engine.load(directory: directory, architecture: .text)
    }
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

  /// The drafter of `model` is installed and can run (a Gemma assistant also needs the processor
  /// files of its model, which older installs lack).
  static func isAcceleratorReady(for model: LLMModelDescriptor) -> Bool {
    guard let accelerator = model.accelerator,
          LLMModelInstaller.isInstalled(repository: accelerator.repository, baseDirectory: baseDirectory) else { return false }
    return accelerator.kind != .assistant || LLMModelInstaller.hasProcessorFiles(repository: model.repository, baseDirectory: baseDirectory)
  }

  /// The installed drafter of `descriptor` when its Acceleration switch is on and it can run.
  private static func drafterDirectory(for descriptor: LLMModelDescriptor, settings: PostProcessingSettings) -> URL? {
    guard LLMModelCatalog.isAccelerated(descriptor, settings: settings), let accelerator = descriptor.accelerator,
          isAcceleratorReady(for: descriptor)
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
    let lowEnergyMinutes = Self.performance(for: nil).resolvedLLMUnloadMinutes(onACPower: PowerSourceMonitor.shared.isOnACPower)
    guard let minutes = Self.unloadDelayMinutes(
      policy: settings.unloadPolicy, idleMinutes: settings.idleUnloadMinutes,
      lowEnergyMinutes: lowEnergyMinutes, afterPreload: afterPreload
    ) else { return }
    let delay: Duration = minutes == 0 ? .zero : idleDelayForTesting ?? .seconds(minutes * 60)
    idleTimer.schedule(after: delay) { [weak self] generation in
      await self?.unloadIfIdle(generation: generation)
    }
  }

  /// Minutes until the text model unloads after the last job: nil = stays loaded, 0 = at once.
  /// The Low Energy delay (`lowEnergyMinutes`) can only shorten the memory setting. A hotkey
  /// preload with "after each task" keeps the model for the dictation that follows.
  static func unloadDelayMinutes(policy: LLMUnloadPolicy, idleMinutes: Int, lowEnergyMinutes: Int?, afterPreload: Bool) -> Int? {
    switch policy {
    case .afterEachTask:
      return afterPreload ? nil : 0
    case .never:
      return lowEnergyMinutes
    case .afterIdle:
      let own = max(idleMinutes, 1)
      return lowEnergyMinutes.map { min($0, own) } ?? own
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
