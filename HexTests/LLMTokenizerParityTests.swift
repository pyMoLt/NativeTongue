import Foundation
import Tokenizers
import XCTest

@testable import Hex

/// Writes the token ids of a fixed corpus for one installed model folder, so they
/// can be compared with the reference tokenizer (Python `tokenizers`).
/// Runs only with LOCAL_ASR_TOKENIZER_DIR=<model folder> (via TEST_RUNNER_…).
final class LLMTokenizerParityTests: XCTestCase {
  static let corpus = [
    "Die Dosis von Rivaroxaban bleibt bei 20 mg, kein Ibuprofen mehr geben.",
    "Bitte schick mir die 3 Dateien nicht vor Montag. Grüße aus München!",
    "Please refactor ContentView.swift, then run `swift test` and push the tag v3.5.0.",
    "Äußerst überraschend: Straßenbahnhaltestelle, Größenänderung, naïve café, 47,5 mg / 120 zu 80 mmHg.",
    "Speaker 1: Wir verschieben den Launch auf den 12. Mai. Speaker 2: Ja, Anna prüft das bis Mittwoch.",
    "   Leerzeichen  am Anfang und\nZeilenumbrüche\n\nund Tabs\tmittendrin.",
    "Emoji 👍 und Sonderzeichen „Anführungszeichen“ – Gedankenstrich … § 12 Abs. 3",
    "https://example.com/path?query=1&x=2 user@example.org #hashtag @mention",
  ]

  func testDumpTokenIDs() async throws {
    guard let path = ProcessInfo.processInfo.environment["LOCAL_ASR_TOKENIZER_DIR"] else {
      throw XCTSkip("Set LOCAL_ASR_TOKENIZER_DIR")
    }
    let tokenizer = try await AutoTokenizer.from(modelFolder: URL(fileURLWithPath: path))
    let ids = Self.corpus.map { tokenizer.encode(text: $0, addSpecialTokens: false) }
    let data = try JSONSerialization.data(withJSONObject: ["corpus": Self.corpus, "ids": ids])
    try data.write(to: URL(fileURLWithPath: "/private/tmp/LocalASR-LLM/tokenizer-ids.json"))
  }
}
