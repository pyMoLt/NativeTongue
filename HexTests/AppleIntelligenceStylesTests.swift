import Foundation
import FoundationModels
import HexCore
import LocalLLM
import XCTest

@testable import Hex

/// Every built-in style over short and long texts through the production pipeline, with Apple
/// Intelligence or a local model. Long-running; enabled with `LOCAL_ASR_APPLE_STYLES=1` or
/// `LOCAL_ASR_GEMMA_STYLES=1` and the texts in `LOCAL_ASR_APPLE_TEXTS` (a folder). Writes a
/// Markdown report next to the other smoke reports.
final class AppleIntelligenceStylesTests: XCTestCase {
  private var reportURL = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM/apple-styles.md")

  private func append(_ line: String) {
    let data = Data((line + "\n").utf8)
    if let handle = try? FileHandle(forWritingTo: reportURL) {
      handle.seekToEndOfFile(); handle.write(data); try? handle.close()
    } else {
      try? data.write(to: reportURL)
    }
  }

  @available(macOS 26.4, *)
  func testEveryStyleShortAndLong() async throws {
    let env = ProcessInfo.processInfo.environment
    guard env["LOCAL_ASR_APPLE_STYLES"] == "1", let folder = env["LOCAL_ASR_APPLE_TEXTS"] else { throw XCTSkip("set LOCAL_ASR_APPLE_STYLES=1") }
    guard AppleIntelligence.state().isAvailable else { throw XCTSkip("Apple Intelligence is not available") }
    try FileManager.default.createDirectory(at: reportURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: reportURL)
    func read(_ name: String) throws -> String { try String(contentsOfFile: folder + "/" + name, encoding: .utf8) }

    let short: [(String, String)] = [
      ("S1 DE Füllwörter", "also ähm ich wollte nur sagen dass das meeting morgen um zehn uhr nicht stattfindet sondern erst am donnerstag um 14 uhr"),
      ("S2 EN", "so um I just wanted to let you know that the delivery is delayed until next tuesday we still expect all twelve boxes and the invoice stays at 1,250 dollars"),
      ("S3 DE 130 Wörter", try read("dictations.txt")),
    ]
    let long: [(String, String)] = [
      ("L1 DE 610 Wörter", try read("dict600.txt")),
      ("L2 DE 1540 Wörter", try read("dict1500.txt")),
      ("L3 EN 1600 Wörter", try read("long-en-story.txt")),
    ]
    let meeting = ("L4 DE Meeting 3150 Wörter", try read("meeting30.txt"))

    let filtered = env["LOCAL_ASR_STYLES_FILTER"] != nil
    // Context and instruction sizes.
    let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
    let settings = PostProcessingSettings()
    append("# Apple Intelligence – alle Stile\n\nKontextgröße: \(model.contextSize) Tokens (Anweisung + Text + Antwort zusammen)\n")
    append("| Stil | volle Anweisung (Tokens) | kurze Anweisung |\n|---|---|---|")
    for style in AIStyleCatalog.builtIns where !filtered {
      let full = PolishPrompt.system(for: style, settings: settings, context: nil)
      let fullTokens = try await model.tokenCount(for: Instructions(full))
      let (short, plain) = AppleIntelligence.instruction(for: style, fallback: full)
      let shortTokens = plain ? String(try await model.tokenCount(for: Instructions(short))) : "–"
      append("| \(style.id) | \(fullTokens) | \(shortTokens) |")
    }

    // Old way (full instruction in the bracketed frame) against the short one for the clean-up styles.
    append("\n## Bereinigen: volle Anweisung gegen kurze\n")
    for id in [AIStyleCatalog.cleanID, AIStyleCatalog.cleanSentencesID] where !filtered {
      let style = AIStyleCatalog.builtIn(id: id)!
      let full = PolishPrompt.system(for: style, settings: settings, context: nil)
      for (name, text) in short.prefix(2) {
        let old = (try? await AppleIntelligence.respond(system: full, text: text, factor: style.outputFactor, retry: false, timeout: 60)) ?? "(Fehler)"
        let (shortInstruction, _) = AppleIntelligence.instruction(for: style, fallback: full)
        let new = (try? await AppleIntelligence.respond(system: shortInstruction, text: text, factor: style.outputFactor, retry: false, timeout: 60, plain: true)) ?? "(Fehler)"
        append("**\(id) · \(name)**\n- voll: \(old)\n- kurz: \(new)\n")
      }
    }

    var appleSettings = PostProcessingSettings()
    appleSettings.source = .appleIntelligence
    await runStyles(host: LLMHost(), modelID: AppleIntelligenceModel.id, settings: appleSettings, short: short, long: long, meeting: meeting)
  }

