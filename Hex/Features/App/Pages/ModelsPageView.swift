import ComposableArchitecture
import HexCore
import SwiftUI

/// Models page: active model per mode (and for Low Energy), model cards with public
/// benchmarks, installed models with their size, and Advanced: memory (also under
/// Performance), Whisper decoding and vocabulary biasing.
struct ModelsPageView: View {
  @Bindable var store: StoreOf<ModelDownloadFeature>
  /// Minutes after which an idle speech model is unloaded (0 = never).
  var idleUnloadMinutes: Binding<Int>
  /// Whisper: decode speech again that the first pass skipped (HexSettings.whisperGapFill).
  var whisperGapFill: Binding<Bool>
  private let benchmarks = try? ModelBenchmarkCatalog.load()
  @State private var ctcInstallProgress: Double?
  @State private var ctcInstallError: String?
  @State private var ctcInstalledTick = 0
  @State private var lowEnergyModelInstalled: Bool?
  @State private var removing: LocalASRModelDescriptor?
  /// Speech models on disk in all (Storage), measured off the main thread.
  @State private var speechModelsOnDisk: Int64?

  private var recommendedModels: [LocalASRModelDescriptor] {
    LocalASRModelFilter.recommendedIDs.compactMap { id in LocalASRModelCatalog.bundled.first { $0.internalName == id } }
  }

  /// Installed models outside the recommendations, so they are always one glance away.
  private var otherInstalledModels: [LocalASRModelDescriptor] {
    let recommended = Set(LocalASRModelFilter.recommendedIDs)
    return LocalASRModelCatalog.bundled.filter { !recommended.contains($0.internalName) && isInstalled($0) }
  }

  private var installedBiasingModels: [LocalASRModelDescriptor] {
    LocalASRModelCatalog.bundled.filter { model in
      isInstalled(model) && (model.capabilities.contextPrompt || !model.capabilities.biasing.isEmpty)
    }
  }

  private var installedBatchModels: [LocalASRModelDescriptor] {
    LocalASRModelCatalog.bundled.filter { !$0.streamingOnly && isInstalled($0) }
  }

  private var installedStreamingModels: [LocalASRModelDescriptor] {
    LocalASRModelCatalog.bundled.filter { $0.streaming != .none && isInstalled($0) }
  }

