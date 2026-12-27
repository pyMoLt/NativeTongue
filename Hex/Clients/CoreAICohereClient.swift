import CohereTranscribe2CoreAI
import Foundation
import HexCore
import Hub

/// Cohere Transcribe 2 Nano on the Neural Engine (Core AI, macOS 27 only, experimental).
///
/// coder543/cohere-transcribe-2.0-nano-glade (W8A16 Core AI graphs) through the vendored
/// `CohereTranscribe2CoreAI` host. Measured on the 14 test clips through the app (M5 Pro): same
/// accuracy as the MLX version (10.9 % WER), ~12 W instead of ~23 W while transcribing and
/// ~4 J instead of ~11 J per audio minute; ~0.5 GB in the process plus ~0.2 GB wired.
enum CoreAICohereStore {
	static let modelName = "cohere-transcribe-2-nano-coreai"
	static let repository = "coder543/cohere-transcribe-2.0-nano-glade"
	static let revision = "9d6739275599e58811edd41862466767ee7db9e8"
	static let patterns = ["*.json", "*.f32", "*.aimodel/*", "LICENSE", "NOTICE"]
	private static let manifestName = "local-asr-installation.json"

	private struct Manifest: Codable, Equatable {
		let repository: String
		let revision: String
		let bytes: UInt64
	}

	static var isSupported: Bool {
		if #available(macOS 27.0, *) { true } else { false }
	}

	static func downloadBase() throws -> URL {
		try URL.hexModelsDirectory.appendingPathComponent("coreai/cohere-transcribe-2-nano", isDirectory: true)
	}

	static func modelDirectory() throws -> URL {
		repository.split(separator: "/").reduce(try downloadBase().appendingPathComponent("models", isDirectory: true)) {
			$0.appendingPathComponent(String($1), isDirectory: true)
		}
	}

	static func isInstalled() -> Bool {
		guard isSupported,
		      let directory = try? modelDirectory(),
		      let data = try? Data(contentsOf: directory.appendingPathComponent(manifestName)),
		      let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
		      manifest.repository == repository, manifest.revision == revision
		else { return false }
		return bundleSize(directory) == manifest.bytes
	}

	/// Explicit install action only; pinned revision, bundle size recorded for later checks.
	static func install(progress: @escaping (Progress) -> Void) async throws {
		guard isSupported else { throw unsupported() }
		if isInstalled() { return }
		let hub = HubApi(downloadBase: try downloadBase(), cache: nil, useOfflineMode: false)
		let directory = try await hub.snapshot(from: HubApi.Repo(id: repository), revision: revision, matching: patterns) { value in
			let mapped = Progress(totalUnitCount: 100)
			mapped.completedUnitCount = Int64(value.fractionCompleted * 99)
			progress(mapped)
		}
		for name in ["metadata.json", "prompts.json", "embeddings.f32", "decoder_step.aimodel", "subsampling.aimodel"]
			where !FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
			throw NSError(domain: "CoreAICohere", code: 1, userInfo: [NSLocalizedDescriptionKey: "The Cohere Transcribe 2 Nano (Core AI) download is incomplete."])
		}
		let manifest = Manifest(repository: repository, revision: revision, bytes: bundleSize(directory))
		try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent(manifestName), options: .atomic)
		let done = Progress(totalUnitCount: 100)
		done.completedUnitCount = 100
		progress(done)
	}

	/// Removes the bundle and the Core AI specialization cache it created.
	static func delete() throws {
		let base = try downloadBase()
		if #available(macOS 27.0, *), let directory = try? modelDirectory(),
		   let graphs = try? CohereTranscribe2CoreAIModel.graphURLs(in: directory) {
			for graph in graphs { _ = try? CoreAICacheCleaner.clear(graph) }
		}
		if FileManager.default.fileExists(atPath: base.path) { try FileManager.default.removeItem(at: base) }
	}

	static func unsupported() -> NSError {
		NSError(domain: "CoreAICohere", code: 3, userInfo: [NSLocalizedDescriptionKey: "Cohere Transcribe 2 Nano (Core AI) needs macOS 27 or later."])
	}

	/// Size of everything except the manifest.
	private static func bundleSize(_ directory: URL) -> UInt64 {
		guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
		var total: UInt64 = 0
		for case let file as URL in enumerator where file.lastPathComponent != manifestName && !file.path.contains("/.cache/") {
			total += UInt64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
		}
		return total
	}
}

@available(macOS 27.0, *)
actor CoreAICohereEngine {
	static let shared = CoreAICohereEngine()

	private var model: CohereTranscribe2CoreAIModel?

	func load() async throws {
		guard model == nil else { return }
		guard CoreAICohereStore.isInstalled() else {
			throw NSError(domain: "CoreAICohere", code: 4, userInfo: [NSLocalizedDescriptionKey: "Cohere Transcribe 2 Nano (Core AI) is not installed. Install it under Models."])
		}
		model = try await CohereTranscribe2CoreAIModel(bundleDirectory: try CoreAICohereStore.modelDirectory())
		HexLog.models.info("Loaded Cohere Transcribe 2 Nano (Core AI)")
	}

	func unload() {
		model = nil
	}

	/// Normal mode: `clean` transcript; Literal mode: `verbatim`.
	func transcribe(samples: [Float], options: RequestOptions) async throws -> EngineResult {
		try await load()
		guard let model else { return EngineResult(text: "") }
		let language = Cohere2MLXClient.language(options.language)
		let text = try await model.transcribe(audio: samples, language: language, mode: options.literalTuning ? "verbatim" : "clean")
		return EngineResult(text: text, detectedLanguage: language)
	}
}
