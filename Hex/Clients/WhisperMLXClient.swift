import Foundation
import HexCore
import Hub
import Qwen3ASR
import WhisperMLX

/// Whisper Large v3 Turbo on MLX (8-bit and FP16) through the `WhisperMLX` port.
/// Explicit install only; inference reads the pinned local files and never downloads.
actor WhisperMLXClient {
	struct Variant: Sendable {
		let modelName: String
		let repository: String
		let revision: String
		let weightFile: String
		let title: String
	}

	static let turbo8bit = Variant(
		modelName: "whisper-large-v3-turbo-8bit-mlx",
		repository: "mlx-community/whisper-large-v3-turbo-8bit",
		revision: "62103fc276a35fdc76e318f314d8ff47987fba89",
		weightFile: "model.safetensors",
		title: "Whisper Large v3 Turbo (MLX 8-bit)")
	static let turboFP16 = Variant(
		modelName: "whisper-large-v3-turbo-fp16-mlx",
		repository: "mlx-community/whisper-large-v3-turbo",
		revision: "a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb",
		weightFile: "weights.safetensors",
		title: "Whisper Large v3 Turbo (MLX FP16)")
	static let variants = [turbo8bit, turboFP16]
	/// The FP16 repository has no tokenizer; the same file comes from the pinned 8-bit repository.
	static let tokenizerFile = "multilingual.tiktoken"
	/// MLX buffer cache while a Whisper model is loaded.
	static let cacheLimitBytes = 64 * 1_024 * 1_024
	private static let manifestName = "local-asr-installation.json"

	private struct Manifest: Codable, Equatable {
		let repository: String
		let revision: String
		let weightBytes: UInt64
	}

	private var model: WhisperMLXModel?
	private var loadedName: String?
	private let logger = HexLog.models

	static func variant(_ name: String) -> Variant? {
		variants.first { $0.modelName == name }
	}

	/// Benchmarks only: install into and load from this folder instead of the app's models folder.
	nonisolated(unsafe) static var rootOverride: URL?
	/// Benchmarks only: decode with Whisper's timestamp tokens instead of `<|notimestamps|>`.
	nonisolated(unsafe) static var timestampTokensOverride: Bool?

	static func downloadBase(_ variant: Variant) throws -> URL {
		try (rootOverride ?? URL.hexModelsDirectory).appendingPathComponent("whisper-mlx/\(variant.modelName)", isDirectory: true)
	}

	static func modelDirectory(_ variant: Variant) throws -> URL {
		try hubDirectory(base: downloadBase(variant), repository: variant.repository)
	}

	private static func hubDirectory(base: URL, repository: String) -> URL {
		repository.split(separator: "/").reduce(base.appendingPathComponent("models", isDirectory: true)) {
			$0.appendingPathComponent(String($1), isDirectory: true)
		}
	}

	static func requiredFiles(_ variant: Variant) -> [String] {
		["config.json", variant.weightFile, tokenizerFile]
	}

	func isInstalled(_ variant: Variant) -> Bool {
		guard let directory = try? Self.modelDirectory(variant),
		      let data = try? Data(contentsOf: directory.appendingPathComponent(Self.manifestName)),
		      let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
		      manifest.repository == variant.repository, manifest.revision == variant.revision
		else { return false }
		let weights = directory.appendingPathComponent(variant.weightFile)
		let size = (try? weights.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(UInt64.init) ?? 0
		return size == manifest.weightBytes
			&& Self.requiredFiles(variant).allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
	}

	/// Explicit install action only; pinned revisions, weight size recorded for later checks.
	func install(_ variant: Variant, progress: @escaping (Progress) -> Void) async throws {
		if isInstalled(variant) { return }
		let base = try Self.downloadBase(variant)
		let hub = HubApi(downloadBase: base, cache: nil, useOfflineMode: false)
		let ownFiles = variant.repository == Self.turbo8bit.repository
			? Self.requiredFiles(variant) : ["config.json", variant.weightFile]
		let directory = try await hub.snapshot(
			from: HubApi.Repo(id: variant.repository), revision: variant.revision, matching: ownFiles
		) { value in
			let mapped = Progress(totalUnitCount: 100)
			mapped.completedUnitCount = Int64(value.fractionCompleted * 95)
			progress(mapped)
		}
		let tokenizerTarget = directory.appendingPathComponent(Self.tokenizerFile)
		if !FileManager.default.fileExists(atPath: tokenizerTarget.path) {
			let tokenizerFolder = try await hub.snapshot(
				from: HubApi.Repo(id: Self.turbo8bit.repository), revision: Self.turbo8bit.revision, matching: [Self.tokenizerFile])
			try FileManager.default.copyItem(at: tokenizerFolder.appendingPathComponent(Self.tokenizerFile), to: tokenizerTarget)
		}
		guard Self.requiredFiles(variant).allSatisfy({ FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }) else {
			throw NSError(domain: "WhisperMLX", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "The \(variant.title) download is incomplete.")])
		}
		let size = try directory.appendingPathComponent(variant.weightFile).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
		let manifest = Manifest(repository: variant.repository, revision: variant.revision, weightBytes: UInt64(size))
		try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent(Self.manifestName), options: .atomic)
		let done = Progress(totalUnitCount: 100)
		done.completedUnitCount = 100
		progress(done)
	}

	/// One Whisper MLX model at a time; another variant unloads the current one first.
	func load(_ variant: Variant) throws {
		if loadedName == variant.modelName, model != nil { return }
		unload()
		guard isInstalled(variant) else {
			throw NSError(domain: "WhisperMLX", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "\(variant.title) is not installed. Install it under Models.")])
		}
		MLXMemoryControl.capCacheLimit(Self.cacheLimitBytes)
		model = try WhisperMLXModel.fromDirectory(try Self.modelDirectory(variant))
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

	/// Normal mode: natural punctuation. Literal (`punctuation == .suppressed`): the
	/// same punctuation mask as the WhisperKit path, before argMax.
	func transcribe(_ variant: Variant, samples: [Float], options: RequestOptions) throws -> EngineResult {
		try load(variant)
		guard let model else { throw NSError(domain: "WhisperMLX", code: 3, userInfo: [NSLocalizedDescriptionKey: String(localized: "\(variant.title) is not loaded.")]) }
		let suppress = options.punctuation == .suppressed
		let performance = TranscriptionClientLive.performance(for: options)
		let onACPower = PowerSourceMonitor.shared.isOnACPower
		let fast = performance.resolvedCohereFastDecode(onACPower: onACPower)
		let decoding = WhisperMLXOptions(
			suppressedCharacters: suppress ? (options.literalTuning ? WhisperLiteralTuning.suppressedPunctuation : ".,;:!?") : nil,
			wordTimestamps: true,
			pipelinedDecode: fast,
			clearCacheAfterChunk: true,
			timestampTokens: Self.timestampTokensOverride ?? false
		)
		let output = try model.transcribe(audio: samples, language: Self.language(options.language), options: decoding)
		MLXMemoryControl.releaseUnusedMemory()
		return EngineResult(
			text: output.text,
			words: output.words.map { EngineWord(text: $0.word, start: $0.start, end: $0.end, confidence: $0.probability) },
			detectedLanguage: output.language,
			punctuationWasSuppressed: suppress
		)
	}

	static func language(_ code: String?) -> String? {
		guard let code = code?.lowercased(), !code.isEmpty else { return nil }
		let short = String(code.prefix(2))
		return WhisperMLXTokenizer.languages.contains(short) ? short : nil
	}
}
