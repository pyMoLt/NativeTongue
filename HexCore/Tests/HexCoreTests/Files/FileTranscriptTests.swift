import XCTest
@testable import HexCore

final class FileTranscriptTests: XCTestCase {
	private let segments = [
		TranscriptSegment(id: 0, start: 0.0, end: 2.5, text: "Hallo zusammen.", speaker: 0),
		TranscriptSegment(id: 1, start: 2.8, end: 5.0, text: "Heute geht es um das Projekt.", speaker: 0),
		TranscriptSegment(id: 2, start: 5.4, end: 9.9, text: "Danke, ich habe eine Frage zu den Zahlen aus dem letzten Quartal und zum Zeitplan.", speaker: 1),
	]

	func testSpeakerAssignmentByOverlap() {
		let plain = segments.map { var s = $0; s.speaker = nil; return s }
		let turns = [SpeakerTurn(start: 0, end: 5.2, speaker: 7), SpeakerTurn(start: 5.2, end: 10, speaker: 3)]
		let assigned = SpeakerAssigner.normalizeOrder(SpeakerAssigner.assign(plain, turns: turns))
		XCTAssertEqual(assigned.map(\.speaker), [0, 0, 1])
		let gap = [TranscriptSegment(id: 0, start: 20, end: 21, text: "x")]
		XCTAssertEqual(SpeakerAssigner.assign(gap, turns: turns).first?.speaker, 3)
	}

	func testPlainTextAndMarkdownGroupBySpeaker() {
		XCTAssertEqual(
			TranscriptExporter.plainText(segments, speakerNames: [1: "Anna"]),
			"Speaker 1: Hallo zusammen. Heute geht es um das Projekt.\n\nAnna: Danke, ich habe eine Frage zu den Zahlen aus dem letzten Quartal und zum Zeitplan."
		)
		let markdown = TranscriptExporter.markdown(segments, title: "Meeting")
		XCTAssertTrue(markdown.hasPrefix("# Meeting\n\n### Speaker 1 · 0:00\n\nHallo zusammen."))
		XCTAssertTrue(markdown.contains("### Speaker 2 · 0:05"))
	}

	func testSRTAndVTTAreValid() {
		let srt = TranscriptExporter.subtitles(segments, vtt: false)
		let blocks = srt.components(separatedBy: "\n\n").filter { !$0.isEmpty }
		XCTAssertEqual(blocks.first?.components(separatedBy: "\n").first, "1")
		XCTAssertTrue(srt.contains("00:00:00,000 --> 00:00:02,500"))
		for block in blocks {
			let lines = block.components(separatedBy: "\n").filter { !$0.isEmpty }
			XCTAssertLessThanOrEqual(lines.count - 2, 2, block)
			for line in lines.dropFirst(2) {
				XCTAssertLessThanOrEqual(line.count, 42 + "Speaker 2: ".count, line)
			}
		}
		// The last cue ends at the segment end.
		XCTAssertTrue(srt.contains("--> 00:00:09,900"))
		let vtt = TranscriptExporter.subtitles(segments, vtt: true)
		XCTAssertTrue(vtt.hasPrefix("WEBVTT\n\n00:00:00.000 --> 00:00:02.500\n<v Speaker 1>Hallo zusammen."))
	}

