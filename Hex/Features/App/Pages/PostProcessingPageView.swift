import ComposableArchitecture
import Dependencies
import HexCore
import LocalLLM
import SwiftUI

/// Processing → Post-Processing: optional local text model after the dictation pipeline.
/// On/off and source first, then the models in use and their cards, when it runs, styles,
/// Command Mode and context; limits, memory (also under Performance), custom models,
/// context details and sampling under Advanced.
struct PostProcessingPageView: View {
  @Bindable var store: StoreOf<SettingsFeature>
  @State private var models = LLMModelManager()
  @State private var editingStyle: AIStyle?
  @State private var customLink = ""
  /// Model whose drafter is offered for download (Acceleration switched on, drafter missing).
  @State private var acceleratorOffer: LLMModelDescriptor?
  /// Availability of Apple Intelligence, read again whenever that source is chosen.
  @State private var appleIntelligence: AppleIntelligenceState?

  private var post: PostProcessingSettings { store.hexSettings.postProcessing }

  private func binding<Value>(_ keyPath: WritableKeyPath<PostProcessingSettings, Value>) -> Binding<Value> {
    Binding(
      get: { store.hexSettings.postProcessing[keyPath: keyPath] },
      set: { value in store.$hexSettings.withLock { $0.postProcessing[keyPath: keyPath] = value } }
    )
  }

  private func contextBinding<Value>(_ keyPath: WritableKeyPath<ContextSettings, Value>) -> Binding<Value> {
    Binding(
      get: { store.hexSettings.postProcessing.context[keyPath: keyPath] },
      set: { value in store.$hexSettings.withLock { $0.postProcessing.context[keyPath: keyPath] = value } }
    )
  }

  var body: some View {
    FlowPage(
      "Post-Processing",
      subtitle: "A local model polishes your dictation. Nothing leaves this Mac.",
      symbol: "sparkles"
    ) {
      FlowGroup("General") {
        switchRow("Enable post-processing", \.enabled, "After commands, numbers and vocabulary.")
        if post.enabled {
          FlowSegmented(selection: Binding(get: { post.source }, set: chooseSource), options: [
            FlowOption(AISource.app, "App", systemImage: "cpu"),
            FlowOption(.server, "Server", systemImage: "server.rack"),
            FlowOption(.appleIntelligence, "Apple Intelligence", systemImage: "apple.intelligence", short: "Apple", compactSymbol: "apple.intelligence"),
          ])
          .flowRow("Runs on", caption: sourceCaption)
        }
      }

      if post.enabled {
        switch post.source {
        case .app:
          activeModelsGroup
          modelsGroup
          storageGroup
        case .server: LocalEndpointSection(endpoint: binding(\.endpoint)) { models.refresh(settings: post) }
        case .appleIntelligence: appleIntelligenceGroup
        }
        automaticGroup
        boxGroup
        stylesGroup
        commandModeGroup
        contextGroup

        // Memory only exists for models that run in the app.
        FlowAdvancedSection("Advanced", subtitle: post.source == .app
          ? "Memory, limits, second attempt, context details, sampling" : "Limits, second attempt, context details, sampling") {
          if post.source == .app {
            FlowGroup("Memory", footer: "Also under Performance → Memory. One speech model and one text model can stay loaded side by side.") {
              TextUnloadRow(post: binding(\.self))
              PrepareTextRow(isOn: binding(\.preloadOnHotkey))
            }
          }
          limitsAndSafetyGroup
          retryGroup
          if post.context.use == .analyzed {
            contextDetailsGroup
          }
          if post.source == .app { customModelGroup }
          if post.source != .appleIntelligence {
            SamplingParametersSection(post: binding(\.self), targets: samplingTargets, preferredKey: preferredSamplingKey)
          }
        }
      } else {
        contextGroup
        if post.context.use == .analyzed {
          FlowAdvancedSection("Advanced", subtitle: "Context analysis details") {
            contextDetailsGroup
          }
        }
      }
    }
    .task {
      models.refresh(settings: post)
      if post.source == .appleIntelligence { appleIntelligence = AppleIntelligence.state() }
    }
    .sheet(item: $editingStyle) { style in
      StyleEditor(
        style: style,
        isEdited: post.isEdited(style.id),
        isNew: !post.allStyles.contains { $0.id == style.id },
        onSave: { saved in store.$hexSettings.withLock { $0.postProcessing.save(saved) } },
        onRestore: { store.$hexSettings.withLock { $0.postProcessing.restoreDefault(style.id) } },
        onDelete: { store.$hexSettings.withLock { $0.postProcessing.deleteStyle(style.id) } }
      )
      .flowThemed(store.hexSettings.appearance)
    }
    .sheet(item: $acceleratorOffer) { model in
      AcceleratorDownloadSheet(model: model, models: models) {
        setAccelerated(model, true)
      }
      .flowThemed(store.hexSettings.appearance)
    }
  }

  // MARK: Core groups

  private var automaticGroup: some View {
    VStack(alignment: .leading, spacing: 8) {
      FlowGroup("After each dictation") {
        switchRow("Process automatically before inserting", \.autoEnabled, "Runs locally before inserting; on issues the original stays.")
        if post.autoEnabled {
          FlowPicker(
            selection: binding(\.autoScope),
            options: PolishAutoScope.allCases.map { FlowOption($0, $0.displayName) }
          )
          .flowRow("Applies to")

          stylePicker(binding(\.autoStyleID), title: "Style")
          if post.source != .app { modelChoiceRow(binding(\.autoModel)) }
        }
      }
    }
  }

  private var boxGroup: some View {
    VStack(alignment: .leading, spacing: 8) {
      FlowGroup("Dictation Box") {
        switchRow("Show post-processing button in the box", \.boxButtonEnabled, "Polish text on demand and compare before and after.")
        if post.boxButtonEnabled {
          stylePicker(binding(\.boxStyleID), title: "Button default", caption: "Default style on click; its menu offers all styles.")
          if post.source != .app { modelChoiceRow(binding(\.boxModel)) }
          Toggle(isOn: binding(\.boxShowsDiffAutomatically)) {
            FlowLabel("Show comparison automatically")
          }
        }
      }
    }
  }

