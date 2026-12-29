import XCTest
@testable import HexCore

/// Choices that are shown as one control over several stored values, and values
/// that earlier settings files stored in two places.
final class SettingsChoicesTests: XCTestCase {
	func testHandsFreeChoiceMapsOntoTheThreeStoredSwitches() {
		var settings = HexSettings(hotkey: HotKey(key: .space, modifiers: [.option]))
		for mode in HandsFreeMode.allCases {
			settings.handsFreeMode = mode
			XCTAssertEqual(settings.handsFreeMode, mode)
		}
		settings.handsFreeMode = .tapToToggle
		XCTAssertTrue(settings.hotkeyTapToggle)
		settings.handsFreeMode = .off
		XCTAssertFalse(settings.hotkeyTapToggle)
		XCTAssertFalse(settings.doubleTapLockEnabled)
		XCTAssertFalse(settings.useDoubleTapOnly)
		settings.handsFreeMode = .doubleTapOnly
		XCTAssertTrue(settings.doubleTapLockEnabled)
		XCTAssertTrue(settings.useDoubleTapOnly)
	}

	func testDoubleTapOnlyNeedsAKeyBesidesModifiers() {
		var settings = HexSettings(hotkey: HotKey(key: nil, modifiers: [.option]))
		settings.useDoubleTapOnly = true
		XCTAssertEqual(settings.handsFreeMode, .doubleTapToLock)
	}

	func testDoubleTapSpeedWindows() {
		XCTAssertEqual(DoubleTapSpeed.normal.window, HexCoreConstants.doubleTapWindow)
		XCTAssertLessThan(DoubleTapSpeed.fast.window, DoubleTapSpeed.normal.window)
		XCTAssertGreaterThan(DoubleTapSpeed.slow.window, DoubleTapSpeed.normal.window)
		XCTAssertLessThan(DoubleTapSpeed.fast.tapToggleMaximum, DoubleTapSpeed.slow.tapToggleMaximum)
	}

