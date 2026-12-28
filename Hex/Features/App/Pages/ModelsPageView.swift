import ComposableArchitecture
import HexCore
import SwiftUI

/// Models page: active model assignment per mode, curated model cards with
/// public benchmarks, and an expandable Advanced section for memory, Whisper
/// decoding, vocabulary biasing and experimental models.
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
    FlowPage("Models", subtitle: "Everything runs on this Mac. Only one speech model is loaded at a time.", symbol: "cpu") {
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

        FlowAdvancedSection("Advanced", subtitle: "Memory management, Whisper decoding and vocabulary biasing") {
          FlowGroup("Memory & decoding", footer: "Idle unloading frees memory automatically; the model loads again on your next dictation.") {
            FlowPicker(
              selection: idleUnloadMinutes,
              options: [
                FlowOption(0, "Never"),
                FlowOption(2, "After 2 minutes"),
                FlowOption(5, "After 5 minutes"),
                FlowOption(10, "After 10 minutes"),
                FlowOption(30, "After 30 minutes"),
              ]
            )
            .flowRow("Unload an idle model")

            Toggle(isOn: Binding(
              get: { store.hexSettings.prewarmOnModeSwitch },
              set: { value in store.$hexSettings.withLock { $0.prewarmOnModeSwitch = value } }
            )) {
              FlowLabel(
                "Pre-warm model on mode switch",
                caption: "Loads the selected Normal or Literal model in the background when you switch modes (keeps at most one model in memory)."
              )
            }

            Toggle(isOn: whisperGapFill) {
              FlowLabel(
                "Whisper: decode skipped passages again",
                caption: "Re-decodes speech passages that Whisper occasionally skips after pauses, such as lists at the end of a dictation."
              )
            }
          }

          if !installedBiasingModels.isEmpty {
            FlowGroup("Vocabulary biasing (experimental)", footer: "Uses terms from Vocabulary to boost recognition on models that support prompting, hotword fusion or CTC rescoring.") {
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
  }

  @ViewBuilder
  private var ctcBoosterRow: some View {
    let _ = ctcInstalledTick
    if ParakeetClient.isCtcBoosterInstalled() {
      FlowRow("Parakeet CTC booster", caption: "Optional acoustic rescoring model for Parakeet vocabulary boosting.") {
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
    FlowGroup("Active models", footer: recommendationsSummary) {
      FlowRow("Normal", caption: "Natural text for everyday dictation", systemImage: "waveform") {
        if installedBatchModels.isEmpty {
          Text("Install a model below").flowFont(.callout).foregroundStyle(.tertiary)
        } else {
          FlowPicker(
            selection: Binding(
              get: { store.hexSettings.selectedModel },
              set: { store.send(.selectModel($0)) }
            ),
            options: modelOptions(for: installedBatchModels, current: store.hexSettings.selectedModel) { $0.recommendedFor.contains(.normal) },
            fallbackTitle: displaySelectionName(store.hexSettings.selectedModel)
          )
        }
      }

      FlowRow("Literal", caption: "Spoken punctuation and exact formatting", systemImage: "paragraphsign") {
        if installedBatchModels.isEmpty {
          Text("Install a model below").flowFont(.callout).foregroundStyle(.tertiary)
        } else {
          let activeLiteral = store.hexSettings.model(for: .literal)
          FlowPicker(
            selection: Binding(
              get: { activeLiteral },
              set: { name in
                store.$hexSettings.withLock { settings in
                  settings.literalModel = settings.selectedModel == name ? "" : name
                }
              }
            ),
            options: modelOptions(for: installedBatchModels, current: activeLiteral) { $0.recommendedFor.contains(.literal) },
            fallbackTitle: displaySelectionName(activeLiteral)
          )
        }
      }

      FlowRow("Streaming", caption: "Live transcription while you speak", systemImage: "dot.radiowaves.left.and.right") {
        if installedStreamingModels.isEmpty {
          Text("Install a streaming model below").flowFont(.callout).foregroundStyle(.tertiary)
        } else {
          let activeStreaming = store.hexSettings.model(for: .streaming)
          FlowPicker(
            selection: Binding(
              get: { activeStreaming },
              set: { name in
                store.$hexSettings.withLock { settings in
                  settings.streaming.model = name == StreamingSettings.recommendedModel ? "" : name
                }
              }
            ),
            options: modelOptions(for: installedStreamingModels, current: activeStreaming) { $0.recommendedForStreaming },
            fallbackTitle: displaySelectionName(activeStreaming)
          )
        }
      }
    }
  }

  private func modelOptions(
    for installed: [LocalASRModelDescriptor],
    current: String,
    isRecommended: (LocalASRModelDescriptor) -> Bool
  ) -> [FlowOption<String>] {
    var options: [FlowOption<String>] = []
    if !installed.contains(where: { $0.internalName == current }) {
      options.append(FlowOption(current, displaySelectionName(current)))
    }
    options += installed.map { FlowOption($0.internalName, pickerLabel($0, recommended: isRecommended($0))) }
    return options
  }

  private var recommendationsSummary: String {
    let all = LocalASRModelCatalog.bundled
    let normal = all.filter { $0.recommendedFor.contains(.normal) }.map(Self.shortName).joined(separator: ", ")
    let literal = all.filter { $0.recommendedFor.contains(.literal) }.map(Self.shortName).joined(separator: ", ")
    let streaming = all.filter(\.recommendedForStreaming).map(Self.shortName).joined(separator: ", ")
    return String(localized: "Recommended · Normal: \(normal) · Literal: \(literal) · Streaming: \(streaming).")
  }

  private func pickerLabel(_ model: LocalASRModelDescriptor, recommended: Bool) -> String {
    let name = Self.shortName(model)
    return recommended ? "\(name) ★" : name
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

  var body: some View {
    FlowBlock(padding: 16) {
      header
      HStack(alignment: .top, spacing: 12) {
        if let blurb = model.blurb {
          Text(blurb.uiLocalized)
            .flowFont(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        ModelTraits(items: traits).padding(.top, 2)
      }
      if let benchmark {
        benchmarkStrip(benchmark)
      }
      ModelChips(model: model)
      DisclosureGroup(isExpanded: $showDetails) {
        details.padding(.top, 6)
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

  private var header: some View {
    HStack(alignment: .center, spacing: 8) {
      Text(model.displayName)
        .flowFont(.headline)
        .lineLimit(2)
      if isInstalled {
        Image(systemName: "checkmark.circle.fill")
          .flowFont(.callout)
          .foregroundStyle(theme.accent)
          .help("Installed")
          .accessibilityLabel("Installed")
      }
      ForEach(activeRoles, id: \.self) { role in
        Badge(text: role, style: .accent)
      }
      Spacer(minLength: 8)
      trailingAction
    }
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

  // MARK: Public benchmarks

  private func benchmarkStrip(_ benchmark: PublicModelBenchmark) -> some View {
    HStack(spacing: 16) {
      if let de = benchmark.fleursGermanWER {
        metric("FLEURS German WER", "\(Self.wer(de)) %")
      }
      if let en = benchmark.openASRLeaderboardEN {
        metric("Open ASR English WER", "\(Self.wer(en)) %")
      }
      Spacer(minLength: 0)
      let sourceLabel = benchmarkSourceLabel(benchmark)
      if !sourceLabel.isEmpty {
        Text(sourceLabel)
          .flowFont(.caption2)
          .foregroundStyle(.tertiary)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  private func benchmarkSourceLabel(_ benchmark: PublicModelBenchmark) -> String {
    let hasDE = benchmark.fleursGermanWER != nil
    let hasEN = benchmark.openASRLeaderboardEN != nil
    if hasDE, hasEN { return "Cohere Labs · Open ASR Leaderboard" }
    return benchmarks?.source(id: benchmark.sourceID)?.name ?? ""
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

  private func metric(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(value).flowFont(.callout, weight: .semibold, monospacedDigit: true)
      Text(title.uiLocalized).flowFont(.caption2).foregroundStyle(.secondary)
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
      ForEach(model.bestFor, id: \.self) { mode in
        Badge(text: "Best for \(mode)", systemImage: "star.fill", style: .accent)
      }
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
