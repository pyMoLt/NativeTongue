import AVFoundation
import CohereTranscribe2ASR
import CoreML
import Foundation
import HexCore
import MLX
import Qwen3ASR
import XCTest

@testable import Hex

/// Speed benchmark for the speech engines. Runs only with
/// `LOCAL_ASR_ASR_SPEED=1` and clips from `LOCAL_ASR_TEST_AUDIO_DIR`.
/// Sections via `LOCAL_ASR_ASR_SPEED_SECTIONS` (default `cohere`).
/// Writes `/private/tmp/LocalASR-ASR/speed.md`. No transcript text is written,
/// only timings and whether variants produce the same text.
final class ASRSpeedBenchmarkTests: XCTestCase {
	private var report = "# ASR speed benchmark\n\n"
	private let outputURL = URL(fileURLWithPath: "/private/tmp/LocalASR-ASR/speed.md")

	func testSpeechEngineSpeed() async throws {
		let env = ProcessInfo.processInfo.environment
		guard env["LOCAL_ASR_ASR_SPEED"] == "1", let audioDir = env["LOCAL_ASR_TEST_AUDIO_DIR"] else {
			throw XCTSkip("benchmark only on request")
		}
		let sections = Set((env["LOCAL_ASR_ASR_SPEED_SECTIONS"] ?? "cohere").split(separator: ",").map(String.init))
		let clips = try Self.loadClips(URL(fileURLWithPath: audioDir, isDirectory: true))
		XCTAssertFalse(clips.isEmpty)
		let audioSeconds = clips.map { Double($0.samples.count) / 16_000 }.reduce(0, +)
		let utterances = clips.flatMap { clip in
			UtteranceSegmenter.segment(clip.samples, config: SegmenterConfig(minPauseMs: 450)).map {
				Array(clip.samples[max(0, $0.range.lowerBound) ..< min(clip.samples.count, $0.range.upperBound)])
			}
		}.filter { $0.count > 8_000 }
		report += "Clips: \(clips.count), audio \(String(format: "%.1f", audioSeconds)) s; short utterances (450 ms pauses): \(utterances.count)\n\n"
		if sections.contains("cohere") {
			for variant in Cohere2MLXClient.variants {
				try cohereSection(variant, clips: clips.map(\.samples), utterances: utterances)
			}
		}
		if sections.contains("whisper") {
			try await clientSection(
				model: "openai_whisper-large-v3-v20240930_turbo", title: "Whisper Large v3 Turbo (WhisperKit)",
				variants: Self.whisperVariants, clips: clips.map(\.samples), utterances: utterances)
		}
		if sections.contains("whispermlx") {
			if let root = env["LOCAL_ASR_WHISPER_MLX_ROOT"] { WhisperMLXClient.rootOverride = URL(fileURLWithPath: root, isDirectory: true) }
			defer { WhisperMLXClient.rootOverride = nil }
			for variant in WhisperMLXClient.variants {
				try await clientSection(
					model: variant.modelName, title: variant.title,
					variants: Self.mlxVariants, clips: clips.map(\.samples), utterances: utterances)
			}
		}
		// Modes (Balanced, Max, Low Energy with and without power limit) through the app's client.
		if sections.contains("coheremodes") {
			for model in ["cohere-transcribe-2-nano-8bit-mlx", "cohere-transcribe-2-8bit-mlx"] {
				try await clientSection(model: model, title: "\(model) (modes)", variants: Self.mlxVariants, clips: clips.map(\.samples), utterances: utterances)
			}
		}
		if sections.contains("qwen") {
			for model in ["qwen3-asr-0.6b-8bit-mlx", "qwen3-asr-1.7b-8bit-mlx"] {
				try await clientSection(model: model, title: "\(model) (modes)", variants: Self.mlxVariants, clips: clips.map(\.samples), utterances: utterances)
			}
		}
		if sections.contains("whisperkit") {
			for model in ["openai_whisper-base", "openai_whisper-large-v3-v20240930_turbo"] {
				try await clientSection(model: model, title: "\(model) (WhisperKit, modes)", variants: Self.whisperVariants + Self.mlxVariants, clips: clips.map(\.samples), utterances: utterances)
			}
		}
		if sections.contains("parakeet") {
			try await clientSection(
				model: "parakeet-ultra-coreml", title: "Parakeet Ultra (Core ML)",
				variants: Self.parakeetVariants, clips: clips.map(\.samples), utterances: utterances)
		}
		try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
		try report.write(to: outputURL, atomically: true, encoding: .utf8)
		print(report)
	}

	// MARK: Cohere

