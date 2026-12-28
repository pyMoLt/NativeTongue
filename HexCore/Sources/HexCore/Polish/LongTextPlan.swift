import Foundation

/// How a style handles a text that is long enough to be split ("Long texts" in the style editor).
public enum LongTextForm: String, Codable, CaseIterable, Equatable, Sendable {
	/// One pass over the whole text.
	case whole
	/// Each section is processed on its own; the sections keep their order.
	case sections
	/// Each section yields points; they are collected in text order.
	case points
	/// Each section yields the same headings; equal headings are merged.
	case headings

	public var title: String {
		switch self {
		case .whole: "Whole"
		case .sections: "Sections"
		case .points: "Points"
		case .headings: "Headings"
		}
	}

	public var explanation: String {
		switch self {
		case .whole: "One pass for the whole text."
		case .sections: "Each section on its own, in order."
		case .points: "Points from every section, in order."
		case .headings: "Equal headings are merged."
		}
	}
}

/// Section size of a model ("Section size" in the sampling parameters).
public enum SectionSize: String, Codable, CaseIterable, Equatable, Sendable {
	/// Medium, or small for text without sentence punctuation (cut at sentences is not possible).
	case automatic
	case small
	case medium
	case large

	public var title: String {
		switch self {
		case .automatic: "Automatic"
		case .small: "Small"
		case .medium: "Medium"
		case .large: "Large"
		}
	}
}

/// The sections of one AI job: where a long text is cut and how the results are joined again.
public struct SplitPlan: Equatable, Sendable {
	public var form: LongTextForm
	public var chunks: [String]
	/// Gap after each chunk in the input (the last is ""), used to join section results.
	public var separators: [String]

	public var isSplit: Bool { chunks.count > 1 }

	/// Texts shorter than this always go through in one pass (about four minutes of speech).
	public static let defaultSplitFromWords = 600

	public init(form: LongTextForm, chunks: [String], separators: [String]) {
		self.form = form
		self.chunks = chunks
		self.separators = separators
	}

	/// One pass over the whole text.
	public static func single(_ text: String, form: LongTextForm) -> SplitPlan {
		SplitPlan(form: form, chunks: [text], separators: [""])
	}

	/// The plan for `text` in `form`, with a model's split settings. `contextWords` is the
	/// most a section may hold (Apple Intelligence); a longer text in the form "All"
	/// stays in one piece, and the caller decides what to do with it.
	public static func make(
		text: String, form: LongTextForm, settings: ModelGenerationSettings = ModelGenerationSettings(), contextWords: Int? = nil,
		pauses: [Int: Double] = [:]
	) -> SplitPlan {
		let words = wordCount(text)
		if let contextWords {
			guard words > contextWords, form != .whole else { return .single(text, form: form) }
			let split = PolishChunker.split(text, maxWords: contextWords * 7 / 10, hardMaxWords: contextWords, pauses: pauses)
			return SplitPlan(form: form, chunks: split.chunks, separators: split.separators)
		}
		guard form != .whole, settings.splitLongTexts, words >= (settings.splitFromWords ?? defaultSplitFromWords) else {
			return .single(text, form: form)
		}
		let size = sectionWords(form: form, size: settings.sectionSize, text: text)
		let split = PolishChunker.split(text, maxWords: size, hardMaxWords: size * 2, pauses: pauses)
		let chunks = form == .points || form == .headings ? withSpeakers(split.chunks, separators: split.separators) : split.chunks
		return SplitPlan(form: form, chunks: chunks, separators: split.separators)
	}

	/// A section that continues a speaker's paragraph starts with the speaker's name again
	/// ("Anna: …"), so points and headings keep who said what. Rewrites are joined with the
	/// gaps of the input and keep the text as it is.
	static func withSpeakers(_ chunks: [String], separators: [String]) -> [String] {
		var result = chunks
		var speaker: String?
		for index in chunks.indices {
			let continues = index > 0 && !separators[index - 1].contains("\n")
			if continues, let speaker, speakerLabel(atStartOf: chunks[index]) == nil {
				result[index] = "\(speaker): " + chunks[index]
			}
			// The speaker of the last paragraph of this section, if it has a label.
			let paragraphs = chunks[index].components(separatedBy: "\n\n")
			if paragraphs.count > 1 || !continues {
				speaker = speakerLabel(atStartOf: paragraphs.last ?? "")
			}
		}
		return result
	}

