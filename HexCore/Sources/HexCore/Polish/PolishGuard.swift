import Foundation
import NaturalLanguage

/// A difference between the original dictation and the AI result that the
/// safety check considers risky.
public struct PolishGuardIssue: Equatable, Sendable {
	public enum Kind: String, Equatable, Sendable {
		case empty
		case lengthChanged
		case numberChanged
		case termChanged
		case negationChanged
		case codeChanged
		/// The same block or line keeps repeating (a generation loop).
		case repetition
		/// The AI answered about the text (apology, refusal, "Here is …") instead of returning it.
		case metaAnswer
	}

	public let kind: Kind
	/// The original token that went missing or changed (empty for length).
	public let detail: String

	public init(kind: Kind, detail: String = "") {
		self.kind = kind
		self.detail = detail
	}

	/// Short text for tooltips in the dictation box.
	public var explanation: String {
		switch kind {
		case .empty: "The AI returned no text."
		case .lengthChanged: "The AI changed the length a lot."
		case .numberChanged: String(localized: "Number or dose changed: \(detail)")
		case .termChanged: String(localized: "Term changed: \(detail)")
		case .negationChanged: "A negation was added or removed."
		case .codeChanged: String(localized: "Code or file name changed: \(detail)")
		case .repetition: "The AI repeated itself."
		case .metaAnswer: "The AI answered about the text instead of returning it."
		}
	}
}

/// Compares the text before and after the language model.
public enum PolishGuard {
	/// `lenient` is for results the user still sees and can correct (Literal mode, Dictation Box,
	/// files): only clear failures count, exact counts and omitted sentences do not. `outputFactor`
	/// (expected output length per input character) enables a rough length range for styles
	/// without a length check.
	public static func check(
		original: String,
		result: String,
		strictness: GuardStrictness,
		lengthTolerancePercent: Int,
		protectedTerms: [String] = [],
		lenient: Bool = false,
		outputFactor: Double? = nil
	) -> [PolishGuardIssue] {
		let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return [PolishGuardIssue(kind: .empty)] }
		var issues: [PolishGuardIssue] = []
		if isMetaAnswer(trimmed, original: original) { issues.append(PolishGuardIssue(kind: .metaAnswer)) }
		if isRepeating(trimmed, original: original) { issues.append(PolishGuardIssue(kind: .repetition)) }
		if let outputFactor, strictness != .strict, strictness != .lengthOnly,
		   isOutsideRoughLength(original: original, result: trimmed, outputFactor: outputFactor) {
			issues.append(PolishGuardIssue(kind: .lengthChanged))
		}
		guard strictness != .off else { return issues }
		let lengthTolerancePercent = lenient ? lengthTolerancePercent * 3 / 2 : lengthTolerancePercent
		let exact = strictness == .strict && !lenient

		// Translation: numbers, units, protected terms and code must survive;
		// "3,5 mg" may become "3.5 mg", "nicht" may become "not".
		if strictness == .numbersOnly {
			let resultNumbers = Set(numbers(in: trimmed).keys.map(normalizedNumber))
			for value in numbers(in: original).keys where !resultNumbers.contains(normalizedNumber(value)) {
				issues.append(PolishGuardIssue(kind: .numberChanged, detail: value))
			}
			let lowerResult = trimmed.lowercased()
			let lowerOriginal = original.lowercased()
			for term in protectedTerms {
				let key = term.lowercased()
				if !key.isEmpty, lowerOriginal.contains(key), !lowerResult.contains(key) {
					issues.append(PolishGuardIssue(kind: .termChanged, detail: term))
				}
			}
			for token in codeTokens(in: original) where !trimmed.contains(token) {
				issues.append(PolishGuardIssue(kind: .codeChanged, detail: token))
			}
			return issues
		}

		if strictness != .keyFacts {
			// Compare content characters, ignoring fillers and spelling
			// instructions that a correct clean-up removes ("schreibe groß a b c" → "ABC").
			let before = max(0, contentLength(original) - convertedCommandLength(original: original, result: trimmed))
			let after = contentLength(trimmed)
			let change = abs(Double(after - before)) / Double(max(before, 1)) * 100
			// Very short texts legitimately change a lot ("äh ja" → "Ja.").
			if change > Double(lengthTolerancePercent), words(original).count >= 6 {
				issues.append(PolishGuardIssue(kind: .lengthChanged))
			}
			if exact, !issues.contains(where: { $0.kind == .lengthChanged }),
			   hasOmittedSentence(original: original, result: trimmed) {
				issues.append(PolishGuardIssue(kind: .lengthChanged))
			}
		}
		guard strictness != .lengthOnly else { return issues }

