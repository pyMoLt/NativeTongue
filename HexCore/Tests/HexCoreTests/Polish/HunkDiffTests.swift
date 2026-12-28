import Foundation
import HexCore
import XCTest

final class HunkDiffTests: XCTestCase {
	private func check(_ original: String, _ ai: String, file: StaticString = #filePath, line: UInt = #line) -> [HunkDiff.Piece] {
		let pieces = HunkDiff.pieces(original: original, ai: ai)
		let all = Set(pieces.compactMap(\.change))
		XCTAssertEqual(HunkDiff.compose(pieces, reverted: [], original: original, ai: ai), ai, "AI version", file: file, line: line)
		XCTAssertEqual(HunkDiff.compose(pieces, reverted: all, original: original, ai: ai), original, "all reverted", file: file, line: line)
		return pieces
	}

	func testReplacementInTheMiddle() {
		let pieces = check("Der Patient bekommt 25 mg heute.", "Der Patient erhält 25 mg heute.")
		XCTAssertEqual(pieces.filter(\.isChange).count, 1)
		XCTAssertEqual(pieces.first { $0.isChange }?.original, " bekommt")
		XCTAssertEqual(pieces.first { $0.isChange }?.ai, " erhält")
	}

	func testEachChangeRevertsOnItsOwn() {
		let original = "eins zwei drei vier fünf"
		let ai = "eins 2 drei vier 5"
		let pieces = check(original, ai)
		XCTAssertEqual(pieces.filter(\.isChange).count, 2)
		XCTAssertEqual(HunkDiff.compose(pieces, reverted: [0], original: original, ai: ai), "eins zwei drei vier 5")
		XCTAssertEqual(HunkDiff.compose(pieces, reverted: [1], original: original, ai: ai), "eins 2 drei vier fünf")
	}

	func testInsertionsAndDeletionsAtTheEdges() {
		_ = check("also der Befund ist gut", "Der Befund ist gut.")
		_ = check("Befund gut", "Der Befund ist gut, keine Auffälligkeiten")
		let pieces = check("Befund gut", "Befund gut und stabil")
		XCTAssertEqual(HunkDiff.compose(pieces, reverted: [0], original: "Befund gut", ai: "Befund gut und stabil"), "Befund gut")
	}

	func testLineBreaksAndListsStayAsWritten() {
		let original = "Einkauf:\n- Milch\n- Brot\n\nDanach anrufen"
		let ai = "Einkauf:\n- Milch\n- Vollkornbrot\n\nDanach Anna anrufen."
		let pieces = check(original, ai)
		let partly = HunkDiff.compose(pieces, reverted: [0], original: original, ai: ai)
		XCTAssertEqual(partly, "Einkauf:\n- Milch\n- Brot\n\nDanach Anna anrufen.")
	}

	func testMergedLinesAreAChange() {
		let pieces = check("erste Zeile\nzweite Zeile", "erste Zeile zweite Zeile")
		XCTAssertEqual(pieces.filter(\.isChange).count, 1)
	}

	func testEqualTextsHaveNoChanges() {
		let pieces = check("Alles gleich.", "Alles gleich.")
		XCTAssertTrue(pieces.allSatisfy { !$0.isChange })
	}

	func testSelectionFindsTheChangesItTouches() {
		let ranges = [(change: 0, range: NSRange(location: 5, length: 4)), (change: 1, range: NSRange(location: 20, length: 3))]
		XCTAssertEqual(HunkDiff.changes(in: NSRange(location: 0, length: 30), displayRanges: ranges), [0, 1])
		XCTAssertEqual(HunkDiff.changes(in: NSRange(location: 7, length: 2), displayRanges: ranges), [0])
		XCTAssertEqual(HunkDiff.changes(in: NSRange(location: 10, length: 5), displayRanges: ranges), [])
	}
}
