import Flutter
import UIKit

/// See `LauncherIcon` in the app.
final class LauncherIcon {
  static let shared = LauncherIcon()

  /// The one that comes with the app. The others are the sets of the asset
  /// catalogue that have this name with a hyphen and their own behind it.
  private static let main = "main"
  private static let prefix = "AppIcon-"

  private var channel: FlutterMethodChannel?

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/icon", binaryMessenger: messenger)
    channel?.setMethodCallHandler { call, result in
      let app = UIApplication.shared
      switch call.method {
      case "chosen":
        result(app.alternateIconName.map { String($0.dropFirst(Self.prefix.count)) } ?? Self.main)
      case "choose":
        guard let name = (call.arguments as? [String: Any])?["name"] as? String,
          app.supportsAlternateIcons
        else { return result(false) }
        let icon = name == Self.main ? nil : Self.prefix + name
        // The system tells people about every change, also about none.
        if app.alternateIconName == icon { return result(true) }
        app.setAlternateIconName(icon) { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
