import XCTest
@testable import HexCore

final class PolishGuardTests: XCTestCase {
	private func check(_ original: String, _ result: String, _ strictness: GuardStrictness = .strict, terms: [String] = []) -> [PolishGuardIssue.Kind] {
		PolishGuard.check(original: original, result: result, strictness: strictness, lengthTolerancePercent: 25, protectedTerms: terms).map(\.kind)
	}

	func testEnglishTextGetsALanguageNoteAndGermanTextNone() {
		XCTAssertTrue(PolishPrompt.languageNote(for: "so I just wanted to let you know that the delivery is delayed until next tuesday", translating: false).contains("English"))
		XCTAssertEqual(PolishPrompt.languageNote(for: "also ich wollte nur sagen dass das Meeting morgen nicht stattfindet", translating: false), "")
		XCTAssertEqual(PolishPrompt.languageNote(for: "so I just wanted to let you know that the delivery is delayed until next tuesday", translating: true), "")
	}

	func testARepeatedInputMarkerBeforeTheAnswerIsRemoved() {
		let output = "<<<\nDie Lieferung wird bis nächsten Dienstag verzögert."
		XCTAssertEqual(PolishOutputSanitizer.clean(output, input: "The delivery is delayed until next Tuesday."), "Die Lieferung wird bis nächsten Dienstag verzögert.")
	}

	func testCleanEditPasses() {
		XCTAssertEqual(check("der patient bekommt 2,5 mg rivaroxaban und keine weiteren medikamente", "Der Patient bekommt 2,5 mg Rivaroxaban und keine weiteren Medikamente."), [])
	}

	func testChangedDoseIsFlagged() {
		let issues = PolishGuard.check(original: "Der Patient bekommt 2,5 mg Rivaroxaban täglich am Abend.", result: "Der Patient bekommt 25 mg Rivaroxaban täglich am Abend.", strictness: .strict, lengthTolerancePercent: 25)
		XCTAssertTrue(issues.contains(PolishGuardIssue(kind: .numberChanged, detail: "2,5 mg")))
	}

	func testDoseWithoutSpaceMatchesDoseWithSpace() {
		XCTAssertEqual(check("Gabe von 5mg Bisoprolol morgens und abends heute", "Gabe von 5 mg Bisoprolol morgens und abends heute."), [])
	}

	func testDroppedNegationIsFlagged() {
		XCTAssertTrue(check("Es gibt keinen Hinweis auf eine Thrombose im Bein", "Es gibt einen Hinweis auf eine Thrombose im Bein.").contains(.negationChanged))
	}

	func testDroppedReminderIsNotANegation() {
		let original = "dann den arztbrief fertig machen und nicht vergessen die überweisung zur kardiologie raus zu schicken"
		let rewrite = "- Arztbrief fertig machen\n- Überweisung zur Kardiologie verschicken"
		XCTAssertEqual(check(original, rewrite, .keyFacts), [])
		XCTAssertEqual(check("don't forget to push the tag and update the readme", "- Push the tag\n- Update the README", .keyFacts), [])
		// An exception keeps the meaning of a negation.
		XCTAssertEqual(check("alte backups löschen aber nicht die vom monatsende", "- Alte Backups löschen, außer die vom Monatsende", .keyFacts), [])
		// A real negation next to a reminder still counts.
		XCTAssertTrue(check("nicht vergessen: kein ibuprofen mehr geben", "- Ibuprofen geben", .keyFacts).contains(.negationChanged))
	}

	func testShorteningIsFlaggedInStrictButNotInKeyFacts() {
		let original = "also ich wollte eigentlich sagen dass wir die datei ContentView.swift heute noch umbenennen sollten weil der name nicht passt"
		let rewrite = "Benenne ContentView.swift heute um, der Name passt nicht."
		XCTAssertTrue(check(original, rewrite, .strict).contains(.lengthChanged))
		XCTAssertEqual(check(original, rewrite, .keyFacts), [])
	}

