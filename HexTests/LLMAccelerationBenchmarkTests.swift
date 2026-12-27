import Foundation
import HexCore
import LocalLLM
import Qwen3ASR
import XCTest

@testable import Hex

/// Acceleration benchmark: prompt-prefix cache, prefill step size, 8-bit
/// attention cache, and sequential vs. concurrent vs. batched decoding of
/// paragraphs. Runs only with `LOCAL_ASR_LLM_ACCEL_BENCH=1`; models via
/// `LOCAL_ASR_LLM_ACCEL_MODELS="org/repo,…"` from the app or benchmark folder.
/// Writes `/private/tmp/LocalASR-LLM/acceleration.md`.
final class LLMAccelerationBenchmarkTests: XCTestCase {
  static let dictations = [
    "der patient hat gestern zwei tablette genommen und er fühlen sich besser",
    "die dosis von ribaroxaban bleibt bei 20 mg",
    "es gibt keinen hinweis auf eine thrombose und keine blutung",
    "kannst du mir sagen wie spät es ist",
    "ähm also morgen treffen wir uns um 10 Uhr am bahnhof und äh danach gehen wir essen",
    "bitte schick mir die drei dateien nicht vor montag",
    "der code lautet ABC und dann weiter",
    "wir haben die server am montag geprüft und zwei festplatten zeigen fehler",
  ]

  static let paragraphs = [
    "also wir haben heute die quartalszahlen besprochen der umsatz liegt bei 2,4 millionen euro und damit etwa acht prozent über dem vorjahr die kosten sind aber auch gestiegen vor allem bei der logistik",
    "frau schneider hat vorgeschlagen dass wir den versand ab januar bündeln das spart nach ihrer rechnung ungefähr 40000 euro im jahr wir müssen aber vorher mit den drei großen kunden sprechen",
    "beim thema personal gibt es noch keine entscheidung herr yilmaz möchte zwei neue stellen im support die geschäftsführung will erst die zahlen vom dezember abwarten und dann im februar entscheiden",
    "zum schluss noch die it der umzug auf die neuen server ist für den 14. märz geplant am wochenende davor gibt es keine wartung und die alten systeme bleiben bis ende april als backup bestehen",
    "für das marketing ist eine messe in köln im gespräch das budget dafür ist noch nicht freigegeben und wir buchen keinen stand bevor die freigabe schriftlich vorliegt",
    "die entwicklung meldet dass version 3.5 fast fertig ist es fehlen noch vier tests und die übersetzung ins französische die veröffentlichung soll nicht vor dem 20. januar passieren",
    "im einkauf haben sich die preise für verpackung um zwölf prozent erhöht wir prüfen gerade zwei alternative lieferanten aus polen und tschechien und entscheiden bis ende des monats",
    "nächster termin ist am dienstag um 9 uhr im großen besprechungsraum bitte bringt alle eure aktualisierten zahlen mit und schickt die folien bis montagabend an das team",
  ]

  private var report = "# LLM acceleration benchmark\n\n"

  private func directory(for repository: String) -> URL? {
    for base in [PolishBenchmarkTests.appDirectory, PolishBenchmarkTests.benchDirectory]
    where LLMModelInstaller.isInstalled(repository: repository, baseDirectory: base) {
      return LLMModelInstaller.localDirectory(repository: repository, baseDirectory: base)
    }
    return nil
  }

