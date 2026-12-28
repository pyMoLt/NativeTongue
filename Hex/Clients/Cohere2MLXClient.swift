import CohereTranscribe2ASR
import Foundation
import HexCore
import Hub
import Qwen3ASR

/// Cohere Transcribe 2 and Transcribe 2 Nano (8-bit MLX) through the vendored
/// `CohereTranscribe2ASR` port.
/// Normal mode uses Cohere's `clean` transcript (no fillers or repeats), Literal
/// mode `verbatim` so every spoken command word reaches the Literal parser.
actor Cohere2MLXClient {
	struct Variant: Sendable {
		let modelName: String
		let repository: String
		let revision: String
		let title: String
	}

	static let nano = Variant(
		modelName: "cohere-transcribe-2-nano-8bit-mlx",
		repository: "mlx-community/cohere-transcribe-2.0-nano-8bit",
		revision: "a672c2ff33b580749bd81473b4526a1a0b021e9f",
		title: "Cohere Transcribe 2 Nano (MLX)")
	static let large = Variant(
		modelName: "cohere-transcribe-2-8bit-mlx",
		repository: "mlx-community/cohere-transcribe-2.0-8bit",
		revision: "062c60e1cbad7fdb2591235b569fb8ba6b709f8b",
		title: "Cohere Transcribe 2 (MLX)")
	static let variants = [nano, large]
	static let requiredFiles = ["config.json", "model.safetensors", "tokenizer.json"]
	/// MLX buffer cache while a Cohere model is loaded (step-grown KV cache + per-chunk clearCache keeps working set tight).
	static let cacheLimitBytes = 64 * 1_024 * 1_024
	private static let manifestName = "local-asr-installation.json"

	private struct Manifest: Codable, Equatable {
		let repository: String
		let revision: String
		let weightBytes: UInt64
	}

	private var model: CohereTranscribe2Model?
	private var loadedName: String?
	private let logger = HexLog.models

	static func variant(_ name: String) -> Variant? {
		variants.first { $0.modelName == name }
	}

	static func downloadBase(_ variant: Variant) throws -> URL {
		try URL.hexModelsDirectory.appendingPathComponent("cohere2-mlx/\(variant.modelName)", isDirectory: true)
	}

	static func modelDirectory(_ variant: Variant) throws -> URL {
		variant.repository.split(separator: "/").reduce(try downloadBase(variant).appendingPathComponent("models", isDirectory: true)) {
			$0.appendingPathComponent(String($1), isDirectory: true)
		}
	}

	func isInstalled(_ variant: Variant) -> Bool {
		guard let directory = try? Self.modelDirectory(variant),
		      let data = try? Data(contentsOf: directory.appendingPathComponent(Self.manifestName)),
		      let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
		      manifest.repository == variant.repository, manifest.revision == variant.revision
		else { return false }
		let weights = directory.appendingPathComponent("model.safetensors")
		let size = (try? weights.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(UInt64.init) ?? 0
		return size == manifest.weightBytes
			&& Self.requiredFiles.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
	}

	/// Explicit install action only; pinned revision, weight size recorded for later checks.
	func install(_ variant: Variant, progress: @escaping (Progress) -> Void) async throws {
		if isInstalled(variant) { return }
		let hub = HubApi(downloadBase: try Self.downloadBase(variant), cache: nil, useOfflineMode: false)
		let directory = try await hub.snapshot(
			from: HubApi.Repo(id: variant.repository), revision: variant.revision, matching: Self.requiredFiles
		) { value in
			let mapped = Progress(totalUnitCount: 100)
			mapped.completedUnitCount = Int64(value.fractionCompleted * 95)
			progress(mapped)
		}
		guard Self.requiredFiles.allSatisfy({ FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }) else {
			throw NSError(domain: "Cohere2MLX", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "The \(variant.title) download is incomplete.")])
		}
		let size = try directory.appendingPathComponent("model.safetensors").resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
		let manifest = Manifest(repository: variant.repository, revision: variant.revision, weightBytes: UInt64(size))
		try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent(Self.manifestName), options: .atomic)
		let done = Progress(totalUnitCount: 100)
		done.completedUnitCount = 100
		progress(done)
	}

	/// One Cohere model at a time; another variant unloads the current one first.
	func load(_ variant: Variant) throws {
		if loadedName == variant.modelName, model != nil { return }
		unload()
		guard isInstalled(variant) else {
			throw NSError(domain: "Cohere2MLX", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "\(variant.title) is not installed. Install it under Models.")])
		}
		MLXMemoryControl.capCacheLimit(Self.cacheLimitBytes)
		model = try CohereTranscribe2Model.fromDirectory(try Self.modelDirectory(variant))
		loadedName = variant.modelName
		MLXMemoryControl.releaseUnusedMemory()
		logger.info("Loaded \(variant.title, privacy: .public)")
	}

	func unload() {
		guard model != nil else { return }
		model = nil
		loadedName = nil
		MLXMemoryControl.releaseUnusedMemory()
	}

	func delete(_ variant: Variant) throws {
		if loadedName == variant.modelName { unload() }
		let base = try Self.downloadBase(variant)
		if FileManager.default.fileExists(atPath: base.path) { try FileManager.default.removeItem(at: base) }
	}

	/// Language from the request (one of 14; anything else → German); `nil` lets the model detect it.
	/// Normal mode uses `<|pnc|>` + `<|clean|>` (drops fillers). Literal mode (`punctuation == .suppressed`)
	/// uses `<|nopnc|>` + `<|verbatim|>` plus a decoder logit mask over `WhisperLiteralTuning.suppressedPunctuation`
	/// so the model emits no punctuation marks of its own.
	func transcribe(_ variant: Variant, samples: [Float], options: RequestOptions) throws -> EngineResult {
		try load(variant)
		guard let model else { throw NSError(domain: "Cohere2MLX", code: 3, userInfo: [NSLocalizedDescriptionKey: String(localized: "\(variant.title) is not loaded.")]) }
		let language = Self.language(options.language)
		let suppress = options.punctuation == .suppressed
		let mode: CohereTranscriptMode = (suppress || options.literalTuning) ? .verbatim : .clean
		let decoding = CohereDecodingOptions(
			mode: mode,
			punctuationPrompt: !suppress,
			suppressedCharacters: suppress ? WhisperLiteralTuning.suppressedPunctuation : nil,
			pipelinedDecode: TranscriptionClientLive.performance(for: options)
				.resolvedCohereFastDecode(onACPower: PowerSourceMonitor.shared.isOnACPower)
		)
		let output = try model.transcribeWithTimestamps(
			audio: samples,
			language: language,
			options: decoding,
			wordTimestamps: model.supportsWordTimestamps
		)
		MLXMemoryControl.releaseUnusedMemory()
		let words = output.words.map { EngineWord(text: $0.word, start: $0.start, end: $0.end) }
		return EngineResult(
			text: output.text,
			words: words,
			detectedLanguage: language,
			punctuationWasSuppressed: suppress
		)
	}

	static func language(_ code: String?) -> String? {
		guard let code = code?.lowercased(), !code.isEmpty else { return nil }
		let short = String(code.prefix(2))
		return CohereTranscribe2Model.supportedLanguages.contains(short) ? short : "de"
	}
}
