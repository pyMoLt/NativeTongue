import XCTest
@testable import HexCore

final class LongTextPlanTests: XCTestCase {
	private func text(sentences: Int, wordsPerSentence: Int = 10, paragraphEvery: Int = 6) -> String {
		var out = ""
		for i in 0 ..< sentences {
			let words = (0 ..< wordsPerSentence - 1).map { "wort\(i)x\($0)" }.joined(separator: " ")
			out += "Satz \(words)."
			out += (i + 1) % paragraphEvery == 0 ? "\n\n" : " "
		}
		return out.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	func testMergedHeadingsFollowTheLanguageOfMostSections() {
		let outputs = [
			"## Zusammenfassung\nThe inspection moved.\n\n## Decisions\n- Inspection on Tuesday.",
			"## Summary\nThe generator runs on Sundays.\n\n## Decisions\n- Test every second Sunday.",
			"## Summary\nClara goes to the hospital.\n\n## Action items\n- Clara: drive mother, Tuesday",
		]
		let merged = PolishMerge.headings(outputs, summary: "## Summary\nInspection moved; generator tested on Sundays.")
		XCTAssertTrue(merged.hasPrefix("## Summary\nInspection moved; generator tested on Sundays."), merged)
		XCTAssertFalse(merged.contains("Zusammenfassung"), merged)
		XCTAssertEqual(merged.components(separatedBy: "## Summary").count, 2, merged)
	}

	func testShortTextsAndTheWholeFormStayInOnePiece() {
		let short = text(sentences: 50) // 500 words
		XCTAssertFalse(SplitPlan.make(text: short, form: .sections).isSplit)
		let long = text(sentences: 120) // 1200 words
		XCTAssertFalse(SplitPlan.make(text: long, form: .whole).isSplit)
		XCTAssertTrue(SplitPlan.make(text: long, form: .sections).isSplit)
	}

	func testModelSettingsTurnSplittingOffOrMoveTheThreshold() {
		let long = text(sentences: 120)
		var settings = ModelGenerationSettings()
		settings.splitLongTexts = false
		XCTAssertFalse(SplitPlan.make(text: long, form: .points, settings: settings).isSplit)
		settings.splitLongTexts = true
		settings.splitFromWords = 2_000
		XCTAssertFalse(SplitPlan.make(text: long, form: .points, settings: settings).isSplit)
		// A lower threshold splits shorter texts, as far as they exceed one section.
		settings.splitFromWords = 300
		XCTAssertTrue(SplitPlan.make(text: text(sentences: 40), form: .sections, settings: settings).isSplit)
		XCTAssertFalse(SplitPlan.make(text: text(sentences: 40), form: .points, settings: settings).isSplit)
	}

	func testSectionSizeDependsOnTheFormAndThePunctuation() {
		let punctuated = text(sentences: 20)
		XCTAssertEqual(SplitPlan.sectionWords(form: .sections, size: .automatic, text: punctuated), 300)
		XCTAssertEqual(SplitPlan.sectionWords(form: .points, size: .automatic, text: punctuated), 600)
		XCTAssertEqual(SplitPlan.sectionWords(form: .headings, size: .large, text: punctuated), 900)
		XCTAssertEqual(SplitPlan.sectionWords(form: .sections, size: .small, text: punctuated), 160)
		let raw = (0 ..< 300).map { "wort\($0)" }.joined(separator: " ")
		XCTAssertEqual(SplitPlan.sectionWords(form: .sections, size: .automatic, text: raw), 160)
	}

	func testSplitSectionsJoinBackToTheInput() {
		let long = text(sentences: 120)
		let plan = SplitPlan.make(text: long, form: .sections)
		XCTAssertGreaterThan(plan.chunks.count, 2)
		XCTAssertEqual(PolishMerge.merge(plan.chunks, plan: plan), long)
		for chunk in plan.chunks { XCTAssertLessThanOrEqual(chunk.split(whereSeparator: \.isWhitespace).count, 600) }
	}

	func testAppleIntelligenceSplitsOnlyFormsThatAllowIt() {
		let long = text(sentences: 80) // 800 words
		XCTAssertFalse(SplitPlan.make(text: long, form: .whole, contextWords: 500).isSplit)
		let plan = SplitPlan.make(text: long, form: .points, contextWords: 500)
		XCTAssertTrue(plan.isSplit)
		for chunk in plan.chunks { XCTAssertLessThanOrEqual(chunk.split(whereSeparator: \.isWhitespace).count, 500) }
		XCTAssertFalse(SplitPlan.make(text: text(sentences: 30), form: .points, contextWords: 500).isSplit)
	}

	func testPointsKeepTextOrderAndDropOnlyExactDuplicates() {
		let plan = SplitPlan(form: .points, chunks: ["a", "b"], separators: ["\n\n", ""])
		let merged = PolishMerge.merge(["- Termin am 3. Mai\n- Budget 500 Euro", "-  termin am 3. mai\n- Budget 600 Euro"], plan: plan)
		XCTAssertEqual(merged, "- Termin am 3. Mai\n- Budget 500 Euro\n- Budget 600 Euro")
	}

	func testHeadingsAreMergedInOrderWithOneSummary() {
		let first = """
		## Zusammenfassung
		Erster Teil.

		## Entscheidungen
		- Anbieter A wird genommen.

		## Aufgaben
		- [ ] Tom: Vertrag prüfen

		## Offene Punkte
		- keine
		"""
		let second = """
		## Zusammenfassung
		Zweiter Teil.

		## Entscheidungen
		- Anbieter A wird doch nicht genommen.

		## Offene Punkte
		- Schulung
		"""
		let plan = SplitPlan(form: .headings, chunks: ["a", "b"], separators: ["\n\n", ""])
		let merged = PolishMerge.merge([first, second], plan: plan, summary: "Das Team prüft Anbieter A.")
		XCTAssertEqual(merged, """
		## Zusammenfassung
		Das Team prüft Anbieter A.

		## Entscheidungen
		- Anbieter A wird genommen.
		- Anbieter A wird doch nicht genommen.

		## Aufgaben
		- [ ] Tom: Vertrag prüfen

		## Offene Punkte
		- Schulung
		""")
		XCTAssertTrue(PolishMerge.hasSummaryHeading([first, second]))
		XCTAssertFalse(PolishMerge.headingsWithoutSummary([first, second]).contains("Zusammenfassung"))
	}

	func testHeadingsWithoutSummaryCallKeepTheSectionSummaries() {
		let plan = SplitPlan(form: .headings, chunks: ["a", "b"], separators: ["\n\n", ""])
		let merged = PolishMerge.merge(["## Summary\nPart one.", "## Summary\nPart two."], plan: plan)
		XCTAssertEqual(merged, "## Summary\nPart one.\nPart two.")
	}

	func testLinesWithoutAHeadingAreNotLost() {
		let plan = SplitPlan(form: .headings, chunks: ["a", "b"], separators: ["\n\n", ""])
		let merged = PolishMerge.merge(["## Entscheidungen\n- Wir bleiben beim Plan.", "Der Rest wurde vertagt."], plan: plan)
		XCTAssertEqual(merged, "## Entscheidungen\n- Wir bleiben beim Plan.\n\n## Weitere Punkte\nDer Rest wurde vertagt.")
		let english = PolishMerge.merge(["## Decisions\n- We keep the plan.", "The rest was postponed."], plan: plan)
		XCTAssertTrue(english.hasSuffix("## Further points\nThe rest was postponed."))
	}

	func testUnsplitPlansReturnTheModelOutputUnchanged() {
		let plan = SplitPlan.single("text", form: .headings)
		XCTAssertEqual(PolishMerge.merge(["## Zusammenfassung\nX\n\n## Offene Punkte\n- keine"], plan: plan), "## Zusammenfassung\nX\n\n## Offene Punkte\n- keine")
	}

	func testOlderStylesBecomeForms() throws {
		let custom = #"{"id":"custom-1","name":"Mine","instruction":"Do it.","chunked":true}"#
		XCTAssertEqual(try JSONDecoder().decode(AIStyle.self, from: Data(custom.utf8)).longTextForm, .sections)
		let customOff = #"{"id":"custom-2","name":"Mine","instruction":"Do it.","chunked":false}"#
		XCTAssertEqual(try JSONDecoder().decode(AIStyle.self, from: Data(customOff.utf8)).longTextForm, .whole)
		let editedBuiltIn = #"{"id":"key-facts","instruction":"Mine.","chunked":false}"#
		XCTAssertEqual(try JSONDecoder().decode(AIStyle.self, from: Data(editedBuiltIn.utf8)).longTextForm, .points)
		var style = AIStyle.newCustom()
		style.longTextForm = .headings
		let data = try JSONEncoder().encode(style)
		XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("chunked"))
		XCTAssertEqual(try JSONDecoder().decode(AIStyle.self, from: data), style)
	}

