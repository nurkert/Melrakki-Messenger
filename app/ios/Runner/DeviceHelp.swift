import Flutter
import UIKit
import UniformTypeIdentifiers

/// See `DeviceHelp` in the app.
final class DeviceHelp {
  static let shared = DeviceHelp()

  private var channel: FlutterMethodChannel?
  /// The state of the clipboard right after a secret was put there.
  private var secret: Int?
  /// The system may ask the user first, and another app may still be busy.
  private let reading = DispatchQueue(label: "app.clipboard", qos: .userInitiated)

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
      case "copiedPicture":
        let types = call.arguments as? [String] ?? []
        self.reading.async {
          let bytes = Self.picture(on: .general, of: types)
          DispatchQueue.main.async { result(bytes.map { FlutterStandardTypedData(bytes: $0) }) }
        }
      case "stayAwake":
        UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// The bytes of the first of [types] that is there, as they were copied. Nil
  /// if there is none, for which nothing is read, and empty if they do not come.
  static func picture(on board: UIPasteboard, of types: [String]) -> Data? {
    guard let type = types.first(where: { board.contains(pasteboardTypes: [$0]) }) else { return nil }
    return board.data(forPasteboardType: type) ?? Data()
  }
}
