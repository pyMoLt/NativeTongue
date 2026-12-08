import Foundation

/// How a new dictation acts when the Tape playhead sits in the middle of the
/// recording with no range selected. When a range is selected on the waveform
/// or in the text, recording always performs a clean splice-replace of that range.
public enum TapeRecordMode: String, Codable, CaseIterable, Equatable, Sendable {
	/// Insert new speech at the playhead and shift following audio/text right.
	case insert
	/// Classic tape overwrite of the same duration `[t ..< t + L]`.
	case overwrite
	/// Truncate everything after the playhead and continue dictating from there.
	case fromHere

	public var displayName: String {
		switch self {
		case .insert: "Insert"
		case .overwrite: "Overwrite"
		case .fromHere: "From here"
		}
	}

	public var helpText: String {
		switch self {
		case .insert: "Insert at playhead without cutting following text"
		case .overwrite: "Overwrite audio starting at playhead"
		case .fromHere: "Replace everything from playhead to the end"
		}
	}
}

/// Which text view is shown below the Tape waveform.
public enum TapeTextViewMode: String, Codable, CaseIterable, Equatable, Sendable {
	/// Synchronized ~30 s window around the playhead with click-to-seek and range selection.
	case aroundPlayhead
	/// Full editable transcript across the entire tape.
	case fullText

	public var displayName: String {
		switch self {
		case .aroundPlayhead: "Around playhead"
		case .fullText: "Full text"
		}
	}
}

/// One time-aligned token in a Tape session.
public struct TapeWord: Equatable, Sendable, Identifiable {
	public let id: UUID
	/// Displayed token text (may include trailing punctuation or newline markers).
	public var text: String
	public var startSec: Double
	public var endSec: Double
	public var isUncertain: Bool

	public init(
		id: UUID = UUID(),
		text: String,
		startSec: Double,
		endSec: Double,
		isUncertain: Bool = false
	) {
		self.id = id
		self.text = text
		self.startSec = max(0, startSec)
		self.endSec = max(self.startSec, endSec)
		self.isUncertain = isUncertain
	}

	public var midpointSec: Double { (startSec + endSec) * 0.5 }
}

/// Min/max amplitude bin for waveform rendering.
public struct TapeWaveformPeak: Equatable, Sendable {
	public var min: Float
	public var max: Float

	public init(min: Float, max: Float) {
		self.min = min
		self.max = max
	}

	public var amplitude: Float { Swift.max(abs(min), abs(max)) }
}

/// Result of a tape audio edit, describing which region changed and where the playhead lands.
public struct TapeEditResult: Equatable, Sendable {
	public var editedRangeSec: Range<Double>
	public var newPlayheadSec: Double

	public init(editedRangeSec: Range<Double>, newPlayheadSec: Double) {
		self.editedRangeSec = editedRangeSec
		self.newPlayheadSec = newPlayheadSec
	}
}

/// Synchronized ~30 s slice of words around the current playhead.
public struct TapeWindowSlice: Equatable, Sendable {
	public var words: [TapeWord]
	public var activeWordID: UUID?
	public var windowSec: Range<Double>
	public var hasEarlier: Bool
	public var hasLater: Bool

	public init(
		words: [TapeWord],
		activeWordID: UUID?,
		windowSec: Range<Double>,
		hasEarlier: Bool,
		hasLater: Bool
	) {
		self.words = words
		self.activeWordID = activeWordID
		self.windowSec = windowSec
		self.hasEarlier = hasEarlier
		self.hasLater = hasLater
	}
}

/// Pure audio + word timeline for the Tape dictation box style.
/// Stores 16 kHz mono Float32 samples in memory only; call `clear()` as soon as
/// the dictation finishes or is discarded so zero audio persists.
public struct TapeTimeline: Equatable, Sendable {
	public static let sampleRate: Int = 16_000
	/// 15 ms cosine crossfade at splice boundaries to prevent clicks.
	public static let crossfadeSamples: Int = 240
	/// 40 waveform bins per second (25 ms per bin = 400 samples @ 16 kHz).
	public static let peaksPerSecond: Int = 40
	public static let maxUndoDepth: Int = 20