  var body: some View {
    FlowPage("Models", subtitle: "Everything runs on this Mac; one speech model at a time.", symbol: "cpu") {
      if let error = store.downloadError {
        FlowNote(error, systemImage: "exclamationmark.triangle.fill", tone: .warning)
      }

      activeModelsGroup

      FlowGroup("Recommended", grouped: false) {
        ForEach(recommendedModels) { model in
          modelCard(for: model)
        }
      }

      if !otherInstalledModels.isEmpty {
        FlowGroup("Installed", grouped: false) {
          ForEach(otherInstalledModels) { model in
            modelCard(for: model)
          }
        }
      }

      // Collapsible rows follow each other closely.
      VStack(alignment: .leading, spacing: 8) {
        SpeechModelBrowser(
          models: LocalASRModelCatalog.bundled,
          installed: Set(LocalASRModelCatalog.bundled.filter(isInstalled).map(\.internalName))
        ) { model in AnyView(modelCard(for: model)) }

        storageGroup

        FlowAdvancedSection("Advanced", subtitle: "Memory, Whisper decoding, vocabulary biasing") {
          FlowGroup("Memory", footer: "Also under Performance → Memory. Unloading frees memory; the model loads again when needed.") {
            SpeechUnloadRow(minutes: idleUnloadMinutes)
            PrepareSpeechRow(isOn: Binding(
              get: { store.hexSettings.prewarmOnModeSwitch },
              set: { value in store.$hexSettings.withLock { $0.prewarmOnModeSwitch = value } }
            ))
          }

          FlowGroup("Whisper") {
            Toggle(isOn: whisperGapFill) {
              FlowLabel(
                "Decode skipped passages again",
                caption: "Re-reads passages Whisper sometimes skips after pauses."
              )
            }
          }

          if !installedBiasingModels.isEmpty {
            FlowGroup("Vocabulary biasing (experimental)", footer: "Uses your vocabulary for better recognition where supported.") {
              ForEach(installedBiasingModels) { model in
                Toggle(isOn: Binding(
                  get: { store.hexSettings.isBiasingEnabled(for: model.internalName) },
                  set: { value in store.$hexSettings.withLock { $0.modelBiasing[model.internalName] = value } }
                )) {
                  FlowLabel(Self.shortName(model))
                }
              }
              if installedBiasingModels.contains(where: { $0.capabilities.biasing.contains(.ctcBoost) }) {
                ctcBoosterRow
              }
            }
            if let ctcInstallError {
              FlowNote(ctcInstallError, systemImage: "exclamationmark.triangle.fill", tone: .warning)
            }
          }
        }
      }

      if let benchmarks {
        FlowNote(benchmarks.note, systemImage: "info.circle")
      }
    }
    .task {
      if store.availableModels.isEmpty { store.send(.fetchModels) }
    }
    .task(id: store.hexSettings.performance.lowEnergyASRModel) {
      await LowEnergySpeechModel.refresh(store.hexSettings.performance.lowEnergyASRModel)
      lowEnergyModelInstalled = store.hexSettings.performance.lowEnergyASRModel.flatMap(LowEnergySpeechModel.isInstalled)
    }
    .confirmationDialog(
      String(localized: "Remove \(removing?.displayName ?? "")?"),
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    ) {
      Button("Remove", role: .destructive) {
        if let model = removing { store.send(.deleteModel(model.internalName)) }
        removing = nil
      }
    } message: {
      Text("Frees \(removing?.storageSize ?? ""). You can reinstall it at any time.")
    }
  }

  // MARK: Storage

  /// Installed models with their size, so you can decide which ones to remove.
  @ViewBuilder
  private var storageGroup: some View {
    let installed = LocalASRModelCatalog.bundled.filter(isInstalled)
    if !installed.isEmpty {
      FlowGroup("Storage", footer: "Sizes as installed. Removing a model frees its files; you can install it again at any time.") {
        ForEach(installed) { model in
          FlowRow(Self.shortName(model), caption: model.storageSize + (isActive(model) ? " · " + "in use".uiLocalized : "")) {
            Button("Remove…") { removing = model }
              .buttonStyle(.flowCompact)
          }
        }
        FlowRow("In all") {
          Text(speechModelsOnDisk.map(StorageUsage.text) ?? "Measuring…".uiLocalized)
            .flowFont(.callout, monospacedDigit: true)
            .foregroundStyle(.secondary)
        }
      }
      // Measured once when the page opens and after a model is removed or added.
      .task(id: installed.map(\.internalName)) {
        speechModelsOnDisk = await Task.detached(priority: .utility) { StorageUsage.measure().speechModels }.value
      }
    }
  }

  private func isActive(_ model: LocalASRModelDescriptor) -> Bool {
    let settings = store.hexSettings
    return [settings.selectedModel, settings.model(for: .literal), settings.model(for: .streaming), settings.performance.lowEnergyASRModel ?? ""]
      .contains(model.internalName)
  }

