import Foundation
import IOKit.ps
import os

/// Power adapter or battery, for Performance → Auto.
///
/// Event-driven: IOKit posts a run-loop notification when the power source
/// changes, so there is no polling and no idle wakeup. Macs without a battery
/// always count as "on power adapter".
final class PowerSourceMonitor: Sendable {
  static let shared = PowerSourceMonitor()

  private struct State {
    var isOnACPower = true
    var observers: [UUID: @Sendable (Bool) -> Void] = [:]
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
