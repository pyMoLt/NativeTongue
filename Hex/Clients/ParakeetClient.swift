import Darwin
import Foundation
import HexCore

#if canImport(FluidAudio)
import CoreML
import FluidAudio

actor ParakeetClient {
  private var asr: AsrManager?
  private var models: AsrModels?
  private var currentVariant: ParakeetModel?
  private var ctcModels: CtcModels?
  private var ctcDirectory: URL?
  private var boostingSession: VocabularyBoostingSession?
  private var boostingTerms: [String] = []
  /// Long-form chunks decoded at the same time by the current `AsrManager`.
  private var chunkConcurrency = 1
  /// Encoder placement the current models were loaded with (`nil` = Neural Engine default).
  private var loadedEncoderUnits: MLComputeUnits?
  /// Benchmarks only: load the encoder on other compute units.
  nonisolated(unsafe) static var encoderComputeOverride: MLComputeUnits?
  private let logger = HexLog.parakeet
  private let vendorDirs = [
    // Our app-specific cache path convention (under XDG or NativeTongue's cache directory)
    "fluidaudio/Models",
    "FluidAudio/Models"
  ]

  init() {
    // FluidAudio has its own downloader and does not inherit the app's policy.
    // Keep its global model hub offline except during an explicit model install.
    var revisionOverrides = ModelRegistry.revisionOverrides
    for model in ParakeetModel.allCases {
      revisionOverrides[model.repository] = model.revision
    }
    ModelRegistry.revisionOverrides = revisionOverrides
    ModelHub.offlineMode = true
  }

  func isModelAvailable(_ modelName: String) async -> Bool {
    guard let variant = ParakeetModel(rawValue: modelName) else {
      logger.error("Unknown Parakeet variant requested: \(modelName)")
      return false
    }
    if currentVariant == variant, asr != nil { return true }

    let directory = AsrModels.defaultCacheDirectory(for: variant.asrVersion)
    migrateLegacyCacheIfNeeded(variant, to: directory)
    let available = AsrModels.modelsExist(
      at: directory,
      version: variant.asrVersion
    )
    if available {
      logger.notice("Found Parakeet cache at \(directory.path)")
    } else {
      logger.debug("No Parakeet cache detected variant=\(variant.identifier) path=\(directory.path)")
    }
    return available
  }

  func ensureLoaded(modelName: String, progress: @escaping (Progress) -> Void) async throws {
    guard let variant = ParakeetModel(rawValue: modelName) else {
      throw NSError(
        domain: "Parakeet",
        code: -4,
        userInfo: [NSLocalizedDescriptionKey: String(localized: "Unsupported Parakeet variant: \(modelName)")]
      )
    }
    if currentVariant == variant, asr != nil { return }
    if currentVariant != variant {
      asr = nil
      models = nil
    }
    // Explicit install only; restore the previous value.
    let previousOfflineMode = ModelHub.offlineMode
    ModelHub.offlineMode = false
    defer { ModelHub.offlineMode = previousOfflineMode }

    migrateLegacyCacheIfNeeded(
      variant,
      to: AsrModels.defaultCacheDirectory(for: variant.asrVersion)
    )
    let t0 = Date()
    logger.notice("Starting Parakeet load variant=\(variant.identifier)")
    let p = Progress(totalUnitCount: 100)
    p.completedUnitCount = 1
    progress(p)

    // Best-effort progress polling while FluidAudio downloads
    let fm = FileManager.default
    let support = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let faDir = support?.appendingPathComponent("FluidAudio/Models/\(variant.identifier)", isDirectory: true)
    let pollTask = Task {
      while p.completedUnitCount < 95 {
        try? await Task.sleep(nanoseconds: 250_000_000)
        if let dir = faDir, let size = directorySize(dir) {
          let target: Double = 650 * 1024 * 1024 // ~650MB
          let frac = max(0.0, min(1.0, Double(size) / target))
          p.completedUnitCount = Int64(5 + frac * 90)
          progress(p)
        }
        if Task.isCancelled { break }
      }
    }
    defer { pollTask.cancel() }

    // Download + load the requested variant (returns when all assets are present)
    let models = try await AsrModels.downloadAndLoad(version: variant.asrVersion)
    self.models = models
    let manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 1), models: models)
    self.asr = manager
    self.chunkConcurrency = 1
    self.loadedEncoderUnits = nil
    self.currentVariant = variant
    malloc_zone_pressure_relief(nil, 0)
    p.completedUnitCount = 100
    progress(p)
    logger.notice("Parakeet ensureLoaded completed in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
  }

  /// Loads only complete model files already present in FluidAudio's cache.
  /// Unlike `ensureLoaded`, this path never invokes the model downloader.
  func loadInstalled(modelName: String, progress: @escaping (Progress) -> Void) async throws {
    guard let variant = ParakeetModel(rawValue: modelName) else {
      throw NSError(
        domain: "Parakeet",
        code: -4,
        userInfo: [NSLocalizedDescriptionKey: String(localized: "Unsupported Parakeet variant: \(modelName)")]
      )
    }
    if currentVariant == variant, asr != nil, loadedEncoderUnits == Self.encoderComputeOverride {
      let completed = Progress(totalUnitCount: 100)
      completed.completedUnitCount = 100
      progress(completed)
      return
    }

    let directory = AsrModels.defaultCacheDirectory(for: variant.asrVersion)
    guard AsrModels.modelsExist(at: directory, version: variant.asrVersion) else {
      throw NSError(
        domain: "Parakeet",
        code: -5,
        userInfo: [NSLocalizedDescriptionKey: String(localized: "This Parakeet model is not installed. Download it in Model Settings before dictating.")]
      )
    }

    if currentVariant != variant || loadedEncoderUnits != Self.encoderComputeOverride { await unload() }
    ModelHub.offlineMode = true
    let loading = Progress(totalUnitCount: 100)
    progress(loading)
    let loadedModels = try await AsrModels.load(
      from: directory,
      version: variant.asrVersion,
      encoderPrecision: .int8,
      encoderComputeUnits: Self.encoderComputeOverride
    )
    let manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 1), models: loadedModels)
    self.chunkConcurrency = 1
    self.loadedEncoderUnits = Self.encoderComputeOverride
    self.models = loadedModels
    self.asr = manager
    self.currentVariant = variant
    malloc_zone_pressure_relief(nil, 0)
    loading.completedUnitCount = 100
    progress(loading)
    logger.notice("Loaded installed Parakeet model variant=\(variant.identifier)")
  }

  func unload() async {
    if let asr { await asr.cleanup() }
    asr = nil
    models = nil
    currentVariant = nil
    chunkConcurrency = 1
    loadedEncoderUnits = nil
    ctcModels = nil
    ctcDirectory = nil
    boostingSession = nil
    boostingTerms = []
    malloc_zone_pressure_relief(nil, 0)
  }

  /// Default cache folder for the optional auxiliary CTC booster (`parakeet-ctc-110m-coreml`).
  static var ctcBoosterDirectory: URL {
    CtcModels.defaultCacheDirectory(for: .ctc110m)
  }

  /// True when the auxiliary CTC booster bundles, vocab and tokenizer are present locally.
  static func isCtcBoosterInstalled(at directory: URL = ctcBoosterDirectory) -> Bool {
    CtcModels.modelsExist(at: directory)
      && FileManager.default.fileExists(atPath: directory.appendingPathComponent("tokenizer.json").path)
  }

  /// Explicit user-triggered download of the ~98 MB auxiliary CTC model for Parakeet vocabulary boosting.
  static func installCtcBooster(
    to directory: URL = ctcBoosterDirectory,
    progress: @escaping @Sendable (Double) -> Void = { _ in }
  ) async throws {
    _ = try await ModelHubNetwork.whileInstalling {
      try await CtcModels.download(to: directory, variant: .ctc110m) { update in
        progress(update.fractionCompleted)
      }
    }
  }

  static func removeCtcBooster(at directory: URL = ctcBoosterDirectory) throws {
    if FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.removeItem(at: directory)
    }
  }

  private func directorySize(_ dir: URL) -> UInt64? {
    let fm = FileManager.default
    guard let en = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: .skipsHiddenFiles) else { return nil }
    var total: UInt64 = 0
    for case let url as URL in en {
      if let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), vals.isRegularFile == true {
        total &+= UInt64(vals.fileSize ?? 0)
      }
    }
    return total
  }

  private func migrateLegacyCacheIfNeeded(_ variant: ParakeetModel, to directory: URL) {
    let legacyDirectory = directory
      .deletingLastPathComponent()
      .appendingPathComponent(variant.identifier, isDirectory: true)

    do {
      if try LegacyModelCacheMigrator.migrate(
        from: legacyDirectory,
        to: directory,
        isValid: {
          AsrModels.modelsExist(at: $0, version: variant.asrVersion)
        }
      ) {
        logger.notice("Migrated legacy Parakeet cache from \(legacyDirectory.path) to \(directory.path)")
      }
    } catch {
      logger.error("Failed to migrate legacy Parakeet cache: \(error.localizedDescription)")
    }
  }

  func transcribe(_ url: URL) async throws -> TranscriptionOutput {
    guard let asr else { throw NSError(domain: "Parakeet", code: -1, userInfo: [NSLocalizedDescriptionKey: String(localized: "Parakeet not initialized")]) }
    let t0 = Date()
    logger.notice("Transcribing with Parakeet file=\(url.lastPathComponent)")
    var decoderState = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
    let result = try await asr.transcribe(url, decoderState: &decoderState)
    logger.info("Parakeet transcription finished in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
    let wordTimings = buildWordTimings(from: result.tokenTimings ?? [])
      .map { TranscriptWordTiming(word: $0.word, startTime: $0.startTime, endTime: $0.endTime) }
    return TranscriptionOutput(text: result.text, wordTimings: wordTimings)
  }

  /// Samples-based transcription for pause-segmented utterances (16 kHz mono).
  /// Clips shorter than one second are padded with silence (TDT needs ≥ 1 s).
  /// When vocabulary biasing terms are supplied and the optional local CTC booster is installed,
  /// runs FluidAudio 0.18.5 constrained CTC rescoring offline with conservative dictation thresholds.
  func transcribe(
    samples: [Float],
    options: RequestOptions,
    ctcDirectory overrideCTCDirectory: URL? = nil
  ) async throws -> EngineResult {
    guard var asr, let currentVariant else {
      throw NSError(domain: "Parakeet", code: -1, userInfo: [NSLocalizedDescriptionKey: String(localized: "Parakeet not initialized")])
    }
    // Long recordings: decode up to `workers` chunks at once (speed setting).
    // The manager only wraps the loaded models, so swapping it is cheap.
    let workers = TranscriptionClientLive.performance(for: options).resolvedASRWorkers(onACPower: PowerSourceMonitor.shared.isOnACPower)
    if workers != chunkConcurrency, let models {
      asr = AsrManager(config: ASRConfig(parallelChunkConcurrency: workers), models: models)
      self.asr = asr
      chunkConcurrency = workers
    }
    let audio: [Float]
    if samples.count < 16_000 {
      var padded = samples
      padded.append(contentsOf: repeatElement(Float(0), count: 16_000 - samples.count))
      audio = padded
    } else {
      audio = samples
    }
    var decoderState = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
    let language = options.language
    let result = try await asr.transcribe(
      audio,
      decoderState: &decoderState,
      language: currentVariant.isEnglishOnly ? nil : language == "en" ? .english : language == "de" ? .german : nil
    )
    var finalText = result.text
    let tokenTimings = result.tokenTimings ?? []

    if !options.biasTerms.isEmpty, !tokenTimings.isEmpty {
      let ctcDir = overrideCTCDirectory ?? Self.ctcBoosterDirectory
      if let session = await vocabularySession(terms: options.biasTerms, directory: ctcDir),
         session.hasCTCRescoringCandidates(text: finalText, tokenTimings: tokenTimings),
         let rescored = await session.rescore(text: finalText, tokenTimings: tokenTimings, audioSamples: audio),
         rescored.wasModified {
        let applied = rescored.replacements.filter(\.shouldReplace).count
        logger.info("Parakeet CTC vocabulary boosting applied \(applied) replacement(s)")
        finalText = rescored.text
      }
    }

    let words = buildWordTimings(from: tokenTimings).map {
      EngineWord(text: $0.word, start: $0.startTime, end: $0.endTime)
    }
    return EngineResult(text: finalText, words: words, detectedLanguage: language)
  }

  /// Lazily builds and caches an offline `VocabularyBoostingSession` if the CTC booster is installed.
  /// Never triggers a network download on the inference path.
  private func vocabularySession(terms: [String], directory: URL) async -> VocabularyBoostingSession? {
    let cleaned = Array(NSOrderedSet(array: terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 3 }).compactMap { $0 as? String })
    guard !cleaned.isEmpty else { return nil }
    guard Self.isCtcBoosterInstalled(at: directory) else { return nil }

    if let existing = boostingSession, boostingTerms == cleaned, ctcDirectory == directory {
      return existing
    }

    do {
      let loadedCTC: CtcModels
      if let cached = ctcModels, ctcDirectory == directory {
        loadedCTC = cached
      } else {
        ModelHub.offlineMode = true
        loadedCTC = try await CtcModels.loadDirect(from: directory, variant: .ctc110m)
        ctcModels = loadedCTC
        ctcDirectory = directory
      }
      let vocab = CustomVocabularyContext(terms: cleaned.map { CustomVocabularyTerm(text: $0) })
      // Dictation-conservative thresholds (FluidAudio #967): avoids replacing ordinary words.
      let thresholds = VocabularyBoostingSession.Thresholds(cbw: 0, minSimilarity: 0.7)
      let session = try await VocabularyBoostingSession(
        vocabulary: vocab,
        ctcModels: loadedCTC,
        config: .default,
        thresholds: thresholds
      )
      boostingSession = session
      boostingTerms = cleaned
      return session
    } catch {
      logger.warning("Parakeet CTC vocabulary boosting unavailable: \(error.localizedDescription)")
      return nil
    }
  }

  // Delete cached Parakeet models from known locations and reset state
  func deleteCaches(modelName: String) async throws {
    guard let variant = ParakeetModel(rawValue: modelName) else { return }
    let fm = FileManager.default

    var removedAny = false
    for dir in modelDirectories(variant) {
      if fm.fileExists(atPath: dir.path) {
        try? fm.removeItem(at: dir)
        removedAny = true
      }
    }

    // Reset live objects so a future download can proceed cleanly
    if removedAny {
      self.asr = nil
      self.models = nil
      if currentVariant == variant {
        currentVariant = nil
      }
    }
  }

  /// Returns all candidate directories where a Parakeet model might be cached.
  /// Includes both exact matches and prefixed directories (e.g. versioned folders).
  private func modelDirectories(_ variant: ParakeetModel) -> [URL] {
    let fm = FileManager.default
    var result: [URL] = [AsrModels.defaultCacheDirectory(for: variant.asrVersion)]

    for root in candidateRoots() {
      for vendor in vendorDirs {
        let base = root.appendingPathComponent(vendor, isDirectory: true)
        // Exact match directory
        let direct = base.appendingPathComponent(variant.identifier, isDirectory: true)
        result.append(direct)
        // Prefixed directories (e.g. versioned folders)
        if let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles) {
          for item in items where item.lastPathComponent.hasPrefix(variant.identifier) && item != direct {
            result.append(item)
          }
        }
      }
    }
    var seen = Set<String>()
    return result.filter { seen.insert($0.standardizedFileURL.path).inserted }
  }

  private func candidateRoots() -> [URL] {
    let fm = FileManager.default
    let xdg = ProcessInfo.processInfo.environment["XDG_CACHE_HOME"].flatMap { URL(fileURLWithPath: $0, isDirectory: true) }
    let appSupport = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
    let appCache = try? URL.hexApplicationSupport.appendingPathComponent("cache", isDirectory: true)
    let userCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache", isDirectory: true)
    return [xdg, appCache, appSupport, userCache].compactMap { $0 }
  }
}