  private var modelsGroup: some View {
    let all = LLMModelCatalog.all(settings: post).filter {
      !$0.isEndpoint && !$0.isAppleIntelligence && (!$0.isLegacy || models.installed.contains($0.id))
    }
    let featured = LLMModelCatalog.featured(all)
    let featuredIDs = Set(featured.map(\.id))
    let installedOthers = all.filter { models.installed.contains($0.id) && !featuredIDs.contains($0.id) }
    return VStack(alignment: .leading, spacing: 8) {
      if let error = models.error {
        FlowNote(error, systemImage: "exclamationmark.triangle.fill", tone: .warning)
      }
      let installedFeatured = featured.filter { models.installed.contains($0.id) }
      let installedAll = installedFeatured + installedOthers
      if !installedAll.isEmpty {
        FlowGroup("Installed", grouped: false) {
          ForEach(installedAll) { model in modelRow(model, slot: model.featuredSlot) }
        }
      }
      let toInstall = featured.filter { !models.installed.contains($0.id) }
      if !toInstall.isEmpty {
        FlowGroup("Recommended", footer: "One per class, e.g. fast, all-round or specialised.", grouped: false) {
          ForEach(toInstall) { model in modelRow(model, slot: model.featuredSlot) }
        }
      }
      LLMModelBrowser(
        models: all,
        installed: models.installed,
        row: { model in AnyView(modelRow(model)) }
      )
    }
  }

  // MARK: Models in use

  private var installedAppModels: [LLMModelDescriptor] {
    LLMModelCatalog.all(settings: post).filter { models.installed.contains($0.id) && !$0.isEndpoint && !$0.isAppleIntelligence }
  }

  /// Which installed model runs after each dictation and behind the box button.
  private var activeModelsGroup: some View {
    FlowGroup("Active models", footer: installedAppModels.isEmpty ? nil : "★ recommended for this use. Switched on below.") {
      activeModelRow("After each dictation", systemImage: "wand.and.stars", isOn: post.autoEnabled, selection: binding(\.autoModel), use: .auto)
      activeModelRow("Dictation Box", systemImage: "text.below.photo", isOn: post.boxButtonEnabled, selection: binding(\.boxModel), use: .box)
    }
  }

  private func activeModelRow(
    _ title: String, systemImage: String, isOn: Bool, selection: Binding<String>, use: LLMModelDescriptor.UseCase
  ) -> some View {
    // Without installed models the control itself says what to do.
    FlowRow(title, caption: installedAppModels.isEmpty ? nil : isOn ? modelHint(for: selection.wrappedValue) : "Off", systemImage: systemImage) {
      if installedAppModels.isEmpty {
        Text("Install a model below").flowFont(.callout).foregroundStyle(.tertiary)
      } else {
        FlowModelMenu(selection: selection, items: menuItems(current: selection.wrappedValue, use: use))
      }
    }
  }

  /// Installed models grouped by class; a selection that is not installed stays visible.
  private func menuItems(current: String, use: LLMModelDescriptor.UseCase) -> [FlowModelMenuItem] {
    var items: [FlowModelMenuItem] = []
    if current.isEmpty {
      items.append(FlowModelMenuItem(id: "", title: "Choose a model", section: "Selected"))
    } else if !models.installed.contains(current) {
      let name = LLMModelCatalog.descriptor(id: current, settings: post)?.displayName ?? current
      items.append(FlowModelMenuItem(id: current, title: String(localized: "\(name) (not installed)"), section: "Selected"))
    }
    let order = LLMModelCatalog.featuredSlots + ["custom"]
    let sorted = installedAppModels.sorted { (order.firstIndex(of: Self.classSlot($0)) ?? 9) < (order.firstIndex(of: Self.classSlot($1)) ?? 9) }
    items += sorted.map { model in
      var symbols: [String] = []
      if model.recommendedFor.contains(use) { symbols.append("star.fill") }
      if LLMModelCatalog.isAccelerated(model, settings: post), models.isAcceleratorInstalled(model) { symbols.append("bolt.fill") }
      if post.isPromptLookupOn(model.id) { symbols.append("text.magnifyingglass") }
      let size = model.ramEstimateGB.map { "~\($0.formatted(.number.precision(.fractionLength(1)))) GB RAM" } ?? model.downloadSize
      return FlowModelMenuItem(id: model.id, title: model.displayName, detail: size, symbols: symbols, section: Self.slotTitle(Self.classSlot(model)))
    }
    return items
  }

  /// Class of a model for grouping: its featured slot, else by family and size.
  static func classSlot(_ model: LLMModelDescriptor) -> String {
    if model.isCustom { return "custom" }
    if let slot = model.featuredSlot { return slot }
    if model.family.localizedCaseInsensitiveContains("MedGemma") { return "specialized" }
    if let params = model.parameterBillions, params < 3 { return "compact" }
    return "allround"
  }

  // MARK: Storage

  @State private var removingModel: LLMModelDescriptor?
  /// Text models on disk in all (Storage), measured off the main thread.
  @State private var textModelsOnDisk: Int64?

