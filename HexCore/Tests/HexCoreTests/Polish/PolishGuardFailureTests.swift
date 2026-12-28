import XCTest
@testable import HexCore

final class PolishGuardFailureTests: XCTestCase {
	private let dictation = "also wir haben heute die quartalszahlen besprochen der umsatz liegt bei 2,4 millionen euro und damit etwa acht prozent über dem vorjahr die kosten sind aber auch gestiegen"

	func testRepeatedLinesAreAFailureInEveryStyle() {
		let looped = Array(repeating: "- Henry's father's name is Arthur\n- Henry's mother's name is Martha", count: 6).joined(separator: "\n")
		for strictness in GuardStrictness.allCases {
			let issues = PolishGuard.check(original: "Henry lives with Arthur and Martha.", result: looped, strictness: strictness, lengthTolerancePercent: 40)
			XCTAssertTrue(issues.contains { $0.kind == .repetition }, "\(strictness)")
		}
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
