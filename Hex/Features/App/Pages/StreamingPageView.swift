import ComposableArchitecture
import Dependencies
import HexCore
import SwiftUI

/// Streaming settings: enable switch, model, latency and style up front;
/// pause timers, key behaviour, formatting toggles and typing internals under Advanced.
struct StreamingPageView: View {
  @Bindable var store: StoreOf<SettingsFeature>
  @State private var installProgress: Double?
  @State private var installError: String?
  @State private var installedTick = 0

  private var streaming: StreamingSettings { store.hexSettings.streaming }

  private func binding<Value>(_ keyPath: WritableKeyPath<StreamingSettings, Value>) -> Binding<Value> {
    Binding(
      get: { store.hexSettings.streaming[keyPath: keyPath] },
      set: { value in store.$hexSettings.withLock { $0.streaming[keyPath: keyPath] = value } }
    )
  }

  private var activeModel: LocalASRModelDescriptor? {
    try? LocalASRModelCatalog.descriptor(named: store.hexSettings.model(for: .streaming))
  }

  private var streamingModelOptions: [FlowOption<String>] {
    [FlowOption("", "Recommended (Nemotron 3.5)")]
      + LocalASRModelCatalog.bundled
        .filter { $0.streaming != .none && $0.isSupportedOnThisMac }
        .map { model in
          let name = model.displayName.components(separatedBy: " · ").first ?? model.displayName
          let kind = model.streaming == .native ? "live".uiLocalized : "pauses".uiLocalized
          return FlowOption(model.internalName, "\(name) (\(kind))")
        }
  }

  var body: some View {
    FlowPage(
      "Streaming",
      subtitle: "Words appear while you speak. Pause, edit by hand, and continue talking.",
      symbol: "dot.radiowaves.left.and.right"
    ) {
      coreGroup
      modelGroup

      FlowAdvancedSection("Advanced", subtitle: "Timing, app switching, formatting and typing method") {
        if activeModel?.streaming == .emulated {
          emulatedTimingGroup
        }
        controlGroup
        formattingAdvancedGroup
        insertionGroup
        literalBoxGroup
      }
    }
  }

  // MARK: Core groups

  private var coreGroup: some View {
    FlowGroup("Mode") {
      Toggle(isOn: Binding(
        get: { store.hexSettings.dictationMode == .streaming },
        set: { store.send(.setDictationMode($0 ? .streaming : .normal)) }
      )) {
        FlowLabel("Streaming mode", caption: "Live dictation mode (same as Streaming in the menu bar).")
      }

      FlowSegmented(selection: styleBinding, options: [FlowOption(false, "Normal"), FlowOption(true, "Literal")])
        .flowRow("Punctuation style", caption: streaming.punctuationMode == .literal
          ? "Spoken punctuation commands only; model punctuation removed."
          : "Automatic punctuation and capitalisation while speaking.")
    }
  }

  private var modelGroup: some View {
    VStack(alignment: .leading, spacing: 8) {
      FlowGroup("Model", footer: "Language follows Overview → Language (automatic when supported).") {
        FlowPicker(selection: binding(\.model), options: streamingModelOptions)
          .flowRow("Streaming model", caption: activeModel.map { model in
            model.streaming == .native
              ? "Live: text is typed while you speak."
              : "Pause-based: each block is typed after a short pause."
          })

        if activeModel?.backend == .nemotronStreamingCoreML {
          FlowPicker(
            selection: binding(\.nemotronChunkMs),
            options: [
              FlowOption(560, "0.56 s · fastest"),
              FlowOption(1120, "1.12 s · balanced"),
              FlowOption(2240, "2.24 s · most accurate"),
              FlowOption(4480, "4.48 s"),
            ]
          )
          .flowRow("Latency vs. accuracy")
          nemotronInstallRow
        }

        if activeModel?.backend == .voxtralRealtimeMLX {
          FlowPicker(
            selection: binding(\.voxtralDelayMs),
            options: [
              FlowOption(240, "0.24 s · fastest"),
              FlowOption(480, "0.48 s · balanced"),
              FlowOption(960, "0.96 s · more accurate"),
              FlowOption(2400, "2.4 s · most accurate"),
            ]
          )
          .flowRow("Latency vs. accuracy", caption: "Look-ahead delay before typing each word.")
        }
      }

      if activeModel?.backend == .parakeetCoreAI {
        FlowNote("Parakeet listens ~2 s ahead and types each word as soon as the next starts.", systemImage: "info.circle")
      }
      if let installError {
        FlowNote(installError, systemImage: "exclamationmark.triangle.fill", tone: .warning)
      }
    }
  }

