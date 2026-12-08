import Foundation
import XCTest
import HexCore

@testable import Hex

final class LocalASRModelCatalogTests: XCTestCase {
  func testBundledCatalogHasUniqueIdentifiersAndExplicitBackends() throws {
    let entries = try LocalASRModelCatalog.load()
    XCTAssertFalse(entries.isEmpty)
    XCTAssertEqual(Set(entries.map(\.internalName)).count, entries.count)
    XCTAssertTrue(entries.allSatisfy { !$0.repository.isEmpty && !$0.precision.isEmpty && !$0.license.isEmpty })
  }

  func testQwenEntriesArePinnedEightBitMLXModels() throws {
    let entries = try LocalASRModelCatalog.load().filter { $0.backend == .qwen3MLX }
    XCTAssertEqual(entries.count, 2)
    XCTAssertTrue(entries.allSatisfy { $0.revision?.count == 40 })
    XCTAssertTrue(entries.allSatisfy { $0.precision == "8-bit MLX" })
    XCTAssertTrue(entries.allSatisfy { $0.license == "Apache-2.0" })
    XCTAssertTrue(entries.allSatisfy { $0.capabilities.contextPrompt })
    XCTAssertTrue(entries.allSatisfy { !$0.capabilities.wordTimings })
  }

  func testTrueWhisperLargeAndTurboRemainDistinct() throws {
    let entries = try LocalASRModelCatalog.load()
    let large = try XCTUnwrap(entries.first { $0.internalName == "openai_whisper-large-v3" })
    let turbo = try XCTUnwrap(entries.first { $0.internalName == "openai_whisper-large-v3-v20240930_turbo" })

    XCTAssertEqual(large.precision, "FP16")
    XCTAssertEqual(turbo.precision, "FP16")
    XCTAssertNotEqual(large.internalName, turbo.internalName)
    // 3.2: the 4-bit turbo and the legacy turbo artifact are retired (settings fall back to turbo).
    // 3.3: the old Cohere Transcribe moves to Cohere Transcribe 2. Every target must exist.
    for (retired, target) in HexSettings.retiredModels {
      XCTAssertNil(entries.first { $0.internalName == retired }, retired)
      XCTAssertNotNil(entries.first { $0.internalName == target }, target)
      if retired.hasPrefix("openai_whisper") { XCTAssertEqual(target, turbo.internalName) }
    }
  }

  func testCoreAIParakeetIsPinnedExperimentalAndMacOS27Only() throws {
    let entry = try XCTUnwrap(LocalASRModelCatalog.load().first { $0.internalName == CoreAIParakeetStore.modelName })
    XCTAssertEqual(entry.backend, .parakeetCoreAI)
    XCTAssertEqual(entry.revision, CoreAIParakeetStore.revision)
    XCTAssertEqual(entry.repository, CoreAIParakeetStore.repository)
    XCTAssertEqual(entry.minimumOS, "27.0")
    XCTAssertEqual(entry.group, .experimental)
    XCTAssertEqual(entry.streaming, .native)
    XCTAssertEqual(entry.literalRating, .limited)
    XCTAssertTrue(entry.blurb?.contains("macOS 27") ?? false)
    let qwen = try XCTUnwrap(LocalASRModelCatalog.load().first { $0.internalName == CoreAIQwenStore.modelName })
    XCTAssertEqual(qwen.backend, .qwen3CoreAI)
    XCTAssertEqual(qwen.revision, CoreAIQwenStore.revision)
    XCTAssertEqual(qwen.minimumOS, "27.0")
    XCTAssertEqual(qwen.capabilities.maxWindowSeconds, CoreAIQwenStore.windowSeconds)
    XCTAssertTrue(qwen.blurb?.contains("Literal") ?? false)
    XCTAssertEqual(DictationSessionRunner.literalTuning(for: .qwen3CoreAI)?.engine, .qwen)
    XCTAssertEqual(DictationSessionRunner.literalTuning(for: .parakeetCoreAI)?.engine, .general)
    XCTAssertEqual(CoreAIQwenStore.languageName("de-DE"), "German")
    XCTAssertNil(CoreAIQwenStore.languageName(nil))
    // Every other entry runs on the app's base system.
    let coreAI: Set<LocalASRBackend> = [.parakeetCoreAI, .qwen3CoreAI, .cohereCoreAI]
    XCTAssertTrue(try LocalASRModelCatalog.load().filter { !coreAI.contains($0.backend) }.allSatisfy { $0.minimumOS == nil })
  }

