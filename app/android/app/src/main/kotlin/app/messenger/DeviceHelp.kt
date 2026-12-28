package app.messenger

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** See `DeviceHelp` in the app. */
class DeviceHelp(private val activity: Activity) {
    private val clipboard by lazy { activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager }
    private val later = Handler(Looper.getMainLooper())

    /** Since the device started: until then the last secret may stay. */
    private var until = 0L

    fun connect(messenger: BinaryMessenger) {
        MethodChannel(messenger, "app/device_help").setMethodCallHandler { call, result ->
            when (call.method) {
                "copySecret" -> {
                    val text = call.argument<String>("text")
                    val seconds = call.argument<Int>("seconds")
                    if (text == null || seconds == null) {
                        result.success(false)
                    } else {
                        result.success(copy(text, seconds))
                    }
                }
                "forgetSecret" -> {
                    forget()
                    result.success(true)
                }
                "stayAwake" -> {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.arguments == true) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * The app has the keyboard again. Only now Android says what is on the
     * clipboard: the time may have passed meanwhile, or the program that copied
     * something has ended.
     */
    fun returned() {
        later.post { if (SystemClock.elapsedRealtime() >= until) forget() }
    }

    private fun copy(text: String, seconds: Int): Boolean {
        val clip = ClipData.newPlainText(SECRET, text)
        // Android 13 names it so and does not show it on the screen. It is a
        // request: some keyboards keep a list of everything all the same.
        clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
        try {
            clipboard.setPrimaryClip(clip)
        } catch (_: RuntimeException) {
            return false
        }
        later.removeCallbacksAndMessages(null)
        until = SystemClock.elapsedRealtime() + seconds * 1000L
        later.postDelayed({ forget() }, seconds * 1000L)
        return true
    }

    /**
     * The description says whether it is still ours. Reading that tells nobody.
     * In the background Android gives none, and then nothing is done: it could
     * be something else by now. See [returned].
     */
    private fun forget() {
        if (clipboard.primaryClipDescription?.label?.toString() != SECRET) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                clipboard.clearPrimaryClip()
            } else {
                clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
            }
        } catch (_: RuntimeException) {
            // The next return tries again.
        }
    }

    private companion object {
        /** The label of every secret from here, also after the program has ended. */
        const val SECRET = "app/secret"
    }
}
