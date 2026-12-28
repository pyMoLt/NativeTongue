import XCTest
@testable import HexCore

final class PolishReasoningTests: XCTestCase {
	func testEveryKnownReasoningFormatIsRemoved() {
		let cases = [
			"<think>plan the commas</think>Hallo, Welt.",
			"<thinking>plan</thinking>\nHallo, Welt.",
			"<|channel>thought\nThe user wants commas.<channel|>Hallo, Welt.",
			"<|channel|>analysis<|message|>commas<|end|><|start|>assistant<|channel|>final<|message|>Hallo, Welt.",
			"[THINK]commas[/THINK]Hallo, Welt.",
			"<|begin_of_thought|>commas<|end_of_thought|>Hallo, Welt.",
			"◁think▷commas◁/think▷Hallo, Welt.",
			"The template opened it already.</think>Hallo, Welt.",
		]
		for output in cases {
			let result = PolishReasoning.strip(output)
			XCTAssertEqual(result.text.trimmingCharacters(in: .whitespacesAndNewlines), "Hallo, Welt.", output)
			XCTAssertTrue(result.found, output)
			XCTAssertFalse(result.unclosed, output)
			XCTAssertEqual(PolishOutputSanitizer.clean(output, input: "hallo welt"), "Hallo, Welt.", output)
		}
	}

	func testCutOffReasoningLeavesNothingAndIsMarked() {
		let result = PolishReasoning.strip("<|channel>thought\nThe user wants")
		XCTAssertEqual(result.text, "")
		XCTAssertTrue(result.found)
		XCTAssertTrue(result.unclosed)
	}

	func testPlainAnswersStayUntouched() {
		let text = "Wir treffen uns um 10 Uhr. Bitte <b>nicht</b> vergessen."
		let result = PolishReasoning.strip(text)
		XCTAssertEqual(result.text, text)
		XCTAssertFalse(result.found)
	}
}
