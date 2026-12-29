import ComposableArchitecture
import HexCore
import SwiftUI

/// App → Performance: mode (also on Overview), memory of both models (also on Models and
/// Post-Processing), power limit, this Mac, live values and per-mode overrides under Advanced.
struct PerformancePageView: View {
  @Bindable var store: StoreOf<AppFeature>
  /// Snapshot tests render the Advanced part open.
  var advancedInitiallyExpanded = false
  @State private var editedMode: EffectivePerformance = .balanced
  @State private var powerLimitSupported: Bool?
  @Environment(\.flowTheme) private var theme

  /// Every persisted `PerformanceSettings` field belongs to exactly one group on this page
  /// (checked by a test, so a new setting cannot ship without a control).
  static let settingsBuckets: [(group: String, fields: [String])] = [
    ("Mode", ["mode", "autoOnAdapter", "autoOnBattery", "followSystemLowPower", "stepDownWhenHot"]),
    ("Memory", ["llmUnloadSoonerInLowEnergy"]),
    ("Live system", ["liveSystemStyle"]),
    ("This Mac", ["memoryClassOverride"]),
    ("Power limit", ["powerLimitEnabled", "powerLimitWatts", "powerLimitScope"]),
    ("Text model", ["llmOverride", "llmPrefillStepSize", "llmQuantizedKVCache"]),
    ("Per mode", ["lowEnergyTuning", "balancedTuning", "maxTuning"]),
    // Chosen with the other mode assignments on the Models page.
    ("Models → Active models", ["lowEnergyASRModel"]),
  ]

  private var performance: PerformanceSettings { store.hexSettings.performance }
  private var hardware: HardwareProfile { .current }
  private var resolution: PerformanceResolution {
    performance.resolution(onACPower: store.isOnACPower, environment: store.performanceEnvironment)
  }

  private func binding<Value>(_ keyPath: WritableKeyPath<PerformanceSettings, Value>) -> Binding<Value> {
    Binding(
      get: { store.hexSettings.performance[keyPath: keyPath] },
      set: { value in store.$hexSettings.withLock { $0.performance[keyPath: keyPath] = value } }
    )
  }

  private func tuning<Value>(_ keyPath: WritableKeyPath<ModeTuning, Value>) -> Binding<Value> {
    Binding(
      get: { store.hexSettings.performance.tuning(for: editedMode)[keyPath: keyPath] },
      set: { value in
        store.$hexSettings.withLock { settings in
          var tuning = settings.performance.tuning(for: editedMode)
          tuning[keyPath: keyPath] = value
          settings.performance.setTuning(tuning, for: editedMode)
        }
      }
    )
  }

  var body: some View {
    FlowPage("Performance", subtitle: "Speed, energy and memory for this Mac", symbol: "gauge.with.dots.needle.67percent") {
      LiveSystemPanel(store: store, compact: true)
        .padding(16)
        .flowCard()
      modeGroup
      memoryGroup
      powerLimitGroup
      macGroup
      advancedSection
    }
    .task {
      editedMode = resolution.mode
      let controller = GPUPowerTargetController.shared
      powerLimitSupported = await Task.detached { controller.isSupported }.value
    }
  }

  // MARK: Mode

