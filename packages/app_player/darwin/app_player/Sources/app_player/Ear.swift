// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
  import AVFoundation
  import Flutter
  import UIKit

  /// The sensor beside the earpiece and the way of the sound. When it is used is
  /// decided in `lib/src/ear/ear_listening.dart`. Everything here runs on the
  /// main thread.
  final class Ear: NSObject {
    /// Whether the session has the settings for the earpiece.
    private(set) var isAtEar = false

    private let channel: FlutterMethodChannel
    /// Sets the session as what plays needs it.
    private let onGivenBack: () -> Void
    private var isWatching = false
    /// Counts the ways to the ear and back.
    private var turn = 0

    private var session: AVAudioSession { .sharedInstance() }

    init(messenger: FlutterBinaryMessenger, onGivenBack: @escaping () -> Void) {
      channel = FlutterMethodChannel(name: "app/ear", binaryMessenger: messenger)
      self.onGivenBack = onGivenBack
      super.init()
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self else { return result(false) }
        switch call.method {
        case "isThere": result(Self.isThere)
        case "watch":
          self.watch(call.arguments as? Bool ?? false)
          result(true)
        case "ear" where call.arguments as? Bool ?? false: self.toEar(result)
        case "ear":
          self.giveBack()
          result(true)
        default: result(FlutterMethodNotImplemented)
        }
      }
      let center = NotificationCenter.default
      center.addObserver(
        self, selector: #selector(sensorChanged),
        name: UIDevice.proximityStateDidChangeNotification, object: nil)
      center.addObserver(
        self, selector: #selector(cameBack), name: UIApplication.didBecomeActiveNotification,
        object: nil)
      center.addObserver(
        self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification,
        object: nil)
    }

    /// Ends what an earlier start of the Dart side has left.
    func reset() {
      watch(false)
      if isAtEar { giveBack() }
    }

    /// Every iPhone has both, and nothing else does. Whether there is a sensor
    /// could only be asked by turning it on.
    private static var isThere: Bool {
      !ProcessInfo.processInfo.isiOSAppOnMac && UIDevice.current.model.hasPrefix("iPhone")
    }

    /// Nothing that somebody has connected gets the sound.
    private var isFree: Bool {
      session.currentRoute.outputs.allSatisfy {
        $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver
      }
    }

    private func watch(_ isOn: Bool) {
      isWatching = isOn
      let device = UIDevice.current
      if !isOn { return rest() }
      guard isFree else { return channel.invokeMethod("taken", arguments: nil) }
      device.isProximityMonitoringEnabled = true
      if device.proximityState { sensorChanged() }
    }

    /// Turned off while something is near, the sensor goes on saying so even when
    /// it has left, and the screen would shine at the ear. So it waits. Signal and
    /// Telegram do the same.
    private func rest() {
      let device = UIDevice.current
      if !device.proximityState { device.isProximityMonitoringEnabled = false }
    }

    @objc private func sensorChanged() {
      guard isWatching else { return rest() }
      channel.invokeMethod("near", arguments: UIDevice.current.proximityState)
    }

    /// While the app was away nobody told it that the phone has left the ear.
    @objc private func cameBack() {
      if !isWatching { rest() }
    }

    /// Not on the main thread.
    @objc private func routeChanged() {
      DispatchQueue.main.async { [weak self] in
        guard let self, self.isWatching, !self.isFree else { return }
        self.channel.invokeMethod("taken", arguments: nil)
      }
    }

    /// Only this category reaches the earpiece. It could record as well, but the
    /// microphone opens, and the system asks and shows a sign, only when
    /// something is recorded, and nothing here does. What is connected meanwhile
    /// still gets the sound, because of the options.
    private func toEar(_ result: @escaping FlutterResult) {
      turn += 1
      isAtEar = true
      do {
        try session.setCategory(
          .playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .allowAirPlay])
        try session.setActive(true)
        try session.overrideOutputAudioPort(.none)
      } catch { return result(false) }
      // The screen is dark, but the phone would still lock itself.
      UIApplication.shared.isIdleTimerDisabled = true
      arrive(turn, looks: 10, result)
    }

    private func arrive(_ turn: Int, looks: Int, _ result: @escaping FlutterResult) {
      guard turn == self.turn, looks > 0 else { return result(false) }
      let outputs = session.currentRoute.outputs
      if !outputs.isEmpty, !outputs.contains(where: { $0.portType == .builtInSpeaker }) {
        return result(true)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
        guard let self else { return result(false) }
        self.arrive(turn, looks: looks - 1, result)
      }
    }

    private func giveBack() {
      turn += 1
      isAtEar = false
      UIApplication.shared.isIdleTimerDisabled = false
      onGivenBack()
    }
  }
#endif
