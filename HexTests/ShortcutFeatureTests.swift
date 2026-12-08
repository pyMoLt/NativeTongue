import ComposableArchitecture
import Foundation
import HexCore
import Sauce
import XCTest

@testable import Hex

@MainActor
final class ShortcutFeatureTests: XCTestCase {
  func testGlobalShortcutMatcherRoutesAllActionsAndRespectsCommandModeFlag() {
    var settings = HexSettings()
    settings.pasteLastTranscriptHotkey = HotKey(key: .v, modifiers: [.option, .shift])
    settings.commandModeHotkey = HotKey(key: .k, modifiers: [.option, .shift])
    settings.postProcessing.enabled = false
    settings.postProcessing.commandModeEnabled = true
    settings.setShortcut(HotKey(key: .c, modifiers: [.option, .shift]), for: .copyLastTranscript)
    settings.setShortcut(HotKey(key: .m, modifiers: [.option, .shift]), for: .cycleMode)
    settings.setShortcut(HotKey(key: .one, modifiers: [.option, .shift]), for: .normalMode)
    settings.setShortcut(HotKey(key: .two, modifiers: [.option, .shift]), for: .literalMode)
    settings.setShortcut(HotKey(key: .three, modifiers: [.option, .shift]), for: .streamingMode)
    settings.setShortcut(HotKey(key: .b, modifiers: [.option, .shift]), for: .dictationBox)
    settings.setShortcut(HotKey(key: .p, modifiers: [.option, .shift]), for: .menuPanel)

    let mods: Modifiers = [Modifier(kind: .option, side: .left), Modifier(kind: .shift, side: .right)]
    func match(_ key: Key) -> AppFeature.Action? {
      AppFeature.globalShortcutAction(for: KeyEvent(key: key, modifiers: mods), settings: settings)
    }

    // Command Mode is off while AI post-processing is disabled.
    XCTAssertNil(match(.k))
    settings.postProcessing.enabled = true
    if case .commandModeTriggered = match(.k) {} else { XCTFail("Expected commandModeTriggered") }

    if case .pasteLastTranscript = match(.v) {} else { XCTFail("Expected pasteLastTranscript") }
    if case .copyLastTranscript = match(.c) {} else { XCTFail("Expected copyLastTranscript") }
    if case .cycleDictationMode = match(.m) {} else { XCTFail("Expected cycleDictationMode") }
    if case .switchDictationMode(.normal) = match(.one) {} else { XCTFail("Expected normal") }
    if case .switchDictationMode(.literal) = match(.two) {} else { XCTFail("Expected literal") }
    if case .switchDictationMode(.streaming) = match(.three) {} else { XCTFail("Expected streaming") }
    if case .toggleDictationBox = match(.b) {} else { XCTFail("Expected toggleDictationBox") }
    if case .toggleMenuPanel = match(.p) {} else { XCTFail("Expected toggleMenuPanel") }
    XCTAssertNil(match(.z))
  }

  func testCycleAndDirectModeSwitchUpdateSettingsAndPostHUDNotification() async {
    var settings = HexSettings()
    settings.dictationMode = .normal
    settings.selectedModel = "parakeet-ultra-coreml"
    settings.literalModel = "openai_whisper-large-v3-v20240930_turbo"

    var payloads: [ModeHUDPayload] = []
    let token = NotificationCenter.default.addObserver(forName: .showModeHUD, object: nil, queue: .main) { note in
      if let payload = note.userInfo?["payload"] as? ModeHUDPayload {
        MainActor.assumeIsolated { payloads.append(payload) }
      }
    }
    defer { NotificationCenter.default.removeObserver(token) }

    var state = AppFeature.State()
    state.$hexSettings.withLock { $0 = settings }
    let store = Store(initialState: state) { AppFeature() }

    await store.send(.cycleDictationMode).finish()
    XCTAssertEqual(store.hexSettings.dictationMode, .literal)

    await store.send(.cycleDictationMode).finish()
    XCTAssertEqual(store.hexSettings.dictationMode, .streaming)

    await store.send(.switchDictationMode(.normal)).finish()
    XCTAssertEqual(store.hexSettings.dictationMode, .normal)

    XCTAssertEqual(payloads.map(\.title), ["Literal", "Streaming", "Normal"])
    XCTAssertEqual(payloads.first?.symbol, "text.quote")
    XCTAssertEqual(payloads.last?.symbol, "waveform")
  }

