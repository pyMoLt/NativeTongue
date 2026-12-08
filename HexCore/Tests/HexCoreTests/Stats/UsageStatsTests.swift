import XCTest
@testable import HexCore

final class UsageStatsTests: XCTestCase {
	private var calendar: Calendar = {
		var c = Calendar(identifier: .gregorian)
		c.timeZone = TimeZone(identifier: "Europe/Berlin")!
		return c
	}()

	private func day(_ d: Int, month: Int = 12) -> Date {
		calendar.date(from: DateComponents(year: 2026, month: month, day: d, hour: 12))!
	}

	func testRecordsDictationsPerDayAndAllTime() {
		var stats = UsageStats()
		stats.recordDictation(mode: .normal, words: 12, audioSeconds: 5, date: day(6), calendar: calendar)
		stats.recordDictation(mode: .literal, words: 3, audioSeconds: 2, date: day(7), calendar: calendar)
		stats.recordDictation(mode: .streaming, words: 7, audioSeconds: 4, date: day(7), calendar: calendar)
		stats.recordPolish(date: day(7), calendar: calendar)

		let today = stats.bucket(for: day(7), calendar: calendar)
		XCTAssertEqual(today.dictationCount, 2)
		XCTAssertEqual(today.wordCount, 10)
		XCTAssertEqual(today.literalCount, 1)
		XCTAssertEqual(today.streamingCount, 1)
		XCTAssertEqual(today.aiPolishCount, 1)
		XCTAssertEqual(stats.allTime.dictationCount, 3)
		XCTAssertEqual(stats.allTime.wordCount, 22)
		XCTAssertEqual(stats.allTime.audioSeconds, 11)
	}

	func testRecentDaysFillsGapsOldestFirst() {
		var stats = UsageStats()
		stats.recordDictation(mode: .normal, words: 1, audioSeconds: 1, date: day(3), calendar: calendar)
		stats.recordDictation(mode: .normal, words: 1, audioSeconds: 1, date: day(7), calendar: calendar)
		let week = stats.recentDays(7, endingAt: day(7), calendar: calendar)
		XCTAssertEqual(week.map(\.dateKey).first, "2026-12-01")
		XCTAssertEqual(week.map(\.dateKey).last, "2026-12-07")
		XCTAssertEqual(week.map(\.dictationCount), [0, 0, 1, 0, 0, 0, 1])
	}

	func testPrunesBucketsOlderThanRetention() {
		var stats = UsageStats()
		stats.recordDictation(mode: .normal, words: 1, audioSeconds: 1, date: day(1, month: 6), calendar: calendar)
		stats.recordDictation(mode: .normal, words: 1, audioSeconds: 1, date: day(7), calendar: calendar)
		XCTAssertEqual(stats.days.map(\.dateKey), ["2026-12-07"])
		XCTAssertEqual(stats.allTime.dictationCount, 2)
	}

	func testLastRunMetricsAndTolerantDecoding() throws {
		var stats = UsageStats()
		stats.record(run: LastRunMetric(timestamp: day(7), kind: .asr, modelName: "m", audioSeconds: 20, elapsedSeconds: 0.5))
		XCTAssertEqual(stats.lastASRRun?.realtimeFactor, 40)
		let data = try JSONEncoder().encode(stats)
		XCTAssertEqual(try JSONDecoder().decode(UsageStats.self, from: data), stats)
		let empty = try JSONDecoder().decode(UsageStats.self, from: Data("{}".utf8))
		XCTAssertEqual(empty, UsageStats())
	}

	func testWordCount() {
		XCTAssertEqual(UsageStats.wordCount(of: "Hallo  Welt,\nzweite Zeile"), 4)
		XCTAssertEqual(UsageStats.wordCount(of: ""), 0)
	}
}
