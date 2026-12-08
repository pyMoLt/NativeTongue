import Foundation

/// Public benchmark figures for bundled speech models (with source attribution).
/// Values refer to the upstream full-precision models; quantized local checkpoints
/// may differ slightly. Lower WER is better.
struct ModelBenchmarkCatalog: Decodable {
	let updatedAt: String
	let note: String
	let sources: [BenchmarkSource]
	let entries: [PublicModelBenchmark]

	static func load(bundle: Bundle = .main) throws -> Self {
		guard let url = bundle.url(forResource: "model-benchmarks", withExtension: "json") ??
			bundle.url(forResource: "model-benchmarks", withExtension: "json", subdirectory: "Data")
		else {
			throw NSError(domain: "ModelBenchmarkCatalog", code: 1, userInfo: [
				NSLocalizedDescriptionKey: "The bundled model benchmark catalog is missing.",
			])
		}
		return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
	}

	func benchmark(for internalName: String) -> PublicModelBenchmark? {
		entries.first { $0.internalName == internalName }
	}

	func source(id: String) -> BenchmarkSource? {
		sources.first { $0.id == id }
	}
}

struct BenchmarkSource: Decodable, Identifiable, Equatable {
	let id: String
	let name: String
	let url: String
}

struct PublicModelBenchmark: Decodable, Equatable {
	let internalName: String
	/// Word Error Rate (%) on FLEURS German, lower is better.
	let fleursGermanWER: Double?
	/// Average Word Error Rate (%) on the Hugging Face Open ASR Leaderboard (English), lower is better.
	let openASRLeaderboardEN: Double?
	/// Short source identifier referencing `ModelBenchmarkCatalog.sources`.
	let sourceID: String
	/// Optional additional source identifier when English WER comes from a second public source.
	let englishSourceID: String?
	/// Optional concise qualifier shown in Details.
	let note: String?
}
