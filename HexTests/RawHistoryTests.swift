import ComposableArchitecture
import Foundation
import HexCore
import XCTest

@testable import Hex

/// After automatic AI post-processing the AI text is inserted, while the history and
/// "Copy last transcript" keep the recognised text.
@MainActor
final class RawHistoryTests: XCTestCase {
  func testHistoryAndLastTranscriptKeepTheRecognisedText() async throws {
    let raw = "also das ist der erste Satz und dann kommt noch ein zweiter Satz dazu"
    let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("raw-history-\(UUID().uuidString).wav")
    let saved = LockIsolated<String?>(nil)
    let pasted = LockIsolated<String?>(nil)
    var settings = HexSettings()
    settings.saveTranscriptionHistory = true
    settings.dictationMode = .normal
    settings.postProcessing.enabled = true
    settings.postProcessing.autoEnabled = true
    settings.postProcessing.minimumWords = 1
    settings.postProcessing.autoModel = "qwen35-4b-4bit"
    let state = TranscriptionFeature.State(
      hexSettings: Shared(value: settings),
      isRemappingScratchpadFocused: false,
      modelBootstrapState: Shared(value: .init(isModelReady: true)),
      transcriptionHistory: Shared(value: .init())
    )
    let store = TestStore(initialState: state) {
      TranscriptionFeature()
    } withDependencies: {
      $0.lexicon.userLexicon = { UserLexicon() }
      $0.llm.polish = { request, _, _ in
        PolishOutcome(text: "Der erste Satz.", original: request.text, aiText: "Der erste Satz.", issues: [], failed: false)
      }
      $0.transcriptPersistence.save = { text, audioURL, duration, bundleID, appName in
        saved.setValue(text)
        return Transcript(timestamp: Date(), text: text, audioPath: audioURL, duration: duration, sourceAppBundleID: bundleID, sourceAppName: appName)
      }
      $0.pasteboard.paste = { text in pasted.setValue(text) }
      $0.soundEffects.play = { _ in }
    }
    store.exhaustivity = .off

    await store.send(.sessionTranscriptionResult(
      DictationSessionOutput(document: DictationDocument(), language: "de", text: raw), audioURL, 3, isRecovery: false
    ))
    await store.receive(\.polishCompleted)
    await store.finish()

    XCTAssertEqual(pasted.value?.trimmingCharacters(in: .whitespaces), "Der erste Satz.")
    XCTAssertEqual(saved.value, raw)
    XCTAssertEqual(store.state.lastTranscript?.text.trimmingCharacters(in: .whitespaces), raw)
  }
}
