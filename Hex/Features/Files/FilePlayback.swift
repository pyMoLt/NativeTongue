import AVFoundation
import AVKit
import Foundation
import Observation
import SwiftUI

/// Playback of the selected file in the Files editor (audio and video
/// containers through `AVPlayer`). The time observer only exists while playing,
/// so a paused player causes no wakeups.
@MainActor
@Observable
final class FilePlayback {
  static let shared = FilePlayback()

  private(set) var url: URL?
  private(set) var isPlaying = false
  private(set) var currentTime: Double = 0
  private(set) var duration: Double = 0
  private(set) var hasVideo = false
  /// 1×, 1.5× or 2×; applies immediately while playing.
  var rate: Float = 1 {
    didSet { if isPlaying { player?.rate = rate } }
  }

  @ObservationIgnored private(set) var player: AVPlayer?
  @ObservationIgnored private var timeObserver: Any?
  @ObservationIgnored private var endObserver: NSObjectProtocol?
  @ObservationIgnored private var scopedURL: URL?
  @ObservationIgnored private var loadToken = 0

  static let rates: [Float] = [1, 1.5, 2]

  /// Prepares `url` (no playback). Same file: keeps the position.
  func load(_ url: URL) async {
    guard url != self.url else { return }
    unload()
    self.url = url
    loadToken += 1
    let token = loadToken
    if url.startAccessingSecurityScopedResource() { scopedURL = url }
    let item = AVPlayerItem(asset: AVURLAsset(url: url))
    let player = AVPlayer(playerItem: item)
    player.actionAtItemEnd = .pause
    self.player = player
    endObserver = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.playbackEnded() }
    }
    let asset = item.asset
    let seconds = (try? await asset.load(.duration).seconds) ?? 0
    let video = (try? await asset.loadTracks(withMediaType: .video).isEmpty == false) ?? false
    guard token == loadToken else { return }
    duration = seconds.isFinite ? seconds : 0
    hasVideo = video
  }

  func togglePlay() {
    isPlaying ? pause() : play()
  }

  func play(from start: Double? = nil) {
    guard let player else { return }
    if let start { seek(to: start) }
    if duration > 0, currentTime >= duration - 0.05 { seek(to: 0) }
    player.playImmediately(atRate: rate)
    isPlaying = true
    startObservingTime()
  }

  func pause() {
    player?.pause()
    isPlaying = false
    stopObservingTime()
    refreshTime()
  }

  func seek(to seconds: Double) {
    let target = min(max(seconds, 0), duration > 0 ? duration : seconds)
    currentTime = target
    player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
  }

  func unload() {
    pause()
    if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    endObserver = nil
    player?.replaceCurrentItem(with: nil)
    player = nil
    scopedURL?.stopAccessingSecurityScopedResource()
    scopedURL = nil
    url = nil
    currentTime = 0
    duration = 0
    hasVideo = false
  }

  private func playbackEnded() {
    isPlaying = false
    stopObservingTime()
    currentTime = duration
  }

  private func refreshTime() {
    guard let seconds = player?.currentTime().seconds, seconds.isFinite else { return }
    currentTime = seconds
  }

  private func startObservingTime() {
    guard timeObserver == nil, let player else { return }
    timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] time in
      MainActor.assumeIsolated {
        guard let self, time.seconds.isFinite else { return }
        self.currentTime = time.seconds
      }
    }
  }

  private func stopObservingTime() {
    if let timeObserver { player?.removeTimeObserver(timeObserver) }
    timeObserver = nil
  }
}

/// Video frame of the playing file, without system controls (the editor's
/// player bar drives playback).
struct FileVideoView: NSViewRepresentable {
  let player: AVPlayer

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .none
    view.videoGravity = .resizeAspect
    view.player = player
    return view
  }

  func updateNSView(_ view: AVPlayerView, context: Context) {
    if view.player !== player { view.player = player }
  }
}
