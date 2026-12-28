import Foundation
import HexCore
import LocalLLM
import XCTest
@testable import Hex

/// Runs a real local language model when one is available. Uses
/// `LOCAL_ASR_LLM_DIR`, `/private/tmp/LocalASR-LLM/dir` (a file containing a
/// path) or an LM Studio copy of Qwen3.5 4B; skipped otherwise.
final class LLMSmokeTests: XCTestCase {
  private func modelDirectory() throws -> URL {
    let candidates = [
      ProcessInfo.processInfo.environment["LOCAL_ASR_LLM_DIR"],
      (try? String(contentsOfFile: "/private/tmp/LocalASR-LLM/dir", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
      NSHomeDirectory() + "/.lmstudio/models/mlx-community/Qwen3.5-4B-MLX-4bit",
    ].compactMap { $0 }
    for path in candidates where FileManager.default.fileExists(atPath: path + "/config.json") {
      return URL(fileURLWithPath: path, isDirectory: true)
    }
    throw XCTSkip("No local MLX language model available")
  }

  func testCleanModeKeepsDoseAndFixesSpelling() async throws {
    let directory = try modelDirectory()
    let engine = LocalLLMEngine()
    let loadStart = Date()
    try await engine.load(directory: directory)
    let loadSeconds = Date().timeIntervalSince(loadStart)

    let input = "ähm der patient bekommt 2,5 mg rivaroxaban einmal täglich die kontrolle erfolgt in zwei wochen bitte schreibe groß a b c"
    let settings = PostProcessingSettings()
    let start = Date()
    let raw = try await engine.generate(
      system: PolishPrompt.system(for: AIStyleCatalog.clean, settings: settings),
      user: PolishPrompt.user(input),
      maxTokens: PolishPrompt.maxTokens(for: input, factor: AIStyleCatalog.clean.outputFactor),
      stopSequences: PolishOutputSanitizer.generationStopSequences
    )
    let seconds = Date().timeIntervalSince(start)
    let output = PolishOutputSanitizer.clean(raw, input: input)
    let issues = PolishGuard.check(original: input, result: output, strictness: .strict, lengthTolerancePercent: 25)
    let report = "model \(directory.lastPathComponent)\nload \(String(format: "%.1f", loadSeconds)) s, generate \(String(format: "%.1f", seconds)) s\nissues: \(issues.map(\.kind.rawValue))\noutput: \(output)\n"
    let reportDir = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM", isDirectory: true)
    try? FileManager.default.createDirectory(at: reportDir, withIntermediateDirectories: true)
    try? report.write(to: reportDir.appendingPathComponent("last-smoke.txt"), atomically: true, encoding: .utf8)

    XCTAssertFalse(output.isEmpty)
    XCTAssertTrue(output.contains("2,5 mg"), output)
    XCTAssertTrue(output.contains("Rivaroxaban"), output)
    XCTAssertFalse(output.contains("<think>"))
    await engine.unload()
  }

  func testCleanModeDistinguishesSpokenCommandsFromLiteralWords() async throws {
    let engine = LocalLLMEngine()
    try await engine.load(directory: modelDirectory())
    let input = "Befund Doppelpunkt keine Blutung Klammer auf links Klammer zu Punkt Das Wort Klammer steht im Bericht und soll als Wort stehen bleiben. Keine Änderung der Dosis von 2,5 mg Apixaban."
    let settings = PostProcessingSettings()
    let raw = try await engine.generate(
      system: PolishPrompt.system(for: AIStyleCatalog.clean, settings: settings),
      user: PolishPrompt.user(input),
      maxTokens: PolishPrompt.maxTokens(for: input, factor: AIStyleCatalog.clean.outputFactor),
      stopSequences: PolishOutputSanitizer.generationStopSequences
    )
    let output = PolishOutputSanitizer.clean(raw, input: input)
    let directory = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try output.write(to: directory.appendingPathComponent("spoken-command-smoke.txt"), atomically: true, encoding: .utf8)
    XCTAssertTrue(output.contains("Befund:"), output)
    XCTAssertTrue(output.contains("(links)"), output)
    XCTAssertTrue(output.contains("Wort Klammer"), output)
    XCTAssertTrue(output.contains("2,5 mg Apixaban"), output)
    XCTAssertTrue(output.contains("Keine Änderung"), output)
    await engine.unload()
  }

  func testInstalledAutomaticModelUsesProductionPolishPipeline() async throws {
    let settings = PostProcessingSettings()
    let modelID = "qwen35-2b-8bit"
    guard let descriptor = LLMModelCatalog.descriptor(id: modelID, settings: settings),
          LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: LLMHost.baseDirectory)
    else { throw XCTSkip("App's Qwen 2B model is not installed") }
    let host = LLMHost()
    let input = "Befund Doppelpunkt keine Blutung Klammer auf links Klammer zu Punkt Das Wort Klammer steht im Bericht. Keine Änderung der Dosis von 2,5 mg Apixaban."
    let outcome = await host.polish(
      PolishRequest(text: input, style: AIStyleCatalog.clean, modelID: modelID, settings: settings,
                    protectedTerms: ["Apixaban"]),
      keepAIResultOnIssues: false, onText: nil
    )
    let directory = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try ("output: \(outcome.text)\nAI: \(outcome.aiText ?? "-")\nissues: \(outcome.issues)\n")
      .write(to: directory.appendingPathComponent("app-2b-polish.txt"), atomically: true, encoding: .utf8)
    XCTAssertFalse(outcome.failed, outcome.text)
    XCTAssertTrue(outcome.text.contains("Befund:"), outcome.text)
    XCTAssertTrue(outcome.text.contains("(links)"), outcome.text)
    XCTAssertTrue(outcome.text.contains("Wort Klammer"), outcome.text)
    XCTAssertTrue(outcome.text.contains("2,5 mg Apixaban"), outcome.text)
    XCTAssertTrue(outcome.text.contains("Keine Änderung"), outcome.text)
    await host.unload()
  }

  /// A long meeting through the production pipeline: key facts collect points from every part,
  /// minutes merge their headings under one summary.
  func testLongMeetingIsSplitIntoPointsAndHeadings() async throws {
    var settings = PostProcessingSettings()
    settings.retry.files = true
    let modelID = "qwen35-2b-8bit"
    guard let descriptor = LLMModelCatalog.descriptor(id: modelID, settings: settings),
          LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: LLMHost.baseDirectory)
    else { throw XCTSkip("App's Qwen 2B model is not installed") }
    let topics = ["Serverumzug", "Budget", "Schulung", "Webseite", "Datenbank", "Urlaubsplanung", "Druckerkauf", "Sicherheitsaudit",
                  "Kundentermin", "Messestand", "Newsletter", "Lieferant"]
    var paragraphs: [String] = []
    for (index, topic) in topics.enumerated() {
      paragraphs.append("""
      Anna: Kommen wir zum Thema \(topic). Wir haben letzte Woche lange darüber gesprochen und die Lage ist inzwischen klarer. \
      Ben: Ja, ich habe die Zahlen noch einmal geprüft und mit dem Team abgestimmt. Es gibt zwei Möglichkeiten, aber eine ist deutlich günstiger. \
      Anna: Dann entscheiden wir uns beim Thema \(topic) für die günstigere Möglichkeit. Ben kümmert sich bis zum \(index + 3). März darum. \
      Ben: Einverstanden. Offen ist beim Thema \(topic) nur noch, wer die Abnahme macht. Das klären wir beim nächsten Treffen.
      """)
    }
    let input = paragraphs.joined(separator: "\n\n")
    let host = LLMHost()
    let directory = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let keyFacts = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.keyFactsID))
    let facts = await host.polish(PolishRequest(text: input, style: keyFacts, modelID: modelID, settings: settings, purpose: .file),
                                  keepAIResultOnIssues: true, onText: nil)
    try ("key facts:\n\(facts.text)\nissues: \(facts.issues)\n").write(to: directory.appendingPathComponent("app-2b-long-key-facts.txt"), atomically: true, encoding: .utf8)
    XCTAssertFalse(facts.failed)
    XCTAssertTrue(facts.text.contains("Serverumzug"), facts.text)
    XCTAssertTrue(facts.text.contains("Lieferant"), facts.text)

    let minutesStyle = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.meetingMinutesID))
    let minutes = await host.polish(PolishRequest(text: input, style: minutesStyle, modelID: modelID, settings: settings, purpose: .file),
                                    keepAIResultOnIssues: true, onText: nil)
    try ("minutes:\n\(minutes.text)\nissues: \(minutes.issues)\n").write(to: directory.appendingPathComponent("app-2b-long-minutes.txt"), atomically: true, encoding: .utf8)
    XCTAssertFalse(minutes.failed)
    XCTAssertEqual(minutes.text.components(separatedBy: "## Zusammenfassung").count, 2, minutes.text)
    XCTAssertEqual(minutes.text.components(separatedBy: "## Entscheidungen").count, 2, minutes.text)
    XCTAssertTrue(minutes.text.contains("Serverumzug") && minutes.text.contains("Lieferant"), minutes.text)
    await host.unload()
  }

  /// The server path with a real local server (oMLX, LM Studio …): a long meeting as key facts,
  /// one section after another and with Batching. Needs LOCAL_ASR_ENDPOINT_ADDRESS,
  /// LOCAL_ASR_ENDPOINT_MODEL and, if the server asks for one, LOCAL_ASR_ENDPOINT_KEY.
  func testServerBatchingWithALocalServer() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let address = env["LOCAL_ASR_ENDPOINT_ADDRESS"], let model = env["LOCAL_ASR_ENDPOINT_MODEL"] else {
      throw XCTSkip("No local server configured")
    }
    var settings = PostProcessingSettings()
    settings.source = .server
    var profile = EndpointProfile(preset: .omlx, address: address, model: model, timeoutSeconds: 120)
    profile.apiKey = env["LOCAL_ASR_ENDPOINT_KEY"] ?? ""
    settings.endpoint.profiles = [profile]
    settings.endpoint.activeProfileID = profile.id
    let topics = ["Serverumzug", "Budget", "Schulung", "Webseite", "Datenbank", "Urlaubsplanung", "Druckerkauf", "Sicherheitsaudit",
                  "Kundentermin", "Messestand", "Newsletter", "Lieferant"]
    // Two rounds of topics: long enough for several sections.
    let input = (topics.map { "Vorbesprechung \($0)" } + topics).enumerated().map { index, topic in
      "Anna: Kommen wir zum Thema \(topic). Ben hat die Zahlen geprüft, es gibt zwei Möglichkeiten und eine ist deutlich günstiger. "
        + "Wir entscheiden uns beim Thema \(topic) für die günstigere Möglichkeit, Ben kümmert sich bis zum \(index % 28 + 1). März darum. "
        + "Ben: Einverstanden. Offen ist beim Thema \(topic) nur noch, wer die Abnahme macht; das klären wir beim nächsten Treffen."
    }.joined(separator: "\n\n")
    let keyFacts = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.keyFactsID))
    let host = LLMHost()
    var report = ""
    for batching in [false, true] {
      settings.endpoint.active.batching = batching
      let started = Date()
      let outcome = await host.polish(
        PolishRequest(text: input, style: keyFacts, modelID: LLMModelCatalog.endpointModelID, settings: settings, purpose: .file),
        keepAIResultOnIssues: true, onText: nil
      )
      let seconds = Date().timeIntervalSince(started)
      report += "batching \(batching): \(String(format: "%.1f", seconds)) s, issues \(outcome.issues.map(\.kind.rawValue))\n\(outcome.text)\n\n"
      XCTAssertFalse(outcome.failed, outcome.text)
      XCTAssertTrue(outcome.text.contains("Serverumzug") && outcome.text.contains("Lieferant"), outcome.text)
      XCTAssertLessThan(outcome.text.range(of: "Serverumzug")!.lowerBound, outcome.text.range(of: "Lieferant")!.lowerBound)
    }
    let directory = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try report.write(to: directory.appendingPathComponent("server-batching.txt"), atomically: true, encoding: .utf8)
  }

  /// Apple Intelligence through the production pipeline, when the on-device model is available:
  /// a short clean-up and a long meeting as key facts (split into parts that fit the context).
  func testAppleIntelligenceSource() async throws {
    guard AppleIntelligence.state().isAvailable else { throw XCTSkip("Apple Intelligence is not available") }
    var settings = PostProcessingSettings()
    settings.source = .appleIntelligence
    settings.retry.files = true
    let host = LLMHost()
    let directory = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var report = ""

    let short = "also ähm ich wollte nur sagen dass das meeting morgen um zehn uhr nicht stattfindet sondern erst am donnerstag um 14 uhr"
    var started = Date()
    let clean = await host.polish(
      PolishRequest(text: short, style: AIStyleCatalog.clean, modelID: AppleIntelligenceModel.id, settings: settings),
      keepAIResultOnIssues: true, onText: nil
    )
    report += "clean \(String(format: "%.1f", Date().timeIntervalSince(started))) s, failed \(clean.failed), issues \(clean.issues.map(\.kind.rawValue))\n\(clean.aiText ?? "-")\n\n"
    XCTAssertFalse(clean.failed)
    XCTAssertTrue((clean.aiText ?? "").contains("14"), clean.aiText ?? "")

    let topics = ["Serverumzug", "Budget", "Schulung", "Webseite", "Datenbank", "Urlaubsplanung", "Druckerkauf", "Sicherheitsaudit",
                  "Kundentermin", "Messestand", "Newsletter", "Lieferant"]
    let meeting = topics.enumerated().map { index, topic in
      "Anna: Kommen wir zum Thema \(topic). Ben hat die Zahlen geprüft, es gibt zwei Möglichkeiten und eine ist deutlich günstiger. "
        + "Wir entscheiden uns beim Thema \(topic) für die günstigere Möglichkeit, Ben kümmert sich bis zum \(index + 3). März darum. "
        + "Ben: Einverstanden. Offen ist beim Thema \(topic) nur noch, wer die Abnahme macht; das klären wir beim nächsten Treffen."
    }.joined(separator: "\n\n")
    let keyFacts = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.keyFactsID))
    started = Date()
    let facts = await host.polish(
      PolishRequest(text: meeting, style: keyFacts, modelID: AppleIntelligenceModel.id, settings: settings, purpose: .file),
      keepAIResultOnIssues: true, onText: nil
    )
    report += "key facts \(String(format: "%.1f", Date().timeIntervalSince(started))) s, failed \(facts.failed), issues \(facts.issues.map(\.kind.rawValue)), notice \(facts.notice ?? "-")\n\(facts.text)\n"
    try report.write(to: directory.appendingPathComponent("apple-intelligence.txt"), atomically: true, encoding: .utf8)
    XCTAssertFalse(facts.failed, facts.notice ?? facts.text)
    XCTAssertTrue(facts.text.contains("Serverumzug") && facts.text.contains("Lieferant"), facts.text)
  }

  func testConciseDefaultPreservesEverydayTextAndCodeSwitching() async throws {
    let settings = PostProcessingSettings()
    let modelID = "qwen35-2b-8bit"
    guard let descriptor = LLMModelCatalog.descriptor(id: modelID, settings: settings),
          LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: LLMHost.baseDirectory)
    else { throw XCTSkip("App's Qwen 2B model is not installed") }
    let host = LLMHost()
    let ordinary = "ähm morgen treffen wir uns um 10 Uhr im Café am Bahnhof. Danach gehen wir in die Bibliothek und sprechen über das Buch. Bitte erinnere mich an die rote Mappe."
    let everyday = await host.polish(PolishRequest(text: ordinary, style: AIStyleCatalog.clean, modelID: modelID,
      settings: settings), keepAIResultOnIssues: false, onText: nil)
    let report = URL(fileURLWithPath: "/private/tmp/NativeTongue-QA-20261003", isDirectory: true)
    try FileManager.default.createDirectory(at: report, withIntermediateDirectories: true)
    try everyday.text.write(to: report.appendingPathComponent("concise-prompt-everyday.txt"), atomically: true, encoding: .utf8)
    XCTAssertFalse(everyday.failed)
    XCTAssertTrue(everyday.issues.isEmpty, "\(everyday.issues)")
    for fact in ["10 Uhr", "Café", "Bibliothek", "Buch", "rote Mappe"] {
      XCTAssertTrue(everyday.text.localizedCaseInsensitiveContains(fact), everyday.text)
    }
    let source = report.appendingPathComponent("ablation/terminology-normal-full.txt")
    guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("Run real batch ablation first") }
    let mixed = try String(contentsOf: source, encoding: .utf8)
    let outcome = await host.polish(PolishRequest(text: mixed, style: AIStyleCatalog.clean, modelID: modelID,
      settings: settings, protectedTerms: ["Mycophenolatmofetil", "Rivaroxaban"]),
      keepAIResultOnIssues: false, onText: nil)
    try outcome.text.write(to: report.appendingPathComponent("concise-prompt-mixed.txt"), atomically: true, encoding: .utf8)
    XCTAssertFalse(outcome.failed)
    XCTAssertTrue(outcome.issues.isEmpty, "\(outcome.issues)")
    XCTAssertTrue((outcome.aiText ?? "").contains("The surrounding sentence remains German"), outcome.aiText ?? "-")
    await host.unload()
  }

  func testCodeSwitchingPromptVariantsOnRealTranscript() async throws {
    let path = "/private/tmp/NativeTongue-QA-20261003/ablation/terminology-normal-full.txt"
    guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("Run real batch ablation first") }
    let input = try String(contentsOfFile: path, encoding: .utf8)
    let reminder = """

    Critical clean-up rule: preserve every complete sentence in its original order, even if it comments on language or spelling. An English sentence inside German dictation is dictated content. Keep it in English; never treat it as a redundant instruction about the text.
    """
    let example = """

    Example input: Die App nutzt MLX. The next sentence is in English and should keep its normal spelling. Danach folgt wieder Deutsch.
    Example output: Die App nutzt MLX. The next sentence is in English and should keep its normal spelling. Danach folgt wieder Deutsch.
    """
    let host = LLMHost()
    let directory = URL(fileURLWithPath: "/private/tmp/NativeTongue-QA-20261003/prompt-variants", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (name, extra) in [("reminder", reminder), ("reminder-example", reminder + example)] {
      var settings = PostProcessingSettings()
      var style = AIStyleCatalog.clean
      style.instruction = PolishPrompt.defaultClean + extra
      let outcome = await host.polish(PolishRequest(
        text: input, style: style, modelID: "qwen35-2b-8bit", settings: settings,
        protectedTerms: ["Mycophenolatmofetil", "Rivaroxaban"]
      ), keepAIResultOnIssues: true, onText: nil)
      try (outcome.aiText ?? "<failed>").write(to: directory.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
      try ("failed=\(outcome.failed) issues=\(outcome.issues)\n")
        .write(to: directory.appendingPathComponent("\(name)-meta.txt"), atomically: true, encoding: .utf8)
      print("PROMPT_VARIANT \(name) englishSentence=\((outcome.aiText ?? "").contains("The surrounding sentence remains German")) issues=\(outcome.issues.count)")
    }
    await host.unload()
  }

  func testSpokenCommandPromptVariantsOnRealNormalTranscript() async throws {
    let path = "/private/tmp/NativeTongue-QA-20261003/ablation/commands-normal-parakeet-full.txt"
    guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("Run Parakeet normal ablation first") }
    let input = try String(contentsOfFile: path, encoding: .utf8)
    let reminder = """

    Review every remaining spoken punctuation word before replying. If the speaker meant formatting, replace the entire word or phrase with its mark and remove nearby ASR punctuation echoes: "Punkt" → ., "Doppelpunkt" → :, "Semikolon" → ;, "Klammer auf" → (, "Klammer zu" → ), "Bindestrich" → -, "Fragezeichen" → ?, "Neuer Absatz" → a blank line, "Neue Zeile" → a line break. A previous ASR period or comma beside a formatting command is not a reason to leave the command as a word. Preserve literal discussion such as "das Wort Klammer".
    """
    let example = """

    Example input: Bericht. Punkt. Neuer Absatz. Befund Doppelpunkt stabil, sonst gut Punkt. Neue Zeile, Hinweis Klammer auf, links Bindestrich rechts, Klammer zu, Fragezeichen.
    Example output: Bericht.

    Befund: stabil, sonst gut.
    Hinweis (links-rechts)?
    """
    let host = LLMHost()
    let directory = URL(fileURLWithPath: "/private/tmp/NativeTongue-QA-20261003/command-prompt-variants", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (name, extra) in [("reminder", reminder), ("reminder-example", reminder + example)] {
      var settings = PostProcessingSettings()
      var style = AIStyleCatalog.clean
      style.instruction = PolishPrompt.defaultClean + extra
      let outcome = await host.polish(PolishRequest(text: input, style: style,
        modelID: "qwen35-2b-8bit", settings: settings), keepAIResultOnIssues: true, onText: nil)
      try (outcome.aiText ?? "<failed>").write(to: directory.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
      try ("failed=\(outcome.failed) issues=\(outcome.issues)\n")
        .write(to: directory.appendingPathComponent("\(name)-meta.txt"), atomically: true, encoding: .utf8)
    }
    await host.unload()
  }

  func testExistingCommandRendererOnNoisyNormalTranscript() throws {
    let path = "/private/tmp/NativeTongue-QA-20261003/ablation/commands-normal-parakeet-full.txt"
    guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("Run Parakeet normal ablation first") }
    let input = try String(contentsOfFile: path, encoding: .utf8)
    var processor = StreamingTextProcessor(options: .init(keepPunctuation: true, commands: .all))
    let output = processor.push(input + " ") + processor.flush()
    let directory = URL(fileURLWithPath: "/private/tmp/NativeTongue-QA-20261003/command-prompt-variants", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try output.write(to: directory.appendingPathComponent("deterministic-renderer.txt"), atomically: true, encoding: .utf8)
    var negative = StreamingTextProcessor(options: .init(keepPunctuation: true, commands: .all))
    let literal = negative.push("Das Wort Doppelpunkt soll hier als Wort stehen bleiben. ") + negative.flush()
    try literal.write(to: directory.appendingPathComponent("deterministic-literal-control.txt"), atomically: true, encoding: .utf8)
  }

  /// The kept system-prompt prefix gives the same text as a cold run,
  /// is reused across dictations and disappears with unload or when turned off.
  func testPromptPrefixCacheMatchesColdRunAndIsReleased() async throws {
    let engine = LocalLLMEngine()
    try await engine.load(directory: modelDirectory())
    let system = PolishPrompt.system(for: AIStyleCatalog.clean, settings: PostProcessingSettings())
    let inputs = ["die dosis von ribaroxaban bleibt bei 20 mg", "kannst du mir sagen wie spät es ist", "es gibt keinen hinweis auf eine blutung"]
    var cold: [String] = []
    for text in inputs {
      cold.append(try await engine.generate(system: system, user: PolishPrompt.user(text), maxTokens: 64,
                                            stopSequences: PolishOutputSanitizer.generationStopSequences,
                                            options: .init(reusePromptPrefix: false)))
    }
    let keptWhenOff = await engine.keptPrefixTokenCount
    XCTAssertEqual(keptWhenOff, 0)
    var cached: [String] = []
    var reused: [Int] = []
    for text in inputs {
      cached.append(try await engine.generate(system: system, user: PolishPrompt.user(text), maxTokens: 64,
                                              stopSequences: PolishOutputSanitizer.generationStopSequences))
      reused.append(await engine.lastStats?.reusedPromptTokens ?? 0)
    }
    XCTAssertEqual(cached, cold)
    XCTAssertTrue(reused.allSatisfy { $0 > 100 }, "reused \(reused)")
    let kept = await engine.keptPrefixTokenCount
    XCTAssertEqual(kept, reused.last)
    // Only the fixed prompt is kept, and it stays small.
    let bytes = await engine.keptPrefixBytes
    XCTAssertGreaterThan(bytes, 0)
    XCTAssertLessThanOrEqual(bytes, LocalLLMEngine.maxPrefixBytes)
    try? "prefix tokens \(kept), bytes \(bytes)\n".write(toFile: "/private/tmp/LocalASR-LLM/prefix-cache-size.txt", atomically: true, encoding: .utf8)
    // A different style rebuilds the prefix instead of reusing the wrong one.
    let rewrite = PolishPrompt.system(for: AIStyleCatalog.task, settings: PostProcessingSettings())
    _ = try await engine.generate(system: rewrite, user: PolishPrompt.user(inputs[0]), maxTokens: 32)
    let keptAfterSwitch = await engine.keptPrefixTokenCount
    XCTAssertNotEqual(keptAfterSwitch, kept)
    await engine.unload()
    let keptAfterUnload = await engine.keptPrefixTokenCount
    let bytesAfterUnload = await engine.keptPrefixBytes
    XCTAssertEqual(keptAfterUnload, 0)
    XCTAssertEqual(bytesAfterUnload, 0)
  }

  /// Max-speed Prompt Lookup Decoding produces the exact same output as Balanced
  /// 1-token decoding on realistic ASR transcripts while accepting drafted tokens.
  func testPromptLookupMatchesStandardDecode() async throws {
    let settings = PostProcessingSettings()
    let descriptor = LLMModelCatalog.descriptor(id: "qwen35-4b-4bit", settings: settings)
      ?? LLMModelCatalog.descriptor(id: "qwen35-2b-8bit", settings: settings)
    guard let descriptor,
          LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: LLMHost.baseDirectory)
    else { throw XCTSkip("No app Qwen3.5 LLM installed") }
    let directory = LLMModelInstaller.localDirectory(repository: descriptor.repository, baseDirectory: LLMHost.baseDirectory)
    let engine = LocalLLMEngine()
    try await engine.load(directory: directory)
    let system = PolishPrompt.system(for: AIStyleCatalog.clean, settings: settings)
    let input = "Also wir haben heute die Quartalszahlen besprochen. Der Umsatz liegt bei 2,4 Millionen Euro und damit etwa acht Prozent über dem Vorjahr. Die Kosten sind aber auch gestiegen vor allem bei der Logistik."
    let balanced = try await engine.generate(
      system: system,
      user: PolishPrompt.user(input),
      maxTokens: PolishPrompt.maxTokens(for: input, factor: 1.0),
      stopSequences: PolishOutputSanitizer.generationStopSequences,
      options: LocalLLMGenerationOptions(reusePromptPrefix: true, promptLookupDraftTokens: 0, lowMemoryMode: true)
    )
    let maxSpeed = try await engine.generate(
      system: system,
      user: PolishPrompt.user(input),
      maxTokens: PolishPrompt.maxTokens(for: input, factor: 1.0),
      stopSequences: PolishOutputSanitizer.generationStopSequences,
      options: LocalLLMGenerationOptions(reusePromptPrefix: true, promptLookupDraftTokens: 10, lowMemoryMode: false)
    )
    let stats = await engine.lastStats
    XCTAssertEqual(maxSpeed, balanced)
    XCTAssertGreaterThan(stats?.speculative?.acceptedTokens ?? 0, 10)
    await engine.unload()
  }
}
