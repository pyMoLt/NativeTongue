import XCTest
@testable import HexCore

final class AIStyleBuiltInTests: XCTestCase {
	func testEveryBuiltInHasSummaryExampleAndBlockLayout() {
		XCTAssertEqual(AIStyleCatalog.builtIns.count, 11)
		XCTAssertEqual(Set(AIStyleCatalog.builtIns.map(\.id)).count, 11, "ids are unique")
		for style in AIStyleCatalog.builtIns {
			XCTAssertFalse(style.summary.isEmpty, style.id)
			XCTAssertTrue(style.instruction.hasPrefix("TASK:"), style.id)
			XCTAssertTrue(style.instruction.contains("OUTPUT:"), style.id)
			XCTAssertTrue(style.instruction.contains("NEVER:"), style.id)
			let hasExample = !style.exampleInput.isEmpty || style.instruction.contains("Example input:")
			XCTAssertTrue(hasExample, "\(style.id) needs a worked example")
		}
	}

	func testNewStylesAndTheirChecks() throws {
		let minutes = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.meetingMinutesID))
		XCTAssertEqual(minutes.strictness, .off)
		XCTAssertEqual(minutes.longTextForm, .headings)
		XCTAssertTrue(minutes.instruction.contains("## Action items"))
		let formal = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.formalReportID))
		XCTAssertEqual(formal.strictness, .keyFacts)
		XCTAssertEqual(formal.longTextForm, .sections)
		let translate = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.translateID))
		XCTAssertEqual(translate.strictness, .numbersOnly)
		XCTAssertEqual(AIStyleCatalog.builtIn(id: AIStyleCatalog.keyFactsID)?.strictness, .keyFacts)
	}

	func testTranslateGuardAllowsNegationWordsButProtectsNumbers() {
		let original = "Bitte nicht mehr als 3,5 mg geben und config.json nicht ändern."
		let good = "Please do not give more than 3.5 mg and do not change config.json."
		XCTAssertEqual(PolishGuard.check(original: original, result: good, strictness: .numbersOnly, lengthTolerancePercent: 25), [])
		let lostNumber = "Please do not give more than 35 mg and do not change config.json."
		// "3,5 mg" is gone and "35 mg" is new: both count as a changed number.
		XCTAssertEqual(Set(PolishGuard.check(original: original, result: lostNumber, strictness: .numbersOnly, lengthTolerancePercent: 25).map(\.kind)), [.numberChanged])
		let lostCode = "Please do not give more than 3.5 mg and do not change the configuration."
		XCTAssertEqual(PolishGuard.check(original: original, result: lostCode, strictness: .numbersOnly, lengthTolerancePercent: 25).map(\.kind), [.codeChanged])
		// The key-facts check would reject the correct translation ("nicht" is gone).
		XCTAssertFalse(PolishGuard.check(original: original, result: good, strictness: .keyFacts, lengthTolerancePercent: 25).isEmpty)
	}

	func testUneditedBuiltInsGetNewPromptsAndEditsStay() throws {
		// Settings saved by an older version: one edited built-in without a summary field, no new styles.
		let json = #"{"editedStyles":[{"id":"email","name":"Mail","instruction":"My own e-mail rules."}],"customStyles":[]}"#
		let settings = try JSONDecoder().decode(PostProcessingSettings.self, from: Data(json.utf8))
		let email = settings.style(id: AIStyleCatalog.emailID)
		XCTAssertEqual(email.instruction, "My own e-mail rules.")
		XCTAssertEqual(email.name, "Mail")
		XCTAssertEqual(email.summary, AIStyleCatalog.builtIn(id: AIStyleCatalog.emailID)?.summary)
		XCTAssertEqual(settings.style(id: AIStyleCatalog.noteID), AIStyleCatalog.builtIn(id: AIStyleCatalog.noteID))
		for id in [AIStyleCatalog.meetingMinutesID, AIStyleCatalog.formalReportID, AIStyleCatalog.translateID] {
			XCTAssertTrue(settings.allStyles.contains { $0.id == id }, id)
		}
	}

	func testSummaryRoundTrips() throws {
		var style = AIStyle.newCustom(name: "Protocol")
		style.summary = "Writes a protocol."
		let decoded = try JSONDecoder().decode(AIStyle.self, from: JSONEncoder().encode(style))
		XCTAssertEqual(decoded.summary, "Writes a protocol.")
	}
}
