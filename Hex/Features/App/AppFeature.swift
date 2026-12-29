import AppKit
import ComposableArchitecture
import Dependencies
import HexCore
import SwiftUI

@Reducer
struct AppFeature {
	private enum CancelID {
		case modelMissingFlash
		case modePrewarm
	}

  enum ActiveTab: Equatable, CaseIterable {
    case dictation
    case recording
    case profiles
    case models
    case vocabulary
    case commands
    case dictationBox
    case postProcessing
    case streaming
    case files
    case history
    case settings
    case performance
    case remappings
    case appearance
    case about
  }

  struct ModelStatus: Equatable {
    var loadedModel: String?
    var footprintMB: Int?
  }

  /// Overview → Activity: statistics and both model hosts (numbers only, no content).
  struct ActivityStatus: Equatable {
    var stats = UsageStats()
    var asr = ModelHostSnapshot()
    var llm = ModelHostSnapshot()
  }

	@ObservableState
	struct State {
		var transcription: TranscriptionFeature.State = .init()
		var files: FileTranscriptionFeature.State = .init()
		var settings: SettingsFeature.State = .init()
		var history: HistoryFeature.State = .init()
		var lexicon: LexiconFeature.State = .init()
		var dictationBox: DictationBoxFeature.State = .init()
		var activeTab: ActiveTab = .dictation
		var modelStatus = ModelStatus()
		var activity = ActivityStatus()
		/// Power adapter (true) or battery; updated by IOKit notifications, not polling.
		var isOnACPower = true
		/// Low Power Mode, heat and the "ignore this time" choice, mirrored from `PowerSourceMonitor`.
		var performanceEnvironment = PerformanceEnvironment.current
		var isOnboardingPresented = false
		@Shared(.hexSettings) var hexSettings: HexSettings
		@Shared(.modelBootstrapState) var modelBootstrapState: ModelBootstrapState

    // Permission state
    var microphonePermission: PermissionStatus = .notDetermined
    var accessibilityPermission: PermissionStatus = .notDetermined
    var inputMonitoringPermission: PermissionStatus = .notDetermined
  }

  enum Action: BindableAction {
    case binding(BindingAction<State>)
    case transcription(TranscriptionFeature.Action)
    case files(FileTranscriptionFeature.Action)
    case settings(SettingsFeature.Action)
    case history(HistoryFeature.Action)
    case lexicon(LexiconFeature.Action)
    case dictationBox(DictationBoxFeature.Action)
    case setActiveTab(ActiveTab)
    /// Picks the profile for apps without their own profile.
    case selectManualProfile(String)
    /// The Command Mode shortcut was pressed.
    case commandModeTriggered
    case refreshModelStatus
    case modelStatusLoaded(String?, Int?)
    case unloadModel
    /// Speech and text model (menu bar panel, Performance → Free memory now).
    case unloadAllModels
    case refreshActivity
    case activityLoaded(ActivityStatus)
    case unloadLanguageModel
    case resetUsageStats
    case powerSourceChanged(Bool)
    case performanceEnvironmentChanged(PerformanceEnvironment)
    case ignoreSystemLowPower(Bool)
    case presentOnboarding(Bool)
    case finishOnboarding
    case lexiconMigrated
    case openFiles([URL])
    case exportSettings
    case importSettings
    case settingsImported(SettingsTransfer)
    case settingsTransferFailed(String)
    case task
    case pasteLastTranscript
    case copyLastTranscript
    case cycleDictationMode
    case switchDictationMode(DictationMode)
    case toggleDictationBox
    case toggleMenuPanel
    case quickLearnWord(LexiconEntry)

    // Permission actions
    case checkPermissions
    case permissionsUpdated(mic: PermissionStatus, acc: PermissionStatus, input: PermissionStatus)
    case appActivated
    case modelStatusEvaluated(Bool)
  }

  @Dependency(\.keyEventMonitor) var keyEventMonitor
  @Dependency(\.pasteboard) var pasteboard
  @Dependency(\.transcription) var transcription
  @Dependency(\.permissions) var permissions
  @Dependency(\.lexicon) var lexicon
  @Dependency(\.llm) var llm
  @Dependency(\.usageStats) var usageStats