  /// Two custom styles as a user would write them, with Apple Intelligence: they run with their
  /// own instruction (no Apple-specific adjustment).
  func testCustomStylesWithApple() async throws {
    let env = ProcessInfo.processInfo.environment
    guard env["LOCAL_ASR_APPLE_STYLES"] == "1", let folder = env["LOCAL_ASR_APPLE_TEXTS"] else { throw XCTSkip("set LOCAL_ASR_APPLE_STYLES=1") }
    guard AppleIntelligence.state().isAvailable else { throw XCTSkip("Apple Intelligence is not available") }
    reportURL = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM/apple-custom-styles.md")
    try? FileManager.default.removeItem(at: reportURL)
    func custom(_ id: String, _ name: String, _ instruction: String, strictness: GuardStrictness) -> AIStyle {
      var style = AIStyleCatalog.clean
      style.id = id
      style.name = name
      style.instruction = instruction
      style.exampleInput = ""
      style.exampleOutput = ""
      style.strictness = strictness
      style.longTextForm = .whole
      return style
    }
    let styles = [
      custom("custom-points", "Drei Stichpunkte", "Fasse den Text in höchstens drei kurzen Stichpunkten zusammen. Behalte Zahlen und Namen.", strictness: .keyFacts),
      custom("custom-letter", "Brief in Sie-Form", "Formuliere den Text als höflichen Brief in der Sie-Form, mit Anrede und Grußformel. Erfinde nichts dazu.", strictness: .keyFacts),
    ]
    let texts: [(String, String)] = [
      ("S1 DE Füllwörter", "also ähm ich wollte nur sagen dass das meeting morgen um zehn uhr nicht stattfindet sondern erst am donnerstag um 14 uhr"),
      ("S2 EN", "so um I just wanted to let you know that the delivery is delayed until next tuesday we still expect all twelve boxes and the invoice stays at 1,250 dollars"),
      ("S3 DE 130 Wörter", try String(contentsOfFile: folder + "/dictations.txt", encoding: .utf8)),
    ]
    var settings = PostProcessingSettings()
    settings.source = .appleIntelligence
    let host = LLMHost()
    append("# Apple Intelligence – eigene Stile\n")
    for style in styles {
      for (name, text) in texts {
        let started = Date()
        let outcome = await host.polish(PolishRequest(text: text, style: style, modelID: AppleIntelligenceModel.id, settings: settings, purpose: .literalDictation),
                                        keepAIResultOnIssues: true, onText: nil)
        let state = outcome.notice ?? (outcome.failed ? "fehlgeschlagen" : (outcome.issues.isEmpty ? "ok" : "Prüfung: " + outcome.issues.map(\.kind.rawValue).joined(separator: ", ")))
        append("### \(style.name) · \(name)\n\(String(format: "%.1f", Date().timeIntervalSince(started))) s · \(state)\n\n```\n\(outcome.aiText ?? "(kein KI-Text)")\n```\n")
      }
    }
  }

