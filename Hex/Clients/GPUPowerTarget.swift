import Darwin
import Foundation
import HexCore
import IOKit
import os

private let gpuLogger = Logger(subsystem: "com.pymolt.NativeTongue", category: "gpu-power")

/// Access to the GPU driver's power target. The target is written to the `AGXAccelerator`
/// registry entry (`SetMaxGPUAbsolutePower` + `AbsoluteTarget` in milliwatts, −1000 removes it).
/// It is not a public API: it applies to the whole Mac and stays set after the process exits,
/// and macOS rewrites the value on its own while it manages power.
protocol GPUPowerTargetHardware: Sendable {
  /// Current target in milliwatts as the driver reports it (`MaxGPUAbsolutePower`), nil if unreadable.
  func readTargetMilliwatts() -> Int?
  /// Filtered whole-GPU power in milliwatts (`FilteredGPUPower`), nil if unreadable.
  func readPowerMilliwatts() -> Int?
  /// Writes a target; −1000 removes it. Returns false if the driver refused.
  func write(milliwatts: Int) -> Bool
}

struct AGXPowerTargetHardware: GPUPowerTargetHardware {
  private func withAccelerator<T>(_ body: (io_service_t) -> T?) -> T? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    return body(service)
  }

  private func number(_ key: String) -> Int? {
    withAccelerator { service in
      (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
    }
  }

  func readTargetMilliwatts() -> Int? { number("MaxGPUAbsolutePower") }
  func readPowerMilliwatts() -> Int? { number("FilteredGPUPower") }

  func write(milliwatts: Int) -> Bool {
    withAccelerator { service in
      let properties: [String: Any] = ["SetMaxGPUAbsolutePower": true, "AbsoluteTarget": milliwatts]
      return IORegistryEntrySetCFProperties(service, properties as CFDictionary) == KERN_SUCCESS
    } ?? false
  }
}

/// What the app learned about the power target on this Mac, per macOS build, plus a marker
/// that a target may still be set (so the next launch removes it after a crash).
struct GPUPowerCapabilities: Codable, Equatable {
  var osBuild: String
  var supported: Bool
  var targetMayBeSet = false

  static var fileURL: URL {
    URL.applicationSupportDirectory
      .appending(component: "com.localasr.LocalASR", directoryHint: .isDirectory)
      .appending(component: "performance-capabilities.json")
  }

  static var currentOSBuild: String { ProcessInfo.processInfo.operatingSystemVersionString }

  static func load(from url: URL = fileURL) -> GPUPowerCapabilities? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(GPUPowerCapabilities.self, from: data)
  }

  func save(to url: URL = fileURL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(self).write(to: url, options: .atomic)
  }
}

/// Holds the GPU power target while the app's own jobs run.
///
/// - The target is set when the first job begins and removed two seconds after the last one
///   ends, so back-to-back jobs do not toggle it.
/// - macOS rewrites the target while it manages power. While jobs run the controller reads it
///   back every 500 ms and writes it again; after repeated overrides it stops for this launch
///   and reports that the target does not hold.
/// - At launch a target left by a crash is removed, and a guard process removes it if the app
///   ends without cleaning up.
final class GPUPowerTargetController: @unchecked Sendable {
  static let shared = GPUPowerTargetController(hardware: AGXPowerTargetHardware())

  enum Status: Equatable, Sendable {
    case unsupported
    case idle
    case active(milliwatts: Int)
    case notHolding
  }

  struct Job: Equatable, Sendable { let id: UUID }

  private let hardware: any GPUPowerTargetHardware
  private let capabilitiesURL: URL
  private let releaseDelay: Duration
  private let checkInterval: Duration
  private let lock = NSLock()
  private var jobs: [UUID: Int] = [:]
  private var applied: Int?
  private var overrides = 0
  private var holds = true
  private var releaseTask: Task<Void, Never>?
  private var watchTask: Task<Void, Never>?
  private var supportedCache: Bool?
  private var guardStarted = false

