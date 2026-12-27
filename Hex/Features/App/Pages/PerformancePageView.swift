import ComposableArchitecture
import HexCore
import SwiftUI

/// App → Performance: mode (same switch as on Overview), this Mac, power limit, live values and
/// per-mode overrides under Advanced. Every control writes `HexSettings.performance`.
struct PerformancePageView: View {
  @Bindable var store: StoreOf<AppFeature>
  /// Snapshot tests render the Advanced part open.
  var advancedInitiallyExpanded = false
  @State private var editedMode: EffectivePerformance = .balanced
  @State private var powerLimitSupported: Bool?
  @State private var lowEnergyModelInstalled: Bool?
  @Environment(\.flowTheme) private var theme

  /// Every persisted `PerformanceSettings` field belongs to exactly one group on this page
  /// (checked by a test, so a new setting cannot ship without a control).
  static let settingsBuckets: [(group: String, fields: [String])] = [
    ("Mode", ["mode", "autoOnAdapter", "autoOnBattery", "followSystemLowPower", "stepDownWhenHot", "lowEnergyASRModel"]),
    ("Live system", ["liveSystemStyle"]),
    ("This Mac", ["memoryClassOverride"]),
    ("Power limit", ["powerLimitEnabled", "powerLimitWatts", "powerLimitScope"]),
    ("All modes", ["llmOverride", "llmPromptKVCache", "llmFastDecode", "llmPrefillStepSize", "llmQuantizedKVCache",
                   "asrParallelWorkers", "whisperGPUMel", "cohereFastDecode"]),
    ("Per mode", ["lowEnergyTuning", "balancedTuning", "maxTuning"]),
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
      macGroup
      powerLimitGroup
      advancedSection
    }
    .task(id: performance.lowEnergyASRModel) {
      await LowEnergySpeechModel.refresh(performance.lowEnergyASRModel)
      lowEnergyModelInstalled = performance.lowEnergyASRModel.flatMap(LowEnergySpeechModel.isInstalled)
    }
    .task {
      editedMode = resolution.mode
      let controller = GPUPowerTargetController.shared
      powerLimitSupported = await Task.detached { controller.isSupported }.value
    }
  }

  // MARK: Mode

  private var modeGroup: some View {
    FlowGroup("Mode", footer: "The same switch as on Overview. Auto follows the power source; macOS Low Power Mode and heat switch to a lower mode while they last.") {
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
          caption: "Applies until Low Power Mode turns off or NativeTongue quits."
        ) {
          Button(store.performanceEnvironment.ignoresSystemLowPower ? "Follow again" : "Ignore this time") {
            store.send(.ignoreSystemLowPower(!store.performanceEnvironment.ignoresSystemLowPower))
          }
          .buttonStyle(.flowCompact)
        }
      }
      Toggle(isOn: binding(\.stepDownWhenHot)) {
        FlowLabel("Step down when the Mac is hot", caption: "One mode lower when macOS reports heat, Low Energy when it is critical.")
      }

      FlowPicker(
        selection: binding(\.lowEnergyASRModel),
        options: [FlowOption<String?>(nil, "Same as usual")]
          + Self.neuralEngineModels.map { FlowOption(Optional($0.internalName), $0.displayName) }
      )
      .flowRow("Speech model in Low Energy", caption: lowEnergyModelInstalled == false
        ? "Not installed yet — install it under Models; until then the usual model is used."
        : "Neural Engine models need far less energy than GPU models. Used only when installed.")
      // Without the power limit the engines save little on the GPU; the model and macOS do most.
      if resolution.mode == .lowEnergy, performance.lowEnergyASRModel == nil {
        FlowNote(
          "For the biggest saving, choose a Neural Engine model here or turn on Low Power Mode in System Settings → Battery.",
          systemImage: "leaf"
        )
      }
    }
  }

  private static let effectiveOptions = EffectivePerformance.flowOptions

  /// Installed or installable models that run on the Neural Engine (offered for Low Energy).
  private static var neuralEngineModels: [LocalASRModelDescriptor] {
    LocalASRModelCatalog.bundled.filter {
      [.parakeetFluidAudioCoreML, .parakeetCoreAI, .appleSpeechAnalyzer].contains($0.backend) && !$0.streamingOnly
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
    return FlowGroup("This Mac", footer: "The memory class scales workers, caches and which models stay loaded. Larger models need more memory while loaded.") {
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
            settings.performance.asrParallelWorkers = .automatic
          }
        }
        .buttonStyle(.flowCompact)
        .help("Sets every per-mode value back to Auto, which follows this Mac.")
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
    var text = String(localized: "\(speech) with \(language)")
    text += (recommendation.keepBothLoadedInMax ? "; both stay loaded in Max." : "; the AI model unloads after use.").uiLocalized
    if recommendation.largeModelsFit { text += " The large 26B models fit.".uiLocalized }
    // Auto worker counts for this Mac; Advanced can set more on faster chips.
    var auto = performance
    auto.asrParallelWorkers = .automatic
    auto.lowEnergyTuning = ModeTuning()
    auto.balancedTuning = ModeTuning()
    auto.maxTuning = ModeTuning()
    let workers = [EffectivePerformance.balanced, .maxSpeed].map { mode -> Int in
      auto.mode = mode == .maxSpeed ? .maxSpeed : .balanced
      return auto.resolvedASRWorkers(onACPower: true, environment: store.performanceEnvironment)
    }
    text += String(localized: " Speech workers: \(workers[0]) in Balanced, \(workers[1]) in Max (more can be set in Advanced).")
    return text
  }

  // MARK: Power limit

  @ViewBuilder
  private var powerLimitGroup: some View {
    if powerLimitSupported == false {
      FlowGroup("Power limit") {
        FlowNote("This Mac does not offer a GPU power limit. Low Energy still uses one worker, efficient cores and smaller caches.", systemImage: "info.circle")
      }
    } else if powerLimitSupported == true {
      FlowGroup("Power limit", footer: "Experimental. Limits GPU power only while NativeTongue transcribes or writes, then removes the limit. It applies to the whole Mac for those seconds. macOS may override it; then the status says so.") {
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
    case .notHolding: "macOS keeps overriding the limit; it is off until NativeTongue restarts."
    case .unsupported: "Not available on this Mac."
    case .idle: "Saves energy on longer jobs; costs some speed."
    }
  }

  // MARK: Advanced

  private var advancedSection: some View {
    FlowAdvancedSection("Advanced", subtitle: "Per-mode workers, caches, memory and acceleration", initiallyExpanded: advancedInitiallyExpanded) {
      FlowGroup("Per mode", footer: "Auto follows the mode and this Mac. Values apply only to the mode chosen here.") {
        FlowSegmented(selection: $editedMode, options: Self.effectiveOptions)
          .flowRow("Edit")
        FlowPicker(selection: tuning(\.asrWorkers), options: Self.optionalInts(ModeTuning.workerOptions, unit: ""))
          .flowRow("Speech workers", caption: "For long recordings and files.")
        FlowSegmented(selection: tuning(\.fastDecode), options: Self.triState)
          .flowRow("Fast decode (MLX)", caption: "Prepares the next word while the current one is read.")
        FlowSegmented(selection: tuning(\.promptLookup), options: Self.triState)
          .flowRow("Fast editing decode", caption: "Predicts unchanged words for AI clean-up; faster and lower energy.")
        FlowSegmented(selection: tuning(\.overlapFiles), options: Self.triState)
          .flowRow("Overlap file steps", caption: "Speaker separation runs next to the transcription.")
        FlowPicker(selection: tuning(\.mlxCacheMB), options: Self.optionalInts(ModeTuning.mlxCacheOptions, unit: " MB"))
          .flowRow("MLX cache", caption: "GPU buffer memory kept between steps. Larger is not always faster.")
        FlowPicker(selection: tuning(\.gpuTargetWatts), options: [FlowOption<Int?>(nil, "Auto"), FlowOption(Optional(0), "Off")]
          + [10, 15, 20, 25, 30].map { FlowOption(Optional($0), "\($0) W") })
          .flowRow("GPU power target")
        FlowPicker(selection: tuning(\.llmUnloadMinutes), options: [FlowOption<Int?>(nil, "Auto"), FlowOption(Optional(0), "Never")]
          + [1, 2, 5, 15].map { FlowOption(Optional($0), "After \($0) min") })
          .flowRow("Unload AI model", caption: "Auto: after 2 minutes in Low Energy, otherwise the AI memory setting.")
        FlowRow("Reset this mode") {
          Button("Back to Auto") {
            store.$hexSettings.withLock { $0.performance.setTuning(ModeTuning(), for: editedMode) }
          }
          .buttonStyle(.flowCompact)
          .disabled(performance.tuning(for: editedMode).isAutomatic)
        }
      }

      FlowGroup("All modes") {
        FlowSegmented(
          selection: binding(\.llmOverride),
          options: LLMPerformanceOverride.allCases.map { FlowOption($0, $0.displayName) }
        )
        .flowRow("AI performance", caption: "Follow the mode or choose separately.")
        Toggle(isOn: binding(\.llmPromptKVCache)) {
          FlowLabel("Reuse system-prompt cache", caption: "Keeps the style instructions prepared between dictations for a faster first word.")
        }
        Toggle(isOn: binding(\.llmFastDecode)) {
          FlowLabel("Fast editing decode", caption: "Predicts unchanged words from your dictation; no extra memory.")
        }
        FlowPicker(
          selection: binding(\.llmPrefillStepSize),
          options: PerformanceSettings.prefillStepSizes.map { FlowOption($0, $0 == 0 ? "Auto" : "\($0)") }
        )
        .flowRow("Prefill step size", caption: "Tokens read per step. Auto (512) was fastest for dictations.")
        FlowSegmented(
          selection: binding(\.llmQuantizedKVCache),
          options: [FlowOption(TriStatePreference.automatic, "Auto"), FlowOption(.enabled, "8-bit"), FlowOption(.disabled, "FP16")]
        )
        .flowRow("KV cache precision", caption: "Auto keeps full precision. 8-bit is slower and only saves memory on very long texts.")
        FlowPicker(
          selection: binding(\.asrParallelWorkers),
          options: WorkerCountPreference.allCases.map { FlowOption($0, $0 == .automatic ? "Per mode" : $0.displayName) }
        )
        .flowRow("Parallel workers", caption: "One value for every mode; Per mode uses the values above.")
        FlowSegmented(
          selection: binding(\.whisperGPUMel),
          options: [FlowOption(TriStatePreference.automatic, "Auto"), FlowOption(.enabled, "On"), FlowOption(.disabled, "Off")]
        )
        .flowRow("Whisper audio features on GPU", caption: "Auto keeps them on the CPU; the GPU is rarely faster.")
        Toggle(isOn: binding(\.cohereFastDecode)) {
          FlowLabel("Fast decode (MLX)", caption: "Allows Cohere and Whisper MLX to prepare the next word early.")
        }
      }
    }
  }

  private static let triState: [FlowOption<Bool?>] = [FlowOption(nil, "Auto"), FlowOption(Optional(true), "On"), FlowOption(Optional(false), "Off")]

  private static func optionalInts(_ values: [Int], unit: String) -> [FlowOption<Int?>] {
    [FlowOption(nil, "Auto")] + values.map { FlowOption(Optional($0), "\($0)\(unit)") }
  }
}
