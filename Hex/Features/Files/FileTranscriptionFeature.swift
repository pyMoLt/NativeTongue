import AppKit
import AVFoundation
import ComposableArchitecture
import Foundation
import HexCore
import UniformTypeIdentifiers

private let fileLogger = HexLog.transcription

/// File transcription: queue, model/language/profile per file,
/// speaker separation (also afterwards), editor with playback and search,
/// export templates, AI results, finished transcripts kept on this Mac.
@Reducer
struct FileTranscriptionFeature {
  enum JobStatus: Equatable {
    case queued
    case loading
    case transcribing(Double)
    case diarizing
    case done
    case failed(String)
    case cancelled

    var isActive: Bool {
      switch self {
      case .loading, .transcribing, .diarizing: true
      default: false
      }
    }
  }

  /// Language of the files added next.
  enum FileLanguage: String, CaseIterable, Equatable, Sendable {
    case app, automatic, german, english

    var title: String {
      switch self {
      case .app: "App setting"
      case .automatic: "Auto-detect"
      case .german: "German"
      case .english: "English"
      }
    }

    func resolved(_ settings: HexSettings) -> String? {
      switch self {
      case .app: settings.outputLanguage
      case .automatic: nil
      case .german: "de"
      case .english: "en"
      }
    }
  }

  struct Job: Equatable, Identifiable {
    let id: UUID
    var url: URL
    var name: String
    /// Source file bookmark (playback and speaker separation after a restart).
    var bookmark: Data?
    var duration: Double?
    var status: JobStatus = .queued
    var segments: [TranscriptSegment] = []
    var speakerNames: [Int: String] = [:]
    var diarize: Bool
    var expectedSpeakers: ExpectedSpeakers = .automatic
    var mode: DictationMode
    var modelID: String
    var language: String?
    var profile: ASRProfile = .general
    /// AI style run automatically when the transcript is ready (`nil` = off).
    var autoAIStyleID: String?
    /// AI post-processing of the whole transcript (shown next to it).
    var ai: AIResult?
    var isSeparatingSpeakers = false
    var createdAt = Date()

    var speakers: [Int] { Array(Set(segments.compactMap(\.speaker))).sorted() }
    /// Names of all speakers, unnamed ones as "Speaker 2" in the app's language (display, export, AI).
    var shownSpeakerNames: [Int: String] {
      var names = speakerNames
      for speaker in speakers where names[speaker] == nil { names[speaker] = String(localized: "Speaker \(speaker + 1)") }
      return names
    }
    /// Finished without speakers: separation can still run on the source file.
    var canSeparateSpeakers: Bool { status == .done && !segments.isEmpty && speakers.isEmpty && !isSeparatingSpeakers }
  }

  /// Result of an AI run on a transcript; the timed segments stay unchanged.
  struct AIResult: Equatable {
    /// Name and symbol of the style that produced the result.
    var styleName: String
    var styleSymbol: String
    var text: String = ""
    var isRunning = true
    var note: String?
    /// Section being written and number of sections of a long transcript.
    var section: Int?
    var sections: Int?
  }

  @ObservableState
  struct State: Equatable {
    var jobs: IdentifiedArrayOf<Job> = []
    var selectedJobID: Job.ID?
    var diarizeByDefault = false
    var expectedSpeakers: ExpectedSpeakers = .automatic
    var modeForFiles: DictationMode = .normal
    /// "" = the active model of the chosen mode (Literal uses the Literal model).
    var modelForFiles = ""
    var languageForFiles: FileLanguage = .app
    /// `nil` = the app's profile.
    var profileForFiles: ASRProfile?
    /// AI style after transcription (`nil` = off).
    var autoAIStyleID: String?
    /// Installed speech models for the model picker (batch engines only).
    var installedModels: [String] = []
    var isDiarizationInstalled = false
    var isInstallingDiarization = false
    var diarizationProgress = 0.0
    var isImporterPresented = false
    var errorMessage: String?
    var hasRestored = false
    @Shared(.hexSettings) var hexSettings: HexSettings

    var selectedJob: Job? { selectedJobID.flatMap { jobs[id: $0] } }
    var isProcessing: Bool { jobs.contains { $0.status.isActive } }
    /// Model the next file uses.
    var resolvedModel: String { modelForFiles.isEmpty ? hexSettings.model(for: modeForFiles) : modelForFiles }
    var hasCompletedJobs: Bool { jobs.contains { !$0.status.isActive && $0.status != .queued } }
  }

