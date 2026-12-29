import ComposableArchitecture
import HexCore
import LocalLLM
import XCTest

@testable import Hex

/// Idle unload must not hit a model that is in use again.
final class IdleUnloadTests: XCTestCase {
  func testCancelInvalidatesATimerThatAlreadyFired() async {
    let owner = TimerOwner()
    await owner.scheduleNow()
    await owner.cancelBeforeTheFiredCallRuns()
    try? await Task.sleep(for: .milliseconds(100))
    let unloads = await owner.unloads
    XCTAssertEqual(unloads, 0)

    await owner.scheduleNow()
    try? await Task.sleep(for: .milliseconds(100))
    let later = await owner.unloads
    XCTAssertEqual(later, 1)
  }

  /// Overview → Activity shows the countdown from the timer's deadline.
  func testDeadlineFollowsScheduleAndCancel() {
    var timer = IdleUnloadTimer()
    XCTAssertNil(timer.deadline)
    timer.schedule(after: .seconds(120)) { _ in }
    let deadline = timer.deadline
    XCTAssertNotNil(deadline)
    XCTAssertEqual(deadline?.timeIntervalSinceNow ?? 0, 120, accuracy: 2)
    timer.cancel()
    XCTAssertNil(timer.deadline)
  }

  /// Second ✨ right after the first with "unload after each task": the unload
  /// of the first job must not pull the model away from the second.
  func testBackToBackPolishWithUnloadAfterEachTask() async throws {
    var settings = PostProcessingSettings()
    settings.unloadPolicy = .afterEachTask
    let modelID = "qwen35-2b-8bit"
    guard let descriptor = LLMModelCatalog.descriptor(id: modelID, settings: settings),
          LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: LLMHost.baseDirectory)
    else { throw XCTSkip("Qwen 2B is not installed") }
    let host = LLMHost()
    let request = PolishRequest(text: "das ist ein kurzer test ohne punkt", style: AIStyleCatalog.clean, modelID: modelID, settings: settings)
    async let first = host.polish(request, keepAIResultOnIssues: true, onText: nil)
    try await Task.sleep(for: .milliseconds(20))
    async let second = host.polish(request, keepAIResultOnIssues: true, onText: nil)
    let results = await [first, second]
    XCTAssertFalse(results[0].failed)
    XCTAssertFalse(results[1].failed)
    let third = await host.polish(request, keepAIResultOnIssues: true, onText: nil)
    XCTAssertFalse(third.failed)
    try await Task.sleep(for: .milliseconds(300))
    let loaded = await host.currentModelID()
    XCTAssertNil(loaded, "after the last task the model is unloaded")
  }
}

/// The speech model's idle time reaches the engine without a visit to a settings page.
@MainActor
final class IdleUnloadSettingsTests: XCTestCase {
  func testImportPassesTheIdleTimeToTheSpeechEngine() async throws {
    let configured = LockIsolated<[Int]>([])
    var current = HexSettings()
    current.idleUnloadMinutes = 10
    var imported = HexSettings()
    imported.idleUnloadMinutes = 0
    let transfer = SettingsTransfer(settings: imported, userLexicon: UserLexicon(entries: []))
    // AppFeature.State is not Equatable, so a plain store with test dependencies runs the reducer.
    let store = Store(initialState: AppFeature.State(
      hexSettings: Shared(value: current),
      modelBootstrapState: Shared(value: ModelBootstrapState(isModelReady: true))
    )) {
      AppFeature()
    } withDependencies: {
      $0.transcription.configureIdleUnload = { minutes in configured.withValue { $0.append(minutes) } }
      $0.lexicon.saveUserLexicon = { _ in }
      $0.lexicon.warmUp = { _ in }
    }

    let task = store.send(.settingsImported(transfer))
    for _ in 0..<50 where configured.value.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertEqual(configured.value, [0], "the imported value replaces the old one in the engine")
    XCTAssertEqual(store.withState(\.hexSettings.idleUnloadMinutes), 0)
    task.cancel()
  }

  /// Text model after the last job, with and without the Low Energy switch.
  func testTextModelUnloadDelayInLowEnergy() {
    func delay(_ policy: LLMUnloadPolicy, idle: Int = 5, lowEnergy: Int?, preload: Bool = false) -> Int? {
      LLMHost.unloadDelayMinutes(policy: policy, idleMinutes: idle, lowEnergyMinutes: lowEnergy, afterPreload: preload)
    }
    // Switch off (or not in Low Energy): only the memory setting counts.
    XCTAssertNil(delay(.never, lowEnergy: nil))
    XCTAssertEqual(delay(.afterIdle, idle: 10, lowEnergy: nil), 10)
    XCTAssertEqual(delay(.afterEachTask, lowEnergy: nil), 0)
    // Switch on in Low Energy: at most 2 minutes, never longer than the memory setting.
    XCTAssertEqual(delay(.never, lowEnergy: 2), 2)
    XCTAssertEqual(delay(.afterIdle, idle: 10, lowEnergy: 2), 2)
    XCTAssertEqual(delay(.afterIdle, idle: 1, lowEnergy: 2), 1)
    XCTAssertEqual(delay(.afterEachTask, lowEnergy: 2), 0, "after each task is stricter")
    // A hotkey preload keeps the model for the dictation that follows.
    XCTAssertNil(delay(.afterEachTask, lowEnergy: 2, preload: true))
    XCTAssertEqual(delay(.afterIdle, idle: 5, lowEnergy: nil, preload: true), 5)
  }
}

private actor TimerOwner {
  private var timer = IdleUnloadTimer()
  private(set) var unloads = 0

  func scheduleNow() {
    timer.schedule(after: .zero) { [weak self] generation in
      await self?.fired(generation)
    }
  }

  /// Bumps the generation; the already started timer still calls `fired`.
  func cancelBeforeTheFiredCallRuns() { timer.cancel() }

  private func fired(_ generation: UInt64) {
    guard timer.isCurrent(generation) else { return }
    timer.detach()
    unloads += 1
  }
}