  func testAcceleration() async throws {
    let env = ProcessInfo.processInfo.environment
    guard env["LOCAL_ASR_LLM_ACCEL_BENCH"] != nil else { throw XCTSkip("Set LOCAL_ASR_LLM_ACCEL_BENCH=1") }
    let repositories = (env["LOCAL_ASR_LLM_ACCEL_MODELS"] ?? "mlx-community/Qwen3.5-4B-MLX-4bit,LiquidAI/LFM3-1.7B-MLX-8bit")
      .split(separator: ",").map(String.init)
    let sections = Set((env["LOCAL_ASR_LLM_ACCEL_SECTIONS"] ?? "cache,prefill,kv,parallel,batch").split(separator: ",").map(String.init))
    for repository in repositories {
      guard let directory = directory(for: repository) else {
        report += "## \(repository)\n\nnot installed, skipped\n\n"
        continue
      }
      report += "## \(repository)\n\n"
      if sections.contains("cache") { try await measurePromptCache(directory) }
      if sections.contains("prefill") { try await measurePrefill(directory) }
      if sections.contains("kv") { try await measureQuantizedCache(directory) }
      if sections.contains("parallel") { try await measureParallel(directory) }
      if sections.contains("batch") { try await measureBatched(directory) }
      if sections.contains("pld") { try await measurePromptLookup(directory) }
      if sections.contains("speculative") { try await measureSpeculative(directory) }
      if sections.contains("reasoning") { try await measureReasoning(directory) }
      // Written after every model, so long runs keep what they measured.
      try FileManager.default.createDirectory(atPath: "/private/tmp/LocalASR-LLM", withIntermediateDirectories: true)
      try report.write(toFile: "/private/tmp/LocalASR-LLM/acceleration.md", atomically: true, encoding: .utf8)
    }
    try FileManager.default.createDirectory(atPath: "/private/tmp/LocalASR-LLM", withIntermediateDirectories: true)
    try report.write(toFile: "/private/tmp/LocalASR-LLM/acceleration.md", atomically: true, encoding: .utf8)
  }

  private var cleanSystem: String { PolishPrompt.system(for: AIStyleCatalog.clean, settings: PostProcessingSettings()) }

  /// Repeated short dictations with and without the kept prompt prefix.
  private func measurePromptCache(_ directory: URL) async throws {
    var rows: [(String, Double, Double, Int)] = []
    var outputs: [Bool: [String]] = [:]
    for reuse in [false, true] {
      let engine = LocalLLMEngine()
      try await engine.load(directory: directory)
      let options = LocalLLMGenerationOptions(reusePromptPrefix: reuse)
      // Warm-up (and, with reuse, the one-time prefix build), not counted.
      _ = try await engine.generate(system: cleanSystem, user: PolishPrompt.user("warm up"), maxTokens: 16, options: options)
      var ttft: [Double] = []
      var total: [Double] = []
      var reused = 0
      var texts: [String] = []
      for text in Self.dictations {
        let output = try await engine.generate(
          system: cleanSystem, user: PolishPrompt.user(text),
          maxTokens: PolishPrompt.maxTokens(for: text, factor: 1.0),
          stopSequences: PolishOutputSanitizer.generationStopSequences, options: options
        )
        let lastStats = await engine.lastStats
        let stats = try XCTUnwrap(lastStats)
        ttft.append(stats.timeToFirstToken)
        total.append(stats.totalSeconds)
        reused = stats.reusedPromptTokens
        texts.append(output)
      }
      outputs[reuse] = texts
      rows.append((reuse ? "prefix cache on" : "prefix cache off", ttft.mean, total.mean, reused))
      await engine.unload()
    }
    let identical = zip(outputs[false] ?? [], outputs[true] ?? []).filter { $0 == $1 }.count
    report += "### Prompt prefix cache (\(Self.dictations.count) dictations, Clean up)\n\n| Variant | Ø TTFT s | Ø total s | reused tokens |\n|---|---|---|---|\n"
    for row in rows { report += "| \(row.0) | \(row.1.f3) | \(row.2.f3) | \(row.3) |\n" }
    if rows.count == 2, rows[0].1 > 0 {
      report += "\nTTFT \(((1 - rows[1].1 / rows[0].1) * 100).f1) % faster; identical outputs \(identical)/\(Self.dictations.count)\n\n"
    }
  }