	func testKeyFactsRequiresFileNameAndNumbers() {
		let original = "bitte in ContentView.swift den timeout auf 30 sekunden setzen"
		XCTAssertEqual(Set(check(original, "Bitte den Timeout erhöhen.", .keyFacts)), [.numberChanged, .codeChanged])
	}

	func testProtectedTermMustSurvive() {
		XCTAssertEqual(check("Gabe von Mycophenolatmofetil heute morgen um acht Uhr früh", "Gabe von Mycophenolat heute Morgen um acht Uhr früh.", terms: ["Mycophenolatmofetil"]), [.termChanged])
	}

	func testSpellingAndFillersDoNotCountAsShortening() {
		let input = "ähm der patient bekommt 2,5 mg rivaroxaban einmal täglich die kontrolle erfolgt in zwei wochen bitte schreibe groß a b c"
		let output = "Der Patient bekommt 2,5 mg Rivaroxaban einmal täglich. Die Kontrolle erfolgt in zwei Wochen. ABC"
		XCTAssertEqual(check(input, output), [])
	}

	func testDroppingASentenceIsStillFlagged() {
		let input = "der befund ist unauffällig und die kontrolle erfolgt in zwei wochen beim hausarzt in der praxis"
		XCTAssertTrue(check(input, "Der Befund ist unauffällig.").contains(.lengthChanged))
	}

	func testConvertedVoiceCommandsDoNotTriggerLengthWarning() {
		let original = "Befund Doppelpunkt keine Blutung Klammer auf links Klammer zu Punkt Das Wort Klammer steht im Bericht. Keine Änderung der Dosis von 2,5 mg Apixaban."
		let result = "Befund: keine Blutung (links). Das Wort Klammer steht im Bericht. Keine Änderung der Dosis von 2,5 mg Apixaban."
		XCTAssertEqual(check(original, result, .strict, terms: ["Apixaban"]), [])
		XCTAssertTrue(check(original, "Befund: keine Blutung (links). Das Wort Klammer steht im Bericht.", .strict, terms: ["Apixaban"]).contains(.termChanged))
	}

	func testDroppingOneSentenceFromLongDictationIsFlagged() {
		let first = "Die lokale App verarbeitet die Audiodatei und speichert Metadaten ohne Cloud-Aufruf."
		let middle = "The surrounding sentence remains German and the English terms should keep their normal spelling."
		let last = "Danach folgt wieder ein deutscher Satz mit Code Switching und technischen Namen."
		let original = [first, middle, last].joined(separator: " ")
		let result = [first, last].joined(separator: " ")
		XCTAssertTrue(check(original, result).contains(.lengthChanged))
	}

	func testEmptyResultIsFlagged() {
		XCTAssertEqual(check("Hallo Welt", "   "), [.empty])
	}

	func testLengthOnlyIgnoresNumbers() {
		XCTAssertEqual(check("Wir treffen uns um 10 Uhr am Bahnhof morgen früh", "Wir treffen uns um 11 Uhr am Bahnhof morgen früh.", .lengthOnly), [])
	}
}

final class PolishPromptTests: XCTestCase {
	func testEditedStylePromptExampleAndPersonalNote() {
		var settings = PostProcessingSettings()
		var clean = settings.style(id: AIStyleCatalog.cleanID)
		clean.instruction = "Fix only commas."
		clean.exampleInput = "a b"
		clean.exampleOutput = "a, b"
		settings.save(clean)
		settings.personalNote = "Always use British spelling."
		let system = PolishPrompt.system(for: settings.style(id: AIStyleCatalog.cleanID), settings: settings)
		XCTAssertTrue(system.hasPrefix("Fix only commas."))
		XCTAssertTrue(system.contains("Example input: a b\nExample output:\na, b"))
		XCTAssertTrue(system.hasSuffix("Always use British spelling."))
		XCTAssertTrue(settings.isEdited(AIStyleCatalog.cleanID))
		settings.restoreDefault(AIStyleCatalog.cleanID)
		XCTAssertEqual(PolishPrompt.system(for: settings.style(id: AIStyleCatalog.cleanID), settings: PostProcessingSettings()), PolishPrompt.defaultClean)
	}