		let originalNumbers = numbers(in: original)
		let resultNumbers = numbers(in: trimmed)
		if exact {
			for (value, count) in originalNumbers where (resultNumbers[value] ?? 0) != count {
				issues.append(PolishGuardIssue(kind: .numberChanged, detail: value))
			}
			for (value, _) in resultNumbers where originalNumbers[value] == nil {
				issues.append(PolishGuardIssue(kind: .numberChanged, detail: value))
			}
		} else {
			for value in originalNumbers.keys where resultNumbers[value] == nil {
				issues.append(PolishGuardIssue(kind: .numberChanged, detail: value))
			}
		}

		let lowerResult = trimmed.lowercased()
		let lowerOriginal = original.lowercased()
		for term in protectedTerms {
			let key = term.lowercased()
			guard !key.isEmpty, lowerOriginal.contains(key) else { continue }
			if !lowerResult.contains(key) {
				issues.append(PolishGuardIssue(kind: .termChanged, detail: term))
			}
		}

		let negationsBefore = negationCount(original)
		let negationsAfter = negationCount(trimmed)
		if exact ? negationsBefore != negationsAfter : (negationsBefore > 0 && negationsAfter == 0) {
			issues.append(PolishGuardIssue(kind: .negationChanged))
		}

		for token in codeTokens(in: original) where !trimmed.contains(token) {
			issues.append(PolishGuardIssue(kind: .codeChanged, detail: token))
		}
		return issues
	}

	// MARK: - Failures of any style

	/// Phrases a model uses when it talks about the text instead of returning it.
	private static let metaOpenings = [
		"here is", "here's", "here are", "sure,", "sure!", "certainly", "of course", "below is",
		"hier ist", "hier sind", "gerne", "natürlich", "selbstverständlich", "im folgenden",
	]
	private static let refusalOpenings = [
		"i'm sorry", "i am sorry", "sorry,", "i can't", "i cannot", "i'm unable", "as an ai",
		"es tut mir leid", "leider kann ich", "ich kann leider", "ich kann nicht", "als ki", "als sprachmodell",
	]

	/// An apology, refusal or "Here is the corrected text:" opening that the dictation itself does
	/// not contain, or the prompt's text markers echoed back.
	static func isMetaAnswer(_ result: String, original: String) -> Bool {
		let lowerOriginal = original.lowercased()
		if (result.contains("<<<") || result.contains(">>>")), !original.contains("<<<"), !original.contains(">>>") { return true }
		let firstLine = result.split(separator: "\n", maxSplits: 1).first.map { $0.lowercased().trimmingCharacters(in: .whitespaces) } ?? ""
		for opening in refusalOpenings where firstLine.hasPrefix(opening) && !lowerOriginal.contains(opening) {
			return true
		}
		// "Here is …" counts only as an introduction line that ends with a colon.
		for opening in metaOpenings where firstLine.hasPrefix(opening) && firstLine.hasSuffix(":") && !lowerOriginal.contains(opening) {
			return true
		}
		return false
	}

	/// The same block (20–2000 characters) three times in a row at the end, or one line of 20+
	/// characters three times and more often than in the dictation.
	static func isRepeating(_ result: String, original: String) -> Bool {
		let bytes = Array(result.utf8)
		let n = bytes.count
		if n >= 120 {
			for period in 20 ... min(2_000, n / 3) {
				let a = n - period, b = n - 2 * period, c = n - 3 * period
				if bytes[a ..< n].elementsEqual(bytes[b ..< a]), bytes[b ..< a].elementsEqual(bytes[c ..< b]) {
					let block = String(decoding: bytes[a ..< n], as: UTF8.self).lowercased()
					if !original.lowercased().contains(block) { return true }
				}
			}
		}
		var counts: [String: Int] = [:]
		for line in result.split(separator: "\n") {
			let key = line.trimmingCharacters(in: .whitespaces).lowercased()
			guard key.count >= 20 else { continue }
			counts[key, default: 0] += 1
		}
		guard let (line, count) = counts.max(by: { $0.value < $1.value }), count >= 3 else { return false }
		return count > original.lowercased().components(separatedBy: line).count - 1
	}

	/// Rough range for styles without their own length check: a long dictation must not shrink to
	/// a few words, and no style should write far more than its expected length.
	static func isOutsideRoughLength(original: String, result: String, outputFactor: Double) -> Bool {
		let inputWords = words(original).count
		guard inputWords >= 40 else { return false }
		let outputWords = words(result).count
		let minimum = max(3, inputWords / 50)
		let maximum = Int(Double(inputWords) * max(outputFactor, 1) * 2) + 40
		return outputWords < minimum || outputWords > maximum
	}

	// MARK: - Extraction

	static func words(_ text: String) -> [Substring] {
		text.split(whereSeparator: { $0.isWhitespace })
	}

	private static let ignoredForLength: Set<String> = [
		"äh", "ähm", "ehm", "hm", "hmm", "uh", "um", "erm", "mhm",
		"schreibe", "schreib", "groß", "gross", "klein", "buchstabiere", "buchstabiert", "buchstabieren", "bitte", "wie",
		"capital", "uppercase", "lowercase", "spell", "spelled", "write", "as", "in",
	]

	/// Letters and digits of the words that carry content.
	static func contentLength(_ text: String) -> Int {
		let tokens = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
		let spelling = SpellingInterpreter.alphabetWords
		return tokens.reduce(0) { total, token in
			if ignoredForLength.contains(token) || (spelling.contains(token) && token.count > 1) { return total }
			return total + token.count
		}
	}

	/// Spoken formatting words disappear when the model turns them into marks.
	/// Discount only those occurrences whose mark is present in the result;
	/// literal mentions that remain in both texts still contribute to length.
	static func convertedCommandLength(original: String, result: String) -> Int {
		let commands: [(phrase: String, mark: String)] = [
			("klammer auf", "("), ("klammer zu", ")"),
			("neuer absatz", "\n\n"), ("neue zeile", "\n"),
			("doppelpunkt", ":"), ("semikolon", ";"),
			("fragezeichen", "?"), ("ausrufezeichen", "!"),
			("bindestrich", "-"), ("komma", ","), ("punkt", "."),
		]
		var reduction = 0
		for (phrase, mark) in commands where result.contains(mark) {
			let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: phrase).replacingOccurrences(of: "\\ ", with: #"\s+"#) + #"\b"#
			guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
			let before = regex.numberOfMatches(in: original, range: NSRange(original.startIndex..., in: original))
			let after = regex.numberOfMatches(in: result, range: NSRange(result.startIndex..., in: result))
			let removed = max(0, before - after)
			reduction += removed * phrase.filter(\.isLetter).count
		}
		return reduction
	}

	/// A long dictation can lose a complete sentence without crossing the
	/// overall 25% length threshold. Content words must still be represented.
	static func hasOmittedSentence(original: String, result: String) -> Bool {
		let common: Set<String> = [
			"aber", "alle", "auch", "beim", "dass", "diese", "dieser", "eine", "einen", "einer", "erst", "für", "hier", "oder", "sind", "über", "und", "wird",
			"about", "after", "also", "from", "have", "into", "that", "their", "them", "then", "there", "these", "this", "with", "would",
		]
		func contentWords(_ text: String) -> Set<String> {
			Set(text.lowercased().components(separatedBy: CharacterSet.letters.inverted)
				.filter { $0.count >= 4 && !common.contains($0) && !ignoredForLength.contains($0) })
		}
		let output = contentWords(result)
		for sentence in original.components(separatedBy: CharacterSet(charactersIn: ".!?\n")) {
			let words = contentWords(sentence)
			guard words.count >= 6 else { continue }
			let retained = words.intersection(output).count
			if Double(retained) / Double(words.count) < 0.45 { return true }
		}
		return false
	}

	/// Numbers with an optional directly following unit, normalised
	/// ("2,5 mg" and "2,5mg" → "2,5 mg"; "20" → "20").
	/// "3,5 mg" and "3.5 mg" (or "1.000" and "1,000") compare equal; "35" stays different.
	static func normalizedNumber(_ value: String) -> String {
		String(value.map { $0 == "." || $0 == "," ? "·" : $0 })
	}

	static func numbers(in text: String) -> [String: Int] {
		let pattern = #"(\d+(?:[.,]\d+)*)\s?(%|°C|°|mg|µg|mcg|g|kg|ml|mL|l|IE|I\.E\.|mmol|mol|mmHg|cm|mm|m|h|min|s)?(?![\p{L}\d])"#
		guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
		var result: [String: Int] = [:]
		let range = NSRange(text.startIndex..., in: text)
		for match in regex.matches(in: text, range: range) {
			guard let numberRange = Range(match.range(at: 1), in: text) else { continue }
			var key = String(text[numberRange])
			if let unitRange = Range(match.range(at: 2), in: text) { key += " " + text[unitRange] }
			result[key, default: 0] += 1
		}
		return result
	}

	private static let negations: Set<String> = [
		"nicht", "kein", "keine", "keinen", "keinem", "keiner", "keines", "nie", "niemals", "nichts", "weder",
		"not", "no", "never", "none", "nothing", "neither", "nor",
		// Exceptions carry the same meaning ("aber nicht die vom Monatsende" → "außer die vom Monatsende").
		"außer", "ausser", "ausgenommen", "ausnahme", "except", "excluding",
	]

	/// Reminders ("nicht vergessen", "vergiss nicht", "don't forget") are not
	/// negations of content; a rewrite as task legitimately drops them.
	static func negationCount(_ text: String) -> Int {
		let lower = text.lowercased()
		let tokens = lower.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
		let words = lower.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
		// "nicht (zu) vergessen", "don't forget" or "vergiss nicht".
		func isReminder(_ index: Int, in list: [String]) -> Bool {
			func word(_ i: Int) -> String { list[i].trimmingCharacters(in: .letters.inverted) }
			let following = (index + 1 ..< min(list.count, index + 3)).map(word)
			if following.contains(where: { ["vergessen", "forget"].contains($0) }) { return true }
			return index > 0 && ["vergiss", "vergesst"].contains(word(index - 1))
		}
		let plain = tokens.indices.filter { negations.contains(tokens[$0]) && !isReminder($0, in: tokens) }.count
		let contractions = words.indices.filter { words[$0].contains("n't") && !isReminder($0, in: words) }.count
		return plain + contractions
	}

	/// `backtick spans` and file names such as ContentView.swift.
	static func codeTokens(in text: String) -> [String] {
		var tokens: [String] = []
		let patterns = [#"`[^`\n]+`"#, #"\b[\w-]+\.(?:swift|py|js|ts|tsx|jsx|json|md|txt|yml|yaml|toml|sh|rb|go|rs|java|kt|c|h|cpp|m|html|css|sql|csv|pdf|docx|xlsx)\b"#]
		for pattern in patterns {
			guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
			for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
				if let range = Range(match.range, in: text) { tokens.append(String(text[range])) }
			}
		}
		return tokens
	}
}

