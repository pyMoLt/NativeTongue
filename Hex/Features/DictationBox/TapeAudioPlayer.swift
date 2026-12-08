import AVFoundation
import FluidAudio
import Foundation
import HexCore

/// In-memory owner of the active Tape session's 16 kHz mono audio buffer.
/// Keeps multi-megabyte PCM buffers outside TCA value-type state and guarantees
/// zero persistent audio files on disk.
@MainActor
final class TapeSessionAudioStore {
  static let shared = TapeSessionAudioStore()

  var timeline = TapeTimeline()

  private init() {}

  /// Releases all audio samples, peaks, words, and undo snapshots immediately.
  func clear() {
    timeline.clear()
  }

  /// Resamples a temporary dictation WAV into 16 kHz mono Float32 samples.
  nonisolated static func loadMono16kSamples(from url: URL) -> [Float] {
    if let resampled = try? AudioConverter(sampleRate: Double(TapeTimeline.sampleRate)).resampleAudioFile(url),
       !resampled.isEmpty
    {
      return resampled
    }
    guard let file = try? AVAudioFile(forReading: url),
          file.length > 0,
          let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(file.length)
          )
    else { return [] }
    do {
      try file.read(into: buffer)
      guard let data = buffer.floatChannelData else { return [] }
      let count = Int(buffer.frameLength)
      return Array(UnsafeBufferPointer(start: data[0], count: count))
    } catch {
      return []
    }
  }
}

/// Sweeps any leftover temporary dictation-box/tape audio files at startup or app quit.
enum TapeAudioStorageCleaner {
  static let tapeTempFolderName = "LocalASR-TapeTmp"

  static func sweepOrphanedTempAudio() {
    let fm = FileManager.default
    let tapeTmp = fm.temporaryDirectory.appendingPathComponent(tapeTempFolderName, isDirectory: true)
    if fm.fileExists(atPath: tapeTmp.path) {
      try? fm.removeItem(at: tapeTmp)
    }
    if let entries = try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil) {
      for url in entries where url.pathExtension.lowercased() == "wav" {
        let name = url.lastPathComponent
        if name.hasPrefix("tape-") || name.hasPrefix("localasr-tape-") {
          try? fm.removeItem(at: url)
        }
      }
    }
  }
}

/// Low-overhead RAM-backed player for Tape dictation scrubbing & playback.
/// Starts `AVAudioEngine` strictly on demand and stops it immediately on pause,
/// end-of-playback, or session close so idle power stays at 0 wakeups.
@MainActor
final class TapeAudioPlayer {
  static let shared = TapeAudioPlayer()

  private var engine: AVAudioEngine?
  private var playerNode: AVAudioPlayerNode?
  private var timePitch: AVAudioUnitTimePitch?
  private var buffer: AVAudioPCMBuffer?
  private var sampleRate: Double = Double(TapeTimeline.sampleRate)
  private var progressTask: Task<Void, Never>?

  private(set) var isPlaying = false
  private var segmentStartSec: Double = 0
  private var segmentEndSec: Double = 0
  private var playbackRate: Float = 1.0
  private var isMuted = false
  private var playbackToken = UUID()

  private init() {}

  /// Loads 16 kHz mono Float32 samples into an in-memory PCM buffer (0 disk I/O).
  func load(samples: [Float], sampleRate: Double = Double(TapeTimeline.sampleRate)) {
    stopEngine()
    self.sampleRate = sampleRate
    guard !samples.isEmpty,
          let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
          let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
    else {
      buffer = nil
      return
    }
    pcm.frameLength = AVAudioFrameCount(samples.count)
    if let dst = pcm.floatChannelData?[0] {
      samples.withUnsafeBufferPointer { src in
        if let base = src.baseAddress {
          dst.update(from: base, count: samples.count)
        }
      }
    }
    buffer = pcm
  }