	func testNewSettingsDefaultsAndRoundTrip() throws {
		let older = try JSONDecoder().decode(HexSettings.self, from: Data(#"{"selectedModel":"x"}"#.utf8))
		XCTAssertEqual(older.doubleTapSpeed, .normal)
		XCTAssertTrue(older.historyKeepsRecordings)
		XCTAssertEqual(older.subtitleLayout, SubtitleLayout())

		var settings = HexSettings()
		settings.doubleTapSpeed = .slow
		settings.historyKeepsRecordings = false
		settings.subtitleLayout = SubtitleLayout(charactersPerLine: 32, lines: 1)
		let decoded = try JSONDecoder().decode(HexSettings.self, from: JSONEncoder().encode(settings))
		XCTAssertEqual(decoded.doubleTapSpeed, .slow)
		XCTAssertFalse(decoded.historyKeepsRecordings)
		XCTAssertEqual(decoded.subtitleLayout, SubtitleLayout(charactersPerLine: 32, lines: 1))

		let wild = try JSONDecoder().decode(HexSettings.self, from: Data(#"{"subtitleLayout":{"charactersPerLine":500,"lines":9}}"#.utf8))
		XCTAssertEqual(wild.subtitleLayout, SubtitleLayout(charactersPerLine: 50, lines: 2))
	}

	func testSpacingAtTheCursorIsOneSetting() throws {
		let onlyContext = #"{"textProcessing":{"smartInlineContext":false},"postProcessing":{"context":{"continuation":true}}}"#
		let decoded = try JSONDecoder().decode(HexSettings.self, from: Data(onlyContext.utf8))
		XCTAssertTrue(decoded.textProcessing.smartInlineContext)
		XCTAssertTrue(decoded.postProcessing.context.continuation)

		let bothOff = #"{"textProcessing":{"smartInlineContext":false},"postProcessing":{"context":{"continuation":false}}}"#
		let off = try JSONDecoder().decode(HexSettings.self, from: Data(bothOff.utf8))
		XCTAssertFalse(off.textProcessing.smartInlineContext)
		XCTAssertFalse(off.postProcessing.context.continuation)
	}

	func testSubtitleLayoutWrapsToTheChosenLength() {
		let text = "Ein längerer Satz mit genug Wörtern, damit er sicher auf mehrere Zeilen umbrochen werden muss."
		let segments = [TranscriptSegment(id: 0, start: 0, end: 6, text: text)]
		let narrow = TranscriptExporter.subtitles(segments, vtt: false, layout: SubtitleLayout(charactersPerLine: 32, lines: 1))
		let textLines = narrow.split(separator: "\n").filter { !$0.contains("-->") && Int($0) == nil }
		XCTAssertTrue(textLines.allSatisfy { $0.count <= 32 }, "\(textLines)")
		XCTAssertGreaterThan(narrow.components(separatedBy: "-->").count - 1, 2, "one line per cue gives more cues")
	}

	func testLastRunAndItsPostProcessing() {
		var stats = UsageStats()
		let start = Date(timeIntervalSince1970: 1_000_000)
		stats.record(run: LastRunMetric(timestamp: start, kind: .asr, modelName: "m", audioSeconds: 42, elapsedSeconds: 0.6))
		stats.record(run: LastRunMetric(timestamp: start.addingTimeInterval(2), kind: .llm, modelName: "t", elapsedSeconds: 1.2, words: 118))
		XCTAssertEqual(stats.lastRun?.kind, .asr)
		XCTAssertEqual(stats.lastRun.flatMap(stats.postProcessing)?.words, 118)

		stats.record(run: LastRunMetric(timestamp: start.addingTimeInterval(60), kind: .streaming, modelName: "s", audioSeconds: 130, elapsedSeconds: 130, words: 312))
		XCTAssertEqual(stats.lastRun?.kind, .streaming)
		XCTAssertNil(stats.lastRun.flatMap(stats.postProcessing), "streaming has no post-processing")
	}

	func testUsageStatsKeepTheStreamingRun() throws {
		var stats = UsageStats()
		stats.record(run: LastRunMetric(timestamp: Date(timeIntervalSince1970: 5), kind: .streaming, modelName: "s", elapsedSeconds: 3, words: 7))
		let decoded = try JSONDecoder().decode(UsageStats.self, from: JSONEncoder().encode(stats))
		XCTAssertEqual(decoded.lastStreamingRun?.words, 7)
		let older = try JSONDecoder().decode(UsageStats.self, from: Data(#"{"days":[]}"#.utf8))
		XCTAssertNil(older.lastStreamingRun)
	}

	func testHistoryDeletionByRangeAndKind() {
		let now = Date(timeIntervalSince1970: 10_000_000)
		func entry(_ hoursAgo: Double) -> Transcript {
			Transcript(timestamp: now.addingTimeInterval(-hoursAgo * 3_600), text: "t\(hoursAgo)", audioPath: URL(fileURLWithPath: "/tmp/a\(hoursAgo).wav"), duration: 1)
		}
		var history = TranscriptionHistory(history: [entry(0.5), entry(5), entry(30), entry(24 * 10)])
		let recent = history.delete(.lastHour, .recordingsOnly, now: now)
		XCTAssertEqual(recent.count, 1)
		XCTAssertEqual(history.history.count, 4, "recordings only keeps the text")
		XCTAssertEqual(history.history[0].audioPath, Transcript.noRecording)
		XCTAssertFalse(TranscriptionHistory.hasRecording(history.history[0]))

		XCTAssertEqual(history.deletionCount(.lastHour, .recordingsOnly, now: now), 0, "its recording is already gone")
		XCTAssertEqual(history.deletionCount(.lastDay, .recordingsOnly, now: now), 1)
		XCTAssertEqual(history.deletionCount(.lastDay, .textAndRecordings, now: now), 2)
		XCTAssertEqual(history.deletionCount(.all, .textAndRecordings, now: now), 4)
		let lastDay = history.delete(.lastDay, .textAndRecordings, now: now)
		XCTAssertEqual(lastDay.count, 2)
		XCTAssertEqual(history.history.map(\.text), ["t30.0", "t240.0"])

		history.delete(.all, .textAndRecordings, now: now)
		XCTAssertTrue(history.history.isEmpty)
	}

	func testIconChoicesDefaultToStandardAndRoundTrip() throws {
		let older = try JSONDecoder().decode(AppearanceSettings.self, from: Data(#"{"accent":"ocean"}"#.utf8))
		XCTAssertEqual(older.appIcon, .standard)
		XCTAssertEqual(older.menuBarIcon, .standard)
		var appearance = AppearanceSettings()
		appearance.appIcon = .bubble
		appearance.menuBarIcon = .monogram
		let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: JSONEncoder().encode(appearance))
		XCTAssertEqual(decoded.appIcon, .bubble)
		XCTAssertEqual(decoded.menuBarIcon, .monogram)
		XCTAssertNil(AppIconChoice.standard.assetName, "standard keeps the bundle's icon")
		XCTAssertEqual(MenuBarIconChoice.standard.assetName(.idle), "MenuBarIdle", "the standard set keeps its asset names")
		XCTAssertEqual(MenuBarIconChoice.wave.assetName(.recording), "MenuBarWaveRecording")
	}

	/// History → Keep recordings: Text only saves the entry without copying the audio.
	func testTextOnlyHistoryKeepsNoRecording() async throws {
		let copies = CopyCounter()
		let client = TranscriptPersistenceClient(
			save: { text, audio, duration, _, _ in
				await copies.add()
				return Transcript(timestamp: Date(), text: text, audioPath: audio, duration: duration)
			},
			deleteAudio: { _ in }
		)
		let audio = URL(fileURLWithPath: "/tmp/recording.wav")
		let textOnly = try await client.save("Hallo", audio, 2, nil, nil, keepRecording: false)
		let afterTextOnly = await copies.value
		XCTAssertEqual(afterTextOnly, 0, "no audio is copied")
		XCTAssertEqual(textOnly.text, "Hallo")
		XCTAssertEqual(textOnly.duration, 2)
		XCTAssertEqual(textOnly.audioPath, Transcript.noRecording)
		XCTAssertFalse(TranscriptionHistory.hasRecording(textOnly))

		let withAudio = try await client.save("Hallo", audio, 2, nil, nil, keepRecording: true)
		let afterWithAudio = await copies.value
		XCTAssertEqual(afterWithAudio, 1)
		XCTAssertEqual(withAudio.audioPath, audio)
	}

	/// Batching: home in the server profile, mirrored under Performance → Text model while a
	/// server is the source. Both places write the active profile, and only that one.
	func testBatchingMirrorWritesTheActiveServerProfile() {
		var post = PostProcessingSettings()
		let second = EndpointProfile(id: "second", name: "Second")
		post.endpoint.profiles.append(second)
		post.endpoint.activeProfileID = second.id
		post.endpoint.active.batching = true
		XCTAssertEqual(post.endpoint.profiles.first { $0.id == "second" }?.batching, true)
		XCTAssertEqual(post.endpoint.profiles.first { $0.id == LocalEndpointSettings.firstProfileID }?.batching, false)

		XCTAssertFalse(post.showsServerBatching, "off while post-processing is off")
		post.enabled = true
		post.source = .app
		XCTAssertFalse(post.showsServerBatching, "hidden for app models")
		post.source = .server
		XCTAssertTrue(post.showsServerBatching)
	}
}

private actor CopyCounter {
	private(set) var value = 0
	func add() { value += 1 }
}