	func testLongSegmentIsSplitIntoSeveralCues() {
		let long = [TranscriptSegment(id: 0, start: 0, end: 12, text: String(repeating: "Wort ", count: 40))]
		let srt = TranscriptExporter.subtitles(long, vtt: false)
		let cues = srt.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .newlines).isEmpty }
		XCTAssertGreaterThan(cues.count, 1)
		XCTAssertTrue(srt.contains("--> 00:00:12,000"))
	}

	func testTimestampsAndWrap() {
		XCTAssertEqual(TranscriptExporter.timestamp(3_723.456, vtt: false), "01:02:03,456")
		XCTAssertEqual(TranscriptExporter.clock(65), "1:05")
		XCTAssertEqual(TranscriptExporter.wrap("eins zwei drei", width: 9), ["eins zwei", "drei"])
	}

	func testBlockPlannerCutsAtUtterances() {
		let utterances = (0..<10).map { index in
			Utterance(id: index, range: (index * 60 * 16_000)..<((index * 60 + 50) * 16_000), pauseBeforeMs: 10_000, pauseAfterMs: 10_000)
		}
		let blocks = FileBlockPlanner.blocks(utterances, targetSeconds: 240)
		XCTAssertEqual(blocks.map(\.count), [5, 5])
		XCTAssertEqual(blocks.flatMap { $0 }.map(\.id), Array(0..<10))
	}

	func testMarkdownWithTimestampsAndAIResult() {
		let markdown = TranscriptExporter.export(segments, format: .markdownTimestamps, speakerNames: [1: "Anna"], title: "Meeting")
		XCTAssertTrue(markdown.contains("### Speaker 1 · 0:00\n\n**[0:00]** Hallo zusammen.  \n**[0:02]** Heute geht es um das Projekt."))
		XCTAssertTrue(markdown.contains("### Anna · 0:05\n\n**[0:05]** Danke"))
		let unnamed = segments.map { var s = $0; s.speaker = nil; return s }
		XCTAssertTrue(TranscriptExporter.markdown(unnamed, timestamps: true).hasPrefix("**[0:00]** Hallo zusammen."))
		XCTAssertEqual(TranscriptExporter.Format.markdownTimestamps.fileExtension, "md")
		XCTAssertEqual(TranscriptExporter.aiResult(" Notizen \n", styleName: "Meeting notes", title: "Meeting", markdown: true),
		               "# Meeting\n\n_Meeting notes_\n\nNotizen")
		XCTAssertEqual(TranscriptExporter.aiResult(" Notizen \n", styleName: "Meeting notes", title: "Meeting", markdown: false), "Notizen")
	}

	func testSearchMatchesTextAndSpeakerNamesAndWraps() {
		XCTAssertEqual(TranscriptSearch.matches(segments, query: "projekt"), [1])
		XCTAssertEqual(TranscriptSearch.matches(segments, query: "QUARTAL"), [2])
		XCTAssertEqual(TranscriptSearch.matches(segments, query: "anna", speakerNames: [1: "Anna"]), [2])
		XCTAssertEqual(TranscriptSearch.matches(segments, query: "   "), [])
		XCTAssertEqual(TranscriptSearch.matches([TranscriptSegment(id: 4, start: 0, end: 1, text: "Größe")], query: "grosse"), [4])
		XCTAssertEqual(TranscriptSearch.matches([TranscriptSegment(id: 4, start: 0, end: 1, text: "Café")], query: "cafe"), [4])
		XCTAssertEqual(TranscriptSearch.step(from: nil, count: 3, forward: true), 0)
		XCTAssertEqual(TranscriptSearch.step(from: nil, count: 3, forward: false), 2)
		XCTAssertEqual(TranscriptSearch.step(from: 2, count: 3, forward: true), 0)
		XCTAssertEqual(TranscriptSearch.step(from: 0, count: 3, forward: false), 2)
		XCTAssertNil(TranscriptSearch.step(from: 0, count: 0, forward: true))
	}

	func testTimelineFindsPlayingSegment() {
		XCTAssertEqual(TranscriptTimeline.segment(at: 1.0, in: segments), 0)
		XCTAssertEqual(TranscriptTimeline.segment(at: 2.6, in: segments), nil)
		XCTAssertEqual(TranscriptTimeline.segment(at: 6.0, in: segments), 2)
		XCTAssertNil(TranscriptTimeline.segment(at: 30, in: segments))
	}

	func testStoreRoundTripAndEmptyRemovesFile() throws {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("ft-\(UUID().uuidString)/file-transcripts.json")
		defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
		let record = FileTranscriptRecord(
			id: UUID(), name: "a.m4a", path: "/tmp/a.m4a", bookmark: Data([1, 2]), duration: 9.9, mode: .literal,
			modelID: "parakeet-ultra-coreml", language: "de", profile: .technical, segments: segments,
			speakerNames: [1: "Anna"], ai: .init(styleName: "Notes", styleSymbol: "list.bullet", text: "x"), createdAt: Date(timeIntervalSince1970: 1)
		)
		try FileTranscriptStore.save([record], to: url)
		let loaded = FileTranscriptStore.load(from: url)
		XCTAssertEqual(loaded, [record])
		XCTAssertEqual(loaded.first?.speakerNameMap, [1: "Anna"])
		try FileTranscriptStore.save([], to: url)
		XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
		XCTAssertEqual(FileTranscriptStore.load(from: url), [])
	}
}
