import Darwin
import Foundation
import Qwen3ASR

/// One reading of the app process (Overview → Activity, expanded only).
struct ProcessMetrics: Equatable, Sendable {
  var physFootprintMB: Double
  /// CPU use since the previous reading, 100 % = one core.
  var cpuPercent: Double?
  var idleWakeupsPerMinute: Double?
  var thermalState: ProcessInfo.ThermalState
  var mlxActiveMB: Double
  var mlxPeakMB: Double
  var isOnACPower: Bool
}

/// Reads public per-process counters (`proc_pid_rusage`). Holds the previous
/// reading so CPU and wakeups are rates. Not a timer: the Activity card calls
/// `sample()` from a view task that exists only while the card is expanded.
struct ProcessMetricsSampler {
  private var previous: (time: UInt64, cpu: UInt64, wakeups: UInt64)?

  mutating func sample() -> ProcessMetrics? {
    var info = rusage_info_v6()
    let status = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
      }
    }
    guard status == 0 else { return nil }
    let now = DispatchTime.now().uptimeNanoseconds
    let cpu = Self.nanoseconds(fromMachTime: info.ri_user_time + info.ri_system_time)
    let wakeups = info.ri_pkg_idle_wkups
    var cpuPercent: Double?
    var wakeupsPerMinute: Double?
    if let previous, now > previous.time {
      let wall = Double(now - previous.time)
      cpuPercent = Double(cpu &- previous.cpu) / wall * 100
      wakeupsPerMinute = Double(wakeups &- previous.wakeups) / (wall / 1e9) * 60
    }
    previous = (now, cpu, wakeups)
    let usage = MLXMemoryControl.usage()
    return ProcessMetrics(
      physFootprintMB: Double(info.ri_phys_footprint) / 1_048_576,
      cpuPercent: cpuPercent,
      idleWakeupsPerMinute: wakeupsPerMinute,
      thermalState: ProcessInfo.processInfo.thermalState,
      mlxActiveMB: Double(usage.active) / 1_048_576,
      mlxPeakMB: Double(MLXMemoryControl.peakBytes) / 1_048_576,
      isOnACPower: PowerSourceMonitor.shared.isOnACPower
    )
  }

  /// `ri_user_time`/`ri_system_time` are mach absolute time units on Apple Silicon.
  private static func nanoseconds(fromMachTime value: UInt64) -> UInt64 {
    var timebase = mach_timebase_info_data_t()
    mach_timebase_info(&timebase)
    guard timebase.denom != 0 else { return value }
    return value &* UInt64(timebase.numer) / UInt64(timebase.denom)
  }
}