  func testCopyLastTranscriptUsesInMemoryLastTranscriptAndPostsCopiedHUD() async {
    let copied = LockIsolated<[String]>([])
    var hudPayloads: [ModeHUDPayload] = []
    let token = NotificationCenter.default.addObserver(forName: .showModeHUD, object: nil, queue: .main) { note in
      if let payload = note.userInfo?["payload"] as? ModeHUDPayload {
        MainActor.assumeIsolated { hudPayloads.append(payload) }
      }
    }
    defer { NotificationCenter.default.removeObserver(token) }

    @Shared(.lastTranscript) var lastTranscript: LastTranscript? = nil
    $lastTranscript.withLock { $0 = LastTranscript(text: "Hello from memory.", date: Date(), appName: "Notes") }
    defer { $lastTranscript.withLock { $0 = nil } }

    let store = Store(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
      $0.pasteboard.copy = { text in copied.withValue { $0.append(text) } }
    }

    await store.send(.copyLastTranscript).finish()
    XCTAssertEqual(copied.value, ["Hello from memory."])
    XCTAssertEqual(hudPayloads, [.copied])
  }

  func testQuickLearnFromMenuPanelAndHistorySavesEntryToLexicon() async {
    let added = LockIsolated<[LexiconEntry]>([])
    let entry = QuickLearnEntryBuilder.makeEntry(misheard: "Gwen", correct: "Qwen", language: "de", profile: .technical)!

    let appStore = Store(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
      $0.lexicon.addUserEntries = { entries in added.withValue { $0.append(contentsOf: entries) } }
      $0.lexicon.userLexicon = { UserLexicon(entries: [entry], snippetExamplesAdded: true) }
      $0.lexicon.installedPacks = { [] }
    }
    await appStore.send(.quickLearnWord(entry)).finish()
    XCTAssertEqual(added.value, [entry])

    let historyStore = TestStore(initialState: HistoryFeature.State()) { HistoryFeature() } withDependencies: {
      $0.lexicon.addUserEntries = { entries in added.withValue { $0.append(contentsOf: entries) } }
    }
    historyStore.exhaustivity = .off
    await historyStore.send(.quickLearnWord(entry))
    await historyStore.finish()
    XCTAssertEqual(added.value.count, 2)
  }

  func testSettingsCaptureRequiresModifierAndCancelsOnEscape() async {
    var state = SettingsFeature.State()
    state.$hexSettings.withLock { $0 = HexSettings() }
    let store = Store(initialState: state) { SettingsFeature() }

    await store.send(.startSettingGlobalShortcut(.cycleMode)).finish()
    XCTAssertEqual(store.capturingShortcutSlot, .cycleMode)

    // Bare key without modifier must be ignored.
    await store.send(.keyEvent(KeyEvent(key: .m, modifiers: []))).finish()
    XCTAssertEqual(store.capturingShortcutSlot, .cycleMode)
    XCTAssertNil(store.hexSettings.shortcut(for: .cycleMode))

    // Modifier + key saves normalized shortcut and ends capture.
    await store.send(.keyEvent(KeyEvent(key: .m, modifiers: [Modifier(kind: .option, side: .left), .shift]))).finish()
    XCTAssertNil(store.capturingShortcutSlot)
    XCTAssertEqual(store.hexSettings.shortcut(for: .cycleMode), HotKey(key: .m, modifiers: [.option, .shift]))

    // Escape cancels an active capture without overwriting the shortcut.
    await store.send(.startSettingGlobalShortcut(.cycleMode)).finish()
    await store.send(.keyEvent(KeyEvent(key: .escape, modifiers: []))).finish()
    XCTAssertNil(store.capturingShortcutSlot)
    XCTAssertEqual(store.hexSettings.shortcut(for: .cycleMode), HotKey(key: .m, modifiers: [.option, .shift]))

    // Clear removes the shortcut.
    await store.send(.clearGlobalShortcut(.cycleMode)).finish()
    XCTAssertNil(store.hexSettings.shortcut(for: .cycleMode))
  }
}
