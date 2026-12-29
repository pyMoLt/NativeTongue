import AppKit
import AVFoundation
import ComposableArchitecture
import Foundation
import HexCore

private let boxLogger = HexLog.transcription

/// Dictation box: dictations collect here, can be
/// edited, formatted and corrected, and are inserted into the target app only
/// on ✓. Enter/Escape never confirm or discard.
@Reducer
struct DictationBoxFeature {
  struct LearnCandidate: Equatable, Identifiable {
    let id = UUID()
    var original: String
    var replacement: String
    var isSelected = true
  }

  struct SuggestionState: Equatable {
    var range: NSRange
    var word: String
    /// Original spelling when the word was replaced automatically.
    var original: String?
    /// Original spoken command word when a punctuation mark came from a voice command.
    var commandOriginal: String? = nil
    var suggestions: [Suggestion] = []
    var isLoading = true
  }

  /// AI post-processing in the box: the ✨ button becomes ⇄ (diff) after a run.
  enum AIPhase: Equatable {
    case idle
    /// Running with this style id.
    case running(String)
    case done
  }

  enum Phase: Equatable {
    case editing
    /// After ✓: offer manual corrections for the lexicon.
    case learning
  }

  /// Lightweight UI mirror of the active Tape timeline (raw 16 kHz PCM samples live
  /// in `TapeSessionAudioStore` so TCA value-type diffs stay fast and 0-copy).
  struct TapeState: Equatable {
    var peaks: [TapeWaveformPeak] = []
    var durationSec: Double = 0
    var words: [TapeWord] = []
    var playheadSec: Double = 0
    var selectionSec: Range<Double>? = nil
    var recordMode: TapeRecordMode = .insert
    var viewMode: TapeTextViewMode = .aroundPlayhead
    var playbackRate: Float = 1.0
    var zoom: Double = 1.0
    var isPlaying = false
    var isMuted = false
    var canUndo = false
    var canRedo = false
    var isRetranscribing = false
    /// Installed batch ASR model IDs available in the "Re-transcribe with…" menu.
    var installedBatchModels: [String] = []
    /// Display name override after re-transcribing with a different model.
    var activeModelName: String? = nil
    /// Anchor word for Shift-click range selection in the synchronized text view.
    var wordSelectionAnchorID: UUID? = nil

    var hasAudio: Bool { durationSec > 0.01 }
    var hasSelection: Bool {
      guard let sel = selectionSec else { return false }
      return sel.upperBound - sel.lowerBound >= 0.05
    }
  }

  /// Payload sent from `TapeSessionAudioStore` back to TCA state after a timeline mutation.
  struct TapeSyncPayload: Equatable, Sendable {
    var peaks: [TapeWaveformPeak]
    var durationSec: Double
    var words: [TapeWord]
    var fullText: String
    var uncertainWords: [String]
    var playheadSec: Double
    var selectionSec: Range<Double>?
    var canUndo: Bool
    var canRedo: Bool
    var statusMessage: String
    var modelName: String?
    /// Non-nil when a middle splice touched existing audio and should refine cross-boundary context.
    var localRetranscribeWindow: Range<Double>?
  }

  @ObservableState
  struct State: Equatable {
    /// A box session is running: dictation results go into the box.
    var isPresented = false
    /// The panel is on screen. With "open after the first dictation" a session starts
    /// invisible and appears with its first text.
    var isVisible = false
    /// The box held text at some point (a cleared box is not closed automatically).
    var hadText = false
    var phase: Phase = .editing
    var text = BoxText()
    /// Bumped on programmatic changes so the editor replaces its content.
    var revision = 0
    var selection = NSRange(location: 0, length: 0)
    var targetBundleID: String?
    var targetAppName: String?
    /// Captured original app when the box opened (restores AXWindow/AXUIElement focus on insert).
    var originApp: ExternalAppTarget?
    /// Most recently active non-NativeTongue app while the box stayed open.
    var frontmostApp: ExternalAppTarget?
    /// Active insert destination (Origin, Frontmost, or explicit running app).
    var destination: InsertDestination = .origin
    /// Live window pinning (initialized from `dictationBoxConfig.windowBehavior`, togglable via pin button / ⌘P).
    var isPinned = true
    var mode: DictationMode = .literal
    var language = "de"
    /// Selection frozen at recording start: the next result replaces it.
    var replacementRange: NSRange?
    var spellingMode = false
    var lastAction = ""
    var audioURLs: [URL] = []
    /// Text before each dictation/edit/AI run, for „streich das“ and ⌘Z undo.
    var snapshots: [BoxText] = []
    /// Redo stack for snapshot undo (⌘⇧Z).
    var redoSnapshots: [BoxText] = []
    var learnCandidates: [LearnCandidate] = []
    /// Counters of earlier manual corrections, loaded when the box opens.
    var learnedCorrections: [LearnedCorrection] = []
    /// Active text snippets from Vocabulary, offered in the Snippets menu.
    var snippets: [TextSnippet] = []
    /// Guards the background LLM preload to fire at most once per box session.
    var hasPreloadedLLM = false
    var suggestion: SuggestionState?
    var isConfirmingDiscard = false
    var aiPhase: AIPhase = .idle
    /// Box text before the last AI run (diff "before" side).
    var aiOriginalText = ""
    var aiResultText = ""
    /// Changes of the AI result that show the original text instead.
    var aiKeptOriginal: Set<Int> = []

    /// The AI result in pieces against the text before the AI run.
    var aiPieces: [HunkDiff.Piece] { HunkDiff.pieces(original: aiOriginalText, ai: aiResultText) }
    var aiIssues: [PolishGuardIssue] = []
    var isShowingDiff = false
    /// Command Mode: the box holds a selection from another app; a
    /// spoken or typed instruction (or a style) rewrites it and ✓ replaces
    /// the selection.
    var isCommandMode = false
    var instruction = ""
    /// Audio-Tape dictation box state (active when `appearance.dictationBox.style == .tape`).
    var tape = TapeState()
    @Shared(.hexSettings) var hexSettings: HexSettings
    /// Settings of the target app's profile.
    var targetSettings: HexSettings { hexSettings.effective(forApp: targetBundleID) }
    @Shared(.isDictationBoxPresented) var isDictationBoxPresented: Bool = false
    @Shared(.isDictationBoxVisible) var isDictationBoxVisible: Bool = false
    @Shared(.dictationBoxPlainText) var plainTextForCommands: String = ""
    @Shared(.transcriptionHistory) var transcriptionHistory: TranscriptionHistory
    @Shared(.lastTranscript) var lastTranscript: LastTranscript? = nil

    var baseFont: NSFont {
      BoxTextStyle.baseFont(name: hexSettings.boxFontName, size: hexSettings.boxFontSize)
    }

    var wordCount: Int { BoxTextEditing.wordCount(text.string) }

    /// The ✨ button is offered when AI post-processing and the box button are on.
    var offersAI: Bool {
      hexSettings.postProcessing.isAIAvailable && hexSettings.postProcessing.boxButtonEnabled
    }

    /// True when the standalone Audio-Tape box style is active.
    var isTapeStyle: Bool {
      hexSettings.appearance.dictationBox.style == .tape
    }

    /// Resolves the currently active insert destination into target metadata.
    var resolvedDestination: (bundleID: String?, appName: String?, pid: pid_t?, restoreOriginFocus: Bool) {
      switch destination {
      case .origin:
        if let origin = originApp {
          return (origin.bundleID, origin.name, origin.pid > 0 ? origin.pid : nil, true)
        }
        return (targetBundleID, targetAppName, nil, true)
      case .frontmost:
        if let front = frontmostApp {
          return (front.bundleID, front.name, front.pid > 0 ? front.pid : nil, false)
        }
        if let origin = originApp {
          return (origin.bundleID, origin.name, origin.pid > 0 ? origin.pid : nil, true)
        }
        return (targetBundleID, targetAppName, nil, false)
      case let .app(custom):
        return (custom.bundleID, custom.name, custom.pid > 0 ? custom.pid : nil, custom.pid == originApp?.pid)
      }
    }

    /// Short human-readable label for the destination switcher pill.
    var destinationShortName: String {
      resolvedDestination.appName ?? "Active app"
    }

    /// Whether a distinct external app was activated since the box opened.
    var hasDistinctFrontmostApp: Bool {
      guard let front = frontmostApp else { return false }
      guard let origin = originApp else { return true }
      return front.pid != origin.pid || front.bundleID != origin.bundleID
    }
  }