/// Splits long dictations so a small model never has to rewrite pages at once.
public enum PolishChunker {
	/// Chunks plus the whitespace that followed each one in the input; the last separator is
	/// empty. `join` restores exactly this structure.
	public struct Split: Equatable, Sendable {
		public var chunks: [String]
		public var separators: [String]

		public init(chunks: [String], separators: [String]) {
			self.chunks = chunks
			self.separators = separators
		}
	}

	public static func chunks(_ text: String, maxWords: Int = 160) -> [String] {
		split(text, maxWords: maxWords).chunks
	}

	/// Sections of about `maxWords` words. The size is a guide, not a cut: a section ends at the
	/// next boundary once the size is reached, and a paragraph end shortly after is preferred to a
	/// sentence end. Sentences come from `NLTokenizer`, so decimals, dates and abbreviations
	/// ("2.5 mg", "14.3.", "z. B.") stay whole. No section grows past `hardMaxWords`
	/// (default twice the size); only text without a sentence end that long is cut at a comma or
	/// between words. A very small last section joins the one before it.
	public static func split(_ text: String, maxWords: Int = 160, hardMaxWords: Int? = nil) -> Split {
		let total = PolishGuard.words(text).count
		guard maxWords > 0, total > maxWords else { return Split(chunks: [text], separators: [""]) }
		let hardMax = max(hardMaxWords ?? maxWords * 2, maxWords)
		let units = units(of: text, hardMaxWords: hardMax)
		var chunks: [String] = []
		var separators: [String] = []
		var current = ""
		var currentWords = 0
		var pendingSeparator = ""
		func close(separator: String) {
			chunks.append(current)
			separators.append(separator)
			current = ""
			currentWords = 0
		}
		for (index, unit) in units.enumerated() {
			// Never past the hard limit: close before a unit that would exceed it.
			if currentWords > 0, currentWords + unit.words > hardMax {
				close(separator: pendingSeparator)
			} else if currentWords > 0 {
				current += pendingSeparator
			}
			current += unit.text
			currentWords += unit.words
			pendingSeparator = unit.separator
			guard index < units.count - 1, currentWords >= maxWords else { continue }
			if unit.endsParagraph || !paragraphEndsSoon(after: index, in: units, within: maxWords / 2) {
				close(separator: unit.separator)
			}
		}
		if !current.isEmpty { close(separator: "") }
		if chunks.count > 1, PolishGuard.words(chunks[chunks.count - 1]).count < maxWords / 4,
		   PolishGuard.words(chunks[chunks.count - 2]).count + PolishGuard.words(chunks[chunks.count - 1]).count <= hardMax {
			let last = chunks.removeLast()
			separators.removeLast()
			chunks[chunks.count - 1] += separators[separators.count - 1] + last
		}
		if !separators.isEmpty { separators[separators.count - 1] = "" }
		return Split(chunks: chunks, separators: separators)
	}