	func testEmptyInstructionFallsBackToDefault() {
		var task = AIStyleCatalog.builtIn(id: AIStyleCatalog.taskID)!
		task.instruction = "   "
		XCTAssertEqual(PolishPrompt.system(for: task, settings: PostProcessingSettings()), PolishPrompt.defaultRewrite)
	}

	func testContextIsAddedAsReference() {
		let system = PolishPrompt.system(for: AIStyleCatalog.builtIns[0], settings: PostProcessingSettings(), context: "Context (reference only): app Mail")
		XCTAssertTrue(system.contains("Context (reference only): app Mail"))
	}

	func testCustomStylesAndDeletion() {
		var settings = PostProcessingSettings()
		var mine = AIStyle.newCustom(name: "Protocol")
		mine.instruction = "Write a protocol."
		settings.save(mine)
		settings.boxStyleID = mine.id
		XCTAssertEqual(settings.allStyles.count, AIStyleCatalog.builtIns.count + 1)
		XCTAssertEqual(settings.boxStyle.name, "Protocol")
		XCTAssertTrue(settings.boxStyle.isCustom)
		settings.deleteStyle(mine.id)
		XCTAssertEqual(settings.boxStyleID, AIStyleCatalog.cleanID)
		settings.deleteStyle(AIStyleCatalog.cleanID)
		XCTAssertEqual(settings.allStyles.count, AIStyleCatalog.builtIns.count, "built-in styles cannot be deleted")
		XCTAssertEqual(settings.style(id: "unknown").id, AIStyleCatalog.cleanID)
	}

	func testOffStrictnessSkipsTheCheck() {
		XCTAssertEqual(PolishGuard.check(original: "Es gibt 3 Befunde und keine Blutung heute", result: "- Befunde", strictness: .off, lengthTolerancePercent: 25), [])
		XCTAssertEqual(PolishGuard.check(original: "Text", result: "  ", strictness: .off, lengthTolerancePercent: 25).map(\.kind), [.empty])
	}

	func testDefaultCleanPromptCoversSpelling() {
		XCTAssertTrue(PolishPrompt.defaultClean.contains("ABC"))
		XCTAssertTrue(PolishPrompt.defaultClean.contains("Do not rephrase"))
	}

	func testDefaultRewritePromptKeepsNegationsAndRecipients() {
		XCTAssertTrue(PolishPrompt.defaultRewrite.contains("kein Ibuprofen mehr geben"))
		XCTAssertTrue(PolishPrompt.defaultRewrite.contains("recipients"))
		XCTAssertTrue(PolishPrompt.defaultRewrite.contains("no \"Sie\" form"))
	}

