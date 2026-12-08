import Foundation

/// Counters for one day. Never holds transcript content, only numbers.
public struct DailyUsageBucket: Codable, Equatable, Sendable {
	/// `yyyy-MM-dd` in the user's calendar.
	public var dateKey: String
	public var dictationCount = 0
	public var wordCount = 0
	public var audioSeconds: Double = 0
	public var normalCount = 0
	public var literalCount = 0
	public var streamingCount = 0
	public var aiPolishCount = 0

	public init(dateKey: String) {
		self.dateKey = dateKey
	}

	private enum CodingKeys: String, CodingKey {
		case dateKey, dictationCount, wordCount, audioSeconds, normalCount, literalCount, streamingCount, aiPolishCount
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		dateKey = try c.decode(String.self, forKey: .dateKey)
		dictationCount = (try? c.decodeIfPresent(Int.self, forKey: .dictationCount)) ?? 0
		wordCount = (try? c.decodeIfPresent(Int.self, forKey: .wordCount)) ?? 0
		audioSeconds = (try? c.decodeIfPresent(Double.self, forKey: .audioSeconds)) ?? 0
		normalCount = (try? c.decodeIfPresent(Int.self, forKey: .normalCount)) ?? 0
		literalCount = (try? c.decodeIfPresent(Int.self, forKey: .literalCount)) ?? 0
		streamingCount = (try? c.decodeIfPresent(Int.self, forKey: .streamingCount)) ?? 0
		aiPolishCount = (try? c.decodeIfPresent(Int.self, forKey: .aiPolishCount)) ?? 0
	}
}

/// Timing of the most recent speech or language model run.
public struct LastRunMetric: Codable, Equatable, Sendable {
	public enum Kind: String, Codable, Sendable {
		case asr
		case llm
	}

	public var timestamp: Date
	public var kind: Kind
	public var modelName: String
	public var audioSeconds: Double?
	public var elapsedSeconds: Double
	public var realtimeFactor: Double?
	public var tokensPerSecond: Double?

	public init(
		timestamp: Date,
		kind: Kind,
		modelName: String,
		audioSeconds: Double? = nil,
		elapsedSeconds: Double,
		tokensPerSecond: Double? = nil
	) {
		self.timestamp = timestamp
		self.kind = kind
		self.modelName = modelName
		self.audioSeconds = audioSeconds
		self.elapsedSeconds = elapsedSeconds
		self.tokensPerSecond = tokensPerSecond
		if let audioSeconds, elapsedSeconds > 0 {
			realtimeFactor = audioSeconds / elapsedSeconds
		} else {
			realtimeFactor = nil
		}
	}
}

/// Local, content-free usage statistics (Overview → Activity): rolling 90 days plus all-time totals.
public struct UsageStats: Codable, Equatable, Sendable {
	public static let retentionDays = 90

	/// Oldest first.
	public var days: [DailyUsageBucket] = []
	/// Totals since the statistics were last reset (`dateKey` = "all").
	public var allTime = DailyUsageBucket(dateKey: "all")
	public var lastASRRun: LastRunMetric?
	public var lastLLMRun: LastRunMetric?

	public init() {}

	public static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
		let parts = calendar.dateComponents([.year, .month, .day], from: date)
		return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
	}

	/// Counts one finished dictation. `words` comes from the final text; the text itself is not stored.
	public mutating func recordDictation(
		mode: DictationMode,
		words: Int,
		audioSeconds: Double,
		date: Date = Date(),
		calendar: Calendar = .current
	) {
		update(date: date, calendar: calendar) { bucket in
			bucket.dictationCount += 1
			bucket.wordCount += max(words, 0)
			bucket.audioSeconds += max(audioSeconds, 0)
			switch mode {
			case .normal: bucket.normalCount += 1
			case .literal: bucket.literalCount += 1
			case .streaming: bucket.streamingCount += 1
			}
		}
	}

	public mutating func recordPolish(date: Date = Date(), calendar: Calendar = .current) {
		update(date: date, calendar: calendar) { $0.aiPolishCount += 1 }
	}

	public mutating func record(run: LastRunMetric) {
		switch run.kind {
		case .asr: lastASRRun = run
		case .llm: lastLLMRun = run
		}
	}

	public func bucket(for date: Date = Date(), calendar: Calendar = .current) -> DailyUsageBucket {
		let key = Self.dateKey(for: date, calendar: calendar)
		return days.last(where: { $0.dateKey == key }) ?? DailyUsageBucket(dateKey: key)
	}

	/// The last `count` days including today, oldest first; days without use are empty buckets.
	public func recentDays(_ count: Int, endingAt date: Date = Date(), calendar: Calendar = .current) -> [DailyUsageBucket] {
		(0..<max(count, 0)).reversed().map { offset in
			let day = calendar.date(byAdding: .day, value: -offset, to: date) ?? date
			return bucket(for: day, calendar: calendar)
		}
	}

	public static func wordCount(of text: String) -> Int {
		text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
	}

	private mutating func update(date: Date, calendar: Calendar, _ change: (inout DailyUsageBucket) -> Void) {
		let key = Self.dateKey(for: date, calendar: calendar)
		if let index = days.lastIndex(where: { $0.dateKey == key }) {
			change(&days[index])
		} else {
			var bucket = DailyUsageBucket(dateKey: key)
			change(&bucket)
			days.append(bucket)
			days.sort { $0.dateKey < $1.dateKey }
		}
		change(&allTime)
		prune(now: date, calendar: calendar)
	}

	private mutating func prune(now: Date, calendar: Calendar) {
		guard let cutoff = calendar.date(byAdding: .day, value: -(Self.retentionDays - 1), to: now) else { return }
		let cutoffKey = Self.dateKey(for: cutoff, calendar: calendar)
		days.removeAll { $0.dateKey < cutoffKey }
	}

	private enum CodingKeys: String, CodingKey {
		case days, allTime, lastASRRun, lastLLMRun
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		days = (try? c.decodeIfPresent([DailyUsageBucket].self, forKey: .days)) ?? []
		allTime = (try? c.decodeIfPresent(DailyUsageBucket.self, forKey: .allTime)) ?? DailyUsageBucket(dateKey: "all")
		lastASRRun = try? c.decodeIfPresent(LastRunMetric.self, forKey: .lastASRRun)
		lastLLMRun = try? c.decodeIfPresent(LastRunMetric.self, forKey: .lastLLMRun)
	}
}
