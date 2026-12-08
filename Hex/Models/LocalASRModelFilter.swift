import Foundation
import HexCore

/// Speed class shown in the speech model browser. Comes from `speedTier` in
/// models.json; models without it fall back to a size-based estimate.
public enum LocalASRSpeedTier: String, Codable, Equatable, Sendable {
  case fastest, fast, balanced
}

extension LocalASRModelDescriptor {
  /// Download size in GB parsed from `storageSize` ("~1.22 GB", "632.3 MB");
  /// nil for system-managed models.
  var storageGigabytes: Double? {
    let text = storageSize.replacingOccurrences(of: "~", with: "").lowercased()
    let scanner = Scanner(string: text)
    guard let value = scanner.scanDouble() else { return nil }
    let rest = text[scanner.currentIndex...].trimmingCharacters(in: .whitespaces)
    if rest.hasPrefix("gb") { return value }
    if rest.hasPrefix("mb") { return value / 1000 }
    return nil
  }

  var isCoreAI: Bool {
    switch backend {
    case .parakeetCoreAI, .qwen3CoreAI, .cohereCoreAI: true
    default: false
    }
  }

  var runtime: LocalASRModelFilter.Runtime {
    switch backend {
    case .qwen3MLX, .cohereMLX, .whisperMLX, .voxtralRealtimeMLX: .mlx
    case .appleSpeechAnalyzer, .parakeetCoreAI, .qwen3CoreAI, .cohereCoreAI: .apple
    case .whisperKitCoreML, .parakeetFluidAudioCoreML, .canaryFluidAudioCoreML, .omiMedicalParakeetCoreML, .nemotronStreamingCoreML: .coreML
    }
  }

  var resolvedSpeedTier: LocalASRSpeedTier {
    if let speedTier { return speedTier }
    guard let gigabytes = storageGigabytes else { return .fast }
    if gigabytes < 0.7 { return .fastest }
    return gigabytes <= 2 ? .fast : .balanced
  }

  /// Browser category; a model can match more than one.
  func matches(_ category: LocalASRModelFilter.Category) -> Bool {
    switch category {
    case .all, .installed: return true
    case .highAccuracy:
      return !experimental && !streamingOnly && (storageGigabytes ?? 0) >= 1
    case .fastLight:
      return !experimental && !streamingOnly && (storageGigabytes ?? .infinity) < 1
    case .streaming:
      return streaming == .native
    case .experimental:
      return experimental || isCoreAI
    }
  }
}

/// Category pills, filter chips and search of "Browse all speech models".
struct LocalASRModelFilter: Equatable {
  enum Category: String, CaseIterable { case all, installed, highAccuracy, fastLight, streaming, experimental }
  enum Memory: String, CaseIterable { case any, under1, from1to2, over2 }
  enum Runtime: String, CaseIterable { case any, coreML, mlx, apple }
  enum Speed: String, CaseIterable { case any, fastest, fast, balanced }

  /// Curated cards shown above the browser, in this order (only those in the catalog).
  static let recommendedIDs = [
    "cohere-transcribe-2-8bit-mlx",
    "cohere-transcribe-2-nano-8bit-mlx",
    "parakeet-ultra-coreml",
  ]

  var category: Category = .all
  var memory: Memory = .any
  var runtime: Runtime = .any
  var speed: Speed = .any
  var search = ""

  var isDefault: Bool { self == LocalASRModelFilter() }

  func matches(_ model: LocalASRModelDescriptor, installed: Bool) -> Bool {
    if category == .installed, !installed { return false }
    if !model.matches(category) { return false }
    if memory != .any {
      guard let gigabytes = model.storageGigabytes else { return false }
      switch memory {
      case .any: break
      case .under1: if gigabytes >= 1 { return false }
      case .from1to2: if gigabytes < 1 || gigabytes > 2 { return false }
      case .over2: if gigabytes <= 2 { return false }
      }
    }
    if runtime != .any, model.runtime != runtime { return false }
    switch speed {
    case .any: break
    case .fastest: if model.resolvedSpeedTier != .fastest { return false }
    case .fast: if model.resolvedSpeedTier != .fast { return false }
    case .balanced: if model.resolvedSpeedTier != .balanced { return false }
    }
    let query = search.trimmingCharacters(in: .whitespaces)
    if !query.isEmpty {
      let haystack = "\(model.displayName) \(model.internalName) \(model.size) \(model.backend.displayName)"
      if !haystack.localizedCaseInsensitiveContains(query) { return false }
    }
    return true
  }
}
