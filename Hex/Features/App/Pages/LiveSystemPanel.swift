import AppKit
import ComposableArchitecture
import HexCore
import SwiftUI

/// Live values of the app: memory, CPU, GPU and estimated power, as a timeline or as gauges.
///
/// Samples once a second only while a window of the app is visible; while every window is
/// hidden or covered it waits for the next visibility change instead of polling, so the idle
/// app keeps zero wakeups. Drawing uses `Canvas` (no chart layout per tick) and the panel owns
/// its samples, so the surrounding card is not rebuilt.
struct LiveSystemPanel: View {
  @Bindable var store: StoreOf<AppFeature>
  /// Compact form for the top of the Performance page.
  var compact = false
  @State private var sampler = ProcessMetricsSampler()
  @State private var samples: [Sample] = []
  @State private var gpuPeakWatts = 0.0
  @Environment(\.flowTheme) private var theme

  struct Sample: Identifiable, Equatable {
    let date: Date
    let metrics: ProcessMetrics
    var id: Date { date }
  }

  private static let window = 60

  private var style: LiveSystemStyle { store.hexSettings.performance.liveSystemStyle }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      header
      if samples.count < 2 {
        Text("Measuring…").flowFont(.caption).foregroundStyle(.tertiary)
      }
      if style == .gauges {
        gauges
      } else {
        timelines
      }
      if !compact, let last = samples.last?.metrics {
        Text(systemLine(last))
          .flowFont(.caption)
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }
      if !compact {
        Text("Measured every second while a NativeTongue window is visible. Only numbers, no text.")
          .flowFont(.caption2)
          .foregroundStyle(.tertiary)
      }
    }
    .task { await sampleWhileVisible() }
  }

  // MARK: Header

  private var header: some View {
    HStack(spacing: 10) {
      Image(systemName: "cpu").foregroundStyle(theme.accent).frame(width: 18)
      Text("Live system").flowFont(.callout, weight: .medium)
      Spacer(minLength: 8)
      if gpuPeakWatts > 0 {
        Button {
          gpuPeakWatts = samples.last?.metrics.gpuWatts ?? 0
        } label: {
          Text("GPU peak \(Self.watts(gpuPeakWatts))")
            .flowFont(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("Highest GPU power since this view opened. Click to reset.")
      }
      FlowSegmented(
        selection: Binding(
          get: { style },
          set: { value in store.$hexSettings.withLock { $0.performance.liveSystemStyle = value } }
        ),
        options: [FlowOption(LiveSystemStyle.timeline, "Timeline"), FlowOption(.gauges, "Gauges")],
        width: 170
      )
    }
  }

  // MARK: Timeline

  private var timelines: some View {
    let columns = compact ? 4 : 2
    return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: columns), alignment: .leading, spacing: 12) {
      ForEach(Metric.allCases, id: \.self) { metric in
        sparkline(metric)
      }
    }
  }

  private func sparkline(_ metric: Metric) -> some View {
    let values = samples.map { metric.value($0.metrics) ?? 0 }
    let scale = metric.scale(values, memoryClassGB: memoryClassGB)
    let color = metric.color(theme)
    return VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline) {
        Text(metric.title.uiLocalized).flowFont(.caption, weight: .medium).foregroundStyle(.secondary)
        Spacer()
        Text(samples.last.flatMap { metric.value($0.metrics) }.map(metric.format) ?? "–")
          .flowFont(.caption, weight: .semibold)
          .monospacedDigit()
      }
      Canvas { context, size in
        guard values.count > 1 else { return }
        let step = size.width / CGFloat(Self.window - 1)
        let offset = CGFloat(Self.window - values.count) * step
        var line = Path()
        for (index, value) in values.enumerated() {
          let point = CGPoint(x: offset + CGFloat(index) * step, y: size.height * (1 - CGFloat(min(1, value / scale))))
          index == 0 ? line.move(to: point) : line.addLine(to: point)
        }
        var area = line
        area.addLine(to: CGPoint(x: offset + CGFloat(values.count - 1) * step, y: size.height))
        area.addLine(to: CGPoint(x: offset, y: size.height))
        area.closeSubpath()
        context.fill(area, with: .linearGradient(
          Gradient(colors: [color.opacity(0.25), color.opacity(0.02)]),
          startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      }
      .frame(height: compact ? 34 : 48)
      .overlay(alignment: .topTrailing) {
        Text(metric.format(scale)).flowFont(.caption2).foregroundStyle(.tertiary).monospacedDigit()
      }
      .accessibilityLabel("\(metric.title), scale up to \(metric.format(scale))")
    }
  }

  // MARK: Gauges

  private var gauges: some View {
    HStack(alignment: .top, spacing: 14) {
      ForEach(Metric.allCases, id: \.self) { metric in
        let value = samples.last.flatMap { metric.value($0.metrics) }
        let scale = metric.gaugeMaximum(memoryClassGB: memoryClassGB, peak: samples.compactMap { metric.value($0.metrics) }.max() ?? 0)
        VStack(spacing: 4) {
          Gauge(value: min(value ?? 0, scale), in: 0 ... scale) {
            EmptyView()
          } currentValueLabel: {
            Text(value.map(metric.format) ?? "–").monospacedDigit()
          }
          .gaugeStyle(.accessoryCircular)
          .tint(metric.color(theme))
          .scaleEffect(compact ? 0.9 : 1.1)
          .frame(width: compact ? 52 : 64, height: compact ? 52 : 64)
          Text(metric.title.uiLocalized).flowFont(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
      }
    }
  }

  // MARK: Sampling

  private func sampleWhileVisible() async {
    while !Task.isCancelled {
      if !Self.anyWindowVisible() {
        await Self.waitForVisibilityChange()
        continue
      }
      if let metrics = sampler.sample() {
        samples.append(Sample(date: Date(), metrics: metrics))
        if samples.count > Self.window { samples.removeFirst(samples.count - Self.window) }
        if let watts = metrics.gpuWatts, watts > gpuPeakWatts { gpuPeakWatts = watts }
      }
      do { try await Task.sleep(for: .seconds(1)) } catch { return }
    }
  }

  @MainActor
  private static func anyWindowVisible() -> Bool {
    NSApp.map { $0.occlusionState.contains(.visible) } ?? true
  }

  /// Suspends until the app's windows change visibility (no timer while hidden).
  private static func waitForVisibilityChange() async {
    for await _ in NotificationCenter.default.notifications(named: NSApplication.didChangeOcclusionStateNotification) {
      return
    }
  }

  private var memoryClassGB: Int {
    store.performanceEnvironment.memoryClassGB(override: store.hexSettings.performance.memoryClassOverride)
  }

  private func systemLine(_ m: ProcessMetrics) -> String {
    var parts: [String] = []
    if m.mlxActiveMB > 1 || m.mlxPeakMB > 1 {
      parts.append("MLX \(Self.megabytes(m.mlxActiveMB)) (peak \(Self.megabytes(m.mlxPeakMB)))")
    }
    if let system = m.systemWatts { parts.append("Mac \(Self.watts(system))") }
    if let wakeups = m.idleWakeupsPerMinute { parts.append(String(format: "%.0f wakeups/min", wakeups)) }
    parts.append(m.isOnACPower ? "Power adapter" : "Battery")
    parts.append("Thermal: \(Self.thermal(m.thermalState))")
    switch GPUPowerTargetController.shared.status {
    case let .active(milliwatts): parts.append("Power limit \(milliwatts / 1000) W active")
    case .notHolding: parts.append("Power limit not holding")
    case .idle, .unsupported: break
    }
    return parts.joined(separator: " · ")
  }

  // MARK: Formatting

  static func megabytes(_ value: Double) -> String {
    value >= 1024 ? String(format: "%.1f GB", value / 1024) : String(format: "%.0f MB", value)
  }

  static func watts(_ value: Double) -> String {
    value < 10 ? String(format: "%.1f W", value) : String(format: "%.0f W", value)
  }

  static func thermal(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: "normal"
    case .fair: "warm"
    case .serious: "hot"
    case .critical: "critical"
    @unknown default: "normal"
    }
  }
}