  enum Action: BindableAction {
    case binding(BindingAction<State>)
    case present(targetBundleID: String?, targetAppName: String?, mode: DictationMode, visible: Bool = true)
    /// The recording of this box session ended without a result (cancelled, too short, failed).
    case recordingAbandoned
    case autoCloseFired
    /// Opens the box in Command Mode with the selected text of the target app.
    case presentCommand(targetBundleID: String?, targetAppName: String?, selection: String)
    /// Runs the typed or spoken instruction on the box text.
    case commandRun
    case restoreDraft(BoxText)
    case recordingStarted
    case dictationFinished(DictationSessionOutput, URL)
    /// Text streamed live into the box (Literal + streaming in the box).
    case streamedText(String)
    // Editor
    case textEdited(BoxText, selection: NSRange)
    case selectionChanged(NSRange)
    case wordHovered(NSRange)
    case suggestionsLoaded([Suggestion], for: NSRange)
    case applySuggestion(String)
    case revertCorrection
    case revertCommandMark
    case insertSnippet(TextSnippet)
    case snippetsLoaded([TextSnippet])
    case prepareRedictation
    case spellSelection
    case addHoveredWordToLexicon
    case dismissSuggestions
    // Toolbar
    case toggleBold
    case toggleItalic
    case toggleHeading
    case toggleBullets
    case quoteSelection
    case cycleCase
    case toggleSpellingMode
    case setFont(String)
    case setFontSize(Double)
    case setFormat(OutputFormat)
    case setLanguage(String?)
    // AI post-processing
    /// Runs the AI with this style id.
    case aiTapped(String)
    case aiPartial(String)
    case aiFinished(PolishOutcome)
    case aiCancelTapped
    case diffToggled
    case aiRevertTapped
    /// Switches one change between the AI version and the original.
    case aiChangeToggled(Int)
    /// Keeps the original for these changes (a selection in the comparison).
    case aiChangesKeptOriginal([Int])
    // Tape mode (standalone 4th box style)
    case tapeInstalledModelsLoaded([String])
    case tapeApplied(TapeSyncPayload)
    case tapeTogglePlay
    case tapePlayFrom(Double, endSec: Double?)
    case tapeStopPlayback
    case tapePlaybackTick(Double)
    case tapePlaybackFinished(Double)
    case tapeSeek(Double)
    case tapeStep(Double)
    case tapeJumpStart
    case tapeJumpEnd
    case tapeSelectRange(Range<Double>?)
    case tapeSelectUtterance(Double)
    case tapeWordTapped(UUID, extendSelection: Bool)
    case tapeSelectSentence(UUID)
    case tapeToggleMute
    case tapeCycleRate
    case tapeSetRecordMode(TapeRecordMode)
    case tapeSetViewMode(TapeTextViewMode)
    case tapeSetZoom(Double)
    case tapeDeleteSelection
    case tapeUndo
    case tapeRedo
    case tapeRetranscribe(model: String?, windowSec: Range<Double>?)
    case tapeRetranscribeFailed(String)
    case tapeQuickLearnWord(String)
    // Finish & window controls
    case originCaptured(ExternalAppTarget)
    case externalAppActivated(ExternalAppTarget)
    case setDestination(InsertDestination)
    case toggleDestination
    case togglePinned
    case copyTapped
    case escapePressed
    case undoSnapshot
    case redoSnapshot
    case confirmTapped
    case discardTapped
    case discardConfirmed
    case learnConfirmed
    case learnSkipped
    case learnedLoaded([LearnedCorrection])
    case close
  }

  @Dependency(\.pasteboard) var pasteboard
  @Dependency(\.transcriptPersistence) var transcriptPersistence
  @Dependency(\.lexicon) var lexicon
  @Dependency(\.llm) var llm
  @Dependency(\.transcription) var transcription

  private enum CancelID { case suggestions, draft, ai, autoClose, tapeRetranscribe, llmPreload }

  var body: some ReducerOf<Self> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .present(targetBundleID, targetAppName, mode, visible):
        guard !state.isPresented else { return .none }
        state = State()
        state.isPresented = true
        state.targetBundleID = targetBundleID
        state.targetAppName = targetAppName
        if let targetBundleID {
          state.originApp = ExternalAppTarget(bundleID: targetBundleID, name: targetAppName ?? targetBundleID, pid: 0)
        }
        state.destination = .origin
        state.isPinned = state.hexSettings.dictationBoxConfig.windowBehavior == .alwaysOnTop
        state.mode = mode
        state.language = state.hexSettings.outputLanguage ?? "de"
        state.$isDictationBoxPresented.withLock { $0 = true }
        state.lastAction = targetAppName.map { String(localized: "Target: \($0)") } ?? ""
        let captureEffect: Effect<Action> = isTesting ? .none : .run { [targetBundleID, targetAppName] send in
          let captured = await MainActor.run {
            DictationTargetTracker.shared.captureOrigin(fallbackBundleID: targetBundleID, fallbackAppName: targetAppName)
          }
          if let captured { await send(.originCaptured(captured)) }
        }
        let tapeInitEffect: Effect<Action> = state.isTapeStyle ? .run { [transcription] send in
          await MainActor.run {
            TapeAudioPlayer.shared.stopAndRelease()
            TapeSessionAudioStore.shared.clear()
          }
          var installed: [String] = []
          for descriptor in LocalASRModelCatalog.bundled where !descriptor.streamingOnly {
            if await transcription.isModelDownloaded(descriptor.internalName) {
              installed.append(descriptor.internalName)
            }
          }
          await send(.tapeInstalledModelsLoaded(installed))
        } : .none
        return .merge(captureEffect, tapeInitEffect, visible ? show(&state) : .none, loadLearnedCorrections())

      case .recordingAbandoned:
        return closeIfStillEmpty(&state)

      case .autoCloseFired:
        guard isUntouched(state) else { return .none }
        boxLogger.notice("Empty dictation box closed")
        return finish(&state)

      case let .presentCommand(targetBundleID, targetAppName, selection):
        guard !state.isPresented else { return .none }
        state = State()
        state.isPresented = true
        state.isCommandMode = true
        state.targetBundleID = targetBundleID
        state.targetAppName = targetAppName
        if let targetBundleID {
          state.originApp = ExternalAppTarget(bundleID: targetBundleID, name: targetAppName ?? targetBundleID, pid: 0)
        }
        state.destination = .origin
        state.isPinned = state.hexSettings.dictationBoxConfig.windowBehavior == .alwaysOnTop
        state.mode = .normal
        state.language = state.hexSettings.outputLanguage ?? "de"
        state.text = BoxText(NSAttributedString(string: selection))
        state.revision += 1
        state.$isDictationBoxPresented.withLock { $0 = true }
        state.hadText = true
        state.lastAction = "Say or type what to do with the selection"
        let captureEffect: Effect<Action> = isTesting ? .none : .run { [targetBundleID, targetAppName] send in
          let captured = await MainActor.run {
            DictationTargetTracker.shared.captureOrigin(fallbackBundleID: targetBundleID, fallbackAppName: targetAppName)
          }
          if let captured { await send(.originCaptured(captured)) }
        }
        return .merge(captureEffect, show(&state))

      case .commandRun:
        let instruction = state.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard state.isCommandMode, !instruction.isEmpty else { return .none }
        return startAI(&state, style: AIStyle.oneOff(instruction: instruction))

      case let .restoreDraft(text):
        state = State()
        state.isPresented = true
        state.isPinned = state.hexSettings.dictationBoxConfig.windowBehavior == .alwaysOnTop
        state.text = text
        state.revision += 1
        state.selection = NSRange(location: text.length, length: 0)
        state.mode = state.hexSettings.dictationMode
        state.language = state.hexSettings.outputLanguage ?? "de"
        state.$isDictationBoxPresented.withLock { $0 = true }
        state.hadText = true
        state.lastAction = "Restored dictation"
        return .merge(show(&state), loadLearnedCorrections())

      case .recordingStarted:
        state.replacementRange = state.selection.length > 0 ? state.selection : nil
        state.suggestion = nil
        let stopTape: Effect<Action>
        if state.tape.isPlaying {
          state.tape.isPlaying = false
          stopTape = .run { _ in await MainActor.run { TapeAudioPlayer.shared.pause() } }
        } else {
          stopTape = .none
        }
        // A new dictation keeps an empty box open.
        return .merge(stopTape, .cancel(id: CancelID.autoClose))

      case let .dictationFinished(output, audioURL) where state.isCommandMode && state.aiPhase != .done:
        // Command Mode: the dictation is the instruction, not more text.
        try? FileManager.default.removeItem(at: audioURL)
        state.instruction = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return .send(.commandRun)

      case let .dictationFinished(output, audioURL) where state.isTapeStyle && !state.isCommandMode:
        if let voiceAction = detectBoxVoiceAction(state: state, output: output) {
          FileManager.default.removeItemIfExists(at: audioURL)
          return performBoxVoiceAction(&state, voiceAction)
        }
        let abortAI = abortRunningAI(&state)
        resetAI(&state)
        return .merge(abortAI, applyTapeDictation(&state, output: output, audioURL: audioURL))

      case let .dictationFinished(output, audioURL):
        if let voiceAction = detectBoxVoiceAction(state: state, output: output) {
          FileManager.default.removeItemIfExists(at: audioURL)
          return performBoxVoiceAction(&state, voiceAction)
        }
        state.audioURLs.append(audioURL)
        // A dictation during a running AI pass: the original text comes back
        // first, then the dictation is added.
        let abortAI = abortRunningAI(&state)
        resetAI(&state)
        let applied = applyDictation(&state, output: output)
        return .merge(abortAI, settle(&state), applied)

      case let .streamedText(text):
        guard state.isPresented, state.phase == .editing else { return .none }
        let abortAI = abortRunningAI(&state)
        let appended = appendStreamed(&state, text: text)
        return .merge(abortAI, settle(&state), appended)

      case let .textEdited(text, selection):
        // Editor callbacks also arrive while the AI streams text in.
        if case .running = state.aiPhase { return .none }
        if text.length > 0 { state.hadText = true }
        if text.string != state.text.string, state.aiPhase == .done { resetAI(&state) }
        if let candidate = Self.manualCorrection(from: state.text.string, to: text.string, replacing: state.selection) {
          state.learnCandidates.removeAll { $0.original == candidate.original }
          state.learnCandidates.append(candidate)
        }
        state.text = text
        state.selection = selection
        state.suggestion = nil
        return saveDraft(state)

      case let .aiTapped(styleID):
        return startAI(&state, style: state.targetSettings.postProcessing.style(id: styleID))

      case let .aiPartial(partial):
        guard case .running = state.aiPhase else { return .none }
        state.text = BoxText(NSAttributedString(string: partial, attributes: BoxTextStyle.attributes(font: state.baseFont)))
        state.revision += 1
        return .none

      case let .aiFinished(outcome):
        return finishAI(&state, outcome: outcome)

