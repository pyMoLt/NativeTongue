import Dependencies
import Foundation
import HexCore
import os

/// The speech model chosen for Low Energy (Performance → Mode). It replaces the usual normal
/// and literal model only while Low Energy is in effect and only when it is installed; the
/// installation check is asynchronous, so its last result is cached here and an unknown
/// state keeps the usual model.
enum LowEnergySpeechModel {
  private static let installed = OSAllocatedUnfairLock<[String: Bool]>(initialState: [:])

  /// Settings with the Low Energy speech model applied, if it is in effect and installed.
  static func applied(to settings: HexSettings) -> HexSettings {
    guard let name = settings.performance.lowEnergyASRModel, !name.isEmpty,
          installed.withLock({ $0[name] }) == true,
          settings.performance.effectiveASRMode(onACPower: PowerSourceMonitor.shared.isOnACPower) == .lowEnergy
    else { return settings }
    var copy = settings
    copy.selectedModel = name
    copy.literalModel = name
    return copy
  }

  /// Re-checks whether `name` is installed (app launch, Performance page, after downloads).
  static func refresh(_ name: String?) async {
    guard let name, !name.isEmpty else { return }
    @Dependency(\.transcription) var transcription
    let available = await transcription.isModelDownloaded(name)
    installed.withLock { $0[name] = available }
  }

  static func isInstalled(_ name: String) -> Bool? { installed.withLock { $0[name] } }
}