  /// Installed text models with their size, so you can decide which ones to remove.
  @ViewBuilder
  private var storageGroup: some View {
    if !installedAppModels.isEmpty {
      FlowGroup("Storage", footer: "Removing a model frees its files; you can install it again at any time.") {
        ForEach(installedAppModels) { model in
          FlowRow(model.displayName, caption: model.downloadSize + (usage(of: model).isEmpty ? "" : " · " + "in use".uiLocalized)) {
            Button("Remove…") { removingModel = model }
              .buttonStyle(.flowCompact)
          }
        }
        FlowRow("In all") {
          Text(textModelsOnDisk.map(StorageUsage.text) ?? "Measuring…".uiLocalized)
            .flowFont(.callout, monospacedDigit: true)
            .foregroundStyle(.secondary)
        }
      }
      // Measured once when the page opens and after a model is removed or added.
      .task(id: installedAppModels.map(\.id)) {
        textModelsOnDisk = await Task.detached(priority: .utility) { StorageUsage.measure().textModels }.value
      }
      .confirmationDialog(
        String(localized: "Remove \(removingModel?.displayName ?? "")?"),
        isPresented: Binding(get: { removingModel != nil }, set: { if !$0 { removingModel = nil } })
      ) {
        Button("Remove", role: .destructive) {
          if let model = removingModel { models.remove(model, settings: post) }
          removingModel = nil
        }
      } message: {
        Text("Frees \(removingModel?.downloadSize ?? ""). You can install it again at any time.")
      }
    }
  }

  private func modelRow(_ model: LLMModelDescriptor, slot: String? = nil) -> some View {
    LLMModelRow(
      model: model,
      slotTitle: slot.map(Self.slotTitle),
      isInstalled: models.installed.contains(model.id),
      progress: models.progress[model.id],
      usedFor: usage(of: model),
      onInstall: { models.install(model, settings: post) { selectIfUnset(model) } },
      onRemove: { models.remove(model, settings: post) },
      onForget: model.isCustom ? { forgetCustom(model) } : nil,
      // On only when the drafter can run: a Gemma install without its processor file shows it off,
      // so switching it on offers the download that completes it.
      isAccelerated: LLMModelCatalog.isAccelerated(model, settings: post) && models.isAcceleratorInstalled(model),
      onAccelerate: { on in
        guard on, model.accelerator != nil, !models.isAcceleratorInstalled(model) else {
          setAccelerated(model, on)
          return
        }
        acceleratorOffer = model
      },
      isPromptLookupOn: post.isPromptLookupOn(model.id),
      onPromptLookup: { setPromptLookup(model, $0) },
      onUseAutomatic: { store.$hexSettings.withLock { $0.postProcessing.autoModel = model.id } },
      onUseBox: { store.$hexSettings.withLock { $0.postProcessing.boxModel = model.id } }
    )
  }

  /// Switches the drafter of `model` and loads or drops it right away if the model is loaded.
  private func setAccelerated(_ model: LLMModelDescriptor, _ on: Bool) {
    store.$hexSettings.withLock { settings in
      settings.postProcessing.acceleratedModels.removeAll { $0 == model.id }
      if on { settings.postProcessing.acceleratedModels.append(model.id) }
    }
    models.refreshAccelerator(settings: post)
  }

  private func setPromptLookup(_ model: LLMModelDescriptor, _ on: Bool) {
    store.$hexSettings.withLock { settings in
      settings.postProcessing.promptLookupModels.removeAll { $0 == model.id }
      if on { settings.postProcessing.promptLookupModels.append(model.id) }
    }
  }

  // MARK: Source

  private var sourceCaption: String {
    switch post.source {
    case .app: "Models installed in the app."
    case .server: "A server on this Mac, such as oMLX, LM Studio or Ollama."
    case .appleIntelligence: "Apple's on-device model (experimental)."
    }
  }

  private func chooseSource(_ source: AISource) {
    store.$hexSettings.withLock { $0.postProcessing.source = source }
    // Read fresh on every switch: Apple Intelligence can be turned on or off at any time.
    if source == .appleIntelligence { appleIntelligence = AppleIntelligence.state() }
    models.refresh(settings: post)
  }

  private var appleIntelligenceGroup: some View {
    let state = appleIntelligence ?? AppleIntelligence.state()
    return FlowGroup("Apple Intelligence", footer: "On-device only; nothing goes to Apple.") {
      FlowRow(
        state.isAvailable ? "Available" : "Not available",
        caption: state.message,
        systemImage: state.isAvailable ? "checkmark.circle" : "exclamationmark.triangle"
      ) {
        Button("Check again") { appleIntelligence = AppleIntelligence.state() }
          .buttonStyle(.flowCompact)
      }
      if !state.isAvailable {
        FlowRow("Recommended", caption: "Until then dictations are inserted without post-processing.") {
          Button("Use app models") { chooseSource(.app) }
            .buttonStyle(.flowCompact)
        }
      }
    }
  }

  // MARK: Sampling targets

  private var samplingTargets: [SamplingTarget] {
    switch post.source {
    case .app:
      return LLMModelCatalog.all(settings: post)
        .filter { models.installed.contains($0.id) && !$0.isEndpoint && !$0.isAppleIntelligence }
        .map {
          SamplingTarget(
            key: PostProcessingSettings.generationKey(modelID: $0.id), title: $0.displayName,
            family: SamplingFamily.of($0.repository.isEmpty ? $0.id : $0.repository), isServer: false
          )
        }
    case .server:
      var names = post.endpoint.active.knownModels
      if !post.endpoint.model.isEmpty, !names.contains(post.endpoint.model) { names.insert(post.endpoint.model, at: 0) }
      return names.map {
        SamplingTarget(key: PostProcessingSettings.generationKey(server: post.endpoint.profileID, model: $0), title: $0,
                       family: SamplingFamily.of($0), isServer: true)
      }
    case .appleIntelligence:
      return []
    }
  }

  private var preferredSamplingKey: String? {
    switch post.source {
    case .app: PostProcessingSettings.generationKey(modelID: post.autoEnabled || !post.boxButtonEnabled ? post.autoModel : post.boxModel)
    case .server: PostProcessingSettings.generationKey(server: post.endpoint.profileID, model: post.endpoint.model)
    case .appleIntelligence: nil
    }
  }

  static func slotTitle(_ slot: String) -> String {
    switch slot {
    case "compact": "Compact & fast"
    case "allround": "All-round"
    case "specialized": "Specialised"
    case "custom": "Custom"
    default: slot
    }
  }