  func testMaximumQualityLanguageModelsArePinnedUntestedEightBit() throws {
    let models = LLMModelCatalog.bundled
    XCTAssertEqual(Set(models.map(\.id)).count, models.count)
    XCTAssertTrue(models.allSatisfy { $0.revision.count == 40 })
    for id in ["gemma4-12b-8bit", "qwen35-4b-8bit"] {
      let model = try XCTUnwrap(models.first { $0.id == id })
      XCTAssertEqual(model.variant, "8-bit")
      XCTAssertTrue(model.experimental)
      XCTAssertTrue(model.recommendedFor.isEmpty)
      XCTAssertTrue(model.blurb.contains("maximum quality"))
    }
    XCTAssertEqual(LLMModelCatalog.recommended(for: .auto)?.id, "qwen35-4b-nvfp4")
  }

  func testWhisperMLXEntriesArePinnedAndEightBitIsRegular() throws {
    let entries = try LocalASRModelCatalog.load().filter { $0.backend == .whisperMLX }
    XCTAssertEqual(Set(entries.map(\.internalName)), Set(WhisperMLXClient.variants.map(\.modelName)))
    for variant in WhisperMLXClient.variants {
      let entry = try XCTUnwrap(entries.first { $0.internalName == variant.modelName })
      XCTAssertEqual(entry.repository, variant.repository)
      XCTAssertEqual(entry.revision, variant.revision)
      XCTAssertTrue(entry.capabilities.wordTimings)
    }
    let eightBit = try XCTUnwrap(entries.first { $0.internalName == WhisperMLXClient.turbo8bit.modelName })
    XCTAssertFalse(eightBit.experimental)
    XCTAssertEqual(eightBit.group, .general)
    let fp16 = try XCTUnwrap(entries.first { $0.internalName == WhisperMLXClient.turboFP16.modelName })
    XCTAssertTrue(fp16.experimental)
    XCTAssertEqual(DictationSessionRunner.literalTuning(for: .whisperMLX)?.engine, .whisper)
  }

  func testParakeetEntriesAreRevisionPinnedIncludingUltra() throws {
    let entries = try LocalASRModelCatalog.load().filter { $0.backend == .parakeetFluidAudioCoreML }
    XCTAssertEqual(entries.count, 3)
    XCTAssertTrue(entries.allSatisfy { $0.revision?.count == 40 })
    let ultra = try XCTUnwrap(entries.first { $0.internalName == ParakeetModel.multilingualUltra.identifier })
    XCTAssertFalse(ultra.experimental)
    XCTAssertEqual(ultra.group, .recommended)
    XCTAssertTrue(ultra.recommendedFor.contains(.normal))
    XCTAssertEqual(ultra.repository, ParakeetModel.multilingualUltra.repository)
    XCTAssertEqual(ultra.revision, ParakeetModel.multilingualUltra.revision)
    XCTAssertTrue(ultra.engineCapabilities.biasing.contains(.ctcBoost))
    let nemotron = try XCTUnwrap(LocalASRModelCatalog.load().first { $0.internalName == NemotronStreamingEngine.modelName })
    XCTAssertTrue(nemotron.engineCapabilities.biasing.contains(.shallowFusion))
  }

  func testCanaryExperimentalCoreMLEntryIsPinned() throws {
		let entries = try LocalASRModelCatalog.load()
		let canary = try XCTUnwrap(entries.first { $0.internalName == "canary-1b-v2-int4-coreml" })
		XCTAssertEqual(canary.backend, .canaryFluidAudioCoreML)
		XCTAssertEqual(canary.revision?.count, 40)
		XCTAssertTrue(canary.experimental)
		XCTAssertTrue(canary.languages.contains("de"))
		XCTAssertFalse(entries.contains { $0.internalName.contains("mediform") || $0.backend.rawValue == "cohereFluidAudioCoreML" })
	}

