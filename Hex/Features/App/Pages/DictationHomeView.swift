import ComposableArchitecture
import HexCore
import SwiftUI

/// Start page "Overview": mode, model, profile, language, performance, shortcut and activity.
struct DictationHomeView: View {
  @Bindable var store: StoreOf<AppFeature>
  @Environment(\.flowTheme) private var theme

  private var settings: HexSettings { store.hexSettings }

  var body: some View {
    FlowPage("Overview", subtitle: "Mode, model, performance and activity", symbol: "mic.fill") {
      ModeSwitch(mode: settings.dictationMode) { mode in
        store.send(.settings(.setDictationMode(mode)))
      }
      modelGroup
      profileGroup
      shortcutGroup
      OverviewActivityCard(store: store)
    }
    .task {
      store.send(.refreshModelStatus)
      // Loaded models and pending unloads, while the page is shown.
      while !Task.isCancelled {
        store.send(.refreshActivity)
        try? await Task.sleep(for: .seconds(30))
      }
    }
  }

  // MARK: Model

  private var activeDescriptor: LocalASRModelDescriptor? {
    try? LocalASRModelCatalog.descriptor(named: settings.activeModel)
  }

  private var modelGroup: some View {
    VStack(alignment: .leading, spacing: 8) {
      FlowGroup("Model", grouped: false) {
        FlowBlock {
          HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
              Text(activeDescriptor?.displayName ?? (settings.activeModel.isEmpty ? "No model selected".uiLocalized : settings.activeModel))
                .flowFont(.title3, weight: .semibold)
              FlowLayout(spacing: 6) {
                if let descriptor = activeDescriptor {
                  ForEach(descriptor.bestFor, id: \.self) { mode in
                    Badge(text: String(localized: "Best for \(mode.uiLocalized)"), systemImage: "star.fill", style: .accent)
                  }
                  if settings.isBiasingEnabled(for: descriptor.internalName), descriptor.capabilities.contextPrompt || !descriptor.capabilities.biasing.isEmpty {
                    Badge(text: "Vocabulary biasing", systemImage: "text.book.closed", style: .accent)
                  }
                }
                if settings.dictationMode == .literal, !settings.literalModel.isEmpty {
                  Badge(text: "Separate Literal model", systemImage: "paragraphsign")
                }
                Badge(text: store.modelStatus.loadedModel != nil ? "Loaded" : "Not loaded",
                      systemImage: store.modelStatus.loadedModel != nil ? "checkmark.circle.fill" : "moon.zzz",
                      style: store.modelStatus.loadedModel != nil ? .positive : .neutral)
              }
              // Counts down while an unload is pending; refreshed every 30 s while the page is shown.
              TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 2) {
                  Text(statusLine(now: context.date))
                  if let aiLine = aiModelLine(now: context.date) {
                    Label(aiLine, systemImage: "sparkles").labelStyle(.titleAndIcon)
                  }
                }
                .flowFont(.caption)
                .foregroundStyle(.secondary)
              }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
              Button {
                store.send(.setActiveTab(.models))
              } label: {
                Label("Models", systemImage: "square.grid.2x2")
              }
              .buttonStyle(.flow)
              if store.modelStatus.loadedModel != nil {
                Button {
                  store.send(.unloadModel)
                } label: {
                  Label("Unload", systemImage: "eject")
                }
                .buttonStyle(.flowQuiet)
                .help("Free memory; it reloads on the next dictation")
              }
            }
          }
        }
      }
      if !store.modelBootstrapState.isModelReady {
        FlowNote("No model installed yet – install one under Models.", systemImage: "exclamationmark.triangle.fill", tone: .warning)
      }
    }
  }

  /// "unloads in 7 min" for a pending unload, rounded up to whole minutes.
  private static func unloadText(_ deadline: Date?, now: Date) -> String? {
    guard let deadline, deadline > now else { return nil }
    let minutes = max(1, Int((deadline.timeIntervalSince(now) / 60).rounded(.up)))
    return String(localized: "unloads in \(minutes) min")
  }

  /// The loaded AI model with its pending unload, when one is loaded.
  private func aiModelLine(now: Date) -> String? {
    guard let id = store.activity.llm.modelID else { return nil }
    let name = LLMModelCatalog.descriptor(id: id, settings: settings.postProcessing)?.displayName ?? id
    var parts = [String(localized: "AI model: \(name)")]
    if let unload = Self.unloadText(store.activity.llm.idleUnloadDeadline, now: now) { parts.append(unload) }
    return parts.joined(separator: " · ")
  }

  private func statusLine(now: Date) -> String {
    var parts: [String] = []
    if let loaded = store.modelStatus.loadedModel {
      let name = (try? LocalASRModelCatalog.descriptor(named: loaded))?.displayName ?? loaded
      parts.append(String(localized: "Loaded: \(name)"))
    } else {
      parts.append("Loads when you press the dictation key".uiLocalized)
    }
    if let megabytes = store.modelStatus.footprintMB {
      parts.append(String(localized: "App memory \(ByteCountFormatter.string(fromByteCount: Int64(megabytes) * 1_048_576, countStyle: .memory))"))
    }
    if let unload = Self.unloadText(store.activity.asr.idleUnloadDeadline, now: now) {
      parts.append(unload)
    } else if store.modelStatus.loadedModel != nil, settings.idleUnloadMinutes > 0 {
      parts.append(String(localized: "unloads after \(settings.idleUnloadMinutes) min"))
    }
    return parts.joined(separator: " · ")
  }

  // MARK: Profile & language

  private var profileGroup: some View {
    VStack(alignment: .leading, spacing: 8) {
      FlowGroup("Profile, language and performance") {
        FlowPicker(
          selection: Binding(
            get: { settings.profiles.manualProfileID },
            set: { store.send(.selectManualProfile($0)) }
          ),
          options: settings.profiles.profiles.map { FlowOption($0.id, $0.name, systemImage: $0.symbol) }
        )
        .flowRow("Profile", caption: settings.profiles.switchByApp
          ? "For apps without their own profile."
          : "Mode, vocabulary and AI style for every dictation.")

        FlowPicker(
          selection: Binding(
            get: { settings.outputLanguage ?? "auto" },
            set: { value in store.$hexSettings.withLock { $0.outputLanguage = value == "auto" ? nil : value } }
          ),
          options: [
            FlowOption("auto", "Automatic"),
            FlowOption("de", "German"),
            FlowOption("en", "English"),
          ]
        )
        .flowRow("Language")

        FlowSegmented(
          selection: Binding(
            get: { settings.performance.mode },
            set: { value in store.$hexSettings.withLock { $0.performance.mode = value } }
          ),
          options: PerformanceMode.flowOptions
        )
        .flowRow("Performance", caption: performanceCaption)
      }
      if settings.outputLanguage == nil, let descriptor = activeDescriptor, !descriptor.capabilities.supportsAutoLanguage {
        FlowNote(String(localized: "\(descriptor.displayName) cannot detect the language; German is used."), systemImage: "exclamationmark.triangle.fill", tone: .warning)
      }
    }
  }

  private var performanceCaption: String {
    let resolution = settings.performance.resolution(onACPower: store.isOnACPower, environment: store.performanceEnvironment)
    let mode = resolution.mode.displayName.uiLocalized
    switch resolution.reason {
    case .systemLowPower: return String(localized: "macOS Low Power Mode — \(mode).")
    case .heat: return String(localized: "Mac is hot — \(mode) until it cools down.")
    case .powerAdapter: return String(localized: "On power adapter — \(mode).")
    case .battery: return String(localized: "On battery — \(mode).")
    case .manual:
      switch resolution.mode {
      case .lowEnergy: return "Lowest energy use; power limit and efficient cores."
      case .balanced: return "Fast at the best performance per watt."
      case .maxSpeed: return "Fastest dictation and AI; more memory and power."
      }
    }
  }

  // MARK: Shortcut

  private var shortcutGroup: some View {
    FlowGroup("Shortcut", footer: "Esc cancels the current dictation.") {
      FlowRow(hotkeyHint) {
        Text(Self.describe(settings.hotkey))
          .flowFont(.headline, weight: .semibold)
          .padding(.horizontal, 12)
          .padding(.vertical, 4)
          .foregroundStyle(theme.accent)
          .background(theme.accent.opacity(0.14), in: Capsule())
      }
      if settings.dictationMode != .streaming {
        Toggle(isOn: Binding(
          get: { settings.dictationBoxEnabled(for: settings.dictationMode) },
          set: { value in
            store.$hexSettings.withLock { settings in
              if settings.dictationMode == .literal { settings.dictationBoxEnabledLiteral = value } else { settings.dictationBoxEnabledNormal = value }
            }
          }
        )) {
          FlowLabel(settings.dictationMode == .literal ? "Dictation box in Literal mode" : "Dictation box in Normal mode",
                    caption: "Collect and correct the dictation, then insert.")
        }
      }
    }
  }

  private var hotkeyHint: String {
    if settings.dictationMode == .streaming {
      return settings.streaming.hotkeyBehavior == .toggle
        ? "Press once to start streaming, press again to stop"
        : "Hold to stream; release to stop"
    }
    return settings.useDoubleTapOnly
      ? "Double-tap starts and stops recording"
      : "Hold to dictate · double-tap to lock recording"
  }

  static func describe(_ hotkey: HotKey) -> String {
    let modifiers = hotkey.modifiers.sorted.map(\.stringValue).joined()
    let key = hotkey.key?.toString ?? ""
    let text = modifiers + key
    return text.isEmpty ? "Not set" : text
  }
}