      case .aiCancelTapped:
        guard case .running = state.aiPhase else { return .none }
        let effect = abortRunningAI(&state)
        state.lastAction = "Post-processing cancelled"
        return effect

      case .diffToggled:
        guard state.aiPhase == .done else { return .none }
        state.isShowingDiff.toggle()
        return .none

      case let .aiChangeToggled(change):
        guard state.aiPhase == .done else { return .none }
        if state.aiKeptOriginal.contains(change) {
          state.aiKeptOriginal.remove(change)
        } else {
          state.aiKeptOriginal.insert(change)
        }
        return applyAIChoices(&state)

      case let .aiChangesKeptOriginal(changes):
        guard state.aiPhase == .done, !changes.isEmpty else { return .none }
        state.aiKeptOriginal.formUnion(changes)
        return applyAIChoices(&state)

      case .aiRevertTapped:
        guard state.aiPhase == .done else { return .none }
        if let previous = state.snapshots.popLast() { state.text = previous }
        state.revision += 1
        resetAI(&state)
        state.lastAction = "Original restored"
        return saveDraft(state)

      case let .selectionChanged(selection):
        state.selection = selection
        guard selection.length > 0, selection.length <= 60 else { return .none }
        let words = BoxTextEditing.wordCount((state.text.string as NSString).substring(with: BoxTextEditing.clamp(selection, length: state.text.length)))
        guard (1...5).contains(words) else { return .none }
        return .send(.wordHovered(selection))

      case let .wordHovered(range):
        let clamped = BoxTextEditing.clamp(range, length: state.text.length)
        guard clamped.length > 0 else { return .none }
        let word = (state.text.string as NSString).substring(with: clamped)
        if state.suggestion?.range == clamped { return .none }
        let original = state.text.value.attribute(.localASRCorrectionOriginal, at: clamped.location, effectiveRange: nil) as? String
        let commandOriginal = state.text.value.attribute(.localASRCommandOriginal, at: clamped.location, effectiveRange: nil) as? String
        if let commandOriginal {
          state.suggestion = SuggestionState(
            range: clamped,
            word: word,
            original: nil,
            commandOriginal: commandOriginal,
            suggestions: [],
            isLoading: false
          )
          return .cancel(id: CancelID.suggestions)
        }
        state.suggestion = SuggestionState(range: clamped, word: word, original: original)
        let context = LexiconContext(
          mode: state.mode,
          language: state.language,
          profile: state.targetSettings.asrProfile,
          activePacks: state.targetSettings.activeLexiconPacks,
          autoReplacePackTermsInLiteral: state.hexSettings.autoReplaceTermsLiteral
        )
        return .run { [lexicon] send in
          let suggestions = await lexicon.suggestions(word, context)
          await send(.suggestionsLoaded(suggestions, for: clamped))
        }
        .cancellable(id: CancelID.suggestions, cancelInFlight: true)

      case let .suggestionsLoaded(suggestions, range):
        guard state.suggestion?.range == range else { return .none }
        state.suggestion?.suggestions = suggestions
        state.suggestion?.isLoading = false
        return .none

      case let .applySuggestion(term):
        guard let suggestion = state.suggestion else { return .none }
        replace(&state, range: suggestion.range, with: term, learnFrom: suggestion.original ?? suggestion.word)
        state.lastAction = String(localized: "“\(suggestion.word)” → “\(term)”")
        return saveDraft(state)

      case .revertCorrection:
        guard let suggestion = state.suggestion, let original = suggestion.original else { return .none }
        replace(&state, range: suggestion.range, with: original, learnFrom: nil)
        state.lastAction = "Replacement undone"
        return saveDraft(state)

      case .revertCommandMark:
        guard let suggestion = state.suggestion, let spoken = suggestion.commandOriginal else { return .none }
        let needsLeadingSpace: Bool = {
          guard suggestion.range.location > 0 else { return false }
          let prev = (state.text.string as NSString).substring(with: NSRange(location: suggestion.range.location - 1, length: 1))
          return prev.first?.isWhitespace == false
        }()
        let restored = needsLeadingSpace ? " \(spoken)" : spoken
        replace(&state, range: suggestion.range, with: restored, learnFrom: nil)
        state.lastAction = String(localized: "Reverted to “\(spoken)”")
        return saveDraft(state)

      case let .insertSnippet(snippet):
        let expanded = snippet.expanded(language: state.language)
        guard !expanded.isEmpty else { return .none }
        let attributed = BoxTextConverter.attributed(fromMarkdown: expanded, baseFont: state.baseFont)
        let target = BoxTextEditing.clamp(state.selection, length: state.text.length)
        insert(&state, attributed, at: target)
        state.hadText = true
        state.lastAction = String(localized: "Snippet: “\(snippet.trigger)”")
        return .merge(settle(&state), saveDraft(state))

      case let .snippetsLoaded(snippets):
        state.snippets = snippets
        return .none

      case .prepareRedictation:
        guard let suggestion = state.suggestion else { return .none }
        state.selection = suggestion.range
        state.revision += 1
        state.suggestion = nil
        state.lastAction = "Re-dictate selection: press the dictation key"
        return .none

      case .spellSelection:
        if let suggestion = state.suggestion {
          state.selection = suggestion.range
          state.revision += 1
        }
        state.suggestion = nil
        state.spellingMode = true
        state.lastAction = "Spelling: press the dictation key"
        return .none

      case .addHoveredWordToLexicon:
        guard let suggestion = state.suggestion else { return .none }
        let entry = LexiconEntry(
          term: suggestion.word,
          lang: state.language.hasPrefix("en") ? "en" : "de",
          category: "user",
          aliases: suggestion.original.map { [$0] } ?? [],
          caseSensitive: true,
          autoReplace: true
        )
        state.suggestion = nil
        state.lastAction = String(localized: "“\(suggestion.word)” added to vocabulary")
        return .run { [lexicon] _ in try? await lexicon.addUserEntries([entry]) }

      case .dismissSuggestions:
        state.suggestion = nil
        return .cancel(id: CancelID.suggestions)

      case .toggleBold:
        return edit(&state, "Bold") { BoxTextEditing.toggleTrait(.boldFontMask, in: $0, range: $1) }
      case .toggleItalic:
        return edit(&state, "Italic") { BoxTextEditing.toggleTrait(.italicFontMask, in: $0, range: $1) }
      case .toggleHeading:
        let base = state.baseFont
        return edit(&state, "Heading") { BoxTextEditing.toggleHeading(in: $0, range: $1, baseFont: base) }
      case .toggleBullets:
        let base = state.baseFont
        return edit(&state, "Bullets") { BoxTextEditing.toggleBullets(in: $0, range: $1, baseFont: base) }
      case .quoteSelection:
        let language = state.language
        return edit(&state, "Quotes") { BoxTextEditing.quote(in: $0, range: $1, language: language) }
      case .cycleCase:
        return edit(&state, "Case") { BoxTextEditing.cycleCase(in: $0, range: $1) }

      case .toggleSpellingMode:
        state.spellingMode.toggle()
        state.lastAction = state.spellingMode ? "Spelling: press the dictation key" : "Spelling off"
        return .none

      case let .setFont(name):
        state.$hexSettings.withLock { $0.boxFontName = name }
        state.text = BoxText(BoxTextEditing.applyBaseFont(state.baseFont, to: state.text.value))
        state.revision += 1
        return saveDraft(state)

      case let .setFontSize(size):
        state.$hexSettings.withLock { $0.boxFontSize = min(max(size, 11), 28) }
        state.text = BoxText(BoxTextEditing.applyBaseFont(state.baseFont, to: state.text.value))
        state.revision += 1
        return saveDraft(state)

      case let .setFormat(format):
        state.$hexSettings.withLock { $0.boxOutputFormat = format }
        return .none

      case let .setLanguage(language):
        state.language = language ?? state.hexSettings.outputLanguage ?? "de"
        return .none

      case let .tapeInstalledModelsLoaded(models):
        state.tape.installedBatchModels = models
        return .none

      case let .tapeApplied(payload):
        state.tape.peaks = payload.peaks
        state.tape.durationSec = payload.durationSec
        state.tape.words = payload.words
        state.tape.playheadSec = payload.playheadSec
        state.tape.selectionSec = payload.selectionSec
        state.tape.canUndo = payload.canUndo
        state.tape.canRedo = payload.canRedo
        state.tape.isRetranscribing = false
        state.tape.wordSelectionAnchorID = nil
        if let modelName = payload.modelName {
          state.tape.activeModelName = modelName
        }
        let attributed = NSMutableAttributedString(
          attributedString: BoxTextConverter.attributed(fromMarkdown: payload.fullText, baseFont: state.baseFont)
        )
        BoxTextConverter.markUncertain(payload.uncertainWords, in: attributed)
        state.text = BoxText(attributed)
        state.selection = NSRange(location: attributed.length, length: 0)
        state.revision += 1
        state.lastAction = payload.statusMessage
        var effects: [Effect<Action>] = [settle(&state), saveDraft(state)]
        if let localWindow = payload.localRetranscribeWindow, !isTesting {
          effects.append(.send(.tapeRetranscribe(model: nil, windowSec: localWindow)))
        }
        return .merge(effects)

      case .tapeTogglePlay:
        guard state.tape.hasAudio else { return .none }
        if state.tape.isPlaying {
          return .send(.tapeStopPlayback)
        }
        let startSec: Double
        let endSec: Double?
        if let sel = state.tape.selectionSec, sel.upperBound - sel.lowerBound >= 0.05 {
          startSec = sel.lowerBound
          endSec = sel.upperBound
        } else {
          startSec = state.tape.playheadSec >= state.tape.durationSec - 0.08 ? 0 : state.tape.playheadSec
          endSec = nil
        }
        return .send(.tapePlayFrom(startSec, endSec: endSec))