	private func cohereSection(_ variant: Cohere2MLXClient.Variant, clips: [[Float]], utterances: [[Float]]) throws {
		let directory = try Cohere2MLXClient.modelDirectory(variant)
		guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("model.safetensors").path) else {
			report += "## \(variant.title)\n\nnot installed\n\n"
			return
		}
		MLX.Memory.cacheLimit = Cohere2MLXClient.cacheLimitBytes
		let model = try CohereTranscribe2Model.fromDirectory(directory)
		defer { MLX.Memory.clearCache() }
		report += "## \(variant.title)\n\n| Variant | Input | s | x real time | same text | \(EnergyProbe.Reading.columnHeader) |\n|---|---|---|---|---|\(EnergyProbe.Reading.columnSeparator)|\n"
		let base = CohereDecodingOptions(mode: .clean, punctuationPrompt: true)
		let literal = CohereDecodingOptions(mode: .verbatim, punctuationPrompt: false, suppressedCharacters: WhisperLiteralTuning.suppressedPunctuation)
		// Warm-up: kernels, mask cache.
		_ = try model.transcribeWithTimestamps(audio: utterances.first ?? clips[0], language: "de", options: base, wordTimestamps: model.supportsWordTimestamps)
		for (inputName, inputs) in [("short utterances", utterances), ("whole clips", clips)] {
			let seconds = inputs.map { Double($0.count) / 16_000 }.reduce(0, +)
			var reference: [String] = []
			for (name, pipelined, mask) in [
				("synchronous", false, false), ("pipelined", true, false),
				("synchronous literal", false, true), ("pipelined literal", true, true),
			] {
				var options = mask ? literal : base
				options.pipelinedDecode = pipelined
				// As in the app: word timestamps on, buffers returned after each call.
				let (texts, energy) = try EnergyProbe.measure {
					try inputs.map {
						let text = try model.transcribeWithTimestamps(audio: $0, language: "de", options: options, wordTimestamps: model.supportsWordTimestamps).text
						MLXMemoryControl.releaseUnusedMemory()
						return text
					}
				}
				let elapsed = energy.seconds
				let same: String
				if !pipelined { reference = texts; same = "–" } else {
					same = "\(zip(reference, texts).filter { $0 == $1 }.count)/\(texts.count)"
				}
				report += "| \(name) | \(inputName) | \(String(format: "%.2f", elapsed)) | \(String(format: "%.0f", seconds / max(elapsed, 1e-6))) | \(same) | \(energy.columns) |\n"
			}
		}
		report += "\n"
	}

	// MARK: Engines behind TranscriptionClient

	private struct ClientVariant {
		let name: String
		let workers: WorkerCountPreference
		var whisperPlan: WhisperComputePlan?
		/// WhisperKit without segment and word timestamps.
		var withoutTimestamps = false
		var parakeetEncoder: MLComputeUnits?
		var mode: PerformanceMode = .balanced
		/// Worker override in Max (Advanced).
		var modeWorkers: Int?
		/// Power limit (GPU power target) of Low Energy.
		var powerLimit = true
	}

	private static let mlxVariants = [
		ClientVariant(name: "balanced (synchronous)", workers: .automatic),
		ClientVariant(name: "max speed (pipelined)", workers: .automatic, mode: .maxSpeed),
		ClientVariant(name: "low energy", workers: .automatic, mode: .lowEnergy),
		ClientVariant(name: "low energy, no power limit", workers: .automatic, mode: .lowEnergy, powerLimit: false),
	]

	private static let whisperVariants = [
		ClientVariant(name: "ANE, mel CPU (current)", workers: .one, whisperPlan: WhisperComputePlan()),
		ClientVariant(name: "ANE, mel GPU", workers: .one, whisperPlan: WhisperComputePlan(melOnGPU: true)),
		ClientVariant(name: "decoder GPU", workers: .one, whisperPlan: WhisperComputePlan(decoderOnGPU: true)),
		ClientVariant(name: "encoder + decoder GPU", workers: .one, whisperPlan: WhisperComputePlan(melOnGPU: true, encoderOnGPU: true, decoderOnGPU: true)),
		ClientVariant(name: "ANE, 4 workers", workers: .four, whisperPlan: WhisperComputePlan()),
		ClientVariant(name: "ANE, without timestamps", workers: .one, whisperPlan: WhisperComputePlan(), withoutTimestamps: true),
	]

	private static let parakeetVariants = [
		ClientVariant(name: "ANE encoder (current)", workers: .one),
		ClientVariant(name: "ANE encoder, 4 workers", workers: .four),
		ClientVariant(name: "GPU encoder", workers: .one, parakeetEncoder: .cpuAndGPU),
		ClientVariant(name: "max speed, 6 workers", workers: .automatic, mode: .maxSpeed, modeWorkers: 6),
		ClientVariant(name: "max speed, 8 workers", workers: .automatic, mode: .maxSpeed, modeWorkers: 8),
	]

	private func clientSection(model: String, title: String, variants: [ClientVariant], clips: [[Float]], utterances: [[Float]]) async throws {
		let client = TranscriptionClient.liveValue
		// Only with a separate models folder (LOCAL_ASR_MODELS_DIR): the app installs the model there itself.
		let env = ProcessInfo.processInfo.environment
		if !(await client.isModelDownloaded(model)), env["LOCAL_ASR_ASR_INSTALL"] == "1", env["LOCAL_ASR_MODELS_DIR"] != nil {
			try? await client.downloadModel(model) { _ in }
		}
		guard await client.isModelDownloaded(model) else {
			report += "## \(title)\n\nnot installed\n\n"
			return
		}
		report += "## \(title)\n\n| Variant | load + first s | short utterances s | whole clips s | x real time (clips) | same text (utt / clips) | utterances: \(EnergyProbe.Reading.columnHeader) | clips: \(EnergyProbe.Reading.columnHeader) |\n|---|---|---|---|---|---|\(EnergyProbe.Reading.columnSeparator)|\(EnergyProbe.Reading.columnSeparator)|\n"
		let clipSeconds = clips.map { Double($0.count) / 16_000 }.reduce(0, +)
		var referenceUtterances: [String] = []
		var referenceClips: [String] = []
		defer {
			WhisperDecodingPolicy.computeOverride = nil
			WhisperDecodingPolicy.withoutTimestamps = false
			ParakeetClient.encoderComputeOverride = nil
		}
		for variant in variants {
			await client.unloadModel()
			WhisperDecodingPolicy.computeOverride = variant.whisperPlan
			WhisperDecodingPolicy.withoutTimestamps = variant.withoutTimestamps
			ParakeetClient.encoderComputeOverride = variant.parakeetEncoder
			var performance = PerformanceSettings()
			performance.mode = variant.mode
			performance.asrParallelWorkers = variant.workers
			if let modeWorkers = variant.modeWorkers { performance.maxTuning.asrWorkers = modeWorkers }
			performance.powerLimitEnabled = variant.powerLimit
			var options = RequestOptions(language: "de", punctuation: .natural)
			options.performance = performance
			let loadStart = Date()
			_ = try await client.transcribeSamples(utterances.first ?? clips[0], model, options)
			let load = Date().timeIntervalSince(loadStart)
			let (utteranceTexts, utteranceEnergy) = try await EnergyProbe.measure {
				var texts: [String] = []
				for samples in utterances { texts.append(try await client.transcribeSamples(samples, model, options).text) }
				return texts
			}
			let utteranceTime = utteranceEnergy.seconds
			let (clipTexts, clipEnergy) = try await EnergyProbe.measure {
				var texts: [String] = []
				for samples in clips { texts.append(try await client.transcribeSamples(samples, model, options).text) }
				return texts
			}
			let clipTime = clipEnergy.seconds
			let same: String
			if referenceClips.isEmpty {
				referenceUtterances = utteranceTexts
				referenceClips = clipTexts
				same = "–"
			} else {
				let u = zip(referenceUtterances, utteranceTexts).filter { $0 == $1 }.count
				let c = zip(referenceClips, clipTexts).filter { $0 == $1 }.count
				same = "\(u)/\(utteranceTexts.count) / \(c)/\(clipTexts.count)"
			}
			report += "| \(variant.name) | \(String(format: "%.2f", load)) | \(String(format: "%.2f", utteranceTime)) | \(String(format: "%.2f", clipTime)) | \(String(format: "%.0f", clipSeconds / max(clipTime, 1e-6))) | \(same) | \(utteranceEnergy.columns) | \(clipEnergy.columns) |\n"
		}
		await client.unloadModel()
		report += "\n"
	}

	// MARK: Audio

	private struct Clip {
		let name: String
		let samples: [Float]
	}

	private static func loadClips(_ directory: URL) throws -> [Clip] {
		try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
			.filter { ["m4a", "wav"].contains($0.pathExtension.lowercased()) }
			.sorted { $0.lastPathComponent < $1.lastPathComponent }
			.map { Clip(name: $0.deletingPathExtension().lastPathComponent, samples: try decode($0)) }
	}

	private static func decode(_ url: URL) throws -> [Float] {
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
