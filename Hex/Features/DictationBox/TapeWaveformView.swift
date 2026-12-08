import AppKit
import ComposableArchitecture
import HexCore
import SwiftUI

/// Interactive Audio-Tape waveform deck with ruler, click-to-seek, drag range selection,
/// adjustable selection edges, zoom overview scrollbar, and right-click context menu.
struct TapeWaveformDeck: View {
  @Bindable var store: StoreOf<DictationBoxFeature>
  let isRecording: Bool
  let recordingLevel: Double
  let recordingStartTime: Date?
  @Environment(\.flowTheme) private var theme
  @Environment(\.colorScheme) private var colorScheme

  /// Normalized viewport start `[0 ..< 1 - 1/zoom]`.
  @State private var viewportStart: Double = 0
  @State private var dragMode: DragMode = .none
  @State private var hoverSec: Double?

  private enum DragMode: Equatable {
    case none
    case creating(anchorSec: Double)
    case movingLeftEdge(fixedRight: Double)
    case movingRightEdge(fixedLeft: Double)
  }

  private var duration: Double { max(0, store.tape.durationSec) }
  private var zoom: Double { max(1, store.tape.zoom) }
  private var visibleDuration: Double { duration > 0 ? duration / zoom : 0 }
  private var visibleStartSec: Double {
    guard duration > 0 else { return 0 }
    let maxStart = max(0, duration - visibleDuration)
    return min(max(0, viewportStart * duration), maxStart)
  }
  private var visibleEndSec: Double {
    min(duration, visibleStartSec + visibleDuration)
  }