      case let .tapePlayFrom(startSec, endSec):
        guard state.tape.hasAudio else { return .none }
        let clampedStart = min(max(0, startSec), state.tape.durationSec)
        state.tape.playheadSec = clampedStart
        state.tape.isPlaying = true
        let rate = state.tape.playbackRate
        let muted = state.tape.isMuted
        guard !isTesting else { return .none }
        return .run { _ in
          await MainActor.run {
            TapeAudioPlayer.shared.play(from: clampedStart, to: endSec, rate: rate, muted: muted)
          }
        }

      case .tapeStopPlayback:
        state.tape.isPlaying = false
        guard !isTesting else { return .none }
        return .run { _ in
          await MainActor.run { TapeAudioPlayer.shared.pause() }
        }

      case let .tapePlaybackTick(sec):
        guard state.tape.isPlaying else { return .none }
        state.tape.playheadSec = min(max(0, sec), state.tape.durationSec)
        return .none

      case let .tapePlaybackFinished(sec):
        state.tape.isPlaying = false
        state.tape.playheadSec = min(max(0, sec), state.tape.durationSec)
        return .none

      case let .tapeSeek(sec):
        guard state.tape.hasAudio else { return .none }
        let clamped = min(max(0, sec), state.tape.durationSec)
        state.tape.playheadSec = clamped
        if state.tape.isPlaying {
          let endSec: Double? = {
            if let sel = state.tape.selectionSec, clamped >= sel.lowerBound, clamped < sel.upperBound {
              return sel.upperBound
            }
            return nil
          }()
          return .send(.tapePlayFrom(clamped, endSec: endSec))
        }
        return .none

      case let .tapeStep(delta):
        guard state.tape.hasAudio else { return .none }
        return .send(.tapeSeek(state.tape.playheadSec + delta))

      case .tapeJumpStart:
        guard state.tape.hasAudio else { return .none }
        return .send(.tapeSeek(0))

      case .tapeJumpEnd:
        guard state.tape.hasAudio else { return .none }
        return .send(.tapeSeek(state.tape.durationSec))

      case let .tapeSelectRange(range):
        if let range {
          let lo = min(max(0, min(range.lowerBound, range.upperBound)), state.tape.durationSec)
          let hi = min(max(0, max(range.lowerBound, range.upperBound)), state.tape.durationSec)
          if hi - lo >= 0.05 {
            state.tape.selectionSec = lo..<hi
            state.tape.playheadSec = lo
            state.lastAction = String(localized: "Selected \(Self.formatTapeTime(lo))–\(Self.formatTapeTime(hi)) — press dictation key to replace")
          } else {
            state.tape.selectionSec = nil
          }
        } else {
          state.tape.selectionSec = nil
          state.tape.wordSelectionAnchorID = nil
        }
        return .none

      case let .tapeSelectUtterance(sec):
        guard state.tape.hasAudio else { return .none }
        return .run { send in
          let range = await MainActor.run {
            TapeSessionAudioStore.shared.timeline.utteranceRange(at: sec)
          }
          await send(.tapeSelectRange(range))
        }

      case let .tapeWordTapped(wordID, extendSelection):
        guard let tapped = state.tape.words.first(where: { $0.id == wordID }) else { return .none }
        if extendSelection,
           let anchorID = state.tape.wordSelectionAnchorID,
           let anchorIdx = state.tape.words.firstIndex(where: { $0.id == anchorID }),
           let tappedIdx = state.tape.words.firstIndex(where: { $0.id == wordID })
        {
          let loIdx = min(anchorIdx, tappedIdx)
          let hiIdx = max(anchorIdx, tappedIdx)
          let ids = Set(state.tape.words[loIdx...hiIdx].map(\.id))
          let start = max(0, (state.tape.words[loIdx].startSec) - 0.05)
          let end = min(state.tape.durationSec, max(start + 0.06, state.tape.words[hiIdx].endSec + 0.05))
          _ = ids
          return .send(.tapeSelectRange(start..<end))
        }
        state.tape.wordSelectionAnchorID = wordID
        state.tape.selectionSec = nil
        return .send(.tapeSeek(tapped.startSec))

      case let .tapeSelectSentence(wordID):
        guard state.tape.hasAudio else { return .none }
        return .run { send in
          let range: Range<Double>? = await MainActor.run {
            let timeline = TapeSessionAudioStore.shared.timeline
            let ids = timeline.sentenceWordIDs(containing: wordID)
            return timeline.timeRange(forWordIDs: ids)
          }
          await send(.tapeSelectRange(range))
        }

      case .tapeToggleMute:
        state.tape.isMuted.toggle()
        let muted = state.tape.isMuted
        state.lastAction = muted ? "Tape audio muted" : "Tape audio unmuted"
        guard !isTesting else { return .none }
        return .run { _ in
          await MainActor.run { TapeAudioPlayer.shared.setMuted(muted) }
        }

      case .tapeCycleRate:
        let rates: [Float] = [1.0, 1.25, 1.5, 2.0]
        let nextIndex = ((rates.firstIndex(where: { abs($0 - state.tape.playbackRate) < 0.05 }) ?? 0) + 1) % rates.count
        let next = rates[nextIndex]
        state.tape.playbackRate = next
        state.lastAction = String(format: "Playback speed %.2g×", next)
        guard !isTesting else { return .none }
        return .run { _ in
          await MainActor.run { TapeAudioPlayer.shared.setRate(next) }
        }

      case let .tapeSetRecordMode(recordMode):
        state.tape.recordMode = recordMode
        state.lastAction = recordMode.helpText
        return .none

      case let .tapeSetViewMode(viewMode):
        state.tape.viewMode = viewMode
        return .none

      case let .tapeSetZoom(zoom):
        state.tape.zoom = min(max(1.0, zoom), 8.0)
        return .none

      case .tapeDeleteSelection:
        guard let sel = state.tape.selectionSec, sel.upperBound - sel.lowerBound >= 0.05 else { return .none }
        state.tape.isPlaying = false
        let playhead = state.tape.playheadSec
        let skipAudioPlayer = isTesting
        return .run { send in
          let payload: TapeSyncPayload = await MainActor.run {
            if !skipAudioPlayer { TapeAudioPlayer.shared.pause() }
            let edit = TapeSessionAudioStore.shared.timeline.deleteRange(sel, priorPlayhead: playhead)
            let timeline = TapeSessionAudioStore.shared.timeline
            if !skipAudioPlayer { TapeAudioPlayer.shared.load(samples: timeline.samples) }
            return TapeSyncPayload(
              peaks: timeline.peaks,
              durationSec: timeline.durationSec,
              words: timeline.words,
              fullText: timeline.fullText,
              uncertainWords: timeline.words.filter(\.isUncertain).map(\.text),
              playheadSec: edit.newPlayheadSec,
              selectionSec: nil,
              canUndo: timeline.canUndo,
              canRedo: timeline.canRedo,
              statusMessage: "Selection deleted",
              modelName: nil,
              localRetranscribeWindow: nil
            )
          }
          await send(.tapeApplied(payload))
        }

      case .tapeUndo:
        guard state.tape.canUndo else { return .none }
        state.tape.isPlaying = false
        let playhead = state.tape.playheadSec
        let sel = state.tape.selectionSec
        let skipAudioPlayer = isTesting
        return .run { send in
          let payload: TapeSyncPayload? = await MainActor.run {
            if !skipAudioPlayer { TapeAudioPlayer.shared.pause() }
            guard let restored = TapeSessionAudioStore.shared.timeline.undo(
              currentPlayheadSec: playhead,
              currentSelectionSec: sel
            ) else { return nil }
            let timeline = TapeSessionAudioStore.shared.timeline
            if !skipAudioPlayer { TapeAudioPlayer.shared.load(samples: timeline.samples) }
            return TapeSyncPayload(
              peaks: timeline.peaks,
              durationSec: timeline.durationSec,
              words: timeline.words,
              fullText: timeline.fullText,
              uncertainWords: timeline.words.filter(\.isUncertain).map(\.text),
              playheadSec: restored.playheadSec,
              selectionSec: restored.selectionSec,
              canUndo: timeline.canUndo,
              canRedo: timeline.canRedo,
              statusMessage: "Undo",
              modelName: nil,
              localRetranscribeWindow: nil
            )
          }
          if let payload { await send(.tapeApplied(payload)) }
        }

      case .tapeRedo:
        guard state.tape.canRedo else { return .none }
        state.tape.isPlaying = false
        let playhead = state.tape.playheadSec
        let sel = state.tape.selectionSec
        let skipAudioPlayer = isTesting
        return .run { send in
          let payload: TapeSyncPayload? = await MainActor.run {
            if !skipAudioPlayer { TapeAudioPlayer.shared.pause() }
            guard let restored = TapeSessionAudioStore.shared.timeline.redo(
              currentPlayheadSec: playhead,
              currentSelectionSec: sel
            ) else { return nil }
            let timeline = TapeSessionAudioStore.shared.timeline
            if !skipAudioPlayer { TapeAudioPlayer.shared.load(samples: timeline.samples) }
            return TapeSyncPayload(
              peaks: timeline.peaks,
              durationSec: timeline.durationSec,
              words: timeline.words,
              fullText: timeline.fullText,
              uncertainWords: timeline.words.filter(\.isUncertain).map(\.text),
              playheadSec: restored.playheadSec,
              selectionSec: restored.selectionSec,
              canUndo: timeline.canUndo,
              canRedo: timeline.canRedo,
              statusMessage: "Redo",
              modelName: nil,
              localRetranscribeWindow: nil
            )
          }
          if let payload { await send(.tapeApplied(payload)) }
        }

