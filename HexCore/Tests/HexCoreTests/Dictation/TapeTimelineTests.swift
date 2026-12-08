import XCTest
@testable import HexCore

final class TapeTimelineTests: XCTestCase {
	private func tone(seconds: Double, amplitude: Float = 0.4, freq: Double = 220) -> [Float] {
		let count = Int((seconds * Double(TapeTimeline.sampleRate)).rounded())
		return (0..<count).map { idx in
			let t = Double(idx) / Double(TapeTimeline.sampleRate)
			return amplitude * Float(sin(2 * Double.pi * freq * t))
		}
	}

	private func silence(seconds: Double) -> [Float] {
		[Float](repeating: 0, count: Int((seconds * Double(TapeTimeline.sampleRate)).rounded()))
	}

	func testAppendInsertOverwriteFromHereAndDeleteWithWordShifts() {
		var tape = TapeTimeline()
		let first = tape.append(tone(seconds: 2.0))
		XCTAssertEqual(first.editedRangeSec.lowerBound, 0, accuracy: 0.01)
		XCTAssertEqual(first.editedRangeSec.upperBound, 2.0, accuracy: 0.02)
		tape.replaceAllWords(TapeTimeline.synthesizeWords(from: "Hallo Welt heute", in: 0..<2.0))
		XCTAssertEqual(tape.fullText, "Hallo Welt heute")
		XCTAssertEqual(tape.peaks.count, 80)

		// Insert 1 s in the middle at 1.0 s -> total ~3 s, trailing word shifts right by ~1 s.
		let beforeLastStart = tape.words.last!.startSec
		let inserted = tape.record(tone(seconds: 1.0), playheadSec: 1.0, selectionSec: nil, mode: .insert)
		XCTAssertEqual(tape.durationSec, 3.0, accuracy: 0.05)
		XCTAssertEqual(inserted.newPlayheadSec, 2.0, accuracy: 0.05)
		XCTAssertGreaterThan(tape.words.last!.startSec, beforeLastStart + 0.8)

		// Undo restores exact 2 s tape and 3 original words.
		let restored = tape.undo(currentPlayheadSec: 2.0)
		XCTAssertEqual(restored?.playheadSec ?? -1, 1.0, accuracy: 0.01)
		XCTAssertEqual(tape.durationSec, 2.0, accuracy: 0.02)
		XCTAssertEqual(tape.words.count, 3)

		// Redo re-applies the 1 s insert.
		XCTAssertTrue(tape.canRedo)
		_ = tape.redo()
		XCTAssertEqual(tape.durationSec, 3.0, accuracy: 0.05)

		// Range selection always performs splice-replace (longer replacement shifts tail right).
		let replaced = tape.record(tone(seconds: 1.5), playheadSec: 0.5, selectionSec: 0.5..<1.0, mode: .overwrite)
		XCTAssertEqual(tape.durationSec, 4.0, accuracy: 0.08)
		XCTAssertEqual(replaced.editedRangeSec.lowerBound, 0.5, accuracy: 0.03)

		// FromHere truncates everything from 1.0 s and appends 0.5 s -> ~1.5 s total.
		_ = tape.record(tone(seconds: 0.5), playheadSec: 1.0, selectionSec: nil, mode: .fromHere)
		XCTAssertEqual(tape.durationSec, 1.5, accuracy: 0.05)

		// Delete range 0.2..<0.7 -> ~1.0 s total.
		_ = tape.deleteRange(0.2..<0.7)
		XCTAssertEqual(tape.durationSec, 1.0, accuracy: 0.05)

		// Clear frees everything.
		tape.clear()
		XCTAssertTrue(tape.isEmpty)
		XCTAssertTrue(tape.words.isEmpty)
		XCTAssertTrue(tape.peaks.isEmpty)
		XCTAssertFalse(tape.canUndo)
	}

	func testCrossfadeJoinPreventsStepDiscontinuity() {
		let left = [Float](repeating: 0.8, count: 1_000)
		let right = [Float](repeating: -0.8, count: 1_000)
		let joined = TapeTimeline.crossfadeJoin(left, right)
		XCTAssertEqual(joined.count, 2_000 - TapeTimeline.crossfadeSamples)
		// Max sample-to-sample jump across the crossfade stays tiny compared to 1.6 step.
		var maxDelta: Float = 0
		for i in 1..<joined.count {
			maxDelta = max(maxDelta, abs(joined[i] - joined[i - 1]))
		}
		XCTAssertLessThan(maxDelta, 0.05)
	}