  enum Action: BindableAction {
    case binding(BindingAction<State>)
    case task
    case diarizationStatusLoaded(Bool)
    case installedModelsLoaded([String])
    case restored([FileTranscriptRecord])
    case addFiles([URL])
    case durationLoaded(Job.ID, Double?)
    case removeJob(Job.ID)
    case clearCompleted
    case selectJob(Job.ID?)
    case processNext
    case jobStatus(Job.ID, JobStatus)
    case jobFinished(Job.ID, [TranscriptSegment])
    case cancelJob(Job.ID)
    case retryJob(Job.ID)
    case editSegment(Job.ID, segment: Int, text: String)
    case renameSpeaker(Job.ID, speaker: Int, name: String)
    /// Speaker separation for a finished transcript, without transcribing again.
    case separateSpeakers(Job.ID)
    case speakersSeparated(Job.ID, Result<[SpeakerTurn], any Error>)
    case export(Job.ID, TranscriptExporter.Format)
    case copy(Job.ID, TranscriptExporter.Format)
    case exportAI(Job.ID, markdown: Bool)
    /// Runs an AI style on the transcript; `instruction` non-empty = one-off own instruction.
    case aiRun(Job.ID, styleID: String, instruction: String)
    case aiProgress(Job.ID, Int, Int)
    case aiPartial(Job.ID, String)
    case aiFinished(Job.ID, PolishOutcome)
    case aiCancel(Job.ID)
    case aiDismiss(Job.ID)
    case aiCopy(Job.ID)
    case persist
    case installDiarization
    case diarizationInstallProgress(Double)
    case diarizationInstallFinished(String?)
  }

  @Dependency(\.transcription) var transcription
  @Dependency(\.lexicon) var lexicon
  @Dependency(\.diarization) var diarization
  @Dependency(\.pasteboard) var pasteboard
  @Dependency(\.llm) var llm
  @Dependency(\.fileTranscriptStorage) var storage
  /// App-local waits (the generic clock key cannot be overridden from the hosted tests).
  @Dependency(\.transcriptionTiming) var timing

  private enum CancelID: Hashable { case processing, ai(UUID), separation(UUID), persist }

  var body: some ReducerOf<Self> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding(\.modeForFiles):
        // A model chosen for the other mode may not fit; fall back to the active one.
        if !state.modelForFiles.isEmpty, !state.installedModels.contains(state.modelForFiles) { state.modelForFiles = "" }
        return .none

      case .binding:
        return .none

      case .task:
        let restore = !state.hasRestored
        state.hasRestored = true
        return .run { [diarization, transcription, storage] send in
          if restore { await send(.restored(await storage.load())) }
          await send(.diarizationStatusLoaded(await diarization.isInstalled()))
          var installed: [String] = []
          for descriptor in (try? LocalASRModelCatalog.load()) ?? [] where !descriptor.streamingOnly {
            if await transcription.isModelDownloaded(descriptor.internalName) { installed.append(descriptor.internalName) }
          }
          await send(.installedModelsLoaded(installed))
        }

      case let .diarizationStatusLoaded(installed):
        state.isDiarizationInstalled = installed
        if !installed { state.diarizeByDefault = false }
        return .none

      case let .installedModelsLoaded(models):
        state.installedModels = models
        if !state.modelForFiles.isEmpty, !models.contains(state.modelForFiles) { state.modelForFiles = "" }
        return .none

      case let .restored(records):
        for record in records where state.jobs[id: record.id] == nil {
          state.jobs.append(Self.job(from: record))
        }
        if state.selectedJobID == nil { state.selectedJobID = state.jobs.first?.id }
        return .none

      case let .addFiles(urls):
        var effects: [Effect<Action>] = []
        let settings = state.hexSettings
        for url in urls where AudioImportFileValidator.isSupportedAudioFile(url) {
          guard !state.jobs.contains(where: { $0.url == url && !$0.status.isActive && $0.status != .done }) else { continue }
          let job = Job(
            id: UUID(),
            url: url,
            name: url.lastPathComponent,
            bookmark: Self.bookmark(for: url),
            diarize: state.diarizeByDefault && state.isDiarizationInstalled,
            expectedSpeakers: state.expectedSpeakers,
            mode: state.modeForFiles,
            modelID: state.resolvedModel,
            language: state.languageForFiles.resolved(settings),
            profile: state.profileForFiles ?? settings.asrProfile,
            autoAIStyleID: state.autoAIStyleID
          )
          state.jobs.append(job)
          if state.selectedJobID == nil { state.selectedJobID = job.id }
          effects.append(.run { send in await send(.durationLoaded(job.id, await MediaAudioLoader.duration(of: url))) })
        }
        if urls.contains(where: { !AudioImportFileValidator.isSupportedAudioFile($0) }) {
          state.errorMessage = "Some files were skipped because they contain no supported audio."
        }
        effects.append(.send(.processNext))
        return .merge(effects)