  @ViewBuilder
  private var ctcBoosterRow: some View {
    let _ = ctcInstalledTick
    if ParakeetClient.isCtcBoosterInstalled() {
      FlowRow("Parakeet CTC booster", caption: "Optional rescoring model for Parakeet vocabulary boosting.") {
        HStack(spacing: 8) {
          Badge(text: "Installed", systemImage: "checkmark.circle.fill", style: .positive)
          Button(role: .destructive) {
            do {
              try ParakeetClient.removeCtcBooster()
              ctcInstallError = nil
              ctcInstalledTick += 1
            } catch {
              ctcInstallError = error.localizedDescription
            }
          } label: {
            Image(systemName: "trash")
          }
          .buttonStyle(.flowQuiet)
          .help("Remove Parakeet CTC booster (~98 MB)")
          .accessibilityLabel("Remove Parakeet CTC booster")
        }
      }
    } else if let progress = ctcInstallProgress {
      FlowRow("Installing Parakeet CTC booster…") {
        ProgressView(value: progress).frame(width: FlowMetrics.controlWidth)
      }
    } else {
      FlowRow("Parakeet CTC booster", caption: "Optional ~98 MB model required for Parakeet vocabulary boosting.") {
        Button("Install") {
          ctcInstallError = nil
          ctcInstallProgress = 0
          Task {
            do {
              try await ParakeetClient.installCtcBooster { value in
                Task { @MainActor in ctcInstallProgress = value }
              }
            } catch {
              ctcInstallError = "Could not install CTC booster: \(error.localizedDescription)"
            }
            ctcInstallProgress = nil
            ctcInstalledTick += 1
          }
        }
        .buttonStyle(.flowPrimary)
      }
    }
  }

  // MARK: Active models per mode

  private var activeModelsGroup: some View {
    FlowGroup("Active models", footer: "★ recommended for this mode. One speech model is loaded at a time; a mode with another model swaps it.") {
      FlowRow("Normal", caption: "Natural text for everyday dictation", systemImage: "waveform") {
        if installedBatchModels.isEmpty {
          Text("Install a model below").flowFont(.callout).foregroundStyle(.tertiary)
        } else {
          FlowModelMenu(
            selection: Binding(
              get: { store.hexSettings.selectedModel },
              set: { store.send(.selectModel($0)) }
            ),
            items: menuItems(for: installedBatchModels, current: store.hexSettings.selectedModel) { $0.recommendedFor.contains(.normal) }
          )
        }
      }

      FlowRow("Literal", caption: "Spoken punctuation and exact formatting", systemImage: "paragraphsign") {
        if installedBatchModels.isEmpty {
          Text("Install a model below").flowFont(.callout).foregroundStyle(.tertiary)
        } else {
          let activeLiteral = store.hexSettings.model(for: .literal)
          FlowModelMenu(
            selection: Binding(
              get: { activeLiteral },
              set: { name in
                store.$hexSettings.withLock { settings in
                  settings.literalModel = settings.selectedModel == name ? "" : name
                }
              }
            ),
            items: menuItems(for: installedBatchModels, current: activeLiteral) { $0.recommendedFor.contains(.literal) }
          )
        }
      }

      FlowRow("Streaming", caption: "Live transcription while you speak", systemImage: "dot.radiowaves.left.and.right") {
        if installedStreamingModels.isEmpty {
          Text("Install a streaming model below").flowFont(.callout).foregroundStyle(.tertiary)
        } else {
          let activeStreaming = store.hexSettings.model(for: .streaming)
          FlowModelMenu(
            selection: Binding(
              get: { activeStreaming },
              set: { name in
                store.$hexSettings.withLock { settings in
                  settings.streaming.model = name == StreamingSettings.recommendedModel ? "" : name
                }
              }
            ),
            items: menuItems(for: installedStreamingModels, current: activeStreaming) { $0.recommendedForStreaming }
          )
        }
      }

      FlowRow("Low Energy", caption: lowEnergyCaption, systemImage: "leaf") {
        FlowModelMenu(
          selection: Binding(
            get: { store.hexSettings.performance.lowEnergyASRModel ?? "" },
            set: { name in store.$hexSettings.withLock { $0.performance.lowEnergyASRModel = name.isEmpty ? nil : name } }
          ),
          items: [FlowModelMenuItem(id: "", title: "Same as usual", detail: "The Normal and Literal models", section: "Low Energy")]
            + Self.neuralEngineModels.map { model in
              FlowModelMenuItem(
                id: model.internalName,
                title: Self.shortName(model),
                detail: "\(model.storageSize) · " + (isInstalled(model) ? "Installed" : "Not installed").uiLocalized,
                section: "Neural Engine"
              )
            }
        )
      }
    }
  }

