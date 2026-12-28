// SPDX-License-Identifier: AGPL-3.0-or-later
package app.player;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

/**
 * Asks other programs to be quiet for as long as a voice message lasts, so that their music goes on
 * afterwards. ExoPlayer cannot do it: it asks for good, and refuses a voice at the ear.
 */
final class VoiceFocus implements AudioManager.OnAudioFocusChangeListener {
  private final AudioManager audio;
  private final Runnable onLost;
  private AudioFocusRequest request;
  private boolean isHeld;

  /** onLost is called when somebody else wants to be heard, such as a call. */
  VoiceFocus(Context context, Runnable onLost) {
    audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
    this.onLost = onLost;
  }

  /** False if something more important is heard. */
  boolean take() {
    if (isHeld) return true;
    int answer;
    if (Build.VERSION.SDK_INT >= 26) {
      request =
          new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
              .setAudioAttributes(
                  new AudioAttributes.Builder()
                      .setUsage(AudioAttributes.USAGE_MEDIA)
                      .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                      .build())
              .setOnAudioFocusChangeListener(this, new Handler(Looper.getMainLooper()))
              .build();
      answer = audio.requestAudioFocus(request);
    } else {
      answer =
          audio.requestAudioFocus(
              this, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT);
    }
    return isHeld = answer == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
  }

  void giveBack() {
    if (!isHeld) return;
    isHeld = false;
    if (Build.VERSION.SDK_INT >= 26) {
      audio.abandonAudioFocusRequest(request);
    } else {
      audio.abandonAudioFocus(this);
    }
  }

  @Override
  public void onAudioFocusChange(int change) {
    // Whoever is only louder for a moment, such as a notice, does not stop it.
    if (!isHeld
        || (change != AudioManager.AUDIOFOCUS_LOSS
            && change != AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)) return;
    onLost.run();
    giveBack();
  }
}