private extension ParakeetModel {
  var asrVersion: AsrModelVersion {
    switch self {
    case .englishV2: return .v2
    case .multilingualV3: return .v3
    case .multilingualUltra: return .ultra
    }
  }
}

#else

actor ParakeetClient {
  func isModelAvailable(_ modelName: String) async -> Bool { false }
  func ensureLoaded(modelName: String, progress: @escaping (Progress) -> Void) async throws {
    throw NSError(
      domain: "Parakeet",
      code: -2,
      userInfo: [NSLocalizedDescriptionKey: String(localized: "Parakeet support not linked. Add Swift Package: https://github.com/FluidInference/FluidAudio.git and link FluidAudio to the app.")]
    )
  }
  func loadInstalled(modelName: String, progress: @escaping (Progress) -> Void) async throws {
    throw NSError(domain: "Parakeet", code: -2, userInfo: [NSLocalizedDescriptionKey: String(localized: "Parakeet support not linked.")])
  }
  func unload() {}
  func transcribe(_ url: URL) async throws -> TranscriptionOutput { throw NSError(domain: "Parakeet", code: -3, userInfo: [NSLocalizedDescriptionKey: String(localized: "Parakeet not available")]) }
  func transcribe(samples: [Float], options: RequestOptions, ctcDirectory: URL? = nil) async throws -> EngineResult {
    throw NSError(domain: "Parakeet", code: -3, userInfo: [NSLocalizedDescriptionKey: String(localized: "Parakeet not available")])
  }
  static func isCtcBoosterInstalled(at directory: URL = URL(fileURLWithPath: "/dev/null")) -> Bool { false }
  static func installCtcBooster(to directory: URL = URL(fileURLWithPath: "/dev/null"), progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {}
  static func removeCtcBooster(at directory: URL = URL(fileURLWithPath: "/dev/null")) throws {}
  func deleteCaches(modelName: String) async throws {}
}

#endif