	/// "Anna" for "Anna: …", "Speaker 2" for "Speaker 2: …"; at most four words before the colon.
	static func speakerLabel(atStartOf text: String) -> String? {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let colon = trimmed.firstIndex(of: ":") else { return nil }
		let label = trimmed[..<colon]
		guard !label.isEmpty, label.count <= 40, label.split(separator: " ").count <= 4,
		      label.first?.isUppercase == true, !label.contains(where: { $0.isPunctuation && $0 != "." && $0 != "-" && $0 != "'" }) else { return nil }
		return String(label)
	}

	/// Guide size of a section in words. Rewrites work best in shorter sections; points and
	/// headings need more text per section to see what belongs together.
	public static func sectionWords(form: LongTextForm, size: SectionSize, text: String) -> Int {
		let resolved = size == .automatic ? (lacksSentencePunctuation(text) ? .small : .medium) : size
		let rewrite = form == .sections || form == .whole
		switch resolved {
		case .small: return rewrite ? 160 : 300
		case .large: return rewrite ? 600 : 900
		case .medium, .automatic: return rewrite ? 300 : 600
		}
	}

	/// True for text with on average more than 40 words per sentence mark (raw speech
	/// recognition without punctuation), where smaller sections keep numbers apart better.
	static func lacksSentencePunctuation(_ text: String) -> Bool {
		let marks = text.filter { $0 == "." || $0 == "!" || $0 == "?" }.count
		return wordCount(text) > 40 * max(marks, 1)
	}

	static func wordCount(_ text: String) -> Int {
		text.split(whereSeparator: \.isWhitespace).count
	}
}

/// Joins the section results of a plan, per form.
public enum PolishMerge {
	/// The joined result. For headings `summary` replaces the summaries of the sections;
	/// without it they are kept one after another so nothing is lost.
	public static func merge(_ outputs: [String], plan: SplitPlan, summary: String? = nil) -> String {
		guard plan.isSplit else { return outputs.first ?? "" }
		switch plan.form {
		case .whole, .sections: return PolishChunker.join(outputs, separators: plan.separators)
		case .points: return points(outputs)
		case .headings: return headings(outputs, summary: summary)
		}
	}

	/// Lines in text order; only lines that are the same word for word (spaces and case
	/// aside) are dropped. Headings the model repeats per section appear once.
	public static func points(_ outputs: [String]) -> String {
		var seen = Set<String>()
		var lines: [String] = []
		for output in outputs {
			for raw in output.components(separatedBy: .newlines) {
				let line = raw.trimmingCharacters(in: .whitespaces)
				guard !line.isEmpty else { continue }
				if seen.insert(normalizedLine(line)).inserted { lines.append(line) }
			}
		}
		return lines.joined(separator: "\n")
	}

	/// The headings in order of first appearance, each with the lines of all sections under
	/// it. Lines before any heading go to "Further points" at the end. A heading with nothing
	/// but "none" keeps one such line only when no section has content for it.
	public static func headings(_ outputs: [String], summary: String?, includeSummary: Bool = true) -> String {
		let parsed = parseHeadings(outputs)
		var blocks: [String] = []
		for key in parsed.order {
			var lines = parsed.lines[key] ?? []
			if key == HeadingKey.summary {
				guard includeSummary else { continue }
				// The summary goes under the merged heading; a heading the model put first is dropped.
				let text = summary.map { summary in
					summary.components(separatedBy: .newlines).drop { line in
						let trimmed = line.trimmingCharacters(in: .whitespaces)
						return trimmed.isEmpty || trimmed.hasPrefix("#")
					}.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
				}
				if let text, !text.isEmpty { lines = [text] }
			} else {
				let content = lines.filter { !isNoneLine($0) }
				lines = content.isEmpty ? Array(lines.prefix(1)) : content
			}
			guard !lines.isEmpty else { continue }
			blocks.append("## \(parsed.titles[key] ?? key)\n" + lines.joined(separator: "\n"))
		}
		return blocks.joined(separator: "\n\n")
	}