  @ViewBuilder
  private var nemotronInstallRow: some View {
    let _ = installedTick
    let chunk = streaming.nemotronChunkMs
    if NemotronStreamingEngine.isInstalled(chunkMs: chunk) {
      FlowRow("Latency tier") {
        Badge(text: "Installed", systemImage: "checkmark.circle.fill", style: .positive)
      }
    } else if let installProgress {
      FlowRow("Installing latency tier…") {
        ProgressView(value: installProgress).frame(width: FlowMetrics.controlWidth)
      }
    } else {
      FlowRow("Latency tier not installed", caption: "About 611 MB, downloaded once.") {
        Button("Install") { install(chunk) }.buttonStyle(.flowPrimary)
      }
    }
  }

  // MARK: Advanced groups

  private var emulatedTimingGroup: some View {
    FlowGroup("Pause-based chunking") {
      FlowStepperRow(
        title: "Pause to end a block",
        valueText: "\(streaming.emulatedPauseMs) ms",
        value: binding(\.emulatedPauseMs),
        range: 250 ... 2_000,
        step: 50
      )
      FlowStepperRow(
        title: "Longest block without pause",
        valueText: "\(streaming.emulatedMaxBlockSeconds) s",
        value: binding(\.emulatedMaxBlockSeconds),
        range: 4 ... 30
      )
    }
  }

  private var controlGroup: some View {
    FlowGroup("Dictation key & window focus", footer: "Esc stops streaming and discards words not yet typed.") {
      FlowPicker(
        selection: binding(\.hotkeyBehavior),
        options: StreamingHotkeyBehavior.allCases.map { FlowOption($0, $0.displayName) }
      )
      .flowRow("Key behaviour")

      FlowPicker(
        selection: binding(\.autoStopSilenceSeconds),
        options: [
          FlowOption(0, "Never"),
          FlowOption(30, "30 s"),
          FlowOption(60, "60 s"),
          FlowOption(120, "120 s"),
        ]
      )
      .flowRow("Stop after silence")

      FlowPicker(
        selection: binding(\.appSwitchBehavior),
        options: StreamingAppSwitchBehavior.allCases.map { FlowOption($0, $0.displayName) }
      )
      .flowRow("When switching apps")
    }
  }

  private var styleBinding: Binding<Bool> {
    Binding(
      get: { store.hexSettings.streaming.punctuationMode == .literal },
      set: { literal in
        store.$hexSettings.withLock { $0.streaming.punctuationMode = literal ? .literal : .automatic }
      }
    )
  }

  private var formattingAdvancedGroup: some View {
    FlowGroup("Formatting") {
      if streaming.punctuationMode == .literal {
        FlowPicker(
          selection: binding(\.literalScope),
          options: StreamingLiteralScope.allCases.map { FlowOption($0, $0.displayName) }
        )
        .flowRow("Spoken commands")
      } else {
        Toggle(isOn: Binding(
          get: { store.hexSettings.streaming.punctuationMode == .combined },
          set: { value in store.$hexSettings.withLock { $0.streaming.punctuationMode = value ? .combined : .automatic } }
        )) {
          FlowLabel("Also understand spoken punctuation", caption: "Recognises “Komma”, “Klammer auf” … alongside automatic marks.")
        }
        if streaming.punctuationMode == .automatic {
          FlowPicker(
            selection: binding(\.voiceCommands),
            options: [
              FlowOption(StreamingVoiceCommands.off, "Off"),
              FlowOption(.lineBreaksOnly, "Line breaks only"),
            ]
          )
          .flowRow("Line-break commands")
        }
      }
      toggle("Format numbers and units", \.formatNumbers, "Dates, percentages and units as digits.")
      toggle("Code and file names", \.codeFormatting, "File names and backticks for coding workflows.")
      toggle("Vocabulary corrections", \.lexiconCorrection, "Applies misrecognition replacements from Vocabulary.")
      toggle("Adapt spacing and capitals", \.adaptSpacingAndCase, "Fits spaces and case to what you already typed.")
      toggle("Show pending words in pill", \.showsPendingText)
    }
  }

  private var insertionGroup: some View {
    FlowGroup("Typing") {
      FlowPicker(
        selection: binding(\.insertionMethod),
        options: StreamingInsertionMethod.allCases.map { FlowOption($0, $0.displayName) }
      )
      .flowRow("Insert with", caption: "Keyboard input works broadly without touching the clipboard.")
    }
  }

  private var literalBoxGroup: some View {
    FlowGroup("Dictation Box (Literal mode)") {
      toggle("Stream into dictation box in Literal mode", \.literalStreamingInBox,
             "Converts spoken punctuation live while dictating into the box.")
    }
  }

  private func toggle(_ title: String, _ keyPath: WritableKeyPath<StreamingSettings, Bool>, _ caption: String? = nil) -> some View {
    Toggle(isOn: binding(keyPath)) { FlowLabel(title, caption: caption) }
  }

  private func install(_ chunk: Int) {
    installError = nil
    installProgress = 0
    Task {
      do {
        try await NemotronStreamingEngine.install(chunkMs: chunk) { value in
          Task { @MainActor in installProgress = value }
        }
      } catch {
        installError = "Could not install: \(error.localizedDescription)"
      }
      installProgress = nil
      installedTick += 1
    }
  }
}