	public struct Snapshot: Equatable, Sendable {
		public var samples: [Float]
		public var words: [TapeWord]
		public var playheadSec: Double
		public var selectionSec: Range<Double>?
	}

	public private(set) var samples: [Float] = []
	public private(set) var peaks: [TapeWaveformPeak] = []
	public private(set) var words: [TapeWord] = []
	private var undoStack: [Snapshot] = []
	private var redoStack: [Snapshot] = []

	public init(samples: [Float] = [], words: [TapeWord] = []) {
		self.samples = samples
		self.words = words.sorted { $0.startSec < $1.startSec }
		self.peaks = Self.computePeaks(for: samples)
	}

	public var isEmpty: Bool { samples.isEmpty }
	public var durationSec: Double { Double(samples.count) / Double(Self.sampleRate) }
	public var canUndo: Bool { !undoStack.isEmpty }
	public var canRedo: Bool { !redoStack.isEmpty }

	/// Renders the full tape transcript from all time-aligned words.
	public var fullText: String {
		Self.renderText(from: words)
	}

	// MARK: - Editing operations

	/// Dispatches a new recorded clip according to selection, playhead position, and mode.
	@discardableResult
	public mutating func record(
		_ newSamples: [Float],
		playheadSec: Double,
		selectionSec: Range<Double>?,
		mode: TapeRecordMode
	) -> TapeEditResult {
		if let sel = normalizedSelection(selectionSec) {
			return replaceRange(sel, with: newSamples, priorPlayhead: playheadSec, priorSelection: sel)
		}
		if samples.isEmpty || playheadSec >= max(0, durationSec - 0.15) {
			return append(newSamples, priorPlayhead: playheadSec, priorSelection: nil)
		}
		switch mode {
		case .insert:
			return insert(newSamples, at: playheadSec, priorPlayhead: playheadSec, priorSelection: nil)
		case .overwrite:
			return overwrite(newSamples, at: playheadSec, priorPlayhead: playheadSec, priorSelection: nil)
		case .fromHere:
			return replaceFrom(playheadSec, with: newSamples, priorPlayhead: playheadSec, priorSelection: nil)
		}
	}

	@discardableResult
	public mutating func append(
		_ newSamples: [Float],
		priorPlayhead: Double? = nil,
		priorSelection: Range<Double>? = nil
	) -> TapeEditResult {
		let startSec = durationSec
		guard !newSamples.isEmpty else {
			return TapeEditResult(editedRangeSec: startSec..<startSec, newPlayheadSec: startSec)
		}
		pushUndo(playheadSec: priorPlayhead ?? startSec, selectionSec: priorSelection)
		if samples.isEmpty {
			samples = newSamples
		} else {
			samples = Self.crossfadeJoin(samples, newSamples)
		}
		peaks = Self.computePeaks(for: samples)
		let endSec = durationSec
		return TapeEditResult(editedRangeSec: startSec..<endSec, newPlayheadSec: endSec)
	}

	@discardableResult
	public mutating func insert(
		_ newSamples: [Float],
		at sec: Double,
		priorPlayhead: Double? = nil,
		priorSelection: Range<Double>? = nil
	) -> TapeEditResult {
		let clampedSec = clampSec(sec)
		guard !newSamples.isEmpty else {
			return TapeEditResult(editedRangeSec: clampedSec..<clampedSec, newPlayheadSec: clampedSec)
		}
		pushUndo(playheadSec: priorPlayhead ?? clampedSec, selectionSec: priorSelection)
		let splitIdx = sampleIndex(for: clampedSec)
		let head = Array(samples[..<splitIdx])
		let tail = Array(samples[splitIdx...])
		let joinedHead = head.isEmpty ? newSamples : Self.crossfadeJoin(head, newSamples)
		let editedStartSec = Double(head.count) / Double(Self.sampleRate)
		let editedEndSec = Double(joinedHead.count) / Double(Self.sampleRate)
		let previousDuration = durationSec
		samples = tail.isEmpty ? joinedHead : Self.crossfadeJoin(joinedHead, tail)
		let deltaSec = durationSec - previousDuration
		shiftWords(startingAt: clampedSec, by: deltaSec)
		peaks = Self.computePeaks(for: samples)
		return TapeEditResult(editedRangeSec: editedStartSec..<editedEndSec, newPlayheadSec: editedEndSec)
	}