  /// One long input: prefill step size 512 vs 2048, short answer budget.
  private func measurePrefill(_ directory: URL) async throws {
    let long = Self.paragraphs.joined(separator: "\n\n")
    let engine = LocalLLMEngine()
    try await engine.load(directory: directory)
    report += "### Prefill step size (\(long.count) characters, 32 tokens out)\n\n| Step | TTFT s | prompt tokens |\n|---|---|---|\n"
    _ = try await engine.generate(system: cleanSystem, user: PolishPrompt.user("warm up"), maxTokens: 8, options: .init(reusePromptPrefix: false))
    for step in [256, 512, 1024, 2048] {
      var best = Double.infinity
      var tokens = 0
      for _ in 0..<2 {
        _ = try await engine.generate(system: cleanSystem, user: PolishPrompt.user(long), maxTokens: 32,
                                      options: .init(reusePromptPrefix: false, prefillStepSize: step))
        let lastStats = await engine.lastStats
        let stats = try XCTUnwrap(lastStats)
        best = min(best, stats.timeToFirstToken)
        tokens = stats.promptTokens
      }
      report += "| \(step) | \(best.f3) | \(tokens) |\n"
    }
    report += "\n"
    await engine.unload()
  }

  /// Long input with full-precision vs 8-bit attention cache.
  private func measureQuantizedCache(_ directory: URL) async throws {
    let long = (Self.paragraphs + Self.paragraphs).joined(separator: "\n\n")
    report += "### 8-bit attention cache (\(long.count) characters, 160 tokens out)\n\n| Cache | TTFT s | total s | MLX peak MB | same text |\n|---|---|---|---|---|\n"
    var reference: String?
    for bits in [Int?.none, 8] {
      let engine = LocalLLMEngine()
      try await engine.load(directory: directory)
      MLXMemoryControl.resetPeak()
      let output = try await engine.generate(system: cleanSystem, user: PolishPrompt.user(long), maxTokens: 160,
                                             options: .init(reusePromptPrefix: false, kvBits: bits))
      let lastStats = await engine.lastStats
        let stats = try XCTUnwrap(lastStats)
      let peak = Double(MLXMemoryControl.peakBytes) / 1_048_576
      if reference == nil { reference = output }
      report += "| \(bits.map { "\($0)-bit" } ?? "full") | \(stats.timeToFirstToken.f3) | \(stats.totalSeconds.f3) | \(Int(peak)) | \(output == reference ? "yes" : "no") |\n"
      await engine.unload()
    }
    report += "\n"
  }

  /// 4 and 8 paragraphs: sequential vs two concurrent workers (own MLX streams).
  private func measureParallel(_ directory: URL) async throws {
    let engine = LocalLLMEngine()
    try await engine.load(directory: directory)
    let users = Self.paragraphs.map { PolishPrompt.user($0) }
    _ = try await engine.benchmarkSequential(system: cleanSystem, users: [users[0]], maxTokens: 8)
    report += "### Paragraphs: sequential vs concurrent workers (greedy, 120 tokens max each)\n\n| Paragraphs | Workers | s | speedup | tokens | same output |\n|---|---|---|---|---|---|\n"
    for count in [4, 8] {
      let slice = Array(users.prefix(count))
      // Production path for reference: engine.generate with the prompt cache.
      let productionStart = Date()
      for user in slice {
        _ = try await engine.generate(system: cleanSystem, user: user, maxTokens: 120, stopSequences: PolishOutputSanitizer.generationStopSequences)
      }
      report += "| \(count) | app path | \(Date().timeIntervalSince(productionStart).f2) | – | – | – |\n"
      let base = try await engine.benchmarkSequential(system: cleanSystem, users: slice, maxTokens: 120)
      report += "| \(count) | 1 | \(base.seconds.f2) | 1.00 | \(base.generatedTokens) | – |\n"
      for workers in [2, 4] {
        let run = try await engine.benchmarkConcurrent(system: cleanSystem, users: slice, maxTokens: 120, workers: workers)
        let same = zip(base.outputs, run.outputs).filter { $0 == $1 }.count
        report += "| \(count) | \(workers) | \(run.seconds.f2) | \((base.seconds / run.seconds).f2) | \(run.generatedTokens) | \(same)/\(count) |\n"
      }
    }
    report += "\n"
    await engine.unload()
  }