  // MARK: Advanced groups

  private var limitsAndSafetyGroup: some View {
    FlowGroup("Limits & safety") {
      FlowStepperRow(
        title: "Minimum length for automatic post-processing",
        valueText: String(localized: "\(post.minimumWords) words"),
        value: binding(\.minimumWords),
        range: 1 ... 50
      )
      FlowStepperRow(
        title: "Time limit: Normal",
        caption: "Per section; then the original is used.",
        valueText: "\(post.timeoutSeconds) s",
        value: binding(\.timeoutSeconds),
        range: 3 ... 120
      )
      FlowStepperRow(
        title: "Time limit: Literal & box",
        valueText: "\(post.boxTimeoutSeconds) s",
        value: binding(\.boxTimeoutSeconds),
        range: 10 ... 600,
        step: 10
      )
      FlowStepperRow(
        title: "Time limit: Files",
        valueText: post.fileTimeoutSeconds >= 60 ? String(localized: "\(post.fileTimeoutSeconds / 60) min") : "\(post.fileTimeoutSeconds) s",
        value: binding(\.fileTimeoutSeconds),
        range: 60 ... 3_600,
        step: 60
      )
      switchRow("Safety check", \.guardEnabled, "Checks numbers, terms, negations and length.")
    }
  }

  private var retryGroup: some View {
    FlowGroup("Second attempt", footer: "If a result fails the check or loops, the text model tries once more and keeps the better one.") {
      Toggle(isOn: binding(\.retry.normalDictation)) {
        FlowLabel("Normal dictation", caption: "Off by default: the result is inserted unseen.")
      }
      Toggle(isOn: binding(\.retry.literalDictation)) { FlowLabel("Literal mode and Dictation Box") }
      Toggle(isOn: binding(\.retry.files)) { FlowLabel("Files") }
    }
  }

  private var contextDetailsGroup: some View {
    let context = post.context
    return FlowGroup("Context analysis", footer: "Names and capitals help without post-processing too. Spacing and capitals at the cursor: Formatting.") {
      contextToggle("Names and rare words", \.terms, "Keeps spellings already present in the text field.")
      contextToggle("Form of address", \.address, "Matches formal (Sie) or informal (du) tone.")
      contextToggle("Language", \.language, "Follows the language of the surrounding text.")
      contextToggle("Kind of app", \.appType, "Mail, chat, code or AI assistant, by app and profile.")
      contextToggle("Lists", \.listFormat, "Keeps dictations inside a list item cleanly formatted.")
      FlowStepperRow(
        title: "Characters read before cursor",
        caption: "More text discovers more names and tone hints.",
        valueText: "\(context.characters)",
        value: contextBinding(\.characters),
        range: ContextSettings.characterRange,
        step: 100
      )
      contextToggle("Also send nearby text to the text model (experimental)", \.sendNearbyText, "Gives the text model direct access to text before the cursor.")
    }
  }