  private var lowEnergyCaption: String {
    if store.hexSettings.performance.lowEnergyASRModel != nil, lowEnergyModelInstalled == false {
      return "Not installed; until then the usual model runs."
    }
    return "Used instead of the Normal and Literal model; Neural Engine models need far less energy."
  }

  /// Models that run on the Neural Engine (offered for Low Energy).
  private static var neuralEngineModels: [LocalASRModelDescriptor] {
    LocalASRModelCatalog.bundled.filter {
      [.parakeetFluidAudioCoreML, .parakeetCoreAI, .appleSpeechAnalyzer].contains($0.backend) && !$0.streamingOnly
    }
  }

  /// Installed models for a mode, recommended ones first; a selection that is not installed stays visible.
  private func menuItems(
    for installed: [LocalASRModelDescriptor],
    current: String,
    isRecommended: (LocalASRModelDescriptor) -> Bool
  ) -> [FlowModelMenuItem] {
    var items: [FlowModelMenuItem] = []
    if !installed.contains(where: { $0.internalName == current }) {
      items.append(FlowModelMenuItem(id: current, title: displaySelectionName(current), section: "Selected"))
    }
    let sorted = installed.filter(isRecommended) + installed.filter { !isRecommended($0) }
    items += sorted.map { model in
      FlowModelMenuItem(
        id: model.internalName,
        title: Self.shortName(model),
        detail: "\(model.storageSize) · \(model.backend.computeUnitName.uiLocalized)",
        symbols: isRecommended(model) ? ["star.fill"] : [],
        section: isRecommended(model) ? "Recommended" : "Installed"
      )
    }
    return items
  }

  private func displaySelectionName(_ internalName: String) -> String {
    if internalName.isEmpty { return "None selected" }
    if let descriptor = try? LocalASRModelCatalog.descriptor(named: internalName) {
      return "\(Self.shortName(descriptor)) (not installed)"
    }
    return internalName
  }

  private func modelCard(for model: LocalASRModelDescriptor) -> some View {
    ModelCard(
      model: model,
      isInstalled: isInstalled(model),
      isNormalModel: store.hexSettings.selectedModel == model.internalName,
      isLiteralModel: store.hexSettings.model(for: .literal) == model.internalName,
      isStreamingModel: store.hexSettings.model(for: .streaming) == model.internalName,
      isDownloading: store.downloadingModelName == model.internalName,
      progress: store.downloadProgress,
      benchmark: benchmarks?.benchmark(for: model.internalName),
      benchmarks: benchmarks,
      onInstall: { store.send(.downloadModel(model.internalName)) },
      onCancel: { store.send(.cancelDownload) },
      onDelete: { store.send(.deleteModel(model.internalName)) },
      onUseNormal: { store.send(.selectModel(model.internalName)) },
      onUseLiteral: {
        store.$hexSettings.withLock { settings in
          settings.literalModel = settings.selectedModel == model.internalName ? "" : model.internalName
        }
      },
      onUseStreaming: {
        store.$hexSettings.withLock { settings in
          settings.streaming.model = model.internalName == StreamingSettings.recommendedModel ? "" : model.internalName
        }
      }
    )
  }

  private func isInstalled(_ model: LocalASRModelDescriptor) -> Bool {
    store.availableModels.first { $0.name == model.internalName }?.isDownloaded ?? false
  }

  static func shortName(_ model: LocalASRModelDescriptor) -> String {
    model.displayName.components(separatedBy: " · ").first ?? model.displayName
  }
}

private struct ModelCard: View {
  let model: LocalASRModelDescriptor
  let isInstalled: Bool
  let isNormalModel: Bool
  let isLiteralModel: Bool
  let isStreamingModel: Bool
  let isDownloading: Bool
  let progress: Double
  let benchmark: PublicModelBenchmark?
  let benchmarks: ModelBenchmarkCatalog?
  let onInstall: () -> Void
  let onCancel: () -> Void
  let onDelete: () -> Void
  let onUseNormal: () -> Void
  let onUseLiteral: () -> Void
  let onUseStreaming: () -> Void
  @State private var confirmDelete = false
  @State private var showDetails = false
  @Environment(\.flowTheme) private var theme

