import Flutter
import UIKit
import UniformTypeIdentifiers

/// See `DeviceHelp` in the app.
final class DeviceHelp {
  static let shared = DeviceHelp()

  private var channel: FlutterMethodChannel?
  /// The state of the clipboard right after a secret was put there.
  private var secret: Int?

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/device_help", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(false) }
      switch call.method {
      case "copySecret":
        guard let values = call.arguments as? [String: Any], let text = values["text"] as? String,
          let seconds = values["seconds"] as? Int
        else { return result(false) }
        // Not to other devices, and the system itself deletes it in time.
        UIPasteboard.general.setItems(
          [[UTType.utf8PlainText.identifier: text]],
          options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: TimeInterval(seconds))])
        self.secret = UIPasteboard.general.changeCount
        result(true)
      case "forgetSecret":
        // The number says whether it is still ours, without reading anything.
        if self.secret == UIPasteboard.general.changeCount { UIPasteboard.general.items = [] }
        self.secret = nil
        result(true)
      case "stayAwake":
        UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
