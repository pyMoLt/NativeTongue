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
		/// The result is in another language than the dictation (a style that does not translate).
		case languageChanged
		/// A translating style returned the text in its own language.
		case notTranslated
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
		case .empty: "The text model returned no text."
		case .lengthChanged: "The text model changed the length a lot."
		case .numberChanged: String(localized: "Number changed: \(detail)")
		case .termChanged: String(localized: "Term changed: \(detail)")
		case .negationChanged: "A negation was added or removed."
		case .codeChanged: String(localized: "Code or file name changed: \(detail)")
		case .repetition: "The text model repeated itself."
		case .metaAnswer: "The text model answered about the text instead of returning it."
		case .languageChanged: "The text model answered in another language."
		case .notTranslated: "The text model did not translate the text."
		}
	}
}

/// Compares the text before and after the language model.
public enum PolishGuard {
	/// Share of the checked items a result must keep, per check mode. "Strict" (clean-up,
	/// proofreading) and "Numbers" (translation) fall back early; "Key facts" (summaries and
	/// rewrites) may leave out a number or a side remark, but not much more. Results the user
	/// still sees and can correct get a little more room.
	public static func requiredShare(_ strictness: GuardStrictness, lenient: Bool) -> Double {
		switch strictness {
		case .strict, .numbersOnly: lenient ? 0.95 : 0.97
		case .keyFacts: lenient ? 0.7 : 0.8
		case .lengthOnly, .off: 0
		}
	}

	/// The share of checked items a result kept: the mean of the parts the mode checks
	/// (numbers, negations in kept sentences, terms and code tokens), 1 when there is nothing to check.
	public static func keptShare(original: String, result: String, strictness: GuardStrictness, protectedTerms: [String] = [], lenient: Bool = false) -> Double {
		let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
		return parts(original: original, result: trimmed, strictness: strictness, protectedTerms: protectedTerms, lenient: lenient).share
	}

	/// Compares a result with its original according to the style's check mode.
	///
	/// Some failures count in every mode: an empty result, an answer about the text, a loop and,
	/// unless the style translates, another language. In "Strict", "Key facts" and "Numbers" a
	/// number that the original does not contain is a failure too, and so is a length far off
	/// in "Strict". Beyond that each mode checks its own items and asks for a share of them
	/// (`requiredShare`): "Strict" numbers, negations, terms and code; "Key facts" the same for
	/// a shorter text; "Numbers" numbers, terms and code; "Length only" only the length.
	///
	/// A negation counts only in sentences the result took over ("ich weiß nicht" may go), and
	/// neighbouring numbers that together spell a number of the original keep it ("412b" →
	/// "4 12B"). `lenient` is for results the user still sees and can correct (Literal mode,
	/// Dictation Box, files): a lower share, no exact counts, no omitted-sentence check.
	/// `outputFactor` (expected output length per input character) enables a rough length range
	/// for styles without a length check.
	public static func check(
		original: String,
		result: String,
		strictness: GuardStrictness,
		lengthTolerancePercent: Int,
		protectedTerms: [String] = [],
		lenient: Bool = false,
		outputFactor: Double? = nil,
		allowsLanguageChange: Bool = false,
		requiresLanguageChange: Bool = false
	) -> [PolishGuardIssue] {
		let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return [PolishGuardIssue(kind: .empty)] }
		var issues: [PolishGuardIssue] = []
		if isMetaAnswer(trimmed, original: original) { issues.append(PolishGuardIssue(kind: .metaAnswer)) }
		if isRepeating(trimmed, original: original) { issues.append(PolishGuardIssue(kind: .repetition)) }
		if !allowsLanguageChange, strictness != .numbersOnly, languageChanged(original: original, result: trimmed) {
			issues.append(PolishGuardIssue(kind: .languageChanged))
		}
		if requiresLanguageChange, sameLanguage(original: original, result: trimmed) {
			issues.append(PolishGuardIssue(kind: .notTranslated))
		}
		if let outputFactor, strictness != .strict, strictness != .lengthOnly,
		   isOutsideRoughLength(original: original, result: trimmed, outputFactor: outputFactor) {
			issues.append(PolishGuardIssue(kind: .lengthChanged))
		}
		guard strictness != .off else { return issues }
		let lengthTolerancePercent = lenient ? lengthTolerancePercent * 3 / 2 : lengthTolerancePercent
		let exact = strictness == .strict && !lenient

