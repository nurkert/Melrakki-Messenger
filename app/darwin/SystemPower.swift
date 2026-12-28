// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Tells `SystemPower` in the app whether the low power mode is on. The same
/// file for iOS and macOS.
final class SystemPower {
  static let shared = SystemPower()

  private var channel: FlutterMethodChannel?
  private var observer: NSObjectProtocol?

  private var isSaving: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/power", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "saving" else {
        return result(FlutterMethodNotImplemented)
      }
      result(self.isSaving)
    }
    guard observer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      self.channel?.invokeMethod("saving", arguments: self.isSaving)
    }
  }
}
