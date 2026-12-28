import Foundation

/// Difference between an original text and its AI version in pieces that keep every space and
/// line break of both versions. Each changed piece can be switched back to the original on its
/// own (Dictation Box → AI changes).
public enum HunkDiff {
	public struct Piece: Equatable, Sendable {
		/// Index of the change; nil for unchanged text.
		public let change: Int?
		/// The text in the original (equal to `ai` for unchanged text).
		public let original: String
		/// The text in the AI version.
		public let ai: String

		public init(change: Int?, original: String, ai: String) {
			self.change = change
			self.original = original
			self.ai = ai
		}

		public var isChange: Bool { change != nil }
	}

	/// The pieces of `original` against `ai`. Words count as equal only with the same number of
	/// line breaks before them, so a merged or split line is a change of its own.
	public static func pieces(original: String, ai: String) -> [Piece] {
		let a = tokens(original)
		let b = tokens(ai)
		guard a.count * b.count <= 4_000_000 else {
			return original == ai ? [Piece(change: nil, original: ai, ai: ai)] : [Piece(change: 0, original: original, ai: ai)]
		}
		var lcs = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
		for i in stride(from: a.count - 1, through: 0, by: -1) {
			for j in stride(from: b.count - 1, through: 0, by: -1) {
				lcs[i][j] = a[i].key == b[j].key ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
			}
		}
		var result: [Piece] = []
		var same = ""
		var removed = ""
		var added = ""
		var changes = 0
		func closeChange() {
			guard !removed.isEmpty || !added.isEmpty else { return }
			result.append(Piece(change: changes, original: removed, ai: added))
			changes += 1
			removed = ""
			added = ""
		}
		func closeSame() {
			guard !same.isEmpty else { return }
			result.append(Piece(change: nil, original: same, ai: same))
			same = ""
		}
		var i = 0
		var j = 0
		while i < a.count || j < b.count {
			if i < a.count, j < b.count, a[i].key == b[j].key {
				closeChange()
				same += b[j].text
				i += 1
				j += 1
			} else if j >= b.count || (i < a.count && lcs[i + 1][j] >= lcs[i][j + 1]) {
				closeSame()
				removed += a[i].text
				i += 1
			} else {
				closeSame()
				added += b[j].text
				j += 1
			}
		}
		closeChange()
		closeSame()
		return result
	}

	/// The text with the changes in `reverted` back to the original and all others as the AI wrote them.
	public static func compose(_ pieces: [Piece], reverted: Set<Int>, original: String, ai: String) -> String {
		var text = pieces.map { piece in
			guard let change = piece.change else { return piece.ai }
			return reverted.contains(change) ? piece.original : piece.ai
		}.joined()
		// Space that only stood before a word that is no longer there.
		if !starts(withSpace: original), !starts(withSpace: ai) {
			text = String(text.drop { $0 == " " || $0 == "\t" })
		}
		if !ends(withSpace: original), !ends(withSpace: ai) {
			while let last = text.last, last == " " || last == "\t" { text.removeLast() }
		}
		return text
	}

	/// The changes whose text overlaps `range` of the text the pieces display one after another
	/// (original part, then AI part, of each change).
	public static func changes(in range: NSRange, displayRanges: [(change: Int, range: NSRange)]) -> [Int] {
		let ids = displayRanges.filter { NSIntersectionRange($0.range, range).length > 0 || (range.length == 0 && NSLocationInRange(range.location, $0.range)) }
			.map(\.change)
		return Array(Set(ids)).sorted()
	}

	// MARK: Tokens

	private struct Token {
		/// The word with the line breaks before it.
		let key: String
		/// The word with the whitespace before it, exactly as written.
		let text: String
	}

	/// Words with the whitespace before them; whitespace at the end is a token of its own.
	private static func tokens(_ text: String) -> [Token] {
		var result: [Token] = []
		var pending = ""
		var word = ""
		func flush() {
			guard !word.isEmpty else { return }
			let breaks = pending.filter(\.isNewline).count
			result.append(Token(key: String(repeating: "\n", count: breaks) + word, text: pending + word))
			pending = ""
			word = ""
		}
		for character in text {
			if character.isWhitespace {
				flush()
				pending.append(character)
			} else {
				word.append(character)
			}
		}
		flush()
		if !pending.isEmpty {
			result.append(Token(key: pending.contains(where: \.isNewline) ? "¶end" : " end", text: pending))
		}
		return result
	}

	private static func starts(withSpace text: String) -> Bool { text.first.map { $0 == " " || $0 == "\t" } ?? false }
	private static func ends(withSpace text: String) -> Bool { text.last.map { $0 == " " || $0 == "\t" } ?? false }
}
