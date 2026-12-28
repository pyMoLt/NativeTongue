import Foundation
import XCTest

@testable import Hex

/// GPU power target controller against a simulated driver; the real driver is never written.
final class GPUPowerTargetControllerTests: XCTestCase {
  private final class FakeHardware: GPUPowerTargetHardware, @unchecked Sendable {
    private let lock = NSLock()
    private var target: Int?
    private(set) var writes: [Int] = []
    /// Simulates macOS rewriting the target on every read.
    var overwritesTarget = false
    var refusesWrites = false

    init(initialTarget: Int?) { target = initialTarget }

    func readTargetMilliwatts() -> Int? {
      lock.withLock {
        if overwritesTarget, target != nil { target = 86_000 }
        return target
      }
    }

    func readPowerMilliwatts() -> Int? { 1_000 }

    func write(milliwatts: Int) -> Bool {
      lock.withLock {
        guard !refusesWrites else { return false }
        writes.append(milliwatts)
        target = milliwatts == -1000 ? 86_000 : milliwatts
        return true
      }
    }

    var lastWrite: Int? { lock.withLock { writes.last } }
    var writeCount: Int { lock.withLock { writes.count } }
  }

  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appending(component: "gpu-power-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  private func makeController(_ hardware: FakeHardware) -> GPUPowerTargetController {
    GPUPowerTargetController(
      hardware: hardware,
      capabilitiesURL: directory.appending(component: "capabilities.json"),
      releaseDelay: .milliseconds(80),
      checkInterval: .milliseconds(20)
    )
  }

  private func waitUntil(_ condition: @escaping () -> Bool, timeout: TimeInterval = 2) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
  }

  func testUnsupportedWhenDriverHasNoTarget() {
    let hardware = FakeHardware(initialTarget: nil)
    let controller = makeController(hardware)
    XCTAssertFalse(controller.isSupported)
    XCTAssertNil(controller.begin(milliwatts: 10_000))
    XCTAssertEqual(controller.status, .unsupported)
    XCTAssertEqual(hardware.writeCount, 0)
  }

  func testDetectionIsStoredPerOSBuild() throws {
    let hardware = FakeHardware(initialTarget: 86_000)
    XCTAssertTrue(makeController(hardware).isSupported)
    let stored = try XCTUnwrap(GPUPowerCapabilities.load(from: directory.appending(component: "capabilities.json")))
    XCTAssertTrue(stored.supported)
    XCTAssertEqual(stored.osBuild, GPUPowerCapabilities.currentOSBuild)
    // The test write keeps the current value.
    XCTAssertEqual(hardware.lastWrite, 86_000)
  }

  func testTargetHeldDuringJobsAndRemovedAfterDelay() {
    let hardware = FakeHardware(initialTarget: 86_000)
    let controller = makeController(hardware)
    let first = controller.begin(milliwatts: 12_000)
    XCTAssertEqual(hardware.lastWrite, 12_000)
    XCTAssertEqual(controller.status, .active(milliwatts: 12_000))
    let second = controller.begin(milliwatts: 9_000)
    XCTAssertEqual(hardware.lastWrite, 9_000, "the lowest requested target wins")
    controller.end(second)
    XCTAssertEqual(hardware.lastWrite, 12_000)
    controller.end(first)
    XCTAssertEqual(hardware.lastWrite, 12_000, "removal waits for the release delay")
    waitUntil { hardware.lastWrite == -1000 }
    XCTAssertEqual(hardware.lastWrite, -1000)
    XCTAssertEqual(controller.status, .idle)
  }

  func testBackToBackJobsDoNotToggleTarget() {
    let hardware = FakeHardware(initialTarget: 86_000)
    let controller = makeController(hardware)
    controller.end(controller.begin(milliwatts: 10_000))
    let writesBefore = hardware.writeCount
    let next = controller.begin(milliwatts: 10_000)
    XCTAssertEqual(hardware.writeCount, writesBefore, "same target, no rewrite within the release delay")
    controller.end(next)
    waitUntil { hardware.lastWrite == -1000 }
  }

  func testNeverWritesBelowMinimum() {
    let hardware = FakeHardware(initialTarget: 86_000)
    let controller = makeController(hardware)
    let job = controller.begin(milliwatts: 1_000)
    XCTAssertEqual(hardware.lastWrite, GPUPowerTargetController.minimumMilliwatts)
    controller.releaseNow()
    XCTAssertEqual(hardware.lastWrite, -1000)
    controller.end(job)
  }

  func testGivesUpWhenMacOSKeepsOverwriting() {
    let hardware = FakeHardware(initialTarget: 86_000)
    let controller = makeController(hardware)
    _ = controller.isSupported
    hardware.overwritesTarget = true
    let job = controller.begin(milliwatts: 10_000)
    waitUntil { controller.status == .notHolding }
    XCTAssertEqual(controller.status, .notHolding)
    XCTAssertEqual(hardware.lastWrite, -1000)
    let later = controller.begin(milliwatts: 10_000)
    XCTAssertEqual(hardware.lastWrite, -1000, "no new target for the rest of this launch")
    controller.end(later)
    controller.end(job)
  }

  func testRefusedWriteStopsTarget() {
    let hardware = FakeHardware(initialTarget: 86_000)
    let controller = makeController(hardware)
    _ = controller.isSupported
    hardware.refusesWrites = true
    let job = controller.begin(milliwatts: 10_000)
    XCTAssertEqual(controller.status, .notHolding)
    controller.end(job)
  }

  func testResetAfterCrashOnlyWhenMarkerSet() {
    let url = directory.appending(component: "capabilities.json")
    let hardware = FakeHardware(initialTarget: 86_000)
    GPUPowerCapabilities(osBuild: GPUPowerCapabilities.currentOSBuild, supported: true, targetMayBeSet: false).save(to: url)
    makeController(hardware).resetAfterPreviousLaunch()
    XCTAssertEqual(hardware.writeCount, 0)
    GPUPowerCapabilities(osBuild: GPUPowerCapabilities.currentOSBuild, supported: true, targetMayBeSet: true).save(to: url)
    makeController(hardware).resetAfterPreviousLaunch()
    XCTAssertEqual(hardware.lastWrite, -1000)
    XCTAssertEqual(GPUPowerCapabilities.load(from: url)?.targetMayBeSet, false)
  }
}
