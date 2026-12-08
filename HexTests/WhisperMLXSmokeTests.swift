import AVFoundation
import Foundation
import HexCore
import XCTest

@testable import Hex

/// Whisper MLX port on real audio. Runs for every installed variant; benchmark
/// checkpoints are found via `LOCAL_ASR_WHISPER_MLX_ROOT` (bench folder).
/// Clips from `LOCAL_ASR_TEST_AUDIO_DIR`. No transcript text is printed.
final class WhisperMLXSmokeTests: XCTestCase {
	override func setUp() async throws {
		if let root = ProcessInfo.processInfo.environment["LOCAL_ASR_WHISPER_MLX_ROOT"] {
			WhisperMLXClient.rootOverride = URL(fileURLWithPath: root, isDirectory: true)
		}
	}

	override func tearDown() async throws {
		await TranscriptionClient.liveValue.unloadModel()
		WhisperMLXClient.rootOverride = nil
	}

	func testNormalLiteralTimestampsAndLongAudio() async throws {
		let client = TranscriptionClient.liveValue
		let short = try Self.clip("L0-alt-literal-controls.m4a")
		let long = try Self.clip("L4-lang.m4a")
		var tested = 0
		for variant in WhisperMLXClient.variants {
			guard await client.isModelDownloaded(variant.modelName) else { continue }
			tested += 1
			let normal = try await client.transcribeSamples(short, variant.modelName, RequestOptions(language: "de", punctuation: .natural))
			XCTAssertGreaterThan(normal.text.split(separator: " ").count, 10, "\(variant.modelName) normal text too short")

			var literalOptions = RequestOptions(language: "de", punctuation: .suppressed)
			literalOptions.literalTuning = true
			let literal = try await client.transcribeSamples(short, variant.modelName, literalOptions)
			let suppressed = CharacterSet(charactersIn: WhisperLiteralTuning.suppressedPunctuation)
			let marks = literal.text.unicodeScalars.filter { suppressed.contains($0) }.count
			XCTAssertEqual(marks, 0, "\(variant.modelName) emitted \(marks) punctuation marks in Literal mode")
			try Self.assertWords(literal.words, duration: Double(short.count) / 16_000, model: variant.modelName)

			let longResult = try await client.transcribeSamples(long, variant.modelName, RequestOptions(language: "de", punctuation: .natural))
			let duration = Double(long.count) / 16_000
			XCTAssertGreaterThan(duration, 30)
			try Self.assertWords(longResult.words, duration: duration, model: variant.modelName)
			XCTAssertGreaterThan(longResult.words.last?.end ?? 0, 30, "\(variant.modelName) has no words after the first chunk")
			print("WHISPER_MLX model=\(variant.modelName) normalWords=\(normal.words.count) literalWords=\(literal.words.count) longWords=\(longResult.words.count)")
			await client.unloadModel()
		}
		if tested == 0 { throw XCTSkip("No Whisper MLX model installed") }
	}

	private static func assertWords(_ words: [EngineWord], duration: Double, model: String) throws {
		XCTAssertGreaterThan(words.count, 10, "\(model): too few word timestamps")
		var lastStart = 0.0
		for word in words {
			XCTAssertGreaterThanOrEqual(word.end, word.start, "\(model): negative word span")
			XCTAssertGreaterThanOrEqual(word.start + 0.001, lastStart, "\(model): word starts go backwards")
			XCTAssertLessThanOrEqual(word.end, duration + 0.5, "\(model): word ends after the audio")
			lastStart = word.start
		}
	}

	private static func clip(_ name: String) throws -> [Float] {
		guard let directory = ProcessInfo.processInfo.environment["LOCAL_ASR_TEST_AUDIO_DIR"] else { throw XCTSkip("Set LOCAL_ASR_TEST_AUDIO_DIR") }
		let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(name)
		guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Private audio fixture missing") }
		let file = try AVAudioFile(forReading: url)
		let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
		let converter = try XCTUnwrap(AVAudioConverter(from: file.processingFormat, to: target))
		let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
		try file.read(into: input)
		let capacity = AVAudioFrameCount(Double(file.length) * 16_000 / file.processingFormat.sampleRate) + 1_024
		let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity))
		var consumed = false
		var error: NSError?
		converter.convert(to: output, error: &error) { _, status in
			if consumed { status.pointee = .endOfStream; return nil }
			consumed = true
			status.pointee = .haveData
			return input
		}
		if let error { throw error }
		return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
	}
}
