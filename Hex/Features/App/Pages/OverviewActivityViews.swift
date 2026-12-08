import Charts
import ComposableArchitecture
import HexCore
import SwiftUI

// MARK: - Activity

/// Overview → Activity, always visible below the controls: today's numbers, two
/// 14-day charts and the loaded models. Nothing here polls: the data refreshes
/// when the page appears and when a dictation ends. Only the optional "Live
/// system" part samples the process (every 2 s, only while it is open and the
/// page is on screen), so the idle app keeps zero wakeups.
struct OverviewActivityCard: View {
  @Bindable var store: StoreOf<AppFeature>
  @State private var showsLiveSystem: Bool
  @State private var sampler = ProcessMetricsSampler()
  @State private var samples: [LiveSample] = []
  @State private var selectedDay: String?
  @State private var selectedSpokenDay: String?
  @Environment(\.flowTheme) private var theme
  @Environment(\.colorScheme) private var colorScheme

  /// Snapshot tests open the live part.
  init(store: StoreOf<AppFeature>, initiallyExpanded: Bool = false) {
    self.store = store
    _showsLiveSystem = State(initialValue: initiallyExpanded)
  }

  private var activity: AppFeature.ActivityStatus { store.activity }
  private static let chartDays = 14

  var body: some View {
    FlowGroup("Activity", grouped: false) {
      VStack(alignment: .leading, spacing: 0) {
        kpiRow
          .padding(16)
        Divider().opacity(0.45)
        charts
          .padding(16)
        Divider().opacity(0.45)
        modelsBlock
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        Divider().opacity(0.45)
        liveSystem
      }
      .flowCard()
    }
    .task { store.send(.refreshActivity) }
    .onChange(of: store.transcription.isTranscribing) { _, running in
      if !running { store.send(.refreshActivity) }
    }
    .onChange(of: store.transcription.isStreaming) { _, running in
      if !running { store.send(.refreshActivity) }
    }
    .task(id: showsLiveSystem) {
      guard showsLiveSystem else {
        samples = []
        return
      }
      while !Task.isCancelled {
        if let metrics = sampler.sample() {
          samples.append(LiveSample(date: Date(), metrics: metrics))
          if samples.count > 60 { samples.removeFirst(samples.count - 60) }
        }
        store.send(.refreshActivity)
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
      }
    }
  }

  // MARK: Numbers

  private var kpiRow: some View {
    let today = activity.stats.bucket()
    return HStack(alignment: .top, spacing: 10) {
      kpi("Dictations today", "\(today.dictationCount)", symbol: "mic")
      kpi("Words today", today.wordCount.formatted(), symbol: "text.word.spacing")
      kpi("Spoken today", Self.duration(today.audioSeconds), symbol: "waveform")
      kpi("All time", activity.stats.allTime.dictationCount.formatted(), symbol: "sum",
          caption: "\(Self.duration(activity.stats.allTime.audioSeconds)) spoken")
    }
  }

