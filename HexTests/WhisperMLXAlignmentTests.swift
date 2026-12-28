import MLX
import WhisperMLX
import XCTest

/// The GPU median filter of the Whisper word timestamps matches the reference CPU filter exactly.
final class WhisperMLXAlignmentTests: XCTestCase {
  func testGPUMedianFilterMatchesReference() {
    let heads = 3, tokens = 4, frames = 37
    var generator = SystemRandomNumberGenerator()
    let values = (0 ..< heads * tokens * frames).map { _ in Float.random(in: -3 ... 3, using: &generator) }
    let filtered = WhisperMLXAlignment.medianFiltered(MLXArray(values, [heads, tokens, frames]), width: 7)
    eval(filtered)
    let gpu = filtered.asArray(Float.self)
    for row in 0 ..< heads * tokens {
      let reference = WhisperMLXAlignment.medianFilter(Array(values[row * frames ..< (row + 1) * frames]), width: 7)
      XCTAssertEqual(Array(gpu[row * frames ..< (row + 1) * frames]), reference, "row \(row)")
    }
  }
}
