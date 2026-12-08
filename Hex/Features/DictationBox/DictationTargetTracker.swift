import AppKit
import ApplicationServices
import Foundation

/// A running macOS app that the dictation box can paste into.
struct ExternalAppTarget: Equatable, Sendable, Identifiable {
  var bundleID: String
  var name: String
  var pid: pid_t

  var id: String { "\(bundleID)#\(pid)" }
}

/// Where the dictation box inserts text when confirmed.
enum InsertDestination: Equatable, Sendable {
  /// The app (and focused text field) that was active when the box opened.
  case origin
  /// Whichever non-NativeTongue app was activated most recently while the box stayed open.
  case frontmost
  /// A specific running app chosen from the destination menu.
  case app(ExternalAppTarget)
}

/// Tracks the original app/window/text-field when the dictation box opens, plus
/// the most recently active external app via `NSWorkspace` notifications (0 polling).
/// Never reads or logs text field contents.
@MainActor
final class DictationTargetTracker {
  static let shared = DictationTargetTracker()

  private(set) var originApp: ExternalAppTarget?
  private(set) var latestExternalApp: ExternalAppTarget?
  private var originWindow: AXUIElement?
  private var originElement: AXUIElement?
  private var workspaceObserver: NSObjectProtocol?

  private var ownBundleID: String? { Bundle.main.bundleIdentifier }
  private var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

  private init() {}

  /// Captures the currently frontmost external app + its focused Accessibility
  /// window and text field, and begins event-driven tracking of app switches.
  @discardableResult
  func captureOrigin(fallbackBundleID: String? = nil, fallbackAppName: String? = nil) -> ExternalAppTarget? {
    stopObserving()
    originWindow = nil
    originElement = nil
    latestExternalApp = nil

    if let front = NSWorkspace.shared.frontmostApplication, !isOwnApp(front),
       let bundleID = front.bundleIdentifier {
      let target = ExternalAppTarget(
        bundleID: bundleID,
        name: front.localizedName ?? bundleID,
        pid: front.processIdentifier
      )
      originApp = target
      captureAccessibilityFocus(for: front.processIdentifier)
    } else if let bundleID = fallbackBundleID,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
              !isOwnApp(app) {
      let target = ExternalAppTarget(
        bundleID: bundleID,
        name: fallbackAppName ?? app.localizedName ?? bundleID,
        pid: app.processIdentifier
      )
      originApp = target
    } else if let bundleID = fallbackBundleID {
      originApp = ExternalAppTarget(bundleID: bundleID, name: fallbackAppName ?? bundleID, pid: 0)
    } else {
      originApp = nil
    }

    startObserving()
    return originApp
  }

  /// Running regular apps other than NativeTongue, for the destination picker menu.
  func runningExternalApps() -> [ExternalAppTarget] {
    NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular && !isOwnApp($0) && !$0.isTerminated }
      .compactMap { app in
        guard let bundleID = app.bundleIdentifier else { return nil }
        return ExternalAppTarget(
          bundleID: bundleID,
          name: app.localizedName ?? bundleID,
          pid: app.processIdentifier
        )
      }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  /// Activates `target` and, when `restoreOriginFocus` is true and the target matches
  /// the captured origin PID, raises the original window and re-focuses the original
  /// text field if still alive. Returns `false` if the target app is no longer running.
  func activateAndRestoreFocus(
    bundleID: String?,
    pid: pid_t?,
    restoreOriginFocus: Bool
  ) async -> Bool {
    let app: NSRunningApplication?
    if let pid, pid > 0, let byPID = NSRunningApplication(processIdentifier: pid), !byPID.isTerminated {
      app = byPID
    } else if let bundleID {
      app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { !$0.isTerminated }
    } else {
      app = nil
    }
    guard let app else { return false }

    app.activate()
    let targetPID = app.processIdentifier
    let deadline = ContinuousClock.now + .milliseconds(800)
    while NSWorkspace.shared.frontmostApplication?.processIdentifier != targetPID, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }

    if restoreOriginFocus, let origin = originApp, origin.pid == targetPID {
      if let window = originWindow {
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
      }
      if let element = originElement {
        _ = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
      }
    }
    try? await Task.sleep(for: .milliseconds(80))
    return true
  }

  /// Clears stored AX references and stops observing workspace activation events.
  func clear() {
    stopObserving()
    originApp = nil
    latestExternalApp = nil
    originWindow = nil
    originElement = nil
  }

  private func isOwnApp(_ app: NSRunningApplication) -> Bool {
    app.processIdentifier == ownPID || (ownBundleID != nil && app.bundleIdentifier == ownBundleID)
  }

  private func captureAccessibilityFocus(for pid: pid_t) {
    let system = AXUIElementCreateSystemWide()
    var focusedRef: CFTypeRef?
    if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
       let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() {
      let element = focusedRef as! AXUIElement
      var elementPID: pid_t = 0
      if AXUIElementGetPid(element, &elementPID) == .success, elementPID == pid {
        originElement = element
        var windowRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &windowRef) == .success,
           let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() {
          originWindow = (windowRef as! AXUIElement)
        }
      }
    }
    if originWindow == nil {
      let appElement = AXUIElementCreateApplication(pid)
      var windowRef: CFTypeRef?
      if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
         let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() {
        originWindow = (windowRef as! AXUIElement)
      }
    }
  }

  private func startObserving() {
    workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      MainActor.assumeIsolated {
        guard let self,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              !self.isOwnApp(app),
              let bundleID = app.bundleIdentifier
        else { return }
        let target = ExternalAppTarget(
          bundleID: bundleID,
          name: app.localizedName ?? bundleID,
          pid: app.processIdentifier
        )
        self.latestExternalApp = target
        NotificationCenter.default.post(name: .dictationBoxExternalAppChanged, object: nil)
      }
    }
  }

  private func stopObserving() {
    if let observer = workspaceObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      workspaceObserver = nil
    }
  }
}

extension Notification.Name {
  static let dictationBoxExternalAppChanged = Notification.Name("LocalASR.dictationBoxExternalAppChanged")
  static let dictationBoxPinChanged = Notification.Name("LocalASR.dictationBoxPinChanged")
}