	/// The merged headings without the summary: the input of the summary call.
	public static func headingsWithoutSummary(_ outputs: [String]) -> String {
		headings(outputs, summary: nil, includeSummary: false)
	}

	/// True when the outputs contain a summary heading (minutes): the caller asks for one summary.
	public static func hasSummaryHeading(_ outputs: [String]) -> Bool {
		parseHeadings(outputs).order.contains(HeadingKey.summary)
	}

	enum HeadingKey {
		static let summary = "summary"
		static let decisions = "decisions"
		static let tasks = "tasks"
		static let open = "open"
		static let other = "other"
	}

	private static let knownHeadings: [(key: String, names: [String], german: Bool)] = [
		(HeadingKey.summary, ["zusammenfassung", "kurzfassung", "überblick"], true),
		(HeadingKey.summary, ["summary", "overview"], false),
		(HeadingKey.decisions, ["entscheidungen", "beschlüsse", "ergebnisse"], true),
		(HeadingKey.decisions, ["decisions", "outcomes"], false),
		(HeadingKey.tasks, ["aufgaben", "to-dos", "todos", "nächste schritte"], true),
		(HeadingKey.tasks, ["action items", "tasks", "next steps", "to-dos", "todos"], false),
		(HeadingKey.open, ["offene punkte", "offene fragen", "offen"], true),
		(HeadingKey.open, ["open points", "open questions", "open issues"], false),
	]

	/// Canonical key and title of a Markdown heading line; unknown headings keep their own title.
	static func headingKey(_ line: String) -> (key: String, title: String, german: Bool?)? {
		let trimmed = line.trimmingCharacters(in: .whitespaces)
		guard trimmed.hasPrefix("#") else { return nil }
		let title = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
		guard !title.isEmpty else { return nil }
		let lower = title.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":"))
		for known in knownHeadings where known.names.contains(where: { lower == $0 || lower.hasPrefix($0 + " ") || lower.hasPrefix($0 + ":") }) {
			return (known.key, title, known.german)
		}
		return (lower, title, nil)
	}

	private static func parseHeadings(_ outputs: [String]) -> (order: [String], titles: [String: String], lines: [String: [String]]) {
		var order: [String] = []
		var titles: [String: String] = [:]
		var lines: [String: [String]] = [:]
		var seen: [String: Set<String>] = [:]
		var germanVotes = 0
		var titleIsGerman: [String: Bool] = [:]
		var hasOther = false
		for output in outputs {
			var current = HeadingKey.other
			for raw in output.components(separatedBy: .newlines) {
				let line = raw.trimmingCharacters(in: .whitespaces)
				guard !line.isEmpty else { continue }
				if let heading = headingKey(line) {
					current = heading.key
					if let german = heading.german { germanVotes += german ? 1 : -1 }
					if titles[heading.key] == nil {
						titles[heading.key] = heading.title
						titleIsGerman[heading.key] = heading.german
						order.append(heading.key)
					}
					continue
				}
				if current == HeadingKey.other { hasOther = true }
				if seen[current, default: []].insert(normalizedLine(line)).inserted {
					lines[current, default: []].append(line)
				}
			}
		}
		// Known headings in the language most sections used ("Summary", not "Zusammenfassung",
		// when one section of an English text answered with German headings).
		if germanVotes != 0 {
			let german = germanVotes > 0
			for (key, isGerman) in titleIsGerman where isGerman != german {
				if let title = canonicalTitles[key] { titles[key] = german ? title.german : title.english }
			}
		}
		if hasOther {
			order.removeAll { $0 == HeadingKey.other }
			order.append(HeadingKey.other)
			let german = germanVotes > 0 || (germanVotes == 0 && looksGerman(outputs))
			titles[HeadingKey.other] = german ? "Weitere Punkte" : "Further points"
		}
		return (order, titles, lines)
	}

	private static let canonicalTitles: [String: (german: String, english: String)] = [
		HeadingKey.summary: ("Zusammenfassung", "Summary"),
		HeadingKey.decisions: ("Entscheidungen", "Decisions"),
		HeadingKey.tasks: ("Aufgaben", "Action items"),
		HeadingKey.open: ("Offene Punkte", "Open points"),
	]

	private static func looksGerman(_ outputs: [String]) -> Bool {
		let words = Set(outputs.joined(separator: " ").lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
		return ["und", "der", "die", "das", "ist", "nicht", "wir"].filter(words.contains).count >= 2
	}

	static func normalizedLine(_ line: String) -> String {
		line.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
	}

	/// "- keine", "- none", "–" and similar placeholders for an empty heading.
	static func isNoneLine(_ line: String) -> Bool {
		let text = line.lowercased()
			.trimmingCharacters(in: CharacterSet(charactersIn: "-*•[] ").union(.whitespaces))
			.trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
		return ["", "keine", "keiner", "nichts", "none", "nothing", "n/a", "–", "-", "keine offenen punkte", "no open points"].contains(text)
	}
}

