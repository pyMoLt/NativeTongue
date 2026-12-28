import XCTest
@testable import HexCore

final class PolishGuardFailureTests: XCTestCase {
	private let dictation = "also wir haben heute die quartalszahlen besprochen der umsatz liegt bei 2,4 millionen euro und damit etwa acht prozent über dem vorjahr die kosten sind aber auch gestiegen"

	func testATranslationInTheSameLanguageIsFlagged() {
		let german = "Die nächste Kontrolle ist am 20. Februar um 15.30 Uhr, und die Nierenwerte sind stabil."
		let english = "The next check-up is on 20 February at 15:30, and the kidney values are stable."
		let unchanged = PolishGuard.check(original: german, result: german, strictness: .numbersOnly, lengthTolerancePercent: 40,
		                                  allowsLanguageChange: true, requiresLanguageChange: true)
		XCTAssertTrue(unchanged.contains { $0.kind == .notTranslated })
		let translated = PolishGuard.check(original: german, result: english, strictness: .numbersOnly, lengthTolerancePercent: 40,
		                                   allowsLanguageChange: true, requiresLanguageChange: true)
		XCTAssertFalse(translated.contains { $0.kind == .notTranslated })
	}

	func testAnEnglishAnswerToAGermanCleanUpIsFlagged() {
		let issues = PolishGuard.check(original: dictation, result: "So we discussed the quarterly figures today, revenue is 2.4 million euros, about eight percent above last year, but costs have also risen.",
		                               strictness: .keyFacts, lengthTolerancePercent: 40)
		XCTAssertTrue(issues.contains { $0.kind == .languageChanged })
	}

	func testATranslationMayWriteTimesOnTheTwelveHourClock() {
		let original = "Die nächste Kontrolle ist am 20. Februar um 15.30 Uhr, danach um 9 Uhr."
		let english = "The next check-up is on February 20 at 3:30 PM, then at 9 a.m."
		XCTAssertTrue(PolishGuard.compareNumbers(original: original, result: english).missing.isEmpty)
		XCTAssertTrue(PolishGuard.compareNumbers(original: original, result: "The next check-up is on February 20 at 15:30, then at 9:00.").missing.filter { $0 != "9" }.isEmpty)
		// A wrong half of the day still counts.
		XCTAssertEqual(PolishGuard.compareNumbers(original: original, result: "The next check-up is on February 20 at 3:30 AM, then at 9 a.m.").missing, ["15.30"])
		// The German "am" is no time marker.
		XCTAssertEqual(PolishGuard.withTimesAs24Hours("Kontrolle am 3 am Montag"), "Kontrolle am 3 am Montag")
	}

	func testANegationKeptInASplitSentenceCounts() {
		let original = "beim thema personal gibt es noch keine entscheidung herr yilmaz möchte zwei neue stellen im support die geschäftsführung will erst die zahlen vom dezember abwarten und dann im februar entscheiden"
		let result = "Zum Thema Personal gibt es noch keine Entscheidung. Herr Yilmaz möchte zwei neue Stellen im Support, aber die Geschäftsführung möchte erst die Zahlen von Dezember abwarten und dann im Februar entscheiden."
		let issues = PolishGuard.check(original: original, result: result, strictness: .keyFacts, lengthTolerancePercent: 40)
		XCTAssertFalse(issues.contains { $0.kind == .negationChanged })
		let dropped = result.replacingOccurrences(of: "gibt es noch keine Entscheidung", with: "gibt es eine Entscheidung")
		XCTAssertTrue(PolishGuard.check(original: original, result: dropped, strictness: .keyFacts, lengthTolerancePercent: 40).contains { $0.kind == .negationChanged })
	}

	func testThousandsGroupsAreTheSameNumber() {
		let original = "das spart ungefähr 40000 euro im jahr und kostet 1250 dollar"
		for result in ["Das spart ungefähr 40.000 Euro im Jahr und kostet 1.250 Dollar.", "Das spart ungefähr 40,000 Euro im Jahr und kostet 1,250 Dollar."] {
			let numbers = PolishGuard.compareNumbers(original: original, result: result)
			XCTAssertTrue(numbers.missing.isEmpty && numbers.invented.isEmpty, "\(numbers)")
		}
		// A real change still counts.
		XCTAssertEqual(PolishGuard.compareNumbers(original: original, result: "Das spart 4.000 Euro und kostet 1.250 Dollar.").missing, ["40000"])
	}

