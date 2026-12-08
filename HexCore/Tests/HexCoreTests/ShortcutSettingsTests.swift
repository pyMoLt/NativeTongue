import Foundation
import Sauce
import Testing
@testable import HexCore

@Suite("ShortcutSettings & QuickLearn")
struct ShortcutSettingsTests {
	@Test("DictationMode cycles Normal -> Literal -> Streaming -> Normal")
	func modeCyclesInOrder() {
		#expect(DictationMode.normal.next == .literal)
		#expect(DictationMode.literal.next == .streaming)
		#expect(DictationMode.streaming.next == .normal)
	}

	@Test("HexSettings decodes legacy payloads without globalShortcuts")
	func legacySettingsDecodeDefaultsToNilShortcuts() throws {
		let data = Data("{\"dictationMode\":\"literal\"}".utf8)
		let decoded = try JSONDecoder().decode(HexSettings.self, from: data)
		#expect(decoded.dictationMode == .literal)
		#expect(decoded.globalShortcuts == GlobalShortcuts())
		#expect(decoded.shortcut(for: .cycleMode) == nil)
		#expect(decoded.shortcut(for: .copyLastTranscript) == nil)
		#expect(decoded.shortcut(for: .dictationBox) == nil)
		#expect(decoded.shortcut(for: .menuPanel) == nil)
	}

	@Test("HexSettings round-trips new globalShortcuts via unified slot API")
	func globalShortcutsRoundTrip() throws {
		var settings = HexSettings()
		let cycle = HotKey(key: .m, modifiers: [.option, .shift])
		let copy = HotKey(key: .c, modifiers: [.option, .shift])
		settings.setShortcut(cycle, for: .cycleMode)
		settings.setShortcut(copy, for: .copyLastTranscript)
		let encoded = try JSONEncoder().encode(settings)
		let decoded = try JSONDecoder().decode(HexSettings.self, from: encoded)
		#expect(decoded.shortcut(for: .cycleMode) == cycle)
		#expect(decoded.shortcut(for: .copyLastTranscript) == copy)
		#expect(decoded.shortcut(for: .dictationBox) == nil)
	}

	@Test("shortcutConflicts detects collisions ignoring modifier side and skips disabled Command Mode")
	func detectsConflictsAccurately() {
		var settings = HexSettings()
		settings.hotkey = HotKey(key: .space, modifiers: [Modifier(kind: .option, side: .left)])
		settings.pasteLastTranscriptHotkey = HotKey(key: .v, modifiers: [.option, .shift])
		settings.setShortcut(HotKey(key: .v, modifiers: [Modifier(kind: .option, side: .right), .shift]), for: .copyLastTranscript)
		settings.setShortcut(HotKey(key: .space, modifiers: [.option]), for: .cycleMode)
		// Command Mode disabled: must not report a conflict with cycleMode
		settings.postProcessing.enabled = false
		settings.commandModeHotkey = HotKey(key: .space, modifiers: [.option])

		let conflicts = settings.shortcutConflicts()
		#expect(conflicts[.pasteLastTranscript] == ["Copy last transcript"])
		#expect(conflicts[.copyLastTranscript] == ["Paste last transcript"])
		#expect(conflicts[.cycleMode] == ["Dictation key"])
		#expect(conflicts[.commandMode] == nil)

		// Enabling Command Mode surfaces its collision too.
		settings.postProcessing.enabled = true
		settings.postProcessing.commandModeEnabled = true
		let enabledConflicts = settings.shortcutConflicts()
		#expect(enabledConflicts[.commandMode]?.contains("Cycle mode") == true)
		#expect(enabledConflicts[.commandMode]?.contains("Dictation key") == true)
	}

	@Test("QuickLearnEntryBuilder builds entries and extracts unique candidate words")
	func quickLearnBuilderWorks() {
		let words = QuickLearnEntryBuilder.candidateWords(in: "Gwen nutzt Gwen und MLX, SwiftUI!")
		#expect(words == ["Gwen", "nutzt", "und", "MLX", "SwiftUI"])

		let entry = QuickLearnEntryBuilder.makeEntry(misheard: " Gwen ", correct: " Qwen ", language: "de", profile: .technical)
		#expect(entry?.term == "Qwen")
		#expect(entry?.aliases == ["Gwen"])
		#expect(entry?.lang == "de")
		#expect(entry?.profile == .technical)
		#expect(entry?.autoReplace == true)

		// Same misheard & correct word -> no redundant self-alias
		let noAlias = QuickLearnEntryBuilder.makeEntry(misheard: "swiftui", correct: "SwiftUI", language: "en")
		#expect(noAlias?.aliases.isEmpty == true)
		#expect(noAlias?.lang == "en")

		// Empty target -> nil
		#expect(QuickLearnEntryBuilder.makeEntry(misheard: "foo", correct: "   ", language: "de") == nil)
	}
}