  /// Upper bound of batched decoding (identical rows, fixed steps).
  private func measureBatched(_ directory: URL) async throws {
    let engine = LocalLLMEngine()
    try await engine.load(directory: directory)
    let user = PolishPrompt.user(Self.paragraphs[0])
    _ = try await engine.benchmarkBatchedDecode(system: cleanSystem, user: user, batch: 1, steps: 8)
    report += "### Batched decode upper bound (identical rows, 96 steps)\n\n| Batch | prefill s | decode tok/s (all rows) | vs B=1 | rows identical |\n|---|---|---|---|---|\n"
    var single = 0.0
    for batch in [1, 2, 4] {
      let result = try await engine.benchmarkBatchedDecode(system: cleanSystem, user: user, batch: batch, steps: 96)
      if batch == 1 { single = result.tokensPerSecond }
      report += "| \(batch) | \(result.prefillSeconds.f3) | \(result.tokensPerSecond.f1) | \((result.tokensPerSecond / max(single, 1e-6)).f2) | \(result.identicalRows ? "yes" : "no") |\n"
    }
    report += "\n"
    await engine.unload()
  }

  /// Realistic capitalized German ASR outputs (representative of Cohere 2 / Whisper / Parakeet),
  /// with typical recognition typos, missing commas, or filler words for Clean up.
  static let realisticASR = [
    "Also wir haben heute die Quartalszahlen besprochen. Der Umsatz liegt bei 2,4 Millionen Euro und damit etwa acht Prozent über dem Vorjahr. Die Kosten sind aber auch gestiegen vor allem bei der Logistik.",
    "Frau Schneider hat vorgeschlagen dass wir den Versand ab Januar bündeln. Das spart nach ihrer Rechnung ungefähr 40000 Euro im Jahr. Wir müssen aber vorher mit den drei großen Kunden sprechen.",
    "Beim Thema Personal gibt es noch keine Entscheidung. Herr Yilmaz möchte zwei neue Stellen im Support. Die Geschäftsführung will erst die Zahlen vom Dezember abwarten und dann im Februar entscheiden.",
    "Zum Schluss noch die IT: Der Umzug auf die neuen Server ist für den 14. März geplant. Am Wochenende davor gibt es keine Wartung und die alten Systeme bleiben bis Ende April als Backup bestehen.",
  ]