	@discardableResult
	public mutating func overwrite(
		_ newSamples: [Float],
		at sec: Double,
		priorPlayhead: Double? = nil,
		priorSelection: Range<Double>? = nil
	) -> TapeEditResult {
		let clampedSec = clampSec(sec)
		guard !newSamples.isEmpty else {
			return TapeEditResult(editedRangeSec: clampedSec..<clampedSec, newPlayheadSec: clampedSec)
		}
		let newLenSec = Double(newSamples.count) / Double(Self.sampleRate)
		let replaceEnd = min(durationSec, clampedSec + newLenSec)
		return replaceRange(
			clampedSec..<replaceEnd,
			with: newSamples,
			priorPlayhead: priorPlayhead ?? clampedSec,
			priorSelection: priorSelection
		)
	}

	@discardableResult
	public mutating func replaceRange(
		_ range: Range<Double>,
		with newSamples: [Float],
		priorPlayhead: Double? = nil,
		priorSelection: Range<Double>? = nil
	) -> TapeEditResult {
		let startSec = clampSec(range.lowerBound)
		let endSec = max(startSec, clampSec(range.upperBound))
		pushUndo(playheadSec: priorPlayhead ?? startSec, selectionSec: priorSelection ?? (startSec..<endSec))

		let startIdx = sampleIndex(for: startSec)
		let endIdx = sampleIndex(for: endSec)
		let head = Array(samples[..<startIdx])
		let tail = Array(samples[endIdx...])

		let oldSpanSec = endSec - startSec
		let previousDuration = durationSec

		let editedStartSec = Double(head.count) / Double(Self.sampleRate)
		let middleJoined: [Float]
		if newSamples.isEmpty {
			middleJoined = head
		} else if head.isEmpty {
			middleJoined = newSamples
		} else {
			middleJoined = Self.crossfadeJoin(head, newSamples)
		}
		let editedEndSec = Double(middleJoined.count) / Double(Self.sampleRate)

		if tail.isEmpty {
			samples = middleJoined
		} else if middleJoined.isEmpty {
			samples = tail
		} else {
			samples = Self.crossfadeJoin(middleJoined, tail)
		}

		// Drop words inside the replaced span and shift trailing words by exact duration delta.
		let deltaSec = (durationSec - previousDuration)
		words.removeAll { $0.midpointSec >= startSec && $0.midpointSec <= endSec }
		for idx in words.indices where words[idx].startSec >= endSec - 0.001 {
			words[idx].startSec = max(0, words[idx].startSec + deltaSec)
			words[idx].endSec = max(words[idx].startSec, words[idx].endSec + deltaSec)
		}
		_ = oldSpanSec
		peaks = Self.computePeaks(for: samples)
		return TapeEditResult(
			editedRangeSec: min(editedStartSec, durationSec)..<min(editedEndSec, durationSec),
			newPlayheadSec: min(editedEndSec, durationSec)
		)
	}

	@discardableResult
	public mutating func replaceFrom(
		_ sec: Double,
		with newSamples: [Float],
		priorPlayhead: Double? = nil,
		priorSelection: Range<Double>? = nil
	) -> TapeEditResult {
		let startSec = clampSec(sec)
		return replaceRange(
			startSec..<durationSec,
			with: newSamples,
			priorPlayhead: priorPlayhead ?? startSec,
			priorSelection: priorSelection
		)
	}

