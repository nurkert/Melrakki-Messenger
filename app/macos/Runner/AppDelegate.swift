import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  /// It goes on in the Dock, or nobody would hear of new messages.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  /// A click in the Dock, or the app opened once more.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows: Bool
  ) -> Bool {
    if !hasVisibleWindows { sender.showMainWindow() }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    urls.last.map(SystemLinks.shared.open)
    application.showMainWindow()
  }
}

extension NSApplication {
  /// Also one that was closed or lies in the Dock. There is only this one.
  func showMainWindow() {
    guard let window = windows.first(where: { $0 is MainFlutterWindow }) else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    activate(ignoringOtherApps: true)
  }
}

/// Hands Matrix links from other apps to the app, see `SystemLinks` there. One
/// that opened the app waits here until somebody asks for it.
final class SystemLinks {
  static let shared = SystemLinks()

  private var channel: FlutterMethodChannel?
  private var waiting: String?
  private var isHeard = false

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/links", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "take" else {
        return result(FlutterMethodNotImplemented)
      }
      self.isHeard = true
      result(self.waiting)
      self.waiting = nil
    }
  }

  func open(_ url: URL) {
    guard url.scheme?.lowercased() == "matrix" else { return }
    if isHeard {
      channel?.invokeMethod("open", arguments: url.absoluteString)
    } else {
      waiting = url.absoluteString
    }
  }
}