  /// Balanced (64 MB cache, standard 1-token) vs. Max Speed (Adaptive Prompt Lookup
  /// Speculative Decoding) across lowercase dictations, realistic ASR transcripts,
  /// and German→English translation.
  private func measurePromptLookup(_ directory: URL) async throws {
    let translateStyle = AIStyleCatalog.builtIns.first { $0.id == AIStyleCatalog.translateID }!
    let translateSystem = PolishPrompt.system(for: translateStyle, settings: PostProcessingSettings())
    let translateInputs = Array(Self.dictations.prefix(4))
    let variants: [(String, LocalLLMGenerationOptions)] = [
      ("Balanced (1-tok)", LocalLLMGenerationOptions(reusePromptPrefix: true, promptLookupDraftTokens: 0, lowMemoryMode: true)),
      ("Max + PLD (maxK=8)", LocalLLMGenerationOptions(reusePromptPrefix: true, promptLookupDraftTokens: 8, lowMemoryMode: false)),
      ("Max + PLD (maxK=10)", LocalLLMGenerationOptions(reusePromptPrefix: true, promptLookupDraftTokens: 10, lowMemoryMode: false)),
      ("Max + PLD (maxK=12)", LocalLLMGenerationOptions(reusePromptPrefix: true, promptLookupDraftTokens: 12, lowMemoryMode: false)),
    ]

    report += "### Balanced vs. Max Speed + Adaptive Prompt Lookup Decoding\n\n"
    report += "| Variant | Short (8) s | Speedup | Ident | Real ASR (4) s | Speedup | Ident | Acc/Rnd | Trans (4) s | Trans Δ | Peak MB | Short J | Real J |\n"
    report += "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|\n"

    var baseShortOutputs: [String] = []
    var baseRealOutputs: [String] = []
    var baseShortTime = 0.0
    var baseRealTime = 0.0
    var baseTransTime = 0.0

    for (index, (label, options)) in variants.enumerated() {
      let engine = LocalLLMEngine()
      try await engine.load(directory: directory)
      MLXMemoryControl.resetPeak()

      // Warm-up clean prompt & build prefix cache
      _ = try await engine.generate(system: cleanSystem, user: PolishPrompt.user("warm up"), maxTokens: 16, options: options)

      let (shortResult, shortEnergy) = try await EnergyProbe.measure { () async throws -> ([String], Double) in
        var outputs: [String] = []
        var total = 0.0
        for text in Self.dictations {
          let out = try await engine.generate(
            system: cleanSystem, user: PolishPrompt.user(text),
            maxTokens: PolishPrompt.maxTokens(for: text, factor: 1.0),
            stopSequences: PolishOutputSanitizer.generationStopSequences, options: options
          )
          outputs.append(out)
          total += await engine.lastStats?.totalSeconds ?? 0
        }
        return (outputs, total)
      }
      let (shortOut, shortTotal) = shortResult

      let (realResult, realEnergy) = try await EnergyProbe.measure { () async throws -> ([String], Double, Int, Int) in
        var outputs: [String] = []
        var total = 0.0
        var rounds = 0
        var accepted = 0
        for text in Self.realisticASR {
          let out = try await engine.generate(
            system: cleanSystem, user: PolishPrompt.user(text),
            maxTokens: PolishPrompt.maxTokens(for: text, factor: 1.0),
            stopSequences: PolishOutputSanitizer.generationStopSequences, options: options
          )
          outputs.append(out)
          if let st = await engine.lastStats {
            total += st.totalSeconds
            if let sp = st.speculative {
              rounds += sp.rounds
              accepted += sp.acceptedTokens
            }
          }
        }
        return (outputs, total, rounds, accepted)
      }
      let (realOut, realTotal, realRounds, realAccepted) = realResult

      // Warm-up translate prompt & build prefix cache
      _ = try await engine.generate(system: translateSystem, user: PolishPrompt.user("warm up"), maxTokens: 16, options: options)
      var transTotal = 0.0
      for text in translateInputs {
        _ = try await engine.generate(
          system: translateSystem, user: PolishPrompt.user(text),
          maxTokens: PolishPrompt.maxTokens(for: text, factor: 1.2),
          stopSequences: PolishOutputSanitizer.generationStopSequences, options: options
        )
        transTotal += await engine.lastStats?.totalSeconds ?? 0
      }

      let peakMB = Int(Double(MLXMemoryControl.peakBytes) / 1_048_576)
      if index == 0 {
        baseShortOutputs = shortOut
        baseRealOutputs = realOut
        baseShortTime = shortTotal
        baseRealTime = realTotal
        baseTransTime = transTotal
      }
      let shortIdent = zip(baseShortOutputs, shortOut).filter { $0 == $1 }.count
      let realIdent = zip(baseRealOutputs, realOut).filter { $0 == $1 }.count
      let shortSpd = baseShortTime / max(shortTotal, 1e-6)
      let realSpd = baseRealTime / max(realTotal, 1e-6)
      let transSpd = baseTransTime / max(transTotal, 1e-6)
      let accPerRnd = realRounds > 0 ? String(format: "%.2f", Double(realAccepted) / Double(realRounds)) : "–"

      report += "| \(label) | \(shortTotal.f2) | \(shortSpd.f2)× | \(shortIdent)/\(Self.dictations.count) | \(realTotal.f2) | \(realSpd.f2)× | \(realIdent)/\(Self.realisticASR.count) | \(accPerRnd) | \(transTotal.f2) | \(transSpd.f2)× | \(peakMB) | \(shortEnergy.totalJoulesText) | \(realEnergy.totalJoulesText) |\n"
      await engine.unload()
    }
    report += "\n"
  }
}