	/// A piece the sections are built from: a paragraph, a sentence, or (text without sentence
	/// ends) a run of words; `separator` is the whitespace after it.
	struct Unit {
		var text: String
		var separator: String
		var words: Int
		var endsParagraph: Bool
	}

	private static func paragraphEndsSoon(after index: Int, in units: [Unit], within words: Int) -> Bool {
		var ahead = 0
		var next = index + 1
		while next < units.count {
			ahead += units[next].words
			if ahead > words { return false }
			if units[next].endsParagraph { return true }
			next += 1
		}
		return false
	}

	static func units(of text: String, hardMaxWords: Int) -> [Unit] {
		let recognizer = NLLanguageRecognizer()
		recognizer.processString(String(text.prefix(2_000)))
		let language = recognizer.dominantLanguage
		var result: [Unit] = []
		for (paragraph, gap) in paragraphs(text) {
			let words = PolishGuard.words(paragraph).count
			if words <= hardMaxWords / 2 {
				result.append(Unit(text: paragraph, separator: gap, words: words, endsParagraph: true))
				continue
			}
			let parts = sentences(paragraph, language: language).flatMap { cut($0.text, space: $0.space, hardMaxWords: hardMaxWords) }
			for (index, part) in parts.enumerated() {
				let last = index == parts.count - 1
				result.append(Unit(text: part.text, separator: last ? gap : part.space, words: PolishGuard.words(part.text).count, endsParagraph: last))
			}
		}
		return result
	}