  /// Plays directly from `startSec` up to `endSec` (or end of buffer).
  func play(
    from startSec: Double,
    to endSec: Double? = nil,
    rate: Float = 1.0,
    muted: Bool = false
  ) {
    guard let buffer, buffer.frameLength > 0 else { return }
    stopEngine()

    let totalFrames = Int(buffer.frameLength)
    let totalSec = Double(totalFrames) / sampleRate
    let clampedStart = min(max(0, startSec), max(0, totalSec - 0.02))
    let clampedEnd = min(max(clampedStart + 0.02, endSec ?? totalSec), totalSec)
    let startFrame = min(totalFrames - 1, max(0, Int((clampedStart * sampleRate).rounded())))
    let endFrame = min(totalFrames, max(startFrame + 1, Int((clampedEnd * sampleRate).rounded())))
    let frameCount = endFrame - startFrame
    guard frameCount > 0,
          let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
          let slice = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
          let src = buffer.floatChannelData?[0],
          let dst = slice.floatChannelData?[0]
    else { return }

    slice.frameLength = AVAudioFrameCount(frameCount)
    dst.update(from: src.advanced(by: startFrame), count: frameCount)

    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let pitch = AVAudioUnitTimePitch()
    pitch.rate = min(max(rate, 0.5), 2.5)
    player.volume = muted ? 0 : 1

    engine.attach(player)
    engine.attach(pitch)
    engine.connect(player, to: pitch, format: format)
    engine.connect(pitch, to: engine.mainMixerNode, format: format)

    do {
      try engine.start()
    } catch {
      return
    }

    let token = UUID()
    playbackToken = token
    self.engine = engine
    self.playerNode = player
    self.timePitch = pitch
    self.segmentStartSec = clampedStart
    self.segmentEndSec = clampedEnd
    self.playbackRate = pitch.rate
    self.isMuted = muted
    self.isPlaying = true

    player.scheduleBuffer(slice, at: nil, options: []) { [weak self] in
      Task { @MainActor [weak self] in
        guard let self, self.playbackToken == token, self.isPlaying else { return }
        self.stopEngine()
        NotificationCenter.default.post(
          name: .tapePlaybackFinished,
          object: nil,
          userInfo: ["time": clampedEnd]
        )
      }
    }
    player.play()
    startProgressLoop(token: token)
  }

  func setMuted(_ muted: Bool) {
    isMuted = muted
    playerNode?.volume = muted ? 0 : 1
  }

  func setRate(_ rate: Float) {
    playbackRate = min(max(rate, 0.5), 2.5)
    timePitch?.rate = playbackRate
  }

  func pause() {
    stopEngine()
  }

  /// Stops playback, tears down `AVAudioEngine`, and releases the PCM buffer from RAM.
  func stopAndRelease() {
    stopEngine()
    buffer = nil
  }

  private func stopEngine() {
    playbackToken = UUID()
    progressTask?.cancel()
    progressTask = nil
    isPlaying = false
    playerNode?.stop()
    engine?.stop()
    engine?.reset()
    playerNode = nil
    timePitch = nil
    engine = nil
  }

  private func startProgressLoop(token: UUID) {
    progressTask?.cancel()
    progressTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(40))
        guard !Task.isCancelled,
              let self,
              self.playbackToken == token,
              self.isPlaying,
              let player = self.playerNode,
              let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime)
        else { continue }
        let elapsed = Double(playerTime.sampleTime) / max(1, playerTime.sampleRate)
        let current = min(self.segmentEndSec, max(self.segmentStartSec, self.segmentStartSec + elapsed))
        NotificationCenter.default.post(
          name: .tapePlaybackTick,
          object: nil,
          userInfo: ["time": current]
        )
      }
    }
  }
}

extension Notification.Name {
  static let tapePlaybackTick = Notification.Name("LocalASR.tapePlaybackTick")
  static let tapePlaybackFinished = Notification.Name("LocalASR.tapePlaybackFinished")
}