/// Speech pauses as split hints: which words of a text are followed by silence. Only the
/// splitting uses them; the model never sees timestamps.
public enum SpeechPauses {
	/// Shorter gaps are ordinary breathing between words.
	public static let minimum = 0.4

	/// Pauses after the words of `text` (index into its whitespace-separated words → seconds),
	/// from the engine's word timings. The text may differ from the recognised words (commands,
	/// numbers, punctuation); words are matched in order and unmatched ones get no pause.
	public static func afterWords(of text: String, timings: [TranscriptWordTiming]) -> [Int: Double] {
		guard timings.count > 1 else { return [:] }
		let words = text.split(whereSeparator: \.isWhitespace).map { normalized(String($0)) }
		let spoken = timings.map { normalized($0.word) }
		var pauses: [Int: Double] = [:]
		var next = 0
		// The silence before a matched word belongs to the text word before it, even when that one
		// was written differently ("zwei Punkt" → "2.").
		for (index, word) in words.enumerated() where !word.isEmpty {
			guard let match = (next ..< min(next + 6, spoken.count)).first(where: { spoken[$0] == word }) else { continue }
			next = match + 1
			guard index > 0, match > 0 else { continue }
			let gap = timings[match].startTime - timings[match - 1].endTime
			if gap >= minimum { pauses[index - 1] = gap }
		}
		return pauses
	}

	/// The plain text of a file transcript as `TranscriptExporter.plainText` writes it, with the
	/// pauses between its segments.
	public static func fileText(_ segments: [TranscriptSegment], speakerNames: [Int: String] = [:]) -> (text: String, pauses: [Int: Double]) {
		var pauses: [Int: Double] = [:]
		var wordCount = 0
		let groups = TranscriptExporter.paragraphs(segments)
		for (groupIndex, group) in groups.enumerated() {
			if let name = TranscriptExporter.speakerName(group[0].speaker, names: speakerNames) {
				wordCount += "\(name):".split(whereSeparator: \.isWhitespace).count
			}
			for (segmentIndex, segment) in group.enumerated() {
				wordCount += segment.text.split(whereSeparator: \.isWhitespace).count
				let following = segmentIndex + 1 < group.count ? group[segmentIndex + 1] : (groupIndex + 1 < groups.count ? groups[groupIndex + 1][0] : nil)
				if let following, wordCount > 0, following.start - segment.end >= minimum {
					pauses[wordCount - 1] = following.start - segment.end
				}
			}
		}
		return (TranscriptExporter.plainText(segments, speakerNames: speakerNames), pauses)
	}

	static func normalized(_ word: String) -> String {
		word.lowercased().filter { $0.isLetter || $0.isNumber }
	}
}