/// The four live values and how each is scaled.
private enum Metric: CaseIterable {
  case memory, cpu, gpu, power

  var title: String {
    switch self {
    case .memory: "App memory"
    case .cpu: "App CPU"
    case .gpu: "GPU"
    case .power: "App power"
    }
  }

  func value(_ m: ProcessMetrics) -> Double? {
    switch self {
    case .memory: m.physFootprintMB
    case .cpu: m.cpuPercent
    case .gpu: m.gpuWatts
    case .power: m.appWatts
    }
  }

  func format(_ value: Double) -> String {
    switch self {
    case .memory: LiveSystemPanel.megabytes(value)
    case .cpu: String(format: "%.1f %%", value)
    case .gpu, .power: LiveSystemPanel.watts(value)
    }
  }

  func color(_ theme: FlowTheme) -> Color {
    switch self {
    case .memory: .blue
    case .cpu: .teal
    case .gpu: .orange
    case .power: theme.accent
    }
  }

  /// Timeline scale: the next round value above the highest sample plus 25 % headroom,
  /// with a floor, so a flat line sits in the middle instead of at the top edge.
  func scale(_ values: [Double], memoryClassGB: Int) -> Double {
    let top = (values.max() ?? 0) * 1.25
    let floor: Double = switch self {
    case .memory: 256
    case .cpu: 10
    case .gpu, .power: 5
    }
    return Self.niceCeiling(max(top, floor))
  }

  /// Gauge maximum: installed memory class, all cores, or for power at least 30 W and the
  /// recent peak with headroom (GPUs range from a few watts to far above 60 W).
  func gaugeMaximum(memoryClassGB: Int, peak: Double) -> Double {
    switch self {
    case .memory: Double(memoryClassGB) * 1024
    case .cpu: Double(ProcessInfo.processInfo.activeProcessorCount) * 100
    case .gpu, .power: Self.niceCeiling(max(30, peak * 1.25))
    }
  }

  static func niceCeiling(_ value: Double) -> Double {
    guard value > 0 else { return 1 }
    let magnitude = pow(10, floor(log10(value)))
    for step in [1.0, 2.0, 2.5, 5.0, 10.0] where step * magnitude >= value {
      return step * magnitude
    }
    return 10 * magnitude
  }
}
