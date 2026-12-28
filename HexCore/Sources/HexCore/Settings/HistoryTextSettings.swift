import Foundation

/// Which text a history entry and "Copy last transcript" keep when AI post-processing ran.
public enum HistoryTextChoice: String, Codable, CaseIterable, Equatable, Sendable {
	/// The recognised text before the AI step: an AI result that shortened the text unnoticed
	/// can always be made again from it.
	case beforeAI
	/// The text as it was inserted (with the AI result and, in the box, the user's edits).
	case asInserted
}

/// History → Advanced → Saved text, per kind of dictation. Normal and Literal dictations are
/// inserted without being read again, so they keep the text before the AI step by default; in
/// the Dictation Box a person has read the result, so it keeps the inserted text.
public struct HistoryTextSettings: Codable, Equatable, Sendable {
	public var normalDictation: HistoryTextChoice
	public var literalDictation: HistoryTextChoice
	public var dictationBox: HistoryTextChoice

	public init(
		normalDictation: HistoryTextChoice = .beforeAI,
		literalDictation: HistoryTextChoice = .beforeAI,
		dictationBox: HistoryTextChoice = .asInserted
	) {
		self.normalDictation = normalDictation
		self.literalDictation = literalDictation
		self.dictationBox = dictationBox
	}

	private enum CodingKeys: String, CodingKey { case normalDictation, literalDictation, dictationBox }

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = HistoryTextSettings()
		normalDictation = (try? c.decodeIfPresent(HistoryTextChoice.self, forKey: .normalDictation)) ?? d.normalDictation
		literalDictation = (try? c.decodeIfPresent(HistoryTextChoice.self, forKey: .literalDictation)) ?? d.literalDictation
		dictationBox = (try? c.decodeIfPresent(HistoryTextChoice.self, forKey: .dictationBox)) ?? d.dictationBox
	}

	/// The choice for a dictation inserted directly (not through the box).
	public func choice(for mode: DictationMode) -> HistoryTextChoice {
		mode == .literal ? literalDictation : normalDictation
	}
}