      case let .durationLoaded(id, duration):
        state.jobs[id: id]?.duration = duration
        return .none

      case let .removeJob(id):
        guard let job = state.jobs[id: id], !job.status.isActive else { return .none }
        state.jobs.remove(id: id)
        if state.selectedJobID == id { state.selectedJobID = state.jobs.first?.id }
        return .merge(.cancel(id: CancelID.ai(id)), .cancel(id: CancelID.separation(id)), .send(.persist))

      case .clearCompleted:
        let finished = state.jobs.filter { !$0.status.isActive && $0.status != .queued }.map(\.id)
        state.jobs.removeAll { finished.contains($0.id) }
        if let selected = state.selectedJobID, state.jobs[id: selected] == nil { state.selectedJobID = state.jobs.first?.id }
        return .merge(finished.map { .cancel(id: CancelID.ai($0)) } + [.send(.persist)])

      case let .selectJob(id):
        state.selectedJobID = id
        return .none

      case .processNext:
        guard !state.isProcessing, let job = state.jobs.first(where: { $0.status == .queued }) else { return .none }
        state.jobs[id: job.id]?.status = .loading
        let settings = state.hexSettings
        let model = job.modelID
        guard !model.isEmpty else {
          state.jobs[id: job.id]?.status = .failed("Choose and install a model first.")
          return .send(.processNext)
        }
        let biasingEnabled = settings.isBiasingEnabled(for: model)
        var request = FileTranscriptionRunner.Request(
          model: model,
          mode: job.mode,
          language: job.language,
          profile: job.profile,
          activePacks: settings.activeLexiconPacks,
          autoReplacePackTerms: settings.autoReplaceTermsLiteral,
          formatNumbers: settings.numberFormattingEnabled,
          englishCommands: settings.englishCommandsEnabled
        )
        let url = Self.resolvedURL(job)
        let diarize = job.diarize
        let diarizationOptions = Self.diarizationOptions(job.expectedSpeakers, settings: settings)
        // Speaker separation (CPU and Neural Engine) next to the transcription (Max, or set in Advanced).
        let overlap = settings.performance.resolvedOverlapFiles(onACPower: PowerSourceMonitor.shared.isOnACPower)
        return .run { [transcription, lexicon, diarization] send in
          let accessing = url.startAccessingSecurityScopedResource()
          defer { if accessing { url.stopAccessingSecurityScopedResource() } }
          do {
            let samples = try await MediaAudioLoader.loadSamples(from: url)
            if biasingEnabled { request.biasTerms = await lexicon.biasTerms(request.profile) }
            await send(.jobStatus(job.id, .transcribing(0)))
            let runner = FileTranscriptionRunner(transcribeSamples: transcription.transcribeSamples, corrector: lexicon.corrector)
            let overlappedTurns: Task<[SpeakerTurn], Error>? = diarize && overlap
              ? Task { try await diarization.diarize(samples, diarizationOptions) }
              : nil
            var segments: [TranscriptSegment]
            do {
              segments = try await runner.run(samples: samples, request: request) { fraction in
                await send(.jobStatus(job.id, .transcribing(fraction)))
              }
            } catch {
              overlappedTurns?.cancel()
              throw error
            }
            if diarize {
              await send(.jobStatus(job.id, .diarizing))
              let turns: [SpeakerTurn]
              if let overlappedTurns {
                turns = try await withTaskCancellationHandler { try await overlappedTurns.value } onCancel: { overlappedTurns.cancel() }
              } else {
                turns = try await diarization.diarize(samples, diarizationOptions)
              }
              segments = SpeakerAssigner.normalizeOrder(SpeakerAssigner.assign(segments, turns: turns))
            }
            await send(.jobFinished(job.id, segments))
          } catch is CancellationError {
            await send(.jobStatus(job.id, .cancelled))
          } catch {
            fileLogger.error("File transcription failed: \(error.localizedDescription, privacy: .private)")
            await send(.jobStatus(job.id, .failed(error.localizedDescription)))
          }
          await send(.processNext)
        }
        .cancellable(id: CancelID.processing, cancelInFlight: true)

