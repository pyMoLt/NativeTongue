import Darwin
import Foundation
import IOKit
import Qwen3ASR

/// One reading of the app process (live system values on Overview and Performance).
struct ProcessMetrics: Equatable, Sendable {
  var physFootprintMB: Double
  /// CPU use since the previous reading, 100 % = one core.
  var cpuPercent: Double?
  /// CPU power of this process since the previous reading (kernel energy model).
  var cpuWatts: Double?
  /// Share of time the GPU worked for this process since the previous reading (0–100).
  var gpuPercent: Double?
  /// Whole-GPU power reported by the GPU driver (all apps, filtered).
  var gpuWatts: Double?
  /// Whole-Mac power on Macs with a battery.
  var systemWatts: Double?
  var idleWakeupsPerMinute: Double?
  var thermalState: ProcessInfo.ThermalState
  var mlxActiveMB: Double
  var mlxPeakMB: Double
  var isOnACPower: Bool

  /// Estimated power of this app: CPU plus its share of the GPU.
  var appWatts: Double? {
    guard let cpuWatts else { return nil }
    guard let gpuPercent, let gpuWatts else { return cpuWatts }
    return cpuWatts + gpuWatts * min(1, gpuPercent / 100)
  }
}

/// Reads public per-process counters (`proc_pid_rusage`) and the GPU driver's per-client and
/// power readings. Holds the previous reading so CPU, energy, GPU time and wakeups are rates.
/// Not a timer: the live system view calls `sample()` from a task that exists only while it is visible.
struct ProcessMetricsSampler {
  private var previous: (time: UInt64, cpu: UInt64, energy: UInt64, gpu: UInt64?, wakeups: UInt64)?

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
    let energy = info.ri_energy_nj
    let gpu = GPUReadings.busyNanoseconds(pid: getpid())
    let wakeups = info.ri_pkg_idle_wkups
    var cpuPercent: Double?
    var cpuWatts: Double?
    var gpuPercent: Double?
    var wakeupsPerMinute: Double?
    if let previous, now > previous.time {
      let wall = Double(now - previous.time)
      cpuPercent = Double(cpu &- previous.cpu) / wall * 100
      cpuWatts = Double(energy &- previous.energy) / wall
      if let gpu, let last = previous.gpu { gpuPercent = min(100, Double(gpu &- last) / wall * 100) }
      wakeupsPerMinute = Double(wakeups &- previous.wakeups) / (wall / 1e9) * 60
    }
    previous = (now, cpu, energy, gpu, wakeups)
    let usage = MLXMemoryControl.usage()
    return ProcessMetrics(
      physFootprintMB: Double(info.ri_phys_footprint) / 1_048_576,
      cpuPercent: cpuPercent,
      cpuWatts: cpuWatts,
      gpuPercent: gpuPercent,
      gpuWatts: GPUReadings.powerWatts(),
      systemWatts: GPUReadings.systemWatts(),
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

/// GPU and system power readings that need no root rights: the GPU driver's per-client
/// busy time and filtered power, and the battery controller's system load.
enum GPUReadings {
  /// GPU busy time of `pid`, summed over its GPU driver clients.
  static func busyNanoseconds(pid: pid_t) -> UInt64? {
    let accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
    guard accelerator != 0 else { return nil }
    defer { IOObjectRelease(accelerator) }
    var iterator: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iterator) }
    let prefix = "pid \(pid),"
    var total: UInt64 = 0
    var child = IOIteratorNext(iterator)
    while child != 0 {
      defer {
        IOObjectRelease(child)
        child = IOIteratorNext(iterator)
      }
      guard let creator = IORegistryEntryCreateCFProperty(child, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? String, creator.hasPrefix(prefix),
        let usage = IORegistryEntryCreateCFProperty(child, "AppUsage" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? [[String: Any]]
      else { continue }
      for entry in usage {
        if let time = entry["accumulatedGPUTime"] as? NSNumber { total &+= time.uint64Value }
      }
    }
    return total
  }

  /// Filtered whole-GPU power in watts (the driver reports milliwatts).
  static func powerWatts() -> Double? {
    AGXPowerTargetHardware().readPowerMilliwatts().map { Double($0) / 1000 }
  }

  /// Whole-Mac power in watts from the battery controller; nil on Macs without a battery.
  static func systemWatts() -> Double? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    guard let telemetry = IORegistryEntryCreateCFProperty(service, "PowerTelemetryData" as CFString, kCFAllocatorDefault, 0)?
      .takeRetainedValue() as? [String: Any],
      let load = (telemetry["SystemLoad"] as? NSNumber)?.doubleValue, load > 0
    else { return nil }
    return load / 1000
  }
}