  private var modeGroup: some View {
    FlowGroup("Mode", footer: "Auto follows the power source; Low Power Mode and heat switch down.") {
      FlowSegmented(
        selection: binding(\.mode),
        options: PerformanceMode.flowOptions
      )
      .flowRow("Mode", caption: modeCaption)

      if performance.mode == .autoPower {
        FlowSegmented(selection: binding(\.autoOnAdapter), options: Self.effectiveOptions)
          .flowRow("On power adapter")
        FlowSegmented(selection: binding(\.autoOnBattery), options: Self.effectiveOptions)
          .flowRow("On battery")
      }

      Toggle(isOn: binding(\.followSystemLowPower)) {
        FlowLabel("Follow macOS Low Power Mode", caption: "Switches to Low Energy while Low Power Mode is on.")
      }
      if performance.followSystemLowPower, store.performanceEnvironment.systemLowPower {
        FlowRow(
          store.performanceEnvironment.ignoresSystemLowPower ? "Low Power Mode ignored for now" : "macOS Low Power Mode is on",
          caption: "Until Low Power Mode ends or NativeTongue quits."
        ) {
          Button(store.performanceEnvironment.ignoresSystemLowPower ? "Follow again" : "Ignore this time") {
            store.send(.ignoreSystemLowPower(!store.performanceEnvironment.ignoresSystemLowPower))
          }
          .buttonStyle(.flowCompact)
        }
      }
      Toggle(isOn: binding(\.stepDownWhenHot)) {
        FlowLabel("Step down when the Mac is hot", caption: "One mode lower when hot, Low Energy when critical.")
      }
      // Without the power limit the engines save little on the GPU; the model and macOS do most.
      if resolution.mode == .lowEnergy, performance.lowEnergyASRModel == nil {
        FlowNote(
          "Biggest saving: a Neural Engine model for Low Energy (Models → Active models) or Low Power Mode.",
          systemImage: "leaf"
        )
      }
    }
  }

  private static let effectiveOptions = EffectivePerformance.flowOptions

  // MARK: Memory

  /// Both models in one place; the same rows appear on Models (speech) and Post-Processing
  /// (text model). Text model rows only when post-processing runs on a model inside the app.
  private var memoryGroup: some View {
    let post = store.hexSettings.postProcessing
    return FlowGroup("Memory", footer: "One speech model at a time; a mode with another model swaps it.") {
      SpeechUnloadRow(minutes: Binding(
        get: { store.hexSettings.idleUnloadMinutes },
        set: { store.send(.settings(.setIdleUnloadMinutes($0))) }
      ))
      if post.usesAppTextModel {
        TextUnloadRow(post: Binding(
          get: { store.hexSettings.postProcessing },
          set: { value in store.$hexSettings.withLock { $0.postProcessing = value } }
        ))
        Toggle(isOn: binding(\.llmUnloadSoonerInLowEnergy)) {
          FlowLabel("Unload the text model sooner in Low Energy", caption: "At most 2 minutes after the last task while Low Energy is in effect.")
        }
      }
      PrepareSpeechRow(isOn: Binding(
        get: { store.hexSettings.prewarmOnModeSwitch },
        set: { value in store.$hexSettings.withLock { $0.prewarmOnModeSwitch = value } }
      ))
      if post.usesAppTextModel {
        PrepareTextRow(isOn: Binding(
          get: { store.hexSettings.postProcessing.preloadOnHotkey },
          set: { value in store.$hexSettings.withLock { $0.postProcessing.preloadOnHotkey = value } }
        ))
      }
      // A server or Apple Intelligence keeps its own text model, so only the speech model is ours.
      FlowRow("Free memory now", caption: store.hexSettings.postProcessing.usesAppTextModel
        ? "Unloads both models; they load again with the next dictation."
        : "Unloads the speech model; it loads again with the next dictation.") {
        Button(store.hexSettings.postProcessing.usesAppTextModel ? "Unload all" : "Unload") { store.send(.unloadAllModels) }
          .buttonStyle(.flowCompact)
      }
    }
  }

  private var modeCaption: String {
    let mode = resolution.mode.displayName.uiLocalized
    switch resolution.reason {
    case .manual: return String(localized: "In effect: \(mode).")
    case .powerAdapter: return String(localized: "On power adapter — \(mode).")
    case .battery: return String(localized: "On battery — \(mode).")
    case .systemLowPower: return String(localized: "macOS Low Power Mode — \(mode).")
    case .heat: return String(localized: "Mac is hot — \(mode) until it cools down.")
    }
  }

  // MARK: This Mac