  private var activeRoles: [String] {
    var roles: [String] = []
    if isInstalled, !model.streamingOnly, isNormalModel { roles.append("Normal") }
    if isInstalled, !model.streamingOnly, isLiteralModel { roles.append("Literal") }
    if isInstalled, model.streaming != .none, isStreamingModel { roles.append("Streaming") }
    return roles
  }

  /// One card layout for every model: name with one status, a short description, one line
  /// of facts, everything else under Details.
  var body: some View {
    FlowBlock(padding: 16) {
      header
      if let blurb = model.blurb {
        Text(blurb.uiLocalized)
          .flowFont(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(showDetails ? nil : 2)
          .fixedSize(horizontal: false, vertical: true)
      }
      facts
      DisclosureGroup(isExpanded: $showDetails) {
        VStack(alignment: .leading, spacing: 10) {
          ModelChips(model: model)
          details
        }
        .padding(.top, 6)
      } label: {
        Text("Details").flowFont(.caption, weight: .medium).foregroundStyle(.secondary)
      }
    }
    .confirmationDialog("Remove \(model.displayName)?", isPresented: $confirmDelete) {
      Button("Remove", role: .destructive, action: onDelete)
    } message: {
      Text("Frees \(model.storageSize). You can reinstall it at any time.")
    }
  }

  /// Speed, accuracy (public word error rates) and special fit as symbols.
  private var traits: [ModelTraits.Item] {
    var items: [ModelTraits.Item] = [.speed(Self.speedLevel(model.resolvedSpeedTier))]
    if let level = Self.accuracyLevel(benchmark) {
      items.append(.accuracy(level.level, basis: level.basis))
    }
    if model.backend == .omiMedicalParakeetCoreML { items.append(.medical) }
    if model.streaming == .native { items.append(.live) }
    return items
  }

  static func speedLevel(_ tier: LocalASRSpeedTier) -> Int {
    switch tier {
    case .fastest: 3
    case .fast: 2
    case .balanced: 1
    }
  }

  /// German FLEURS word error rate where known, else the English Open ASR value.
  static func accuracyLevel(_ benchmark: PublicModelBenchmark?) -> (level: Int, basis: String)? {
    if let german = benchmark?.fleursGermanWER {
      return (german <= 3.0 ? 3 : german <= 4.5 ? 2 : 1, "German word error rate \(wer(german)) %")
    }
    if let english = benchmark?.openASRLeaderboardEN {
      return (english <= 5.5 ? 3 : english <= 7.0 ? 2 : 1, "English word error rate \(wer(english)) %")
    }
    return nil
  }

  // MARK: Header

  /// Name and actions on one line, the status below it, so the actions never get cut short.
  private var header: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .center, spacing: 8) {
        Text(model.displayName)
          .flowFont(.headline)
          .lineLimit(2)
        Spacer(minLength: 8)
        trailingAction
          .fixedSize()
      }
      statusBadge
    }
  }

  /// One status: the modes it is used for, else the modes it is recommended for.
  @ViewBuilder
  private var statusBadge: some View {
    if !activeRoles.isEmpty {
      Badge(text: String(localized: "In use: \(activeRoles.map { $0.uiLocalized }.joined(separator: ", "))"), style: .accent)
    } else if !model.bestFor.isEmpty {
      Badge(text: String(localized: "Recommended for \(model.bestFor.map { $0.uiLocalized }.joined(separator: ", "))"), systemImage: "star.fill")
    }
  }

  // MARK: Facts

  /// Speed and accuracy symbols, then size, public word error rates, languages and runtime.
  private var facts: some View {
    FlowLayout(spacing: 8) {
      ModelTraits(items: traits)
      Text(factsText)
        .flowFont(.caption)
        .foregroundStyle(.secondary)
    }
  }

  private var factsText: String {
    var parts = [model.storageSize]
    // Language code, value and "WER" read the same in English and German.
    if let de = benchmark?.fleursGermanWER { parts.append("DE " + Self.wer(de) + " % WER") }
    if let en = benchmark?.openASRLeaderboardEN { parts.append("EN " + Self.wer(en) + " % WER") }
    parts.append(model.languages.count == 1 ? "1 language".uiLocalized : String(localized: "\(model.languages.count) languages"))
    parts.append(model.backend.computeUnitName.uiLocalized)
    return parts.joined(separator: " · ")
  }

  @ViewBuilder
  private var trailingAction: some View {
    if isDownloading {
      HStack(spacing: 8) {
        ProgressView(value: progress).frame(width: 110)
        Button("Cancel", action: onCancel).buttonStyle(.flowCompact)
      }
    } else if isInstalled {
      HStack(spacing: 6) {
        useForMenu
        Menu {
          Button(role: .destructive) { confirmDelete = true } label: {
            Label("Remove model…", systemImage: "trash")
          }
        } label: {
          Image(systemName: "ellipsis")
            .frame(width: 18, height: 14)
        }
        .menuStyle(.button)
        .buttonStyle(.flowCompact)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More actions for \(model.displayName)")
      }
    } else if !model.isSupportedOnThisMac {
      Label("Needs macOS \(model.minimumOS ?? "")", systemImage: "lock")
        .flowFont(.caption, weight: .medium)
        .foregroundStyle(.secondary)
        .help(String(localized: "This model uses Apple's Core AI runtime, available from macOS \(model.minimumOS ?? "") on."))
    } else {
      Button(action: onInstall) {
        Label("Install · \(model.storageSize)", systemImage: "arrow.down.circle")
      }
      .buttonStyle(.flowPrimary)
    }
  }

  private var useForMenu: some View {
    Menu {
      if !model.streamingOnly {
        Button {
          if !isNormalModel { onUseNormal() }
        } label: {
          Label(isNormalModel ? "Normal (active)" : "Use for Normal", systemImage: isNormalModel ? "checkmark" : "waveform")
        }
        Button {
          if !isLiteralModel { onUseLiteral() }
        } label: {
          Label(isLiteralModel ? "Literal (active)" : "Use for Literal", systemImage: isLiteralModel ? "checkmark" : "paragraphsign")
        }
      }
      if model.streaming != .none {
        Button {
          if !isStreamingModel { onUseStreaming() }
        } label: {
          Label(isStreamingModel ? "Streaming (active)" : "Use for Streaming", systemImage: isStreamingModel ? "checkmark" : "dot.radiowaves.left.and.right")
        }
      }
    } label: {
      Label("Use for", systemImage: "slider.horizontal.2.square")
    }
    .menuStyle(.button)
    .buttonStyle(.flowCompact)
    .fixedSize()
    .help("Assign this model to Normal, Literal or Streaming mode")
  }

  // MARK: Details

  private var details: some View {
    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
      detailRow("Spoken punctuation", Self.literalText(model.literalRating))
      detailRow("Streaming", Self.streamingText(model.streaming))
      detailRow("Runtime", model.backend.displayName)
      detailRow("Precision", model.precision)
      detailRow("Size", "\(model.size) · \(model.storageSize)")
      detailRow("License", model.license)
      detailRow("Source", model.revision.map { "\(model.repository) @ \($0.prefix(8))" } ?? model.repository)
      detailRow("Languages", model.languages.joined(separator: ", "))
      if let benchmark {
        let sourceText = [
          benchmarks?.source(id: benchmark.sourceID)?.name,
          benchmark.englishSourceID.flatMap { $0 == benchmark.sourceID ? nil : benchmarks?.source(id: $0)?.name },
        ].compactMap { $0 }.joined(separator: " · ")
        if !sourceText.isEmpty {
          detailRow("Public benchmark", benchmark.note.map { "\(sourceText) (\($0))" } ?? sourceText)
        }
      }
    }
    .flowFont(.caption)
  }

  static func literalText(_ rating: LocalASRLiteralRating) -> String {
    switch rating {
    case .reliable: "Very reliable in Literal mode"
    case .limited: "Works; the model sometimes sets marks on its own"
    case .unverified: "Not verified for Literal commands"
    case .unsuitable: "Better for Normal or Streaming mode"
    }
  }

  static func streamingText(_ support: LocalASRStreamingSupport) -> String {
    switch support {
    case .native: "Live while you speak"
    case .emulated: "Typed after short pauses"
    case .none: "Not available"
    }
  }

  private func detailRow(_ title: String, _ value: String) -> some View {
    GridRow {
      Text(title.uiLocalized).foregroundStyle(.secondary)
      Text(value).textSelection(.enabled).lineLimit(2)
    }
  }

  static func wer(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(2)))
  }
}