	func testRepeatedLinesAreAFailureInEveryStyle() {
		let looped = Array(repeating: "- Henry's father's name is Arthur\n- Henry's mother's name is Martha", count: 6).joined(separator: "\n")
		for strictness in GuardStrictness.allCases {
			let issues = PolishGuard.check(original: "Henry lives with Arthur and Martha.", result: looped, strictness: strictness, lengthTolerancePercent: 40)
			XCTAssertTrue(issues.contains { $0.kind == .repetition }, "\(strictness)")
		}
	}

	func testAListMayRepeatASentenceAsOftenAsTheDictation() {
		let sentence = "Aktuell nimmt er 500 mg Metformin einmal täglich, das bleibt so."
		let original = (1 ... 3).map { "Patient Nummer \($0) kommt zur Kontrolle. \(sentence)" }.joined(separator: " ")
		let list = (1 ... 3).map { "- Patient Nummer \($0) kommt zur Kontrolle.\n- \(sentence)" }.joined(separator: "\n")
		XCTAssertFalse(PolishGuard.isRepeating(list, original: original))
		let looped = list + "\n- \(sentence)\n- \(sentence)"
		XCTAssertTrue(PolishGuard.isRepeating(looped, original: original))
	}

	func testRepetitionThatTheDictationContainsIsFine() {
		let line = "Bitte jeden Morgen die Ventile prüfen und notieren"
		let original = Array(repeating: line, count: 3).joined(separator: "\n")
		let issues = PolishGuard.check(original: original, result: original, strictness: .keyFacts, lengthTolerancePercent: 40)
		XCTAssertFalse(issues.contains { $0.kind == .repetition })
	}

	func testMetaAnswersAndRefusalsAreDetected() {
		for answer in ["Here is the corrected text:\nAlso, wir haben …", "Hier ist der bereinigte Text:\nAlso …", "I'm sorry, but I can't help with that.",
		               "Es tut mir leid, das kann ich nicht.", "Text:\n<<<\nAlso wir haben …\n>>>"] {
			let issues = PolishGuard.check(original: dictation, result: answer, strictness: .keyFacts, lengthTolerancePercent: 40)
			XCTAssertTrue(issues.contains { $0.kind == .metaAnswer }, answer)
		}
	}

	func testDictationsThatStartLikeAnAnswerAreNotFlagged() {
		let original = "hier ist der bericht für heute die anlage läuft stabil"
		let result = "Hier ist der Bericht für heute: Die Anlage läuft stabil."
		XCTAssertFalse(PolishGuard.check(original: original, result: result, strictness: .strict, lengthTolerancePercent: 40).contains { $0.kind == .metaAnswer })
		XCTAssertFalse(PolishGuard.check(original: "Gerne erledigt. Die Zahlen folgen.", result: "Gerne erledigt. Die Zahlen folgen.", strictness: .keyFacts, lengthTolerancePercent: 40).contains { $0.kind == .metaAnswer })
	}

	func testRoughLengthRangeForStylesWithoutLengthCheck() {
		let long = Array(repeating: dictation, count: 4).joined(separator: " ")
		XCTAssertTrue(PolishGuard.check(original: long, result: "- Umsatz", strictness: .keyFacts, lengthTolerancePercent: 40, outputFactor: 0.7)
			.contains { $0.kind == .lengthChanged })
		XCTAssertFalse(PolishGuard.check(original: long, result: "- Umsatz 2,4 Millionen Euro, acht Prozent über Vorjahr\n- Kosten gestiegen", strictness: .keyFacts, lengthTolerancePercent: 40, outputFactor: 0.7)
			.contains { $0.kind == .lengthChanged })
		// Without an expected output length (older callers) nothing changes.
		XCTAssertTrue(PolishGuard.check(original: long, result: "- Umsatz 2,4 Millionen Euro, acht Prozent", strictness: .keyFacts, lengthTolerancePercent: 40).isEmpty)
	}

	func testLenientCheckSkipsExactCountsButKeepsClearFailures() {
		let original = "der wert liegt bei 20 und nicht bei 25 und wir messen am montag noch einmal nach"
		let result = "Der Wert liegt bei 20, nicht bei 25. Wir messen am Montag nach, 20 ist bestätigt."
		XCTAssertTrue(PolishGuard.check(original: original, result: result, strictness: .strict, lengthTolerancePercent: 40).contains { $0.kind == .numberChanged })
		XCTAssertFalse(PolishGuard.check(original: original, result: result, strictness: .strict, lengthTolerancePercent: 40, lenient: true).contains { $0.kind == .numberChanged })
		// A dropped number still counts in the lenient check.
		XCTAssertTrue(PolishGuard.check(original: original, result: "Der Wert liegt bei 20. Wir messen am Montag nach.", strictness: .strict, lengthTolerancePercent: 40, lenient: true)
			.contains { $0.kind == .numberChanged })
	}
}