	func testCohereMLXAndAppleSpeechAreSelectableWithHonestCapabilities() throws {
		let entries = try LocalASRModelCatalog.load()
		// 3.3: Cohere Transcribe 2 and Nano replace Cohere Transcribe (03-2026).
		XCTAssertFalse(entries.contains { $0.internalName == "cohere-transcribe-2b-8bit-mlx" })
		for variant in Cohere2MLXClient.variants {
			let cohere = try XCTUnwrap(entries.first { $0.internalName == variant.modelName })
			XCTAssertEqual(cohere.backend, .cohereMLX)
			XCTAssertEqual(cohere.repository, variant.repository)
			XCTAssertEqual(cohere.revision, variant.revision)
			XCTAssertEqual(cohere.revision?.count, 40)
			XCTAssertEqual(cohere.literalRating, .limited)
			XCTAssertTrue(cohere.engineCapabilities.wordTimings)
			XCTAssertEqual(cohere.engineCapabilities.punctuationControl, .decoderSuppression)
			XCTAssertTrue(cohere.engineCapabilities.supportsAutoLanguage)
			XCTAssertEqual(cohere.group, .recommended)
			XCTAssertFalse(cohere.experimental)
			XCTAssertTrue(cohere.recommendedFor.contains(.normal))
			XCTAssertNil(cohere.minimumOS, "MLX runs on the app's base system")
		}
		let ane = try XCTUnwrap(entries.first { $0.internalName == CoreAICohereStore.modelName })
		XCTAssertEqual(ane.backend, .cohereCoreAI)
		XCTAssertEqual(ane.revision, CoreAICohereStore.revision)
		XCTAssertEqual(ane.minimumOS, "27.0")
		XCTAssertEqual(DictationSessionRunner.literalTuning(for: .cohereMLX)?.engine, .general)
		XCTAssertEqual(DictationSessionRunner.literalTuning(for: .cohereCoreAI)?.engine, .general)
		XCTAssertEqual(Cohere2MLXClient.language("de-DE"), "de")
		XCTAssertEqual(Cohere2MLXClient.language("sv"), "de", "unsupported languages fall back to German")
		XCTAssertNil(Cohere2MLXClient.language(nil))

		let apple = try XCTUnwrap(entries.first { $0.internalName == AppleSpeechASRClient.modelName })
		XCTAssertEqual(apple.backend, .appleSpeechAnalyzer)
		XCTAssertEqual(apple.literalRating, .unverified)
		XCTAssertTrue(apple.engineCapabilities.wordTimings)
		XCTAssertTrue(apple.engineCapabilities.biasing.contains(.contextualStrings))
	}

	func testV2CatalogMetadataDistinguishesMeasuredAndUnmeasuredWhisperVariants() throws {
		let entries = try LocalASRModelCatalog.load()
		let turbo = try XCTUnwrap(entries.first { $0.internalName == "openai_whisper-large-v3-v20240930_turbo" })
		XCTAssertEqual(turbo.group, .recommended)
		XCTAssertEqual(turbo.literalRating, .reliable)
		XCTAssertEqual(turbo.recommendedFor, [.literal])
		XCTAssertEqual(turbo.engineCapabilities.punctuationControl, .decoderSuppression)
		XCTAssertTrue(entries.allSatisfy { !$0.languages.isEmpty })
	}

	func testCatalogStillDecodesOlderEntriesWithoutV2Fields() throws {
		let data = Data("""
		[{"displayName":"Legacy","internalName":"legacy","backend":"whisperKitCoreML","repository":"local","precision":"unknown","license":"unknown","languages":["de"],"size":"small","storageSize":"unknown","capabilities":{"wordTimings":true,"contextPrompt":false,"languageHint":true},"experimental":false}]
		""".utf8)
		let entry = try XCTUnwrap(LocalASRModelCatalog.decode(data).first)
		XCTAssertEqual(entry.group, .general)
		XCTAssertEqual(entry.literalRating, .unverified)
		XCTAssertEqual(entry.capabilities.punctuationControl, .stripOnly)
		XCTAssertTrue(entry.recommendedFor.isEmpty)
	}