      case let .jobStatus(id, status):
        guard state.jobs[id: id] != nil else { return .none }
        if case .cancelled = state.jobs[id: id]?.status { return .none }
        state.jobs[id: id]?.status = status
        return .none

      case let .jobFinished(id, segments):
        guard let job = state.jobs[id: id] else { return .none }
        state.jobs[id: id]?.segments = segments
        state.jobs[id: id]?.status = .done
        var effects: [Effect<Action>] = [.send(.persist)]
        if let style = job.autoAIStyleID, !segments.isEmpty, state.hexSettings.postProcessing.isAIAvailable {
          effects.append(.send(.aiRun(id, styleID: style, instruction: "")))
        }
        return .merge(effects)

      case let .cancelJob(id):
        guard let job = state.jobs[id: id] else { return .none }
        if job.status.isActive {
          state.jobs[id: id]?.status = .cancelled
          return .merge(.cancel(id: CancelID.processing), .send(.processNext))
        }
        if job.status == .queued { state.jobs[id: id]?.status = .cancelled }
        return .none

      case let .retryJob(id):
        guard let job = state.jobs[id: id], !job.status.isActive else { return .none }
        state.jobs[id: id]?.status = .queued
        state.jobs[id: id]?.segments = []
        state.jobs[id: id]?.ai = nil
        let diarize = job.diarize && state.isDiarizationInstalled
        state.jobs[id: id]?.diarize = diarize
        return .merge(.send(.persist), .send(.processNext))

      case let .editSegment(id, segment, text):
        guard let index = state.jobs[id: id]?.segments.firstIndex(where: { $0.id == segment }) else { return .none }
        state.jobs[id: id]?.segments[index].text = text
        return .send(.persist)

      case let .renameSpeaker(id, speaker, name):
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        state.jobs[id: id]?.speakerNames[speaker] = trimmed.isEmpty ? nil : trimmed
        return .send(.persist)

      case let .separateSpeakers(id):
        guard let job = state.jobs[id: id], job.canSeparateSpeakers else { return .none }
        guard state.isDiarizationInstalled else {
          state.errorMessage = "Install speaker separation first (Files options → Separate speakers)."
          return .none
        }
        state.jobs[id: id]?.isSeparatingSpeakers = true
        let url = Self.resolvedURL(job)
        let options = Self.diarizationOptions(state.expectedSpeakers, settings: state.hexSettings)
        return .run { [diarization] send in
          let accessing = url.startAccessingSecurityScopedResource()
          defer { if accessing { url.stopAccessingSecurityScopedResource() } }
          do {
            let samples = try await MediaAudioLoader.loadSamples(from: url)
            await send(.speakersSeparated(id, .success(try await diarization.diarize(samples, options))))
          } catch {
            await send(.speakersSeparated(id, .failure(error)))
          }
        }
        .cancellable(id: CancelID.separation(id), cancelInFlight: true)

      case let .speakersSeparated(id, result):
        guard let job = state.jobs[id: id] else { return .none }
        state.jobs[id: id]?.isSeparatingSpeakers = false
        switch result {
        case let .success(turns):
          guard !turns.isEmpty else {
            state.errorMessage = "No separate speakers were found in this file."
            return .none
          }
          state.jobs[id: id]?.segments = SpeakerAssigner.normalizeOrder(SpeakerAssigner.assign(job.segments, turns: turns))
          state.jobs[id: id]?.speakerNames = [:]
          state.jobs[id: id]?.diarize = true
          return .send(.persist)
        case let .failure(error):
          if error is CancellationError { return .none }
          fileLogger.error("Speaker separation failed: \(error.localizedDescription, privacy: .private)")
          state.errorMessage = String(localized: "Speaker separation failed: \(error.localizedDescription)")
          return .none
        }

      case let .export(id, format):
        guard let job = state.jobs[id: id], !job.segments.isEmpty else { return .none }
        let title = job.url.deletingPathExtension().lastPathComponent
        let content = TranscriptExporter.export(
          job.segments, format: format, speakerNames: job.shownSpeakerNames, title: title, subtitleLayout: state.hexSettings.subtitleLayout
        )
        return Self.save(content, suggestedName: "\(title).\(format.fileExtension)", fileExtension: format.fileExtension)

      case let .copy(id, format):
        guard let job = state.jobs[id: id], !job.segments.isEmpty else { return .none }
        let title = job.url.deletingPathExtension().lastPathComponent
        let content = TranscriptExporter.export(
          job.segments, format: format, speakerNames: job.shownSpeakerNames, title: title, subtitleLayout: state.hexSettings.subtitleLayout
        )
        return .run { [pasteboard] _ in await pasteboard.copy(content) }