extension LocalASRBackend {
  /// Where the model runs, short: Neural Engine, GPU, macOS or Core AI.
  var computeUnitName: String {
    switch self {
    case .whisperKitCoreML, .parakeetFluidAudioCoreML, .canaryFluidAudioCoreML, .omiMedicalParakeetCoreML, .nemotronStreamingCoreML:
      "Neural Engine"
    case .qwen3MLX, .cohereMLX, .whisperMLX, .voxtralRealtimeMLX:
      "GPU"
    case .appleSpeechAnalyzer:
      "macOS"
    case .parakeetCoreAI, .qwen3CoreAI, .cohereCoreAI:
      "Core AI"
    }
  }
}

/// Where the model runs: Neural Engine (Core ML), GPU (MLX) or macOS itself.
private struct RuntimeChip: View {
  let backend: LocalASRBackend

  private var label: (String, String) {
    switch backend {
    case .whisperKitCoreML, .parakeetFluidAudioCoreML, .canaryFluidAudioCoreML, .omiMedicalParakeetCoreML, .nemotronStreamingCoreML:
      ("Neural Engine", "cpu")
    case .qwen3MLX, .cohereMLX, .whisperMLX, .voxtralRealtimeMLX:
      ("GPU · MLX", "square.stack.3d.up")
    case .appleSpeechAnalyzer:
      ("macOS", "apple.logo")
    case .parakeetCoreAI, .qwen3CoreAI, .cohereCoreAI:
      ("Core AI · macOS 27", "cpu.fill")
    }
  }

