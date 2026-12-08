import Foundation
import NaturalLanguage

/// Adapts dictated text for seamless inline insertion at the active cursor position:
/// - Avoids missing or double spaces against `beforeCursor` / `afterCursor`.
/// - Lowercases the leading word when inserting mid-sentence, while preserving
///   German nouns, proper nouns, acronyms, and English "I".
/// Pure, on-device, zero logging.
public enum InsertionContextAdapter {
	private static let closingPunctuation: Set<Character> = [
		".", ",", ";", ":", "!", "?", ")", "]", "}", "»", "”", "’", "%",
	]
	private static let openingCharacters: Set<Character> = [
		"(", "[", "{", "„", "‚", "«", "“", "‘", "\"", "'", "/", "-", "–",
	]
	private static let sentenceEnders: Set<Character> = [".", "!", "?", ":", "\n", "\r"]

	/// Common German non-noun sentence starters that should become lowercase mid-sentence
	/// (supplements `NLTagger`, which occasionally tags standalone sentence-initial words as nouns).
	private static let germanNonNounStarters: Set<String> = [
		"aber", "allerdings", "als", "also", "am", "an", "auch", "auf", "aus", "außerdem",
		"bei", "beim", "bis", "bitte", "da", "dabei", "dadurch", "dafür", "dagegen", "daher",
		"damit", "danach", "dann", "darauf", "daraus", "darin", "darüber", "darum", "das", "dass",
		"dazu", "dein", "deine", "dem", "den", "denn", "der", "deren", "des", "deshalb", "dessen",
		"dich", "die", "dies", "diese", "diesem", "diesen", "dieser", "dieses", "dir", "doch",
		"dort", "du", "durch", "eben", "ebenfalls", "eher", "ein", "eine", "einem", "einen",
		"einer", "eines", "einige", "er", "erst", "es", "etwa", "etwas", "euch", "euer", "falls",
		"fast", "für", "ganz", "gar", "gegen", "genau", "gern", "gerne", "gestern", "gleich",
		"gut", "habe", "haben", "hat", "hatte", "hatten", "heute", "hier", "hinter", "ich",
		"ihm", "ihn", "ihnen", "ihr", "ihre", "im", "immer", "in", "indem", "ins", "ist", "ja",
		"jede", "jedem", "jeden", "jeder", "jedes", "jedoch", "jetzt", "kann", "kannst", "kein",
		"keine", "keinem", "keinen", "keiner", "können", "könnte", "kurz", "leider", "man",
		"manche", "mehr", "mein", "meine", "mich", "mir", "mit", "morgen", "muss", "müssen",
		"nach", "nachdem", "natürlich", "neben", "nein", "nicht", "nichts", "nie", "noch", "nun",
		"nur", "ob", "oben", "obwohl", "oder", "ohne", "oft", "schon", "sehr", "sein", "seine",
		"seit", "selbst", "sich", "sie", "sind", "so", "sobald", "sofort", "sogar", "soll",
		"sollen", "sollte", "sondern", "sonst", "sowie", "später", "statt", "trotzdem", "über",
		"um", "und", "uns", "unser", "unsere", "unter", "viel", "viele", "vielleicht", "vom",
		"von", "vor", "während", "wann", "war", "waren", "warum", "was", "weder", "wegen",
		"weil", "weiter", "welche", "welcher", "welches", "wenn", "wer", "werde", "werden",
		"wie", "wieder", "will", "wir", "wird", "wirklich", "wo", "wobei", "wohl", "wollen",
		"wurde", "wurden", "zu", "zudem", "zuerst", "zum", "zur", "zusammen", "zwar", "zwischen",
	]

	/// English words that always remain capitalized mid-sentence.
	private static let englishAlwaysCapital: Set<String> = ["i", "i'm", "i'll", "i've", "i'd", "i’m", "i’ll", "i’ve", "i’d"]

	public static func adapt(
		_ text: String,
		beforeCursor: String?,
		afterCursor: String? = nil,
		language: String = "de"
	) -> String {
		guard !text.isEmpty else { return text }
		guard let before = beforeCursor, !before.isEmpty else {
			return trimTrailingSpaceIfNeeded(text, afterCursor: afterCursor)
		}

		var result = text

		// 1. Mid-sentence capitalization adaptation (before adding any leading space).
		if isMidSentence(before: before) {
			result = adaptLeadingCapital(result, before: before, language: language)
		}

		// 2. Leading space normalization against `beforeCursor`.
		let beforeEndsWithWhitespace = before.last?.isWhitespace ?? false
		let beforeEndsWithOpening = before.last.map { openingCharacters.contains($0) } ?? false

		if beforeEndsWithWhitespace || beforeEndsWithOpening {
			// Prevent double spaces when the text field already ends with whitespace.
			while result.first == " " {
				result.removeFirst()
			}
		} else if let first = result.first,
		          !first.isWhitespace,
		          !closingPunctuation.contains(first)
		{
			result = " " + result
		}

		return trimTrailingSpaceIfNeeded(result, afterCursor: afterCursor)
	}