extension LLMAccelerationBenchmarkTests {
  /// Plain greedy decoding against the model's MTP drafter (`LOCAL_ASR_LLM_MTP_DRAFTER`,
  /// block 2–4), a smaller draft model with the same tokenizer (`LOCAL_ASR_LLM_DRAFT_MODEL`,
  /// 2–4 draft tokens) and the app's own path with and without prompt lookup, on realistic
  /// ASR texts and meeting paragraphs (Clean up, greedy, 200 tokens max).
  fileprivate func measureSpeculative(_ directory: URL) async throws {
    let env = ProcessInfo.processInfo.environment
    let engine = LocalLLMEngine()
    // LOCAL_ASR_LLM_VISION=1: vision-language build (Gemma 4 assistant drafters), as the app loads it with Acceleration on.
    try await engine.load(directory: directory, architecture: env["LOCAL_ASR_LLM_VISION"] == "1" ? .vision : .text)
    let users = (Self.realisticASR + Array(Self.paragraphs.prefix(4))).map { PolishPrompt.user($0) }
    var variants: [(String, LocalLLMEngine.SpeculativeVariant)] = [("library: plain greedy", .plain)]
    let blocks = (env["LOCAL_ASR_LLM_MTP_BLOCKS"] ?? "2,3,4").split(separator: ",").compactMap { Int($0) }
    if let drafter = env["LOCAL_ASR_LLM_MTP_DRAFTER"], !drafter.isEmpty {
      for block in blocks {
        variants.append(("library: MTP block \(block)", .mtp(drafterDirectory: URL(fileURLWithPath: drafter, isDirectory: true), blockSize: block)))
      }
    }
    if let draft = env["LOCAL_ASR_LLM_DRAFT_MODEL"], !draft.isEmpty {
      for tokens in [2, 3, 4] {
        variants.append(("library: draft model, \(tokens) tokens", .draftModel(directory: URL(fileURLWithPath: draft, isDirectory: true), draftTokens: tokens)))
      }
    }
    // LOCAL_ASR_LLM_STYLES_ONLY=1: only the app path per style (drafter gate).
    if env["LOCAL_ASR_LLM_STYLES_ONLY"] != "1" {
    report += "### Speculative decoding (\(users.count) texts, Clean up, greedy, 200 tokens max)\n\n"
    report += "| Variant | s | prefill tok/s | decode tok/s | accepted drafts | speedup | same output | J |\n|---|---:|---:|---:|---:|---:|---:|---:|\n"
    // Warm-up: kernels and caches for every path.
    _ = try await engine.benchmarkSpeculative(system: cleanSystem, users: [users[0]], maxTokens: 16, variant: .plain)
    var reference: LocalLLMEngine.DecodeMeasurement?
    for (label, variant) in variants {
      let run: LocalLLMEngine.DecodeMeasurement
      let energy: EnergyProbe.Reading
      do {
        _ = try await engine.benchmarkSpeculative(system: cleanSystem, users: [users[0]], maxTokens: 16, variant: variant)
        (run, energy) = try await EnergyProbe.measure {
          try await engine.benchmarkSpeculative(system: cleanSystem, users: users, maxTokens: 200, variant: variant)
        }
      } catch {
        report += "| \(label) | not supported: \(String(describing: error).prefix(120)) | | | | | | |\n"
        continue
      }
      if reference == nil {
        reference = run
        // Fixture texts only: the reference outputs for a manual quality check of new models.
        if env["LOCAL_ASR_LLM_DUMP_OUTPUTS"] == "1" {
          let dump = zip(users, run.outputs).map { "--- input\n\($0)\n--- output\n\($1)\n" }.joined(separator: "\n")
          try? dump.write(to: URL(fileURLWithPath: "/private/tmp/LocalASR-LLM/outputs.md"), atomically: true, encoding: .utf8)
        }
      }
      guard let reference else { continue }
      let same = zip(reference.outputs, run.outputs).filter { $0 == $1 }.count
      let prefill = Double(run.promptTokens) / max(run.promptSeconds, 1e-6)
      let decode = Double(run.generatedTokens) / max(run.decodeSeconds, 1e-6)
      let acceptance = run.proposedDraftTokens > 0 ? "\((Double(run.acceptedDraftTokens) / Double(run.proposedDraftTokens) * 100).f1) %" : "–"
      report += "| \(label) | \(run.seconds.f2) | \(prefill.f1) | \(decode.f1) | \(acceptance) | \((reference.seconds / max(run.seconds, 1e-6)).f2)× | \(same)/\(users.count) | \(energy.totalJoulesText) |\n"
    }
    // The app's own generation path (prompt cache on), 1-token decode and prompt lookup.
    for (label, draftTokens) in [("app: 1-token decode", 0), ("app: prompt lookup (10)", 10)] {
      let options = LocalLLMGenerationOptions(reusePromptPrefix: true, promptLookupDraftTokens: draftTokens, lowMemoryMode: false)
      _ = try await engine.generate(system: cleanSystem, user: users[0], maxTokens: 16, options: options)
      let (outputs, energy) = try await EnergyProbe.measure { () async throws -> [String] in
        var texts: [String] = []
        for user in users {
          texts.append(try await engine.generate(system: cleanSystem, user: user, maxTokens: 200, options: options))
        }
        return texts
      }
      let same = reference.map { ref in zip(ref.outputs, outputs).filter { $0 == $1 }.count } ?? 0
      let speedup = reference.map { $0.seconds / max(energy.seconds, 1e-6) } ?? 1
      report += "| \(label) | \(energy.seconds.f2) | – | – | – | \(speedup.f2)× | \(same)/\(users.count) | \(energy.totalJoulesText) |\n"
    }
    report += "\n"
    }

    // The app's path per style: as shipped (prompt lookup, off for translation) against the
    // loaded drafter (model card → Acceleration), which then takes precedence.
    if let drafter = env["LOCAL_ASR_LLM_MTP_DRAFTER"], !drafter.isEmpty {
      let block = blocks.last ?? 4
      let ids = [AIStyleCatalog.cleanID, AIStyleCatalog.emailID, AIStyleCatalog.messageID, AIStyleCatalog.keyFactsID, AIStyleCatalog.translateID]
      report += "### App path per style (\(users.count) texts, greedy, 200 tokens max, drafter block \(block))\n\n"
      report += "| Style | as shipped s | with drafter s | speedup | same output |\n|---|---:|---:|---:|---:|\n"
      for id in ids {
        let style = AIStyleCatalog.builtIns.first { $0.id == id }!
        let system = PolishPrompt.system(for: style, settings: PostProcessingSettings())
        let lookup = id == AIStyleCatalog.translateID ? 0 : 10
        func run(_ options: LocalLLMGenerationOptions) async throws -> ([String], Double) {
          _ = try await engine.generate(system: system, user: users[0], maxTokens: 16, options: options)
          let started = Date()
          var texts: [String] = []
          for user in users {
            texts.append(try await engine.generate(system: system, user: user, maxTokens: 200, options: options))
          }
          return (texts, Date().timeIntervalSince(started))
        }
        // As shipped = text build without drafter; with drafter = the build the app loads for it.
        try await engine.load(directory: directory, architecture: .text)
        try await engine.setDrafter(directory: nil)
        let (shipped, shippedSeconds) = try await run(LocalLLMGenerationOptions(promptLookupDraftTokens: lookup, lowMemoryMode: false))
        try await engine.load(directory: directory, architecture: env["LOCAL_ASR_LLM_VISION"] == "1" ? .vision : .text)
        try await engine.setDrafter(directory: URL(fileURLWithPath: drafter, isDirectory: true))
        let (drafted, draftedSeconds) = try await run(LocalLLMGenerationOptions(promptLookupDraftTokens: lookup, lowMemoryMode: false, drafterBlockSize: block))
        let same = zip(shipped, drafted).filter { $0 == $1 }.count
        // Fixture texts only: differing pairs go next to the report for a manual quality check.
        let differing = zip(shipped, drafted).filter { $0 != $1 }.map { "## \(style.name)\n--- as shipped\n\($0)\n--- with drafter\n\($1)\n" }
        if !differing.isEmpty {
          let url = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM/drafter-differences.md")
          let previous = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
          try? (previous + differing.joined(separator: "\n")).write(to: url, atomically: true, encoding: .utf8)
        }
        report += "| \(style.name) | \(shippedSeconds.f2) | \(draftedSeconds.f2) | \((shippedSeconds / max(draftedSeconds, 1e-6)).f2)× | \(same)/\(users.count) |\n"
      }
      try await engine.setDrafter(directory: nil)
      report += "\n"
    }
    await engine.unload()
  }
}

