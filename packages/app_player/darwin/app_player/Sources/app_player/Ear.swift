// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
  import AVFoundation
  import Flutter
  import UIKit
  import os

  /// The sensor beside the earpiece and the way of the sound. When it is used is
  /// decided in `lib/src/ear/ear_listening.dart`. Everything here runs on the
  /// main thread.
  final class Ear: NSObject {
    /// Whether the session has the settings for the earpiece.
    private(set) var isAtEar = false

    private let channel: FlutterMethodChannel
    /// Sets the session as what plays needs it.
    private let onGivenBack: () -> Void
    /// Pauses what is heard, because the loudspeaker would have it now.
    private let onLoud: () -> Void
    private var isWatching = false
    /// Counts the ways to the ear and back.
    private var turn = 0
    /// Dart waits for it until the sound has its way to the ear.
    private var arrival: FlutterResult?
    /// Turned off while something was near. What it says then can be old.
    private var isStale = false
    private var background = UIBackgroundTaskIdentifier.invalid
    /// Only codes and kinds of routes, never the name of a device.
    private let log = Logger(subsystem: "app.player", category: "ear")

    private var session: AVAudioSession { .sharedInstance() }

    /// The sound may take so long. Less than Dart waits.
    private static let patience = 1.5

    init(
      messenger: FlutterBinaryMessenger, onLoud: @escaping () -> Void,
      onGivenBack: @escaping () -> Void
    ) {
      channel = FlutterMethodChannel(name: "app/ear", binaryMessenger: messenger)
      self.onLoud = onLoud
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
        self, selector: #selector(wasLeft), name: UIApplication.didEnterBackgroundNotification,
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
    var isFree: Bool {
      session.currentRoute.outputs.allSatisfy {
        $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver
      }
    }

    private var route: String {
      session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ", ")
    }

    private func watch(_ isOn: Bool) {
      isWatching = isOn
      let device = UIDevice.current
      if !isOn { return rest() }
      guard Self.isThere, isFree else { return channel.invokeMethod("taken", arguments: nil) }
      device.isProximityMonitoringEnabled = true
      if device.proximityState && !isStale { sensorChanged() }
    }

    /// Turned off while something is near, the sensor goes on saying so even when
    /// it has left, and the screen would shine at the ear. So it waits. Signal and
    /// Telegram do the same.
    private func rest() {
      let device = UIDevice.current
      if !device.proximityState || isStale { device.isProximityMonitoringEnabled = false }
      if !device.isProximityMonitoringEnabled { endBackground() }
    }

    @objc private func sensorChanged() {
      if !UIDevice.current.proximityState { isStale = false }
      guard isWatching else { return rest() }
      channel.invokeMethod("near", arguments: UIDevice.current.proximityState)
    }

    /// Something can still be near, for example when the phone is locked at the
    /// ear. The app is told that it has left only while it runs, so it asks for
    /// some seconds. Then the sensor is turned off all the same: a phone that goes
    /// dark in the hand is worse than one lift that is not noticed.
    @objc private func wasLeft() {
      if isWatching || isAtEar { onLoud() }
      isWatching = false
      guard UIDevice.current.isProximityMonitoringEnabled else { return }
      if background == .invalid {
        background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.giveUp() }
      }
      if background == .invalid { giveUp() } else { rest() }
    }

    private func giveUp() {
      isStale = UIDevice.current.proximityState
      UIDevice.current.isProximityMonitoringEnabled = false
      endBackground()
    }

    private func endBackground() {
      if background == .invalid { return }
      UIApplication.shared.endBackgroundTask(background)
      background = .invalid
    }

    /// While the app was away nobody told it that the phone has left the ear.
    @objc private func cameBack() {
      endBackground()
      if !isWatching { rest() }
    }

    /// Not on the main thread.
    @objc private func routeChanged(_ note: Notification) {
      let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
      DispatchQueue.main.async { [weak self] in self?.look(after: reason) }
    }

    private func look(after reason: UInt) {
      let isLoud = session.currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
      if arrival != nil {
        if hasArrived { arrived(true) }
      } else if isLoud
        && (isAtEar || reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue) {
        // Headphones that were taken off, or whatever else took it from the ear.
        log.notice("paused, reason \(reason), route \(self.route, privacy: .public)")
        onLoud()
      }
      if isWatching && !isFree { channel.invokeMethod("taken", arguments: nil) }
    }

    /// Only this category reaches the earpiece. It could record as well, but the
    /// microphone opens, and the system asks and shows a sign, only when
    /// something is recorded, and nothing here does. What is connected meanwhile
    /// still gets the sound, because of the options.
    private func toEar(_ result: @escaping FlutterResult) {
      arrived(false)
      turn += 1
      isAtEar = true
      do {
        try session.setCategory(
          .playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .allowAirPlay])
        try session.setActive(true)
        try session.overrideOutputAudioPort(.none)
      } catch {
        log.error("no way to the ear, error \((error as NSError).code)")
        return result(false)
      }
      // The screen is dark, but the phone would still lock itself.
      UIApplication.shared.isIdleTimerDisabled = true
      arrival = result
      if hasArrived { return arrived(true) }
      // Otherwise iOS tells when the route has changed, see `look`.
      let turn = self.turn
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
        guard let self, turn == self.turn, self.arrival != nil else { return }
        self.arrived(self.hasArrived)
      }
    }

    private var hasArrived: Bool {
      let outputs = session.currentRoute.outputs
      return !outputs.isEmpty && !outputs.contains { $0.portType == .builtInSpeaker }
    }

    private func arrived(_ isThere: Bool) {
      guard let arrival else { return }
      self.arrival = nil
      log.notice("at the ear \(isThere), route \(self.route, privacy: .public)")
      arrival(isThere)
    }

    private func giveBack() {
      arrived(false)
      turn += 1
      isAtEar = false
      UIApplication.shared.isIdleTimerDisabled = false
      onGivenBack()
    }
  }
#endif