	@discardableResult
	public mutating func deleteRange(
		_ range: Range<Double>,
		priorPlayhead: Double? = nil
	) -> TapeEditResult {
		let startSec = clampSec(range.lowerBound)
		let endSec = max(startSec, clampSec(range.upperBound))
		guard endSec > startSec else {
			return TapeEditResult(editedRangeSec: startSec..<startSec, newPlayheadSec: startSec)
		}
		return replaceRange(
			startSec..<endSec,
			with: [],
			priorPlayhead: priorPlayhead ?? startSec,
			priorSelection: startSec..<endSec
		)
	}

	// MARK: - Undo / Redo

	@discardableResult
	public mutating func undo(
		currentPlayheadSec: Double = 0,
		currentSelectionSec: Range<Double>? = nil
	) -> (playheadSec: Double, selectionSec: Range<Double>?)? {
		guard let previous = undoStack.popLast() else { return nil }
		redoStack.append(Snapshot(
			samples: samples,
			words: words,
			playheadSec: currentPlayheadSec,
			selectionSec: currentSelectionSec
		))
		if redoStack.count > Self.maxUndoDepth { redoStack.removeFirst() }
		samples = previous.samples
		words = previous.words
		peaks = Self.computePeaks(for: samples)
		return (previous.playheadSec, previous.selectionSec)
	}

	@discardableResult
	public mutating func redo(
		currentPlayheadSec: Double = 0,
		currentSelectionSec: Range<Double>? = nil
	) -> (playheadSec: Double, selectionSec: Range<Double>?)? {
		guard let next = redoStack.popLast() else { return nil }
		undoStack.append(Snapshot(
			samples: samples,
			words: words,
			playheadSec: currentPlayheadSec,
			selectionSec: currentSelectionSec
		))
		if undoStack.count > Self.maxUndoDepth { undoStack.removeFirst() }
		samples = next.samples
		words = next.words
		peaks = Self.computePeaks(for: samples)
		return (next.playheadSec, next.selectionSec)
	}

	/// Releases all in-memory audio samples, peaks, words, and undo snapshots.
	public mutating func clear() {
		samples.removeAll(keepingCapacity: false)
		peaks.removeAll(keepingCapacity: false)
		words.removeAll(keepingCapacity: false)
		undoStack.removeAll(keepingCapacity: false)
		redoStack.removeAll(keepingCapacity: false)
	}

	// MARK: - Local Re-transcription Window & Word Splicing

	/// Expands `editedRange` by `paddingSec` on each side and snaps boundaries to
	/// quiet pauses or word gaps so local re-transcription preserves acoustic context
	/// without cutting words in half.
	public func retranscribeWindow(
		around editedRange: Range<Double>,
		paddingSec: Double = 1.5
	) -> (windowSec: Range<Double>, samples: [Float]) {
		guard !samples.isEmpty else { return (0..<0, []) }
		let rawStart = max(0, editedRange.lowerBound - paddingSec)
		let rawEnd = min(durationSec, editedRange.upperBound + paddingSec)

		let snappedStart = snapToQuietBoundary(near: rawStart, searchBackwards: true, maxShiftSec: 0.8)
		let snappedEnd = snapToQuietBoundary(near: rawEnd, searchBackwards: false, maxShiftSec: 0.8)

		let finalStart = max(0, min(snappedStart, rawStart))
		let finalEnd = min(durationSec, max(snappedEnd, rawEnd))
		let startIdx = sampleIndex(for: finalStart)
		let endIdx = sampleIndex(for: finalEnd)
		guard startIdx < endIdx else { return (finalStart..<finalStart, []) }
		return (finalStart..<finalEnd, Array(samples[startIdx..<endIdx]))
	}