  private var customModelGroup: some View {
    FlowGroup("Custom Hugging Face model", grouped: false) {
      FlowBlock {
        Text("Add an MLX model from Hugging Face").flowFont(.callout, weight: .semibold)
        HStack(spacing: 8) {
          TextField("https://huggingface.co/mlx-community/…  or  org/model", text: $customLink)
            .flowField()
          Button("Check") { models.check(customLink) }
            .buttonStyle(.flow)
            .disabled(customLink.trimmingCharacters(in: .whitespaces).isEmpty || models.isChecking)
        }
        if models.isChecking { ProgressView().controlSize(.small) }
        if let info = models.checked {
          customInfo(info)
        }
        Text("Only MLX models with a supported architecture. Nothing downloads before Install.")
          .flowFont(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private var commandModeGroup: some View {
    FlowGroup("Command Mode") {
      Toggle(isOn: binding(\.commandModeEnabled)) {
        FlowLabel("Enable Command Mode", caption: "Select text, press the Command Mode shortcut (Recording → Global shortcuts), say what to do.")
      }
    }
  }

  private var contextGroup: some View {
    FlowGroup("Context", footer: "Analysed locally, never stored.") {
      FlowSegmented(selection: contextBinding(\.use), options: [
        FlowOption(ContextUse.off, "Off"),
        FlowOption(.appOnly, "App only"),
        FlowOption(.analyzed, "Analyse"),
      ])
      .flowRow("Context from text field")
    }
  }

  private var stylesGroup: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 8) {
        FlowGroup("Styles") {
          ForEach(post.allStyles) { style in
            styleRow(style)
          }
        }
        HStack {
          Button("Restore built-in styles") {
            store.$hexSettings.withLock { $0.postProcessing.editedStyles = [] }
          }
          .buttonStyle(.flow)
          .disabled(post.editedStyles.isEmpty)
          Spacer()
          Button {
            editingStyle = AIStyle.newCustom()
          } label: {
            Label("New style", systemImage: "plus")
          }
          .buttonStyle(.flow)
        }
      }

      FlowGroup("Personal instruction", footer: "Added to every style, e.g. “Use British spelling”.", grouped: false) {
        TextEditor(text: binding(\.personalNote))
          .flowFont(.callout)
          .frame(minHeight: 58)
          .scrollContentBackground(.hidden)
          .padding(10)
          .flowPanel()
      }
    }
  }

  // MARK: Helpers

  private func contextToggle(_ title: String, _ keyPath: WritableKeyPath<ContextSettings, Bool>, _ caption: String) -> some View {
    Toggle(isOn: contextBinding(keyPath)) { FlowLabel(title, caption: caption) }
  }

  private func customInfo(_ info: LLMRemoteInfo) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(info.repository).flowFont(.callout, weight: .medium)
      Text("\(info.modelType ?? "unknown architecture") · \(ByteCountFormatter.string(fromByteCount: info.totalBytes, countStyle: .file)) · \(info.license ?? "license: see model page")")
        .flowFont(.caption)
        .foregroundStyle(.secondary)
      if !info.hasSafetensors || !info.isSupportedArchitecture || info.isGated {
        Label(
          info.isGated ? "This model requires accepting terms on Hugging Face." : "This repository is not a supported MLX model.",
          systemImage: "xmark.octagon"
        )
        .flowFont(.caption)
        .foregroundStyle(.red)
      } else {
        Button("Add to list") {
          let model = CustomLLMModel(repository: info.repository, revision: info.revision, modelType: info.modelType, license: info.license, downloadBytes: info.totalBytes)
          store.$hexSettings.withLock { settings in
            settings.postProcessing.customModels.removeAll { $0.repository == model.repository }
            settings.postProcessing.customModels.append(model)
          }
          models.checked = nil
          customLink = ""
        }
        .buttonStyle(.flowPrimary)
      }
    }
  }

  private func styleRow(_ style: AIStyle) -> some View {
    FlowRow(style.name, caption: styleCaption(style), systemImage: style.symbol) {
      HStack(spacing: 8) {
        if post.isEdited(style.id) { Badge(text: "Edited", style: .accent) }
        if style.isCustom { Badge(text: "Custom", systemImage: "person") }
        Button("Edit") { editingStyle = style }
          .buttonStyle(.flowCompact)
      }
    }
  }

  private func styleCaption(_ style: AIStyle) -> String {
    var parts = [String(localized: "Safety check: \(style.strictness.displayName.uiLocalized)")]
    if style.id == post.autoStyleID, post.autoEnabled { parts.append(String(localized: "automatic")) }
    if style.id == post.boxStyleID, post.boxButtonEnabled { parts.append(String(localized: "Dictation Box")) }
    let meta = parts.joined(separator: " · ")
    return style.summary.isEmpty ? meta : "\(style.summary.uiLocalized)\n\(meta)"
  }

  private func stylePicker(_ selection: Binding<String>, title: String, caption: String? = nil) -> some View {
    FlowPicker(
      selection: selection,
      options: post.allStyles.map { FlowOption($0.id, $0.name, systemImage: $0.symbol) }
    )
    .flowRow(title, caption: caption)
  }

  private func switchRow(_ title: String, _ keyPath: WritableKeyPath<PostProcessingSettings, Bool>, _ caption: String) -> some View {
    Toggle(isOn: binding(keyPath)) { FlowLabel(title, caption: caption) }
  }

  /// The model row of a group: a picker of installed models for App, the server's model for
  /// Server, a fixed label for Apple Intelligence. Problems show in the row itself.
  @ViewBuilder
  private func modelChoiceRow(_ selection: Binding<String>) -> some View {
    switch post.source {
    case .app:
      modelPickerRow("Model", selection, warning: modelHint(for: selection.wrappedValue))
    case .server:
      FlowRow("Model", caption: post.endpoint.isUsable ? "From the server profile." : "⚠︎ " + "Choose a model under Server.".uiLocalized) {
        Text(verbatim: post.endpoint.isUsable ? "\(post.endpoint.active.name) · \(post.endpoint.model)" : "–")
          .flowFont(.callout).foregroundStyle(.secondary).lineLimit(1)
      }
    case .appleIntelligence:
      FlowRow("Model") {
        Text("Apple Intelligence").flowFont(.callout).foregroundStyle(.secondary)
      }
    }
  }

  private func modelPickerRow(_ title: String, _ selection: Binding<String>, warning: String? = nil) -> some View {
    let installed = LLMModelCatalog.all(settings: post).filter { models.installed.contains($0.id) && !$0.isEndpoint && !$0.isAppleIntelligence }
    let selected = selection.wrappedValue
    let selectedMissing = !selected.isEmpty && !models.installed.contains(selected)
    var options: [FlowOption<String>] = []
    if selected.isEmpty { options.append(FlowOption("", "Choose a model")) }
    if selectedMissing {
      let name = LLMModelCatalog.descriptor(id: selected, settings: post)?.displayName ?? selected
      options.append(FlowOption(selected, String(localized: "\(name) (not installed)")))
    }
    options += installed.map { FlowOption($0.id, $0.displayName) }
    return FlowPicker(selection: selection, options: options, fallbackTitle: "Choose a model")
      .flowRow(title, caption: warning.map { "⚠︎ " + $0.uiLocalized })
  }

  private func modelHint(for selected: String) -> String? {
    let installed = LLMModelCatalog.all(settings: post).filter { models.installed.contains($0.id) && !$0.isEndpoint && !$0.isAppleIntelligence }
    if installed.isEmpty { return "No model installed yet; install one below." }
    if selected.isEmpty { return "Choose which installed model to use." }
    if !models.installed.contains(selected) { return "Not installed; install it below or choose another." }
    return nil
  }

  private func usage(of model: LLMModelDescriptor) -> [String] {
    var uses: [String] = []
    guard post.source == .app else { return uses }
    if post.autoEnabled, post.autoModel == model.id { uses.append("Automatic") }
    if post.boxButtonEnabled, post.boxModel == model.id { uses.append("Box") }
    return uses
  }

  private func selectIfUnset(_ model: LLMModelDescriptor) {
    store.$hexSettings.withLock {
      if $0.postProcessing.autoModel.isEmpty { $0.postProcessing.autoModel = model.id }
      if $0.postProcessing.boxModel.isEmpty { $0.postProcessing.boxModel = model.id }
    }
  }

  private func forgetCustom(_ model: LLMModelDescriptor) {
    models.remove(model, settings: post)
    store.$hexSettings.withLock { $0.postProcessing.customModels.removeAll { $0.id == model.id } }
  }
}

