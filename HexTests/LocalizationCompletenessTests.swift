import Foundation
import XCTest

/// Every text in the string catalog has a German translation with the same placeholders,
/// and no key is marked stale.
final class LocalizationCompletenessTests: XCTestCase {
  private var catalog: [String: [String: Any]] {
    get throws {
      let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Localizable.xcstrings")
      let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
      return try XCTUnwrap(object?["strings"] as? [String: [String: Any]])
    }
  }

  private static func placeholders(_ text: String) -> [String] {
    let pattern = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:lld|ld|d|@|\\.?\\d*f|\\.?\\d*g)")
    return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
      .map { String(text[Range($0.range, in: text)!]) }
      .sorted()
  }

  func testEveryTextHasGermanWithTheSamePlaceholders() throws {
    var missing: [String] = []
    var mismatched: [String] = []
    for (key, entry) in try catalog where entry["shouldTranslate"] as? Bool != false {
      let german = ((entry["localizations"] as? [String: Any])?["de"] as? [String: Any])?["stringUnit"] as? [String: Any]
      guard let value = german?["value"] as? String, !value.isEmpty else {
        missing.append(key)
        continue
      }
      if Self.placeholders(key) != Self.placeholders(value) { mismatched.append(key) }
    }
    XCTAssertEqual(missing, [], "Keys without German")
    XCTAssertEqual(mismatched, [], "Placeholders differ")
  }

  func testNoStaleKeys() throws {
    let stale = try catalog.filter { $0.value["extractionState"] as? String == "stale" }.map(\.key)
    XCTAssertEqual(stale, [])
  }
}
