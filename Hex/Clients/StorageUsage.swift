import Dependencies
import Foundation
import HexCore

/// Disk use shown under General → Storage, and the caches the app can safely recreate.
///
/// Models live in `models/` (text models in `models/llm/`); FluidAudio keeps Parakeet models in
/// the app's `cache/` folder (it is `XDG_CACHE_HOME`), so that folder counts as speech models and
/// is never cleared. Only `~/Library/Caches/<bundle id>` (network cache, compiled Neural Engine
/// models) and the app's own temporary audio clips are caches.
enum StorageUsage {
  struct Sizes: Equatable, Sendable {
    var speechModels: Int64 = 0
    var textModels: Int64 = 0
    var recordings: Int64 = 0
    var caches: Int64 = 0
  }

  /// Walks the folders; call off the main thread. Tests never read the real folders.
  static func measure() -> Sizes {
    guard !isTesting else { return Sizes() }
    let models = URL.hexModelsDirectoryPath
    let text = size(of: models.appendingPathComponent("llm", isDirectory: true))
    let support = try? URL.hexApplicationSupport
    let fluidAudio = support.map { size(of: $0.appendingPathComponent("cache", isDirectory: true)) } ?? 0
    return Sizes(
      speechModels: max(0, size(of: models) - text) + fluidAudio,
      textModels: text,
      recordings: support.map { size(of: $0.appendingPathComponent("Recordings", isDirectory: true)) } ?? 0,
      caches: cacheFolders.map(size(of:)).reduce(0, +)
    )
  }

  /// Folders whose contents the app recreates when needed.
  static var cacheFolders: [URL] {
    var folders: [URL] = []
    if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
       let bundleID = Bundle.main.bundleIdentifier {
      folders.append(caches.appendingPathComponent(bundleID, isDirectory: true))
    }
    folders.append(FileManager.default.temporaryDirectory.appendingPathComponent("LocalASR-Parakeet", isDirectory: true))
    return folders
  }

  /// Deletes the contents of the cache folders (the folders themselves stay). Models, settings,
  /// vocabulary, history and recovery audio are not touched.
  static func clearCaches() {
    guard !isTesting else { return }
    URLCache.shared.removeAllCachedResponses()
    let fm = FileManager.default
    for folder in cacheFolders {
      guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
      for item in items { try? fm.removeItem(at: item) }
    }
  }

  static func size(of folder: URL) -> Int64 {
    let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
    guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true })
    else { return 0 }
    var total: Int64 = 0
    for case let url as URL in walker {
      guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
      total += Int64(values.totalFileAllocatedSize ?? 0)
    }
    return total
  }

  static func text(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
  }
}