  private var macGroup: some View {
    let memoryClass = store.performanceEnvironment.memoryClassGB(override: performance.memoryClassOverride)
    let recommendation = HardwareRecommendation.forMemoryClass(memoryClass)
    return FlowGroup("This Mac", footer: "The memory class sets workers, caches and which models stay loaded.") {
      FlowRow("Detected", caption: macCaption) {
        Text(hardware.chipName).flowFont(.callout, weight: .semibold).foregroundStyle(.secondary)
      }
      FlowPicker(
        selection: binding(\.memoryClassOverride),
        options: [FlowOption<Int?>(nil, "Auto (\(hardware.memoryClassGB) GB)")]
          + PerformanceSettings.memoryClasses.map { FlowOption(Optional($0), $0 == 64 ? "64 GB+" : "\($0) GB") }
      )
      .flowRow("Memory class")
      FlowRow("Recommended", caption: recommendationCaption(recommendation)) {
        Button("Apply recommendations") {
          store.$hexSettings.withLock { settings in
            settings.performance.lowEnergyTuning = ModeTuning()
            settings.performance.balancedTuning = ModeTuning()
            settings.performance.maxTuning = ModeTuning()
          }
        }
        .buttonStyle(.flowCompact)
        .help("Sets every per-mode value back to Auto.")
      }
    }
  }

  private var macCaption: String {
    // The chip name already stands on the right; the caption lists the rest.
    var parts = Array(hardware.summary.components(separatedBy: " · ").dropFirst())
    if let workingSet = hardware.recommendedWorkingSetGB {
      parts.append(String(format: "GPU memory budget %.0f GB".uiLocalized, workingSet))
    }
    if hardware.hasGPUMatrixAccelerators { parts.append("GPU neural accelerators".uiLocalized) }
    return parts.joined(separator: " · ")
  }

  private func recommendationCaption(_ recommendation: HardwareRecommendation) -> String {
    let speech = recommendation.speechModels.first.flatMap { try? LocalASRModelCatalog.descriptor(named: $0) }?.displayName ?? ""
    let language = LLMModelCatalog.descriptor(id: recommendation.languageModel, settings: store.hexSettings.postProcessing)?.displayName ?? ""
    var text = String(localized: "\(speech) with \(language).")
    if recommendation.largeModelsFit { text += " The large 26B models fit.".uiLocalized }
    // Worker counts follow the mode and this Mac.
    var auto = performance
    auto.lowEnergyTuning = ModeTuning()
    auto.balancedTuning = ModeTuning()
    auto.maxTuning = ModeTuning()
    let workers = [EffectivePerformance.balanced, .maxSpeed].map { mode -> Int in
      auto.mode = mode == .maxSpeed ? .maxSpeed : .balanced
      return auto.resolvedASRWorkers(onACPower: true, environment: store.performanceEnvironment)
    }
    text += String(localized: " Speech workers: \(workers[0]) in Balanced, \(workers[1]) in Max.")
    return text
  }

  // MARK: Power limit

  @ViewBuilder
  private var powerLimitGroup: some View {
    if powerLimitSupported == false {
      FlowGroup("Power limit") {
        FlowNote("No GPU power limit on this Mac. Low Energy still saves with one worker and smaller caches.", systemImage: "info.circle")
      }
    } else if powerLimitSupported == true {
      FlowGroup("Power limit", footer: "Experimental. Limits GPU power only while NativeTongue works, for the whole Mac.") {
        Toggle(isOn: binding(\.powerLimitEnabled)) {
          FlowLabel("Limit GPU power", caption: powerLimitStatus)
        }
        if performance.powerLimitEnabled {
          FlowStepperRow(
            title: "Limit",
            valueText: "\(performance.powerLimitWatts) W",
            value: binding(\.powerLimitWatts),
            range: PerformanceSettings.powerLimitRange
          )
          FlowSegmented(
            selection: binding(\.powerLimitScope),
            options: [FlowOption(PowerLimitScope.lowEnergyOnly, "Low Energy"), FlowOption(.always, "Always")]
          )
          .flowRow("Applies in")
        }
      }
    }
  }