	func testSettingsDecodeWithMissingFields() throws {
		let decoded = try JSONDecoder().decode(PostProcessingSettings.self, from: Data(#"{"enabled":true}"#.utf8))
		XCTAssertTrue(decoded.enabled)
		XCTAssertEqual(decoded.idleUnloadMinutes, 5)
		XCTAssertEqual(decoded.unloadPolicy, .afterIdle)
		XCTAssertEqual(decoded.autoStyle.strictness, .strict)
		XCTAssertEqual(decoded.style(id: AIStyleCatalog.taskID).strictness, .keyFacts)
		XCTAssertTrue(decoded.editedStyles.isEmpty)
		XCTAssertTrue(decoded.acceleratedModels.isEmpty)
	}

	func testAcceleratedModelsRoundTrip() throws {
		var settings = PostProcessingSettings()
		settings.acceleratedModels = ["gemma4-e4b-4bit"]
		let again = try JSONDecoder().decode(PostProcessingSettings.self, from: JSONEncoder().encode(settings))
		XCTAssertEqual(again.acceleratedModels, ["gemma4-e4b-4bit"])
	}

	func testPre26SettingsMoveOntoStyles() throws {
		let json = #"{"enabled":true,"autoMode":"rewrite","boxDefaultMode":"clean","customCleanPrompt":"Only commas.","rewriteStrictness":"lengthOnly","lengthTolerancePercent":40,"cleanMaxOutputFactor":1.8,"autoStyleIDx":1}"#
		let decoded = try JSONDecoder().decode(PostProcessingSettings.self, from: Data(json.utf8))
		XCTAssertEqual(decoded.autoStyleID, AIStyleCatalog.taskID)
		XCTAssertEqual(decoded.boxStyleID, AIStyleCatalog.cleanID)
		XCTAssertEqual(decoded.style(id: AIStyleCatalog.cleanID).instruction, "Only commas.")
		XCTAssertEqual(decoded.style(id: AIStyleCatalog.cleanID).outputFactor, 1.8)
		XCTAssertEqual(decoded.style(id: AIStyleCatalog.cleanID).lengthTolerancePercent, 40)
		XCTAssertEqual(decoded.style(id: AIStyleCatalog.taskID).strictness, .lengthOnly)
		// Round trip keeps the migrated values and drops the legacy keys.
		let again = try JSONDecoder().decode(PostProcessingSettings.self, from: JSONEncoder().encode(decoded))
		XCTAssertEqual(again, decoded)
		XCTAssertFalse(String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self).contains("\"autoMode\""))
	}

	func testUnknownValuesDoNotBreakDecoding() throws {
		let json = #"{"enabled":true,"autoScope":"future","unloadPolicy":"sometimes","customStyles":[{"id":"custom-1","name":"X","instruction":"Y","strictness":"paranoid"}]}"#
		let decoded = try JSONDecoder().decode(PostProcessingSettings.self, from: Data(json.utf8))
		XCTAssertTrue(decoded.enabled)
		XCTAssertEqual(decoded.autoScope, .normalOnly)
		XCTAssertEqual(decoded.unloadPolicy, .afterIdle)
		XCTAssertEqual(decoded.customStyles.first?.strictness, .keyFacts)
	}
}

final class PolishSanitizerTests: XCTestCase {
	func testStripsThinkingAndLabels() {
		let output = "<think>user wants commas</think>\nCorrected text: Hallo, Welt."
		XCTAssertEqual(PolishOutputSanitizer.clean(output, input: "hallo welt"), "Hallo, Welt.")
	}

	func testStripsUnclosedThinking() {
		XCTAssertEqual(PolishOutputSanitizer.clean("Hallo Welt.<think>and then", input: "hallo welt"), "Hallo Welt.")
	}

	func testStripsWrappingQuotesOnlyWhenInputHadNone() {
		XCTAssertEqual(PolishOutputSanitizer.clean("\"Hallo Welt.\"", input: "hallo welt"), "Hallo Welt.")
		XCTAssertEqual(PolishOutputSanitizer.clean("\"Zitat.\"", input: "\"zitat\""), "\"Zitat.\"")
	}

	func testStripsCodeFenceAndMarkers() {
		XCTAssertEqual(PolishOutputSanitizer.clean("```\nHallo Welt.\n```>>>", input: "hallo welt"), "Hallo Welt.")
	}
}

final class PolishChunkerTests: XCTestCase {
	func testShortTextIsOneChunk() {
		XCTAssertEqual(PolishChunker.chunks("Ein kurzer Text."), ["Ein kurzer Text."])
	}

	func testLongTextSplitsAtParagraphsAndSentences() {
		let sentence = Array(repeating: "Wort", count: 30).joined(separator: " ") + ". "
		let paragraph = String(repeating: sentence, count: 3)
		let text = [paragraph, paragraph, paragraph].joined(separator: "\n\n")
		let chunks = PolishChunker.chunks(text, maxWords: 100)
		XCTAssertGreaterThan(chunks.count, 1)
		// The size is a guide: sections end at the next sentence or paragraph end, never past twice the size.
		XCTAssertTrue(chunks.allSatisfy { PolishGuard.words($0).count <= 200 })
		XCTAssertTrue(chunks.allSatisfy { $0.hasSuffix(".") })
		XCTAssertEqual(chunks.flatMap { PolishGuard.words($0) }.count, PolishGuard.words(text).count)
	}