  var body: some View {
    VStack(spacing: 4) {
      GeometryReader { geo in
        let width = max(1, geo.size.width)
        VStack(spacing: 0) {
          timeRuler(width: width)
            .frame(height: 18)

          ZStack {
            waveformBackground
            if store.tape.hasAudio {
              waveformCanvas
            } else {
              emptyWaveformPrompt
            }
            if isRecording {
              recordingOverlayBadge
            } else if store.tape.isRetranscribing {
              retranscribingOverlayBadge
            }
          }
          .frame(height: 82)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.1), lineWidth: 0.75)
          )
          .contentShape(Rectangle())
          .gesture(waveformGesture(width: width))
          .simultaneousGesture(
            TapGesture(count: 2).onEnded {
              guard store.tape.hasAudio else { return }
              store.send(.tapeSelectUtterance(store.tape.playheadSec))
            }
          )
          .onContinuousHover { phase in
            switch phase {
            case let .active(loc):
              guard store.tape.hasAudio else { hoverSec = nil; return }
              hoverSec = time(atX: loc.x, width: width)
            case .ended:
              hoverSec = nil
            }
          }
          .contextMenu {
            waveformContextMenu
          }
        }
      }
      .frame(height: 100)

      if zoom > 1.01, store.tape.hasAudio {
        overviewScrollbar
      }
    }
    .onChange(of: store.tape.playheadSec) { _, newPlayhead in
      keepPlayheadVisible(newPlayhead)
    }
    .onChange(of: store.tape.zoom) { _, newZoom in
      if newZoom <= 1.01 {
        viewportStart = 0
      } else {
        keepPlayheadVisible(store.tape.playheadSec)
      }
    }
  }

  // MARK: - Subviews

  private var waveformBackground: some View {
    RoundedRectangle(cornerRadius: 10, style: .continuous)
      .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.primary.opacity(0.035))
  }

  private var emptyWaveformPrompt: some View {
    HStack(spacing: 8) {
      Image(systemName: "waveform")
        .flowFont(.body, weight: .medium)
        .foregroundStyle(theme.accent.opacity(0.75))
      Text(isRecording ? "Recording on tape …" : "Press the dictation key to start recording on the tape")
        .flowFont(.callout)
        .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 12)
  }

  private var recordingOverlayBadge: some View {
    VStack {
      HStack {
        Spacer()
        HStack(spacing: 6) {
          Circle()
            .fill(theme.accent)
            .frame(width: 7, height: 7)
          LevelBars(level: recordingLevel)
          Text(recordingBannerText)
            .flowFont(.caption, weight: .medium, monospacedDigit: true)
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.accent.opacity(0.35), lineWidth: 0.75))
        .padding(7)
      }
      Spacer()
    }
    .allowsHitTesting(false)
  }

  private var recordingBannerText: String {
    if let sel = store.tape.selectionSec, store.tape.hasSelection {
      return "Replacing \(DictationBoxFeature.formatTapeTime(sel.lowerBound))–\(DictationBoxFeature.formatTapeTime(sel.upperBound))"
    }
    if store.tape.hasAudio && store.tape.playheadSec < max(0, duration - 0.15) {
      return "\(store.tape.recordMode.displayName) at \(DictationBoxFeature.formatTapeTime(store.tape.playheadSec))"
    }
    return "Recording"
  }

  private var retranscribingOverlayBadge: some View {
    VStack {
      HStack {
        Spacer()
        HStack(spacing: 6) {
          ProgressView().controlSize(.mini)
          Text("Transcribing …")
            .flowFont(.caption, weight: .medium)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(7)
      }
      Spacer()
    }
    .allowsHitTesting(false)
  }

  private func timeRuler(width: CGFloat) -> some View {
    Canvas { context, size in
      guard duration > 0, visibleDuration > 0 else { return }
      let step = rulerStep(visibleDuration: visibleDuration)
      let firstTick = ceil(visibleStartSec / step) * step
      var t = firstTick
      while t <= visibleEndSec + 0.001 {
        let x = xPosition(for: t, width: size.width)
        var tick = Path()
        tick.move(to: CGPoint(x: x, y: size.height - 4))
        tick.addLine(to: CGPoint(x: x, y: size.height))
        context.stroke(tick, with: .color(Color.secondary.opacity(0.35)), lineWidth: 0.75)

        if x > 18 && x < size.width - 18 {
          let label = Text(DictationBoxFeature.formatTapeTime(t))
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.secondary.opacity(0.75))
          context.draw(label, at: CGPoint(x: x, y: size.height - 10), anchor: .center)
        }
        t += step
      }
    }
    .allowsHitTesting(false)
  }

  private var waveformCanvas: some View {
    let peaks = store.tape.peaks
    let playhead = store.tape.playheadSec
    let selection = store.tape.selectionSec
    let accent = theme.accent
    let visStart = visibleStartSec
    let visEnd = visibleEndSec
    let visDur = max(0.01, visEnd - visStart)
    let isDark = colorScheme == .dark

    return Canvas { context, size in
      guard duration > 0, !peaks.isEmpty else { return }
      let midY = size.height * 0.5

      // Vertical gridlines
      let step = rulerStep(visibleDuration: visDur)
      var gridT = ceil(visStart / step) * step
      while gridT <= visEnd {
        let gx = CGFloat((gridT - visStart) / visDur) * size.width
        var line = Path()
        line.move(to: CGPoint(x: gx, y: 0))
        line.addLine(to: CGPoint(x: gx, y: size.height))
        context.stroke(line, with: .color(Color.primary.opacity(isDark ? 0.06 : 0.05)), lineWidth: 0.5)
        gridT += step
      }

      // Center zero line
      var zeroLine = Path()
      zeroLine.move(to: CGPoint(x: 0, y: midY))
      zeroLine.addLine(to: CGPoint(x: size.width, y: midY))
      context.stroke(zeroLine, with: .color(Color.primary.opacity(0.08)), lineWidth: 0.75)

      // Selected region fill
      if let sel = selection, sel.upperBound - sel.lowerBound >= 0.05 {
        let x1 = max(0, min(size.width, CGFloat((sel.lowerBound - visStart) / visDur) * size.width))
        let x2 = max(0, min(size.width, CGFloat((sel.upperBound - visStart) / visDur) * size.width))
        if x2 > x1 {
          let rect = CGRect(x: x1, y: 0, width: x2 - x1, height: size.height)
          context.fill(Path(rect), with: .color(accent.opacity(isDark ? 0.22 : 0.16)))
        }
      }

      // Waveform amplitude bars
      let barPitch: CGFloat = 3.0
      let barWidth: CGFloat = 1.8
      let barCount = max(1, Int(size.width / barPitch))
      let peaksPerSec = Double(TapeTimeline.peaksPerSecond)

      for bar in 0..<barCount {
        let x = CGFloat(bar) * barPitch + barPitch * 0.5
        let t0 = visStart + (Double(bar) / Double(barCount)) * visDur
        let t1 = visStart + (Double(bar + 1) / Double(barCount)) * visDur
        let idx0 = max(0, min(peaks.count - 1, Int(t0 * peaksPerSec)))
        let idx1 = max(idx0 + 1, min(peaks.count, Int(ceil(t1 * peaksPerSec))))
        var amp: Float = 0
        for i in idx0..<idx1 {
          amp = max(amp, peaks[i].amplitude)
        }
        // Gentle sqrt compression so quiet speech remains clearly legible.
        let shaped = CGFloat(min(1.0, pow(Double(amp), 0.72)))
        let halfH = max(1.2, shaped * (size.height * 0.44))
        let barRect = CGRect(x: x - barWidth * 0.5, y: midY - halfH, width: barWidth, height: halfH * 2)

        let inSelection = selection.map { t0 >= $0.lowerBound && t0 <= $0.upperBound } ?? false
        let beforePlayhead = t0 <= playhead
        let barColor: Color
        if inSelection {
          barColor = accent
        } else if beforePlayhead {
          barColor = accent.opacity(isDark ? 0.85 : 0.78)
        } else {
          barColor = accent.opacity(isDark ? 0.40 : 0.36)
        }
        context.fill(Path(roundedRect: barRect, cornerRadius: 0.9), with: .color(barColor))
      }

      // Selection boundary lines & drag handles
      if let sel = selection, sel.upperBound - sel.lowerBound >= 0.05 {
        for edgeTime in [sel.lowerBound, sel.upperBound] {
          let ex = CGFloat((edgeTime - visStart) / visDur) * size.width
          guard ex >= -2 && ex <= size.width + 2 else { continue }
          var edgePath = Path()
          edgePath.move(to: CGPoint(x: ex, y: 0))
          edgePath.addLine(to: CGPoint(x: ex, y: size.height))
          context.stroke(edgePath, with: .color(accent), lineWidth: 1.5)
          let handleRect = CGRect(x: ex - 3, y: midY - 9, width: 6, height: 18)
          context.fill(Path(roundedRect: handleRect, cornerRadius: 3), with: .color(accent))
        }
      }

      // Playhead needle
      let px = CGFloat((playhead - visStart) / visDur) * size.width
      if px >= -2 && px <= size.width + 2 {
        var needle = Path()
        needle.move(to: CGPoint(x: px, y: 0))
        needle.addLine(to: CGPoint(x: px, y: size.height))
        let needleColor = isDark ? Color.white : Color.primary
        context.stroke(needle, with: .color(needleColor.opacity(0.92)), lineWidth: 1.6)
        let cap = CGRect(x: px - 4, y: 0.5, width: 8, height: 6)
        context.fill(Path(roundedRect: cap, cornerRadius: 2), with: .color(accent))
      }
    }
  }

  private var overviewScrollbar: some View {
    GeometryReader { geo in
      let width = max(1, geo.size.width)
      let fracWidth = min(1, 1.0 / zoom)
      let thumbW = max(28, width * fracWidth)
      let maxOffset = max(1, width - thumbW)
      let maxStartFrac = max(0.0001, 1.0 - fracWidth)
      let thumbX = (viewportStart / maxStartFrac) * maxOffset

      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.primary.opacity(0.08))
          .frame(height: 7)
        Capsule()
          .fill(theme.accent.opacity(0.65))
          .frame(width: thumbW, height: 7)
          .offset(x: min(max(0, thumbX), maxOffset))
      }
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            let targetX = value.location.x - thumbW * 0.5
            let ratio = min(max(0, targetX / maxOffset), 1)
            viewportStart = ratio * maxStartFrac
          }
      )
    }
    .frame(height: 10)
  }

  @ViewBuilder
  private var waveformContextMenu: some View {
    let targetSec = hoverSec ?? store.tape.playheadSec
    Button {
      store.send(.tapePlayFrom(targetSec, endSec: nil))
    } label: {
      Label("Play from here", systemImage: "play.fill")
    }
    .disabled(!store.tape.hasAudio)

    if let sel = store.tape.selectionSec, store.tape.hasSelection {
      Button {
        store.send(.tapePlayFrom(sel.lowerBound, endSec: sel.upperBound))
      } label: {
        Label("Play selection", systemImage: "play.rectangle")
      }
      Button {
        store.send(.tapeSelectRange(nil))
      } label: {
        Label("Clear selection", systemImage: "xmark")
      }
      Button(role: .destructive) {
        store.send(.tapeDeleteSelection)
      } label: {
        Label("Delete selection", systemImage: "trash")
      }
    }

    Divider()

    Button {
      store.send(.tapeJumpStart)
    } label: {
      Label("Jump to start", systemImage: "backward.end.fill")
    }
    .disabled(!store.tape.hasAudio)

    Button {
      store.send(.tapeJumpEnd)
    } label: {
      Label("Jump to end", systemImage: "forward.end.fill")
    }
    .disabled(!store.tape.hasAudio)

    Divider()

    Button {
      store.send(.tapeRetranscribe(model: nil, windowSec: nil))
    } label: {
      Label("Re-transcribe full tape", systemImage: "arrow.clockwise")
    }
    .disabled(!store.tape.hasAudio || store.tape.isRetranscribing)

    if !store.tape.installedBatchModels.isEmpty {
      Menu {
        ForEach(store.tape.installedBatchModels, id: \.self) { modelID in
          let title = (try? LocalASRModelCatalog.descriptor(named: modelID))?.displayName ?? modelID
          Button(title) {
            store.send(.tapeRetranscribe(model: modelID, windowSec: nil))
          }
        }
      } label: {
        Label("Re-transcribe with…", systemImage: "cpu")
      }
      .disabled(!store.tape.hasAudio || store.tape.isRetranscribing)
    }
  }

  // MARK: - Gesture & Coordinate Mapping

  private func waveformGesture(width: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in
        guard store.tape.hasAudio else { return }
        if dragMode == .none {
          if let sel = store.tape.selectionSec, store.tape.hasSelection {
            let leftX = xPosition(for: sel.lowerBound, width: width)
            let rightX = xPosition(for: sel.upperBound, width: width)
            if abs(value.startLocation.x - leftX) <= 10 {
              dragMode = .movingLeftEdge(fixedRight: sel.upperBound)
            } else if abs(value.startLocation.x - rightX) <= 10 {
              dragMode = .movingRightEdge(fixedLeft: sel.lowerBound)
            } else {
              dragMode = .creating(anchorSec: time(atX: value.startLocation.x, width: width))
            }
          } else {
            dragMode = .creating(anchorSec: time(atX: value.startLocation.x, width: width))
          }
        }

        let currentSec = time(atX: value.location.x, width: width)
        switch dragMode {
        case .none:
          break
        case let .movingLeftEdge(fixedRight):
          let lo = min(currentSec, fixedRight - 0.05)
          store.send(.tapeSelectRange(max(0, lo)..<fixedRight))
        case let .movingRightEdge(fixedLeft):
          let hi = max(currentSec, fixedLeft + 0.05)
          store.send(.tapeSelectRange(fixedLeft..<min(duration, hi)))
        case let .creating(anchorSec):
          if abs(value.translation.width) < 4 {
            store.send(.tapeSeek(currentSec))
          } else {
            let lo = min(anchorSec, currentSec)
            let hi = max(anchorSec, currentSec)
            store.send(.tapeSelectRange(lo..<hi))
          }
        }
      }
      .onEnded { value in
        defer { dragMode = .none }
        guard store.tape.hasAudio else { return }
        if case .creating = dragMode, abs(value.translation.width) < 4 {
          let clickedSec = time(atX: value.location.x, width: width)
          // Clicking outside an existing selection clears it and seeks playhead there.
          if let sel = store.tape.selectionSec, clickedSec < sel.lowerBound || clickedSec > sel.upperBound {
            store.send(.tapeSelectRange(nil))
          }
          store.send(.tapeSeek(clickedSec))
        }
      }
  }

  private func time(atX x: CGFloat, width: CGFloat) -> Double {
    guard width > 0, visibleDuration > 0 else { return 0 }
    let frac = min(max(0, Double(x / width)), 1)
    return min(duration, max(0, visibleStartSec + frac * visibleDuration))
  }

  private func xPosition(for sec: Double, width: CGFloat) -> CGFloat {
    guard visibleDuration > 0 else { return 0 }
    return CGFloat((sec - visibleStartSec) / visibleDuration) * width
  }

  private func rulerStep(visibleDuration: Double) -> Double {
    if visibleDuration <= 12 { return 2 }
    if visibleDuration <= 30 { return 5 }
    if visibleDuration <= 75 { return 10 }
    if visibleDuration <= 180 { return 15 }
    if visibleDuration <= 420 { return 30 }
    return 60
  }

  private func keepPlayheadVisible(_ playhead: Double) {
    guard duration > 0, zoom > 1.01 else { return }
    let margin = visibleDuration * 0.1
    if playhead < visibleStartSec + margin {
      let targetStart = max(0, playhead - margin)
      viewportStart = targetStart / duration
    } else if playhead > visibleEndSec - margin {
      let targetStart = min(max(0, duration - visibleDuration), playhead - visibleDuration + margin)
      viewportStart = targetStart / duration
    }
  }
}