  var body: some ReducerOf<Self> {
    BindingReducer()

    Scope(state: \.transcription, action: \.transcription) {
      TranscriptionFeature()
    }

    Scope(state: \.files, action: \.files) {
      FileTranscriptionFeature()
    }

    Scope(state: \.settings, action: \.settings) {
      SettingsFeature()
    }

    Scope(state: \.history, action: \.history) {
      HistoryFeature()
    }

    Scope(state: \.lexicon, action: \.lexicon) {
      LexiconFeature()
    }

    Scope(state: \.dictationBox, action: \.dictationBox) {
      DictationBoxFeature()
    }

    Reduce { state, action in
      switch action {
      case .binding:
        return .none
        
      case .task:
        // The stored idle unload time applies from launch, not only once General is opened.
        let idleUnloadMinutes = state.hexSettings.idleUnloadMinutes
        return .merge(
          .run { [transcription] _ in await transcription.configureIdleUnload(idleUnloadMinutes) },
          startPasteLastTranscriptMonitoring(),
          startPowerSourceMonitoring(),
          ensureSelectedModelReadiness(),
          startPermissionMonitoring(),
          promptForPendingRecordingRecovery(),
          prepareLexicon(state: state)
        )
        
      case .pasteLastTranscript:
        guard let text = Self.latestTranscriptText() else {
          return .none
        }
        return .run { [pasteboard] _ in
          await pasteboard.paste(text)
        }

      case .copyLastTranscript:
        guard let text = Self.latestTranscriptText() else {
          return .none
        }
        return .run { [pasteboard] _ in
          await pasteboard.copy(text)
          await MainActor.run {
            NotificationCenter.default.post(name: .showModeHUD, object: nil, userInfo: ["payload": ModeHUDPayload.copied])
          }
        }

      case .cycleDictationMode:
        return .send(.switchDictationMode(state.hexSettings.dictationMode.next))

      case let .switchDictationMode(mode):
        let previousModel = state.hexSettings.activeModel
        state.$hexSettings.withLock { $0.dictationMode = mode }
        let modelID = state.hexSettings.model(for: mode)
        let modelName = (try? LocalASRModelCatalog.descriptor(named: modelID))?
          .displayName.components(separatedBy: " · ").first
        let payload = ModeHUDPayload.mode(mode, modelName: modelName)
        let shouldPrewarm = state.hexSettings.prewarmOnModeSwitch
          && mode != .streaming
          && !modelID.isEmpty
          && modelID != previousModel
          && state.hexSettings.idleUnloadMinutes > 0
          && !isTesting
        let hudEffect: Effect<Action> = .run { _ in
          await MainActor.run {
            NotificationCenter.default.post(name: .showModeHUD, object: nil, userInfo: ["payload": payload])
          }
        }
        guard shouldPrewarm else { return hudEffect }
        let prewarmEffect: Effect<Action> = .run { [transcription] _ in
          guard await transcription.isModelDownloaded(modelID) else { return }
          try? await transcription.prewarm(modelID)
        }
        .cancellable(id: CancelID.modePrewarm, cancelInFlight: true)
        return .merge(hudEffect, prewarmEffect)

      case .toggleDictationBox:
        @Shared(.isDictationBoxVisible) var isDictationBoxVisible: Bool
        if isDictationBoxVisible {
          return .send(.dictationBox(.discardTapped))
        }
        let frontmost = NSWorkspace.shared.frontmostApplication
        let isSelf = frontmost?.bundleIdentifier == Bundle.main.bundleIdentifier
        return .send(.dictationBox(.present(
          targetBundleID: isSelf ? nil : frontmost?.bundleIdentifier,
          targetAppName: isSelf ? nil : frontmost?.localizedName,
          mode: state.hexSettings.dictationMode
        )))

      case .toggleMenuPanel:
        return .run { _ in
          await MainActor.run {
            NotificationCenter.default.post(name: .toggleMenuPanel, object: nil)
          }
        }

      case let .quickLearnWord(entry):
        return .run { [lexicon] send in
          try? await lexicon.addUserEntries([entry])
          await send(.lexicon(.task))
        }
        
      case .transcription(.modelMissing):
        HexLog.app.notice("Model missing - activating app and switching to models")
        state.activeTab = .models
        state.settings.shouldFlashModelSection = true
        return .run { send in
          await MainActor.run {
            HexLog.app.notice("Activating app for model missing")
            NotificationCenter.default.post(name: .presentSettingsWindow, object: nil)
          }
          try? await Task.sleep(for: .seconds(2))
          await send(.settings(.set(\.shouldFlashModelSection, false)))
        }
		.cancellable(id: CancelID.modelMissingFlash, cancelInFlight: true)

      case .transcription(.startRecording):
        // Open the dictation box on the first hotkey of a box session.
        guard state.transcription.isRecording else { return .none }
        return presentBoxIfNeeded(&state)

      case .transcription(.hotKeyPressed) where state.transcription.isStreaming && state.transcription.sessionSettings.dictationBoxEnabled(for: state.transcription.sessionSettings.dictationMode):
        // Streaming / Literal-streaming routed into the Dictation Box: open the box for the new session.
        return presentBoxIfNeeded(&state)

      case .transcription(.cancel), .transcription(.discard), .transcription(.transcriptionError),
           .transcription(.recordingSuperseded), .transcription(.streamingEvent(_, .finished)),
           .transcription(.streamingEvent(_, .failed)):
        // A box session whose recording produced nothing does not stay open empty.
        guard state.dictationBox.isPresented else { return .none }
        return .send(.dictationBox(.recordingAbandoned))

      case let .transcription(.boxStreamedText(text)):
        return .send(.dictationBox(.streamedText(text)))

      case let .transcription(.boxDictationFinished(output, audioURL)):
        return .send(.dictationBox(.dictationFinished(output, audioURL)))

      case .transcription:
        return .none

      case .dictationBox:
        return .none

      case .files:
        return .none

      case .settings(.requestMicrophone):
        return .run { send in
          _ = await permissions.requestMicrophone()
          await send(.checkPermissions)
        }

      case .settings(.requestAccessibility):
        return .run { send in
          await permissions.requestAccessibility()
          // Poll for status change (macOS doesn't provide callback)
          for _ in 0..<10 {
            try? await Task.sleep(for: .seconds(1))
            await send(.checkPermissions)
          }
        }

      case .settings(.requestInputMonitoring):
        return .run { send in
          _ = await permissions.requestInputMonitoring()
          for _ in 0..<10 {
            try? await Task.sleep(for: .seconds(1))
            await send(.checkPermissions)
          }
        }

      case .settings:
        return .none

      case .history(.navigateToSettings):
        state.activeTab = .settings
        return .none
      case .history:
        return .none
      case .lexicon:
        return .none
		case let .setActiveTab(tab):
			state.activeTab = tab
			return .none

      case .commandModeTriggered:
        guard !state.dictationBox.isPresented, !state.transcription.isRecording, !state.transcription.isStreaming else { return .none }
        return .run { send in
          guard let selection = await SelectionReader.selectedText() else {
            await MainActor.run { NSSound.beep() }
            return
          }
          let frontmost = await MainActor.run { NSWorkspace.shared.frontmostApplication }
          await send(.dictationBox(.presentCommand(
            targetBundleID: frontmost?.bundleIdentifier,
            targetAppName: frontmost?.localizedName,
            selection: selection
          )))
        }

      case let .selectManualProfile(id):
        state.$hexSettings.withLock { $0.profiles.manualProfileID = id }
        // The global vocabulary domain (and its model) follows the chosen profile.
        let domain = state.hexSettings.profiles.profile(id: id).domain
        return domain == state.hexSettings.asrProfile ? .none : .send(.settings(.setASRProfile(domain)))

      case .refreshModelStatus:
        return .run { [transcription] send in
          let loaded = await transcription.loadedModel()
          let bytes = await transcription.processFootprintBytes()
          await send(.modelStatusLoaded(loaded, bytes.map { Int($0 / 1_048_576) }))
        }

      case let .modelStatusLoaded(loaded, megabytes):
        state.modelStatus = ModelStatus(loadedModel: loaded, footprintMB: megabytes)
        return .none

      case .unloadModel:
        return .run { [transcription] send in
          await transcription.unloadModel()
          await send(.refreshModelStatus)
          await send(.refreshActivity)
        }

      case .unloadAllModels:
        return .run { [transcription, llm] send in
          await transcription.unloadModel()
          await llm.unload()
          await send(.refreshModelStatus)
          await send(.refreshActivity)
        }

      case .refreshActivity:
        return .run { [transcription, llm, usageStats] send in
          let status = ActivityStatus(
            stats: await usageStats.snapshot(),
            asr: await transcription.statusSnapshot(),
            llm: await llm.status()
          )
          await send(.activityLoaded(status))
        }

      case let .activityLoaded(status):
        state.activity = status
        state.modelStatus.loadedModel = status.asr.modelID
        return .none

      case .unloadLanguageModel:
        return .run { [llm] send in
          await llm.unload()
          await send(.refreshActivity)
        }

      case .resetUsageStats:
        return .run { [usageStats] send in
          await usageStats.reset()
          await send(.refreshActivity)
        }

      case let .powerSourceChanged(onAC):
        state.isOnACPower = onAC
        return .none

      case let .performanceEnvironmentChanged(environment):
        state.performanceEnvironment = environment
        return .none

      case let .ignoreSystemLowPower(ignores):
        PowerSourceMonitor.shared.setIgnoresSystemLowPower(ignores)
        state.performanceEnvironment = PerformanceEnvironment.current
        return .none

      case let .presentOnboarding(presented):
        state.isOnboardingPresented = presented
        return .none

      case .exportSettings:
        let settings = state.hexSettings
        return .run { [lexicon] _ in
          let transfer = SettingsTransfer(settings: settings, userLexicon: await lexicon.userLexicon())
          guard let data = try? transfer.encoded() else { return }
          await MainActor.run {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(AppBrand.name) Settings.json"
            panel.allowedContentTypes = [.json]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try? data.write(to: url, options: .atomic)
          }
        }

      case .importSettings:
        return .run { send in
          let url = await MainActor.run { () -> URL? in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.json]
            panel.allowsMultipleSelection = false
            return panel.runModal() == .OK ? panel.url : nil
          }
          guard let url else { return }
          do {
            await send(.settingsImported(try SettingsTransfer.decode(Data(contentsOf: url))))
          } catch {
            await send(.settingsTransferFailed(error.localizedDescription))
          }
        }

      case let .settingsImported(transfer):
        let applied = transfer.settingsToApply(onto: state.hexSettings)
        state.$hexSettings.withLock { $0 = applied }
        let lexiconValue = transfer.userLexicon
        return .run { [lexicon, transcription] send in
          await transcription.configureIdleUnload(applied.idleUnloadMinutes)
          try? await lexicon.saveUserLexicon(lexiconValue)
          await lexicon.warmUp(applied.activeLexiconPacks)
          await send(.lexicon(.task))
        }

      case let .settingsTransferFailed(message):
        return .run { _ in
          await MainActor.run {
            let alert = NSAlert()
            alert.messageText = String(localized: "Import failed")
            alert.informativeText = message
            alert.runModal()
          }
        }

      case let .openFiles(urls):
        state.activeTab = .files
        return .send(.files(.addFiles(urls)))

      case .lexiconMigrated:
        state.$hexSettings.withLock { $0.hasMigratedLexicon = true }
        return .none

      case .finishOnboarding:
        state.isOnboardingPresented = false
        state.$hexSettings.withLock { $0.hasCompletedV2Onboarding = true }
        return .none

      // Permission handling
      case .checkPermissions:
        return .run { send in
          async let mic = permissions.microphoneStatus()
          async let acc = permissions.accessibilityStatus()
          async let input = permissions.inputMonitoringStatus()
          await send(.permissionsUpdated(mic: mic, acc: acc, input: input))
        }

      case let .permissionsUpdated(mic, acc, input):
        state.microphonePermission = mic
        state.accessibilityPermission = acc
        state.inputMonitoringPermission = input
        return .none

      case .appActivated:
        // App became active - re-check permissions
        return .send(.checkPermissions)

      case .modelStatusEvaluated:
        return .none
      }
    }
  }
  
  /// IOKit posts a notification on change; the stream waits without waking the CPU.
  private func startPowerSourceMonitoring() -> Effect<Action> {
    guard !isTesting else { return .none }
    return .run { send in
      let monitor = PowerSourceMonitor.shared
      await send(.powerSourceChanged(monitor.isOnACPower))
      await send(.performanceEnvironmentChanged(monitor.environment))
      @Shared(.hexSettings) var hexSettings: HexSettings
      await LowEnergySpeechModel.refresh(hexSettings.performance.lowEnergyASRModel)
      await withTaskGroup(of: Void.self) { group in
        group.addTask {
          for await onAC in monitor.changes() { await send(.powerSourceChanged(onAC)) }
        }
        group.addTask {
          for await environment in monitor.environmentChanges() { await send(.performanceEnvironmentChanged(environment)) }
        }
      }
    }
  }

  private static func latestTranscriptText() -> String? {
    @Shared(.lastTranscript) var lastTranscript: LastTranscript? = nil
    @Shared(.transcriptionHistory) var transcriptionHistory: TranscriptionHistory
    if let text = lastTranscript?.text, !text.isEmpty { return text }
    return transcriptionHistory.history.first?.text
  }

  /// Pure shortcut matcher used by the global event monitor and unit tests.
  static func globalShortcutAction(for keyEvent: KeyEvent, settings: HexSettings) -> Action? {
    guard let key = keyEvent.key else { return nil }
    if settings.postProcessing.isAIAvailable, settings.postProcessing.commandModeEnabled,
       let hk = settings.commandModeHotkey, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .commandModeTriggered
    }
    if let hk = settings.pasteLastTranscriptHotkey, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .pasteLastTranscript
    }
    if let hk = settings.globalShortcuts.copyLastTranscript, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .copyLastTranscript
    }
    if let hk = settings.globalShortcuts.cycleMode, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .cycleDictationMode
    }
    if let hk = settings.globalShortcuts.normalMode, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .switchDictationMode(.normal)
    }
    if let hk = settings.globalShortcuts.literalMode, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .switchDictationMode(.literal)
    }
    if let hk = settings.globalShortcuts.streamingMode, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .switchDictationMode(.streaming)
    }
    if let hk = settings.globalShortcuts.dictationBox, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .toggleDictationBox
    }
    if let hk = settings.globalShortcuts.menuPanel, hk.matches(key: key, modifiers: keyEvent.modifiers) {
      return .toggleMenuPanel
    }
    return nil
  }

  private func startPasteLastTranscriptMonitoring() -> Effect<Action> {
    .run { send in
      @Shared(.isSettingHotKey) var isSettingHotKey: Bool
      @Shared(.capturingShortcutSlot) var capturingShortcutSlot: GlobalShortcutSlot?
      @Shared(.hexSettings) var hexSettings: HexSettings

      let token = keyEventMonitor.handleKeyEvent { keyEvent in
        // Skip if user is setting any shortcut
        if isSettingHotKey || capturingShortcutSlot != nil {
          return false
        }

        guard let action = Self.globalShortcutAction(for: keyEvent, settings: hexSettings) else {
          return false
        }

        MainActor.assumeIsolated {
          send(action)
        }
        return true // Intercept the key event
      }

      defer { token.cancel() }

      let (stream, continuation) = AsyncStream<Never>.makeStream()
      await withTaskCancellationHandler {
        // Suspend with zero kernel timers/wakeups until cancelled.
        for await _ in stream {}
      } onCancel: {
        continuation.finish()
        token.cancel()
      }
    }
  }

  private func ensureSelectedModelReadiness() -> Effect<Action> {
    .run { send in
      @Shared(.hexSettings) var hexSettings: HexSettings
      @Shared(.modelBootstrapState) var modelBootstrapState: ModelBootstrapState
      let selectedModel = hexSettings.selectedModel
      guard !selectedModel.isEmpty else {
        await send(.modelStatusEvaluated(false))
        return
      }
      let isReady = await transcription.isModelDownloaded(selectedModel)
      $modelBootstrapState.withLock { state in
        state.modelIdentifier = selectedModel
        if state.modelDisplayName?.isEmpty ?? true {
          state.modelDisplayName = selectedModel
        }
        state.isModelReady = isReady
        if isReady {
          state.lastError = nil
          state.progress = 1
        } else {
          state.progress = 0
        }
      }
      await send(.modelStatusEvaluated(isReady))
    }
  }

  /// One-time migration of older vocabulary/remappings into the user lexicon,
  /// The pack index is built on the first dictation (see TranscriptionFeature).
  private func prepareLexicon(state: State) -> Effect<Action> {
    // Plain values only: no `withLock` on shared settings from a background effect
    // (lock-order deadlock with dependency initialization, see HexAppDelegate).
    let settings = state.hexSettings
    return .run { [lexicon] send in
      if !settings.hasMigratedLexicon {
        do {
          try await lexicon.migrate(settings)
          await send(.lexiconMigrated)
        } catch {
          HexLog.app.error("Lexicon migration failed: \(error.localizedDescription, privacy: .private)")
        }
      }
      // The pack index (~130 MB) is built when dictation starts, not at
      // launch, and released with the idle speech model.
    }
  }

  /// Opens the dictation box for a new box session, also when
  /// Literal streams into the box.
  private func presentBoxIfNeeded(_ state: inout State) -> Effect<Action> {
    let session = state.transcription.sessionSettings
    let mode = session.dictationMode
    var effects: [Effect<Action>] = []
    if !state.dictationBox.isPresented, session.dictationBoxEnabled(for: mode) {
      let frontmost = NSWorkspace.shared.frontmostApplication
      let isSelf = frontmost?.bundleIdentifier == Bundle.main.bundleIdentifier
      effects.append(.send(.dictationBox(.present(
        targetBundleID: isSelf ? nil : frontmost?.bundleIdentifier,
        targetAppName: isSelf ? nil : frontmost?.localizedName,
        mode: mode,
        visible: session.boxOpenTiming == .immediately
      ))))
    }
    if state.dictationBox.isPresented || session.dictationBoxEnabled(for: mode) {
      effects.append(.send(.dictationBox(.recordingStarted)))
    }
    return .concatenate(effects)
  }

  private func promptForPendingRecordingRecovery() -> Effect<Action> {
    .run { send in
      guard !isTesting else { return }
      do {
        let store = try RecordingRecoveryStore()
        let pending = try store.pendingRecordings()
        // An unconfirmed dictation box wins: its text already contains all dictations.
        if let draft = DictationBoxDraftStore.load() {
          let restore = await MainActor.run { () -> Bool in
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = String(localized: "Restore unsent dictation?")
            alert.informativeText = String(localized: "The dictation box was neither inserted nor discarded (\(BoxTextEditing.wordCount(draft.string)) words). The text is stored only on this Mac.")
            alert.addButton(withTitle: String(localized: "Restore"))
            alert.addButton(withTitle: String(localized: "Discard"))
            return alert.runModal() == .alertFirstButtonReturn
          }
          for recording in pending { try? store.remove(recording) }
          if restore {
            await send(.dictationBox(.restoreDraft(draft)))
          } else {
            DictationBoxDraftStore.remove()
          }
          return
        }
        guard let newest = pending.first else { return }

        let response = await MainActor.run { () -> NSApplication.ModalResponse in
          NSApp.activate(ignoringOtherApps: true)
          let alert = NSAlert()
          alert.alertStyle = .warning
          alert.messageText = String(localized: "Unfinished local dictation found")
          let countDescription = pending.count == 1
            ? String(localized: "One interrupted recording is still stored on this Mac.")
            : String(localized: "\(pending.count) interrupted recordings are still stored on this Mac.")
          let dateString = DateFormatter.localizedString(from: newest.createdAt, dateStyle: .medium, timeStyle: .short)
          alert.informativeText = String(localized: "\(countDescription) The newest is from \(dateString). Recovering will transcribe it locally.")
          alert.addButton(withTitle: String(localized: "Recover newest"))
          alert.addButton(withTitle: String(localized: "Later"))
          alert.addButton(withTitle: String(localized: "Discard all"))
          return alert.runModal()
        }

        switch response {
        case .alertFirstButtonReturn:
          await send(.transcription(.recoverRecording(newest.url)))
        case .alertThirdButtonReturn:
          for recording in pending {
            try store.remove(recording)
          }
          HexLog.app.notice("Discarded pending local recordings count=\(pending.count)")
        default:
          break
        }
      } catch {
        HexLog.app.error("Failed to inspect recording recovery items: \(error.localizedDescription, privacy: .private)")
      }
    }
  }

  private func startPermissionMonitoring() -> Effect<Action> {
    .run { send in
      // Initial check on app launch
      await send(.checkPermissions)

      // Monitor app activation events
      for await activation in permissions.observeAppActivation() {
        if case .didBecomeActive = activation {
          await send(.appActivated)
        }
      }

    }
  }

}