		if strictness == .strict || strictness == .lengthOnly {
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

		// Numbers that appear in the result but not in the original fail in every checking mode.
		let numberCheck = compareNumbers(original: original, result: trimmed)
		for value in numberCheck.invented { issues.append(PolishGuardIssue(kind: .numberChanged, detail: value)) }

		let checked = parts(original: original, result: trimmed, strictness: strictness, protectedTerms: protectedTerms, lenient: lenient)
		if exact, negationCount(trimmed) > negationCount(original) { issues.append(PolishGuardIssue(kind: .negationChanged)) }
		if checked.share < requiredShare(strictness, lenient: lenient) {
			issues += checked.missingNumbers.map { PolishGuardIssue(kind: .numberChanged, detail: $0) }
			if checked.negationLost, !issues.contains(where: { $0.kind == .negationChanged }) {
				issues.append(PolishGuardIssue(kind: .negationChanged))
			}
			issues += checked.missingTerms.map { PolishGuardIssue(kind: .termChanged, detail: $0) }
			issues += checked.missingCode.map { PolishGuardIssue(kind: .codeChanged, detail: $0) }
		}
		return issues
	}

	/// The items a mode checks and how many survived.
	private static func parts(
		original: String, result: String, strictness: GuardStrictness, protectedTerms: [String], lenient: Bool
	) -> (share: Double, missingNumbers: [String], negationLost: Bool, missingTerms: [String], missingCode: [String]) {
		guard strictness != .off, strictness != .lengthOnly else { return (1, [], false, [], []) }
		let numberCheck = compareNumbers(original: original, result: result)
		// Without leniency "Strict" also keeps how often a number occurs.
		var missingNumbers = numberCheck.missing
		if strictness == .strict, !lenient { missingNumbers += numberCheck.countChanged.filter { !missingNumbers.contains($0) } }
		let lowerResult = result.lowercased()
		let lowerOriginal = original.lowercased()
		let terms = protectedTerms.filter { !$0.isEmpty && lowerOriginal.contains($0.lowercased()) }
		let missingTerms = terms.filter { !lowerResult.contains($0.lowercased()) }
		let code = codeTokens(in: original)
		let missingCode = code.filter { !result.contains($0) }
		// Translation turns "nicht" into "not"; its negations are not compared.
		let negation = strictness == .numbersOnly
			? (kept: 0, total: 0)
			: negationsInKeptSentences(original: original, result: result, summary: strictness != .strict)
		var shares: [Double] = []
		if numberCheck.total > 0 { shares.append(Double(max(0, numberCheck.total - missingNumbers.count)) / Double(numberCheck.total)) }
		if negation.total > 0 { shares.append(Double(negation.kept) / Double(negation.total)) }
		if !terms.isEmpty || !code.isEmpty {
			shares.append(Double(terms.count + code.count - missingTerms.count - missingCode.count) / Double(terms.count + code.count))
		}
		let share = shares.isEmpty ? 1 : shares.reduce(0, +) / Double(shares.count)
		return (share, missingNumbers, negation.kept < negation.total, missingTerms, missingCode)
	}

	// MARK: - Numbers and negations

