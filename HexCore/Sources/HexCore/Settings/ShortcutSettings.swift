import Foundation
import Sauce

/// Identifies every optional global action shortcut configured in settings.
/// Legacy slots (`pasteLastTranscript`, `commandMode`) keep their top-level
/// `HexSettings` storage keys for full backwards compatibility; new slots live
/// in `HexSettings.globalShortcuts`.
public enum GlobalShortcutSlot: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
	case pasteLastTranscript
	case commandMode
	case copyLastTranscript
	case cycleMode
	case dictationBox
	case menuPanel
	case normalMode
	case literalMode
	case streamingMode

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .pasteLastTranscript: "Paste last transcript"
		case .commandMode: "Command Mode"
		case .copyLastTranscript: "Copy last transcript"
		case .cycleMode: "Cycle dictation mode"
		case .dictationBox: "Open Dictation Box"
		case .menuPanel: "Open menu bar panel"
		case .normalMode: "Switch to Normal mode"
		case .literalMode: "Switch to Literal mode"
		case .streamingMode: "Switch to Streaming mode"
		}
	}

	public var shortLabel: String {
		switch self {
		case .pasteLastTranscript: "Paste last transcript"
		case .commandMode: "Command Mode"
		case .copyLastTranscript: "Copy last transcript"
		case .cycleMode: "Cycle mode"
		case .dictationBox: "Dictation Box"
		case .menuPanel: "Menu bar panel"
		case .normalMode: "Normal mode"
		case .literalMode: "Literal mode"
		case .streamingMode: "Streaming mode"
		}
	}

	/// Whether this slot requires at least one modifier alongside a key so
	/// everyday typing is never intercepted.
	public var requiresModifier: Bool { true }
}

/// Optional, opt-in system-wide shortcuts added in v3.5. All default to `nil`
/// so they never collide with shortcuts in other apps unless enabled by the user.
public struct GlobalShortcuts: Codable, Equatable, Sendable {
	public var copyLastTranscript: HotKey?
	public var cycleMode: HotKey?
	public var dictationBox: HotKey?
	public var menuPanel: HotKey?
	public var normalMode: HotKey?
	public var literalMode: HotKey?
	public var streamingMode: HotKey?

	public init(
		copyLastTranscript: HotKey? = nil,
		cycleMode: HotKey? = nil,
		dictationBox: HotKey? = nil,
		menuPanel: HotKey? = nil,
		normalMode: HotKey? = nil,
		literalMode: HotKey? = nil,
		streamingMode: HotKey? = nil
	) {
		self.copyLastTranscript = copyLastTranscript
		self.cycleMode = cycleMode
		self.dictationBox = dictationBox
		self.menuPanel = menuPanel
		self.normalMode = normalMode
		self.literalMode = literalMode
		self.streamingMode = streamingMode
	}

	private enum CodingKeys: String, CodingKey {
		case copyLastTranscript
		case cycleMode
		case dictationBox
		case menuPanel
		case normalMode
		case literalMode
		case streamingMode
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		copyLastTranscript = (try? c.decodeIfPresent(HotKey.self, forKey: .copyLastTranscript))
		cycleMode = (try? c.decodeIfPresent(HotKey.self, forKey: .cycleMode))
		dictationBox = (try? c.decodeIfPresent(HotKey.self, forKey: .dictationBox))
		menuPanel = (try? c.decodeIfPresent(HotKey.self, forKey: .menuPanel))
		normalMode = (try? c.decodeIfPresent(HotKey.self, forKey: .normalMode))
		literalMode = (try? c.decodeIfPresent(HotKey.self, forKey: .literalMode))
		streamingMode = (try? c.decodeIfPresent(HotKey.self, forKey: .streamingMode))
	}
}

public extension DictationMode {
	/// Cycles Normal → Literal → Streaming → Normal.
	var next: DictationMode {
		switch self {
		case .normal: .literal
		case .literal: .streaming
		case .streaming: .normal
		}
	}

	/// Concise label for status HUDs and compact menus.
	var shortName: String {
		switch self {
		case .normal: "Normal"
		case .literal: "Literal"
		case .streaming: "Streaming"
		}
	}
}

public extension HotKey {
	/// Compares two key+modifier shortcuts ignoring left/right modifier side.
	func normalizedEquals(_ other: HotKey) -> Bool {
		guard let lhsKey = key, let rhsKey = other.key, lhsKey == rhsKey else { return false }
		return modifiers.erasingSides() == other.modifiers.erasingSides()
	}

