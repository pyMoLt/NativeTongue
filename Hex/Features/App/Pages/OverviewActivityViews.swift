import Charts
import ComposableArchitecture
import HexCore
import SwiftUI

// MARK: - Activity

/// Overview → Activity, always visible below the controls: today's numbers, two 14-day
/// charts and the last run (dictation or streaming, with its post-processing). The loaded
/// models are in the cards above. Refreshes when the page appears and when a dictation ends.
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
        if let run = activity.stats.lastRun {
          Divider().opacity(0.45)
          lastRunBlock(run)
            .padding(16)
        }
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
          caption: String(localized: "\(Self.duration(activity.stats.allTime.audioSeconds)) spoken"))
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
      chartTitle("Dictations", detail: selected.map { String(localized: "\(Self.dayLabel($0.dateKey)): \($0.normalCount) normal · \($0.literalCount) literal · \($0.streamingCount) streaming") }
        ?? String(localized: "Last \(Self.chartDays) days by mode"))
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
      chartTitle("Spoken time", detail: selected.map { String(localized: "\(Self.dayLabel($0.dateKey)): \(Self.duration($0.audioSeconds)) · \($0.wordCount.formatted()) words") }
        ?? String(localized: "Minutes per day, last \(Self.chartDays) days"))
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

  // MARK: Last run

  /// The most recent dictation or streaming session: how much was spoken, how fast it was
  /// recognised and, for a dictation, how long post-processing took. Numbers only.
  private func lastRunBlock(_ run: LastRunMetric) -> some View {
    let isStreaming = run.kind == .streaming
    let post = activity.stats.postProcessing(of: run)
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: isStreaming ? "dot.radiowaves.left.and.right" : "waveform")
          .foregroundStyle(theme.accent)
        Text(isStreaming ? "Last streaming" : "Last dictation")
          .flowFont(.callout, weight: .semibold)
        Text(Self.asrName(run.modelName).components(separatedBy: " · ").first ?? run.modelName)
          .flowFont(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Spacer(minLength: 8)
        Text(run.timestamp.formatted(.relative(presentation: .named)))
          .flowFont(.caption)
          .foregroundStyle(.tertiary)
      }
      HStack(alignment: .top, spacing: 10) {
        if isStreaming {
          runFigure("Words", (run.words ?? 0).formatted(), symbol: "text.word.spacing")
          runFigure("Duration", Self.clock(run.audioSeconds ?? run.elapsedSeconds), symbol: "clock")
          if let words = run.words, run.elapsedSeconds > 0 {
            runFigure("Words per second", Self.decimal(Double(words) / run.elapsedSeconds), symbol: "speedometer")
          }
        } else {
          runFigure("Audio", Self.clock(run.audioSeconds ?? 0), symbol: "waveform")
          runFigure("Recognised in", "\(Self.decimal(run.elapsedSeconds)) s", symbol: "clock")
          if let factor = run.realtimeFactor {
            runFigure("Real time", String(format: String(localized: "%.0f×"), factor), symbol: "speedometer")
          }
        }
      }
      if let post {
        HStack(spacing: 6) {
          Image(systemName: "sparkles").foregroundStyle(theme.accent)
          Text(Self.postProcessingLine(post, settings: store.hexSettings.postProcessing))
            .flowFont(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
      }
    }
  }

  private func runFigure(_ title: String, _ value: String, symbol: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Label(title.uiLocalized, systemImage: symbol)
        .flowFont(.caption)
        .foregroundStyle(.secondary)
      Text(value)
        .flowFont(.title3, weight: .semibold, monospacedDigit: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  static func postProcessingLine(_ run: LastRunMetric, settings: PostProcessingSettings) -> String {
    let name = llmName(run.modelName, settings).components(separatedBy: " · ").first ?? run.modelName
    let seconds = "\(decimal(run.elapsedSeconds)) s"
    if let words = run.words {
      return String(localized: "Post-processing · \(name) · \(words) words · \(seconds)")
    }
    return String(localized: "Post-processing · \(name) · \(seconds)")
  }

  /// One decimal in the user's number format (0.6 or 0,6).
  static func decimal(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1)))
  }

  /// 0:42 or 2:10 (minutes:seconds), 1:02:03 from an hour on.
  static func clock(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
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

