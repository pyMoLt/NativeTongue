import ComposableArchitecture
import Foundation
import HexCore
import XCTest

@testable import Hex

@MainActor
final class HistoryPlaybackTests: XCTestCase {
  /// History → Export audio…: a copy at the chosen place, an existing file there is replaced,
  /// the recording in the history stays.
  func testExportAudioCopiesTheRecording() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("rec.wav")
    try Data("RIFF-test-audio".utf8).write(to: source)
    let target = folder.appendingPathComponent("out.wav")

    try HistoryFeature.exportRecording(source, to: target)
    XCTAssertEqual(try Data(contentsOf: target), Data("RIFF-test-audio".utf8))

    try Data("RIFF-newer".utf8).write(to: source)
    try HistoryFeature.exportRecording(source, to: target)
    XCTAssertEqual(try Data(contentsOf: target), Data("RIFF-newer".utf8), "an existing file is replaced")
    XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the history keeps its recording")

    let transcript = Transcript(timestamp: Date(timeIntervalSince1970: 0), text: "t", audioPath: source, duration: 1)
    let name = HistoryFeature.exportFileName(for: transcript)
    XCTAssertTrue(name.hasPrefix("Dictation "))
    XCTAssertTrue(name.hasSuffix(".wav"))
    XCTAssertFalse(name.contains(":"), "no colons in file names")
  }

  func testStoppingPlaybackCompletesWaitersExactlyOnce() async {
    let controller = AudioPlayerController()
    let waiter = Task {
      await controller.waitForPlaybackToFinish()
    }

    await Task.yield()
    controller.stop()
    controller.stop()

    await waiter.value
    await controller.waitForPlaybackToFinish()
  }

  func testStalePlaybackFinishedDoesNotStopCurrentPlayback() async {
    let transcriptID = UUID()
    let playbackID = UUID()
    let store = TestStore(
      initialState: HistoryFeature.State(
        transcriptionHistory: Shared(value: .init()),
        playingTranscriptID: transcriptID,
        playbackID: playbackID
      )
    ) {
      HistoryFeature()
    }

    await store.send(.playbackFinished(UUID()))

    XCTAssertEqual(store.state.playingTranscriptID, transcriptID)
    XCTAssertEqual(store.state.playbackID, playbackID)
  }
}