	/// Decimals, dates and abbreviations are no sentence ends, so a section never ends inside them.
	func testSectionsNeverEndInsideNumbersOrAbbreviations() {
		let sentence = "Der Patient bekommt 2.5 mg Ramipril am 14.3. um 9 Uhr, z. B. nach dem Frühstück mit Dr. Meier. "
		let text = String(repeating: sentence, count: 12)
		let split = PolishChunker.split(text, maxWords: 40)
		XCTAssertGreaterThan(split.chunks.count, 2)
		for chunk in split.chunks {
			XCTAssertTrue(chunk.hasSuffix("Meier."), chunk)
			XCTAssertTrue(chunk.hasPrefix("Der Patient"), chunk)
		}
		XCTAssertEqual(PolishChunker.join(split.chunks, separators: split.separators), text.trimmingCharacters(in: .whitespaces))
	}

	/// Once the size is reached, a paragraph end shortly after is preferred to the next sentence end.
	func testAParagraphEndShortlyAfterIsPreferred() {
		let sentence = "Hier steht ein ganz normaler Satz mit zehn Wörtern drin. "
		let first = String(repeating: sentence, count: 6).trimmingCharacters(in: .whitespaces)
		let second = String(repeating: sentence, count: 6).trimmingCharacters(in: .whitespaces)
		let text = first + "\n\n" + second
		let split = PolishChunker.split(text, maxWords: 50, hardMaxWords: 200)
		XCTAssertEqual(split.chunks, [first, second])
		XCTAssertEqual(split.separators, ["\n\n", ""])
	}

	/// Text without any punctuation is cut between words, never past the hard limit.
	func testTextWithoutPunctuationIsCutAtTheHardLimit() {
		let text = Array(repeating: "wort", count: 500).joined(separator: " ")
		let split = PolishChunker.split(text, maxWords: 100)
		XCTAssertGreaterThan(split.chunks.count, 1)
		XCTAssertTrue(split.chunks.allSatisfy { PolishGuard.words($0).count <= 200 })
		XCTAssertEqual(PolishChunker.join(split.chunks, separators: split.separators), text)
	}

	/// A very small rest joins the section before it; line breaks inside a paragraph stay as they were.
	func testSmallRestJoinsThePreviousSectionAndLineBreaksStay() {
		let sentence = "Ein Satz mit genau acht Wörtern steht hier.\n"
		let text = String(repeating: sentence, count: 13) + "Kurz."
		let split = PolishChunker.split(text, maxWords: 50)
		XCTAssertFalse(split.chunks.contains("Kurz."))
		XCTAssertEqual(PolishChunker.join(split.chunks, separators: split.separators), text)
	}

	/// A long paragraph split at sentences must not gain paragraph breaks.
	func testJoinKeepsParagraphStructureExactly() {
		let sentences = (1...40).map { "Satz Nummer \($0) hat ein paar Wörter." }.joined(separator: " ")
		let text = sentences + "\n\nKurzer Absatz am Ende."
		let split = PolishChunker.split(text, maxWords: 60)
		XCTAssertGreaterThan(split.chunks.count, 2)
		let joined = PolishChunker.join(split.chunks, separators: split.separators)
		XCTAssertEqual(joined.components(separatedBy: "\n\n").count, 2)
		XCTAssertEqual(joined, text)
	}

	func testJoinOfPartialResultsUsesTheRightSeparators() {
		let text = "Erster Absatz.\n\nZweiter Absatz."
		let split = PolishChunker.Split(chunks: ["Erster Absatz.", "Zweiter Absatz."], separators: ["\n\n", ""])
		XCTAssertEqual(PolishChunker.join(split.chunks, separators: split.separators), text)
		XCTAssertEqual(PolishChunker.join(["Erster Absatz."], separators: split.separators), "Erster Absatz.")
	}
}

final class WordDiffTests: XCTestCase {
	func testMarksChangedWords() {
		XCTAssertEqual(
			WordDiff.diff("der patient bekommt 25 mg", "Der Patient bekommt 25 mg."),
			[
				.init(.removed, "der patient"), .init(.added, "Der Patient"),
				.init(.same, "bekommt 25"), .init(.removed, "mg"), .init(.added, "mg."),
			]
		)
	}