	/// Paragraphs (separated by a blank line) with the whitespace that follows each.
	static func paragraphs(_ text: String) -> [(text: String, gap: String)] {
		let pattern = try! NSRegularExpression(pattern: #"[ \t]*\n[ \t]*\n\s*"#)
		let ns = text as NSString
		var result: [(String, String)] = []
		var start = 0
		for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
			let body = ns.substring(with: NSRange(location: start, length: match.range.location - start))
			if !body.isEmpty { result.append((body, ns.substring(with: match.range))) }
			start = match.range.location + match.range.length
		}
		let tail = ns.substring(from: start)
		let trimmed = tail.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
		if !trimmed.isEmpty { result.append((trimmed, String(tail.dropFirst(trimmed.count)))) }
		return result
	}

	/// Sentences of a paragraph with the whitespace after each.
	static func sentences(_ paragraph: String, language: NLLanguage? = nil) -> [(text: String, space: String)] {
		let tokenizer = NLTokenizer(unit: .sentence)
		tokenizer.string = paragraph
		if let language { tokenizer.setLanguage(language) }
		var result: [(String, String)] = []
		tokenizer.enumerateTokens(in: paragraph.startIndex ..< paragraph.endIndex) { range, _ in
			let token = String(paragraph[range])
			let core = token.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
			result.append((core, String(token.dropFirst(core.count))))
			return true
		}
		return result.isEmpty ? [(paragraph, "")] : result
	}

	/// A sentence longer than the hard limit (dictation without punctuation): cut after a comma,
	/// semicolon or colon once half the limit is reached, otherwise between words at the limit.
	static func cut(_ sentence: String, space: String, hardMaxWords: Int) -> [(text: String, space: String)] {
		guard PolishGuard.words(sentence).count > hardMaxWords else { return [(sentence, space)] }
		let tokens = sentence.matches(of: /\S+\s*/).map { String($0.output) }
		var result: [(String, String)] = []
		var current = ""
		var count = 0
		for token in tokens {
			current += token
			count += 1
			let word = token.trimmingCharacters(in: .whitespaces)
			let clauseEnd = word.hasSuffix(",") || word.hasSuffix(";") || word.hasSuffix(":")
			if count >= hardMaxWords || (count >= hardMaxWords / 2 && clauseEnd) {
				let core = current.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
				result.append((core, String(current.dropFirst(core.count))))
				current = ""
				count = 0
			}
		}
		if !current.isEmpty {
			let core = current.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
			result.append((core, String(current.dropFirst(core.count))))
		}
		if let lastIndex = result.indices.last { result[lastIndex].1 = space }
		return result
	}

	/// Re-joins (possibly fewer, still running) chunk results with the separators
	/// the input used at each boundary.
	public static func join(_ parts: [String], separators: [String]) -> String {
		var text = ""
		for (index, part) in parts.enumerated() {
			text += part
			if index < parts.count - 1 { text += separators[safe: index] ?? " " }
		}
		return text
	}
}