	/// Numbers of the original missing from the result, numbers the result added, numbers
	/// whose count changed, and how many different numbers the original has. Neighbouring
	/// numbers that together spell a digit run of the other text count as present
	/// ("412b" → "4 12B", "4 12B" → "412b").
	static func compareNumbers(original: String, result: String) -> (missing: [String], invented: [String], countChanged: [String], total: Int) {
		// List numbers at a line start ("1. Vertrag prüfen") are layout, not numbers of the text.
		let original = withTimesAs24Hours(withoutListNumbers(original))
		let result = withTimesAs24Hours(withoutListNumbers(result))
		let before = numbers(in: original)
		let after = numbers(in: result)
		// Thousands groups count as written in one piece ("40000" = "40.000" = "40,000").
		let beforeKeys = Set(before.keys.map(normalizedNumber) + before.keys.map(ungrouped))
		let afterKeys = Set(after.keys.map(normalizedNumber) + after.keys.map(ungrouped))
		let originalRuns = digitRuns(original)
		let resultRuns = digitRuns(result)
		// Groups like "4 12" whose joined digits ("412") the other text writes in one piece.
		let splitInResult = neighbourGroups(result).filter { originalRuns.contains($0.joined) }.flatMap(\.parts)
		let joinedInResult = Set(neighbourGroups(result).map(\.joined))
		// Numbers written as words, times and dates ("zehn" → "10", "15 Uhr 30" → "15.30").
		let spokenInOriginal = Set(spokenNumbers(original).map(normalizedNumber))
		let spokenInResult = Set(spokenNumbers(result).map(normalizedNumber))
		func digits(_ value: String) -> String { value.filter(\.isNumber) }
		func plain(_ value: String) -> Bool { !value.contains(".") && !value.contains(",") }
		func number(_ value: String) -> String { String(value.split(separator: " ").first ?? "") }
		let missing = before.keys.filter { value in
			let run = digits(value)
			if afterKeys.contains(normalizedNumber(value)) || afterKeys.contains(ungrouped(value)) || joinedInResult.contains(run) { return false }
			if spokenInResult.contains(normalizedNumber(number(value))), !value.contains(" ") { return false }
			if unitSpelledOut(value, in: result) { return false }
			// "412" kept as "412B" (a unit or name suffix the number pattern does not read).
			return !(plain(value) && resultRuns.contains(run))
		}.sorted()
		let invented = after.keys.filter { value in
			let run = digits(value)
			if beforeKeys.contains(normalizedNumber(value)) || beforeKeys.contains(ungrouped(value)) || splitInResult.contains(run) { return false }
			if spokenInOriginal.contains(normalizedNumber(number(value))) { return false }
			// "100 %" in the original written as "100-prozent" in the result, or the reverse.
			if !value.contains(" "), before.keys.contains(where: { number($0) == value && unitSpelledOut($0, in: result) }) { return false }
			// "412B" in the result for "412b" in the original.
			return !(plain(value) && originalRuns.contains(run))
		}.sorted()
		// Parts of names written in pieces ("Gemma 4 12B" for "Gemma 412b") do not count, on either side.
		func groupParts(_ text: String, other: String) -> [String: Int] {
			let otherRuns = digitRuns(other).union(neighbourGroups(other).map(\.joined))
			var parts: [String: Int] = [:]
			for group in neighbourGroups(text) where otherRuns.contains(group.joined) {
				for part in group.parts { parts[part, default: 0] += 1 }
			}
			return parts
		}
		let partsBefore = groupParts(original, other: result)
		let partsAfter = groupParts(result, other: original)
		let countChanged = before.keys.filter { value in
			guard let count = after[value] else { return false }
			return count - (partsAfter[value] ?? 0) != (before[value] ?? 0) - (partsBefore[value] ?? 0)
		}.sorted()
		return (missing, invented, countChanged, before.count)
	}

	private static let unitWords: [String: [String]] = [
		"%": ["prozent", "percent"], "°C": ["grad"], "°": ["grad", "degrees"], "mg": ["milligramm", "milligram"],
		"g": ["gramm", "gram"], "kg": ["kilogramm", "kilo", "kilogram"], "ml": ["milliliter"], "mL": ["milliliter"],
		"l": ["liter"], "h": ["stunden", "stunde", "hours", "hour"], "min": ["minuten", "minute", "minutes"],
		"s": ["sekunden", "seconds"], "cm": ["zentimeter", "centimeters"], "mm": ["millimeter", "millimeters"], "m": ["meter", "meters"],
	]

	/// True when `value` ("100 %") stands in `text` with its unit as a word ("100-prozent", "100 Prozent").
	static func unitSpelledOut(_ value: String, in text: String) -> Bool {
		let pieces = value.split(separator: " ", maxSplits: 1).map(String.init)
		guard pieces.count == 2, let words = unitWords[pieces[1]] else { return false }
		let number = NSRegularExpression.escapedPattern(for: pieces[0])
		let pattern = #"(?<![\d.,])"# + number + #"[\s-]?(?:"# + words.joined(separator: "|") + #")\b"#
		return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
	}

