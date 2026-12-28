import Foundation
import HexCore
import IOKit.ps
import os

/// Power adapter or battery, macOS Low Power Mode and heat, for the performance modes.
///
/// Event-driven: IOKit posts a run-loop notification when the power source
/// changes and Foundation posts notifications for Low Power Mode and thermal
/// state, so there is no polling and no idle wakeup. Macs without a battery
/// always count as "on power adapter". Low Power Mode and heat are mirrored into
/// `PerformanceEnvironment.current`, which the mode resolution reads.
final class PowerSourceMonitor: Sendable {
  static let shared = PowerSourceMonitor()

  private struct State {
    var isOnACPower = true
    var observers: [UUID: @Sendable (Bool) -> Void] = [:]
    var environmentObservers: [UUID: @Sendable (PerformanceEnvironment) -> Void] = [:]
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  private init() {
    let initial = Self.readIsOnACPower()
    state.withLock { $0.isOnACPower = initial }
    let install = { [self] in
      let context = Unmanaged.passUnretained(self).toOpaque()
      // The monitor is a process-wide singleton, so the source lives as long as the app.
      if let source = IOPSNotificationCreateRunLoopSource({ context in
        guard let context else { return }
        Unmanaged<PowerSourceMonitor>.fromOpaque(context).takeUnretainedValue().powerSourceChanged()
      }, context)?.takeRetainedValue() {
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
      }
    }
    if Thread.isMainThread { install() } else { DispatchQueue.main.async(execute: install) }
    updateEnvironment()
    let center = NotificationCenter.default
    for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
      center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.updateEnvironment() }
    }
  }

  /// Low Power Mode, heat and the "ignore this time" choice as the mode resolution sees them.
  var environment: PerformanceEnvironment { PerformanceEnvironment.current }

  /// Every change of Low Power Mode, heat or the "ignore this time" choice.
  func environmentChanges() -> AsyncStream<PerformanceEnvironment> {
    AsyncStream { continuation in
      let id = UUID()
      state.withLock { $0.environmentObservers[id] = { continuation.yield($0) } }
      continuation.onTermination = { [weak self] _ in
        self?.state.withLock { _ = $0.environmentObservers.removeValue(forKey: id) }
      }
    }
  }

  /// Ignores macOS Low Power Mode until it turns off or the app quits.
  func setIgnoresSystemLowPower(_ ignores: Bool) {
    var environment = PerformanceEnvironment.current
    guard environment.ignoresSystemLowPower != ignores else { return }
    environment.ignoresSystemLowPower = ignores
    publish(environment)
  }

  private func updateEnvironment() {
    var environment = PerformanceEnvironment.current
    let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    let thermal = Self.thermal(ProcessInfo.processInfo.thermalState)
    guard environment.systemLowPower != lowPower || environment.thermal != thermal else { return }
    // The "ignore this time" choice ends with Low Power Mode.
    if !lowPower { environment.ignoresSystemLowPower = false }
    environment.systemLowPower = lowPower
    environment.thermal = thermal
    publish(environment)
  }

  private func publish(_ environment: PerformanceEnvironment) {
    PerformanceEnvironment.current = environment
    let observers = state.withLock { Array($0.environmentObservers.values) }
    observers.forEach { $0(environment) }
  }

  static func thermal(_ state: ProcessInfo.ThermalState) -> PerformanceEnvironment.Thermal {
    switch state {
    case .nominal: .nominal
    case .fair: .fair
    case .serious: .serious
    case .critical: .critical
    @unknown default: .nominal
    }
  }

  var isOnACPower: Bool { state.withLock { $0.isOnACPower } }

  /// Calls `onChange` on every change of power source until the stream's consumer stops.
  func changes() -> AsyncStream<Bool> {
    AsyncStream { continuation in
      let id = UUID()
      state.withLock { $0.observers[id] = { continuation.yield($0) } }
      continuation.onTermination = { [weak self] _ in
        self?.state.withLock { _ = $0.observers.removeValue(forKey: id) }
      }
    }
  }

  private func powerSourceChanged() {
    let value = Self.readIsOnACPower()
    let observers: [@Sendable (Bool) -> Void] = state.withLock { state in
      guard state.isOnACPower != value else { return [] }
      state.isOnACPower = value
      return Array(state.observers.values)
    }
    observers.forEach { $0(value) }
  }

  static func readIsOnACPower() -> Bool {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return true }
    if let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? {
      return type == kIOPMACPowerKey
    }
    return true
  }
}