	func testIdenticalTextIsOneSegment() {
		XCTAssertEqual(WordDiff.diff("a b c", "a b c"), [.init(.same, "a b c")])
	}
}

final class AIStyleCatalogTests: XCTestCase {
	func testBuiltInsAreCompleteAndDistinct() {
		let ids = AIStyleCatalog.builtIns.map(\.id)
		XCTAssertEqual(Set(ids).count, ids.count)
		XCTAssertEqual(ids, ["clean", "clean-sentences", "task", "key-facts", "email", "message", "note", "prompt", "meeting-minutes", "formal-report", "translate"])
		XCTAssertEqual(AIStyleCatalog.builtIn(id: "clean")?.instruction, PolishPrompt.defaultClean)
		// Numbers and negations of a fact list are checked; the length is not (key-facts mode).
		XCTAssertEqual(AIStyleCatalog.builtIn(id: "key-facts")?.strictness, .keyFacts)
		XCTAssertEqual(AIStyleCatalog.builtIn(id: "clean")!.longTextForm, .sections)
	}

	func testOneOffInstruction() {
		let style = AIStyle.oneOff(instruction: "  List all open questions ")
		XCTAssertTrue(style.instruction.contains("Instruction: List all open questions"))
		XCTAssertEqual(style.strictness, .off)
		XCTAssertTrue(style.isCustom)
	}
}

final class ContextAnalyzerTests: XCTestCase {
	private let general: (String, String) -> Bool = { word, _ in
		["Nachricht", "Projekt", "Termin", "Grüße", "Dank", "Bericht", "Meier"].contains(word)
	}

	func testAnalysesPositionAddressLanguageTermsAndLists() {
		let mail = AIContext(appName: "Mail", textBeforeCursor: "Sehr geehrte Frau Dr. Meier,\n\nvielen Dank für Ihre Nachricht zum Projekt Aurora und den Bericht von SwiftUI-Team. Wir")
		let hints = ContextAnalyzer.analyze(mail, isGeneralWord: general)
		XCTAssertEqual(hints.position, .midSentence)
		XCTAssertTrue(hints.needsLeadingSpace)
		XCTAssertEqual(hints.address, .formal)
		XCTAssertEqual(hints.language, "de")
		XCTAssertTrue(hints.terms.contains("Aurora"))
		XCTAssertTrue(hints.terms.contains("SwiftUI-Team"))
		XCTAssertTrue(hints.terms.contains("Meier"))
		XCTAssertFalse(hints.terms.contains("Nachricht"), "ordinary words are not terms")
		XCTAssertFalse(hints.terms.contains("Ihre"))

		let list = ContextAnalyzer.analyze(AIContext(textBeforeCursor: "Einkauf:\n- Milch\n- "))
		XCTAssertEqual(list.listMarker, "- ")
		XCTAssertEqual(list.position, .midSentence)
		XCTAssertFalse(list.needsLeadingSpace)

		let chat = ContextAnalyzer.analyze(AIContext(textBeforeCursor: "hey, hast du morgen zeit? "))
		XCTAssertEqual(chat.address, .informal)
		XCTAssertEqual(chat.position, .sentenceStart)
		XCTAssertFalse(chat.needsLeadingSpace)

		XCTAssertEqual(ContextAnalyzer.analyze(AIContext(appName: "ChatGPT", textBeforeCursor: "")).position, .empty)
	}