	/// Digit values of numbers written as words (cardinals and ordinals up to the hundreds,
	/// German and English, without the article "ein"), of times ("15 Uhr 30" → "15.30") and of
	/// dates ("14. März" → "14.3").
	static func spokenNumbers(_ text: String) -> Set<String> {
		var values = Set<String>()
		let lower = text.lowercased()
		let tokens = lower.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
		for token in tokens {
			if let value = numberWords[token] { values.insert(String(value)); continue }
			// Ordinals with an ending ("dritten", "zwanzigsten").
			for ending in ["n", "r", "s", "m"] where token.hasSuffix(ending) {
				if let value = ordinalWords[String(token.dropLast())] { values.insert(String(value)) }
			}
			if let value = ordinalWords[token] { values.insert(String(value)) }
		}
		func number(_ word: String) -> Int? { Int(word) ?? numberWords[word] }
		let time = #"\b(\d{1,2}|[a-zäöüß]+)\s+uhr\s+(\d{1,2}|[a-zäöüß]+)\b"#
		if let regex = try? NSRegularExpression(pattern: time) {
			for match in regex.matches(in: lower, range: NSRange(lower.startIndex..., in: lower)) {
				guard let h = Range(match.range(at: 1), in: lower), let m = Range(match.range(at: 2), in: lower),
				      let hour = number(String(lower[h])), let minute = number(String(lower[m])) else { continue }
				values.insert(String(format: "%d.%02d", hour, minute))
			}
		}
		let months = ["januar", "februar", "märz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"]
		let englishMonths = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
		let date = #"\b(\d{1,2})\.?\s+([a-zäöüß]+)"#
		if let regex = try? NSRegularExpression(pattern: date) {
			for match in regex.matches(in: lower, range: NSRange(lower.startIndex..., in: lower)) {
				guard let d = Range(match.range(at: 1), in: lower), let w = Range(match.range(at: 2), in: lower) else { continue }
				let word = String(lower[w])
				if let month = months.firstIndex(of: word) ?? englishMonths.firstIndex(of: word) {
					values.insert("\(lower[d]).\(month + 1)")
					values.insert(String(format: "%@.%02d", String(lower[d]), month + 1))
				}
			}
		}
		return values
	}

