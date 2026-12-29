import AppKit
import ComposableArchitecture
import HexCore
import SwiftUI
import XCTest

@testable import Hex

/// Renders every page light + dark into PNGs for review.
/// Output: $LOCAL_ASR_UI_SNAPSHOT_DIR or <temporary directory>/LocalASR-UI (writable for any test host). No assertions on pixels.
@MainActor
final class UISnapshotTests: XCTestCase {
  private let outputDirectory = ProcessInfo.processInfo.environment["LOCAL_ASR_UI_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? FileManager.default.temporaryDirectory.appendingPathComponent("LocalASR-UI", isDirectory: true)

  private func appState(tab: AppFeature.ActiveTab, mode: DictationMode = .literal) -> AppFeature.State {
    var settings = HexSettings()
    settings.selectedModel = "openai_whisper-large-v3-v20240930_turbo"
    settings.dictationMode = mode
    settings.asrProfile = .technical
    settings.hasCompletedV2Onboarding = true
    settings.activeLexiconPacks = ["technical"]
    var state = AppFeature.State(hexSettings: Shared(value: settings), modelBootstrapState: Shared(value: ModelBootstrapState(isModelReady: true)))
    state.activeTab = tab
    state.modelStatus = .init(loadedModel: "openai_whisper-large-v3-v20240930_turbo", footprintMB: 1_795)
    state.microphonePermission = .granted
    state.accessibilityPermission = .granted
    state.inputMonitoringPermission = .granted
    state.settings = SettingsFeature.State(hexSettings: Shared(value: settings))
    state.settings.modelDownload.availableModels = IdentifiedArray(uniqueElements: LocalASRModelCatalog.bundled.map {
      ModelInfo(name: $0.internalName, isDownloaded: ["openai_whisper-large-v3-v20240930_turbo", "parakeet-ultra-coreml", "qwen3-asr-1.7b-8bit-mlx"].contains($0.internalName))
    })
    state.lexicon = LexiconFeature.State(hexSettings: Shared(value: settings))
    state.lexicon.hasLoaded = true
    state.lexicon.userEntries = [
      LexiconEntry(term: "NativeTongue", lang: "en", category: "user", aliases: ["Native Tongue"], autoReplace: true, profile: .technical),
      LexiconEntry(term: "Qwen", lang: "en", category: "user", aliases: ["Gwen", "Quen"], autoReplace: true),
      LexiconEntry(term: "WhisperKit", lang: "en", category: "user", autoReplace: true, profile: .technical),
    ]
    state.lexicon.packs = [
      LexiconPackInfo(id: "technical", version: "1", license: "MIT / CC0", entryCount: 13_740, fileBytes: 1_244_173),
    ]
    return state
  }

  private func makeStore(_ state: AppFeature.State) -> StoreOf<AppFeature> {
    Store(initialState: state) { EmptyReducer() }
  }

  private func render(_ view: some View, name: String, size: NSSize) throws {
    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    for (appearanceName, suffix) in [(NSAppearance.Name.aqua, "hell"), (.darkAqua, "dunkel")] {
      let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearanceName)
      let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
      hosting.frame = NSRect(origin: .zero, size: size)
      window.contentView = hosting
      window.layoutIfNeeded()
      hosting.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.4))
      hosting.displayIfNeeded()
      guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { continue }
      hosting.cacheDisplay(in: hosting.bounds, to: rep)
      let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
      try data.write(to: outputDirectory.appendingPathComponent("\(name)-\(suffix).png"))
      window.close()
    }
  }

  /// Every page at text sizes XS and XXL, each in the smallest and in a wide window, tall enough
  /// for the whole page (light only). Opt-in: set TEST_RUNNER_LOCAL_ASR_UI_MATRIX=1.
  func testRenderTextSizeAndWidthMatrix() throws {
    guard ProcessInfo.processInfo.environment["LOCAL_ASR_UI_MATRIX"] == "1" else { throw XCTSkip("Set LOCAL_ASR_UI_MATRIX=1") }
    let pages: [AppFeature.ActiveTab] = [.dictation, .recording, .dictationBox, .streaming, .profiles, .models, .postProcessing,
                                          .commands, .vocabulary, .remappings, .files, .history, .settings, .performance, .appearance, .about]
    // Every fixed text size; smallest window, a medium one and a wide one.
    for size in AppearanceTextSize.allCases where size != .system {
      let scale = CGFloat(size.fixedScale)
      let minimum = max(880, FlowSidebar.width(for: scale) + 20 + 2 * FlowMetrics.pagePadding + 560 * max(1, scale))
      for (width, widthName) in [(minimum, "min"), (max(minimum, 1_120), "medium"), (CGFloat(1_440), "wide")] {
        for tab in pages {
          var state = appState(tab: tab, mode: .normal)
          state.$hexSettings.withLock {
            $0.appearance.glass = .solid
            $0.appearance.accent = .ocean
            $0.appearance.textSize = size
            $0.postProcessing.enabled = true
            $0.postProcessing.autoEnabled = true
            $0.postProcessing.autoModel = "qwen35-4b-4bit"
            $0.saveTranscriptionHistory = true
          }
          state.settings = SettingsFeature.State(hexSettings: state.$hexSettings)
          let name = "50-\(size.rawValue)-\(widthName)-\(String(describing: tab))"
          try renderLight(AppView(store: makeStore(state), sidebarOverride: (0, false)), name: name, size: NSSize(width: width, height: 3_400))
        }
      }
    }
  }

  private func renderLight(_ view: some View, name: String, size: NSSize) throws {
    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    hosting.frame = NSRect(origin: .zero, size: size)
    window.contentView = hosting
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    hosting.displayIfNeeded()
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    try data.write(to: outputDirectory.appendingPathComponent("\(name).png"))
    window.close()
  }

  /// Settings pages at the smallest window width for the largest text size: controls must
  /// shorten their labels (short forms, symbols) instead of cutting words off.
  func testRenderMinimumWidthLargeText() throws {
    for (tab, name) in [(AppFeature.ActiveTab.dictation, "40-min-overview"), (.performance, "40-min-performance"),
                        (.dictationBox, "40-min-dictation-box"), (.postProcessing, "40-min-ai"), (.streaming, "40-min-streaming"),
                        (.recording, "40-min-recording"), (.appearance, "40-min-appearance"), (.settings, "40-min-general")] {
      var state = appState(tab: tab)
      state.$hexSettings.withLock {
        $0.appearance.textSize = .xxLarge
        $0.appearance.glass = .solid
        $0.postProcessing.enabled = true
      }
      // 1,150 pt is the window's minimum width at XXL text (sidebar 307 + page 840).
      try render(standardAppView(makeStore(state)), name: name, size: NSSize(width: 1_150, height: 1_600))
    }
    var state = appState(tab: .performance)
    state.$hexSettings.withLock { $0.appearance.textSize = .xxLarge; $0.appearance.glass = .solid }
    let theme = FlowTheme(settings: state.hexSettings.appearance, reduceTransparency: false, reduceMotion: true)
    try render(
      ScrollView { PerformancePageView(store: makeStore(state), advancedInitiallyExpanded: true) }
        .environment(\.flowTheme, theme),
      name: "40-min-performance-advanced", size: NSSize(width: 840, height: 3_400)
    )
  }

  /// Performance page with Advanced open, gauges and macOS Low Power Mode active.
  func testRenderPerformanceVariants() throws {
    var state = appState(tab: .performance)
    state.$hexSettings.withLock {
      $0.performance.mode = .maxSpeed
      $0.performance.liveSystemStyle = .gauges
      $0.performance.maxTuning.mlxCacheMB = 128
    }
    state.performanceEnvironment = PerformanceEnvironment(systemLowPower: true, physicalMemoryGB: 48)
    try render(
      PerformancePageView(store: makeStore(state), advancedInitiallyExpanded: true).environment(\.flowTheme, .standard),
      name: "13c-performance-advanced", size: NSSize(width: 1_040, height: 2_800)
    )
  }

  func testRenderAcceleration() throws {
    let e4b = try XCTUnwrap(LLMModelCatalog.bundled.first { $0.id == "gemma4-e4b-4bit" })
    let card = LLMModelRow(
      model: e4b, isInstalled: true, progress: nil, usedFor: ["Automatic"],
      onInstall: {}, onRemove: {}, onForget: nil, isAccelerated: true, isPromptLookupOn: false
    )
    let backed = card.padding(24).background(Color(nsColor: .windowBackgroundColor)).environment(\.flowTheme, .standard)
    try render(backed, name: "10b-ai-acceleration", size: NSSize(width: 820, height: 300))
    try render(backed, name: "10b-ai-acceleration-narrow", size: NSSize(width: 600, height: 340))
    let manager = LLMModelManager()
    manager.acceleratorProgress[e4b.id] = 0.42
    try render(
      AcceleratorDownloadSheet(model: e4b, models: manager, onInstalled: {})
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.flowTheme, .standard),
      name: "10c-ai-acceleration-download", size: NSSize(width: 420, height: 300)
    )
  }

  /// The AI page for each source (App, Server, Apple Intelligence), tall enough for all groups.
  func testRenderAISources() throws {
    for (source, name) in [(AISource.app, "10d-ai-source-app"), (.server, "10e-ai-source-server"), (.appleIntelligence, "10f-ai-source-apple")] {
      var settings = HexSettings()
      settings.appearance.glass = .solid
      settings.appearance.accent = .ocean
      settings.postProcessing.enabled = true
      settings.postProcessing.autoEnabled = true
      settings.postProcessing.boxButtonEnabled = true
      settings.postProcessing.autoModel = "qwen35-4b-4bit"
      settings.postProcessing.source = source
      settings.postProcessing.endpoint.model = "gemma-4-e4b"
      settings.postProcessing.endpoint.active.knownModels = ["gemma-4-e4b", "qwen3.5-4b"]
      let store: StoreOf<SettingsFeature> = Store(initialState: SettingsFeature.State(hexSettings: Shared(value: settings))) { EmptyReducer() }
      let page = PostProcessingPageView(store: store)
        .flowThemed(settings.appearance)
        .background(Color(nsColor: .windowBackgroundColor))
      try render(page, name: name, size: NSSize(width: 900, height: source == .app ? 3_000 : 2_200))
      // Largest text size at the narrowest settings width.
      settings.appearance.textSize = .xxLarge
      let large: StoreOf<SettingsFeature> = Store(initialState: SettingsFeature.State(hexSettings: Shared(value: settings))) { EmptyReducer() }
      try render(
        PostProcessingPageView(store: large).flowThemed(settings.appearance).background(Color(nsColor: .windowBackgroundColor)),
        name: name + "-xxl", size: NSSize(width: 640, height: source == .app ? 4_200 : 3_200)
      )
    }
  }

  /// The style editor with its "Long texts" form, built-in and custom.
  func testRenderStyleEditor() throws {
    var appearance = HexSettings().appearance
    appearance.glass = .solid
    appearance.accent = .ocean
    let keyFacts = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.keyFactsID))
    for (style, name) in [(keyFacts, "10g-style-editor-key-facts"), (AIStyle.newCustom(), "10h-style-editor-custom")] {
      let editor = StyleEditor(style: style, isEdited: false, isNew: style.isCustom, onSave: { _ in }, onRestore: {}, onDelete: {}, height: 1_150)
        .flowThemed(appearance)
      try render(editor, name: name, size: NSSize(width: 620, height: 1_150))
    }
  }

  /// Overview with post-processing on: the text model card for each source and the last run
  /// with its post-processing, tall enough for the activity card.
  func testRenderOverviewTextModelCards() throws {
    let start = Date().addingTimeInterval(-90)
    for (source, name) in [(AISource.app, "01c-overview-app-model"), (.server, "01d-overview-server"), (.appleIntelligence, "01e-overview-apple")] {
      var state = appState(tab: .dictation, mode: .normal)
      state.$hexSettings.withLock {
        $0.appearance.glass = .solid
        $0.appearance.accent = .ocean
        $0.postProcessing.enabled = true
        $0.postProcessing.source = source
        $0.postProcessing.autoEnabled = true
        $0.postProcessing.autoModel = "gemma4-e2b-4bit"
        $0.idleUnloadMinutes = 0
      }
      state.activity.llm = ModelHostSnapshot(modelID: source == .app ? "gemma4-e2b-4bit" : nil, loadedAt: start, idleUnloadDeadline: nil)
      state.activity.asr = ModelHostSnapshot(modelID: "openai_whisper-large-v3-v20240930_turbo", loadedAt: start, idleUnloadDeadline: nil)
      state.activity.stats.record(run: LastRunMetric(timestamp: start, kind: .asr, modelName: "openai_whisper-large-v3-v20240930_turbo", audioSeconds: 42, elapsedSeconds: 0.6))
      state.activity.stats.record(run: LastRunMetric(timestamp: start.addingTimeInterval(1), kind: .llm, modelName: "gemma4-e2b-4bit", elapsedSeconds: 1.2, words: 118))
      try render(AppView(store: makeStore(state), sidebarOverride: (0, false)), name: name, size: NSSize(width: 1_040, height: 1_900))
    }
    var streaming = appState(tab: .dictation, mode: .streaming)
    streaming.activity.stats.record(run: LastRunMetric(timestamp: start, kind: .streaming, modelName: "nemotron-3.5-streaming-multilingual-coreml", audioSeconds: 130, elapsedSeconds: 130, words: 312))
    try render(AppView(store: makeStore(streaming), sidebarOverride: (0, false)), name: "01f-overview-last-streaming", size: NSSize(width: 1_040, height: 1_900))
  }

  /// Appearance tall enough for the icon choice, with a non-standard app icon and menu bar set.
  func testRenderAppearanceIcons() throws {
    var state = appState(tab: .appearance)
    state.$hexSettings.withLock {
      $0.appearance.glass = .solid
      $0.appearance.accent = .ocean
      $0.appearance.appIcon = .bubble
      $0.appearance.menuBarIcon = .wave
    }
    state.settings = SettingsFeature.State(hexSettings: state.$hexSettings)
    try render(AppView(store: makeStore(state), sidebarOverride: (0, false)), name: "14b-appearance-icons", size: NSSize(width: 1_040, height: 2_600))
  }

  /// The model dropdown opened (its own list, not a system menu) and text-model cards in
  /// their states: in use with speed-ups, not installed, downloading.
  func testRenderModelMenuAndCardStates() throws {
    let items = [
      FlowModelMenuItem(id: "gemma4-e2b-4bit", title: "Gemma 4 E2B · 4-bit", detail: "~2.1 GB RAM", symbols: ["star.fill", "bolt.fill"], section: "Compact & fast"),
      FlowModelMenuItem(id: "qwen35-2b-8bit", title: "Qwen3.5 2B · 8-bit", detail: "~2.4 GB RAM", symbols: ["text.magnifyingglass"], section: "Compact & fast"),
      FlowModelMenuItem(id: "qwen35-4b-4bit", title: "Qwen3.5 4B · 4-bit", detail: "~3.6 GB RAM", section: "All-round"),
      FlowModelMenuItem(id: "medgemma-4b", title: "MedGemma 4B · 4-bit", detail: "~3.4 GB RAM", section: "Specialised"),
    ]
    try render(
      FlowModelMenuList(selection: .constant("gemma4-e2b-4bit"), items: items, footerTitle: "Manage models…", onFooter: {}, close: {})
        .frame(width: 320)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.flowTheme, .standard),
      name: "10d-model-menu-open", size: NSSize(width: 340, height: 360)
    )

    let model = try XCTUnwrap(LLMModelCatalog.bundled.first { $0.id == "gemma4-e2b-4bit" })
    let cards = VStack(spacing: 12) {
      LLMModelRow(model: model, isInstalled: true, progress: nil, usedFor: ["After each dictation"],
                  onInstall: {}, onRemove: {}, onForget: nil, isAccelerated: false, isPromptLookupOn: true)
      LLMModelRow(model: model, isInstalled: false, progress: nil, usedFor: [],
                  onInstall: {}, onRemove: {}, onForget: nil, isAccelerated: false, isPromptLookupOn: false)
      LLMModelRow(model: model, isInstalled: false, progress: 0.42, usedFor: [],
                  onInstall: {}, onRemove: {}, onForget: nil, isAccelerated: false, isPromptLookupOn: false)
    }
    try render(
      cards.padding(24).background(Color(nsColor: .windowBackgroundColor)).environment(\.flowTheme, .standard),
      name: "10e-model-card-states", size: NSSize(width: 820, height: 620)
    )
  }

  func testRenderPages() throws {
    let pages: [(AppFeature.ActiveTab, String)] = [
      (.dictation, "01-overview"),
      (.profiles, "02-profiles"),
      (.models, "03-models"),
      (.recording, "04-recording"),
      (.dictationBox, "05-dictation-box"),
      (.streaming, "06-streaming"),
      (.commands, "07-commands"),
      (.vocabulary, "08-vocabulary"),
      (.remappings, "09-word-rules"),
      (.postProcessing, "10-ai-post-processing"),
      (.files, "11-files"),
      (.history, "12-history"),
      (.settings, "13-general"),
      (.performance, "13b-performance"),
      (.appearance, "14-appearance"),
      (.about, "15-about"),
    ]
    for (tab, name) in pages {
      var state = appState(tab: tab)
      var settings = state.hexSettings
      settings.appearance.glass = .solid
      settings.appearance.accent = .ocean
      if tab == .postProcessing {
        settings.postProcessing.enabled = true
        settings.postProcessing.autoEnabled = true
        settings.postProcessing.autoModel = "qwen35-4b-4bit"
        settings.postProcessing.boxModel = "qwen35-4b-4bit"
      }
      if tab == .history {
        settings.saveTranscriptionHistory = true
      }
      state = AppFeature.State(hexSettings: Shared(value: settings), modelBootstrapState: Shared(value: ModelBootstrapState(isModelReady: true)))
      state.activeTab = tab
      state.modelStatus = .init(loadedModel: "cohere-transcribe-2-8bit-mlx", footprintMB: 1_795)
      state.microphonePermission = .granted
      state.accessibilityPermission = .granted
      state.inputMonitoringPermission = .granted
      state.settings = SettingsFeature.State(hexSettings: Shared(value: settings))
      state.settings.modelDownload.availableModels = IdentifiedArray(uniqueElements: LocalASRModelCatalog.bundled.map {
        ModelInfo(name: $0.internalName, isDownloaded: ["cohere-transcribe-2-8bit-mlx", "openai_whisper-large-v3-v20240930_turbo", "parakeet-ultra-coreml", "nemotron-3.5-streaming-multilingual-coreml"].contains($0.internalName))
      })
      state.lexicon = LexiconFeature.State(hexSettings: Shared(value: settings))
      state.lexicon.hasLoaded = true
      state.lexicon.userEntries = [
        LexiconEntry(term: "NativeTongue", lang: "en", category: "user", aliases: ["Native Tongue"], autoReplace: true, profile: .technical),
        LexiconEntry(term: "WhisperKit", lang: "en", category: "user", autoReplace: true, profile: .technical),
      ]
      state.lexicon.packs = [
        LexiconPackInfo(id: "technical", version: "1", license: "MIT / CC0", entryCount: 13_740, fileBytes: 1_244_173),
      ]
      try render(standardAppView(makeStore(state)), name: name, size: NSSize(width: 1_040, height: 820))
      if tab == .models {
        // Sidebar narrowed to its icons and closed (the page gets the room).
        try render(AppView(store: makeStore(state), sidebarOverride: (-1, false)), name: "03b-sidebar-symbole", size: NSSize(width: 1_040, height: 820))
        try render(AppView(store: makeStore(state), sidebarOverride: (0, true)), name: "03c-sidebar-zu", size: NSSize(width: 1_040, height: 820))
      }
    }
  }

  /// The main window with the standard sidebar, independent of the app's saved sidebar width.
  private func standardAppView(_ store: StoreOf<AppFeature>) -> AppView {
    AppView(store: store, sidebarOverride: (0, false))
  }

  /// Files editor with a finished, speaker-separated transcript (layout check
  /// against Overview/History at the default and a wide window).
  func testRenderFilesEditor() throws {
    var state = appState(tab: .files, mode: .normal)
    var settings = state.hexSettings
    settings.appearance.glass = .solid
    settings.appearance.accent = .ocean
    settings.postProcessing.enabled = true
    state.$hexSettings.withLock { $0 = settings }
    var files = FileTranscriptionFeature.State(hexSettings: Shared(value: settings))
    files.isDiarizationInstalled = true
    files.diarizeByDefault = true
    files.installedModels = ["parakeet-ultra-coreml", "qwen3-asr-1.7b-8bit-mlx"]
    let lines = [
      "Good morning everyone, let's start with the release plan for this week.",
      "Sounds good. The build is green and the installer is signed.",
      "Great. Then we only need the changelog and the screenshots.",
      "I can take the screenshots this afternoon.",
      "Perfect, and I'll write the changelog after lunch.",
      "One more thing: the files tab now remembers transcripts after a restart.",
    ]
    var done = FileTranscriptionFeature.Job(
      id: UUID(), url: URL(fileURLWithPath: "/private/tmp/weekly-sync.m4a"), name: "weekly-sync.m4a", duration: 1_874,
      status: .done, diarize: true, mode: .normal, modelID: "parakeet-ultra-coreml", language: "en"
    )
    done.segments = lines.enumerated().map { index, text in
      TranscriptSegment(id: index, start: Double(index) * 6.5, end: Double(index) * 6.5 + 6, text: text, speaker: index % 2)
    }
    done.speakerNames = [0: "Anna"]
    done.ai = .init(styleName: "Meeting notes", styleSymbol: "list.bullet.rectangle", text: "- Build is green, installer signed\n- Screenshots: this afternoon\n- Changelog: after lunch", isRunning: false)
    var running = FileTranscriptionFeature.Job(
      id: UUID(), url: URL(fileURLWithPath: "/private/tmp/interview.mp4"), name: "interview.mp4", duration: 3_120,
      status: .transcribing(0.42), diarize: false, mode: .literal, modelID: "openai_whisper-large-v3-v20240930_turbo"
    )
    running.language = "de"
    let queued = FileTranscriptionFeature.Job(
      id: UUID(), url: URL(fileURLWithPath: "/private/tmp/lecture.wav"), name: "lecture.wav", duration: 5_400,
      diarize: false, mode: .normal, modelID: "parakeet-ultra-coreml"
    )
    files.jobs = [done, running, queued]
    files.selectedJobID = done.id
    files.hasRestored = true
    state.files = files
    try render(standardAppView(makeStore(state)), name: "11b-files-editor", size: NSSize(width: 1_040, height: 820))
    try render(standardAppView(makeStore(state)), name: "11c-files-editor-wide", size: NSSize(width: 1_440, height: 900))
    // The smallest window: the editor's buttons must stay inside it.
    try render(standardAppView(makeStore(state)), name: "11d-files-editor-small", size: NSSize(width: 880, height: 652))
    state.$hexSettings.withLock { $0.appearance.textSize = .xxLarge }
    try render(standardAppView(makeStore(state)), name: "11e-files-editor-small-xxl", size: NSSize(width: 1_000, height: 760))
  }

  func testRenderWP7Surfaces() throws {
    let appearance = AppearanceSettings(accent: .ocean, glass: .solid)
    let hudStack = VStack(spacing: 14) {
      ModeHUDView(payload: .mode(.literal, modelName: "Whisper Large v3 Turbo"))
      ModeHUDView(payload: .mode(.normal, modelName: "Cohere Transcribe 2"))
      ModeHUDView(payload: .mode(.streaming, modelName: "Nemotron 3.5"))
      ModeHUDView(payload: .copied)
    }
    .padding(28)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(FlowBackdrop(variant: 0))
    .flowThemed(appearance)
    try render(hudStack, name: "16-mode-hud", size: NSSize(width: 440, height: 260))

    let quickLearn = QuickLearnPopover(
      transcriptText: "Das Backend nutzt Gwen und WhisprKit auf Apple Silicon mit MLX.",
      defaultLanguage: "de",
      onSave: { _ in },
      onDismiss: {}
    )
    .flowPanel()
    .padding(20)
    .background(FlowBackdrop(variant: 0))
    .flowThemed(appearance)
    try render(quickLearn, name: "17-quick-learn", size: NSSize(width: 360, height: 340))

    var menuState = appState(tab: .dictation)
    var settings = menuState.hexSettings
    settings.appearance = appearance
    menuState.$hexSettings.withLock { $0 = settings }
    let menuStore = makeStore(menuState)
    @Shared(.lastTranscript) var last: LastTranscript? = nil
    $last.withLock { $0 = LastTranscript(text: "Please refactor the ContentView so that the settings sheet uses the new glass buttons.", date: Date().addingTimeInterval(-120), appName: "Xcode") }
    try render(MenuPanelView(store: menuStore) {}, name: "18-menupanel-wp7", size: NSSize(width: 320, height: 400))
  }

  /// Renders clean, populated showcase frames (used for README screenshots and visual checks).
  func testRenderReadmeShowcase() throws {
    let appearance = AppearanceSettings(accent: .ocean, glass: .solid)
    let installedSpeech = [
      "cohere-transcribe-2-8bit-mlx",
      "cohere-transcribe-2-nano-8bit-mlx",
      "parakeet-ultra-coreml",
      "whisper-large-v3-turbo-8bit-mlx",
      "nemotron-3.5-streaming-multilingual-coreml",
    ]
    func configuredState(tab: AppFeature.ActiveTab) -> AppFeature.State {
      var state = appState(tab: tab, mode: .normal)
      var settings = state.hexSettings
      settings.appearance = appearance
      settings.dictationMode = .normal
      settings.selectedModel = "cohere-transcribe-2-8bit-mlx"
      settings.literalModel = "whisper-large-v3-turbo-8bit-mlx"
      settings.streaming.model = "nemotron-3.5-streaming-multilingual-coreml"
      settings.performance.mode = .autoPower
      settings.profiles.switchByApp = true
      settings.postProcessing.enabled = true
      settings.postProcessing.autoModel = "qwen35-4b-4bit"
      settings.postProcessing.boxModel = "qwen35-4b-4bit"
      state.$hexSettings.withLock { $0 = settings }
      state.settings.$hexSettings.withLock { $0 = settings }
      state.settings.modelDownload.$hexSettings.withLock { $0 = settings }
      state.modelStatus = .init(loadedModel: "cohere-transcribe-2-8bit-mlx", footprintMB: 2_620)
      state.settings.modelDownload.availableModels = IdentifiedArray(uniqueElements: LocalASRModelCatalog.bundled.map {
        ModelInfo(name: $0.internalName, isDownloaded: installedSpeech.contains($0.internalName))
      })
      return state
    }

    var overview = configuredState(tab: .dictation)
    var stats = UsageStats()
    let calendar = Calendar.current
    for offset in 0..<7 {
      let day = calendar.date(byAdding: .day, value: -offset, to: Date())!
      for index in 0..<((offset * 3 + 3) % 7 + 1) {
        stats.recordDictation(mode: index % 3 == 0 ? .literal : .normal, words: 28, audioSeconds: 11, date: day)
      }
    }
    stats.recordPolish()
    stats.record(run: LastRunMetric(timestamp: Date(), kind: .asr, modelName: "cohere-transcribe-2-8bit-mlx", audioSeconds: 14, elapsedSeconds: 0.34))
    overview.activity = AppFeature.ActivityStatus(
      stats: stats,
      asr: ModelHostSnapshot(modelID: "cohere-transcribe-2-8bit-mlx", loadedAt: Date().addingTimeInterval(-240), idleUnloadDeadline: Date().addingTimeInterval(360)),
      llm: ModelHostSnapshot(modelID: "qwen35-4b-4bit", loadedAt: Date().addingTimeInterval(-120), idleUnloadDeadline: nil)
    )
    let pageSize = NSSize(width: 1_040, height: 760)
    try withDependencies {
      $0.llm.isInstalled = { ["qwen35-4b-4bit", "qwen35-2b-8bit"].contains($0.id) }
      $0.transcription.isModelDownloaded = { installedSpeech.contains($0) }
    } operation: {
      try render(standardAppView(makeStore(overview)), name: "readme-overview", size: pageSize)
      try render(standardAppView(makeStore(configuredState(tab: .models))), name: "readme-models", size: pageSize)
      try render(standardAppView(makeStore(configuredState(tab: .postProcessing))), name: "readme-ai", size: pageSize)
      try render(standardAppView(makeStore(configuredState(tab: .profiles))), name: "readme-profiles", size: pageSize)
      try render(standardAppView(makeStore(configuredState(tab: .appearance))), name: "readme-appearance", size: pageSize)

      var filesState = configuredState(tab: .files)
      var files = FileTranscriptionFeature.State(hexSettings: Shared(value: filesState.hexSettings))
      files.isDiarizationInstalled = true
      files.diarizeByDefault = true
      files.installedModels = installedSpeech
      let lines = [
        "Good morning everyone, let's walk through the release plan for this week.",
        "Sounds good. The build is green and every automated check passed.",
        "Great. Then we only need the changelog and the updated screenshots.",
        "I can capture the screenshots this afternoon and check light and dark mode.",
        "Perfect, and I'll finish the release notes right after lunch.",
      ]
      var done = FileTranscriptionFeature.Job(
        id: UUID(), url: URL(fileURLWithPath: "/private/tmp/weekly-sync.m4a"), name: "weekly-sync.m4a", duration: 1_874,
        status: .done, diarize: true, mode: .normal, modelID: "cohere-transcribe-2-8bit-mlx", language: "en"
      )
      done.segments = lines.enumerated().map { index, text in
        TranscriptSegment(id: index, start: Double(index) * 6.5, end: Double(index) * 6.5 + 6, text: text, speaker: index % 2)
      }
      done.speakerNames = [0: "Anna", 1: "Daniel"]
      done.ai = .init(styleName: "Meeting minutes", styleSymbol: "list.bullet.rectangle", text: "- Build is green and checks passed\n- Screenshots: this afternoon\n- Release notes: after lunch", isRunning: false)
      let running = FileTranscriptionFeature.Job(
        id: UUID(), url: URL(fileURLWithPath: "/private/tmp/interview.mp4"), name: "interview.mp4", duration: 3_120,
        status: .transcribing(0.42), diarize: false, mode: .literal, modelID: "whisper-large-v3-turbo-8bit-mlx", language: "de"
      )
      files.jobs = [done, running]
      files.selectedJobID = done.id
      files.hasRestored = true
      filesState.files = files
      try render(standardAppView(makeStore(filesState)), name: "readme-files", size: pageSize)

      let menuStore = makeStore(overview)
      @Shared(.lastTranscript) var last: LastTranscript? = nil
      $last.withLock { $0 = LastTranscript(text: "Let's finalize the release notes and double-check both light and dark mode before publishing.", date: Date().addingTimeInterval(-120), appName: "Notes") }
      try render(MenuPanelView(store: menuStore) {}, name: "readme-menubar", size: NSSize(width: 320, height: 344))
    }
  }

  func testRenderFloatingSurfaces() throws {
    let store = makeStore(appState(tab: .dictation))
    @Shared(.lastTranscript) var last: LastTranscript? = nil
    $last.withLock { $0 = LastTranscript(text: "Please refactor the ContentView so that the settings sheet uses the new glass buttons and keeps its state.", date: Date().addingTimeInterval(-120), appName: "Xcode") }
    try render(MenuPanelView(store: store) {}, name: "10-menueleiste", size: NSSize(width: 300, height: 360))
    try render(standardAppView(makeStore(appState(tab: .dictation))), name: "01b-diktat-schmal", size: NSSize(width: 640, height: 900))

    var hudState = appState(tab: .dictation)
    hudState.transcription.isRecording = true
    hudState.transcription.recordingStartTime = Date().addingTimeInterval(-42)
    hudState.transcription.meter = .init(averagePower: 0.18, peakPower: 0.3)
    try render(
      VStack(spacing: 14) {
        TranscriptionIndicatorView(status: .recording, meter: .init(averagePower: 0.18, peakPower: 0.3), mode: .literal, recordingStart: Date().addingTimeInterval(-42))
        TranscriptionIndicatorView(status: .transcribing, meter: .init(averagePower: 0, peakPower: 0), mode: .normal)
        TranscriptionIndicatorView(status: .polishing, meter: .init(averagePower: 0, peakPower: 0), mode: .normal)
        TranscriptionIndicatorView(status: .hidden, meter: .init(averagePower: 0, peakPower: 0), mode: .normal, showsWarning: true)
      }
      .padding(30)
      .background(LinearGradient(colors: [.teal.opacity(0.5), .indigo.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)),
      name: "11-hud",
      size: NSSize(width: 420, height: 270)
    )

    var boxState = hudState
    boxState.dictationBox.isPresented = true
    boxState.dictationBox.mode = .literal
    boxState.dictationBox.targetAppName = "Pages"
    let markdown = "# Besprechung\nDas Update nutzt WhisperKit und Qwen für lokale Transkription.\n- Latenz unter 200 ms.\n- **NativeTongue** läuft komplett offline."
    boxState.dictationBox.text = BoxText(BoxTextConverter.attributed(
      fromMarkdown: markdown,
      baseFont: BoxTextStyle.baseFont(name: "", size: 15),
      corrections: [LexiconCorrection(original: "WhisprKit", replacement: "WhisperKit", rule: .fuzzy)]
    ))
    boxState.dictationBox.revision = 1
    boxState.dictationBox.lastAction = "¶ Neuer Absatz"
    let boxStore = makeStore(boxState)
    try render(
      DictationBoxView(
        store: boxStore.scope(state: \.dictationBox, action: \.dictationBox),
        transcription: boxStore.scope(state: \.transcription, action: \.transcription)
      ),
      name: "12-diktierbox",
      size: NSSize(width: 680, height: 380)
    )

    var aiBox = boxState
    aiBox.dictationBox.hexSettings.postProcessing.enabled = true
    aiBox.dictationBox.aiPhase = .done
    aiBox.dictationBox.isShowingDiff = true
    aiBox.dictationBox.aiOriginalText = "das update nutzt whisperkit und qwen mit unter 200 ms latenz komplett offline"
    aiBox.dictationBox.aiResultText = "Das Update nutzt WhisperKit und Qwen mit unter 200 ms Latenz. Komplett offline."
    aiBox.dictationBox.aiIssues = [PolishGuardIssue(kind: .numberChanged, detail: "200 ms")]
    let aiBoxStore = makeStore(aiBox)
    try render(
      DictationBoxView(
        store: aiBoxStore.scope(state: \.dictationBox, action: \.dictationBox),
        transcription: aiBoxStore.scope(state: \.transcription, action: \.transcription)
      ),
      name: "14-diktierbox-ki-diff",
      size: NSSize(width: 680, height: 520)
    )

    var aiPage = appState(tab: .postProcessing)
    aiPage.settings.hexSettings.postProcessing.enabled = true
    aiPage.settings.hexSettings.postProcessing.autoEnabled = true
    try render(standardAppView(makeStore(aiPage)), name: "07-ki-nachbearbeitung", size: NSSize(width: 1_040, height: 1_500))

    var streamingPage = appState(tab: .streaming, mode: .streaming)
    streamingPage.settings.hexSettings.dictationMode = .streaming
    try render(standardAppView(makeStore(streamingPage)), name: "08-streaming", size: NSSize(width: 1_040, height: 1_450))
    try render(MenuPanelView(store: makeStore(streamingPage)) {}, name: "10b-menueleiste-streaming", size: NSSize(width: 300, height: 360))

    var onboarding = appState(tab: .dictation)
    onboarding.microphonePermission = .granted
    onboarding.accessibilityPermission = .notDetermined
    try render(OnboardingView(store: makeStore(onboarding)), name: "13-onboarding", size: NSSize(width: 620, height: 470))
    try render(OnboardingView(store: makeStore(onboarding), step: 2), name: "13b-onboarding-modell", size: NSSize(width: 620, height: 470))
    try render(ChangelogView(), name: "19-changelog", size: NSSize(width: 700, height: 900))
  }

  /// Pages for text processing (commands, vocabulary with snippets and
  /// learned corrections, recording key behaviour).
  func testRenderStageBPages() throws {
    var vocabulary = appState(tab: .vocabulary, mode: .normal)
    vocabulary.lexicon.snippets = [
      TextSnippet(trigger: "meine Adresse", text: "Alex Example\n123 Example Street\n10115 Berlin"),
      TextSnippet(trigger: "Grußformel", text: "Viele Grüße\n\nAlex"),
      TextSnippet(trigger: "meine E-Mail", text: ""),
    ]
    vocabulary.lexicon.learnedCorrections = [
      LearnedCorrection(original: "WhisprKit", replacement: "WhisperKit", count: 2),
      LearnedCorrection(original: "Vox Drill", replacement: "Voxtral", count: 1, declined: true),
    ]
    try render(standardAppView(makeStore(vocabulary)), name: "b-vocabulary", size: NSSize(width: 1_000, height: 1_700))
    try render(standardAppView(makeStore(appState(tab: .commands, mode: .normal))), name: "b-commands", size: NSSize(width: 1_000, height: 1_500))
    var recording = appState(tab: .recording, mode: .normal)
    recording.settings.hexSettings.hotkeyTapToggle = true
    try render(standardAppView(makeStore(recording)), name: "b-recording", size: NSSize(width: 1_000, height: 1_300))
  }

  /// Overview with Performance, the Activity card (collapsed and expanded) and Acceleration.
  func testRenderOverviewActivity() throws {
    var state = appState(tab: .dictation, mode: .normal)
    state.$hexSettings.withLock { $0.performance.mode = .autoPower }
    var stats = UsageStats()
    let calendar = Calendar.current
    for offset in 0..<7 {
      let day = calendar.date(byAdding: .day, value: -offset, to: Date())!
      for index in 0..<((offset * 3 + 2) % 7) {
        stats.recordDictation(mode: index % 3 == 0 ? .literal : .normal, words: 24, audioSeconds: 9, date: day)
      }
    }
    stats.recordPolish()
    stats.record(run: LastRunMetric(timestamp: Date(), kind: .asr, modelName: "cohere-transcribe-2-8bit-mlx", audioSeconds: 12, elapsedSeconds: 0.3))
    state.activity = AppFeature.ActivityStatus(
      stats: stats,
      asr: ModelHostSnapshot(modelID: "cohere-transcribe-2-8bit-mlx", loadedAt: Date().addingTimeInterval(-420), idleUnloadDeadline: Date().addingTimeInterval(180)),
      llm: ModelHostSnapshot(modelID: "qwen35-4b-4bit", loadedAt: Date().addingTimeInterval(-60), idleUnloadDeadline: nil)
    )
    try render(standardAppView(makeStore(state)), name: "35-overview", size: NSSize(width: 1_040, height: 1_500))
    let expanded = makeStore(state)
    try render(
      DictationHomeView(store: expanded).environment(\.flowTheme, .standard),
      name: "35-overview-live", size: NSSize(width: 760, height: 1_700)
    )
  }

  /// Model pages with Recommended / Installed and the expanded browsers.
  func testRenderModelBrowsers() throws {
    for (tab, name) in [(AppFeature.ActiveTab.models, "35-models"), (.postProcessing, "35-ai-models")] {
      var state = appState(tab: tab, mode: .normal)
      state.$hexSettings.withLock { $0.postProcessing.enabled = true }
      state.settings.$hexSettings.withLock { $0.postProcessing.enabled = true }
      state.settings.modelDownload.availableModels = IdentifiedArray(uniqueElements: LocalASRModelCatalog.bundled.map {
        ModelInfo(name: $0.internalName, isDownloaded: ["cohere-transcribe-2-8bit-mlx", "parakeet-ultra-coreml", "openai_whisper-large-v3-v20240930_turbo"].contains($0.internalName))
      })
      try render(standardAppView(makeStore(state)), name: name, size: NSSize(width: 1_040, height: 2_400))
    }
    let sampleRow: (String, String) -> AnyView = { title, detail in
      AnyView(HStack { Text(title).flowFont(.body, weight: .medium); Spacer(); Text(detail).flowFont(.caption).foregroundStyle(.secondary) }
        .padding(12).flowCard())
    }
    let speech = SpeechModelBrowser(
      models: LocalASRModelCatalog.bundled,
      installed: ["cohere-transcribe-2-8bit-mlx", "parakeet-ultra-coreml"],
      row: { sampleRow($0.displayName, $0.storageSize) },
      initiallyExpanded: true
    )
    try render(ScrollView { speech.padding(24) }.environment(\.flowTheme, .standard), name: "35-speech-browser", size: NSSize(width: 820, height: 1_500))
    let llm = LLMModelBrowser(
      models: LLMModelCatalog.bundled,
      installed: ["qwen35-4b-4bit"],
      row: { sampleRow($0.displayName, $0.downloadSize) },
      initiallyExpanded: true
    )
    try render(ScrollView { llm.padding(24) }.environment(\.flowTheme, .standard), name: "35-llm-browser", size: NSSize(width: 820, height: 1_500))
  }

  /// The three box styles at default and minimum size, plus the settings pages.
  /// The AI comparison in the box, one change kept as original, at the default and the minimum size.
  func testRenderDictationBoxAIChanges() throws {
    var state = appState(tab: .dictation)
    state.dictationBox.$hexSettings.withLock {
      $0.postProcessing.enabled = true
      $0.appearance.glass = .solid
      $0.appearance.accent = .teal
    }
    state.dictationBox.isPresented = true
    state.dictationBox.mode = .literal
    state.dictationBox.targetAppName = "Pages"
    state.dictationBox.lastAction = "1 change keeps the original"
    let original = "Einkauf:\n- Milch\n- Brot\n\ndanach den Patienten anrufen wegen 25 mg"
    let ai = "Einkauf:\n- Milch\n- Vollkornbrot\n\nDanach den Patienten anrufen, wegen 25 mg."
    state.dictationBox.aiOriginalText = original
    state.dictationBox.aiResultText = ai
    state.dictationBox.aiKeptOriginal = [0]
    state.dictationBox.aiPhase = .done
    state.dictationBox.isShowingDiff = true
    let composed = HunkDiff.compose(state.dictationBox.aiPieces, reverted: [0], original: original, ai: ai)
    state.dictationBox.text = BoxText(BoxTextConverter.attributed(fromMarkdown: composed, baseFont: BoxTextStyle.baseFont(name: "", size: 15)))
    state.dictationBox.revision = 1
    let store = makeStore(state)
    let view = DictationBoxView(
      store: store.scope(state: \.dictationBox, action: \.dictationBox),
      transcription: store.scope(state: \.transcription, action: \.transcription)
    )
    let normal = DictationBoxMetrics.defaultSize(.standard)
    let minimum = DictationBoxMetrics.minimumSize(.standard)
    try render(view, name: "box-ai-changes-standard", size: NSSize(width: normal.width, height: normal.height))
    try render(view, name: "box-ai-changes-minimum", size: NSSize(width: minimum.width, height: minimum.height))
  }

  func testRenderDictationBoxStyles() throws {
    func boxStore(_ style: DictationBoxStyle, scale: Double = 1, colors: (String, String)? = nil, ownLook: Bool = false) -> StoreOf<AppFeature> {
      var state = appState(tab: .dictation)
      var settings = HexSettings()
      settings.selectedModel = "openai_whisper-large-v3-v20240930_turbo"
      settings.postProcessing.enabled = true
      settings.appearance.dictationBox.style = style
      settings.appearance.dictationBox.scale = scale
      if ownLook {
        settings.appearance.accent = .coral
        settings.appearance.background = .vivid
        settings.appearance.dictationBox.followsApp = false
      }
      if let colors {
        settings.appearance.dictationBox.minimalBackground = colors.0
        settings.appearance.dictationBox.minimalText = colors.1
      }
      state.dictationBox = DictationBoxFeature.State(hexSettings: Shared(value: settings))
      state.dictationBox.isPresented = true
      state.dictationBox.isVisible = true
      state.dictationBox.mode = .literal
      state.dictationBox.targetAppName = "Pages"
      let markdown = "# Besprechung\nDas Update nutzt WhisperKit und Qwen für lokale Transkription.\n- Latenz unter 200 ms."
      state.dictationBox.text = BoxText(BoxTextConverter.attributed(fromMarkdown: markdown, baseFont: BoxTextStyle.baseFont(name: "", size: 15)))
      state.dictationBox.revision = 1
      state.dictationBox.lastAction = "¶ Neuer Absatz"
      return makeStore(state)
    }
    func box(_ store: StoreOf<AppFeature>) -> some View {
      DictationBoxView(
        store: store.scope(state: \.dictationBox, action: \.dictationBox),
        transcription: store.scope(state: \.transcription, action: \.transcription)
      )
    }
    for style in DictationBoxStyle.allCases {
      let normal = DictationBoxMetrics.defaultSize(style)
      let minimum = DictationBoxMetrics.minimumSize(style)
      try render(box(boxStore(style)), name: "box-\(style.rawValue)-standardgroesse", size: NSSize(width: normal.width, height: normal.height))
      try render(box(boxStore(style)), name: "box-\(style.rawValue)-minimum", size: NSSize(width: minimum.width, height: minimum.height))
    }
    try render(box(boxStore(.standard)), name: "box-standard-schmal-500", size: NSSize(width: 500, height: 300))
    try render(box(boxStore(.compact, scale: 1.3)), name: "box-compact-130prozent", size: NSSize(width: 520 * 1.3, height: 260 * 1.3))
    try render(box(boxStore(.minimal, colors: ("#1E2A38", "#F2E9D8"))), name: "box-minimal-eigene-farben", size: NSSize(width: 460, height: 200))
    try render(box(boxStore(.standard, ownLook: true)), name: "box-standard-eigenes-aussehen", size: NSSize(width: 640, height: 360))
    try render(box(boxStore(.standard)), name: "box-standard-wie-app", size: NSSize(width: 640, height: 360))
    do {
      var state = appState(tab: .dictation)
      var settings = HexSettings()
      settings.selectedModel = "openai_whisper-large-v3-v20240930_turbo"
      settings.postProcessing.enabled = true
      settings.appearance.glass = .solid
      settings.appearance.accent = .ocean
      settings.dictationBoxConfig.buttonLabels = .iconsAndLabels
      state.dictationBox = DictationBoxFeature.State(hexSettings: Shared(value: settings))
      state.dictationBox.isPresented = true
      state.dictationBox.isVisible = true
      state.dictationBox.mode = .literal
      state.dictationBox.targetAppName = "Pages"
      state.dictationBox.originApp = ExternalAppTarget(bundleID: "com.apple.iWork.Pages", name: "Pages", pid: 101)
      let markdown = "# Besprechung\nDas Update nutzt WhisperKit und Qwen für lokale Transkription."
      state.dictationBox.text = BoxText(BoxTextConverter.attributed(fromMarkdown: markdown, baseFont: BoxTextStyle.baseFont(name: "", size: 15)))
      state.dictationBox.revision = 1
      state.dictationBox.lastAction = "Target: Pages"
      try render(box(makeStore(state)), name: "box-standard-mit-labels", size: NSSize(width: 680, height: 360))
    }
    do {
      var state = appState(tab: .dictation)
      var settings = HexSettings()
      settings.selectedModel = "cohere-transcribe-2-8bit-mlx"
      settings.postProcessing.enabled = true
      settings.appearance.glass = .solid
      settings.appearance.accent = .teal
      settings.appearance.dictationBox.style = .tape
      state.dictationBox = DictationBoxFeature.State(hexSettings: Shared(value: settings))
      state.dictationBox.isPresented = true
      state.dictationBox.isVisible = true
      state.dictationBox.mode = .literal
      state.dictationBox.targetAppName = "Pages"
      state.dictationBox.originApp = ExternalAppTarget(bundleID: "com.apple.iWork.Pages", name: "Pages", pid: 101)
      let duration = 42.0
      let peakCount = Int(duration) * TapeTimeline.peaksPerSecond
      state.dictationBox.tape.peaks = (0..<peakCount).map { i in
        let t = Double(i) / Double(TapeTimeline.peaksPerSecond)
        let envelope = 0.25 + 0.55 * abs(sin(t * 0.9)) * (0.4 + 0.6 * abs(cos(t * 2.7)))
        let pause = (Int(t) % 9 == 4) ? 0.05 : 1.0
        let amp = Float(min(0.95, envelope * pause))
        return TapeWaveformPeak(min: -amp, max: amp)
      }
      state.dictationBox.tape.durationSec = duration
      state.dictationBox.tape.playheadSec = 18.4
      state.dictationBox.tape.selectionSec = 14.5..<21.0
      state.dictationBox.tape.words = TapeTimeline.synthesizeWords(
        from: "Patient stellt sich heute zur Verlaufskontrolle vor. Der klinische Befund zeigt eine deutliche Besserung der Beschwerden unter aktueller Medikation. Keine neuen Nebenwirkungen berichtet. Wiedervorstellung in vier Wochen empfohlen.",
        in: 4.0..<34.0
      )
      state.dictationBox.text = BoxText(BoxTextConverter.attributed(
        fromMarkdown: TapeTimeline.renderText(from: state.dictationBox.tape.words),
        baseFont: BoxTextStyle.baseFont(name: "", size: 15)
      ))
      state.dictationBox.revision = 1
      state.dictationBox.lastAction = "Full tape · 00:42"
      try render(box(makeStore(state)), name: "box-tape-aktiv", size: NSSize(width: 720, height: 430))

      // README showcase: the same tape in English with the showcase accent.
      state.dictationBox.$hexSettings.withLock { $0.appearance.accent = .ocean }
      state.dictationBox.mode = .normal
      state.dictationBox.tape.words = TapeTimeline.synthesizeWords(
        from: "Thanks for the update on the release. The installer is signed and every automated check passed. Next we refresh the screenshots and review light and dark mode. Then the notes go out tomorrow morning.",
        in: 4.0..<34.0
      )
      state.dictationBox.text = BoxText(BoxTextConverter.attributed(
        fromMarkdown: TapeTimeline.renderText(from: state.dictationBox.tape.words),
        baseFont: BoxTextStyle.baseFont(name: "", size: 15)
      ))
      state.dictationBox.revision = 2
      try render(box(makeStore(state)), name: "readme-tape", size: NSSize(width: 720, height: 430))

      // Space check: AI changes open, at the default and the minimum size.
      state.dictationBox.$hexSettings.withLock { $0.appearance.accent = .teal }
      state.dictationBox.mode = .literal
      state.dictationBox.aiPhase = .done
      state.dictationBox.isShowingDiff = true
      state.dictationBox.aiOriginalText = "Hallo was ist der Sinn des Lebens"
      state.dictationBox.aiResultText = "Hallo, was ist der Sinn des Lebens?"
      state.dictationBox.lastAction = "AI done — ⇄ shows the changes"
      for style in [DictationBoxStyle.tape, .standard] {
        state.dictationBox.$hexSettings.withLock { $0.appearance.dictationBox.style = style }
        let normal = DictationBoxMetrics.defaultSize(style)
        let minimum = DictationBoxMetrics.minimumSize(style)
        try render(box(makeStore(state)), name: "box-\(style.rawValue)-ki-diff", size: NSSize(width: normal.width, height: normal.height))
        try render(box(makeStore(state)), name: "box-\(style.rawValue)-ki-diff-minimum", size: NSSize(width: minimum.width, height: minimum.height))
      }
    }

    var appearancePage = appState(tab: .appearance)
    appearancePage.settings.hexSettings.appearance.glass = .solid
    appearancePage.settings.hexSettings.appearance.dictationBox.style = .tape
    appearancePage.settings.hexSettings.appearance.dictationBox.followsApp = false
    try render(standardAppView(makeStore(appearancePage)), name: "box-einstellung-darstellung", size: NSSize(width: 1_040, height: 1_300))
    var boxPage = appState(tab: .dictationBox)
    boxPage.settings.hexSettings.appearance.glass = .solid
    boxPage.settings.hexSettings.boxOpenTiming = .immediately
    try render(standardAppView(makeStore(boxPage)), name: "box-einstellung-verhalten", size: NSSize(width: 1_040, height: 1_100))
  }
}
