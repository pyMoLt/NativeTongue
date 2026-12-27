import Darwin
import Foundation
import HexCore
import IOKit
import Metal

/// The Mac the app runs on, read once from sysctl, the GPU driver and Metal.
struct HardwareProfile: Equatable, Sendable {
  struct CoreCluster: Equatable, Sendable {
    /// Name macOS reports, e.g. "Performance" and "Efficiency", or "Super" and "Performance" on M5 Pro/Max.
    var name: String
    var count: Int
  }

  var chipName: String
  var modelIdentifier: String
  var physicalMemoryGB: Int
  var clusters: [CoreCluster]
  var gpuCores: Int?
  /// Memory Metal recommends for the GPU working set.
  var recommendedWorkingSetGB: Double?
  /// True on GPUs with matrix accelerators that MLX uses from macOS 26.2 (M5 and later).
  var hasGPUMatrixAccelerators: Bool
  var hasBattery: Bool
  var osVersion: String

  var memoryClassGB: Int { PerformanceEnvironment.memoryClass(forPhysicalGB: physicalMemoryGB) }

  /// e.g. "Apple M5 Pro · 48 GB · 5 Super + 10 Performance · 16-core GPU".
  var summary: String {
    var parts = [chipName, "\(physicalMemoryGB) GB"]
    let cores = clusters.filter { $0.count > 0 }.map { "\($0.count) \($0.name)" }
    if !cores.isEmpty { parts.append(cores.joined(separator: " + ")) }
    if let gpuCores { parts.append(String(localized: "\(gpuCores)-core GPU")) }
    return parts.joined(separator: " · ")
  }

  static let current: HardwareProfile = detect()

  static func detect() -> HardwareProfile {
    let levels = sysctlInt("hw.nperflevels") ?? 0
    let clusters: [CoreCluster] = (0 ..< levels).compactMap { level in
      guard let count = sysctlInt("hw.perflevel\(level).physicalcpu") else { return nil }
      return CoreCluster(name: sysctlString("hw.perflevel\(level).name") ?? "Level \(level)", count: count)
    }
    let device = MTLCreateSystemDefaultDevice()
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return HardwareProfile(
      chipName: sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon",
      modelIdentifier: sysctlString("hw.model") ?? "Mac",
      physicalMemoryGB: max(8, Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())),
      clusters: clusters,
      gpuCores: gpuCoreCount(),
      recommendedWorkingSetGB: device.map { Double($0.recommendedMaxWorkingSetSize) / 1_073_741_824 },
      hasGPUMatrixAccelerators: device?.supportsFamily(.apple10) ?? false,
      hasBattery: GPUReadings.systemWatts() != nil || batteryPresent(),
      osVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    )
  }

  private static func gpuCoreCount() -> Int? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    return (IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
  }

  private static func batteryPresent() -> Bool {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    defer { if service != 0 { IOObjectRelease(service) } }
    return service != 0
  }

  private static func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    return String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    return Int(value)
  }
}

/// Model and resource recommendations per memory class (Performance → This Mac).
struct HardwareRecommendation: Equatable, Sendable {
  /// Speech models in order of preference (catalog names).
  var speechModels: [String]
  /// AI post-processing model (catalog id).
  var languageModel: String
  /// Whether speech and AI models may both stay loaded in Max.
  var keepBothLoadedInMax: Bool
  /// Whether the large 26B models are worth offering.
  var largeModelsFit: Bool

  static func forMemoryClass(_ gigabytes: Int) -> HardwareRecommendation {
    switch gigabytes {
    case ..<12:
      HardwareRecommendation(speechModels: ["parakeet-ultra-coreml", "cohere-transcribe-2-nano-8bit-mlx"],
                             languageModel: "lfm3-1.7b-8bit", keepBothLoadedInMax: false, largeModelsFit: false)
    case ..<20:
      HardwareRecommendation(speechModels: ["cohere-transcribe-2-8bit-mlx", "parakeet-ultra-coreml"],
                             languageModel: "qwen35-4b-nvfp4", keepBothLoadedInMax: false, largeModelsFit: false)
    case ..<32:
      HardwareRecommendation(speechModels: ["cohere-transcribe-2-8bit-mlx", "parakeet-ultra-coreml"],
                             languageModel: "qwen35-4b-nvfp4", keepBothLoadedInMax: true, largeModelsFit: false)
    default:
      HardwareRecommendation(speechModels: ["cohere-transcribe-2-8bit-mlx", "parakeet-ultra-coreml"],
                             languageModel: "qwen35-4b-nvfp4", keepBothLoadedInMax: true, largeModelsFit: true)
    }
  }
}