extension LLMAccelerationBenchmarkTests {
  /// Reasoning markers in the app path per style: thinking off (all texts) and on (two texts).
  /// Counts outputs with a reasoning block, cut-off blocks and empty answers after filtering.
  fileprivate func measureReasoning(_ directory: URL) async throws {
    let env = ProcessInfo.processInfo.environment
    let engine = LocalLLMEngine()
    try await engine.load(directory: directory)
    let users = (Self.realisticASR + Array(Self.paragraphs.prefix(4))).map { PolishPrompt.user($0) }
    let ids = [AIStyleCatalog.cleanID, AIStyleCatalog.emailID, AIStyleCatalog.messageID, AIStyleCatalog.keyFactsID, AIStyleCatalog.translateID]
    report += "### Reasoning markers (app path, greedy)\n\n| Thinking | Style | texts | with reasoning | cut off | empty after filter |\n|---|---|---:|---:|---:|---:|\n"
    for thinking in [false, true] {
      for id in ids {
        let style = AIStyleCatalog.builtIns.first { $0.id == id }!
        let system = PolishPrompt.system(for: style, settings: PostProcessingSettings())
        let inputs = thinking ? Array(users.prefix(2)) : users
        var found = 0, cut = 0, empty = 0
        for user in inputs {
          let raw = try await engine.generate(
            system: system, user: user, maxTokens: 200 + (thinking ? 800 : 0),
            stopSequences: PolishOutputSanitizer.generationStopSequences,
            options: LocalLLMGenerationOptions(promptLookupDraftTokens: 0, lowMemoryMode: false, thinking: thinking)
          )
          let result = PolishReasoning.strip(raw)
          // Fixture texts only: raw output for a manual look at reasoning formats.
          if env["LOCAL_ASR_LLM_DUMP_OUTPUTS"] == "1" {
            let url = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM/reasoning-raw.md")
            let previous = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try? (previous + "## \(style.name), thinking \(thinking)\n\(raw)\n\n").write(to: url, atomically: true, encoding: .utf8)
          }
          if result.found { found += 1 }
          if result.unclosed { cut += 1 }
          if PolishOutputSanitizer.clean(raw, input: user).isEmpty { empty += 1 }
        }
        report += "| \(thinking ? "on" : "off") | \(style.name) | \(inputs.count) | \(found) | \(cut) | \(empty) |\n"
      }
    }
    report += "\n"
    await engine.unload()
  }
}

private extension Array where Element == Double {
  var mean: Double { isEmpty ? 0 : reduce(0, +) / Double(count) }
}

private extension Double {
  var f1: String { String(format: "%.1f", self) }
  var f2: String { String(format: "%.2f", self) }
  var f3: String { String(format: "%.3f", self) }
}
