import Foundation

/// Removes wrapper text small models add around their answer
/// (reasoning blocks, labels, quotes, the input markers).
public enum PolishOutputSanitizer {
	static let stopSequences = ["<<<", "\nText:", "<|im_end|>", "<end_of_turn>", "<|eot_id|>"]

	private static let labels = [
		"corrected text:", "korrigierter text:", "output:", "ausgabe:", "result:", "ergebnis:",
		"rewritten task:", "task:", "aufgabe:", "here is the corrected text:", "hier ist der korrigierte text:",
	]

	public static var generationStopSequences: [String] { stopSequences }

	public static func clean(_ output: String, input: String) -> String {
		// Reasoning blocks, closed or left open at the end (also while the answer streams in).
		var text = PolishReasoning.strip(output).text
		text = text.replacingOccurrences(of: ">>>", with: "")
		text = text.trimmingCharacters(in: .whitespacesAndNewlines)

		var changed = true
		while changed {
			changed = false
			let lower = text.lowercased()
			if let label = labels.first(where: { lower.hasPrefix($0) }) {
				text = String(text.dropFirst(label.count)).trimmingCharacters(in: .whitespacesAndNewlines)
				changed = true
			}
			// The opening input marker repeated before the answer.
			if text.hasPrefix("<<<"), !input.hasPrefix("<<<") {
				text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
				changed = true
			}
		}

		if text.hasPrefix("```"), !input.contains("```") {
			text = text.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
			if let fence = text.range(of: "```", options: .backwards) { text = String(text[..<fence.lowerBound]) }
			text = text.trimmingCharacters(in: .whitespacesAndNewlines)
		}

		for (open, close) in [("\"", "\""), ("„", "“"), ("“", "”"), ("'", "'")]
		where text.count > 1 && text.hasPrefix(open) && text.hasSuffix(close) && !(input.hasPrefix(open) && input.hasSuffix(close)) {
			text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		return text
	}
}

/// Reasoning ("thinking") output of the common model families. Thinking is off by default, but
/// some models still start with a reasoning block; it is removed and never inserted.
public enum PolishReasoning {
	/// Opening marker and the markers that end the block (the answer follows).
	static let blocks: [(open: String, close: [String])] = [
		("<think>", ["</think>"]),
		("<thinking>", ["</thinking>"]),
		("<|channel>thought", ["<channel|>"]),
		("<|channel|>analysis", ["<|channel|>final<|message|>", "<|start|>assistant<|message|>"]),
		("[THINK]", ["[/THINK]"]),
		("<|begin_of_thought|>", ["<|end_of_thought|>"]),
		("◁think▷", ["◁/think▷"]),
	]

	public struct Result: Equatable, Sendable {
		public var text: String
		/// A reasoning block was present.
		public var found: Bool
		/// A block was still open at the end (cut off by the token limit, or still streaming).
		public var unclosed: Bool
	}

	public static func strip(_ output: String) -> Result {
		var text = output
		var found = false
		var unclosed = false
		for block in blocks {
			while let open = text.range(of: block.open) {
				found = true
				let rest = open.upperBound ..< text.endIndex
				if let close = block.close.compactMap({ text.range(of: $0, range: rest) }).min(by: { $0.lowerBound < $1.lowerBound }) {
					text.removeSubrange(open.lowerBound ..< close.upperBound)
				} else {
					text.removeSubrange(open.lowerBound ..< text.endIndex)
					unclosed = true
				}
			}
			// The chat template may have opened the block in the prompt: only the end marker arrives.
			for close in block.close {
				if let end = text.range(of: close) {
					found = true
					text.removeSubrange(text.startIndex ..< end.upperBound)
				}
			}
		}
		return Result(text: text, found: found, unclosed: unclosed)
	}
}
