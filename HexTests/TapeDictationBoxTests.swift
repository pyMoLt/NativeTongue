import AVFoundation
import ComposableArchitecture
import HexCore
import XCTest

@testable import Hex

@MainActor
final class TapeDictationBoxTests: XCTestCase {
  private func output(_ text: String, timings: [TranscriptWordTiming] = []) -> DictationSessionOutput {
    let aligned = [AlignedUtterance(utterance: Utterance(id: 0, range: 0..<16_000, pauseBeforeMs: 900, pauseAfterMs: 900), text: text)]
    let document = DictationSessionProcessor.makeDocument(from: aligned, options: .init(mode: .literal, formatNumbers: false, boxOpen: true))
    return DictationSessionOutput(
      document: document,
      language: "de",
      text: document.render(.init(language: "de", mode: .literal)),
      markdown: document.render(.init(language: "de", mode: .literal, format: .markdown)),
      rawText: text,
      wordTimings: timings
    )
  }

  private func makeTempWav(seconds: Double = 1.0, amplitude: Float = 0.25) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tape-test-\(UUID().uuidString).wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(TapeTimeline.sampleRate), channels: 1)!
    let frames = AVAudioFrameCount(seconds * Double(TapeTimeline.sampleRate))
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    if let dst = buffer.floatChannelData?[0] {
      for i in 0..<Int(frames) {
        dst[i] = amplitude * Float(sin(2 * Double.pi * 220 * Double(i) / Double(TapeTimeline.sampleRate)))
      }
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return url
  }

  private func withTapeStyle(saveHistory: Bool = false, body: () async throws -> Void) async rethrows {
    @Shared(.hexSettings) var shared: HexSettings
    let previousStyle = shared.appearance.dictationBox.style
    let previousHistory = shared.saveTranscriptionHistory
    $shared.withLock {
      $0.appearance.dictationBox.style = .tape
      $0.saveTranscriptionHistory = saveHistory
    }
    defer {
      $shared.withLock {
        $0.appearance.dictationBox.style = previousStyle
        $0.saveTranscriptionHistory = previousHistory
      }
      TapeAudioPlayer.shared.stopAndRelease()
      TapeSessionAudioStore.shared.clear()
    }
    try await body()
  }

  func testTapeRecordRangeReplaceUndoRedoAndConfirmClearsAllAudio() async throws {
    try await withTapeStyle(saveHistory: true) {
      let pasted = LockIsolated<[RichPastePayload]>([])
      let savedAudioCalled = LockIsolated(false)
      let store = TestStore(initialState: DictationBoxFeature.State()) {
        DictationBoxFeature()
      } withDependencies: {
        $0.pasteboard.pasteRich = { payload in pasted.withValue { $0.append(payload) } }
        $0.lexicon.userLexicon = { UserLexicon() }
        $0.transcription.isModelDownloaded = { _ in false }
        $0.transcriptPersistence.save = { _, _, _, _, _ in
          savedAudioCalled.setValue(true)
          return Transcript(timestamp: Date(), text: "", audioPath: URL(fileURLWithPath: "/"), duration: 0)
        }
      }
      store.exhaustivity = .off

      await store.send(.present(targetBundleID: "com.apple.Notes", targetAppName: "Notes", mode: .literal))
      await store.receive(\.tapeInstalledModelsLoaded)
      XCTAssertTrue(store.state.isTapeStyle)

      // 1. First recording -> WAV is immediately deleted after loading into RAM.
      let wav1 = try makeTempWav(seconds: 2.0)
      await store.send(.dictationFinished(output("Erster Satz Punkt Zweiter Satz Punkt"), wav1))
      await store.receive(\.tapeApplied)
      XCTAssertFalse(FileManager.default.fileExists(atPath: wav1.path), "temporary WAV must be deleted immediately")
      XCTAssertEqual(store.state.text.string, "Erster Satz. Zweiter Satz.")
      XCTAssertEqual(store.state.tape.durationSec, 2.0, accuracy: 0.05)
      XCTAssertFalse(TapeSessionAudioStore.shared.timeline.isEmpty)

      // 2. Select range and re-record over it.
      await store.send(.tapeSelectRange(1.0..<2.0))
      XCTAssertTrue(store.state.tape.hasSelection)
      let wav2 = try makeTempWav(seconds: 1.5)
      await store.send(.dictationFinished(output("Korrigierter zweiter Satz Punkt"), wav2))
      await store.receive(\.tapeApplied)
      XCTAssertFalse(FileManager.default.fileExists(atPath: wav2.path))
      XCTAssertEqual(store.state.tape.durationSec, 2.5, accuracy: 0.1)
      XCTAssertTrue(store.state.text.string.contains("Korrigierter zweiter Satz."))
      XCTAssertTrue(store.state.tape.canUndo)

      // 3. Undo restores original 2 s clip and original text.
      await store.send(.tapeUndo)
      await store.receive(\.tapeApplied)
      XCTAssertEqual(store.state.tape.durationSec, 2.0, accuracy: 0.05)
      XCTAssertEqual(store.state.text.string, "Erster Satz. Zweiter Satz.")
      XCTAssertTrue(store.state.tape.canRedo)

      // 4. Redo brings replacement back.
      await store.send(.tapeRedo)
      await store.receive(\.tapeApplied)
      XCTAssertTrue(store.state.text.string.contains("Korrigierter zweiter Satz."))

      // 5. Confirm pastes full tape transcript, clears RAM audio, and persists NO audio file.
      await store.send(.confirmTapped)
      await store.receive(\.close)
      XCTAssertEqual(pasted.value.first?.plain, store.state.lastTranscript?.text)
      XCTAssertTrue(pasted.value.first?.plain.contains("Korrigierter zweiter Satz.") == true)
      XCTAssertFalse(savedAudioCalled.value, "Tape mode must never persist audio to disk")
      XCTAssertTrue(TapeSessionAudioStore.shared.timeline.isEmpty, "In-memory audio must be cleared on confirm")
    }
  }

  func testTapeRetranscribeWithAnotherModelUpdatesTextAndLabel() async throws {
    try await withTapeStyle {
      let store = TestStore(initialState: DictationBoxFeature.State()) {
        DictationBoxFeature()
      } withDependencies: {
        $0.lexicon.userLexicon = { UserLexicon() }
        $0.transcription.isModelDownloaded = { name in name == "parakeet-ultra-coreml" }
        $0.transcription.transcribeSamples = { _, _, _ in
          EngineResult(
            text: "Sauber neu transkribiert Punkt",
            words: [
              EngineWord(text: "Sauber", start: 0.1, end: 0.5, confidence: 0.99),
              EngineWord(text: "neu", start: 0.55, end: 0.8, confidence: 0.99),
              EngineWord(text: "transkribiert", start: 0.85, end: 1.5, confidence: 0.99),
              EngineWord(text: "Punkt", start: 1.55, end: 1.9, confidence: 0.99),
            ],
            detectedLanguage: "de"
          )
        }
      }
      store.exhaustivity = .off

      await store.send(.present(targetBundleID: nil, targetAppName: nil, mode: .literal))
      await store.receive(\.tapeInstalledModelsLoaded)
      XCTAssertEqual(store.state.tape.installedBatchModels, ["parakeet-ultra-coreml"])

      await store.send(.dictationFinished(output("Roh Entwurf"), try makeTempWav(seconds: 2.0)))
      await store.receive(\.tapeApplied)
      XCTAssertEqual(store.state.text.string, "Roh Entwurf")

      await store.send(.tapeRetranscribe(model: "parakeet-ultra-coreml", windowSec: nil))
      await store.receive(\.tapeApplied)
      XCTAssertEqual(store.state.text.string, "Sauber neu transkribiert.")
      XCTAssertNotNil(store.state.tape.activeModelName)
      XCTAssertFalse(store.state.tape.isRetranscribing)
    }
  }

  func testTapeWordSelectionMuteRateAndDiscardCleansAudio() async throws {
    try await withTapeStyle {
      let store = TestStore(initialState: DictationBoxFeature.State()) {
        DictationBoxFeature()
      } withDependencies: {
        $0.lexicon.userLexicon = { UserLexicon() }
        $0.transcription.isModelDownloaded = { _ in false }
      }
      store.exhaustivity = .off

      await store.send(.present(targetBundleID: nil, targetAppName: nil, mode: .literal))
      await store.receive(\.tapeInstalledModelsLoaded)
      await store.send(.dictationFinished(output("Eins zwei drei vier"), try makeTempWav(seconds: 2.0)))
      await store.receive(\.tapeApplied)
      XCTAssertEqual(store.state.tape.words.count, 4)

      // Tap first word -> seek; shift-tap third word -> marks audio range.
      let firstID = store.state.tape.words[0].id
      let thirdID = store.state.tape.words[2].id
      await store.send(.tapeWordTapped(firstID, extendSelection: false))
      await store.receive(\.tapeSeek)
      await store.send(.tapeWordTapped(thirdID, extendSelection: true))
      await store.receive(\.tapeSelectRange)
      XCTAssertTrue(store.state.tape.hasSelection)

      // Mute & playback speed cycle.
      await store.send(.tapeToggleMute)
      XCTAssertTrue(store.state.tape.isMuted)
      await store.send(.tapeCycleRate)
      XCTAssertEqual(store.state.tape.playbackRate, 1.25, accuracy: 0.01)

      // Delete selection shortens tape.
      let beforeDuration = store.state.tape.durationSec
      await store.send(.tapeDeleteSelection)
      await store.receive(\.tapeApplied)
      XCTAssertLessThan(store.state.tape.durationSec, beforeDuration)

      // Discard clears RAM audio immediately.
      await store.send(.discardConfirmed)
      await store.finish()
      XCTAssertFalse(store.state.isPresented)
      XCTAssertTrue(TapeSessionAudioStore.shared.timeline.isEmpty)
    }
  }
}