  /// Overrides tolerated within one job before the controller gives up for this launch.
  static let maximumOverrides = 6
  /// Lowest target ever written; 0 W would park the GPU at its frequency floor.
  static let minimumMilliwatts = 5_000

  init(
    hardware: any GPUPowerTargetHardware,
    capabilitiesURL: URL = GPUPowerCapabilities.fileURL,
    releaseDelay: Duration = .seconds(2),
    checkInterval: Duration = .milliseconds(500)
  ) {
    self.hardware = hardware
    self.capabilitiesURL = capabilitiesURL
    self.releaseDelay = releaseDelay
    self.checkInterval = checkInterval
  }

  var status: Status {
    lock.withLock {
      if supportedCache == false { return .unsupported }
      if !holds { return .notHolding }
      if let applied { return .active(milliwatts: applied) }
      return .idle
    }
  }

  /// True when the driver offers the target and a test write was read back unchanged.
  /// The result is stored per macOS build; the test write keeps the current value, so nothing changes.
  var isSupported: Bool {
    if let cached = lock.withLock({ supportedCache }) { return cached }
    let build = GPUPowerCapabilities.currentOSBuild
    if let stored = GPUPowerCapabilities.load(from: capabilitiesURL), stored.osBuild == build {
      lock.withLock { supportedCache = stored.supported }
      return stored.supported
    }
    var supported = false
    if let current = hardware.readTargetMilliwatts(), current > 0, hardware.write(milliwatts: current) {
      supported = hardware.readTargetMilliwatts() != nil
    }
    GPUPowerCapabilities(osBuild: build, supported: supported).save(to: capabilitiesURL)
    lock.withLock { supportedCache = supported }
    return supported
  }

  /// Removes a target a crashed launch may have left. Touches the driver only if the marker is set.
  func resetAfterPreviousLaunch() {
    guard var stored = GPUPowerCapabilities.load(from: capabilitiesURL), stored.targetMayBeSet else { return }
    _ = hardware.write(milliwatts: -1000)
    stored.targetMayBeSet = false
    stored.save(to: capabilitiesURL)
  }

  /// Starts a job with `milliwatts` (nil = no target for this job). Pair with `end(_:)`.
  func begin(milliwatts: Int?) -> Job? {
    guard let milliwatts, isSupported else { return nil }
    let target = max(Self.minimumMilliwatts, milliwatts)
    let id = UUID()
    let shouldWrite: Int? = lock.withLock {
      guard holds else { return nil }
      releaseTask?.cancel()
      releaseTask = nil
      jobs[id] = target
      // Several jobs at once: the lowest requested target wins.
      let wanted = jobs.values.min() ?? target
      guard applied != wanted else { return nil }
      applied = wanted
      overrides = 0
      return wanted
    }
    if let shouldWrite { apply(shouldWrite) }
    return Job(id: id)
  }

  func end(_ job: Job?) {
    guard let job else { return }
    let remaining: Int? = lock.withLock {
      jobs.removeValue(forKey: job.id)
      return jobs.values.min()
    }
    if let remaining {
      let rewrite: Bool = lock.withLock {
        guard applied != remaining, holds else { return false }
        applied = remaining
        return true
      }
      if rewrite { apply(remaining) }
      return
    }
    scheduleRelease()
  }

  /// Removes the target at once (app termination).
  func releaseNow() {
    lock.withLock {
      releaseTask?.cancel()
      watchTask?.cancel()
      jobs.removeAll()
    }
    remove()
  }

  // MARK: Private

  private func apply(_ milliwatts: Int) {
    startGuardIfNeeded()
    markTargetMayBeSet(true)
    guard hardware.write(milliwatts: milliwatts) else {
      gpuLogger.notice("GPU power target refused by the driver")
      lock.withLock { holds = false; applied = nil }
      return
    }
    startWatching()
  }