	func testLocalRetranscribeWindowSnapsToQuietPauseAndSplicesWords() {
		// 2 s speech, 0.5 s silence, 2 s speech, 0.5 s silence, 2 s speech = 7 s
		let audio = tone(seconds: 2.0) + silence(seconds: 0.5) + tone(seconds: 2.0) + silence(seconds: 0.5) + tone(seconds: 2.0)
		let initialWords = [
			TapeWord(text: "Erster", startSec: 0.1, endSec: 0.9),
			TapeWord(text: "Satz.", startSec: 1.0, endSec: 1.9),
			TapeWord(text: "Alter", startSec: 2.6, endSec: 3.4),
			TapeWord(text: "Mittelteil.", startSec: 3.5, endSec: 4.4),
			TapeWord(text: "Letzter", startSec: 5.1, endSec: 5.9),
			TapeWord(text: "Teil.", startSec: 6.0, endSec: 6.9),
		]
		var tape = TapeTimeline(samples: audio, words: initialWords)
		let (windowSec, slice) = tape.retranscribeWindow(around: 2.6..<4.4, paddingSec: 0.4)
		XCTAssertFalse(slice.isEmpty)
		// Boundaries should snap cleanly into the surrounding silences (~2.25 s and ~4.75 s).
		XCTAssertGreaterThan(windowSec.lowerBound, 1.9)
		XCTAssertLessThan(windowSec.lowerBound, 2.6)
		XCTAssertGreaterThan(windowSec.upperBound, 4.4)
		XCTAssertLessThan(windowSec.upperBound, 5.1)

		let replacement = TapeTimeline.synthesizeWords(
			from: "Neuer korrigierter Mittelteil.",
			in: 0..<(windowSec.upperBound - windowSec.lowerBound)
		)
		tape.spliceWords(replacement, into: windowSec)
		XCTAssertEqual(tape.fullText, "Erster Satz. Neuer korrigierter Mittelteil. Letzter Teil.")
	}

	func testSynchronized30SecondWindowAndBidirectionalMapping() {
		var words: [TapeWord] = []
		for i in 0..<60 {
			let start = Double(i)
			let text = (i % 5 == 4) ? "Wort\(i)." : "Wort\(i)"
			words.append(TapeWord(text: text, startSec: start + 0.05, endSec: start + 0.85))
		}
		let tape = TapeTimeline(samples: silence(seconds: 60), words: words)

		let slice = tape.window(around: 30.2, windowSeconds: 30)
		XCTAssertEqual(slice.windowSec.lowerBound, 15.2, accuracy: 0.01)
		XCTAssertEqual(slice.windowSec.upperBound, 45.2, accuracy: 0.01)
		XCTAssertTrue(slice.hasEarlier)
		XCTAssertTrue(slice.hasLater)
		XCTAssertEqual(slice.activeWordID, words[30].id)

		// Word IDs -> audio range -> back to word IDs.
		let picked: Set<UUID> = [words[10].id, words[11].id, words[12].id]
		let range = try! XCTUnwrap(tape.timeRange(forWordIDs: picked, paddingSec: 0.05))
		XCTAssertEqual(range.lowerBound, 10.0, accuracy: 0.01)
		XCTAssertEqual(range.upperBound, 12.9, accuracy: 0.01)
		XCTAssertEqual(tape.wordIDs(in: range), picked)

		// Sentence selection stops at period boundaries (words 5..9).
		let sentence = tape.sentenceWordIDs(containing: words[7].id)
		XCTAssertEqual(sentence, Set(words[5...9].map(\.id)))
	}

	func testSynthesizeWordsUsesExactTimingsWhenProvided() {
		let timings = [
			TranscriptWordTiming(word: "Befund", startTime: 0.1, endTime: 0.6),
			TranscriptWordTiming(word: "unauffällig", startTime: 0.7, endTime: 1.5),
		]
		let words = TapeTimeline.synthesizeWords(
			from: "Befund unauffällig.",
			in: 0..<2.0,
			timings: timings,
			uncertainWords: ["unauffällig"]
		)
		XCTAssertEqual(words.count, 2)
		XCTAssertEqual(words[0].startSec, 0.1, accuracy: 0.01)
		XCTAssertEqual(words[0].endSec, 0.6, accuracy: 0.01)
		XCTAssertFalse(words[0].isUncertain)
		XCTAssertEqual(words[1].text, "unauffällig.")
		XCTAssertEqual(words[1].startSec, 0.7, accuracy: 0.01)
		XCTAssertTrue(words[1].isUncertain)
	}
}
