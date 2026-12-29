import ComposableArchitecture
import HexCore
import SwiftUI

/// Start page "Overview": quick access to mode, loaded models (speech and text model), profile,
/// language, performance and the box; the activity below. Every control here also has its home
/// on a settings page and changes the same stored value.
struct DictationHomeView: View {
  @Bindable var store: StoreOf<AppFeature>
  @Environment(\.flowTheme) private var theme

  private var settings: HexSettings { store.hexSettings }

  var body: some View {
    FlowPage("Overview", subtitle: "Mode, loaded models, performance and activity", symbol: "mic.fill") {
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
      // Speech model and, when post-processing is on, the text model in one card.
      FlowGroup("Loaded models") {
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
                  if let swapped = swappedModelLine {
                    Text(swapped)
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
        textModelCard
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

  /// The loaded model belongs to another mode (one speech model at a time: switching to a
  /// mode with its own model swapped it).
  private var swappedModelLine: String? {
    guard let loaded = store.modelStatus.loadedModel, loaded != settings.activeModel,
          let descriptor = try? LocalASRModelCatalog.descriptor(named: loaded) else { return nil }
    let name = descriptor.displayName.components(separatedBy: " · ").first ?? descriptor.displayName
    let mode = settings.dictationMode == .literal ? "Normal" : "Literal"
    return String(localized: "\(mode.uiLocalized) model loaded: \(name) — swaps on the next dictation in this mode")
  }

  // MARK: Text model

  /// The source that is in use: app model (with unload), Apple Intelligence or a local server.
  @ViewBuilder
  private var textModelCard: some View {
    let post = settings.postProcessing
    if post.enabled {
      FlowBlock {
        HStack(alignment: .center, spacing: 14) {
          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
              Image(systemName: "sparkles").foregroundStyle(theme.accent)
              Text(textModelTitle(post)).flowFont(.headline).lineLimit(1)
            }
            FlowLayout(spacing: 6) { textModelBadges(post) }
            TimelineView(.periodic(from: .now, by: 30)) { context in
              Text(textModelLine(post, now: context.date))
                .flowFont(.caption)
                .foregroundStyle(.secondary)
            }
          }
          Spacer(minLength: 8)
          VStack(alignment: .trailing, spacing: 6) {
            Button {
              store.send(.setActiveTab(.postProcessing))
            } label: {
              Label("Post-Processing", systemImage: "sparkles")
            }
            .buttonStyle(.flow)
            if post.source == .app, store.activity.llm.modelID != nil {
              Button {
                store.send(.unloadLanguageModel)
              } label: {
                Label("Unload", systemImage: "eject")
              }
              .buttonStyle(.flowQuiet)
              .help("Free memory; it loads again with the next post-processing")
            }
          }
        }
      }
    }
  }

  private func textModelTitle(_ post: PostProcessingSettings) -> String {
    switch post.source {
    case .app:
      let id = store.activity.llm.modelID ?? (post.autoEnabled || !post.boxButtonEnabled ? post.autoModel : post.boxModel)
      guard !id.isEmpty else { return "No text model chosen".uiLocalized }
      return LLMModelCatalog.descriptor(id: id, settings: post)?.displayName ?? id
    case .appleIntelligence:
      return "Apple Intelligence"
    case .server:
      let profile = post.endpoint.active
      return post.endpoint.model.isEmpty ? profile.name : "\(profile.name) · \(post.endpoint.model)"
    }
  }

  @ViewBuilder
  private func textModelBadges(_ post: PostProcessingSettings) -> some View {
    switch post.source {
    case .app:
      if let id = store.activity.llm.modelID ?? Optional(post.autoModel),
         let descriptor = LLMModelCatalog.descriptor(id: id, settings: post), descriptor.accelerator != nil,
         LLMModelCatalog.isAccelerated(descriptor, settings: post) {
        Badge(text: "Accelerated", systemImage: "bolt.fill", style: .accent)
      }
      let loaded = store.activity.llm.modelID != nil
      Badge(text: loaded ? "Loaded" : "Not loaded",
            systemImage: loaded ? "checkmark.circle.fill" : "moon.zzz",
            style: loaded ? .positive : .neutral)
    case .appleIntelligence:
      let available = AppleIntelligence.state().isAvailable
      Badge(text: available ? "Ready" : "Not available",
            systemImage: available ? "checkmark.circle.fill" : "exclamationmark.triangle",
            style: available ? .positive : .neutral)
    case .server:
      Badge(text: "Server", systemImage: "server.rack")
      if let last = LLMServerStatus.last {
        Badge(
          text: last.succeeded
            ? String(localized: "Last request OK · \(last.date.formatted(date: .omitted, time: .shortened))")
            : String(localized: "Last request failed · \(last.date.formatted(date: .omitted, time: .shortened))"),
          systemImage: last.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle",
          style: last.succeeded ? .positive : .neutral
        )
      }
    }
  }

  private func textModelLine(_ post: PostProcessingSettings, now: Date) -> String {
    switch post.source {
    case .app:
      var parts = ["Text model".uiLocalized]
      let id = store.activity.llm.modelID ?? post.autoModel
      if let ram = LLMModelCatalog.descriptor(id: id, settings: post)?.ramEstimateGB {
        parts.append("~\(ram.formatted(.number.precision(.fractionLength(1)))) GB")
      }
      if store.activity.llm.modelID != nil {
        parts.append(Self.unloadText(store.activity.llm.idleUnloadDeadline, now: now) ?? "stays loaded".uiLocalized)
      } else {
        parts.append("Loads when post-processing starts".uiLocalized)
      }
      return parts.joined(separator: " · ")
    case .appleIntelligence:
      return "On this Mac · managed by macOS".uiLocalized
    case .server:
      return Self.serverAddress(post.endpoint.active.address)
    }
  }

  /// "localhost:8000" from the profile address (scheme and path left out).
  static func serverAddress(_ address: String) -> String {
    guard let url = URL(string: address), let host = url.host() else { return address }
    return url.port.map { "\(host):\($0)" } ?? host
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
    } else if store.modelStatus.loadedModel != nil {
      parts.append(settings.idleUnloadMinutes > 0
        ? String(localized: "unloads after \(settings.idleUnloadMinutes) min")
        : "stays loaded".uiLocalized)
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
          : "Mode, vocabulary and style for every dictation.")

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
      case .maxSpeed: return "Fastest dictation and post-processing; more memory and power."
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