	func testContinuationFitsCapitalsAndSpace() {
		var mid = ContextHints()
		mid.position = .midSentence
		mid.needsLeadingSpace = true
		XCTAssertEqual(ContextAnalyzer.adaptInsertion("Und dann gehen wir.", hints: mid), " und dann gehen wir.")
		XCTAssertEqual(ContextAnalyzer.adaptInsertion("Patienten kommen.", hints: mid), " Patienten kommen.", "German nouns keep their capital")
		XCTAssertEqual(ContextAnalyzer.adaptInsertion("Sie kommen morgen.", hints: mid), " Sie kommen morgen.", "formal Sie keeps its capital")
		XCTAssertEqual(ContextAnalyzer.adaptInsertion(", danke.", hints: mid), ", danke.", "no space before punctuation")
		var start = ContextHints()
		start.position = .sentenceStart
		XCTAssertEqual(ContextAnalyzer.adaptInsertion("morgen geht es los.", hints: start), "Morgen geht es los.")
		XCTAssertEqual(ContextAnalyzer.adaptInsertion("so bleibt es", hints: ContextHints()), "so bleibt es", "nothing known, nothing changed")
	}

	func testTermsFromTheFieldFixSpelling() {
		let fixed = ContextAnalyzer.applyTerms("das projekt aurora mit herrn maier und dem swiftui-team", terms: ["Aurora", "Meier", "SwiftUI-Team"])
		XCTAssertEqual(fixed, "das projekt Aurora mit herrn Meier und dem SwiftUI-Team", "the spelling written in the field wins")
		XCTAssertEqual(ContextAnalyzer.applyTerms("mit Ina", terms: ["Ida"]), "mit Ina", "short words change only on the same spelling")
		XCTAssertEqual(ContextAnalyzer.applyTerms("Rivaroxabahn ist neu", terms: ["Rivaroxaban"]), "Rivaroxaban ist neu", "same sound, close spelling")
		XCTAssertEqual(ContextAnalyzer.applyTerms("ein Bericht", terms: ["Berichte"], isGeneralWord: { w, _ in w == "Bericht" }), "ein Bericht", "dictionary words stay")
	}

	func testPromptContainsOnlyDerivedHintsUnlessExperimental() {
		let context = AIContext(appName: "Mail", profileName: "Mail", textBeforeCursor: "Sehr geehrte Frau Meier, wir haben das Projekt Aurora")
		let hints = ContextAnalyzer.analyze(context)
		var settings = ContextSettings()
		XCTAssertNil(ContextAnalyzer.prompt(hints, context: context, settings: settings), "off by default")
		settings.use = .appOnly
		let appOnly = ContextAnalyzer.prompt(hints, context: context, settings: settings)!
		XCTAssertTrue(appOnly.contains("“Mail”"))
		XCTAssertFalse(appOnly.contains("Aurora"))
		settings.use = .analyzed
		let analyzed = ContextAnalyzer.prompt(hints, context: context, settings: settings)!
		XCTAssertTrue(analyzed.contains("reference only"))
		XCTAssertTrue(analyzed.contains("formally (Sie)"))
		XCTAssertTrue(analyzed.contains("Aurora"))
		XCTAssertFalse(analyzed.contains("wir haben das"), "no raw text")
		settings.sendNearbyText = true
		XCTAssertTrue(ContextAnalyzer.prompt(hints, context: context, settings: settings)!.contains("wir haben das Projekt"))
		settings.terms = false
		settings.sendNearbyText = false
		XCTAssertFalse(ContextAnalyzer.prompt(hints, context: context, settings: settings)!.contains("Aurora"))
	}

