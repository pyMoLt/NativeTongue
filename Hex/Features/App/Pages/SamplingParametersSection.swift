import HexCore
import SwiftUI

/// A model whose sampling values can be set: an installed app model or a model of the active server profile.
struct SamplingTarget: Hashable {
  let key: String
  let title: String
  let family: SamplingFamily?
  let isServer: Bool
}

/// AI Post-Processing → Sampling parameters: values per model (value set, thinking, answer
/// length, custom values, template and server parameters). Shown for app models and servers,
/// not for Apple Intelligence.
struct SamplingParametersSection: View {
  @Binding var post: PostProcessingSettings
  let targets: [SamplingTarget]
  /// The model shown first (the one used after each dictation).
  let preferredKey: String?
  var initiallyExpanded = true

  @State private var chosenKey = ""
  @State private var templateText = ""
  @State private var extraText = ""

  private var target: SamplingTarget? {
    targets.first { $0.key == chosenKey } ?? targets.first { $0.key == preferredKey } ?? targets.first
  }

  private var key: String { target?.key ?? "" }
  private var settings: ModelGenerationSettings { post.generationSettings(forKey: key) }

  var body: some View {
    FlowAdvancedSection("Sampling parameters", subtitle: "Per model: values, thinking, answer length and long texts", initiallyExpanded: initiallyExpanded) {
      if let target {
        modelGroup(target)
        if settings.valueSet == .custom { customGroup }
        longTextGroup
        parametersGroup(target)
      } else {
        FlowNote("Install a model or load the model list of a server to set its values.")
      }
    }
    .onAppear(perform: loadTexts)
    .onChange(of: key) { _, _ in loadTexts() }
  }

  // MARK: Groups

  private func modelGroup(_ target: SamplingTarget) -> some View {
    FlowGroup {
      FlowPicker(
        selection: Binding(get: { key }, set: { saveTexts(); chosenKey = $0 }),
        options: targets.map { FlowOption($0.key, $0.title) }
      )
      .flowRow("Model", caption: "Each model keeps its own values.")
      FlowPicker(selection: Binding(get: { settings.valueSet }, set: { chooseValueSet($0, target) }), options: valueSetOptions(target))
        .flowRow("Values", caption: summary(target))
      FlowSegmented(selection: value(\.thinking), options: thinkingOptions(target))
        .flowRow("Thinking", caption: "Models that can think reason before they answer: slower, rarely better for dictation.")
      FlowPicker(selection: value(\.maxTokens), options: [FlowOption<Int?>(nil, "Automatic")] + [512, 1_024, 2_048, 4_096, 8_192].map {
        FlowOption<Int?>($0, String(localized: "\($0) tokens"))
      })
      .flowRow("Answer length limit", caption: "Automatic follows the length of the text.")
      FlowRow("Reset", caption: "Back to the defaults for this model.") {
        Button("Reset") {
          post.modelSettings[key] = nil
          loadTexts()
        }
        .buttonStyle(.flowCompact)
        .disabled(post.modelSettings[key] == nil)
      }
    }
  }

  private var customGroup: some View {
    FlowGroup("Custom values") {
      FlowSliderRow(title: "Temperature", caption: "0 always picks the most likely word.", valueText: Self.decimal(settings.temperature),
                    value: value(\.temperature), range: 0 ... 2, step: 0.05)
      FlowSliderRow(title: "Top P", valueText: Self.decimal(settings.topP), value: value(\.topP), range: 0 ... 1, step: 0.01)
      FlowStepperRow(title: "Top K", valueText: settings.topK == 0 ? "Off".uiLocalized : "\(settings.topK)", value: value(\.topK), range: 0 ... 200, step: 5)
      FlowSliderRow(title: "Min P", valueText: Self.decimal(settings.minP), value: value(\.minP), range: 0 ... 0.5, step: 0.01)
      FlowSliderRow(title: "Presence penalty", caption: "Against repeating itself; 0 is off.", valueText: Self.optionalText(settings.presencePenalty),
                    value: optional(\.presencePenalty, off: 0), range: 0 ... 2, step: 0.1)
      FlowSliderRow(title: "Frequency penalty", caption: "0 is off.", valueText: Self.optionalText(settings.frequencyPenalty),
                    value: optional(\.frequencyPenalty, off: 0), range: 0 ... 2, step: 0.1)
      FlowSliderRow(title: "Repetition penalty", caption: "1 is off.", valueText: Self.optionalText(settings.repetitionPenalty),
                    value: optional(\.repetitionPenalty, off: 1), range: 1 ... 1.5, step: 0.01)
      FlowPicker(selection: value(\.penaltyWindow), options: [256, 512, 1_024, 2_048, 4_096].map { FlowOption($0, String(localized: "\($0) tokens")) })
        .flowRow("Penalty window", caption: "How many of the last generated tokens the penalties look at.")
    }
  }

