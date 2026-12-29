import Cocoa
import FlutterMacOS

/// See `LauncherIcon` in the app. Only the icon in the Dock, while the app runs:
/// another one for good would have to be written into the app, and that breaks
/// its signature.
final class LauncherIcon {
  static let shared = LauncherIcon()

  private var channel: FlutterMethodChannel?

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/icon", binaryMessenger: messenger)
    channel?.setMethodCallHandler { call, result in
      guard call.method == "choose", let values = call.arguments as? [String: Any] else {
        return result(FlutterMethodNotImplemented)
      }
      guard let picture = values["picture"] as? FlutterStandardTypedData else {
        // Nothing shows the icon of the app itself.
        NSApplication.shared.applicationIconImage = nil
        return result(true)
      }
      guard let image = NSImage(data: picture.data) else { return result(false) }
      NSApplication.shared.applicationIconImage = image
      result(true)
    }
  }
}
