import XCTest
@testable import HexCore

final class BoxVoiceActionTests: XCTestCase {
	func testDetectsIsolatedGermanAndEnglishBoxActions() {
		XCTAssertEqual(BoxVoiceActionDetector.detect(isolatedUtterance: "Diktat einfügen."), .confirm)
		XCTAssertEqual(BoxVoiceActionDetector.detect(isolatedUtterance: "  Insert text! "), .confirm)
		XCTAssertEqual(BoxVoiceActionDetector.detect(isolatedUtterance: "Alles kopieren"), .copy)
		XCTAssertEqual(BoxVoiceActionDetector.detect(isolatedUtterance: "Copy text"), .copy)
		XCTAssertEqual(BoxVoiceActionDetector.detect(isolatedUtterance: "Mit KI aufräumen"), .runAI)
		XCTAssertEqual(BoxVoiceActionDetector.detect(isolatedUtterance: "Clean up with AI."), .runAI)
		XCTAssertEqual(BoxVoiceActionDetector.detect(isolatedUtterance: "Diktat verwerfen"), .discard)
		XCTAssertEqual(BoxVoiceActionDetector.detect(isolatedUtterance: "Discard dictation"), .discard)
	}

	func testNeverTriggersInsideNormalSentences() {
		XCTAssertNil(BoxVoiceActionDetector.detect(isolatedUtterance: "Bitte später das Diktat einfügen"))
		XCTAssertNil(BoxVoiceActionDetector.detect(isolatedUtterance: "Wir können den Text kopieren und senden"))
		XCTAssertNil(BoxVoiceActionDetector.detect(isolatedUtterance: "Ich möchte das Diktat verwerfen lassen"))
		XCTAssertNil(BoxVoiceActionDetector.detect(isolatedUtterance: ""))
	}

	func testSpokenMarksExposeOriginalCommandWords() {
		var doc = DictationDocument()
		doc.append(utteranceID: 0, tokens: [.word("Befund"), .mark(.colon), .word("unauffällig"), .mark(.period)])
		let marksDE = doc.spokenMarks(language: "de")
		XCTAssertEqual(marksDE.count, 2)
		XCTAssertEqual(marksDE[0].glyph, ":")
		XCTAssertEqual(marksDE[0].spoken, "Doppelpunkt")
		XCTAssertEqual(marksDE[1].glyph, ".")
		XCTAssertEqual(marksDE[1].spoken, "Punkt")

		let marksEN = doc.spokenMarks(language: "en")
		XCTAssertEqual(marksEN[0].spoken, "colon")
		XCTAssertEqual(marksEN[1].spoken, "period")
	}
}
