import ComposableArchitecture
import Foundation
import HexCore
import XCTest

@testable import Hex

/// The stop key while the AI works on a Normal dictation: the first press stops only the AI
/// and the recognised text is inserted; a second press right after cancels the dictation.
@MainActor
final class StopKeyTests: XCTestCase {
  private static let raw = "also das ist der erste Satz und dann kommt noch ein zweiter Satz dazu"

  private func makeStore(stopAIFirst: Bool, stopped: LockIsolated<Int>, pasted: LockIsolated<String?>) -> TestStoreOf<TranscriptionFeature> {
    var settings = HexSettings()
    settings.dictationMode = .normal
    settings.postProcessing.enabled = true
    settings.postProcessing.autoEnabled = true
    settings.postProcessing.minimumWords = 1
    settings.postProcessing.autoModel = "qwen35-4b-4bit"
    settings.stopAIFirst = stopAIFirst
    let state = TranscriptionFeature.State(
      hexSettings: Shared(value: settings),
      isRemappingScratchpadFocused: false,
      modelBootstrapState: Shared(value: .init(isModelReady: true)),
      transcriptionHistory: Shared(value: .init())
    )
    // The AI only returns once it is stopped, then with the original text.
    let release = AsyncStream<Void>.makeStream()
    let store = TestStore(initialState: state) {
      TranscriptionFeature()
    } withDependencies: {
      $0.lexicon.userLexicon = { UserLexicon() }
      $0.llm.polish = { request, _, _ in
        for await _ in release.stream { break }
        return PolishOutcome(text: request.text, original: request.text, aiText: nil, issues: [], failed: false)
      }
      $0.llm.stopCurrent = {
        stopped.withValue { $0 += 1 }
        release.continuation.yield(())
      }
      $0.pasteboard.paste = { text in pasted.setValue(text) }
      $0.soundEffects.play = { _ in }
      $0.sleepManagement.preventSleep = { _ in }
      $0.sleepManagement.allowSleep = {}
    }
    store.exhaustivity = .off
    return store
  }

  func testFirstPressStopsOnlyTheAI() async throws {
    let stopped = LockIsolated(0)
    let pasted = LockIsolated<String?>(nil)
    let store = makeStore(stopAIFirst: true, stopped: stopped, pasted: pasted)
    let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("stop-\(UUID().uuidString).wav")
    await store.send(.sessionTranscriptionResult(
      DictationSessionOutput(document: DictationDocument(), language: "de", text: Self.raw), audioURL, 3, isRecovery: false
    ))
    XCTAssertTrue(store.state.isPolishing)
    await store.send(.cancel)
    await store.receive(\.polishCompleted)
    await store.finish()
    XCTAssertEqual(stopped.value, 1)
    XCTAssertEqual(pasted.value?.trimmingCharacters(in: .whitespaces), Self.raw)
  }

  func testWithoutAIFirstThePressCancelsEverything() async throws {
    let stopped = LockIsolated(0)
    let pasted = LockIsolated<String?>(nil)
    let store = makeStore(stopAIFirst: false, stopped: stopped, pasted: pasted)
    let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("stop-\(UUID().uuidString).wav")
    await store.send(.sessionTranscriptionResult(
      DictationSessionOutput(document: DictationDocument(), language: "de", text: Self.raw), audioURL, 3, isRecovery: false
    ))
    await store.send(.cancel)
    await store.finish()
    XCTAssertEqual(stopped.value, 0)
    XCTAssertNil(pasted.value)
    XCTAssertFalse(store.state.isPolishing)
  }
}