	/// True when a key event matches this key+modifier shortcut.
	func matches(key eventKey: Key?, modifiers eventModifiers: Modifiers) -> Bool {
		guard let expectedKey = key, let eventKey, eventKey == expectedKey else { return false }
		return eventModifiers.matchesExactly(modifiers)
	}

	/// Human-readable symbol combination (e.g. `⌥⇧V`).
	var displayString: String {
		let mods = modifiers.isHyperkey ? "✦" : modifiers.sorted.map(\.stringValue).joined()
		return mods + (key?.toString ?? "")
	}
}

public extension HexSettings {
	/// Unified read/write access to all optional global action shortcuts.
	func shortcut(for slot: GlobalShortcutSlot) -> HotKey? {
		switch slot {
		case .pasteLastTranscript: pasteLastTranscriptHotkey
		case .commandMode: commandModeHotkey
		case .copyLastTranscript: globalShortcuts.copyLastTranscript
		case .cycleMode: globalShortcuts.cycleMode
		case .dictationBox: globalShortcuts.dictationBox
		case .menuPanel: globalShortcuts.menuPanel
		case .normalMode: globalShortcuts.normalMode
		case .literalMode: globalShortcuts.literalMode
		case .streamingMode: globalShortcuts.streamingMode
		}
	}

	mutating func setShortcut(_ hotKey: HotKey?, for slot: GlobalShortcutSlot) {
		switch slot {
		case .pasteLastTranscript: pasteLastTranscriptHotkey = hotKey
		case .commandMode: commandModeHotkey = hotKey
		case .copyLastTranscript: globalShortcuts.copyLastTranscript = hotKey
		case .cycleMode: globalShortcuts.cycleMode = hotKey
		case .dictationBox: globalShortcuts.dictationBox = hotKey
		case .menuPanel: globalShortcuts.menuPanel = hotKey
		case .normalMode: globalShortcuts.normalMode = hotKey
		case .literalMode: globalShortcuts.literalMode = hotKey
		case .streamingMode: globalShortcuts.streamingMode = hotKey
		}
	}

	/// Active global shortcuts paired with their user-facing labels.
	/// Command Mode is included only when AI post-processing & Command Mode are enabled.
	func shortcutConflicts() -> [GlobalShortcutSlot: [String]] {
		var active: [(slot: GlobalShortcutSlot?, label: String, hotKey: HotKey)] = []
		if hotkey.key != nil {
			active.append((nil, "Dictation key", hotkey))
		}
		for slot in GlobalShortcutSlot.allCases {
			if slot == .commandMode, !(postProcessing.enabled && postProcessing.commandModeEnabled) {
				continue
			}
			guard let hk = shortcut(for: slot), hk.key != nil else { continue }
			active.append((slot, slot.shortLabel, hk))
		}

		var result: [GlobalShortcutSlot: [String]] = [:]
		for entry in active {
			guard let slot = entry.slot else { continue }
			let peers = active.compactMap { other -> String? in
				if other.slot == slot { return nil }
				return entry.hotKey.normalizedEquals(other.hotKey) ? other.label : nil
			}
			if !peers.isEmpty {
				result[slot] = peers
			}
		}
		return result
	}
}

/// Builds a user lexicon entry from a quick correction in History or the Menu Bar panel.
public enum QuickLearnEntryBuilder {
	/// Extracts up to `limit` distinct candidate tokens from a transcript so the user
	/// can tap a misrecognized word with one click.
	public static func candidateWords(in text: String, limit: Int = 12) -> [String] {
		var seen: Set<String> = []
		var words: [String] = []
		let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
		for raw in text.components(separatedBy: separators) {
			let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
			guard word.count >= 2 else { continue }
			let key = word.lowercased()
			guard seen.insert(key).inserted else { continue }
			words.append(word)
			if words.count >= limit { break }
		}
		return words
	}

	/// Creates a `LexiconEntry` for immediate saving via `LexiconClient.addUserEntries`.
	/// Returns `nil` when `correct` is empty after trimming.
	public static func makeEntry(
		misheard: String,
		correct: String,
		language: String,
		profile: ASRProfile? = nil
	) -> LexiconEntry? {
		let term = correct.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !term.isEmpty else { return nil }
		let rawAlias = misheard.trimmingCharacters(in: .whitespacesAndNewlines)
		let aliases: [String]
		if !rawAlias.isEmpty, rawAlias.caseInsensitiveCompare(term) != .orderedSame {
			aliases = [rawAlias]
		} else {
			aliases = []
		}
		return LexiconEntry(
			term: term,
			lang: language == "en" ? "en" : "de",
			category: "user",
			aliases: aliases,
			caseSensitive: true,
			autoReplace: true,
			profile: profile
		)
	}
}