	private static func trimTrailingSpaceIfNeeded(_ text: String, afterCursor: String?) -> String {
		guard let after = afterCursor, let afterFirst = after.first, afterFirst == " " else {
			return text
		}
		var out = text
		while out.last == " " {
			out.removeLast()
		}
		return out
	}

	/// True when `before` ends mid-sentence (not empty, not at sentence end, not at line/bullet start).
	private static func isMidSentence(before: String) -> Bool {
		let trimmedRight = before.reversed().drop(while: { $0 == " " || $0 == "\t" })
		guard let last = trimmedRight.first else { return false }
		if sentenceEnders.contains(last) { return false }
		if openingCharacters.contains(last) { return false }
		// Bullet point prefix like "- " or "• " at start of line starts a fresh phrase.
		let reversedStr = String(trimmedRight.reversed())
		let currentLine = reversedStr.components(separatedBy: .newlines).last ?? reversedStr
		let lineTrimmed = currentLine.trimmingCharacters(in: .whitespaces)
		if lineTrimmed == "-" || lineTrimmed == "•" || lineTrimmed == "*" || lineTrimmed.isEmpty {
			return false
		}
		return true
	}

	private static func adaptLeadingCapital(_ text: String, before: String, language: String) -> String {
		// Locate first non-whitespace word.
		guard let firstWordRange = firstWordRange(in: text) else { return text }
		let word = String(text[firstWordRange])
		guard let firstChar = word.first, firstChar.isUppercase else { return text }

		// Keep all-caps acronyms (EKG, API, USA, CT, MRT) untouched.
		let letters = word.filter(\.isLetter)
		if letters.count >= 2 && letters.allSatisfy(\.isUppercase) {
			return text
		}

		let lower = word.lowercased()
		let isEnglish = language.lowercased().hasPrefix("en")

		if isEnglish {
			if englishAlwaysCapital.contains(lower) { return text }
			if isProperName(word: word, in: text, language: .english) { return text }
			return lowercasingFirstLetter(of: text, at: firstWordRange.lowerBound)
		}

		// German: deterministic common non-noun sentence starters become lowercase mid-sentence.
		if germanNonNounStarters.contains(lower) {
			return lowercasingFirstLetter(of: text, at: firstWordRange.lowerBound)
		}
		if shouldLowercaseGermanWord(word: word, in: text, before: before) {
			return lowercasingFirstLetter(of: text, at: firstWordRange.lowerBound)
		}
		return text
	}

	private static func firstWordRange(in text: String) -> Range<String.Index>? {
		var start = text.startIndex
		while start < text.endIndex && text[start].isWhitespace {
			start = text.index(after: start)
		}
		guard start < text.endIndex, text[start].isLetter else { return nil }
		var end = start
		while end < text.endIndex && (text[end].isLetter || text[end] == "'" || text[end] == "’" || text[end] == "-") {
			end = text.index(after: end)
		}
		return start..<end
	}

	private static func isProperName(word: String, in text: String, language: NLLanguage) -> Bool {
		let probe = "we saw \(text)"
		let tagger = NLTagger(tagSchemes: [.nameType, .lexicalClass])
		tagger.string = probe
		tagger.setLanguage(language, range: probe.startIndex..<probe.endIndex)
		guard let range = probe.range(of: word) else { return false }
		let (nameTag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .nameType)
		if nameTag == .personalName || nameTag == .placeName || nameTag == .organizationName {
			return true
		}
		return false
	}

	private static func shouldLowercaseGermanWord(word: String, in text: String, before: String) -> Bool {
		// Analyze the real joined context preserving German capitalization so nouns
		// (e.g. "Der Patient", "Hallo Welt") stay capitalized while non-nouns become lowercase.
		let trimmedBefore = before.trimmingCharacters(in: .whitespacesAndNewlines)
		let probe = "\(trimmedBefore) \(text)"
		let tagger = NLTagger(tagSchemes: [.lexicalClass, .nameType])
		tagger.string = probe
		tagger.setLanguage(.german, range: probe.startIndex..<probe.endIndex)
		let searchStart = probe.index(probe.startIndex, offsetBy: trimmedBefore.count)
		guard let range = probe.range(of: word, range: searchStart..<probe.endIndex) else { return false }
		let (nameTag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .nameType)
		if nameTag == .personalName || nameTag == .placeName || nameTag == .organizationName {
			return false
		}
		let (lexTag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass)
		guard let lexTag else { return false }
		switch lexTag {
		case .verb, .adjective, .adverb, .pronoun, .determiner, .preposition, .conjunction, .particle:
			return true
		default:
			return false
		}
	}

	private static func lowercasingFirstLetter(of text: String, at index: String.Index) -> String {
		var out = text
		let next = out.index(after: index)
		let lower = String(out[index]).lowercased()
		out.replaceSubrange(index..<next, with: lower)
		return out
	}
}
