import AVFoundation
import ComposableArchitecture
import HexCore
import XCTest

@testable import Hex

@MainActor
final class FileTranscriptionTests: XCTestCase {
  func testSupportedFilesAreLocalAudioOrVideo() {
    XCTAssertTrue(AudioImportFileValidator.isSupportedAudioFile(URL(fileURLWithPath: "/private/tmp/a.wav")))
    XCTAssertTrue(AudioImportFileValidator.isSupportedAudioFile(URL(fileURLWithPath: "/private/tmp/a.m4a")))
    XCTAssertTrue(AudioImportFileValidator.isSupportedAudioFile(URL(fileURLWithPath: "/private/tmp/a.mov")))
    XCTAssertFalse(AudioImportFileValidator.isSupportedAudioFile(URL(fileURLWithPath: "/private/tmp/a.txt")))
    XCTAssertFalse(AudioImportFileValidator.isSupportedAudioFile(URL(string: "https://example.com/a.wav")!))
  }

  /// Two tone bursts separated by silence → two segments with timestamps.
  private static func makeToneFile() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("file-test-\(UUID().uuidString).wav")
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    var samples = [Float](repeating: 0, count: 16_000 / 2)
    for burst in 0..<2 {
      samples += (0..<24_000).map { 0.3 * sinf(Float($0 + burst) * 2 * .pi * 220 / 16_000) }
      samples += [Float](repeating: 0, count: 16_000)
    }
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return url
  }

  func testMediaLoaderReadsSixteenKilohertzMono() async throws {
    let url = try Self.makeToneFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let samples = try await MediaAudioLoader.loadSamples(from: url)
    XCTAssertEqual(Double(samples.count) / 16_000, 5.5, accuracy: 0.05)
  }

  func testQueueTranscribesFileIntoTimedSegments() async throws {
    let url = try Self.makeToneFile()
    defer { try? FileManager.default.removeItem(at: url) }
    var settings = HexSettings()
    settings.selectedModel = "qwen3-asr-1.7b-8bit-mlx"   // no word timings → per-utterance decoding
    settings.outputLanguage = "de"
    let calls = LockIsolated(0)
    let store = TestStore(initialState: FileTranscriptionFeature.State(hexSettings: Shared(value: settings))) {
      FileTranscriptionFeature()
    } withDependencies: {
      $0.transcription.transcribeSamples = { _, _, _ in
        calls.withValue { $0 += 1 }
        return EngineResult(text: calls.value == 1 ? "erster Teil" : "zweiter Teil", detectedLanguage: "de")
      }
      $0.lexicon.corrector = { _ in nil }
      $0.lexicon.biasTerms = { _ in [] }
      $0.transcriptionTiming.sleep = { _ in }
    }
    store.exhaustivity = .off
    await store.send(.addFiles([url, URL(fileURLWithPath: "/private/tmp/notes.txt")]))
    await store.receive(\.processNext)
    await store.receive(\.jobFinished, timeout: .seconds(10))
    let job = try XCTUnwrap(store.state.jobs.first)
    XCTAssertEqual(store.state.jobs.count, 1)
    XCTAssertEqual(job.status, .done)
    XCTAssertEqual(job.segments.map(\.text), ["erster Teil", "zweiter Teil"])
    XCTAssertEqual(job.segments[0].start, 0.35, accuracy: 0.2)
    XCTAssertEqual(job.segments[1].start, 2.85, accuracy: 0.2)
    XCTAssertEqual(calls.value, 2)
    XCTAssertNotNil(store.state.errorMessage)  // the .txt file was skipped

    await store.send(.renameSpeaker(job.id, speaker: 0, name: "Anna"))
    await store.send(.editSegment(job.id, segment: 1, text: "Zweiter Teil, korrigiert."))
    XCTAssertEqual(store.state.jobs.first?.segments[1].text, "Zweiter Teil, korrigiert.")
  }

  // MARK: Editor

  private func finishedJob(speakers: Bool = false) -> FileTranscriptionFeature.Job {
    FileTranscriptionFeature.Job(
      id: UUID(), url: URL(fileURLWithPath: "/private/tmp/meeting.m4a"), name: "meeting.m4a", status: .done,
      segments: [
        TranscriptSegment(id: 0, start: 0, end: 2, text: "Hallo zusammen.", speaker: speakers ? 0 : nil),
        TranscriptSegment(id: 1, start: 2.5, end: 5, text: "Danke, gerne.", speaker: speakers ? 1 : nil),
      ],
      diarize: speakers, mode: .normal, modelID: "parakeet-ultra-coreml"
    )
  }

  func testLiteralFilesUseTheLiteralModelAndChosenLanguageAndProfile() async throws {
    let url = try Self.makeToneFile()
    defer { try? FileManager.default.removeItem(at: url) }
    var settings = HexSettings()
    settings.selectedModel = "qwen3-asr-1.7b-8bit-mlx"
    settings.literalModel = "openai_whisper-large-v3-v20240930_turbo"
    settings.outputLanguage = "de"
    let models = LockIsolated<[String]>([])
    let languages = LockIsolated<[String?]>([])
    var state = FileTranscriptionFeature.State(hexSettings: Shared(value: settings))
    state.modeForFiles = .literal
    state.languageForFiles = .english
    state.profileForFiles = .technical
    let store = TestStore(initialState: state) { FileTranscriptionFeature() } withDependencies: {
      $0.transcription.transcribeSamples = { _, model, options in
        models.withValue { $0.append(model) }
        languages.withValue { $0.append(options.language) }
        return EngineResult(text: "eins", detectedLanguage: "en")
      }
      $0.lexicon.corrector = { _ in nil }
      $0.lexicon.biasTerms = { _ in [] }
      $0.transcriptionTiming.sleep = { _ in }
    }
    store.exhaustivity = .off
    await store.send(.addFiles([url]))
    await store.receive(\.jobFinished, timeout: .seconds(10))
    let job = try XCTUnwrap(store.state.jobs.first)
    XCTAssertEqual(job.modelID, "openai_whisper-large-v3-v20240930_turbo")
    XCTAssertEqual(job.language, "en")
    XCTAssertEqual(job.profile, .technical)
    XCTAssertEqual(Set(models.value), ["openai_whisper-large-v3-v20240930_turbo"])
    XCTAssertEqual(Set(languages.value), ["en"])
    XCTAssertTrue(FileTranscriptionView.details(job).contains("Literal"))

    // An explicit model wins over the mode's active model.
    await store.send(.installedModelsLoaded(["qwen3-asr-1.7b-8bit-mlx"]))
    await store.send(.binding(.set(\.modelForFiles, "qwen3-asr-1.7b-8bit-mlx")))
    XCTAssertEqual(store.state.resolvedModel, "qwen3-asr-1.7b-8bit-mlx")
    await store.send(.binding(.set(\.modelForFiles, "")))
    await store.send(.binding(.set(\.modeForFiles, .normal)))
    XCTAssertEqual(store.state.resolvedModel, "qwen3-asr-1.7b-8bit-mlx")
  }

  func testSpeakersCanBeSeparatedAfterwardsWithoutTranscribingAgain() async throws {
    let url = try Self.makeToneFile()
    defer { try? FileManager.default.removeItem(at: url) }
    var job = finishedJob()
    job.url = url
    var state = FileTranscriptionFeature.State()
    state.jobs = [job]
    state.isDiarizationInstalled = true
    state.expectedSpeakers = .two
    let transcribed = LockIsolated(0)
    let options = LockIsolated<DiarizationOptions?>(nil)
    let saved = LockIsolated<[[FileTranscriptRecord]]>([])
    let store = TestStore(initialState: state) { FileTranscriptionFeature() } withDependencies: {
      $0.transcription.transcribeSamples = { _, _, _ in
        transcribed.withValue { $0 += 1 }
        return EngineResult(text: "")
      }
      $0.diarization.diarize = { _, value in
        options.setValue(value)
        return [SpeakerTurn(start: 0, end: 2.2, speaker: 5), SpeakerTurn(start: 2.2, end: 6, speaker: 2)]
      }
      $0.fileTranscriptStorage.save = { records in saved.withValue { $0.append(records) } }
      $0.transcriptionTiming.sleep = { _ in }
    }
    store.exhaustivity = .off
    XCTAssertTrue(job.canSeparateSpeakers)
    await store.send(.separateSpeakers(job.id))
    XCTAssertEqual(store.state.jobs[id: job.id]?.isSeparatingSpeakers, true)
    await store.receive(\.speakersSeparated, timeout: .seconds(10))
    let separated = try XCTUnwrap(store.state.jobs[id: job.id])
    XCTAssertEqual(separated.segments.map(\.speaker), [0, 1])
    XCTAssertEqual(separated.segments.map(\.text), ["Hallo zusammen.", "Danke, gerne."])
    XCTAssertFalse(separated.canSeparateSpeakers)
    XCTAssertEqual(options.value?.speakers, .two)
    XCTAssertEqual(transcribed.value, 0)
    await store.receive(\.persist)
    await store.finish()
    XCTAssertEqual(saved.value.last?.first?.segments.map(\.speaker), [0, 1])
  }

  func testFinishedTranscriptsArePersistedRestoredAndCleared() async throws {
    let saved = LockIsolated<[[FileTranscriptRecord]]>([])
    var job = finishedJob(speakers: true)
    job.speakerNames = [1: "Anna"]
    job.ai = .init(styleName: "Meeting notes", styleSymbol: "list.bullet", text: "Notizen", isRunning: false)
    let record = try XCTUnwrap(FileTranscriptionFeature.record(from: job))
    let store = TestStore(initialState: FileTranscriptionFeature.State()) { FileTranscriptionFeature() } withDependencies: {
      $0.fileTranscriptStorage.load = { [record] }
      $0.fileTranscriptStorage.save = { records in saved.withValue { $0.append(records) } }
      $0.diarization.isInstalled = { false }
      $0.transcription.isModelDownloaded = { _ in false }
      $0.transcriptionTiming.sleep = { _ in }
    }
    store.exhaustivity = .off
    await store.send(.task)
    await store.receive(\.restored)
    let restored = try XCTUnwrap(store.state.jobs.first)
    XCTAssertEqual(restored.status, .done)
    XCTAssertEqual(restored.speakerNames, [1: "Anna"])
    XCTAssertEqual(restored.ai?.text, "Notizen")
    XCTAssertEqual(restored.ai?.isRunning, false)
    XCTAssertEqual(store.state.selectedJobID, restored.id)
    // A second task (page shown again) does not restore twice.
    await store.send(.task)
    XCTAssertEqual(store.state.jobs.count, 1)

    await store.send(.renameSpeaker(restored.id, speaker: 0, name: "Ben"))
    await store.receive(\.persist)
    await store.finish()
    XCTAssertEqual(saved.value.last?.first?.speakerNameMap, [0: "Ben", 1: "Anna"])

    await store.send(.clearCompleted)
    XCTAssertTrue(store.state.jobs.isEmpty)
    XCTAssertNil(store.state.selectedJobID)
    await store.receive(\.persist)
    await store.finish()
    XCTAssertEqual(saved.value.last, [])
    // Unfinished jobs are never stored.
    var running = finishedJob()
    running.status = .transcribing(0.5)
    XCTAssertNil(FileTranscriptionFeature.record(from: running))
  }

  func testCopyTemplatesAndAutoAIAfterTranscription() async throws {
    let copied = LockIsolated<[String]>([])
    var settings = HexSettings()
    settings.postProcessing.enabled = true
    var job = finishedJob(speakers: true)
    job.status = .transcribing(0.9)
    job.autoAIStyleID = "clean"
    var state = FileTranscriptionFeature.State(hexSettings: Shared(value: settings))
    state.jobs = [job]
    let store = TestStore(initialState: state) { FileTranscriptionFeature() } withDependencies: {
      $0.pasteboard.copy = { text in copied.withValue { $0.append(text) } }
      $0.transcriptionTiming.sleep = { _ in }
    }
    store.exhaustivity = .off
    await store.send(.jobFinished(job.id, job.segments))
    await store.receive(\.aiRun)
    await store.send(.copy(job.id, .markdownTimestamps))
    await store.finish()
    XCTAssertTrue(copied.value.last?.contains("**[0:02]** Danke, gerne.") ?? false)
    XCTAssertTrue(copied.value.last?.hasPrefix("# meeting") ?? false)
  }
}