/// One text model: name with one status, a short description, one line of facts with the
/// speed-ups as symbols; use, speed-ups and removal in the ⋯ menu, the rest under Details.
struct LLMModelRow: View {
  let model: LLMModelDescriptor
  var slotTitle: String? = nil
  let isInstalled: Bool
  let progress: Double?
  let usedFor: [String]
  let onInstall: () -> Void
  let onRemove: () -> Void
  let onForget: (() -> Void)?
  var isAccelerated = false
  var onAccelerate: (Bool) -> Void = { _ in }
  var isPromptLookupOn = false
  var onPromptLookup: (Bool) -> Void = { _ in }
  var onUseAutomatic: (() -> Void)?
  var onUseBox: (() -> Void)?
  @State private var confirmRemove = false
  @State private var showsDetails = false
  @Environment(\.flowTheme) private var theme

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let slotTitle {
        Text(slotTitle.uiLocalized.uppercased())
          .flowFont(size: 10, weight: .semibold)
          .foregroundStyle(theme.accent)
          .tracking(0.6)
      }
      // Name and actions on one line, the status below it, so the actions never get cut short.
      HStack(alignment: .center, spacing: 8) {
        Text(model.displayName).flowFont(.headline).lineLimit(2)
        Spacer(minLength: 8)
        trailing
          .fixedSize()
      }
      statusBadge
      Text(model.blurb.uiLocalized)
        .flowFont(.callout).foregroundStyle(.secondary)
        .lineLimit(showsDetails ? nil : 2)
        .fixedSize(horizontal: false, vertical: true)
      FlowLayout(spacing: 8) {
        if !traits.isEmpty { ModelTraits(items: traits) }
        Text(factsText).flowFont(.caption).foregroundStyle(.secondary)
        if isInstalled, !model.isEndpoint, !model.isAppleIntelligence { speedUpSymbols }
      }
      DisclosureGroup(isExpanded: $showsDetails) {
        detailsGrid.padding(.top, 6)
      } label: {
        Text("Details").flowFont(.caption, weight: .medium).foregroundStyle(.secondary)
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .flowCard()
    .confirmationDialog("Remove \(model.displayName)?", isPresented: $confirmRemove) {
      Button("Remove", role: .destructive, action: onRemove)
    } message: {
      Text("Frees \(model.downloadSize). You can install it again at any time.")
    }
  }

  /// One status: what it is used for, else what it is recommended for.
  @ViewBuilder
  private var statusBadge: some View {
    if !usedFor.isEmpty {
      Badge(text: String(localized: "In use: \(usedFor.map { $0.uiLocalized }.joined(separator: ", "))"), style: .accent)
    } else if model.recommendedFor.contains(.auto) {
      Badge(text: "Recommended for automatic use", systemImage: "star.fill")
    } else if model.recommendedFor.contains(.box) {
      Badge(text: "Recommended for the box", systemImage: "star.fill")
    }
  }

  private var factsText: String {
    var parts: [String] = []
    if let params = model.parameterBillions { parts.append(Self.paramsText(params)) }
    if let ram = model.ramEstimateGB { parts.append("~\(ram.formatted(.number.precision(.fractionLength(1)))) GB RAM") }
    else { parts.append(model.downloadSize) }
    if model.experimental { parts.append("Experimental".uiLocalized) }
    return parts.joined(separator: " · ")
  }

  /// Drafter and Prompt Lookup as symbols: accent = on, grey = available but off.
  private var speedUpSymbols: some View {
    HStack(spacing: 6) {
      if model.accelerator != nil {
        Image(systemName: "bolt.fill")
          .foregroundStyle(isAccelerated ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.tertiary))
          .help(isAccelerated ? "Drafter on: a small helper model drafts words, same quality, faster." : "Drafter available (⋯ menu).")
          .accessibilityLabel(isAccelerated ? "Drafter on" : "Drafter off")
      }
      Image(systemName: "text.magnifyingglass")
        .foregroundStyle(isPromptLookupOn ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.tertiary))
        .help(isPromptLookupOn ? "Prompt Lookup on: uses runs of the dictation as drafts." : "Prompt Lookup available (⋯ menu).")
        .accessibilityLabel(isPromptLookupOn ? "Prompt Lookup on" : "Prompt Lookup off")
    }
    .flowFont(.caption, weight: .semibold)
  }

  private var detailsGrid: some View {
    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
      GridRow { Text("Variant").foregroundStyle(.secondary); Text(model.variant) }
      GridRow { Text("Speed").foregroundStyle(.secondary); Text(speedText.uiLocalized) }
      GridRow { Text("Download").foregroundStyle(.secondary); Text(model.downloadSize) }
      if let accelerator = model.accelerator {
        GridRow {
          Text("Drafter").foregroundStyle(.secondary)
          Text("\(accelerator.gain.formatted(.number.precision(.fractionLength(1))))× · +\(Int((accelerator.ramGB * 1024).rounded())) MB")
        }
      }
      GridRow { Text("License").foregroundStyle(.secondary); Text(model.license) }
    }
    .flowFont(.caption)
  }

  @ViewBuilder
  private var trailing: some View {
    if let progress {
      ProgressView(value: progress).frame(width: 110)
    } else if isInstalled || onForget != nil {
      Menu {
        if isInstalled, onUseAutomatic != nil || onUseBox != nil {
          Menu("Use for") {
            if let onUseAutomatic { Button("After each dictation", action: onUseAutomatic) }
            if let onUseBox { Button("Dictation Box", action: onUseBox) }
            if let onUseAutomatic, let onUseBox {
              Button("Both") { onUseAutomatic(); onUseBox() }
            }
          }
          Divider()
        }
        if isInstalled {
          if model.accelerator != nil {
            Toggle(isOn: Binding(get: { isAccelerated }, set: onAccelerate)) { Label("Drafter", systemImage: "bolt") }
          }
          Toggle(isOn: Binding(get: { isPromptLookupOn }, set: onPromptLookup)) { Label("Prompt Lookup", systemImage: "text.magnifyingglass") }
          Divider()
        }
        if isInstalled {
          Button(role: .destructive) { confirmRemove = true } label: { Label("Remove model files…", systemImage: "trash") }
        }
        if let onForget {
          Button("Remove from list", action: onForget)
        }
      } label: {
        Image(systemName: "ellipsis").frame(width: 18, height: 14)
      }
      .menuStyle(.button)
      .buttonStyle(.flowCompact)
      .fixedSize()
      .accessibilityLabel("More actions for \(model.displayName)")
      if !isInstalled {
        Button { onInstall() } label: { Label("Install", systemImage: "arrow.down.circle") }
          .buttonStyle(.flowPrimary)
      }
    } else {
      Button { onInstall() } label: { Label("Install · \(model.downloadSize)", systemImage: "arrow.down.circle") }
        .buttonStyle(.flowPrimary)
    }
  }


  /// Speed, wording quality and medical focus as symbols.
  private var traits: [ModelTraits.Item] {
    var items: [ModelTraits.Item] = []
    switch model.speed {
    case .fastest: items.append(.speed(3))
    case .fast: items.append(.speed(3))
    case .medium: items.append(.speed(2))
    case .slow: items.append(.speed(1))
    case .unknown: break
    }
    if let params = model.parameterBillions { items.append(.quality(params < 1.5 ? 1 : params <= 4.5 ? 2 : 3)) }
    if model.family.localizedCaseInsensitiveContains("MedGemma") { items.append(.medical) }
    return items
  }

  static func paramsText(_ value: Double) -> String {
    let size = value < 1 ? "\(Int((value * 1000).rounded()))M"
      : String(format: value.truncatingRemainder(dividingBy: 1) == 0 ? "%.0fB" : "%.1fB", value)
    return String(localized: "\(size) params")
  }

  private var speedText: String {
    switch model.speed {
    case .fastest: "Very fast"
    case .fast: "Fast"
    case .medium: "Medium"
    case .slow: "Slower"
    case .unknown: "Speed unknown"
    }
  }
}