  private func startWatching() {
    lock.withLock {
      guard watchTask == nil else { return }
      watchTask = Task.detached(priority: .utility) { [weak self] in
        while let self, !Task.isCancelled {
          try? await Task.sleep(for: self.checkInterval)
          guard !Task.isCancelled, self.checkAndReapply() else { break }
        }
      }
    }
  }

  /// Returns false when watching should stop (no target or given up).
  private func checkAndReapply() -> Bool {
    guard let wanted = lock.withLock({ applied }) else {
      lock.withLock { watchTask = nil }
      return false
    }
    if let current = hardware.readTargetMilliwatts(), current == wanted { return true }
    let giveUp: Bool = lock.withLock {
      overrides += 1
      return overrides > Self.maximumOverrides
    }
    if giveUp {
      gpuLogger.notice("GPU power target keeps being overwritten; stopped for this launch")
      lock.withLock {
        holds = false
        applied = nil
        watchTask = nil
      }
      remove()
      return false
    }
    _ = hardware.write(milliwatts: wanted)
    return true
  }

  private func scheduleRelease() {
    lock.withLock {
      releaseTask?.cancel()
      releaseTask = Task { [weak self, releaseDelay] in
        try? await Task.sleep(for: releaseDelay)
        guard let self, !Task.isCancelled else { return }
        let idle = self.lock.withLock { self.jobs.isEmpty }
        if idle { self.remove() }
      }
    }
  }

  private func remove() {
    let hadTarget: Bool = lock.withLock {
      let had = applied != nil
      applied = nil
      watchTask?.cancel()
      watchTask = nil
      return had
    }
    guard hadTarget || isMarkerSet else { return }
    _ = hardware.write(milliwatts: -1000)
    markTargetMayBeSet(false)
  }

  private var isMarkerSet: Bool { GPUPowerCapabilities.load(from: capabilitiesURL)?.targetMayBeSet ?? false }

  private func markTargetMayBeSet(_ value: Bool) {
    var stored = GPUPowerCapabilities.load(from: capabilitiesURL)
      ?? GPUPowerCapabilities(osBuild: GPUPowerCapabilities.currentOSBuild, supported: true)
    guard stored.targetMayBeSet != value else { return }
    stored.targetMayBeSet = value
    stored.save(to: capabilitiesURL)
  }

  private func startGuardIfNeeded() {
    let start: Bool = lock.withLock {
      guard !guardStarted, hardware is AGXPowerTargetHardware else { return false }
      guardStarted = true
      return true
    }
    if start { GPUPowerGuard.launch() }
  }
}

/// A second instance of the app binary that waits, without timers, for the app to end and
/// then removes the GPU power target. Covers crashes and forced quits, which skip cleanup.
enum GPUPowerGuard {
  static let environmentKey = "NATIVETONGUE_GPU_POWER_GUARD_PID"

  /// Called first thing at launch. In the guard process it never returns.
  static func runIfRequested() {
    guard let value = ProcessInfo.processInfo.environment[environmentKey], let pid = pid_t(value), pid > 1 else { return }
    let queue = kqueue()
    if queue >= 0 {
      var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT), fflags: NOTE_EXIT, data: 0, udata: nil)
      var event = kevent()
      // Registration fails if the app is already gone; then reset at once.
      if kevent(queue, &change, 1, nil, 0, nil) == 0 {
        _ = kevent(queue, nil, 0, &event, 1, nil)
      }
    }
    if GPUPowerCapabilities.load()?.targetMayBeSet ?? true {
      _ = AGXPowerTargetHardware().write(milliwatts: -1000)
      if var stored = GPUPowerCapabilities.load() {
        stored.targetMayBeSet = false
        stored.save()
      }
    }
    exit(0)
  }

  static func launch() {
    guard let executable = Bundle.main.executableURL else { return }
    let process = Process()
    process.executableURL = executable
    var environment = ProcessInfo.processInfo.environment
    environment[environmentKey] = String(getpid())
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      gpuLogger.notice("GPU power guard could not start")
    }
  }
}