      case let .tapeRetranscribe(modelOverride, windowSec):
        guard state.tape.hasAudio else { return .none }
        let modelID = modelOverride ?? state.hexSettings.model(for: state.mode)
        let modelDisplay = (try? LocalASRModelCatalog.descriptor(named: modelID))?.displayName ?? modelID
        state.tape.isRetranscribing = true
        state.lastAction = windowSec == nil ? String(localized: "Re-transcribing with \(modelDisplay) …") : String(localized: "Refining splice …")
        let settings = state.targetSettings
        let mode = state.mode
        let language = state.language
        let playhead = state.tape.playheadSec
        let sel = state.tape.selectionSec
        return .run { [transcription, lexicon] send in
          let sliceInfo: (windowSec: Range<Double>?, samples: [Float], duration: Double) = await MainActor.run {
            let timeline = TapeSessionAudioStore.shared.timeline
            if let windowSec {
              let (snapped, slice) = timeline.retranscribeWindow(around: windowSec)
              return (snapped, slice, timeline.durationSec)
            }
            return (nil, timeline.samples, timeline.durationSec)
          }
          guard !sliceInfo.samples.isEmpty else {
            await send(.tapeRetranscribeFailed("No audio to transcribe"))
            return
          }
          do {
            let userLexicon = await lexicon.userLexicon()
            var request = DictationSessionRunner.Request(settings: settings, bypassFormatting: false)
            request.model = modelID
            request.mode = mode
            request.language = language
            request.boxOpen = true
            request.biasTerms = userLexicon.entries.map(\.term)
            request.vocabulary = Set(userLexicon.entries.map { $0.term.lowercased() })
            let runner = DictationSessionRunner(transcribeSamples: transcription.transcribeSamples)
            let output = try await runner.run(samples: sliceInfo.samples, request: request)
            let clipDuration = Double(sliceInfo.samples.count) / Double(TapeTimeline.sampleRate)
            let decodedWords = TapeTimeline.synthesizeWords(
              from: output.text,
              in: 0..<clipDuration,
              timings: output.wordTimings,
              uncertainWords: Set(output.uncertainWords)
            )
            let payload: TapeSyncPayload = await MainActor.run {
              if let snapped = sliceInfo.windowSec {
                TapeSessionAudioStore.shared.timeline.spliceWords(decodedWords, into: snapped)
              } else {
                TapeSessionAudioStore.shared.timeline.replaceAllWords(decodedWords)
              }
              let timeline = TapeSessionAudioStore.shared.timeline
              return TapeSyncPayload(
                peaks: timeline.peaks,
                durationSec: timeline.durationSec,
                words: timeline.words,
                fullText: timeline.fullText,
                uncertainWords: timeline.words.filter(\.isUncertain).map(\.text),
                playheadSec: min(playhead, timeline.durationSec),
                selectionSec: sel,
                canUndo: timeline.canUndo,
                canRedo: timeline.canRedo,
                statusMessage: sliceInfo.windowSec == nil ? "Re-transcribed with \(modelDisplay)" : "Splice refined",
                modelName: modelOverride != nil ? modelDisplay : nil,
                localRetranscribeWindow: nil
              )
            }
            await send(.tapeApplied(payload))
          } catch {
            await send(.tapeRetranscribeFailed("Re-transcription failed"))
          }
        }
        .cancellable(id: CancelID.tapeRetranscribe, cancelInFlight: true)

      case let .tapeRetranscribeFailed(message):
        state.tape.isRetranscribing = false
        state.lastAction = message
        return .none

      case let .tapeQuickLearnWord(rawWord):
        let clean = rawWord.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        guard !clean.isEmpty else { return .none }
        let entry = LexiconEntry(
          term: clean,
          lang: state.language.hasPrefix("en") ? "en" : "de",
          category: "user",
          aliases: [],
          caseSensitive: true,
          autoReplace: true
        )
        state.lastAction = String(localized: "Added “\(clean)” to vocabulary")
        return .run { [lexicon] _ in
          try? await lexicon.addUserEntries([entry])
        }

      case let .originCaptured(target):
        guard state.isPresented else { return .none }
        state.originApp = target
        if state.targetBundleID == nil {
          state.targetBundleID = target.bundleID
          state.targetAppName = target.name
        }
        if state.lastAction.isEmpty {
          state.lastAction = String(localized: "Target: \(target.name)")
        }
        return .none

      case let .externalAppActivated(target):
        guard state.isPresented else { return .none }
        if state.originApp == nil {
          state.originApp = target
        }
        state.frontmostApp = target
        return .none

      case let .setDestination(destination):
        state.destination = destination
        let resolved = state.resolvedDestination
        state.lastAction = resolved.appName.map { "Target: \($0)" } ?? "Target updated"
        return .none

      case .toggleDestination:
        switch state.destination {
        case .origin:
          guard state.hasDistinctFrontmostApp else { return .none }
          state.destination = .frontmost
        case .frontmost, .app:
          state.destination = .origin
        }
        let resolved = state.resolvedDestination
        state.lastAction = resolved.appName.map { "Target: \($0)" } ?? "Target switched"
        return .none

      case .togglePinned:
        state.isPinned.toggle()
        state.lastAction = state.isPinned ? "Pinned on top" : "Normal window"
        return .run { _ in
          await MainActor.run { NotificationCenter.default.post(name: .dictationBoxPinChanged, object: nil) }
        }

      case .copyTapped:
        return copyToClipboard(&state)