  /// How this model handles long texts; kept when the value set changes.
  private var longTextGroup: some View {
    FlowGroup("Long texts") {
      Toggle(isOn: value(\.splitLongTexts)) {
        FlowLabel("Split long texts", caption: "Off: every text goes through in one pass, for example with very small models.")
      }
      if settings.splitLongTexts {
        FlowPicker(selection: value(\.splitFromWords), options: [FlowOption<Int?>(nil, String(localized: "Automatic (\(SplitPlan.defaultSplitFromWords) words)"))]
          + [300, 450, 600, 900, 1_200, 2_000].map { FlowOption<Int?>($0, String(localized: "\($0) words")) })
          .flowRow("Split from", caption: "Shorter texts always go through in one pass. About 130 words are one minute of speech.")
        FlowSegmented(selection: value(\.sectionSize), options: SectionSize.allCases.map { FlowOption($0, $0.title) }, compact: true, width: 320)
          .flowRow("Section size", caption: "Automatic uses smaller sections for text without punctuation.")
      }
    }
  }

  private func parametersGroup(_ target: SamplingTarget) -> some View {
    FlowGroup {
      FlowRow("Template parameters", caption: "key=value, separated by commas; passed to the chat template.") {
        TextField("None", text: $templateText)
          .textFieldStyle(.plain)
          .multilineTextAlignment(.trailing)
          .frame(minWidth: 160, idealWidth: 240, maxWidth: 260)
          .onSubmit { value(\.templateKwargs).wrappedValue = ModelGenerationSettings.parsePairs(templateText) }
      }
      if target.isServer {
        FlowRow("Extra request fields", caption: "key=value, sent with every request to this model.") {
          TextField("None", text: $extraText)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 160, idealWidth: 240, maxWidth: 260)
            .onSubmit { value(\.extraParameters).wrappedValue = ModelGenerationSettings.parsePairs(extraText) }
        }
      }
    }
    .onDisappear(perform: saveTexts)
  }

  // MARK: Values

  private func value<Value>(_ keyPath: WritableKeyPath<ModelGenerationSettings, Value>) -> Binding<Value> {
    Binding(
      get: { settings[keyPath: keyPath] },
      set: { newValue in
        var updated = settings
        updated[keyPath: keyPath] = newValue
        post.modelSettings[key] = updated
      }
    )
  }

  /// A penalty slider where `off` stands for no penalty.
  private func optional(_ keyPath: WritableKeyPath<ModelGenerationSettings, Double?>, off: Double) -> Binding<Double> {
    Binding(
      get: { settings[keyPath: keyPath] ?? off },
      set: { newValue in value(keyPath).wrappedValue = abs(newValue - off) < 0.001 ? nil : newValue }
    )
  }

  private func chooseValueSet(_ valueSet: SamplingValueSet, _ target: SamplingTarget) {
    var updated = settings
    if valueSet == .custom {
      updated = updated.customized(family: target.family)
    } else {
      updated.valueSet = valueSet
    }
    post.modelSettings[key] = updated
  }

  private func valueSetOptions(_ target: SamplingTarget) -> [FlowOption<SamplingValueSet>] {
    var options: [FlowOption<SamplingValueSet>] = []
    if target.isServer { options.append(FlowOption(.serverDefault, "Server default")) }
    options.append(FlowOption(.appDefault, "App default"))
    if target.family != nil { options.append(FlowOption(.vendor, "Developer values")) }
    options.append(FlowOption(.custom, "Custom"))
    return options
  }

  private func thinkingOptions(_ target: SamplingTarget) -> [FlowOption<ThinkingChoice>] {
    (target.isServer ? [FlowOption(ThinkingChoice.serverDefault, "Server default", short: "Server")] : [])
      + [FlowOption(.off, "Off"), FlowOption(.on, "On")]
  }

  private func summary(_ target: SamplingTarget) -> String {
    switch settings.valueSet {
    case .serverDefault where target.isServer:
      return "The server's own values."
    case .vendor where target.family == nil:
      return "No developer values known; the app default is used."
    default:
      let resolved = settings.resolved(family: target.family, isServer: target.isServer)
      var parts = [String(localized: "Temperature \(Self.decimal(resolved.temperature))")]
      if resolved.topP < 1 { parts.append("Top P \(Self.decimal(resolved.topP))") }
      if resolved.topK > 0 { parts.append("Top K \(resolved.topK)") }
      if let presence = resolved.presencePenalty { parts.append(String(localized: "Presence \(Self.decimal(presence))")) }
      if let repetition = resolved.repetitionPenalty { parts.append(String(localized: "Repetition \(Self.decimal(repetition))")) }
      if let frequency = resolved.frequencyPenalty { parts.append(String(localized: "Frequency \(Self.decimal(frequency))")) }
      return parts.joined(separator: " · ")
    }
  }

  private func loadTexts() {
    templateText = ModelGenerationSettings.formatPairs(settings.templateKwargs)
    extraText = ModelGenerationSettings.formatPairs(settings.extraParameters)
  }

  private func saveTexts() {
    guard target != nil else { return }
    let template = ModelGenerationSettings.parsePairs(templateText)
    if template != settings.templateKwargs { value(\.templateKwargs).wrappedValue = template }
    let extra = ModelGenerationSettings.parsePairs(extraText)
    if target?.isServer == true, extra != settings.extraParameters { value(\.extraParameters).wrappedValue = extra }
  }

  static func decimal(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0 ... 2)))
  }

  static func optionalText(_ value: Double?) -> String {
    value.map(decimal) ?? "Off".uiLocalized
  }
}