/// Install state of the language models (downloads only on user action).
@MainActor
@Observable
final class LLMModelManager {
  var installed: Set<String> = []
  var progress: [String: Double] = [:]
  var error: String?
  var isChecking = false
  var checked: LLMRemoteInfo?
  /// Installed drafters by repository, and download progress by model ID.
  var installedAccelerators: Set<String> = []
  var acceleratorProgress: [String: Double] = [:]
  @ObservationIgnored private var acceleratorDownloads: [String: Task<Void, Never>] = [:]

  @ObservationIgnored @Dependency(\.llm) private var llm

  func refresh(settings: PostProcessingSettings) {
    let all = LLMModelCatalog.all(settings: settings)
    installed = Set(all.filter { llm.isInstalled($0) }.map(\.id))
    installedAccelerators = Set(all.filter { $0.accelerator != nil && llm.isAcceleratorInstalled($0) }.map(\.id))
  }

  /// The drafter of `model` is installed and ready (keyed by model: Gemma builds share a drafter
  /// but each needs its own processor files).
  func isAcceleratorInstalled(_ model: LLMModelDescriptor) -> Bool {
    installedAccelerators.contains(model.id)
  }

  /// Downloads the drafter of `model` (only after the user confirmed in the download window).
  func installAccelerator(for model: LLMModelDescriptor, onInstalled: @escaping @MainActor () -> Void) {
    guard model.accelerator != nil, acceleratorDownloads[model.id] == nil else { return }
    error = nil
    acceleratorProgress[model.id] = 0
    acceleratorDownloads[model.id] = Task {
      do {
        try await llm.installAccelerator(model) { value in
          Task { @MainActor in if self.acceleratorProgress[model.id] != nil { self.acceleratorProgress[model.id] = value } }
        }
        try Task.checkCancellation()
        if llm.isAcceleratorInstalled(model) {
          installedAccelerators.insert(model.id)
          onInstalled()
        }
      } catch is CancellationError {
      } catch {
        self.error = "Could not download the acceleration for \(model.displayName): \(error.localizedDescription)"
      }
      acceleratorProgress[model.id] = nil
      acceleratorDownloads[model.id] = nil
    }
  }

  func cancelAcceleratorDownload(for model: LLMModelDescriptor) {
    acceleratorDownloads[model.id]?.cancel()
    acceleratorDownloads[model.id] = nil
    acceleratorProgress[model.id] = nil
  }

  func refreshAccelerator(settings: PostProcessingSettings) {
    Task { await llm.refreshAccelerator(settings) }
  }

  func install(_ model: LLMModelDescriptor, settings: PostProcessingSettings, onInstalled: @escaping @MainActor () -> Void = {}) {
    error = nil
    progress[model.id] = 0
    Task {
      do {
        try await llm.install(model) { value in
          Task { @MainActor in self.progress[model.id] = value }
        }
      } catch {
        self.error = "Could not install \(model.displayName): \(error.localizedDescription)"
      }
      progress[model.id] = nil
      refresh(settings: settings)
      if installed.contains(model.id) { onInstalled() }
    }
  }

  func remove(_ model: LLMModelDescriptor, settings: PostProcessingSettings) {
    Task {
      do { try await llm.remove(model) } catch { self.error = error.localizedDescription }
      refresh(settings: settings)
    }
  }

  func check(_ link: String) {
    isChecking = true
    checked = nil
    error = nil
    Task {
      do { checked = try await llm.remoteInfo(link) } catch { self.error = error.localizedDescription }
      isChecking = false
    }
  }
}

