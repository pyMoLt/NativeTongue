import AppKit
import ComposableArchitecture
import HexCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Owns the macOS menu bar item, left-click SwiftUI panel popover, right-click
/// native context menu, and audio/video drag-and-drop onto the menu bar icon.
/// Uses `withObservationTracking` on `AppFeature` state — zero background timers.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
  private let store: StoreOf<AppFeature>
  /// The settings window; the Dictation Box and other panels do not count.
  private let mainWindow: () -> NSWindow?
  private let openSettings: () -> Void
  private let statusItem: NSStatusItem
  private let popover: NSPopover
  private var dropView: StatusBarInteractionView?
  private var observers: [NSObjectProtocol] = []
  private(set) var currentImageName = ""
  private(set) var currentAppIcon: AppIconChoice?
  private var isStopped = false

  init(store: StoreOf<AppFeature>, mainWindow: @escaping () -> NSWindow? = { nil }, openSettings: @escaping () -> Void) {
    self.store = store
    self.mainWindow = mainWindow
    self.openSettings = openSettings
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    popover = NSPopover()
    super.init()

    popover.behavior = .transient
    popover.animates = true
    popover.delegate = self
    // The panel's own backdrop fills the whole popover, arrow and edges included; otherwise the
    // system popover shows as a light rim above and below it.
    popover.hasFullSizeContent = true

    if let button = statusItem.button {
      button.imagePosition = .imageOnly
      button.setAccessibilityLabel(AppBrand.name)

      let overlay = StatusBarInteractionView(frame: button.bounds)
      overlay.autoresizingMask = [.width, .height]
      overlay.onLeftClick = { [weak self] in self?.handleLeftClick() }
      overlay.onRightClick = { [weak self] in self?.showContextMenu() }
      overlay.onFilesDropped = { [weak self] urls in self?.handleDroppedFiles(urls) }
      button.addSubview(overlay)
      dropView = overlay
    }

    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: .toggleMenuPanel, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.togglePopover() }
    })
    observers.append(center.addObserver(forName: .dismissMenuPanel, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.closePanel() }
    })

    observeStatusIcon()
    observeAppIcon()
  }

  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }

  func stop() {
    isStopped = true
    closePanel()
    NSStatusBar.system.removeStatusItem(statusItem)
  }

  // MARK: Panel popover

  /// Left click on the icon: an open settings window comes to the front on its own; without
  /// one the menu panel opens (or closes).
  func handleLeftClick() {
    let window = mainWindow()
    if Self.bringsWindowForward(panelShown: popover.isShown, windowVisible: window?.isVisible == true,
                                windowMinimized: window?.isMiniaturized == true), let window {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    togglePopover()
  }

  /// True when a click should only bring the settings window forward instead of the menu panel.
  nonisolated static func bringsWindowForward(panelShown: Bool, windowVisible: Bool, windowMinimized: Bool) -> Bool {
    !panelShown && windowVisible && !windowMinimized
  }

  func togglePopover() {
    if popover.isShown {
      closePanel()
    } else {
      showPopover()
    }
  }

  func showPopover() {
    guard let button = statusItem.button else { return }
    let root = MenuPanelView(
      store: store,
      openSettings: { [weak self] in
        self?.closePanel()
        self?.openSettings()
      },
      onClose: { [weak self] in
        self?.closePanel()
      }
    )
    let controller = NSHostingController(rootView: root)
    controller.sizingOptions = .preferredContentSize
    popover.contentViewController = controller
    popover.appearance = resolvedAppearance(for: store.hexSettings.appearance.colorScheme)
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    // Activate and focus the popover window so in-panel keyboard shortcuts (⌘1..3, ⌘C, etc.) work immediately.
    NSApp.activate(ignoringOtherApps: true)
    popover.contentViewController?.view.window?.makeKey()
  }

  func closePanel() {
    if popover.isShown {
      popover.performClose(nil)
    }
    popover.contentViewController = nil
  }

  func popoverDidClose(_ notification: Notification) {
    popover.contentViewController = nil
  }

  // MARK: Right-click context menu

  private func showContextMenu() {
    closePanel()
    guard let button = statusItem.button else { return }
    let menu = buildContextMenu()
    statusItem.menu = menu
    button.performClick(nil)
    statusItem.menu = nil
  }

  private func buildContextMenu() -> NSMenu {
    let menu = NSMenu()
    let mode = store.hexSettings.dictationMode

    for candidate in [DictationMode.normal, .literal, .streaming] {
      let item = NSMenuItem(title: candidate.shortName.uiLocalized, action: #selector(selectMode(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = candidate.rawValue
      item.state = (mode == candidate) ? .on : .off
      menu.addItem(item)
    }

    menu.addItem(.separator())

    let copyItem = NSMenuItem(title: String(localized: "Copy Last Transcript"), action: #selector(copyLastTranscript), keyEquivalent: "")
    copyItem.target = self
    copyItem.isEnabled = hasLatestTranscript()
    menu.addItem(copyItem)

    let boxItem = NSMenuItem(title: String(localized: "Dictation Box"), action: #selector(openDictationBox), keyEquivalent: "")
    boxItem.target = self
    menu.addItem(boxItem)

    let fileItem = NSMenuItem(title: String(localized: "Transcribe File…"), action: #selector(openFilesTab), keyEquivalent: "")
    fileItem.target = self
    menu.addItem(fileItem)

    if store.modelStatus.loadedModel != nil || store.activity.llm.modelID != nil {
      let unloadItem = NSMenuItem(title: String(localized: "Unload Models"), action: #selector(unloadModels), keyEquivalent: "")
      unloadItem.target = self
      menu.addItem(unloadItem)
    }

    menu.addItem(.separator())

    let historyItem = NSMenuItem(title: String(localized: "History"), action: #selector(openHistoryTab), keyEquivalent: "")
    historyItem.target = self
    menu.addItem(historyItem)

    let settingsItem = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettingsFromMenu), keyEquivalent: ",")
    settingsItem.target = self
    menu.addItem(settingsItem)

    menu.addItem(.separator())

    let quitItem = NSMenuItem(title: String(localized: "Quit \(AppBrand.name)"), action: #selector(quitApp), keyEquivalent: "q")
    quitItem.target = self
    menu.addItem(quitItem)

    return menu
  }

  private func hasLatestTranscript() -> Bool {
    @Shared(.lastTranscript) var lastTranscript: LastTranscript? = nil
    @Shared(.transcriptionHistory) var history: TranscriptionHistory
    return lastTranscript != nil || !history.history.isEmpty
  }

  @objc private func selectMode(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String, let mode = DictationMode(rawValue: raw) else { return }
    store.send(.settings(.setDictationMode(mode)))
  }

  @objc private func copyLastTranscript() {
    store.send(.copyLastTranscript)
  }

  @objc private func openDictationBox() {
    store.send(.toggleDictationBox)
  }

  @objc private func openFilesTab() {
    store.send(.setActiveTab(.files))
    openSettings()
  }

  @objc private func unloadModels() {
    store.send(.unloadAllModels)
  }

  @objc private func openHistoryTab() {
    store.send(.setActiveTab(.history))
    openSettings()
  }

  @objc private func openSettingsFromMenu() {
    openSettings()
  }

  @objc private func quitApp() {
    NSApplication.shared.terminate(nil)
  }

  // MARK: Drag and drop

  private func handleDroppedFiles(_ urls: [URL]) {
    let supported = urls.filter { AudioImportFileValidator.isSupportedAudioFile($0) }
    guard !supported.isEmpty else { return }
    closePanel()
    store.send(.openFiles(supported))
    openSettings()
  }

  // MARK: Live status icon observation (zero polling)

  private func observeStatusIcon() {
    guard !isStopped else { return }
    let imageName = withObservationTracking {
      let icon = store.hexSettings.appearance.menuBarIcon
      if store.transcription.isRecording || store.transcription.isStreaming { return icon.assetName(.recording) }
      if store.transcription.isTranscribing { return icon.assetName(.processing) }
      return icon.assetName(store.hexSettings.dictationMode == .literal ? .literal : .idle)
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.observeStatusIcon()
      }
    }
    if imageName != currentImageName {
      currentImageName = imageName
      if let image = NSImage(named: imageName) {
        image.isTemplate = true
        statusItem.button?.image = image
      }
    }
  }

  /// Dock and app switcher icon (Appearance → Icons); the standard choice restores the bundle's
  /// icon. Finder and Launchpad always show the bundle's icon.
  private func observeAppIcon() {
    guard !isStopped else { return }
    let choice = withObservationTracking {
      store.hexSettings.appearance.appIcon
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.observeAppIcon()
      }
    }
    guard choice != currentAppIcon else { return }
    currentAppIcon = choice
    NSApp.applicationIconImage = choice.assetName.flatMap { NSImage(named: $0) }
  }

  private func resolvedAppearance(for scheme: AppearanceColorScheme) -> NSAppearance? {
    switch scheme {
    case .system: nil
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    }
  }
}

/// Overlay inside `NSStatusBarButton` that routes left clicks, right/Ctrl clicks,
/// and audio/video file drag-and-drop without interfering with system highlight visuals.
private final class StatusBarInteractionView: NSView {
  var onLeftClick: (() -> Void)?
  var onRightClick: (() -> Void)?
  var onFilesDropped: (([URL]) -> Void)?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    registerForDraggedTypes([.fileURL])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) {
      onRightClick?()
    } else {
      onLeftClick?()
    }
  }

  override func rightMouseDown(with event: NSEvent) {
    onRightClick?()
  }

  // MARK: NSDraggingDestination

  private func supportedURLs(from info: NSDraggingInfo) -> [URL] {
    let classes: [AnyClass] = [NSURL.self]
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    guard let urls = info.draggingPasteboard.readObjects(forClasses: classes, options: options) as? [URL] else {
      return []
    }
    return urls.filter { AudioImportFileValidator.isSupportedAudioFile($0) }
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let valid = !supportedURLs(from: sender).isEmpty
    if valid {
      (superview as? NSStatusBarButton)?.highlight(true)
      return .copy
    }
    return []
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    (superview as? NSStatusBarButton)?.highlight(false)
  }

  override func draggingEnded(_ sender: NSDraggingInfo) {
    (superview as? NSStatusBarButton)?.highlight(false)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    (superview as? NSStatusBarButton)?.highlight(false)
    let urls = supportedURLs(from: sender)
    guard !urls.isEmpty else { return false }
    onFilesDropped?(urls)
    return true
  }
}