  private var powerLimitStatus: String {
    switch GPUPowerTargetController.shared.status {
    case let .active(milliwatts): "Active now: \(milliwatts / 1000) W."
    case .notHolding: "macOS keeps overriding the limit; off until restart."
    case .unsupported: "Not available on this Mac."
    case .idle: "Saves energy on longer jobs; costs some speed."
    }
  }

  // MARK: Advanced

  private var advancedSection: some View {
    FlowAdvancedSection("Advanced", subtitle: store.hexSettings.postProcessing.usesAppTextModel || store.hexSettings.postProcessing.showsServerBatching
      ? "Per-mode speech settings and text model fine-tuning" : "Per-mode speech settings", initiallyExpanded: advancedInitiallyExpanded) {
      FlowGroup("Per mode", footer: "Auto follows the mode and this Mac.") {
        FlowSegmented(selection: $editedMode, options: Self.effectiveOptions)
          .flowRow("Edit")
        FlowSegmented(selection: tuning(\.fastDecode), options: Self.triState)
          .flowRow("Fast decode (MLX)", caption: "Prepares the next word while the current one is read.")
        FlowSegmented(selection: tuning(\.overlapFiles), options: Self.triState)
          .flowRow("Overlap file steps", caption: "Speaker separation runs next to the transcription.")
        FlowPicker(selection: tuning(\.mlxCacheMB), options: Self.optionalInts(ModeTuning.mlxCacheOptions, unit: " MB"))
          .flowRow("MLX cache", caption: "GPU buffer kept between steps; larger is not always faster.")
        FlowRow("Reset this mode") {
          Button("Back to Auto") {
            store.$hexSettings.withLock { $0.performance.setTuning(ModeTuning(), for: editedMode) }
          }
          .buttonStyle(.flowCompact)
          .disabled(performance.tuning(for: editedMode).isAutomatic)
        }
      }

      // Prefill, KV cache and the text model's speed apply to models that run in the app; a
      // server only gets the Batching mirror; Apple Intelligence has none of these.
      let post = store.hexSettings.postProcessing
      if post.usesAppTextModel || post.showsServerBatching {
        FlowGroup("Text model", footer: "For all modes.") {
          if post.usesAppTextModel {
            FlowSegmented(
              selection: binding(\.llmOverride),
              options: LLMPerformanceOverride.allCases.map { FlowOption($0, $0.displayName) }
            )
            .flowRow("Performance", caption: "Follow the mode or choose separately.")
            FlowPicker(
              selection: binding(\.llmPrefillStepSize),
              options: PerformanceSettings.prefillStepSizes.map { FlowOption($0, $0 == 0 ? "Auto" : "\($0)") }
            )
            .flowRow("Prefill step size", caption: "Tokens per step; Auto (512) was fastest for dictation.")
            FlowSegmented(
              selection: binding(\.llmQuantizedKVCache),
              options: [FlowOption(TriStatePreference.automatic, "Auto"), FlowOption(.enabled, "8-bit"), FlowOption(.disabled, "FP16")]
            )
            .flowRow("KV cache precision", caption: "Auto keeps full precision. 8-bit only saves memory on very long texts.")
          }
          if post.showsServerBatching {
            // Home of this switch is the server profile; it shows here while a server is the source.
            Toggle(isOn: Binding(
              get: { store.hexSettings.postProcessing.endpoint.active.batching },
              set: { value in store.$hexSettings.withLock { $0.postProcessing.endpoint.active.batching = value } }
            )) {
              FlowLabel("Batching", caption: "Sends up to four sections of a long text to the server at once.")
            }
          }
        }
      }
    }
  }

  private static let triState: [FlowOption<Bool?>] = [FlowOption(nil, "Auto"), FlowOption(Optional(true), "On"), FlowOption(Optional(false), "Off")]

  private static func optionalInts(_ values: [Int], unit: String) -> [FlowOption<Int?>] {
    [FlowOption(nil, "Auto")] + values.map { FlowOption(Optional($0), "\($0)\(unit)") }
  }
}
