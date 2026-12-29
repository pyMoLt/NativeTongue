import Foundation

public struct Transcript: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var timestamp: Date
    public var text: String
    public var audioPath: URL
    public var duration: TimeInterval
    public var sourceAppBundleID: String?
    public var sourceAppName: String?
    
    public init(
        id: UUID = UUID(),
        timestamp: Date,
        text: String,
        audioPath: URL,
        duration: TimeInterval,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
        self.audioPath = audioPath
        self.duration = duration
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
    }
}

extension Transcript {
    /// Audio path of an entry without a recording (streaming, "Text only", recording deleted).
    /// Earlier entries stored an empty path, which resolves to "/" in the app.
    public static let noRecording = URL(fileURLWithPath: "/", isDirectory: true)
}

public struct TranscriptionHistory: Codable, Equatable, Sendable {
    public var history: [Transcript] = []
    
    public init(history: [Transcript] = []) {
        self.history = history
    }

    /// Inserts the newest entry and trims to `limit` (nil or ≤ 0: no limit).
    /// Returns the removed entries; their audio must be deleted by the caller.
    @discardableResult
    public mutating func insertNewest(_ transcript: Transcript, limit: Int?) -> [Transcript] {
        history.insert(transcript, at: 0)
        guard let limit, limit > 0, history.count > limit else { return [] }
        let removed = Array(history[limit...])
        history.removeSubrange(limit...)
        return removed
    }

    /// Deletes entries newer than `range` (General → Storage → Delete history). `.recordingsOnly`
    /// keeps the text and drops the audio. Returns the affected entries as they were, so the
    /// caller can delete their audio files.
    @discardableResult
    public mutating func delete(_ range: HistoryDeletionRange, _ kind: HistoryDeletionKind, now: Date = Date()) -> [Transcript] {
        let cutoff = range.cutoff(before: now)
        let affected = history.filter { cutoff == nil || $0.timestamp >= cutoff! }
        let ids = Set(affected.map(\.id))
        switch kind {
        case .textAndRecordings:
            history.removeAll { ids.contains($0.id) }
        case .recordingsOnly:
            for index in history.indices where ids.contains(history[index].id) {
                history[index].audioPath = Transcript.noRecording
            }
        }
        return affected
    }

    /// How many entries "Delete history…" would touch: entries in the range, or for
    /// recordings only those that still point at a recording.
    public func deletionCount(_ range: HistoryDeletionRange, _ kind: HistoryDeletionKind, now: Date = Date()) -> Int {
        let cutoff = range.cutoff(before: now)
        let inRange = history.filter { cutoff == nil || $0.timestamp >= cutoff! }
        switch kind {
        case .textAndRecordings: return inRange.count
        case .recordingsOnly: return inRange.filter { $0.audioPath != Transcript.noRecording }.count
        }
    }

    /// Whether an entry still has its recording on disk.
    public static func hasRecording(_ transcript: Transcript) -> Bool {
        var isFolder: ObjCBool = false
        let path = transcript.audioPath.path
        return !path.isEmpty && FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
    }
}

/// How far back "Delete history…" goes.
public enum HistoryDeletionRange: String, CaseIterable, Equatable, Sendable {
    case lastHour, lastDay, last7Days, last30Days, all

    /// Entries at or after this date are deleted; nil = all.
    public func cutoff(before now: Date) -> Date? {
        switch self {
        case .lastHour: now.addingTimeInterval(-3_600)
        case .lastDay: now.addingTimeInterval(-86_400)
        case .last7Days: now.addingTimeInterval(-7 * 86_400)
        case .last30Days: now.addingTimeInterval(-30 * 86_400)
        case .all: nil
        }
    }
}

/// What "Delete history…" removes.
public enum HistoryDeletionKind: String, CaseIterable, Equatable, Sendable {
    /// The audio only; the text stays in the history.
    case recordingsOnly
    /// Whole entries: text and audio.
    case textAndRecordings
}
