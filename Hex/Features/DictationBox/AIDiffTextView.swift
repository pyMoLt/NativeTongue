import AppKit
import HexCore
import SwiftUI

/// Dictation Box → AI changes: the comparison as selectable text. A click on a change switches
/// it between the AI version and the original; a selection reports the changes it touches.
/// As tall as the text up to `maxHeight`, then it scrolls.
struct AIDiffTextView: NSViewRepresentable {
  let pieces: [HunkDiff.Piece]
  let reverted: Set<Int>
  let font: NSFont
  let maxHeight: CGFloat
  let onToggle: (Int) -> Void
  let onSelect: ([Int]) -> Void

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.contentView.drawsBackground = false
    if let textView = scroll.documentView as? NSTextView {
      textView.isEditable = false
      textView.isSelectable = true
      textView.drawsBackground = false
      textView.backgroundColor = .clear
      textView.textContainerInset = .zero
      textView.textContainer?.lineFragmentPadding = 0
      // Changes keep their own colors; links only change the pointer.
      textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
      textView.writingToolsBehavior = .none
      textView.delegate = context.coordinator
      textView.setAccessibilityLabel(String(localized: "AI changes"))
    }
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let textView = scroll.documentView as? NSTextView else { return }
    let (text, ranges) = Self.attributed(pieces, reverted: reverted, font: font)
    context.coordinator.ranges = ranges
    guard textView.textStorage?.isEqual(to: text) != true else { return }
    context.coordinator.isUpdating = true
    textView.textStorage?.setAttributedString(text)
    context.coordinator.isUpdating = false
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
    // Without a usable width proposal the height is measured for a typical box width.
    let proposed = proposal.width ?? 0
    let width = proposed > 0 && proposed.isFinite ? proposed : 320
    let (text, _) = Self.attributed(pieces, reverted: reverted, font: font)
    var height = min(max(Self.height(of: text, width: width), 14), maxHeight)
    // In a small box the comparison gives way to the text, down to about one line.
    if let offered = proposal.height, offered.isFinite {
      height = max(min(height, offered), min(height, ceil(font.boundingRectForFont.height)))
    }
    return CGSize(width: width, height: height)
  }

  /// Height of `text` laid out at `width`, measured apart from the visible text view.
  static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
    let storage = NSTextStorage(attributedString: text)
    let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    let layout = NSLayoutManager()
    layout.addTextContainer(container)
    storage.addLayoutManager(layout)
    layout.ensureLayout(for: container)
    return ceil(layout.usedRect(for: container).height)
  }

  /// The pieces as text: unchanged words muted, changes red (original) and green (AI); a change
  /// kept as original shows it underlined and the AI words struck through.
  static func attributed(_ pieces: [HunkDiff.Piece], reverted: Set<Int>, font: NSFont) -> (NSAttributedString, [(change: Int, range: NSRange)]) {
    let result = NSMutableAttributedString()
    var ranges: [(change: Int, range: NSRange)] = []
    func append(_ text: String, _ attributes: [NSAttributedString.Key: Any]) {
      guard !text.isEmpty else { return }
      var all = attributes
      all[.font] = font
      result.append(NSAttributedString(string: text, attributes: all))
    }
    for piece in pieces {
      guard let change = piece.change, let link = URL(string: "nativetongue-change://\(change)") else {
        append(piece.ai, [.foregroundColor: NSColor.secondaryLabelColor])
        continue
      }
      let start = result.length
      if reverted.contains(change) {
        let tip = String(localized: "Original kept · click to use the AI version")
        append(piece.original, [
          .foregroundColor: NSColor.labelColor, .link: link, .toolTip: tip,
          .underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
          .underlineColor: NSColor.controlAccentColor,
        ])
        if !piece.original.isEmpty, let first = piece.ai.first, !first.isWhitespace {
          append(" ", [.link: link, .toolTip: tip])
        }
        append(piece.ai, [
          .foregroundColor: NSColor.tertiaryLabelColor, .link: link, .toolTip: tip,
          .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        ])
      } else {
        let tip = String(localized: "Click to keep the original here")
        append(piece.original, [
          .foregroundColor: NSColor.systemRed, .link: link, .toolTip: tip,
          .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        ])
        // A space between the two versions when the AI part does not bring one.
        if !piece.original.isEmpty, let first = piece.ai.first, !first.isWhitespace {
          append(" ", [.link: link, .toolTip: tip])
        }
        append(piece.ai, [
          .foregroundColor: NSColor.systemGreen, .link: link, .toolTip: tip,
          .backgroundColor: NSColor.systemGreen.withAlphaComponent(0.12),
        ])
      }
      ranges.append((change, NSRange(location: start, length: result.length - start)))
    }
    return (result, ranges)
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: AIDiffTextView?
    var ranges: [(change: Int, range: NSRange)] = []
    var isUpdating = false

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
      guard let url = link as? URL, url.scheme == "nativetongue-change", let change = url.host.flatMap(Int.init) else { return false }
      parent?.onToggle(change)
      return true
    }

    func textViewDidChangeSelection(_ notification: Notification) {
      guard !isUpdating, let textView = notification.object as? NSTextView else { return }
      let range = textView.selectedRange()
      let changes = range.length > 0 ? HunkDiff.changes(in: range, displayRanges: ranges) : []
      // Reported after the current update, never during it.
      DispatchQueue.main.async { [weak self] in self?.parent?.onSelect(changes) }
    }
  }
}
