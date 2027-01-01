import Cocoa
import FlutterMacOS

/// See `DeviceHelp` in the app.
final class DeviceHelp {
  static let shared = DeviceHelp()

  private var channel: FlutterMethodChannel?
  /// The state of the clipboard right after a secret was put there.
  private var secret: Int?
  private var activity: NSObjectProtocol?
  private var attention: NSObjectProtocol?
  private var ending: NSObjectProtocol?

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/device_help", binaryMessenger: messenger)
    if ending == nil {
      // The system deletes nothing by itself here.
      ending = NotificationCenter.default.addObserver(
        forName: NSApplication.willTerminateNotification, object: nil, queue: nil
      ) { [weak self] _ in self?.forget() }
    }
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(false) }
      switch call.method {
      case "copySecret":
        guard let values = call.arguments as? [String: Any], let text = values["text"] as? String,
          let seconds = values["seconds"] as? Int
        else { return result(false) }
        let isCopied = self.copy(text)
        let copied = self.secret
        // By the clock: the other one stands still while the Mac sleeps.
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + .seconds(seconds)) { [weak self] in
          if copied == self?.secret { self?.forget() }
        }
        result(isCopied)
      case "forgetSecret":
        self.forget()
        result(true)
      case "copiedPicture":
        let bytes = Self.picture(on: .general, of: call.arguments as? [String] ?? [])
        result(bytes.map { FlutterStandardTypedData(bytes: $0) })
      case "stayAwake":
        self.stayAwake(call.arguments as? Bool ?? false)
        result(true)
      case "stayAttentive":
        self.stayAttentive(call.arguments as? Bool ?? false)
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// The bytes of the first of [types] that is there, as they were copied. Nil
  /// if there is none, for which nothing is read, and empty if they do not come.
  static func picture(on board: NSPasteboard, of types: [String]) -> Data? {
    let types = types.map { NSPasteboard.PasteboardType($0) }
    guard let type = types.first(where: { board.types?.contains($0) ?? false }) else { return nil }
    return board.data(forType: type) ?? Data()
  }

  private func copy(_ text: String) -> Bool {
    let board = NSPasteboard.general
    // Not to other devices.
    board.prepareForNewContents(with: .currentHostOnly)
    // What managers of the clipboard have agreed on: do not show or keep it.
    let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    board.addTypes([.string, concealed], owner: nil)
    let isCopied = board.setString(text, forType: .string)
    board.setString("", forType: concealed)
    secret = board.changeCount
    return isCopied
  }

  /// The number says whether it is still ours, without reading anything.
  private func forget() {
    if secret == NSPasteboard.general.changeCount { NSPasteboard.general.clearContents() }
    secret = nil
  }

  /// Without this, App Nap delays every timer of an app without a visible window.
  private func stayAttentive(_ on: Bool) {
    if let attention { ProcessInfo.processInfo.endActivity(attention) }
    attention =
      on
      ? ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Listening for new messages")
      : nil
  }

  private func stayAwake(_ on: Bool) {
    if let activity { ProcessInfo.processInfo.endActivity(activity) }
    activity =
      on
      ? ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Encrypting everything anew")
      : nil
  }
}