	/// Replaces words inside `windowSec` with newly decoded words (whose timestamps
	/// are relative to `windowSec.lowerBound`).
	public mutating func spliceWords(_ relativeWords: [TapeWord], into windowSec: Range<Double>) {
		let lower = max(0, windowSec.lowerBound)
		let upper = min(durationSec, max(lower, windowSec.upperBound))
		words.removeAll { word in
			let mid = word.midpointSec
			return mid >= lower && mid <= upper
		}
		let shifted = relativeWords.map { word in
			TapeWord(
				id: word.id,
				text: word.text,
				startSec: min(upper, max(lower, word.startSec + lower)),
				endSec: min(upper, max(lower, word.endSec + lower)),
				isUncertain: word.isUncertain
			)
		}
		words.append(contentsOf: shifted)
		words.sort { lhs, rhs in
			if lhs.startSec != rhs.startSec { return lhs.startSec < rhs.startSec }
			return lhs.endSec < rhs.endSec
		}
	}

	/// Replaces all words on the tape (e.g. after full-tape re-transcription).
	public mutating func replaceAllWords(_ newWords: [TapeWord]) {
		words = newWords.sorted { $0.startSec < $1.startSec }
	}

	// MARK: - Synchronized Window & Bidirectional Mapping

	/// Returns words in a ~`windowSeconds` slice centered on `playheadSec`
	/// (default ±15 s) plus the word active at the playhead.
	public func window(around playheadSec: Double, windowSeconds: Double = 30) -> TapeWindowSlice {
		let clamped = clampSec(playheadSec)
		let half = max(2, windowSeconds * 0.5)
		let start: Double
		let end: Double
		if durationSec <= windowSeconds {
			start = 0
			end = durationSec
		} else if clamped - half < 0 {
			start = 0
			end = min(durationSec, windowSeconds)
		} else if clamped + half > durationSec {
			end = durationSec
			start = max(0, durationSec - windowSeconds)
		} else {
			start = clamped - half
			end = clamped + half
		}

		let sliceWords = words.filter { $0.endSec >= start && $0.startSec <= end }
		let active = activeWord(at: clamped, in: sliceWords)?.id
		let hasEarlier = (words.first?.startSec ?? start) < start - 0.05
		let hasLater = (words.last?.endSec ?? end) > end + 0.05
		return TapeWindowSlice(
			words: sliceWords,
			activeWordID: active,
			windowSec: start..<end,
			hasEarlier: hasEarlier,
			hasLater: hasLater
		)
	}

	/// Maps selected word IDs to their corresponding audio range (with optional edge padding).
	public func timeRange(forWordIDs ids: Set<UUID>, paddingSec: Double = 0.06) -> Range<Double>? {
		let selected = words.filter { ids.contains($0.id) }
		guard let first = selected.min(by: { $0.startSec < $1.startSec }),
		      let last = selected.max(by: { $0.endSec < $1.endSec })
		else { return nil }
		let start = max(0, first.startSec - paddingSec)
		let end = min(durationSec, max(start, last.endSec + paddingSec))
		guard end > start else { return nil }
		return start..<end
	}

	/// Maps an audio time selection to all words overlapping that range.
	public func wordIDs(in range: Range<Double>) -> Set<UUID> {
		Set(words.filter { $0.midpointSec >= range.lowerBound && $0.midpointSec <= range.upperBound }.map(\.id))
	}

	/// Finds the utterance boundaries (delimited by word pauses ≥ `minPauseSec`) containing `sec`.
	/// Used for double-click utterance selection on the waveform.
	public func utteranceRange(at sec: Double, minPauseSec: Double = 0.45) -> Range<Double>? {
		guard !words.isEmpty else { return nil }
		let targetIdx: Int
		if let exact = words.firstIndex(where: { $0.startSec <= sec && sec <= $0.endSec }) {
			targetIdx = exact
		} else if let nearest = words.enumerated().min(by: { abs($0.element.midpointSec - sec) < abs($1.element.midpointSec - sec) })?.offset {
			targetIdx = nearest
		} else {
			return nil
		}
		var left = targetIdx
		while left > 0 {
			let gap = words[left].startSec - words[left - 1].endSec
			if gap >= minPauseSec || endsSentence(words[left - 1].text) { break }
			left -= 1
		}
		var right = targetIdx
		while right + 1 < words.count {
			let gap = words[right + 1].startSec - words[right].endSec
			if gap >= minPauseSec || endsSentence(words[right].text) { break }
			right += 1
		}
		let start = max(0, words[left].startSec - 0.06)
		let end = min(durationSec, max(start, words[right].endSec + 0.06))
		return end > start ? start..<end : nil
	}