  private func kpi(_ title: String, _ value: String, symbol: String, caption: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Label(title, systemImage: symbol)
        .labelStyle(.titleAndIcon)
        .flowFont(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      Text(value)
        .flowFont(.title2, weight: .semibold)
        .monospacedDigit()
        .contentTransition(.numericText())
      if let caption {
        Text(caption).flowFont(.caption2).foregroundStyle(.tertiary).lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  // MARK: Charts

  private struct ModePoint: Identifiable {
    let day: String
    let mode: String
    let count: Int
    var id: String { day + mode }
  }

  private static let modes = ["Normal", "Literal", "Streaming"]

  /// Categorical slots 1–3 of the validated chart palette (blue, orange, aqua), stepped per appearance.
  private var modeColors: [Color] {
    colorScheme == .dark
      ? [Color(hex: 0x338CED), Color(hex: 0xE76624), Color(hex: 0x00A888)]
      : [Color(hex: 0x257DE0), Color(hex: 0xF47230), Color(hex: 0x00B894)]
  }

  private var charts: some View {
    let days = activity.stats.recentDays(Self.chartDays)
    return HStack(alignment: .top, spacing: 18) {
      dictationChart(days)
        .frame(maxWidth: .infinity)
      spokenChart(days)
        .frame(maxWidth: .infinity)
    }
  }

  private func dictationChart(_ days: [DailyUsageBucket]) -> some View {
    let points = days.flatMap { day in
      [
        ModePoint(day: day.dateKey, mode: "Normal", count: day.normalCount),
        ModePoint(day: day.dateKey, mode: "Literal", count: day.literalCount),
        ModePoint(day: day.dateKey, mode: "Streaming", count: day.streamingCount),
      ]
    }
    let selected = selectedDay.flatMap { key in days.first { $0.dateKey == key } }
    return VStack(alignment: .leading, spacing: 6) {
      chartTitle("Dictations", detail: selected.map { "\(Self.dayLabel($0.dateKey)): \($0.normalCount) normal · \($0.literalCount) literal · \($0.streamingCount) streaming" }
        ?? "Last \(Self.chartDays) days by mode")
      Chart(points) { point in
        BarMark(
          x: .value("Day", point.day),
          y: .value("Dictations", point.count),
          width: .ratio(0.62)
        )
        .foregroundStyle(by: .value("Mode", point.mode))
        .cornerRadius(3)
        .opacity(selectedDay == nil || selectedDay == point.day ? 1 : 0.35)
      }
      .chartForegroundStyleScale(domain: Self.modes, range: modeColors)
      .chartLegend(position: .top, alignment: .leading, spacing: 6)
      .chartXSelection(value: $selectedDay)
      .chartXAxis { dayAxis(days) }
      .chartYAxis { quietYAxis() }
      .frame(height: 132)
      .accessibilityLabel("Dictations over the last \(Self.chartDays) days, by mode")
    }
  }

  private func spokenChart(_ days: [DailyUsageBucket]) -> some View {
    let selected = selectedSpokenDay.flatMap { key in days.first { $0.dateKey == key } }
    let color = modeColors[0]
    return VStack(alignment: .leading, spacing: 6) {
      chartTitle("Spoken time", detail: selected.map { "\(Self.dayLabel($0.dateKey)): \(Self.duration($0.audioSeconds)) · \($0.wordCount.formatted()) words" }
        ?? "Minutes per day, last \(Self.chartDays) days")
      Chart {
        ForEach(days, id: \.dateKey) { day in
          AreaMark(x: .value("Day", day.dateKey), y: .value("Minutes", day.audioSeconds / 60))
            .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            .interpolationMethod(.linear)
          LineMark(x: .value("Day", day.dateKey), y: .value("Minutes", day.audioSeconds / 60))
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            .interpolationMethod(.linear)
        }
        if let selected {
          RuleMark(x: .value("Day", selected.dateKey))
            .foregroundStyle(Color.secondary.opacity(0.35))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
          PointMark(x: .value("Day", selected.dateKey), y: .value("Minutes", selected.audioSeconds / 60))
            .foregroundStyle(color)
            .symbolSize(64)
        }
      }
      .chartXSelection(value: $selectedSpokenDay)
      .chartXAxis { dayAxis(days) }
      .chartYAxis { quietYAxis() }
      // Same top inset as the legend of the other chart, so both plots line up.
      .padding(.top, 22)
      .frame(height: 132)
      .accessibilityLabel("Spoken minutes per day over the last \(Self.chartDays) days")
    }
  }

  private func chartTitle(_ title: String, detail: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(title).flowFont(.callout, weight: .semibold)
      Text(detail)
        .flowFont(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .monospacedDigit()
    }
  }

  private func dayAxis(_ days: [DailyUsageBucket]) -> some AxisContent {
    let labelled = Set(days.enumerated().filter { $0.offset % 2 == (days.count - 1) % 2 }.map(\.element.dateKey))
    return AxisMarks(values: days.map(\.dateKey)) { value in
      if let key = value.as(String.self), labelled.contains(key) {
        AxisValueLabel(Self.weekday(key))
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
    }
  }

  private func quietYAxis() -> some AxisContent {
    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
      AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
        .foregroundStyle(Color.primary.opacity(0.08))
      AxisValueLabel()
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
  }

  // MARK: Models

  private var modelsBlock: some View {
    VStack(alignment: .leading, spacing: 8) {
      modelRow(
        kind: "Speech model",
        symbol: "waveform",
        snapshot: activity.asr,
        name: activity.asr.modelID.map(Self.asrName),
        unload: { store.send(.unloadModel) }
      )
      modelRow(
        kind: "AI model",
        symbol: "sparkles",
        snapshot: activity.llm,
        name: activity.llm.modelID.map { Self.llmName($0, store.hexSettings.postProcessing) },
        unload: { store.send(.unloadLanguageModel) }
      )
      if let run = activity.stats.lastASRRun, let factor = run.realtimeFactor {
        HStack(spacing: 10) {
          Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary).frame(width: 18)
          Text("Last dictation: \(Self.asrName(run.modelName)) · \(String(format: "%.1f s", run.elapsedSeconds)) · \(String(format: "%.0f× real time", factor))")
            .flowFont(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
      }
    }
  }

  private func modelRow(kind: String, symbol: String, snapshot: ModelHostSnapshot, name: String?, unload: @escaping () -> Void) -> some View {
    HStack(spacing: 10) {
      Image(systemName: symbol)
        .foregroundStyle(name == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(theme.accent))
        .frame(width: 18)
      VStack(alignment: .leading, spacing: 1) {
        Text(name ?? "\(kind): not loaded")
          .flowFont(.callout, weight: name == nil ? .regular : .medium)
          .foregroundStyle(name == nil ? .secondary : .primary)
        if name != nil {
          HStack(spacing: 4) {
            if let loadedAt = snapshot.loadedAt {
              Text("Loaded \(loadedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
            }
            if let deadline = snapshot.idleUnloadDeadline, deadline > Date() {
              Text("· unloads in")
              Text(deadline, style: .timer).monospacedDigit()
            } else if snapshot.idleUnloadDeadline == nil {
              Text("· stays loaded")
            }
          }
          .flowFont(.caption)
          .foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 8)
      if name != nil {
        Button(action: unload) {
          Label("Unload", systemImage: "eject")
        }
        .buttonStyle(.flowQuiet)
        .help("Free the memory now; the model reloads when needed")
      }
    }
  }

  // MARK: Live system

  private struct LiveSample: Identifiable {
    let date: Date
    let metrics: ProcessMetrics
    var id: Date { date }
  }

  private var liveSystem: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(theme.animation(.smooth(duration: 0.22))) { showsLiveSystem.toggle() }
      } label: {
        HStack(spacing: 10) {
          Image(systemName: "cpu")
            .foregroundStyle(showsLiveSystem ? theme.accent : .secondary)
            .frame(width: 18)
          Text("Live system")
            .flowFont(.callout, weight: .medium)
            .foregroundStyle(.primary)
          Spacer(minLength: 8)
          Text(liveSummary)
            .flowFont(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .monospacedDigit()
          Image(systemName: "chevron.right")
            .flowFont(.caption, weight: .semibold)
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(showsLiveSystem ? 90 : 0))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(showsLiveSystem ? "Hide live system values" : "Show live system values")

      if showsLiveSystem {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .top, spacing: 18) {
            sparkline("App memory", unit: "MB", color: modeColors[0]) { $0.physFootprintMB }
            sparkline("App CPU", unit: "%", color: modeColors[2]) { $0.cpuPercent ?? 0 }
          }
          if let last = samples.last?.metrics {
            Text(systemLine(last))
              .flowFont(.caption)
              .foregroundStyle(.secondary)
              .monospacedDigit()
          }
          Text("Measured every 2 seconds only while this section is open. Counts and durations stay on this Mac; no text is stored.")
            .flowFont(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .transition(.opacity)
      }
    }
  }

  private var liveSummary: String {
    guard showsLiveSystem, let last = samples.last?.metrics else {
      return store.isOnACPower ? "Power adapter" : "Battery"
    }
    return "\(Self.megabytes(last.physFootprintMB)) · CPU \(String(format: "%.1f", last.cpuPercent ?? 0)) %"
  }

  private func sparkline(_ title: String, unit: String, color: Color, value: @escaping (ProcessMetrics) -> Double) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline) {
        Text(title).flowFont(.caption, weight: .medium).foregroundStyle(.secondary)
        Spacer()
        if let last = samples.last?.metrics {
          Text(String(format: unit == "%" ? "%.1f %@" : "%.0f %@", value(last), unit))
            .flowFont(.caption, weight: .semibold)
            .monospacedDigit()
        }
      }
      Chart(samples) { sample in
        AreaMark(x: .value("Time", sample.date), y: .value(title, value(sample.metrics)))
          .foregroundStyle(LinearGradient(colors: [color.opacity(0.25), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
        LineMark(x: .value("Time", sample.date), y: .value(title, value(sample.metrics)))
          .foregroundStyle(color)
          .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
      }
      .chartXAxis(.hidden)
      .chartYAxis { quietYAxis() }
      .frame(height: 56)
    }
    .frame(maxWidth: .infinity)
  }

  private func systemLine(_ m: ProcessMetrics) -> String {
    var parts: [String] = []
    if m.mlxActiveMB > 1 || m.mlxPeakMB > 1 {
      parts.append("MLX \(Self.megabytes(m.mlxActiveMB)) (peak \(Self.megabytes(m.mlxPeakMB)))")
    }
    if let wakeups = m.idleWakeupsPerMinute { parts.append(String(format: "%.0f wakeups/min", wakeups)) }
    parts.append(m.isOnACPower ? "Power adapter" : "Battery")
    parts.append("Thermal: \(Self.thermal(m.thermalState))")
    return parts.joined(separator: " · ")
  }

  // MARK: Formatting

  static func asrName(_ id: String) -> String {
    (try? LocalASRModelCatalog.descriptor(named: id))?.displayName ?? id
  }

  static func llmName(_ id: String, _ settings: PostProcessingSettings) -> String {
    LLMModelCatalog.descriptor(id: id, settings: settings)?.displayName ?? id
  }

  static func duration(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    if total < 60 { return "\(total) s" }
    if total < 3600 { return "\(total / 60) min" }
    return String(format: "%.1f h", Double(total) / 3600)
  }

  static func megabytes(_ value: Double) -> String {
    value >= 1024 ? String(format: "%.1f GB", value / 1024) : String(format: "%.0f MB", value)
  }

  private static func date(_ key: String) -> Date? {
    let parser = DateFormatter()
    parser.calendar = Calendar(identifier: .gregorian)
    parser.dateFormat = "yyyy-MM-dd"
    return parser.date(from: key)
  }

  static func weekday(_ key: String) -> String {
    guard let date = date(key) else { return "" }
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("EEEEEE")
    return formatter.string(from: date)
  }

  static func dayLabel(_ key: String) -> String {
    guard let date = date(key) else { return key }
    if Calendar.current.isDateInToday(date) { return "Today" }
    if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
    return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
  }

  static func thermal(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: "normal"
    case .fair: "fair"
    case .serious: "serious"
    case .critical: "critical"
    @unknown default: "unknown"
    }
  }
}

private extension Color {
  init(hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255
    )
  }
}

// MARK: - Acceleration

/// Overview → Advanced · Acceleration. Every control writes `HexSettings.performance`.
struct OverviewAccelerationSection: View {
  @Bindable var store: StoreOf<AppFeature>

  private var performance: PerformanceSettings { store.hexSettings.performance }

  private func binding<Value>(_ keyPath: WritableKeyPath<PerformanceSettings, Value>) -> Binding<Value> {
    Binding(
      get: { store.hexSettings.performance[keyPath: keyPath] },
      set: { value in store.$hexSettings.withLock { $0.performance[keyPath: keyPath] = value } }
    )
  }

  var body: some View {
    FlowAdvancedSection("Advanced · Acceleration", subtitle: "Fine-tune speed against memory and power") {
      FlowGroup("AI post-processing") {
        FlowSegmented(
          selection: binding(\.llmOverride),
          options: LLMPerformanceOverride.allCases.map { FlowOption($0, $0.displayName) }
        )
        .flowRow("AI performance", caption: "Follow the Performance setting or choose separately.")

        Toggle(isOn: binding(\.llmPromptKVCache)) {
          FlowLabel("Reuse system-prompt cache", caption: "Keeps the style instructions prepared between dictations for a faster first word.")
        }

        Toggle(isOn: binding(\.llmFastDecode)) {
          FlowLabel("Fast editing decode", caption: "Max speed only: predicts unchanged words from your dictation for faster clean-up; no extra memory.")
        }

        FlowPicker(
          selection: binding(\.llmPrefillStepSize),
          options: PerformanceSettings.prefillStepSizes.map { FlowOption($0, $0 == 0 ? "Auto" : "\($0)") }
        )
        .flowRow("Prefill step size", caption: "Tokens read per step. Auto (512) was fastest for dictations; larger steps use more memory.")

        FlowSegmented(
          selection: binding(\.llmQuantizedKVCache),
          options: [
            FlowOption(TriStatePreference.automatic, "Auto"),
            FlowOption(.enabled, "8-bit"),
            FlowOption(.disabled, "FP16"),
          ]
        )
        .flowRow("KV cache precision", caption: "Auto keeps full precision. 8-bit is slower and only saves memory on very long texts.")
      }

      FlowGroup("Speech recognition") {
        FlowPicker(
          selection: binding(\.asrParallelWorkers),
          options: WorkerCountPreference.allCases.map { FlowOption($0, $0.displayName) }
        )
        .flowRow("Parallel workers", caption: "For long recordings and files with Whisper, Parakeet and Cohere.")

        FlowSegmented(
          selection: binding(\.whisperGPUMel),
          options: [
            FlowOption(TriStatePreference.automatic, "Auto"),
            FlowOption(.enabled, "On"),
            FlowOption(.disabled, "Off"),
          ]
        )
        .flowRow("Whisper audio features on GPU", caption: "Auto keeps them on the CPU; the GPU is rarely faster.")

        Toggle(isOn: binding(\.cohereFastDecode)) {
          FlowLabel("Fast decode (MLX)", caption: "Max speed only: Cohere and Whisper MLX prepare the next word while the current one is read; no extra memory.")
        }
      }
    }
  }
}
