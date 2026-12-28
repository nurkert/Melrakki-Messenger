// SPDX-License-Identifier: AGPL-3.0-or-later
package app.player;

import android.content.Context;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import androidx.annotation.NonNull;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The sensor beside the earpiece, the dark screen, and whether the sound goes to the ear. When they
 * are used is decided in lib/src/ear/ear_listening.dart. All on the main thread.
 *
 * <p>Nothing here changes the settings of the whole phone: neither the mode of a call nor its
 * loudspeaker. The players say that they play a voice as in a call, and Android leads that to the
 * earpiece. So nothing stays behind if the app ends, whatever the reason.
 */
final class Ear extends AudioDeviceCallback
    implements SensorEventListener, MethodChannel.MethodCallHandler {
  /** So long the screen may be dark if nobody gives it back. Every lift begins anew. */
  private static final long LONGEST = 30 * 60 * 1000;

  private static final float NEAR = 5; // centimetres; many sensors only know near and far

  private final MethodChannel channel;
  private final AudioManager audio;
  private final SensorManager sensors;
  private final Sensor sensor;
  private final PowerManager power;
  private final Runnable onTurned;
  private PowerManager.WakeLock screen;
  private boolean isWatching;
  private Boolean isNear;
  private boolean isAtEar;

  /** onTurned is called when the way of the sound has changed. */
  Ear(Context context, BinaryMessenger messenger, Runnable onTurned) {
    this.onTurned = onTurned;
    audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
    sensors = (SensorManager) context.getSystemService(Context.SENSOR_SERVICE);
    power = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
    sensor = sensors == null ? null : sensors.getDefaultSensor(Sensor.TYPE_PROXIMITY);
    channel = new MethodChannel(messenger, "app/ear");
    channel.setMethodCallHandler(this);
  }

  /** Null if there is none. */
  AudioDeviceInfo earpiece() {
    for (AudioDeviceInfo device : audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
      if (device.getType() == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE) return device;
    }
    return null;
  }

  boolean isAtEar() {
    return isAtEar;
  }

  /** Gives everything back. */
  void reset() {
    watch(false);
    turn(false);
  }

  void close() {
    reset();
    channel.setMethodCallHandler(null);
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    boolean isOn = Boolean.TRUE.equals(call.arguments);
    switch (call.method) {
      case "isThere" -> result.success(isThere());
      case "watch" -> {
        watch(isOn);
        result.success(true);
      }
      case "ear" -> {
        // Asked for first: with it something can have been connected.
        boolean canTurn = !isOn || (isFree() && earpiece() != null);
        if (canTurn) turn(isOn);
        result.success(canTurn);
      }
      default -> result.notImplemented();
    }
  }

  private boolean isThere() {
    return sensor != null
        && power.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)
        && earpiece() != null;
  }

  private void turn(boolean toEar) {
    if (isAtEar == toEar) return;
    isAtEar = toEar;
    onTurned.run();
  }

  /** No call, and nothing connected that gets the sound of voices or music. */
  boolean isFree() {
    if (audio.getMode() != AudioManager.MODE_NORMAL) return false;
    for (AudioDeviceInfo device : audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
      switch (device.getType()) {
        case AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_LINE_ANALOG,
            AudioDeviceInfo.TYPE_LINE_DIGITAL,
            AudioDeviceInfo.TYPE_AUX_LINE,
            AudioDeviceInfo.TYPE_HDMI,
            AudioDeviceInfo.TYPE_HDMI_ARC,
            AudioDeviceInfo.TYPE_HDMI_EARC,
            AudioDeviceInfo.TYPE_DOCK,
            AudioDeviceInfo.TYPE_USB_DEVICE,
            AudioDeviceInfo.TYPE_USB_ACCESSORY,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_HEARING_AID,
            // Not the way of calls alone: a watch has it all day and plays no media.
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_BLE_HEADSET,
            AudioDeviceInfo.TYPE_BLE_SPEAKER -> {
          return false;
        }
        default -> {}
      }
    }
    return true;
  }

  private void watch(boolean isOn) {
    if (isOn == isWatching) return;
    isWatching = isOn;
    if (!isOn) {
      audio.unregisterAudioDeviceCallback(this);
      if (sensors != null) sensors.unregisterListener(this);
      // Dark until the phone has left the ear, so that no cheek touches anything.
      if (screen != null && screen.isHeld()) {
        screen.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY);
      }
      screen = null;
      return;
    }
    isNear = null;
    if (!isThere() || !isFree()) {
      channel.invokeMethod("taken", null);
      return;
    }
    Handler main = new Handler(Looper.getMainLooper());
    audio.registerAudioDeviceCallback(this, main);
    sensors.registerListener(this, sensor, SensorManager.SENSOR_DELAY_NORMAL, main);
    // Android takes it back itself if the app ends.
    screen = power.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "app.player:ear");
    screen.setReferenceCounted(false);
    screen.acquire(LONGEST);
  }

  @Override
  public void onSensorChanged(SensorEvent event) {
    if (!isWatching) return;
    boolean now = event.values[0] < Math.min(NEAR, sensor.getMaximumRange());
    if (isNear != null && isNear == now) return;
    isNear = now;
    if (now) screen.acquire(LONGEST);
    channel.invokeMethod("near", now);
  }

  @Override
  public void onAccuracyChanged(Sensor sensor, int accuracy) {}

  /** Comes once at the beginning as well, with all that is there. */
  @Override
  public void onAudioDevicesAdded(AudioDeviceInfo[] added) {
    if (isWatching && !isFree()) channel.invokeMethod("taken", null);
  }
}