	/// Returns the word IDs belonging to the sentence containing `wordID`.
	public func sentenceWordIDs(containing wordID: UUID) -> Set<UUID> {
		guard let idx = words.firstIndex(where: { $0.id == wordID }) else { return [] }
		var left = idx
		while left > 0 && !endsSentence(words[left - 1].text) {
			left -= 1
		}
		var right = idx
		while right + 1 < words.count && !endsSentence(words[right].text) {
			right += 1
		}
		return Set(words[left...right].map(\.id))
	}

	// MARK: - Word Timing Synthesis & Text Rendering

	/// Builds time-aligned `TapeWord`s from rendered text + optional ASR word timings.
	/// Works identically whether the engine emits exact word timestamps (WhisperKit, Parakeet)
	/// or none (Cohere 2 MLX, Qwen3 ASR) via character-weighted interpolation.
	public static func synthesizeWords(
		from text: String,
		in range: Range<Double>,
		timings: [TranscriptWordTiming] = [],
		uncertainWords: Set<String> = []
	) -> [TapeWord] {
		let tokens = splitDisplayTokens(text)
		guard !tokens.isEmpty else { return [] }
		let lowerUncertain = Set(uncertainWords.map { $0.lowercased() })
		let spanStart = max(0, range.lowerBound)
		let spanEnd = max(spanStart, range.upperBound)
		let totalDuration = max(0.05, spanEnd - spanStart)

		// Align against engine timings when counts are reasonably compatible.
		let cleanedTimings = timings.filter { !$0.word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
		if !cleanedTimings.isEmpty {
			let normalizedTokens = tokens.map { normalizedMatchKey($0) }
			var result: [TapeWord] = []
			result.reserveCapacity(tokens.count)
			var timingCursor = 0
			for (idx, token) in tokens.enumerated() {
				let key = normalizedTokens[idx]
				var matched: TranscriptWordTiming?
				if !key.isEmpty {
					let searchLimit = min(cleanedTimings.count, timingCursor + 6)
					for candidateIdx in timingCursor..<searchLimit {
						let tKey = normalizedMatchKey(cleanedTimings[candidateIdx].word)
						if !tKey.isEmpty && (tKey == key || tKey.hasPrefix(key) || key.hasPrefix(tKey)) {
							matched = cleanedTimings[candidateIdx]
							timingCursor = candidateIdx + 1
							break
						}
					}
				}
				let start: Double
				let end: Double
				if let matched {
					start = spanStart + max(0, matched.startTime)
					end = spanStart + max(matched.startTime, matched.endTime)
				} else {
					let fracStart = Double(idx) / Double(tokens.count)
					let fracEnd = Double(idx + 1) / Double(tokens.count)
					let fallbackStart = result.last?.endSec ?? (spanStart + fracStart * totalDuration)
					let fallbackEnd = min(spanEnd, max(fallbackStart + 0.05, spanStart + fracEnd * totalDuration))
					start = min(spanEnd, fallbackStart)
					end = max(start, fallbackEnd)
				}
				result.append(TapeWord(
					text: token,
					startSec: min(spanEnd, start),
					endSec: min(spanEnd, max(start, end)),
					isUncertain: !key.isEmpty && lowerUncertain.contains(key)
				))
			}
			return result
		}

		// Character-weighted distribution across `range` (with slight pause weight after punctuation).
		let weights: [Double] = tokens.map { token in
			let base = Double(max(2, token.count))
			if token.hasSuffix("\n") { return base + 4.0 }
			if let last = token.last, ".!?".contains(last) { return base + 2.5 }
			if let last = token.last, ",;:".contains(last) { return base + 1.2 }
			return base
		}
		let totalWeight = max(1.0, weights.reduce(0, +))
		var cursor = spanStart
		var result: [TapeWord] = []
		result.reserveCapacity(tokens.count)
		for (token, weight) in zip(tokens, weights) {
			let dur = totalDuration * (weight / totalWeight)
			let next = min(spanEnd, cursor + dur)
			let key = normalizedMatchKey(token)
			result.append(TapeWord(
				text: token,
				startSec: cursor,
				endSec: max(cursor, next),
				isUncertain: !key.isEmpty && lowerUncertain.contains(key)
			))
			cursor = next
		}
		return result
	}

	/// Joins `TapeWord`s back into clean running text, preserving paragraph breaks.
	public static func renderText(from words: [TapeWord]) -> String {
		guard !words.isEmpty else { return "" }
		var out = ""
		for word in words {
			let token = word.text
			guard !token.isEmpty else { continue }
			if out.isEmpty {
				out = token
				continue
			}
			let needsSpace = !out.hasSuffix("\n") && !out.hasSuffix(" ") && !startsWithClosingPunctuation(token)
			if needsSpace { out += " " }
			out += token
		}
		return out
	}

	// MARK: - Private helpers

	private mutating func pushUndo(playheadSec: Double, selectionSec: Range<Double>?) {
		undoStack.append(Snapshot(
			samples: samples,
			words: words,
			playheadSec: playheadSec,
			selectionSec: selectionSec
		))
		if undoStack.count > Self.maxUndoDepth { undoStack.removeFirst() }
		redoStack.removeAll()
	}

	private mutating func shiftWords(startingAt sec: Double, by deltaSec: Double) {
		guard deltaSec != 0 else { return }
		for idx in words.indices where words[idx].midpointSec >= sec {
			words[idx].startSec = max(0, words[idx].startSec + deltaSec)
			words[idx].endSec = max(words[idx].startSec, words[idx].endSec + deltaSec)
		}
	}

	private func clampSec(_ sec: Double) -> Double {
		min(max(0, sec), durationSec)
	}

	private func normalizedSelection(_ selection: Range<Double>?) -> Range<Double>? {
		guard let selection else { return nil }
		let lo = clampSec(selection.lowerBound)
		let hi = clampSec(selection.upperBound)
		return (hi - lo >= 0.05) ? lo..<hi : nil
	}

	private func sampleIndex(for sec: Double) -> Int {
		min(max(0, Int((sec * Double(Self.sampleRate)).rounded())), samples.count)
	}

	private func activeWord(at sec: Double, in candidates: [TapeWord]) -> TapeWord? {
		if let containing = candidates.first(where: { $0.startSec <= sec && sec <= $0.endSec }) {
			return containing
		}
		return candidates.last(where: { $0.startSec <= sec }) ?? candidates.first
	}

	private func snapToQuietBoundary(near sec: Double, searchBackwards: Bool, maxShiftSec: Double) -> Double {
		guard !samples.isEmpty else { return sec }
		// 1. Prefer an existing word gap ≥ 0.25 s within maxShiftSec.
		if words.count >= 2 {
			var bestGapSec: Double?
			var bestDist = maxShiftSec
			for i in 0..<(words.count - 1) {
				let gap = words[i + 1].startSec - words[i].endSec
				guard gap >= 0.25 else { continue }
				let mid = (words[i].endSec + words[i + 1].startSec) * 0.5
				let validSide = searchBackwards ? (mid <= sec + 0.05) : (mid >= sec - 0.05)
				let dist = abs(mid - sec)
				if validSide && dist < bestDist {
					bestDist = dist
					bestGapSec = mid
				}
			}
			if let bestGapSec { return clampSec(bestGapSec) }
		}

		// 2. Otherwise search for lowest-RMS 80 ms frame within maxShiftSec.
		let windowSamples = (Self.sampleRate * 80) / 1000
		let stepSamples = (Self.sampleRate * 20) / 1000
		let centerIdx = sampleIndex(for: sec)
		let maxShiftSamples = Int(maxShiftSec * Double(Self.sampleRate))
		let searchStart = searchBackwards ? max(0, centerIdx - maxShiftSamples) : centerIdx
		let searchEnd = searchBackwards ? centerIdx : min(samples.count, centerIdx + maxShiftSamples)
		guard searchEnd - searchStart >= windowSamples else { return clampSec(sec) }

		var bestIdx = centerIdx
		var bestEnergy: Float = .greatestFiniteMagnitude
		var idx = searchStart
		while idx + windowSamples <= searchEnd {
			var sumSq: Float = 0
			for j in idx..<(idx + windowSamples) {
				let s = samples[j]
				sumSq += s * s
			}
			let rms = sqrt(sumSq / Float(windowSamples))
			if rms < bestEnergy {
				bestEnergy = rms
				bestIdx = idx + windowSamples / 2
				if rms < 0.012 { break }
			}
			idx += stepSamples
		}
		return Double(bestIdx) / Double(Self.sampleRate)
	}

	private func endsSentence(_ text: String) -> Bool {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let last = trimmed.last else { return false }
		return ".!?".contains(last) || text.contains("\n")
	}

	private static func startsWithClosingPunctuation(_ token: String) -> Bool {
		guard let first = token.first else { return false }
		return ".,;:!?)]}»”’".contains(first)
	}

	private static func splitDisplayTokens(_ text: String) -> [String] {
		var tokens: [String] = []
		let paragraphs = text.components(separatedBy: "\n")
		for (pIdx, para) in paragraphs.enumerated() {
			let words = para.split(whereSeparator: { $0.isWhitespace }).map(String.init)
			if words.isEmpty {
				if pIdx + 1 < paragraphs.count, !tokens.isEmpty {
					tokens[tokens.count - 1] += "\n"
				}
				continue
			}
			for (wIdx, word) in words.enumerated() {
				if wIdx == words.count - 1 && pIdx + 1 < paragraphs.count {
					tokens.append(word + "\n")
				} else {
					tokens.append(word)
				}
			}
		}
		return tokens
	}

	private static func normalizedMatchKey(_ text: String) -> String {
		text
			.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
			.lowercased()
	}

	/// Joins two sample buffers using a 15 ms equal-power cosine crossfade so splice edges are click-free.
	public static func crossfadeJoin(_ left: [Float], _ right: [Float]) -> [Float] {
		guard !left.isEmpty else { return right }
		guard !right.isEmpty else { return left }
		let fade = min(Self.crossfadeSamples, left.count, right.count)
		guard fade > 1 else { return left + right }
		var out = [Float]()
		out.reserveCapacity(left.count + right.count - fade)
		out.append(contentsOf: left[..<(left.count - fade)])
		let leftStart = left.count - fade
		for i in 0..<fade {
			let t = Float(i) / Float(fade - 1)
			let fadeOut = 0.5 * (1.0 + cos(Float.pi * t))
			let fadeIn = 1.0 - fadeOut
			out.append(left[leftStart + i] * fadeOut + right[i] * fadeIn)
		}
		out.append(contentsOf: right[fade...])
		return out
	}

	/// Computes min/max amplitude peaks at `peaksPerSecond` (40 Hz = 400 samples/bin).
	public static func computePeaks(for samples: [Float]) -> [TapeWaveformPeak] {
		guard !samples.isEmpty else { return [] }
		let binSize = max(1, Self.sampleRate / Self.peaksPerSecond)
		let count = (samples.count + binSize - 1) / binSize
		var peaks: [TapeWaveformPeak] = []
		peaks.reserveCapacity(count)
		var start = 0
		while start < samples.count {
			let end = min(samples.count, start + binSize)
			var lo: Float = 0
			var hi: Float = 0
			for i in start..<end {
				let s = samples[i]
				if s < lo { lo = s }
				if s > hi { hi = s }
			}
			peaks.append(TapeWaveformPeak(min: lo, max: hi))
			start = end
		}
		return peaks
	}
}
