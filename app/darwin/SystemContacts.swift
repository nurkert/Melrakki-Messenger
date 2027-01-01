// SPDX-License-Identifier: AGPL-3.0-or-later
import Contacts
import Foundation

#if os(iOS)
  import Flutter
  import UIKit
#else
  import AppKit
  import FlutterMacOS
#endif

/// Reads the contacts of the system for `SystemContacts` in the app. It never
/// writes, asks for access only when it is told to, and logs nothing: an entry
/// is somebody's address and number. The same file for iOS and macOS.
final class SystemContacts {
  static let shared = SystemContacts()

  private var channel: FlutterMethodChannel?
  private var observer: NSObjectProtocol?
  private let store = CNContactStore()

  /// Reading many entries takes longer than a frame.
  private let queue = DispatchQueue(label: "app.contacts", qos: .userInitiated)

  private var access: String {
    let status = CNContactStore.authorizationStatus(for: .contacts)
    switch status {
    case .notDetermined: return "unknown"
    case .restricted: return "restricted"
    case .denied: return "denied"
    case .authorized: return "granted"
    // Only some entries, from iOS 18 on. Older tools do not know the name.
    default: return status.rawValue == 4 ? "limited" : "denied"
    }
  }

  private var mayRead: Bool { access == "granted" || access == "limited" }

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/contacts", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      switch call.method {
      case "access": result(self.access)
      case "ask": self.ask(result)
      case "read": self.read(result)
      case "picture": self.picture(call.arguments as? String, result)
      case "settings": self.openSettings(result)
      default: result(FlutterMethodNotImplemented)
      }
    }
    guard observer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: .CNContactStoreDidChange, object: nil, queue: .main
    ) { [weak self] _ in
      self?.channel?.invokeMethod("changed", arguments: nil)
    }
  }

  private func ask(_ result: @escaping FlutterResult) {
    store.requestAccess(for: .contacts) { [weak self] _, _ in
      DispatchQueue.main.async { result(self?.access ?? "denied") }
    }
  }

  /// Names, numbers, mail addresses and whether there is a picture. Nothing
  /// else is asked for, so the system hands out nothing else.
  private func read(_ result: @escaping FlutterResult) {
    guard mayRead else { return result(nil) }
    queue.async { [store] in
      let keys: [CNKeyDescriptor] = [
        CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
        CNContactNicknameKey as CNKeyDescriptor,
        CNContactOrganizationNameKey as CNKeyDescriptor,
        CNContactPhoneNumbersKey as CNKeyDescriptor,
        CNContactEmailAddressesKey as CNKeyDescriptor,
        CNContactThumbnailImageDataKey as CNKeyDescriptor,
      ]
      var entries: [[String: Any]] = []
      do {
        try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
          autoreleasepool {
            let full = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
            let name = [full, contact.nickname, contact.organizationName]
              .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            var entry: [String: Any] = [
              "id": contact.identifier,
              "name": name ?? "",
              "numbers": contact.phoneNumbers.map { $0.value.stringValue },
              "addresses": contact.emailAddresses.map { $0.value as String },
            ]
            if let picture = contact.thumbnailImageData {
              entry["picture"] = Self.mark(of: picture)
            }
            entries.append(entry)
          }
        }
      } catch {
        // What exactly went wrong could name an entry.
        return DispatchQueue.main.async {
          result(FlutterError(code: "unread", message: nil, details: nil))
        }
      }
      let region = (Locale.current as NSLocale).object(forKey: .countryCode) as? String ?? ""
      DispatchQueue.main.async {
        result(["region": region, "entries": entries])
      }
    }
  }

  private func picture(_ id: String?, _ result: @escaping FlutterResult) {
    guard let id, mayRead else { return result(nil) }
    queue.async { [store] in
      let contact = try? store.unifiedContact(
        withIdentifier: id,
        keysToFetch: [CNContactThumbnailImageDataKey as CNKeyDescriptor])
      let data = contact?.thumbnailImageData.map { FlutterStandardTypedData(bytes: $0) }
      DispatchQueue.main.async { result(data) }
    }
  }

  /// Changes with the picture, and says nothing about it. Only to see that it is
  /// another one.
  private static func mark(of picture: Data) -> String {
    var sum: UInt32 = 0
    for byte in picture { sum = sum &* 31 &+ UInt32(byte) }
    return "\(picture.count)-\(sum)"
  }

  private func openSettings(_ result: @escaping FlutterResult) {
    #if os(iOS)
      guard let url = URL(string: UIApplication.openSettingsURLString) else { return result(false) }
      UIApplication.shared.open(url) { result($0) }
    #else
      let page = "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts"
      result(URL(string: page).map { NSWorkspace.shared.open($0) } ?? false)
    #endif
  }
}