	func testBundledBenchmarksMatchCatalogAndHavePublicSources() throws {
		let catalog = try LocalASRModelCatalog.load()
		let benchmarks = try ModelBenchmarkCatalog.load()
		XCTAssertFalse(benchmarks.sources.isEmpty)
		XCTAssertFalse(benchmarks.entries.isEmpty)
		XCTAssertTrue(benchmarks.sources.allSatisfy { $0.url.hasPrefix("https://") && !$0.name.isEmpty })
		XCTAssertTrue(benchmarks.entries.allSatisfy { item in
			let matchesCatalog = catalog.contains { $0.internalName == item.internalName }
			let hasSource = benchmarks.source(id: item.sourceID) != nil
			let hasMetric = item.fleursGermanWER != nil || item.openASRLeaderboardEN != nil
			return matchesCatalog && hasSource && hasMetric
		})
		let cohere = try XCTUnwrap(benchmarks.benchmark(for: "cohere-transcribe-2-8bit-mlx"))
		XCTAssertNotNil(cohere.fleursGermanWER)
		XCTAssertNotNil(cohere.openASRLeaderboardEN)
		XCTAssertNil(benchmarks.benchmark(for: "apple-speechanalyzer-dictation"))
		// No in-house measurement strings or internal doc paths in bundled UI catalogs.
		for entry in catalog {
			XCTAssertFalse(entry.blurb?.localizedCaseInsensitiveContains("in our tests") ?? false, entry.internalName)
		}
		for llm in LLMModelCatalog.bundled {
			XCTAssertFalse(llm.blurb.localizedCaseInsensitiveContains("in our tests"), llm.id)
			XCTAssertFalse(llm.blurb.localizedCaseInsensitiveContains("quality checks"), llm.id)
		}
	}

  func testCanaryPromptUsesExplicitGermanAndEnglishLanguageTokens() throws {
		let vocabulary: [Int: String] = [
			16053: "▁", 7: "<|startofcontext|>", 4: "<|startoftranscript|>",
			16: "<|emo:undefined|>", 64: "<|en|>", 78: "<|de|>",
			5: "<|pnc|>", 9: "<|noitn|>", 11: "<|notimestamp|>", 13: "<|nodiarize|>",
		]
		XCTAssertEqual(try CanaryPromptFactory.prompt(language: "de", vocabulary: vocabulary), [16053, 7, 4, 16, 78, 78, 5, 9, 11, 13])
		XCTAssertEqual(try CanaryPromptFactory.prompt(language: "en", vocabulary: vocabulary), [16053, 7, 4, 16, 64, 64, 5, 9, 11, 13])
  }

	func testCanaryPromptRejectsAutomaticOrUnsupportedLanguage() {
		let vocabulary = [16053: "▁"]
		XCTAssertThrowsError(try CanaryPromptFactory.prompt(language: nil, vocabulary: vocabulary))
		XCTAssertThrowsError(try CanaryPromptFactory.prompt(language: "it", vocabulary: vocabulary))
	}

	func testOmiMedicalEnglishCheckpointHasPinnedFP16CoreMLArtifacts() throws {
		let omi = try XCTUnwrap(LocalASRModelCatalog.load().first {
			$0.internalName == OmiMedicalInstallationValidator.modelName
		})
		XCTAssertEqual(omi.backend, .omiMedicalParakeetCoreML)
		XCTAssertEqual(omi.repository, OmiMedicalInstallationValidator.repository)
		XCTAssertEqual(omi.revision, OmiMedicalInstallationValidator.revision)
		XCTAssertEqual(omi.precision, "FP16 MLProgram · FluidAudio Parakeet-v2 compatible")
		XCTAssertEqual(OmiMedicalInstallationValidator.weightSHA256.count, 4)
		XCTAssertTrue(OmiMedicalInstallationValidator.weightSHA256.values.allSatisfy { $0.count == 64 })
		XCTAssertEqual(OmiMedicalInstallationValidator.requiredDownloadGlobs.last, "parakeet_vocab.json")
		XCTAssertTrue(omi.experimental)
		XCTAssertEqual(omi.languages.first, "en")
	}

