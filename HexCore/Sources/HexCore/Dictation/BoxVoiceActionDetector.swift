import Foundation

/// Opt-in hands-free Dictation Box voice actions (C5).
/// Recognizes ONLY complete, isolated utterances — never triggers inside a normal sentence.
public enum BoxVoiceAction: String, Equatable, Sendable, CaseIterable {
	case confirm
	case copy
	case runAI
	case discard
}

public enum BoxVoiceActionDetector {
	private static let table: [String: BoxVoiceAction] = [
		// Confirm & insert
		"diktat einfügen": .confirm,
		"text einfügen": .confirm,
		"diktat übernehmen": .confirm,
		"insert dictation": .confirm,
		"insert text": .confirm,
		// Copy to clipboard
		"text kopieren": .copy,
		"alles kopieren": .copy,
		"diktat kopieren": .copy,
		"copy text": .copy,
		"copy all": .copy,
		// Run AI post-processing
		"ki aufräumen": .runAI,
		"mit ki aufräumen": .runAI,
		"ki bereinigen": .runAI,
		"clean up with ai": .runAI,
		"polish with ai": .runAI,
		"run ai": .runAI,
		// Discard dictation
		"diktat verwerfen": .discard,
		"box verwerfen": .discard,
		"discard dictation": .discard,
		"cancel dictation": .discard,
	]

	/// Returns the matching action ONLY when the entire utterance (ignoring case,
	/// extra whitespace, and trailing punctuation) matches one of the explicit phrases.
	public static func detect(isolatedUtterance text: String) -> BoxVoiceAction? {
		let trimmed = text
			.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
			.lowercased()
		guard !trimmed.isEmpty else { return nil }
		let normalized = trimmed
			.split(whereSeparator: { $0.isWhitespace })
			.joined(separator: " ")
		return table[normalized]
	}
}
