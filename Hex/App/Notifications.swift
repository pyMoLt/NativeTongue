import Foundation

extension NSNotification.Name {
  /// Posted when app mode settings change (dock icon visibility, etc.)
  static let updateAppMode = NSNotification.Name("UpdateAppMode")
  static let presentSettingsWindow = NSNotification.Name("PresentSettingsWindow")
  /// Opens or closes the menu bar panel (e.g. from the global panel shortcut).
  static let toggleMenuPanel = NSNotification.Name("NativeTongue.toggleMenuPanel")
  /// Closes the menu bar panel before opening another window.
  static let dismissMenuPanel = NSNotification.Name("NativeTongue.dismissMenuPanel")
  /// Shows the brief, click-through glass HUD pill (userInfo["payload"] as ModeHUDPayload).
  static let showModeHUD = NSNotification.Name("NativeTongue.showModeHUD")
}