  /// Shows the parts a long translation sends to Apple and the answer to the first one.
  func testTranslationPartsForApple() async throws {
    let env = ProcessInfo.processInfo.environment
    guard env["LOCAL_ASR_APPLE_STYLES"] == "1", let folder = env["LOCAL_ASR_APPLE_TEXTS"] else { throw XCTSkip("set LOCAL_ASR_APPLE_STYLES=1") }
    let text = try String(contentsOfFile: folder + "/dict600.txt", encoding: .utf8)
    let style = AIStyleCatalog.builtIn(id: AIStyleCatalog.translateID)!
    let plan = SplitPlan.make(text: text, form: style.longTextForm, contextWords: AppleIntelligence.maxWordsPerPart)
    let system = PolishPrompt.system(for: style, settings: PostProcessingSettings(), context: nil)
    var report = "maxWordsPerPart \(AppleIntelligence.maxWordsPerPart), split \(plan.isSplit), parts \(plan.chunks.map { $0.split(whereSeparator: \.isWhitespace).count })\n"
    report += "note: \(AppleIntelligence.languageNote(for: plan.chunks.first ?? text, translating: true))\n"
    let first = plan.chunks.first ?? text
    let answer = try await AppleIntelligence.respond(system: system, text: first, factor: style.outputFactor, retry: false, timeout: 120, translating: true)
    report += "answer: \(answer.prefix(300))\n"
    var settings = PostProcessingSettings()
    settings.source = .appleIntelligence
    let request = PolishRequest(text: first, style: style, modelID: AppleIntelligenceModel.id, settings: settings, purpose: .file)
    report += "issues: \(LLMHost.issues(of: answer, looped: false, request: request).map { "\($0.kind.rawValue) \($0.detail)" })\n"
    report += "full answer:\n\(answer)\n"
    try report.write(to: URL(fileURLWithPath: "/private/tmp/LocalASR-LLM/apple-translate-parts.txt"), atomically: true, encoding: .utf8)
  }