  var body: some View {
    Badge(text: label.0, systemImage: label.1)
  }
}

/// Positive "best for" chips in the accent colour, then neutral facts.
struct ModelChips: View {
  let model: LocalASRModelDescriptor

  var body: some View {
    FlowLayout {
      RuntimeChip(backend: model.backend)
      if model.streaming == .native { Badge(text: "Live streaming", systemImage: "dot.radiowaves.left.and.right") }
      if model.capabilities.wordTimings { Badge(text: "Timestamps", systemImage: "clock") }
      if model.capabilities.supportsAutoLanguage { Badge(text: "Auto language", systemImage: "globe") }
      if model.capabilities.contextPrompt || !model.capabilities.biasing.isEmpty { Badge(text: "Vocabulary biasing", systemImage: "text.book.closed") }
      let codes = model.languages.filter { $0.count <= 3 }.map { $0.uppercased() }
      let extra = model.languages.count - codes.count
      Badge(text: codes.prefix(4).joined(separator: " ") + (codes.count > 4 ? " +\(codes.count - 4)" : "") + (extra > 0 ? " +more" : ""), systemImage: "character.bubble")
    }
  }
}

extension LocalASRModelDescriptor {
  /// Modes this model is recommended for, in display order.
  var bestFor: [String] {
    var modes: [String] = []
    if recommendedFor.contains(.normal) { modes.append("Normal") }
    if recommendedFor.contains(.literal) { modes.append("Literal") }
    if recommendedForStreaming { modes.append("Streaming") }
    return modes
  }
}