	func testOmiInstallManifestRequiresAllV2CoreMLComponentsAndWeightFiles() throws {
		let root = FileManager.default.temporaryDirectory
			.appendingPathComponent("LocalASR-OmiMedTest-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: root) }
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

		for name in OmiMedicalInstallationValidator.requiredComponents {
			let url = root.appendingPathComponent(name)
			if name.hasSuffix(".mlmodelc") {
				try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
				try Data([0x01]).write(to: url.appendingPathComponent("model.bin"))
			} else {
				try Data("vocabulary".utf8).write(to: url)
			}
		}
		for relativePath in OmiMedicalInstallationValidator.weightSHA256.keys {
			let weightURL = root.appendingPathComponent(relativePath)
			try FileManager.default.createDirectory(at: weightURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			try Data([0x01]).write(to: weightURL)
		}
		XCTAssertThrowsError(try OmiMedicalInstallationValidator.verifyPinnedWeights(at: root))

		try OmiMedicalInstallationValidator.createManifest(at: root)
		XCTAssertTrue(OmiMedicalInstallationValidator.isInstalled(at: root))
		try FileManager.default.removeItem(at: root.appendingPathComponent("JointDecision.mlmodelc"))
		XCTAssertFalse(OmiMedicalInstallationValidator.isInstalled(at: root))
	}

	func testOmiMedicalModelRejectsGermanBeforeLoadingEnglishOnlyWeights() async throws {
		let omi = try XCTUnwrap(LocalASRModelCatalog.load().first {
			$0.internalName == OmiMedicalInstallationValidator.modelName
		})
		let adapter = AdditionalFluidAudioASRClient()
		do {
			try await adapter.validateLanguage(omi, language: "de")
			XCTFail("The English-only medical model must reject German before model loading.")
		} catch {
			XCTAssertTrue(error.localizedDescription.contains("en"))
		}
		try await adapter.validateLanguage(omi, language: "en")
	}

	func testStorageSizeParsesGigabytesAndMegabytes() throws {
		let entries = try LocalASRModelCatalog.load()
		let cohere = try XCTUnwrap(entries.first { $0.internalName == "cohere-transcribe-2-8bit-mlx" })
		XCTAssertEqual(try XCTUnwrap(cohere.storageGigabytes), 2.57, accuracy: 0.001)
		let ultra = try XCTUnwrap(entries.first { $0.internalName == "parakeet-ultra-coreml" })
		XCTAssertEqual(try XCTUnwrap(ultra.storageGigabytes), 0.6323, accuracy: 0.001)
		let apple = try XCTUnwrap(entries.first { $0.internalName == "apple-speechanalyzer-dictation" })
		XCTAssertNil(apple.storageGigabytes)
		XCTAssertEqual(apple.resolvedSpeedTier, .fastest)
	}

	func testRecommendedSpeechModelsExistInCatalog() throws {
		let names = Set(try LocalASRModelCatalog.load().map(\.internalName))
		for id in LocalASRModelFilter.recommendedIDs {
			XCTAssertTrue(names.contains(id), id)
		}
	}

	func testSpeechFilterCategoriesRuntimeAndMemory() throws {
		let entries = try LocalASRModelCatalog.load()
		func matching(_ change: (inout LocalASRModelFilter) -> Void) -> [LocalASRModelDescriptor] {
			var filter = LocalASRModelFilter()
			change(&filter)
			return entries.filter { filter.matches($0, installed: false) }
		}
		XCTAssertEqual(matching { _ in }.count, entries.count)
		XCTAssertTrue(matching { $0.category = .installed }.isEmpty)

		let streaming = matching { $0.category = .streaming }
		XCTAssertFalse(streaming.isEmpty)
		XCTAssertTrue(streaming.allSatisfy { $0.streaming == .native })

		let experimental = matching { $0.category = .experimental }
		XCTAssertTrue(experimental.allSatisfy { $0.experimental || $0.isCoreAI })
		XCTAssertTrue(experimental.contains { $0.backend == .cohereCoreAI })

		let accurate = Set(matching { $0.category = .highAccuracy }.map(\.internalName))
		XCTAssertTrue(accurate.contains("cohere-transcribe-2-8bit-mlx"))
		XCTAssertFalse(accurate.contains("parakeet-ultra-coreml"))
		let light = Set(matching { $0.category = .fastLight }.map(\.internalName))
		XCTAssertTrue(light.contains("parakeet-ultra-coreml"))
		XCTAssertTrue(light.isDisjoint(with: accurate))

		XCTAssertTrue(matching { $0.runtime = .mlx }.allSatisfy { $0.runtime == .mlx })
		XCTAssertTrue(matching { $0.runtime = .apple }.contains { $0.backend == .appleSpeechAnalyzer })
		XCTAssertTrue(matching { $0.memory = .under1 }.allSatisfy { ($0.storageGigabytes ?? 9) < 1 })
		XCTAssertTrue(matching { $0.memory = .over2 }.allSatisfy { ($0.storageGigabytes ?? 0) > 2 })
		XCTAssertEqual(matching { $0.search = "parakeet" }.count, entries.filter { $0.displayName.localizedCaseInsensitiveContains("parakeet") || $0.internalName.contains("parakeet") }.count)
	}
}
