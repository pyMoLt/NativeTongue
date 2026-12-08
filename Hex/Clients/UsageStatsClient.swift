import Dependencies
import DependenciesMacros
import Foundation
import HexCore

/// Local, content-free usage statistics (Overview → Activity). Only counts and
/// timings are stored, in `usage-stats.json` next to the settings; never text.
@DependencyClient
struct UsageStatsClient: Sendable {
  var snapshot: @Sendable () async -> UsageStats = { UsageStats() }
  var recordDictation: @Sendable (_ mode: DictationMode, _ words: Int, _ audioSeconds: Double) async -> Void = { _, _, _ in }
  var recordPolish: @Sendable () async -> Void = {}
  var recordRun: @Sendable (_ run: LastRunMetric) async -> Void = { _ in }
  var reset: @Sendable () async -> Void = {}
}

extension UsageStatsClient: DependencyKey {
  static var liveValue: Self {
    let store = UsageStatsStore(fileURL: URL.hexMigratedFileURL(named: "usage-stats.json"))
    return Self(
      snapshot: { await store.snapshot() },
      recordDictation: { await store.recordDictation(mode: $0, words: $1, audioSeconds: $2) },
      recordPolish: { await store.recordPolish() },
      recordRun: { await store.record(run: $0) },
      reset: { await store.reset() }
    )
  }

  /// Tests never touch the real statistics file.
  static var testValue: Self {
    Self(snapshot: { UsageStats() }, recordDictation: { _, _, _ in }, recordPolish: {}, recordRun: { _ in }, reset: {})
  }

  static var previewValue: Self { testValue }
}

extension DependencyValues {
  var usageStats: UsageStatsClient {
    get { self[UsageStatsClient.self] }
    set { self[UsageStatsClient.self] = newValue }
  }
}

/// Holds the statistics in memory and writes them a moment after the last change
/// (one write per burst; no timer while nothing changes).
actor UsageStatsStore {
  private let fileURL: URL
  private var stats: UsageStats?
  private var pendingWrite: Task<Void, Never>?
  private let writeDelay: Duration

  init(fileURL: URL, writeDelay: Duration = .seconds(2)) {
    self.fileURL = fileURL
    self.writeDelay = writeDelay
  }

  func snapshot() -> UsageStats { loaded() }

  func recordDictation(mode: DictationMode, words: Int, audioSeconds: Double) {
    var value = loaded()
    value.recordDictation(mode: mode, words: words, audioSeconds: audioSeconds)
    update(value)
  }

  func recordPolish() {
    var value = loaded()
    value.recordPolish()
    update(value)
  }

  func record(run: LastRunMetric) {
    var value = loaded()
    value.record(run: run)
    update(value)
  }

  func reset() {
    update(UsageStats())
  }

  /// Writes immediately (tests, app termination).
  func flush() {
    pendingWrite?.cancel()
    pendingWrite = nil
    write()
  }

  private func loaded() -> UsageStats {
    if let stats { return stats }
    let value = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(UsageStats.self, from: $0) } ?? UsageStats()
    stats = value
    return value
  }

  private func update(_ value: UsageStats) {
    stats = value
    pendingWrite?.cancel()
    let delay = writeDelay
    pendingWrite = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      await self?.write()
    }
  }

  private func write() {
    guard let stats, let data = try? JSONEncoder().encode(stats) else { return }
    try? data.write(to: fileURL, options: .atomic)
  }
}