	func testSplitFieldsSurviveDecodingAndValueSetChanges() throws {
		var settings = ModelGenerationSettings(splitLongTexts: false, splitFromWords: 900, sectionSize: .large)
		let decoded = try JSONDecoder().decode(ModelGenerationSettings.self, from: JSONEncoder().encode(settings))
		XCTAssertEqual(decoded, settings)
		settings = settings.customized(family: .qwen)
		XCTAssertEqual(settings.splitLongTexts, false)
		XCTAssertEqual(settings.splitFromWords, 900)
		XCTAssertEqual(settings.sectionSize, .large)
		let old = try JSONDecoder().decode(ModelGenerationSettings.self, from: Data(#"{"valueSet":"appDefault"}"#.utf8))
		XCTAssertTrue(old.splitLongTexts)
		XCTAssertNil(old.splitFromWords)
		XCTAssertEqual(old.sectionSize, .automatic)
	}

	func testServerBatchingIsKeptPerProfileAndOffByDefault() throws {
		XCTAssertFalse(EndpointProfile().batching)
		let old = try JSONDecoder().decode(EndpointProfile.self, from: Data(#"{"id":"a","model":"m"}"#.utf8))
		XCTAssertFalse(old.batching)
		var profile = EndpointProfile(model: "m")
		profile.batching = true
		XCTAssertTrue(try JSONDecoder().decode(EndpointProfile.self, from: JSONEncoder().encode(profile)).batching)
	}

	func testPointsKeepTheSpeakerWhenAParagraphIsSplit() {
		let long = (0 ..< 160).map { "Satz \($0) mit einigen Wörtern über das Thema." }.joined(separator: " ")
		let text = "Anna: " + long + "\n\nBen: Kurze Antwort."
		let plan = SplitPlan.make(text: text, form: .points)
		guard plan.chunks.count > 1 else { return XCTFail("not split") }
		XCTAssertTrue(plan.chunks[0].hasPrefix("Anna: "))
		XCTAssertTrue(plan.chunks[1].hasPrefix("Anna: Satz"))
		// Rewrites keep the text as it is, so joining gives the input back.
		let rewrite = SplitPlan.make(text: text, form: .sections)
		XCTAssertEqual(PolishMerge.merge(rewrite.chunks, plan: rewrite), text)
		XCTAssertNil(SplitPlan.speakerLabel(atStartOf: "Also, wir machen das so: erst der Plan, dann der Rest."))
		XCTAssertNil(SplitPlan.speakerLabel(atStartOf: "wir sehen uns morgen: um neun"))
		XCTAssertEqual(SplitPlan.speakerLabel(atStartOf: "Speaker 2: Ja."), "Speaker 2")
	}

	func testALongSpeechPauseIsPreferredAsCutPoint() {
		// One long paragraph of 60 sentences (10 words each); a pause follows sentence 33.
		let sentences = (0 ..< 60).map { i in "Satz \(i) " + (0 ..< 8).map { "wort\($0)" }.joined(separator: " ") + "." }
		let text = sentences.joined(separator: " ")
		let plain = PolishChunker.split(text, maxWords: 300)
		XCTAssertEqual(PolishGuard.words(plain.chunks[0]).count, 300)
		let pauses = [329: 2.0]
		let paused = PolishChunker.split(text, maxWords: 300, pauses: pauses)
		XCTAssertEqual(PolishGuard.words(paused.chunks[0]).count, 330)
		XCTAssertEqual(PolishChunker.join(paused.chunks, separators: paused.separators), text)
	}

	func testPausesAreMappedFromWordTimingsOntoTheFormattedText() {
		let timings = [
			TranscriptWordTiming(word: "der", startTime: 0, endTime: 0.2), TranscriptWordTiming(word: "wert", startTime: 0.3, endTime: 0.5),
			TranscriptWordTiming(word: "ist", startTime: 0.6, endTime: 0.7), TranscriptWordTiming(word: "zwei", startTime: 0.8, endTime: 1.0),
			TranscriptWordTiming(word: "punkt", startTime: 1.1, endTime: 1.3), TranscriptWordTiming(word: "neues", startTime: 3.0, endTime: 3.2),
			TranscriptWordTiming(word: "thema", startTime: 3.3, endTime: 3.6),
		]
		let pauses = SpeechPauses.afterWords(of: "Der Wert ist 2. Neues Thema", timings: timings)
		// "zwei Punkt" became "2.": the pause before "Neues" belongs to "2.".
		XCTAssertEqual(pauses.count, 1)
		XCTAssertEqual(pauses[3] ?? 0, 1.7, accuracy: 0.001)
		let words = SpeechPauses.afterWords(of: "Der Wert ist zwei Punkt neues Thema", timings: timings)
		XCTAssertEqual(words[4] ?? 0, 1.7, accuracy: 0.001)
	}

	func testFilePausesFollowThePlainText() {
		let segments = [
			TranscriptSegment(id: 0, start: 0, end: 2, text: "Erster Teil hier.", speaker: 0),
			TranscriptSegment(id: 1, start: 4, end: 6, text: "Zweiter Teil.", speaker: 0),
			TranscriptSegment(id: 2, start: 6.1, end: 8, text: "Antwort.", speaker: 1),
		]
		let result = SpeechPauses.fileText(segments, speakerNames: [0: "Anna", 1: "Ben"])
		XCTAssertEqual(result.text, TranscriptExporter.plainText(segments, speakerNames: [0: "Anna", 1: "Ben"]))
		// "Anna: Erster Teil hier." = 4 words; a 2 s pause follows word index 3.
		XCTAssertEqual(result.pauses[3] ?? 0, 2, accuracy: 0.001)
		XCTAssertNil(result.pauses[5])
	}
}

final class StopKeyTests: XCTestCase {
	func testStopKeysMatchOnlyTheirCombination() {
		XCTAssertTrue(StopKey.escape.matches(KeyEvent(key: .escape, modifiers: [])))
		XCTAssertFalse(StopKey.escape.matches(KeyEvent(key: .escape, modifiers: [.command])))
		XCTAssertTrue(StopKey.commandPeriod.matches(KeyEvent(key: .period, modifiers: [.command])))
		XCTAssertFalse(StopKey.commandPeriod.matches(KeyEvent(key: .escape, modifiers: [])))
		XCTAssertTrue(HexSettings().stopAIFirst)
		XCTAssertEqual(HexSettings().stopKey, .escape)
	}
}