/// Synchronized ~30 s text view directly below the Tape waveform.
/// Clicking a word seeks the playhead; Shift-click or right-click selects audio ranges.
struct TapeContextTextView: View {
  @Bindable var store: StoreOf<DictationBoxFeature>
  @Environment(\.flowTheme) private var theme

  private var slice: TapeWindowSlice {
    let words = store.tape.words
    let duration = store.tape.durationSec
    let playhead = min(max(0, store.tape.playheadSec), duration)
    let windowSeconds = 30.0
    let half = windowSeconds * 0.5
    let start: Double
    let end: Double
    if duration <= windowSeconds {
      start = 0
      end = duration
    } else if playhead - half < 0 {
      start = 0
      end = min(duration, windowSeconds)
    } else if playhead + half > duration {
      end = duration
      start = max(0, duration - windowSeconds)
    } else {
      start = playhead - half
      end = playhead + half
    }
    let sliceWords = words.filter { $0.endSec >= start && $0.startSec <= end }
    let active = sliceWords.first(where: { $0.startSec <= playhead && playhead <= $0.endSec })
      ?? sliceWords.last(where: { $0.startSec <= playhead })
      ?? sliceWords.first
    let hasEarlier = (words.first?.startSec ?? start) < start - 0.05
    let hasLater = (words.last?.endSec ?? end) > end + 0.05
    return TapeWindowSlice(
      words: sliceWords,
      activeWordID: active?.id,
      windowSec: start..<end,
      hasEarlier: hasEarlier,
      hasLater: hasLater
    )
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        if slice.words.isEmpty {
          Text("Transcript around the playhead appears here as you dictate. Click any word to seek, or Shift-click to mark a passage for re-recording.")
            .flowFont(.callout)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        } else {
          if slice.hasEarlier {
            Button {
              store.send(.tapeStep(-15))
            } label: {
              Label("Earlier (\(DictationBoxFeature.formatTapeTime(slice.windowSec.lowerBound)))", systemImage: "chevron.left")
                .flowFont(.caption2, weight: .medium, monospacedDigit: true)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
          }

          TapeFlowLayout(horizontalSpacing: 4, verticalSpacing: 5) {
            ForEach(slice.words) { word in
              wordChip(word)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          if slice.hasLater {
            Button {
              store.send(.tapeStep(15))
            } label: {
              Label("Later (\(DictationBoxFeature.formatTapeTime(slice.windowSec.upperBound)))", systemImage: "chevron.right")
                .flowFont(.caption2, weight: .medium, monospacedDigit: true)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
    }
  }

  private func wordChip(_ word: TapeWord) -> some View {
    let isActive = word.id == slice.activeWordID
    let isSelected: Bool = {
      guard let sel = store.tape.selectionSec, store.tape.hasSelection else { return false }
      return word.midpointSec >= sel.lowerBound && word.midpointSec <= sel.upperBound
    }()
    let display = word.text.trimmingCharacters(in: .newlines)
    let hasBreak = word.text.hasSuffix("\n")

    return Button {
      let shift = NSEvent.modifierFlags.contains(.shift)
      store.send(.tapeWordTapped(word.id, extendSelection: shift))
    } label: {
      Text(display)
        .font(Font(store.baseFont))
        .underline(word.isUncertain, color: .orange)
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
        .background(
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(
              isActive
                ? theme.accent.opacity(0.24)
                : isSelected
                  ? theme.accent.opacity(0.14)
                  : Color.clear
            )
        )
        .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.9))
    }
    .buttonStyle(.plain)
    .layoutValue(key: TapeLineBreakKey.self, value: hasBreak)
    .contextMenu {
      Button {
        store.send(.tapePlayFrom(word.startSec, endSec: nil))
      } label: {
        Label("Play from this word", systemImage: "play.fill")
      }
      Button {
        store.send(.tapeSelectRange(max(0, word.startSec - 0.05)..<min(store.tape.durationSec, word.endSec + 0.05)))
      } label: {
        Label("Select word to re-record", systemImage: "mic")
      }
      Button {
        store.send(.tapeSelectSentence(word.id))
      } label: {
        Label("Select sentence to re-record", systemImage: "text.line.first.and.arrowtriangle.forward")
      }
      Divider()
      Button {
        store.send(.tapeQuickLearnWord(display))
      } label: {
        Label("Add to vocabulary", systemImage: "text.badge.plus")
      }
    }
  }
}

private struct TapeLineBreakKey: LayoutValueKey {
  static let defaultValue = false
}

/// Wrapping horizontal layout that honors paragraph line breaks (`TapeLineBreakKey`).
private struct TapeFlowLayout: Layout {
  var horizontalSpacing: CGFloat = 4
  var verticalSpacing: CGFloat = 5

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    let maxWidth = proposal.width ?? 600
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0
    var maxUsedWidth: CGFloat = 0

    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if x > 0 && x + size.width > maxWidth {
        x = 0
        y += rowHeight + verticalSpacing
        rowHeight = 0
      }
      maxUsedWidth = max(maxUsedWidth, x + size.width)
      x += size.width + horizontalSpacing
      rowHeight = max(rowHeight, size.height)
      if subview[TapeLineBreakKey.self] {
        x = 0
        y += rowHeight + verticalSpacing * 1.6
        rowHeight = 0
      }
    }
    return CGSize(width: min(maxWidth, maxUsedWidth), height: y + rowHeight)
  }

  func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    var x = bounds.minX
    var y = bounds.minY
    var rowHeight: CGFloat = 0

    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if x > bounds.minX && x + size.width > bounds.maxX {
        x = bounds.minX
        y += rowHeight + verticalSpacing
        rowHeight = 0
      }
      subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + horizontalSpacing
      rowHeight = max(rowHeight, size.height)
      if subview[TapeLineBreakKey.self] {
        x = bounds.minX
        y += rowHeight + verticalSpacing * 1.6
        rowHeight = 0
      }
    }
  }
}