	private static let numberWords: [String: Int] = {
		var words: [String: Int] = [
			"null": 0, "eins": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9,
			"zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17,
			"achtzehn": 18, "neunzehn": 19, "zwanzig": 20, "dreißig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60,
			"siebzig": 70, "achtzig": 80, "neunzig": 90, "hundert": 100, "tausend": 1000,
			"zero": 0, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
			"eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
			"eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
			"eighty": 80, "ninety": 90, "hundred": 100, "thousand": 1000,
		]
		let units = ["ein": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9]
		let tens = ["zwanzig": 20, "dreißig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "siebzig": 70, "achtzig": 80, "neunzig": 90]
		for (unit, u) in units { for (ten, t) in tens { words[unit + "und" + ten] = t + u } }
		return words
	}()

	private static let ordinalWords: [String: Int] = {
		var words: [String: Int] = ["erste": 1, "zweite": 2, "dritte": 3, "vierte": 4, "fünfte": 5, "sechste": 6, "siebte": 7, "achte": 8,
		                            "neunte": 9, "zehnte": 10, "elfte": 11, "zwölfte": 12,
		                            "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
		                            "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12]
		for (word, value) in numberWords where (13 ... 19).contains(value) && !word.contains("teen") { words[word + "te"] = value }
		for (word, value) in numberWords where (20 ... 99).contains(value) && !word.contains("ty") { words[word + "ste"] = value }
		return words
	}()

	static func withoutListNumbers(_ text: String) -> String {
		text.replacingOccurrences(of: #"(?m)^(\s*)\d{1,2}[.)]\s+"#, with: "$1", options: .regularExpression)
	}

	/// Every maximal run of digits, also when letters follow ("412b" → "412").
	static func digitRuns(_ text: String) -> Set<String> {
		guard let regex = try? NSRegularExpression(pattern: #"\d+"#) else { return [] }
		return Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
			Range($0.range, in: text).map { String(text[$0]) }
		})
	}

	/// Digit runs separated only by single spaces, with their parts and the joined digits
	/// ("Gemma 4 12B" → parts "4", "12", joined "412").
	static func neighbourGroups(_ text: String) -> [(parts: [String], joined: String)] {
		guard let regex = try? NSRegularExpression(pattern: #"(?<![\d.,])\d+(?: \d+)+"#) else { return [] }
		return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
			guard let range = Range(match.range, in: text) else { return nil }
			let parts = text[range].split(separator: " ").map(String.init)
			return (parts, parts.joined())
		}
	}

	/// Negated sentences of the original that the result took over (at least half of their
	/// content words come back), and how many of them still carry a negation in a result
	/// sentence about the same content. Negated side remarks a summary leaves out do not count.
	static func negationsInKeptSentences(original: String, result: String, summary: Bool = false) -> (kept: Int, total: Int) {
		let separators = CharacterSet(charactersIn: ".!?;\n")
		let resultSentences = result.components(separatedBy: separators).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
		let resultWords = contentWords(result)
		var kept = 0
		var total = 0
		for sentence in original.components(separatedBy: separators) where negationCount(sentence) > 0 {
			let words = contentWords(sentence)
			// A clean-up keeps every sentence, so a negated clause counts once a quarter of its
			// sentence is there. A summary counts only sentences it took over nearly as they were
			// ("die Blutung ist nicht links" → "Blutung links"), not side remarks or rephrasings.
			guard words.count >= (summary ? 3 : 2),
			      Double(words.intersection(resultWords).count) / Double(words.count) >= (summary ? 0.6 : 0.25) else { continue }
			total += 1
			let related = resultSentences.filter { candidate in
				let shared = contentWords(candidate).intersection(words).count
				return summary ? Double(shared) / Double(words.count) >= 0.6 : shared >= 2
			}
			guard !related.isEmpty else {
				if !summary { continue }
				kept += 1
				continue
			}
			if summary {
				// "nur X, nicht Y" → "nur X" and "braucht es nicht" → "weglassen" keep the meaning. A
				// dictation without punctuation is one long sentence that the result splits: the
				// negation may sit in another result sentence about the same thing.
				if related.contains(where: { negationCount($0) > 0 || restricts($0) })
					|| resultSentences.contains(where: { negationCount($0) > 0 && contentWords($0).intersection(words).count >= 2 }) {
					kept += 1
				}
			} else if related.reduce(0, { $0 + negationCount($1) }) >= negationCount(sentence) {
				// A clean-up keeps every negation of the sentence.
				kept += 1
			}
		}
		return (kept, total)
	}

	private static let restrictingWords: Set<String> = [
		"nur", "lediglich", "ausschließlich", "statt", "anstatt", "ohne", "weglassen", "weggelassen", "entfällt", "entfallen",
		"streichen", "gestrichen", "verzichten", "vermeiden", "only", "instead", "without", "omit", "skip", "drop", "avoid", "remove",
	]

	/// The sentence restricts or drops something in other words than a negation.
	static func restricts(_ text: String) -> Bool {
		text.lowercased().components(separatedBy: CharacterSet.letters.inverted).contains(where: restrictingWords.contains)
	}

	private static let commonWords: Set<String> = [
		"aber", "alle", "auch", "beim", "dass", "diese", "dieser", "eine", "einen", "einer", "erst", "für", "hier", "oder", "sind", "über", "und", "wird",
		// Reminders ("nicht vergessen") are not content of the negated statement.
		"vergessen", "vergiss", "vergesst", "forget",
		"about", "after", "also", "from", "have", "into", "that", "their", "them", "then", "there", "these", "this", "with", "would",
	]

	/// Words of four or more letters that carry content (no fillers, common words or negations).
	static func contentWords(_ text: String) -> Set<String> {
		Set(text.lowercased().components(separatedBy: CharacterSet.letters.inverted)
			.filter { $0.count >= 4 && !commonWords.contains($0) && !ignoredForLength.contains($0) && !negations.contains($0) })
	}

	/// The result is in another language than a clearly recognised original; mixed dictations
	/// (German with English terms) keep their main language and are not affected.
	static func languageChanged(original: String, result: String) -> Bool {
		guard words(original).count >= 8, words(result).count >= 8 else { return false }
		let source = NLLanguageRecognizer()
		source.processString(original)
		guard let language = source.dominantLanguage, (source.languageHypotheses(withMaximum: 3)[language] ?? 0) >= 0.6 else { return false }
		let target = NLLanguageRecognizer()
		target.processString(result)
		return target.dominantLanguage != language && (target.languageHypotheses(withMaximum: 5)[language] ?? 0) < 0.15
	}

	/// Original and result are clearly in the same language (a translation that did not happen).
	static func sameLanguage(original: String, result: String) -> Bool {
		guard words(original).count >= 8, words(result).count >= 8 else { return false }
		func language(_ text: String) -> NLLanguage? {
			let recognizer = NLLanguageRecognizer()
			recognizer.processString(text)
			guard let language = recognizer.dominantLanguage, (recognizer.languageHypotheses(withMaximum: 3)[language] ?? 0) >= 0.6 else { return nil }
			return language
		}
		guard let source = language(original) else { return false }
		return language(result) == source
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
		// Lines compare without list markers and closing punctuation: a list may repeat a sentence
		// as often as the dictation says it.
		func core(_ line: Substring) -> String {
			line.trimmingCharacters(in: .whitespaces).lowercased()
				.replacingOccurrences(of: #"^(?:[-•*]\s+(?:\[[ x]\]\s+)?|\d+[.)]\s+)"#, with: "", options: .regularExpression)
				.trimmingCharacters(in: CharacterSet(charactersIn: ".;,:!? "))
		}
		var counts: [String: Int] = [:]
		for line in result.split(separator: "\n") {
			let key = core(line)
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

	/// Times written as "3:30 PM", "3 p.m." or "15:30" in the 24-hour form of the dictation
	/// ("15.30", "15"), so a translation that changes the clock format keeps its numbers. A lowercase
	/// "am" without dots is the German word and stays as it is.
	static func withTimesAs24Hours(_ text: String) -> String {
		func replace(_ pattern: String, in text: String, _ transform: ([String]) -> String?) -> String {
			guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
			var result = text
			for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
				let groups = (0 ..< match.numberOfRanges).map { index -> String in
					Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
				}
				guard let range = Range(match.range, in: result), let replacement = transform(groups) else { continue }
				result.replaceSubrange(range, with: replacement)
			}
			return result
		}
		func hour24(_ hour: String, _ marker: String) -> Int? {
			guard let value = Int(hour), (1 ... 12).contains(value) else { return nil }
			return value % 12 + (marker.lowercased().hasPrefix("p") ? 12 : 0)
		}
		let marker = #"(AM|A\.M\.|a\.m\.|PM|P\.M\.|p\.m\.|pm)(?![\p{L}])"#
		var text = replace(#"(?<![\d.,:])(\d{1,2})[:.](\d{2})\s?"# + marker, in: text) { groups in
			hour24(groups[1], groups[3]).map { "\($0).\(groups[2])" }
		}
		text = replace(#"(?<![\d.,:])(\d{1,2})\s?"# + marker, in: text) { groups in
			hour24(groups[1], groups[2]).map { "\($0)" }
		}
		return replace(#"(?<![\d.,:])(\d{1,2}):(\d{2})(?![\d:])"#, in: text) { "\($0[1]).\($0[2])" }
	}

	/// A number with thousands groups without its separators ("40.000 mg" → "40000 mg");
	/// other values as `normalizedNumber` gives them.
	static func ungrouped(_ value: String) -> String {
		let pieces = value.split(separator: " ", maxSplits: 1).map(String.init)
		guard let number = pieces.first, number.range(of: #"^\d{1,3}([.,]\d{3})+$"#, options: .regularExpression) != nil else {
			return normalizedNumber(value)
		}
		let digits = number.filter(\.isNumber)
		return pieces.count == 2 ? digits + " " + pieces[1] : digits
	}

	static func numbers(in text: String) -> [String: Int] {
		// A number is a whole run of digits and separators; pieces of names such as "3.54B" or
		// "412b" are not numbers.
		let pattern = #"(?<![\d.,])(\d+(?:[.,]\d+)*)(?![.,]?\d)\s?(%|°C|°|mg|µg|mcg|g|kg|ml|mL|l|IE|I\.E\.|mmol|mol|mmHg|cm|mm|m|h|min|s)?(?![\p{L}\d])"#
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
	///
	/// `pauses` (word index → seconds of silence after that word, from the speech engine's
	/// timestamps) mark a new thought: a sentence end followed by a long pause counts like a
	/// paragraph end, so sections break where the speaker paused.
	public static func split(_ text: String, maxWords: Int = 160, hardMaxWords: Int? = nil, pauses: [Int: Double] = [:]) -> Split {
		let total = PolishGuard.words(text).count
		guard maxWords > 0, total > maxWords else { return Split(chunks: [text], separators: [""]) }
		let hardMax = max(hardMaxWords ?? maxWords * 2, maxWords)
		var units = units(of: text, hardMaxWords: hardMax)
		if !pauses.isEmpty {
			var wordsBefore = 0
			for index in units.indices {
				wordsBefore += units[index].words
				if (pauses[wordsBefore - 1] ?? 0) >= longPause { units[index].endsThought = true }
			}
		}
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
			if unit.isBreak || !paragraphEndsSoon(after: index, in: units, within: maxWords / 2) {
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
		/// A long speech pause follows (see `longPause`).
		var endsThought = false
		var isBreak: Bool { endsParagraph || endsThought }
	}

	/// Silence after a sentence that marks a new thought (seconds).
	public static let longPause = 1.2

	private static func paragraphEndsSoon(after index: Int, in units: [Unit], within words: Int) -> Bool {
		var ahead = 0
		var next = index + 1
		while next < units.count {
			ahead += units[next].words
			if ahead > words { return false }
			if units[next].isBreak { return true }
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
