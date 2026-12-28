import CoreML
import Dependencies
import DependenciesMacros
import FluidAudio
import Foundation
import HexCore

private let diarizationLogger = HexLog.models

/// Expected number of speakers in a file (Files options).
enum ExpectedSpeakers: String, CaseIterable, Equatable, Sendable {
  case automatic, two, three, fourOrMore

  var title: String {
    switch self {
    case .automatic: "Auto"
    case .two: "2"
    case .three: "3"
    case .fourOrMore: "4+"
    }
  }
}

struct DiarizationOptions: Equatable, Sendable {
  var speakers: ExpectedSpeakers = .automatic
  /// Max speed: larger segmentation batches (more memory, same result).
  var maxSpeed = false
}

/// Speaker separation for file transcription: FluidAudio's offline pipeline
/// (pyannote community-1 segmentation, WeSpeaker embeddings, VBx clustering,
/// Core ML). Models are downloaded only by `install`; `diarize` works strictly
/// offline from the installed files.
@DependencyClient
struct DiarizationClient {
  var isInstalled: @Sendable () async -> Bool = { false }
  var install: @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
  var remove: @Sendable () async throws -> Void
  var diarize: @Sendable (_ samples: [Float], _ options: DiarizationOptions) async throws -> [SpeakerTurn]
}

extension DiarizationClient: DependencyKey {
  static var liveValue: Self {
    let live = DiarizationLive()
    return Self(
      isInstalled: { await live.isInstalled() },
      install: { try await live.install(progress: $0) },
      remove: { try await live.remove() },
      diarize: { try await live.diarize($0, options: $1) }
    )
  }

  static let testValue = Self(
    isInstalled: { false },
    install: { _ in },
    remove: {},
    diarize: { _, _ in [] }
  )
}

extension DependencyValues {
  var diarization: DiarizationClient {
    get { self[DiarizationClient.self] }
    set { self[DiarizationClient.self] = newValue }
  }
}

actor DiarizationLive {
  /// Benchmarks only: install into and load from this folder instead of the models folder.
  nonisolated(unsafe) static var rootOverride: URL?

  static func directory() throws -> URL {
    try (rootOverride ?? URL.hexModelsDirectory).appendingPathComponent("diarizer-offline", isDirectory: true)
  }

  /// Models of the earlier streaming pipeline, replaced by the offline pipeline.
  static func legacyDirectory() throws -> URL {
    try URL.hexModelsDirectory.appendingPathComponent("diarizer", isDirectory: true)
  }

  /// All files the offline pipeline loads, below `directory()/speaker-diarization`.
  private func isComplete() -> Bool {
    guard let repo = try? Self.directory().appendingPathComponent(Repo.diarizer.folderName, isDirectory: true) else { return false }
    return ModelNames.OfflineDiarizer.requiredModels.allSatisfy {
      FileManager.default.fileExists(atPath: repo.appendingPathComponent($0).path)
    }
  }

  func isInstalled() -> Bool { isComplete() }

  /// Explicit, user-started download (pinned revision from FluidAudio).
  func install(progress: @escaping @Sendable (Double) -> Void) async throws {
    let directory = try Self.directory()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // The app keeps FluidAudio offline; only this explicit install may use the network.
    let previousOfflineMode = ModelHub.offlineMode
    ModelHub.offlineMode = false
    defer { ModelHub.offlineMode = previousOfflineMode }
    try await ModelHub.download(.diarizer, to: directory, variant: "offline") { value in
      progress(value.fractionCompleted)
    }
    guard isComplete() else {
      throw NSError(domain: "Diarization", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "The speaker separation download is incomplete.")])
    }
    // The previous pipeline's models are no longer used.
    if Self.rootOverride == nil, let legacy = try? Self.legacyDirectory(), FileManager.default.fileExists(atPath: legacy.path) {
      try? FileManager.default.removeItem(at: legacy)
    }
    diarizationLogger.notice("Speaker separation models installed")
  }

  func remove() throws {
    for directory in [try Self.directory(), try Self.legacyDirectory()] where FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.removeItem(at: directory)
    }
  }

  /// Loads the models for one file and frees them afterwards (at most one model
  /// family resident; files are rare, so the load is not kept).
  func diarize(_ samples: [Float], options: DiarizationOptions) async throws -> [SpeakerTurn] {
    guard isComplete() else {
      throw NSError(domain: "Diarization", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "Speaker separation is not installed. Install it in the Files options.")])
    }
    ModelHub.offlineMode = true
    let models = try await OfflineDiarizerModels.load(from: try Self.directory())
    let manager = OfflineDiarizerManager(config: Self.config(options))
    manager.initialize(models: models)
    let result = try await manager.process(audio: samples)
    var indices: [String: Int] = [:]
    return result.segments.map { segment in
      if indices[segment.speakerId] == nil { indices[segment.speakerId] = indices.count }
      return SpeakerTurn(start: Double(segment.startTimeSeconds), end: Double(segment.endTimeSeconds), speaker: indices[segment.speakerId]!)
    }
  }

  /// Batch 8 keeps the segmentation peak near 100 MB with the same output;
  /// max speed uses 32 windows per call.
  static func config(_ options: DiarizationOptions) -> OfflineDiarizerConfig {
    var config = OfflineDiarizerConfig.default
    config.segmentation.batchSize = options.maxSpeed ? 32 : 8
    switch options.speakers {
    case .automatic: break
    case .two: config = config.withSpeakers(exactly: 2)
    case .three: config = config.withSpeakers(exactly: 3)
    case .fourOrMore: config = config.withSpeakers(min: 4)
    }
    return config
  }
}
