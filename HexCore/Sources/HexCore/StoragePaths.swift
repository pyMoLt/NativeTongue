import Foundation

public extension URL {
	static var hexApplicationSupport: URL {
		get throws {
			let fm = FileManager.default
			let appSupport = try fm.url(
				for: .applicationSupportDirectory,
				in: .userDomainMask,
				appropriateFor: nil,
				create: true
			)
			let appDirectory = appSupport.appendingPathComponent("com.localasr.LocalASR", isDirectory: true)
			try fm.createDirectory(at: appDirectory, withIntermediateDirectories: true)
			return appDirectory
		}
	}

	static var legacyDocumentsDirectory: URL {
		FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
	}

	static func hexMigratedFileURL(named fileName: String) -> URL {
		let newURL = (try? hexApplicationSupport.appending(component: fileName))
			?? documentsDirectory.appending(component: fileName)
		let legacyURL = legacyDocumentsDirectory.appending(component: fileName)
		FileManager.default.migrateIfNeeded(from: legacyURL, to: newURL)
		return newURL
	}

	/// The models folder location without creating it. Use when a caller cannot
	/// throw; file operations on the path then fail with a reportable error.
	static var hexModelsDirectoryPath: URL {
		if let testModels = testModelsDirectory { return testModels }
		return URL.applicationSupportDirectory
			.appendingPathComponent("com.localasr.LocalASR", isDirectory: true)
			.appendingPathComponent("models", isDirectory: true)
	}

	/// Debug builds only: benchmarks can read models from a separate folder
	/// (`LOCAL_ASR_MODELS_DIR`) instead of the app's own models.
	private static var testModelsDirectory: URL? {
		#if DEBUG
		guard let path = ProcessInfo.processInfo.environment["LOCAL_ASR_MODELS_DIR"], !path.isEmpty else { return nil }
		return URL(fileURLWithPath: path, isDirectory: true)
		#else
		return nil
		#endif
	}

	static var hexModelsDirectory: URL {
		get throws {
			if let testModels = testModelsDirectory { return testModels }
			let modelsDirectory = try hexApplicationSupport.appendingPathComponent("models", isDirectory: true)
			try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
			return modelsDirectory
		}
	}

	/// Where FluidAudio (Parakeet) keeps its on-disk model caches.
	///
	/// FluidAudio writes to `<Application Support>/FluidAudio/Models/<variant>` in
	/// the sandboxed container, regardless of `XDG_CACHE_HOME`. We surface that
	/// location so "Show in Finder" can reveal Parakeet caches instead of the
	/// WhisperKit-only models directory.
	static var hexParakeetModelsDirectory: URL {
		get throws {
			let fm = FileManager.default
			let appSupport = try fm.url(
				for: .applicationSupportDirectory,
				in: .userDomainMask,
				appropriateFor: nil,
				create: true
			)
			let dir = appSupport.appendingPathComponent("FluidAudio/Models", isDirectory: true)
			try fm.createDirectory(at: dir, withIntermediateDirectories: true)
			return dir
		}
	}
}

public extension FileManager {
	func migrateIfNeeded(from legacy: URL, to new: URL) {
		guard fileExists(atPath: legacy.path), !fileExists(atPath: new.path) else { return }
		try? copyItem(at: legacy, to: new)
	}

	func removeItemIfExists(at url: URL) {
		guard fileExists(atPath: url.path) else { return }
		try? removeItem(at: url)
	}
}
