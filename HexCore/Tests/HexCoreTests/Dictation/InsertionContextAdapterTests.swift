import XCTest
@testable import HexCore

final class InsertionContextAdapterTests: XCTestCase {
	func testPrependsSingleSpaceAfterWordAndAvoidsDoubleSpaces() {
		XCTAssertEqual(
			InsertionContextAdapter.adapt("Welt", beforeCursor: "Hallo", language: "de"),
			" Welt"
		)
		XCTAssertEqual(
			InsertionContextAdapter.adapt("  Welt", beforeCursor: "Hallo ", language: "de"),
			"Welt"
		)
		XCTAssertEqual(
			InsertionContextAdapter.adapt(".", beforeCursor: "Hallo", language: "de"),
			"."
		)
		XCTAssertEqual(
			InsertionContextAdapter.adapt("Hallo", beforeCursor: "(", language: "de"),
			"Hallo"
		)
		XCTAssertEqual(
			InsertionContextAdapter.adapt("Hallo ", beforeCursor: "Wir sagen ", afterCursor: " Welt", language: "de"),
			"Hallo"
		)
	}

	func testGermanMidSentenceLowercasesNonNounsAndPreservesNounsAndAcronyms() {
		// Common German conjunctions / pronouns / verbs become lowercase mid-sentence.
		XCTAssertEqual(
			InsertionContextAdapter.adapt("Und wir sehen uns morgen", beforeCursor: "Das passt gut", language: "de"),
			" und wir sehen uns morgen"
		)
		XCTAssertEqual(
			InsertionContextAdapter.adapt("Aber bitte früh", beforeCursor: "Komm vorbei, ", language: "de"),
			"aber bitte früh"
		)
		// Sentence boundary keeps capital letter.
		XCTAssertEqual(
			InsertionContextAdapter.adapt("Und morgen geht es weiter.", beforeCursor: "Fertig. ", language: "de"),
			"Und morgen geht es weiter."
		)
		// German nouns and ALL-CAPS acronyms stay capitalized mid-sentence.
		XCTAssertEqual(
			InsertionContextAdapter.adapt("EKG unauffällig", beforeCursor: "Das heutige ", language: "de"),
			"EKG unauffällig"
		)
		XCTAssertEqual(
			InsertionContextAdapter.adapt("Patient berichtet keine Beschwerden", beforeCursor: "Der ", language: "de"),
			"Patient berichtet keine Beschwerden"
		)
	}

	func testEnglishMidSentenceLowercasesRegularWordsAndPreservesI() {
		XCTAssertEqual(
			InsertionContextAdapter.adapt("Because it works", beforeCursor: "We shipped it ", language: "en"),
			"because it works"
		)
		XCTAssertEqual(
			InsertionContextAdapter.adapt("I agree completely", beforeCursor: "Actually, ", language: "en"),
			"I agree completely"
		)
		XCTAssertEqual(
			InsertionContextAdapter.adapt("API latency dropped", beforeCursor: "The new ", language: "en"),
			"API latency dropped"
		)
	}
}