/// Small download window for a model's drafter: size, license, progress, cancel.
struct AcceleratorDownloadSheet: View {
  let model: LLMModelDescriptor
  let models: LLMModelManager
  let onInstalled: () -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.flowTheme) private var theme

  var body: some View {
    let accelerator = model.accelerator
    let progress = models.acceleratorProgress[model.id]
    VStack(alignment: .leading, spacing: 14) {
      Label("Acceleration for \(model.displayName)", systemImage: "bolt.fill")
        .flowFont(.headline)
      Text("A small drafter model proposes the next words and \(model.displayName) checks them in one step, so the quality stays the same and the text arrives sooner.")
        .flowFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if let accelerator {
        FlowLayout {
          Badge(text: accelerator.downloadSize, systemImage: "arrow.down.circle")
          Badge(text: String(format: "+%.1f GB RAM", accelerator.ramGB), systemImage: "memorychip")
          ModelTraits(items: [.acceleration(accelerator.gain)])
          Badge(text: accelerator.license, systemImage: "doc.text")
        }
      }
      if let progress {
        ProgressView(value: progress)
      }
      if let error = models.error {
        FlowNote(error, systemImage: "exclamationmark.triangle.fill", tone: .warning)
      }
      HStack {
        Spacer()
        Button("Cancel") {
          models.cancelAcceleratorDownload(for: model)
          dismiss()
        }
        .keyboardShortcut(.cancelAction)
        Button {
          models.installAccelerator(for: model) {
            onInstalled()
            dismiss()
          }
        } label: {
          Label("Download · \(accelerator?.downloadSize ?? "")", systemImage: "arrow.down.circle")
        }
        .buttonStyle(.flowPrimary)
        .disabled(progress != nil)
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 420)
  }
}

/// Edits one style: name, instruction, example, safety check.
struct StyleEditor: View {
  @State var style: AIStyle
  let isEdited: Bool
  let isNew: Bool
  let onSave: (AIStyle) -> Void
  let onRestore: () -> Void
  let onDelete: () -> Void
  /// Sheet height; snapshots render it taller to show every group. nil = 700, limited to the window.
  var height: CGFloat?

  /// Built-in names and descriptions are stored in English and shown in the app's language;
  /// unchanged text stays the English original, so the style does not count as edited.
  private func localized(_ keyPath: WritableKeyPath<AIStyle, String>) -> Binding<String> {
    Binding(
      get: { style[keyPath: keyPath].uiLocalized },
      set: { newValue in
        if let builtIn = AIStyleCatalog.builtIn(id: style.id), newValue == builtIn[keyPath: keyPath].uiLocalized {
          style[keyPath: keyPath] = builtIn[keyPath: keyPath]
        } else {
          style[keyPath: keyPath] = newValue
        }
      }
    )
  }
  @Environment(\.dismiss) private var dismiss
  @State private var confirmDelete = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      PageHeader(
        title: isNew ? "New style" : style.name,
        subtitle: style.isBuiltIn ? "Built-in style – edit and restore any time" : "Custom style for automatic, box, files and profiles",
        symbol: style.symbol
      )
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          FlowGroup {
            FlowRow("Name") {
              TextField("Name", text: localized(\.name))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .frame(width: 240)
                .disabled(style.isBuiltIn)
            }
            FlowRow("Description", caption: "One line shown in the style list.") {
              TextField("What this style is for", text: localized(\.summary))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .frame(width: 280)
            }
          }
          FlowGroup("Instruction", grouped: false) {
            TextEditor(text: $style.instruction)
              .flowFont(.caption, monospaced: true)
              .frame(minHeight: 150)
              .scrollContentBackground(.hidden)
              .padding(10)
              .flowPanel()
          }
          FlowGroup("Example (optional)", footer: "One input/output pair helps compact language models follow your style.", grouped: false) {
            TextEditor(text: $style.exampleInput)
              .flowFont(.callout)
              .frame(minHeight: 44)
              .scrollContentBackground(.hidden)
              .padding(10)
              .flowPanel()
              .overlay(alignment: .topLeading) {
                if style.exampleInput.isEmpty { placeholder("Example input") }
              }
            TextEditor(text: $style.exampleOutput)
              .flowFont(.callout)
              .frame(minHeight: 60)
              .scrollContentBackground(.hidden)
              .padding(10)
              .flowPanel()
              .overlay(alignment: .topLeading) {
                if style.exampleOutput.isEmpty { placeholder("Example output") }
              }
          }
          FlowGroup("Long texts") {
            FlowPicker(selection: $style.longTextForm, options: LongTextForm.allCases.map { FlowOption($0, $0.title) })
              .flowRow("Form", caption: style.longTextForm.explanation)
          }
          FlowGroup("Safety check") {
            FlowSegmented(selection: $style.strictness, options: GuardStrictness.allCases.map { FlowOption($0, $0.displayName) }, compact: true, width: 340)
              .flowRow("Strictness", caption: "Strict checks length, numbers, terms, negations; Numbers suits translations.")
            FlowStepperRow(
              title: "Length tolerance",
              valueText: "±\(style.lengthTolerancePercent) %",
              value: $style.lengthTolerancePercent,
              range: 5 ... 200,
              step: 5
            )
          }
        }
      }
      HStack {
        if style.isBuiltIn, isEdited {
          Button("Restore default") { onRestore(); dismiss() }
            .buttonStyle(.flow)
        }
        if style.isCustom, !isNew {
          Button("Delete", role: .destructive) { confirmDelete = true }
            .buttonStyle(.flowDestructive)
        }
        Spacer()
        Button("Cancel") { dismiss() }
          .buttonStyle(.flowQuiet)
        Button("Save") { onSave(style); dismiss() }
          .buttonStyle(.flowPrimary)
          .keyboardShortcut(.defaultAction)
          .disabled(style.name.trimmingCharacters(in: .whitespaces).isEmpty || style.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(24)
    .frame(width: 620, height: height ?? FlowSheet.height(700))
    .background(FlowBackdrop())
    .confirmationDialog("Delete \(style.name)?", isPresented: $confirmDelete) {
      Button("Delete", role: .destructive) { onDelete(); dismiss() }
    } message: {
      Text("Selections that used it switch to Clean up.")
    }
  }

  private func placeholder(_ text: String) -> some View {
    Text(text.uiLocalized).flowFont(.callout).foregroundStyle(.tertiary).padding(.horizontal, 15).padding(.vertical, 10).allowsHitTesting(false)
  }
}