      case let .exportAI(id, markdown):
        guard let job = state.jobs[id: id], let ai = job.ai, !ai.isRunning, !ai.text.isEmpty else { return .none }
        let title = job.url.deletingPathExtension().lastPathComponent
        let content = TranscriptExporter.aiResult(ai.text, styleName: ai.styleName, title: title, markdown: markdown)
        let fileExtension = markdown ? "md" : "txt"
        return Self.save(content, suggestedName: "\(title) – \(ai.styleName).\(fileExtension)", fileExtension: fileExtension)

      case let .aiRun(id, styleID, instruction):
        guard let job = state.jobs[id: id], !job.segments.isEmpty else { return .none }
        let post = state.hexSettings.postProcessing
        guard post.isAIAvailable else {
          state.errorMessage = "Turn on post-processing first (Post-Processing page)."
          return .none
        }
        let modelID = post.effectiveModelID(post.boxModel.isEmpty ? post.autoModel : post.boxModel)
        guard let model = LLMModelCatalog.descriptor(id: modelID, settings: post), llm.isInstalled(model) else {
          state.errorMessage = "Choose an installed model under Post-Processing → Active models."
          return .none
        }
        let ownInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let style = ownInstruction.isEmpty ? post.style(id: styleID) : AIStyle.oneOff(instruction: ownInstruction)
        state.jobs[id: id]?.ai = AIResult(styleName: style.name, styleSymbol: style.symbol)
        // Pauses between segments are preferred places to split long transcripts.
        let input = SpeechPauses.fileText(job.segments, speakerNames: job.shownSpeakerNames)
        var request = PolishRequest(text: input.text, style: style, modelID: model.id, settings: post)
        request.pauses = input.pauses
        request.purpose = .file
        return .run { [llm, lexicon] send in
          var request = request
          request.onProgress = { section, sections in Task { await send(.aiProgress(id, section, sections)) } }
          // Vocabulary terms in the transcript must survive, as in dictations.
          let terms = await lexicon.userLexicon().entries.map(\.term)
          request.protectedTerms = terms.filter { request.text.localizedCaseInsensitiveContains($0) }
          let outcome = await llm.polish(request, true) { partial in
            Task { await send(.aiPartial(id, partial)) }
          }
          await send(.aiFinished(id, outcome))
        }
        .cancellable(id: CancelID.ai(id), cancelInFlight: true)

      case let .aiProgress(id, section, sections):
        guard state.jobs[id: id]?.ai?.isRunning == true else { return .none }
        state.jobs[id: id]?.ai?.section = section
        state.jobs[id: id]?.ai?.sections = sections
        return .none

      case let .aiPartial(id, text):
        guard state.jobs[id: id]?.ai?.isRunning == true else { return .none }
        state.jobs[id: id]?.ai?.text = text
        return .none

      case let .aiFinished(id, outcome):
        guard state.jobs[id: id]?.ai != nil else { return .none }
        state.jobs[id: id]?.ai?.isRunning = false
        if let ai = outcome.aiText, !outcome.failed {
          state.jobs[id: id]?.ai?.text = ai
          state.jobs[id: id]?.ai?.note = outcome.issues.first.map { "⚠︎ \($0.explanation)" }
        } else {
          state.jobs[id: id]?.ai?.note = outcome.notice.map { "⚠︎ " + $0 } ?? "⚠︎ Post-processing failed – transcript unchanged."
        }
        return .send(.persist)

      case let .aiCancel(id):
        state.jobs[id: id]?.ai = nil
        return .cancel(id: CancelID.ai(id))

      case let .aiDismiss(id):
        state.jobs[id: id]?.ai = nil
        return .merge(.cancel(id: CancelID.ai(id)), .send(.persist))

      case let .aiCopy(id):
        guard let text = state.jobs[id: id]?.ai?.text, !text.isEmpty else { return .none }
        return .run { [pasteboard] _ in await pasteboard.copy(text) }

      case .persist:
        // Coalesces bursts (typing in a segment) into one write.
        let records = state.jobs.compactMap(Self.record(from:))
        return .run { [storage, timing] _ in
          try await timing.sleep(.milliseconds(600))
          await storage.save(records)
        }
        .cancellable(id: CancelID.persist, cancelInFlight: true)