  /// Gemma 4 E4B with its drafter over the same styles and texts (lab models via
  /// `LOCAL_ASR_MODELS_DIR`), plus a check that the drafter does not change greedy output.
  func testGemmaE4BWithDrafter() async throws {
    let env = ProcessInfo.processInfo.environment
    guard env["LOCAL_ASR_GEMMA_STYLES"] == "1", let folder = env["LOCAL_ASR_APPLE_TEXTS"] else { throw XCTSkip("set LOCAL_ASR_GEMMA_STYLES=1") }
    let modelID = "gemma4-e4b-4bit"
    var settings = PostProcessingSettings()
    settings.acceleratedModels = [modelID]
    guard let descriptor = LLMModelCatalog.descriptor(id: modelID, settings: settings),
          LLMModelInstaller.isInstalled(repository: descriptor.repository, baseDirectory: LLMHost.baseDirectory)
    else { throw XCTSkip("Gemma 4 E4B is not installed") }
    try FileManager.default.createDirectory(at: reportURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    reportURL = URL(fileURLWithPath: "/private/tmp/LocalASR-LLM/gemma-e4b-styles.md")
    try? FileManager.default.removeItem(at: reportURL)
    func read(_ name: String) throws -> String { try String(contentsOfFile: folder + "/" + name, encoding: .utf8) }
    let short: [(String, String)] = [
      ("S1 DE Füllwörter", "also ähm ich wollte nur sagen dass das meeting morgen um zehn uhr nicht stattfindet sondern erst am donnerstag um 14 uhr"),
      ("S2 EN", "so um I just wanted to let you know that the delivery is delayed until next tuesday we still expect all twelve boxes and the invoice stays at 1,250 dollars"),
      ("S3 DE 130 Wörter", try read("dictations.txt")),
    ]
    let long: [(String, String)] = [("L1 DE 610 Wörter", try read("dict600.txt")), ("L3 EN 1600 Wörter", try read("long-en-story.txt"))]
    let meeting = ("L4 DE Meeting 3150 Wörter", try read("meeting30.txt"))
    append("# Gemma 4 E4B (4-bit) mit Drafter – alle Stile\n")

    // Drafter on and off must give the same greedy text.
    append("## Drafter an/aus (gleicher Text?)\n")
    let host = LLMHost()
    var plain = PostProcessingSettings()
    plain.acceleratedModels = []
    for id in [AIStyleCatalog.cleanID, AIStyleCatalog.keyFactsID, AIStyleCatalog.emailID] {
      let style = AIStyleCatalog.builtIn(id: id)!
      for (name, text) in short {
        var started = Date()
        let with = await host.polish(PolishRequest(text: text, style: style, modelID: modelID, settings: settings, purpose: .literalDictation), keepAIResultOnIssues: true, onText: nil)
        let withSeconds = Date().timeIntervalSince(started)
        started = Date()
        let without = await host.polish(PolishRequest(text: text, style: style, modelID: modelID, settings: plain, purpose: .literalDictation), keepAIResultOnIssues: true, onText: nil)
        let withoutSeconds = Date().timeIntervalSince(started)
        append("- \(id) · \(name): mit Drafter \(String(format: "%.1f", withSeconds)) s, ohne \(String(format: "%.1f", withoutSeconds)) s, gleicher Text: \(with.aiText == without.aiText)")
      }
    }
    append("")
    await runStyles(host: host, modelID: modelID, settings: settings, short: short, long: long, meeting: meeting)
    await host.unload()
  }

  private func runStyles(host: LLMHost, modelID: String, settings: PostProcessingSettings,
                         short: [(String, String)], long: [(String, String)], meeting: (String, String)) async {
    // `LOCAL_ASR_STYLES_FILTER`: only texts whose name starts with one of these (e.g. "S2,L1").
    let filter = ProcessInfo.processInfo.environment["LOCAL_ASR_STYLES_FILTER"]?.split(separator: ",").map(String.init)
    func wanted(_ name: String) -> Bool { filter.map { $0.contains { name.hasPrefix($0) } } ?? true }
    let short = short.filter { wanted($0.0) }
    let long = long.filter { wanted($0.0) }
    func run(_ style: AIStyle, _ name: String, _ text: String, purpose: PolishPurpose) async {
      var request = PolishRequest(text: text, style: style, modelID: modelID, settings: settings, purpose: purpose)
      request.timeoutSeconds = nil
      let started = Date()
      let outcome = await host.polish(request, keepAIResultOnIssues: true, onText: nil)
      let seconds = Date().timeIntervalSince(started)
      let words = text.split(whereSeparator: \.isWhitespace).count
      let outWords = (outcome.aiText ?? "").split(whereSeparator: \.isWhitespace).count
      let state = outcome.notice.map { "Hinweis: \($0)" } ?? (outcome.failed ? "fehlgeschlagen" : (outcome.issues.isEmpty ? "ok" : "Prüfung: " + outcome.issues.map { $0.kind.rawValue }.joined(separator: ", ")))
      append("### \(style.id) · \(name)\n\(String(format: "%.1f", seconds)) s · \(words) → \(outWords) Wörter · \(state)\n")
      let shown = (outcome.aiText ?? "(kein KI-Text)")
      append("```\n" + (shown.count > 900 ? String(shown.prefix(900)) + " …" : shown) + "\n```\n")
    }

    append("\n## Kurze Texte (Zeitlimit Normal)\n")
    for style in AIStyleCatalog.builtIns { for (name, text) in short { await run(style, name, text, purpose: .normalDictation) } }
    append("\n## Lange Texte (Zeitlimit Dateien)\n")
    for style in AIStyleCatalog.builtIns { for (name, text) in long { await run(style, name, text, purpose: .file) } }
    for id in [AIStyleCatalog.keyFactsID, AIStyleCatalog.meetingMinutesID, AIStyleCatalog.cleanID] where wanted(meeting.0) {
      await run(AIStyleCatalog.builtIn(id: id)!, meeting.0, meeting.1, purpose: .file)
    }
  }
}