	func testSettingsDecodeTolerantlyAndClampCharacters() throws {
		let decoded = try JSONDecoder().decode(ContextSettings.self, from: Data(#"{"use":"telepathy","characters":5000,"terms":false}"#.utf8))
		XCTAssertEqual(decoded.use, .off)
		XCTAssertEqual(decoded.characters, 1000)
		XCTAssertFalse(decoded.terms)
	}
}

/// The check as a share of kept items per check mode.
final class PolishGuardScoreTests: XCTestCase {
	private func kinds(_ original: String, _ result: String, _ strictness: GuardStrictness, lenient: Bool = false, translates: Bool = false) -> Set<PolishGuardIssue.Kind> {
		Set(PolishGuard.check(original: original, result: result, strictness: strictness, lengthTolerancePercent: 40, lenient: lenient, allowsLanguageChange: translates).map(\.kind))
	}

	func testNeighbouringNumbersThatSpellAnOriginalNumberAreKept() {
		let original = "Wir nehmen das Modell Gemma 412b und vergleichen es mit der 426b-Variante im Test morgen."
		let result = "Wir nehmen das Modell Gemma 4 12B und vergleichen es mit der 4 26B-Variante im Test morgen."
		XCTAssertEqual(kinds(original, result, .strict), [])
	}

	func testAnswerInAnotherLanguageFailsUnlessTheStyleTranslates() {
		let original = "Ich würde den Neuversuch eher nur für den Literal-Modus einbauen, weil das dort ein bisschen länger dauern darf und die Diktate sichtbar bleiben."
		let english = "I would rather only include the new attempt for the Literal mode, because it may take a bit longer there and the dictations stay visible."
		XCTAssertTrue(kinds(original, english, .strict).contains(.languageChanged))
		XCTAssertTrue(kinds(original, english, .keyFacts).contains(.languageChanged))
		XCTAssertFalse(kinds(original, english, .keyFacts, translates: true).contains(.languageChanged))
		XCTAssertFalse(kinds(original, english, .numbersOnly).contains(.languageChanged))
	}

	func testSummariesMayDropNegatedSideRemarksButNotNegatedFacts() {
		let original = "Ich weiß nicht genau, wann das war. Das Release kommt am 14. März. Die Tests übernimmt Frau Weber. Eine neue Umfrage machen wir nicht."
		let summary = "- Release am 14. März\n- Frau Weber übernimmt die Tests\n- Keine neue Umfrage"
		XCTAssertEqual(kinds(original, summary, .keyFacts), [])
		let inverted = "- Release am 14. März\n- Frau Weber übernimmt die Tests\n- Neue Umfrage machen wir"
		XCTAssertTrue(kinds(original, inverted, .keyFacts).contains(.negationChanged))
	}

	func testSummariesKeepMostNumbersAndInventNone() {
		let original = "Budget 500 Euro, Termin am 3. Mai, Raum 12, Gruppe 7 und Beginn um 9 Uhr. Das Team trifft sich danach."
		XCTAssertEqual(kinds(original, "- Budget 500 Euro\n- Termin am 3. Mai\n- Raum 12\n- Gruppe 7", .keyFacts), [])
		XCTAssertTrue(kinds(original, "- Budget 500 Euro\n- Termin am 3. Mai", .keyFacts).contains(.numberChanged))
		XCTAssertTrue(kinds(original, "- Budget 600 Euro\n- Termin am 3. Mai\n- Raum 12\n- Gruppe 7\n- Beginn 9 Uhr", .keyFacts).contains(.numberChanged))
	}

	func testStrictFallsBackEarlyButToleratesOneSlipInALongText() {
		let sentences = (1 ... 30).map { "Messung \($0) ergab den Wert \($0 * 3) im Labor." }
		let original = sentences.joined(separator: " ")
		var kept = sentences
		kept[10] = "Messung 11 ergab den Wert im Labor."
		XCTAssertFalse(kinds(original, kept.joined(separator: " "), .strict, lenient: true).contains(.numberChanged))
		var lost = sentences
		for i in [3, 10, 20] { lost[i] = "Messung ergab einen Wert im Labor." }
		XCTAssertTrue(kinds(original, lost.joined(separator: " "), .strict, lenient: true).contains(.numberChanged))
		// A short dictation has no room: one lost dose fails.
		XCTAssertTrue(kinds("Bitte 2,5 mg Apixaban geben und morgen kontrollieren.", "Bitte Apixaban geben und morgen kontrollieren.", .strict).contains(.numberChanged))
	}

	func testListNumbersAreLayoutNotInventedNumbers() {
		let original = "Wir müssen den Vertrag prüfen, die Rechnung über 400 Euro bezahlen und den Termin verschieben."
		let note = "1. Vertrag prüfen\n2. Rechnung über 400 Euro bezahlen\n3. Termin verschieben"
		XCTAssertEqual(kinds(original, note, .keyFacts), [])
	}
}