      case .installDiarization:
        guard !state.isInstallingDiarization else { return .none }
        state.isInstallingDiarization = true
        state.diarizationProgress = 0
        return .run { [diarization] send in
          do {
            try await diarization.install { value in Task { await send(.diarizationInstallProgress(value)) } }
            await send(.diarizationInstallFinished(nil))
          } catch {
            await send(.diarizationInstallFinished(error.localizedDescription))
          }
        }

      case let .diarizationInstallProgress(value):
        state.diarizationProgress = value
        return .none

      case let .diarizationInstallFinished(error):
        state.isInstallingDiarization = false
        state.errorMessage = error
        return .run { [diarization] send in await send(.diarizationStatusLoaded(await diarization.isInstalled())) }
      }
    }
  }

  // MARK: Helpers

  static func diarizationOptions(_ speakers: ExpectedSpeakers, settings: HexSettings) -> DiarizationOptions {
    DiarizationOptions(
      speakers: speakers,
      maxSpeed: settings.performance.effectiveASRMode(onACPower: PowerSourceMonitor.shared.isOnACPower) == .maxSpeed
    )
  }

  /// Only finished transcripts are kept; the AI result only when complete.
  static func record(from job: Job) -> FileTranscriptRecord? {
    guard job.status == .done, !job.segments.isEmpty else { return nil }
    let ai = job.ai.flatMap { ai in
      ai.isRunning || ai.text.isEmpty ? nil : FileTranscriptRecord.AI(styleName: ai.styleName, styleSymbol: ai.styleSymbol, text: ai.text)
    }
    return FileTranscriptRecord(
      id: job.id, name: job.name, path: job.url.path, bookmark: job.bookmark, duration: job.duration, mode: job.mode,
      modelID: job.modelID, language: job.language, profile: job.profile, segments: job.segments,
      speakerNames: job.speakerNames, ai: ai, createdAt: job.createdAt
    )
  }

  static func job(from record: FileTranscriptRecord) -> Job {
    var job = Job(
      id: record.id,
      url: URL(fileURLWithPath: record.path),
      name: record.name,
      bookmark: record.bookmark,
      duration: record.duration,
      status: .done,
      segments: record.segments,
      speakerNames: record.speakerNameMap,
      diarize: record.segments.contains { $0.speaker != nil },
      mode: record.mode,
      modelID: record.modelID,
      language: record.language,
      profile: record.profile,
      createdAt: record.createdAt
    )
    job.ai = record.ai.map { AIResult(styleName: $0.styleName, styleSymbol: $0.styleSymbol, text: $0.text, isRunning: false) }
    return job
  }

  /// Bookmark that survives a restart (security-scoped when sandboxed).
  static func bookmark(for url: URL) -> Data? {
    (try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil))
      ?? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
  }

  /// The source file, through its bookmark when the file moved or the app restarted.
  static func resolvedURL(_ job: Job) -> URL {
    guard let bookmark = job.bookmark else { return job.url }
    var stale = false
    if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) { return url }
    if let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) { return url }
    return job.url
  }

  private static func save(_ content: String, suggestedName: String, fileExtension: String) -> Effect<Action> {
    .run { _ in
      await MainActor.run {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [UTType(filenameExtension: fileExtension) ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
          try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
          fileLogger.error("Export failed: \(error.localizedDescription, privacy: .private)")
        }
      }
    }
  }
}

/// Finished file transcripts on disk (`file-transcripts.json` next to the settings).
struct FileTranscriptStorageClient: Sendable {
  var load: @Sendable () async -> [FileTranscriptRecord]
  var save: @Sendable ([FileTranscriptRecord]) async -> Void
}

extension FileTranscriptStorageClient: DependencyKey {
  static var fileURL: URL? { try? URL.hexApplicationSupport.appendingPathComponent("file-transcripts.json") }

  static let liveValue = Self(
    load: {
      guard let url = fileURL else { return [] }
      return FileTranscriptStore.load(from: url)
    },
    save: { records in
      guard let url = fileURL else { return }
      do {
        try FileTranscriptStore.save(records, to: url)
      } catch {
        fileLogger.error("Saving file transcripts failed: \(error.localizedDescription, privacy: .private)")
      }
    }
  )

  static let testValue = Self(load: { [] }, save: { _ in })
}

extension DependencyValues {
  var fileTranscriptStorage: FileTranscriptStorageClient {
    get { self[FileTranscriptStorageClient.self] }
    set { self[FileTranscriptStorageClient.self] = newValue }
  }
}
