import Charts
import ComposableArchitecture
import HexCore
import SwiftUI

// MARK: - Activity

/// Overview → Activity, always visible below the controls: today's numbers, two
/// 14-day charts, the loaded models and the live system values. The numbers and
/// charts refresh when the page appears and when a dictation ends. The live part
/// samples on its own (`LiveSystemPanel`, only while a window is visible) without
/// rebuilding this card, so the idle app keeps zero wakeups.
struct OverviewActivityCard: View {
  @Bindable var store: StoreOf<AppFeature>
  @State private var selectedDay: String?
  @State private var selectedSpokenDay: String?
  @Environment(\.flowTheme) private var theme
  @Environment(\.colorScheme) private var colorScheme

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
        LiveSystemPanel(store: store)
          .padding(16)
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
      Label(title.uiLocalized, systemImage: symbol)
        .labelStyle(.titleAndIcon)
        .flowFont(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      Text(value)
        .flowFont(.title2, weight: .semibold)
        .monospacedDigit()
        .contentTransition(.numericText())
      if let caption {
        Text(caption.uiLocalized).flowFont(.caption2).foregroundStyle(.tertiary).lineLimit(1)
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
      Text(title.uiLocalized).flowFont(.callout, weight: .semibold)
      Text(detail.uiLocalized)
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

  /// Formatters are created once: the charts format every day label on each update.
  private static let dayParser: DateFormatter = {
    let parser = DateFormatter()
    parser.calendar = Calendar(identifier: .gregorian)
    parser.dateFormat = "yyyy-MM-dd"
    return parser
  }()

  private static let weekdayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("EEEEEE")
    return formatter
  }()

  private static func date(_ key: String) -> Date? {
    dayParser.date(from: key)
  }

  static func weekday(_ key: String) -> String {
    guard let date = date(key) else { return "" }
    return weekdayFormatter.string(from: date)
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