      case .escapePressed:
        if state.suggestion != nil {
          state.suggestion = nil
          return .cancel(id: CancelID.suggestions)
        }
        guard state.hexSettings.dictationBoxConfig.escapeBehavior == .closeEmptyOrPrompt else { return .none }
        if state.text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          return finish(&state)
        }
        state.isConfirmingDiscard = true
        return .none

      case .undoSnapshot:
        guard let previous = state.snapshots.popLast() else { return .none }
        state.redoSnapshots.append(state.text)
        if state.redoSnapshots.count > 50 { state.redoSnapshots.removeFirst() }
        state.text = previous
        state.selection = NSRange(location: previous.length, length: 0)
        state.revision += 1
        resetAI(&state)
        state.lastAction = "Undo"
        return saveDraft(state)

      case .redoSnapshot:
        guard let next = state.redoSnapshots.popLast() else { return .none }
        state.snapshots.append(state.text)
        state.text = next
        state.selection = NSRange(location: next.length, length: 0)
        state.revision += 1
        resetAI(&state)
        state.lastAction = "Redo"
        return saveDraft(state)

      case .confirmTapped:
        return confirm(&state)

      case .discardTapped:
        if state.wordCount > 20 {
          state.isConfirmingDiscard = true
          return .none
        }
        return .send(.discardConfirmed)

      case .discardConfirmed:
        state.isConfirmingDiscard = false
        let discardedWords = state.wordCount
        boxLogger.notice("Dictation box discarded (\(discardedWords) words)")
        return finish(&state)

      case .learnConfirmed:
        let selected = state.learnCandidates.filter(\.isSelected)
        let entries = selected.map { candidate in
          LexiconEntry(
            term: candidate.replacement,
            lang: state.language.hasPrefix("en") ? "en" : "de",
            category: "user",
            aliases: candidate.original.isEmpty ? [] : [candidate.original],
            caseSensitive: true,
            autoReplace: true
          )
        }
        // Accepted pairs become aliases; unticked ones are not offered again.
        let accepted = selected.map { LearnedCorrection(original: $0.original, replacement: $0.replacement) }
        let declined = state.learnCandidates.filter { !$0.isSelected }.map { LearnedCorrection(original: $0.original, replacement: $0.replacement) }
        return .merge(
          .run { [lexicon] _ in
            try? await lexicon.addUserEntries(entries)
            await lexicon.resolveCorrections(accepted, declined)
          },
          .send(.close)
        )

      case let .learnedLoaded(counters):
        state.learnedCorrections = counters
        return .none

      case .learnSkipped:
        return .send(.close)

      case .close:
        return finish(&state)
      }
    }
    Reduce { state, _ in
      // Mirror the text for the command recogniser of the next dictation.
      let plain = state.isPresented ? state.text.string : ""
      if state.plainTextForCommands != plain { state.$plainTextForCommands.withLock { $0 = plain } }
      return .none
    }
  }

  // MARK: - Dictation results

  private func applyDictation(_ state: inout State, output: DictationSessionOutput) -> Effect<Action> {
    var effects: [Effect<Action>] = []
    // Edit commands that refer to earlier dictations in the box.
    for edit in output.document.unappliedEdits {
      switch edit {
      case .deleteLastUtterance, .undo:
        if let previous = state.snapshots.popLast() {
          state.text = previous
          state.lastAction = edit == .undo ? "Undo" : "Deleted last dictation"
        }
      case .deleteLastSentence:
        state.text = BoxText(BoxTextEditing.deleteLastSentence(state.text.value))
        state.lastAction = "Deleted last sentence"
      case .deleteLastWord:
        state.text = BoxText(BoxTextEditing.deleteLastWord(state.text.value))
        state.lastAction = "Deleted last word"
      case let .deleteLastWords(count):
        var text = state.text.value
        for _ in 0..<count { text = BoxTextEditing.deleteLastWord(text) }
        state.text = BoxText(text)
        state.lastAction = String(localized: "Deleted last \(count) words")
      case let .replace(old, new):
        if let replaced = BoxTextEditing.replaceLast(old, with: new, in: state.text.value) {
          state.snapshots.append(state.text)
          state.text = BoxText(replaced)
          state.lastAction = String(localized: "Replaced “\(old)” with “\(new)”")
        } else {
          state.lastAction = String(localized: "⚠︎ “\(old)” not found")
        }
      case .clearAll:
        state.snapshots.append(state.text)
        state.text = BoxText()
        state.lastAction = "Cleared everything"
      }
      state.selection = NSRange(location: state.text.length, length: 0)
      state.revision += 1
    }

    let spell = output.document.boxCommands.contains(.spell)
    let transfer = output.document.boxCommands.contains(.transfer)
    let target = state.replacementRange ?? state.selection
    state.replacementRange = nil

    if state.spellingMode {
      let spelled = SpellingInterpreter.interpret(output.rawText)
      state.spellingMode = false
      if !spelled.isEmpty {
        let original = (state.text.string as NSString).substring(with: BoxTextEditing.clamp(target, length: state.text.length))
        insert(&state, NSAttributedString(string: spelled, attributes: BoxTextStyle.attributes(font: state.baseFont)), at: target)
        state.learnCandidates.append(LearnCandidate(original: original, replacement: spelled))
        state.lastAction = String(localized: "Spelled: “\(spelled)”")
      }
    } else if !output.markdown.isEmpty, !output.document.isEmpty {
      let converted = BoxTextConverter.attributed(fromMarkdown: output.markdown, baseFont: state.baseFont, corrections: output.document.corrections)
      let attributed = NSMutableAttributedString(attributedString: converted)
      BoxTextConverter.markSpokenMarks(output.document.spokenMarks(language: output.language), in: attributed)
      BoxTextConverter.markUncertain(output.uncertainWords, in: attributed)
      let replacedText = target.length > 0
        ? (state.text.string as NSString).substring(with: BoxTextEditing.clamp(target, length: state.text.length))
        : ""
      insert(&state, attributed, at: target)
      if !replacedText.isEmpty, (1...5).contains(BoxTextEditing.wordCount(replacedText)),
         (1...5).contains(BoxTextEditing.wordCount(output.text)), replacedText != output.text {
        state.learnCandidates.append(LearnCandidate(original: replacedText, replacement: output.text))
      }
      if state.lastAction.isEmpty || output.document.unappliedEdits.isEmpty {
        state.lastAction = Self.describe(output)
      }
    }

    if spell {
      state.spellingMode = true
      state.lastAction = "Spelling: press the dictation key"
    }
    effects.append(saveDraft(state))
    if !transfer {
      effects.append(.run { _ in
        await MainActor.run { NotificationCenter.default.post(name: .focusDictationBox, object: nil) }
      })
    }
    if transfer { effects.append(.send(.confirmTapped)) }
    return .merge(effects)
  }

  private func insert(_ state: inout State, _ attributed: NSAttributedString, at range: NSRange) {
    state.snapshots.append(state.text)
    state.redoSnapshots.removeAll()
    if state.snapshots.count > 50 { state.snapshots.removeFirst() }
    let (text, inserted) = BoxTextEditing.insert(attributed, into: state.text.value, replacing: range)
    state.text = BoxText(text)
    state.selection = NSRange(location: inserted.location + inserted.length, length: 0)
    state.revision += 1
  }

  private func replace(_ state: inout State, range: NSRange, with term: String, learnFrom original: String?) {
    let clamped = BoxTextEditing.clamp(range, length: state.text.length)
    let text = NSMutableAttributedString(attributedString: state.text.value)
    var attributes = clamped.length > 0 ? text.attributes(at: clamped.location, effectiveRange: nil) : BoxTextStyle.attributes(font: state.baseFont)
    attributes[.localASRCorrectionOriginal] = nil
    attributes[.localASRCommandOriginal] = nil
    attributes[.localASRUncertain] = nil
    attributes[.underlineStyle] = nil
    attributes[.underlineColor] = nil
    text.replaceCharacters(in: clamped, with: NSAttributedString(string: term, attributes: attributes))
    state.snapshots.append(state.text)
    state.redoSnapshots.removeAll()
    state.text = BoxText(text)
    state.selection = NSRange(location: clamped.location + (term as NSString).length, length: 0)
    state.revision += 1
    state.suggestion = nil
    if let original, original != term {
      state.learnCandidates.removeAll { $0.original == original }
      state.learnCandidates.append(LearnCandidate(original: original, replacement: term))
    }
  }

  /// A deliberate selection replacement can become an optional lexicon alias.
  /// Ignore free typing and punctuation edits, which do not identify a reliable
  /// ASR mistake. The user still chooses whether to save the suggestion.
  static func manualCorrection(from old: String, to new: String, replacing selection: NSRange) -> LearnCandidate? {
    let before = old as NSString
    let after = new as NSString
    guard selection.length > 0, selection.location >= 0,
          NSMaxRange(selection) <= before.length else { return nil }
    let insertedLength = after.length - before.length + selection.length
    guard insertedLength > 0, selection.location + insertedLength <= after.length else { return nil }
    let prefix = before.substring(to: selection.location)
    let suffix = before.substring(from: NSMaxRange(selection))
    guard new.hasPrefix(prefix), new.hasSuffix(suffix) else { return nil }
    let original = before.substring(with: selection).trimmingCharacters(in: .whitespacesAndNewlines)
    let replacement = after.substring(with: NSRange(location: selection.location, length: insertedLength))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard original != replacement,
          (1...5).contains(BoxTextEditing.wordCount(original)),
          (1...5).contains(BoxTextEditing.wordCount(replacement)),
          original.contains(where: \.isLetter), replacement.contains(where: \.isLetter) else { return nil }
    return LearnCandidate(original: original, replacement: replacement)
  }

  private func edit(_ state: inout State, _ label: String, _ transform: (NSAttributedString, NSRange) -> NSAttributedString) -> Effect<Action> {
    let range = state.selection.length > 0
      ? state.selection
      : (BoxTextEditing.wordRange(at: max(state.selection.location - 1, 0), in: state.text.string) ?? state.selection)
    state.snapshots.append(state.text)
    state.redoSnapshots.removeAll()
    state.text = BoxText(transform(state.text.value, range))
    state.revision += 1
    state.lastAction = label
    return saveDraft(state)
  }

  static func describe(_ output: DictationSessionOutput) -> String {
    let tokens = output.document.tokens
    if tokens.last == .paragraphBreak { return "¶ New paragraph" }
    if tokens.last == .lineBreak { return "↵ New line" }
    if let mark = tokens.last(where: { if case .mark = $0 { return true } else { return false } }), case let .mark(value) = mark {
      return "Punctuation “\(value.glyph(language: output.language))”"
    }
    if !output.document.corrections.isEmpty {
      return "\(output.document.corrections.count) term correction(s)"
    }
    return "Dictation added"
  }

  // MARK: - Confirm / copy / discard

  private func buildPayload(_ state: State) -> RichPastePayload? {
    let text = state.text.value
    guard !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    let resolved = state.resolvedDestination
    switch state.hexSettings.boxOutputFormat {
    case .richText:
      return RichPastePayload(
        plain: BoxTextConverter.plainText(from: text),
        rtf: BoxTextConverter.rtf(from: text),
        targetBundleID: resolved.bundleID,
        targetPID: resolved.pid,
        restoreOriginFocus: resolved.restoreOriginFocus
      )
    case .markdown:
      return RichPastePayload(
        plain: BoxTextConverter.markdown(from: text),
        rtf: nil,
        targetBundleID: resolved.bundleID,
        targetPID: resolved.pid,
        restoreOriginFocus: resolved.restoreOriginFocus
      )
    case .plainText:
      return RichPastePayload(
        plain: BoxTextConverter.plainText(from: text),
        rtf: nil,
        targetBundleID: resolved.bundleID,
        targetPID: resolved.pid,
        restoreOriginFocus: resolved.restoreOriginFocus
      )
    }
  }

  private func copyToClipboard(_ state: inout State) -> Effect<Action> {
    guard let payload = buildPayload(state) else { return .none }
    let closes = state.hexSettings.dictationBoxConfig.copyClosesBox
    let historyText = boxHistoryText(state)
    state.$lastTranscript.withLock { $0 = LastTranscript(text: historyText, date: Date(), appName: state.resolvedDestination.appName) }
    state.lastAction = "Copied to clipboard"
    let copyEffect: Effect<Action> = .run { [pasteboard] _ in
      await pasteboard.copyRich(payload)
    }
    if closes {
      return .merge(copyEffect, finish(&state))
    }
    return copyEffect
  }

  private func confirm(_ state: inout State) -> Effect<Action> {
    guard let payload = buildPayload(state) else { return finish(&state) }
    let text = state.text.value
    let resolved = state.resolvedDestination
    let confirmedWords = state.wordCount
    boxLogger.notice("Dictation box confirmed (\(confirmedWords) words)")
    let audioURLs = state.audioURLs
    state.audioURLs = []
    // Every manual correction is counted; „Always replace?“ only from the
    // threshold on. Spelled new words without an original are offered at once.
    let corrections = state.learnCandidates.filter { !$0.original.isEmpty }
      .map { LearnedCorrection(original: $0.original, replacement: $0.replacement) }
    let counted = LearnedCorrection.counting(corrections, into: state.learnedCorrections)
    let offered = Set(LearnedCorrection.offers(counted, threshold: state.hexSettings.textProcessing.learnCorrectionThreshold).map(\.id))
    state.learnCandidates.removeAll { !$0.original.isEmpty && !offered.contains(LearnedCorrection(original: $0.original, replacement: $0.replacement).id) }
    state.learnedCorrections = counted
    let hasLearnCandidates = !state.learnCandidates.isEmpty
    if hasLearnCandidates {
      state.phase = .learning
    }
    let saveHistory = state.hexSettings.saveTranscriptionHistory
    let maxHistoryEntries = state.hexSettings.maxHistoryEntries
    let keepRecordings = state.hexSettings.historyKeepsRecordings
    let history = state.$transcriptionHistory
    let historyText = boxHistoryText(state)
    let isTape = state.isTapeStyle
    let tapeDuration = state.tape.durationSec
    state.tape.isPlaying = false
    state.$lastTranscript.withLock { $0 = LastTranscript(text: historyText, date: Date(), appName: resolved.appName) }
    let target = (resolved.bundleID, resolved.appName)
    return .merge(
      .run { [pasteboard, transcriptPersistence, lexicon] send in
        await MainActor.run {
          TapeAudioPlayer.shared.stopAndRelease()
          TapeSessionAudioStore.shared.clear()
          NotificationCenter.default.post(name: .dictationBoxWillPaste, object: nil)
        }
        await pasteboard.pasteRich(payload)
        // Keep the text in the history (the user's fallback when insertion fails).
        // Tape mode never persists audio to disk — only the transcript is stored if History is enabled.
        if saveHistory {
          if isTape {
            let transcript = Transcript(
              timestamp: Date(),
              text: historyText,
              audioPath: Transcript.noRecording,
              duration: tapeDuration,
              sourceAppBundleID: target.0,
              sourceAppName: target.1
            )
            let removed = history.withLock { $0.insertNewest(transcript, limit: maxHistoryEntries) }
            for entry in removed { try? await transcriptPersistence.deleteAudio(entry) }
          } else if let firstAudio = audioURLs.first {
            let duration = audioURLs.reduce(0.0) { total, url in
              guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return total }
              return total + Double(file.length) / file.processingFormat.sampleRate
            }
            if let transcript = try? await transcriptPersistence.save(
              historyText, firstAudio, duration, target.0, target.1, keepRecording: keepRecordings
            ) {
              let removed = history.withLock { $0.insertNewest(transcript, limit: maxHistoryEntries) }
              // Trimmed entries take their recordings along.
              for entry in removed { try? await transcriptPersistence.deleteAudio(entry) }
            }
          }
        }
        for url in audioURLs { FileManager.default.removeItemIfExists(at: url) }
        DictationBoxDraftStore.remove()
        if !corrections.isEmpty { _ = await lexicon.recordCorrections(corrections) }
        if !hasLearnCandidates { await send(.close) }
      },
      .cancel(id: CancelID.draft),
      .cancel(id: CancelID.tapeRetranscribe)
    )
  }

  // MARK: - Audio Tape Dictation

  private func applyTapeDictation(
    _ state: inout State,
    output: DictationSessionOutput,
    audioURL: URL
  ) -> Effect<Action> {
    let trimmed = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty, !state.tape.hasAudio {
      FileManager.default.removeItemIfExists(at: audioURL)
      return closeIfStillEmpty(&state)
    }
    state.tape.isPlaying = false
    let playhead = state.tape.playheadSec
    let selection = state.tape.selectionSec
    let recordMode = state.tape.recordMode
    let hadAudio = state.tape.hasAudio
    let existingDuration = state.tape.durationSec
    let skipAudioPlayer = isTesting

    return .run { send in
      let loadedSamples = TapeSessionAudioStore.loadMono16kSamples(from: audioURL)
      // Strict audio hygiene: delete the temporary WAV right after loading PCM into RAM.
      FileManager.default.removeItemIfExists(at: audioURL)

      let samples: [Float]
      if !loadedSamples.isEmpty {
        samples = loadedSamples
      } else if !trimmed.isEmpty {
        // Fallback for synthetic/stub files in unit tests (1 s silent buffer).
        samples = [Float](repeating: 0, count: TapeTimeline.sampleRate)
      } else {
        return
      }

      let payload: TapeSyncPayload = await MainActor.run {
        if !skipAudioPlayer { TapeAudioPlayer.shared.pause() }
        let wasSelection = selection.map { $0.upperBound - $0.lowerBound >= 0.05 } ?? false
        let wasMiddleEdit = hadAudio && (wasSelection || playhead < max(0, existingDuration - 0.15))

        let edit = TapeSessionAudioStore.shared.timeline.record(
          samples,
          playheadSec: playhead,
          selectionSec: selection,
          mode: recordMode
        )
        let clipDuration = max(0.05, edit.editedRangeSec.upperBound - edit.editedRangeSec.lowerBound)
        let relativeWords = TapeTimeline.synthesizeWords(
          from: trimmed,
          in: 0..<clipDuration,
          timings: output.wordTimings,
          uncertainWords: Set(output.uncertainWords)
        )
        TapeSessionAudioStore.shared.timeline.spliceWords(relativeWords, into: edit.editedRangeSec)
        let timeline = TapeSessionAudioStore.shared.timeline
        if !skipAudioPlayer { TapeAudioPlayer.shared.load(samples: timeline.samples) }

        let status: String
        if wasSelection {
          status = "Selection replaced"
        } else if !wasMiddleEdit {
          status = hadAudio ? "Tape extended" : "Recorded"
        } else {
          switch recordMode {
          case .insert: status = "Inserted at \(Self.formatTapeTime(playhead))"
          case .overwrite: status = "Overwritten from \(Self.formatTapeTime(playhead))"
          case .fromHere: status = "Replaced from \(Self.formatTapeTime(playhead))"
          }
        }

        // Refine boundary punctuation/capitalization with local context when splicing into existing tape.
        let localWindow: Range<Double>? = (wasMiddleEdit && timeline.durationSec > clipDuration + 0.5)
          ? edit.editedRangeSec
          : nil

        return TapeSyncPayload(
          peaks: timeline.peaks,
          durationSec: timeline.durationSec,
          words: timeline.words,
          fullText: timeline.fullText,
          uncertainWords: timeline.words.filter(\.isUncertain).map(\.text),
          playheadSec: edit.newPlayheadSec,
          selectionSec: nil,
          canUndo: timeline.canUndo,
          canRedo: timeline.canRedo,
          statusMessage: status,
          modelName: nil,
          localRetranscribeWindow: localWindow
        )
      }
      await send(.tapeApplied(payload))
    }
  }

  static func formatTapeTime(_ seconds: Double) -> String {
    let clamped = max(0, seconds)
    let total = Int(clamped.rounded(.down))
    let mins = total / 60
    let secs = total % 60
    return String(format: "%02d:%02d", mins, secs)
  }

  // MARK: - Streaming into the box

  /// Streamed pieces arrive already formatted by the streaming processor in
  /// Literal punctuation mode (spoken punctuation, numbers); only spacing and
  /// sentence-start capitals are fitted to the box text.
  private func appendStreamed(_ state: inout State, text: String) -> Effect<Action> {
    var rendered = text
    guard !rendered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .none }
    let target = BoxTextEditing.clamp(state.replacementRange ?? state.selection, length: state.text.length)
    state.replacementRange = nil
    let before = (state.text.string as NSString).substring(to: target.location)
    rendered = String(StreamingTextJoiner.join(rendered, after: before, adapt: true).drop { $0 == " " })
    if target.location == 0, state.text.length == 0 { state.snapshots.append(state.text) }
    let attributed = BoxTextConverter.attributed(fromMarkdown: rendered, baseFont: state.baseFont)
    let (newText, inserted) = BoxTextEditing.insert(attributed, into: state.text.value, replacing: target)
    state.text = BoxText(newText)
    state.selection = NSRange(location: inserted.location + inserted.length, length: 0)
    state.revision += 1
    resetAI(&state)
    return saveDraft(state)
  }

  private func loadLearnedCorrections() -> Effect<Action> {
    .run { [lexicon] send in
      let user = await lexicon.userLexicon()
      await send(.learnedLoaded(user.learnedCorrections))
      await send(.snippetsLoaded(user.snippets.filter(\.isActive)))
    }
  }

  // MARK: - Opt-in Spoken Box Actions & LLM Preload

  private func detectBoxVoiceAction(state: State, output: DictationSessionOutput) -> BoxVoiceAction? {
    guard state.hexSettings.boxVoiceActionsEnabled, !state.spellingMode else { return nil }
    let raw = output.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    let candidate = raw.isEmpty ? output.text : raw
    return BoxVoiceActionDetector.detect(isolatedUtterance: candidate)
  }

  private func performBoxVoiceAction(_ state: inout State, _ action: BoxVoiceAction) -> Effect<Action> {
    switch action {
    case .confirm:
      return .send(.confirmTapped)
    case .copy:
      return .send(.copyTapped)
    case .runAI:
      guard state.offersAI || state.isCommandMode else { return .none }
      return .send(.aiTapped(state.targetSettings.postProcessing.boxStyleID))
    case .discard:
      return .send(.discardTapped)
    }
  }

  /// Event-driven background LLM preload when the box has text and AI is enabled.
  private func preloadBoxLLMIfNeeded(_ state: inout State) -> Effect<Action> {
    guard !isTesting,
          !state.hasPreloadedLLM,
          state.hadText,
          state.offersAI
    else { return .none }
    let post = state.targetSettings.postProcessing
    guard post.preloadOnHotkey,
          let model = LLMModelCatalog.descriptor(id: post.effectiveBoxModel, settings: post),
          llm.isInstalled(model)
    else { return .none }
    state.hasPreloadedLLM = true
    let modelID = post.effectiveBoxModel
    return .run { [llm] _ in
      await llm.preload(modelID, post)
    }
    .cancellable(id: CancelID.llmPreload, cancelInFlight: true)
  }

  // MARK: - AI post-processing

  /// Stops a running AI pass and restores the text from before it.
  private func abortRunningAI(_ state: inout State) -> Effect<Action> {
    guard case .running = state.aiPhase else { return .none }
    if let previous = state.snapshots.popLast() { state.text = previous }
    state.revision += 1
    resetAI(&state)
    return .cancel(id: CancelID.ai)
  }

  private func resetAI(_ state: inout State) {
    state.aiPhase = .idle
    state.aiIssues = []
    state.isShowingDiff = false
    state.aiKeptOriginal = []
  }

  /// The text history and "Copy last transcript" keep (History → Advanced → Saved text): the
  /// box text, or with an AI result in the box the text from before the AI run.
  private func boxHistoryText(_ state: State) -> String {
    if state.hexSettings.historyText.dictationBox == .beforeAI, state.aiPhase == .done, !state.aiOriginalText.isEmpty {
      return BoxTextConverter.plainText(from: BoxTextConverter.attributed(fromMarkdown: state.aiOriginalText, baseFont: state.baseFont))
    }
    return BoxTextConverter.plainText(from: state.text.value)
  }

  /// The box text with the AI version, except the changes kept as original.
  private func applyAIChoices(_ state: inout State) -> Effect<Action> {
    let markdown = HunkDiff.compose(state.aiPieces, reverted: state.aiKeptOriginal, original: state.aiOriginalText, ai: state.aiResultText)
    let attributed = NSMutableAttributedString(attributedString: BoxTextConverter.attributed(fromMarkdown: markdown, baseFont: state.baseFont))
    let marked = state.aiIssues.map(\.detail).filter { !$0.isEmpty && markdown.contains($0) }
    BoxTextConverter.markUncertain(marked, in: attributed)
    state.text = BoxText(attributed)
    state.selection = NSRange(location: attributed.length, length: 0)
    state.revision += 1
    let kept = state.aiKeptOriginal.count
    state.lastAction = kept == 0 ? String(localized: "Processed version restored")
      : kept == 1 ? String(localized: "1 change keeps the original") : String(localized: "\(kept) changes keep the original")
    return saveDraft(state)
  }

  private func startAI(_ state: inout State, style: AIStyle) -> Effect<Action> {
    let settings = state.targetSettings.postProcessing
    guard state.offersAI || state.isCommandMode, state.aiPhase != .running(style.id) else { return .none }
    let markdown = BoxTextConverter.markdown(from: state.text.value).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !markdown.isEmpty else { return .none }
    let modelID = settings.effectiveBoxModel
    guard let model = LLMModelCatalog.descriptor(id: modelID, settings: settings), llm.isInstalled(model) else {
      state.lastAction = modelID.isEmpty
        ? "⚠︎ No text model selected"
        : "⚠︎ Text model not installed"
      return .none
    }
    state.snapshots.append(state.text)
    state.aiOriginalText = markdown
    state.aiPhase = .running(style.id)
    state.isShowingDiff = false
    state.suggestion = nil
    state.lastAction = String(localized: "\(style.name.uiLocalized) …")
    var prepared = PolishRequest(text: markdown, style: style, modelID: modelID, settings: settings)
    prepared.purpose = .literalDictation
    if settings.context.use != .off {
      // The box text is the whole text; only the app is useful context.
      var appOnly = settings.context
      appOnly.use = .appOnly
      prepared.context = ContextAnalyzer.prompt(ContextHints(), context: AIContext(appName: state.targetAppName), settings: appOnly)
    }
    let request = prepared
    return .run { [llm, lexicon] send in
      var request = request
      let terms = await lexicon.userLexicon().entries.map(\.term)
      request.protectedTerms = terms.filter { request.text.localizedCaseInsensitiveContains($0) }
      // Partial results arrive in order and before the final one.
      let (partials, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
      async let forwarded: Void = {
        for await partial in partials { await send(.aiPartial(partial)) }
      }()
      let outcome = await llm.polish(request, true) { partial in continuation.yield(partial) }
      continuation.finish()
      await forwarded
      await send(.aiFinished(outcome))
    }
    .cancellable(id: CancelID.ai, cancelInFlight: true)
  }

  private func finishAI(_ state: inout State, outcome: PolishOutcome) -> Effect<Action> {
    guard case .running = state.aiPhase else { return .none }
    guard !outcome.failed, let aiText = outcome.aiText else {
      if let previous = state.snapshots.popLast() { state.text = previous }
      state.revision += 1
      resetAI(&state)
      state.lastAction = outcome.notice.map { "⚠︎ " + $0 } ?? "⚠︎ Post-processing failed — text unchanged"
      return .none
    }
    let attributed = NSMutableAttributedString(attributedString: BoxTextConverter.attributed(fromMarkdown: aiText, baseFont: state.baseFont))
    let marked = outcome.issues.map(\.detail).filter { !$0.isEmpty && aiText.contains($0) }
    BoxTextConverter.markUncertain(marked, in: attributed)
    state.text = BoxText(attributed)
    state.selection = NSRange(location: attributed.length, length: 0)
    state.revision += 1
    state.aiResultText = aiText
    state.aiKeptOriginal = []
    state.aiIssues = outcome.issues
    state.aiPhase = .done
    state.isShowingDiff = state.hexSettings.postProcessing.boxShowsDiffAutomatically
    // Which check failed is not shown; uncertain numbers and terms stay marked in the text.
    state.lastAction = outcome.issues.isEmpty
      ? String(localized: "Post-processing done — ⇄ shows the changes") : String(localized: "⚠︎ Check failed — ⇄ shows the changes")
    return saveDraft(state)
  }

  private func finish(_ state: inout State) -> Effect<Action> {
    let audioURLs = state.audioURLs
    resetAI(&state)
    state.isPresented = false
    state.isVisible = false
    state.hadText = false
    state.$isDictationBoxVisible.withLock { $0 = false }
    state.phase = .editing
    state.text = BoxText()
    state.revision += 1
    state.snapshots = []
    state.redoSnapshots = []
    state.originApp = nil
    state.frontmostApp = nil
    state.destination = .origin
    state.tape = TapeState()
    state.hasPreloadedLLM = false
    state.learnCandidates = []
    state.suggestion = nil
    state.spellingMode = false
    state.audioURLs = []
    state.$isDictationBoxPresented.withLock { $0 = false }
    return .merge(
      .cancel(id: CancelID.draft),
      .cancel(id: CancelID.suggestions),
      .cancel(id: CancelID.ai),
      .cancel(id: CancelID.autoClose),
      .cancel(id: CancelID.tapeRetranscribe),
      .cancel(id: CancelID.llmPreload),
      .run { _ in
        for url in audioURLs { FileManager.default.removeItemIfExists(at: url) }
        DictationBoxDraftStore.remove()
        await MainActor.run {
          TapeAudioPlayer.shared.stopAndRelease()
          TapeSessionAudioStore.shared.clear()
          DictationTargetTracker.shared.clear()
          NotificationCenter.default.post(name: .dismissDictationBox, object: nil)
        }
      }
    )
  }

  // MARK: - Opening and closing

  /// Puts the panel on screen (once per session).
  private func show(_ state: inout State) -> Effect<Action> {
    guard !state.isVisible else { return .none }
    state.isVisible = true
    state.$isDictationBoxVisible.withLock { $0 = true }
    return .run { _ in await MainActor.run { NotificationCenter.default.post(name: .presentDictationBox, object: nil) } }
  }

  /// After a dictation or streamed text: text shows the box, an empty result
  /// closes a box that never held text.
  private func settle(_ state: inout State) -> Effect<Action> {
    guard state.isPresented else { return .none }
    if state.text.length > 0 {
      state.hadText = true
      return .merge(.cancel(id: CancelID.autoClose), show(&state), preloadBoxLLMIfNeeded(&state))
    }
    return closeIfStillEmpty(&state)
  }

  /// An invisible session ends at once; a visible empty box closes after the
  /// configured wait unless a new dictation starts first.
  private func closeIfStillEmpty(_ state: inout State) -> Effect<Action> {
    guard isUntouched(state) else { return .none }
    guard state.isVisible else { return finish(&state) }
    let seconds = min(max(state.hexSettings.boxAutoCloseSeconds, 1), 10)
    return .run { send in
      try await Task.sleep(for: .seconds(seconds))
      await send(.autoCloseFired)
    }
    .cancellable(id: CancelID.autoClose, cancelInFlight: true)
  }

  private func isUntouched(_ state: State) -> Bool {
    state.isPresented && state.phase == .editing && !state.isCommandMode && !state.hadText && state.text.length == 0
      && state.aiPhase == .idle
  }

  /// Crash protection: the box text is written (debounced) to the recovery folder.
  private func saveDraft(_ state: State) -> Effect<Action> {
    let text = state.text
    return .run { _ in
      try await Task.sleep(for: .milliseconds(800))
      DictationBoxDraftStore.save(text)
    }
    .cancellable(id: CancelID.draft, cancelInFlight: true)
  }
}

extension Notification.Name {
  static let presentDictationBox = Notification.Name("LocalASR.presentDictationBox")
  static let focusDictationBox = Notification.Name("LocalASR.focusDictationBox")
  static let dismissDictationBox = Notification.Name("LocalASR.dismissDictationBox")
  static let dictationBoxWillPaste = Notification.Name("LocalASR.dictationBoxWillPaste")
}

/// RTF draft of the open box in `Application Support/.../recovery/box-draft.rtf`.
enum DictationBoxDraftStore {
  static var url: URL? {
    guard !isTesting else { return nil }
    return try? URL.hexApplicationSupport.appendingPathComponent("recovery", isDirectory: true).appendingPathComponent("box-draft.rtf")
  }

  static func save(_ text: BoxText) {
    guard let url else { return }
    if text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      remove()
      return
    }
    guard let data = try? text.value.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) else { return }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  static func load() -> BoxText? {
    guard let url, let data = try? Data(contentsOf: url),
          let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
          !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return BoxText(text)
  }

  static func remove() {
    guard let url else { return }
    try? FileManager.default.removeItem(at: url)
  }
}
