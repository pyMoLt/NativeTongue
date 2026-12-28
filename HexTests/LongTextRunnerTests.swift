import ComposableArchitecture
import HexCore
import XCTest

@testable import Hex

/// The section runner of AI post-processing, with a scripted writer instead of a model.
final class LongTextRunnerTests: XCTestCase {
  /// Records the jobs and answers from a script (input → answers per attempt).
  private final class ScriptedWriter: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var jobs: [LLMHost.SectionJob] = []
    var answer: (_ job: LLMHost.SectionJob, _ attempt: Int) -> String = { job, _ in job.input }

    var write: LLMHost.SectionWriter {
      { [self] job, onText in
        lock.lock()
        let attempt = jobs.filter { $0.input == job.input && $0.system == job.system }.count
        jobs.append(job)
        lock.unlock()
        let text = answer(job, attempt)
        onText(text)
        return (text, false)
      }
    }

    func calls(_ input: String) -> Int { jobs.filter { $0.input == input }.count }
  }

  private func longText(paragraphs: Int = 8) -> String {
    (0 ..< paragraphs).map { p in
      (0 ..< 10).map { s in "Im Absatz \(p) steht Satz \(s) mit zehn Wörtern und der Zahl \(p * 10 + s)." }.joined(separator: " ")
    }.joined(separator: "\n\n")
  }

  private func request(_ text: String, style: AIStyle, purpose: PolishPurpose, retry: Bool) -> PolishRequest {
    var settings = PostProcessingSettings()
    settings.retry.normalDictation = retry
    settings.retry.literalDictation = retry
    return PolishRequest(text: text, style: style, modelID: "qwen3.5-2b", settings: settings, purpose: purpose)
  }

  func testOnlyTheFailedSectionIsWrittenAgain() async throws {
    let text = longText()
    let req = request(text, style: AIStyleCatalog.clean, purpose: .normalDictation, retry: true)
    let plan = LLMHost.plan(for: req)
    XCTAssertGreaterThan(plan.chunks.count, 2)
    let writer = ScriptedWriter()
    let failing = plan.chunks[1]
    writer.answer = { job, attempt in job.input == failing && attempt == 0 ? "" : job.input }
    let result = try await LLMHost.run(req, plan: plan, keepAIResultOnIssues: false, timeout: 60, write: writer.write, onText: nil)
    XCTAssertEqual(result.issues, [])
    XCTAssertEqual(result.text, text)
    XCTAssertEqual(writer.calls(failing), 2)
    XCTAssertEqual(writer.calls(plan.chunks[0]), 1)
    XCTAssertEqual(writer.jobs.filter(\.retry).count, 1)
  }

  func testNormalDictationKeepsTheIssuesSoTheOriginalIsInserted() async throws {
    let text = longText()
    let req = request(text, style: AIStyleCatalog.clean, purpose: .normalDictation, retry: false)
    let plan = LLMHost.plan(for: req)
    let writer = ScriptedWriter()
    let failing = plan.chunks[0]
    writer.answer = { job, _ in job.input == failing ? "" : job.input }
    let result = try await LLMHost.run(req, plan: plan, keepAIResultOnIssues: false, timeout: 60, write: writer.write, onText: nil)
    XCTAssertFalse(result.issues.isEmpty)
    XCTAssertEqual(writer.jobs.filter(\.retry).count, 0)
  }

  func testVisibleRewritesReplaceAFailedSectionWithItsOriginal() async throws {
    let text = longText()
    let req = request(text, style: AIStyleCatalog.clean, purpose: .literalDictation, retry: false)
    let plan = LLMHost.plan(for: req)
    let writer = ScriptedWriter()
    let failing = plan.chunks[1]
    writer.answer = { job, _ in job.input == failing ? "" : job.input.uppercased() }
    let result = try await LLMHost.run(req, plan: plan, keepAIResultOnIssues: true, timeout: 60, write: writer.write, onText: nil)
    XCTAssertTrue(result.text.contains(failing))
    XCTAssertTrue(result.text.contains(plan.chunks[0].uppercased()))
    XCTAssertTrue(result.issues.contains { $0.kind == .empty })
  }

  func testVisiblePointsMarkAFailedSectionInsteadOfDroppingIt() async throws {
    let text = longText(paragraphs: 14)
    let keyFacts = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.keyFactsID))
    let req = request(text, style: keyFacts, purpose: .file, retry: false)
    let plan = LLMHost.plan(for: req)
    XCTAssertEqual(plan.form, .points)
    XCTAssertGreaterThan(plan.chunks.count, 1)
    let writer = ScriptedWriter()
    let failing = plan.chunks[0]
    writer.answer = { job, _ in
      job.input == failing ? "" : "- Punkt aus \(job.input.prefix(14))\n- Zweiter Punkt mit mehreren Wörtern zum Inhalt\n- Dritter Punkt mit noch mehr Wörtern zum Inhalt des Abschnitts"
    }
    let result = try await LLMHost.run(req, plan: plan, keepAIResultOnIssues: true, timeout: 60, write: writer.write, onText: nil)
    XCTAssertTrue(result.text.hasPrefix(String(localized: "⚠︎ Section \(1) failed:")))
    // Points are collected line by line, so the raw text keeps its lines but not its blank lines.
    for line in failing.components(separatedBy: .newlines) where !line.isEmpty {
      XCTAssertTrue(result.text.contains(line))
    }
    XCTAssertEqual(result.text.components(separatedBy: "⚠︎").count, 2)
  }

  func testSplitMinutesGetOneSummaryFromTheMergedPoints() async throws {
    let text = longText(paragraphs: 14)
    let minutes = try XCTUnwrap(AIStyleCatalog.builtIn(id: AIStyleCatalog.meetingMinutesID))
    let req = request(text, style: minutes, purpose: .file, retry: false)
    let plan = LLMHost.plan(for: req)
    XCTAssertGreaterThan(plan.chunks.count, 1)
    let writer = ScriptedWriter()
    writer.answer = { job, _ in
      if job.system == PolishPrompt.minutesSummary { return "Das Team hat zwei Dinge entschieden." }
      return "## Zusammenfassung\nDieser Teil der Besprechung ging um mehrere Themen.\n\n## Entscheidungen\n- Entscheidung aus \(job.input.prefix(12))\n- Eine weitere Entscheidung mit mehreren Wörtern zum Inhalt"
    }
    let result = try await LLMHost.run(req, plan: plan, keepAIResultOnIssues: true, timeout: 60, write: writer.write, onText: nil)
    XCTAssertEqual(writer.jobs.filter { $0.system == PolishPrompt.minutesSummary }.count, 1)
    XCTAssertTrue(result.text.hasPrefix("## Zusammenfassung\nDas Team hat zwei Dinge entschieden.\n\n## Entscheidungen\n"))
    XCTAssertEqual(result.text.components(separatedBy: "## Entscheidungen").count, 2)
  }

  func testShortTextsAreOnePassWithOneWholeRetry() async throws {
    let text = "Das ist ein kurzer Text mit der Zahl 42 und noch ein paar Wörtern."
    let req = request(text, style: AIStyleCatalog.clean, purpose: .literalDictation, retry: true)
    let plan = LLMHost.plan(for: req)
    XCTAssertFalse(plan.isSplit)
    let writer = ScriptedWriter()
    writer.answer = { job, attempt in attempt == 0 ? "Das ist ein kurzer Text mit der Zahl 41." : job.input }
    let result = try await LLMHost.run(req, plan: plan, keepAIResultOnIssues: true, timeout: 60, write: writer.write, onText: nil)
    XCTAssertEqual(result.text, text)
    XCTAssertEqual(result.issues, [])
    XCTAssertEqual(writer.jobs.count, 2)
  }

  func testServerBatchingWritesSectionsTogetherAndKeepsTheirOrder() async throws {
    let text = longText(paragraphs: 20)
    let req = request(text, style: AIStyleCatalog.clean, purpose: .file, retry: false)
    let plan = LLMHost.plan(for: req)
    XCTAssertGreaterThan(plan.chunks.count, 4)
    final class Counter: @unchecked Sendable {
      let lock = NSLock()
      var running = 0
      var peak = 0
      func enter() { lock.lock(); running += 1; peak = max(peak, running); lock.unlock() }
      func leave() { lock.lock(); running -= 1; lock.unlock() }
    }
    let counter = Counter()
    let write: LLMHost.SectionWriter = { job, _ in
      counter.enter()
      // Later sections finish first, so the order must come from the plan, not from timing.
      try await Task.sleep(for: .milliseconds(5 * (20 - min(job.input.count % 17, 19))))
      counter.leave()
      return (job.input, false)
    }
    let streamed = LockIsolated<[String]>([])
    let result = try await LLMHost.run(
      req, plan: plan, keepAIResultOnIssues: true, timeout: 60, parallel: LLMHost.serverBatchSize, write: write,
      onText: { text in streamed.withValue { $0.append(text) } }
    )
    XCTAssertEqual(result.text, text)
    XCTAssertEqual(result.issues, [])
    XCTAssertGreaterThan(counter.peak, 1)
    XCTAssertLessThanOrEqual(counter.peak, LLMHost.serverBatchSize)
    for partial in streamed.value { XCTAssertTrue(text.hasPrefix(partial)) }
  }

  func testLongTextsReportWhichSectionIsBeingWritten() async throws {
    var req = request(longText(), style: AIStyleCatalog.clean, purpose: .file, retry: false)
    let seen = LockIsolated<[String]>([])
    req.onProgress = { section, sections in seen.withValue { $0.append("\(section)/\(sections)") } }
    let plan = LLMHost.plan(for: req)
    let writer = ScriptedWriter()
    _ = try await LLMHost.run(req, plan: plan, keepAIResultOnIssues: true, timeout: 60, write: writer.write, onText: nil)
    XCTAssertEqual(seen.value, (1 ... plan.chunks.count).map { "\($0)/\(plan.chunks.count)" })
  }

  func testVisibleResultsGetMoreTimeForLongSections() {
    let section = Array(repeating: "Wort", count: 300).joined(separator: " ")
    XCTAssertEqual(LLMHost.sectionLimit(15, input: section, purpose: .normalDictation), 15)
    XCTAssertEqual(LLMHost.sectionLimit(15, input: section, purpose: .literalDictation), 60)
    XCTAssertEqual(LLMHost.sectionLimit(600, input: section, purpose: .file), 600)
    XCTAssertEqual(LLMHost.sectionLimit(15, input: "kurz", purpose: .file), 15)
  }

  func testModelSettingCanTurnSplittingOff() {
    let text = longText()
    var req = request(text, style: AIStyleCatalog.clean, purpose: .file, retry: false)
    var generation = ModelGenerationSettings()
    generation.splitLongTexts = false
    req.settings.modelSettings[LLMHost.generationKey(for: req)] = generation
    XCTAssertFalse(LLMHost.plan(for: req).isSplit)
  }
}
