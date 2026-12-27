package app.messenger

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** See `DeviceHelp` in the app. */
class DeviceHelp(private val activity: Activity) {
    private val clipboard by lazy { activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager }
    private val later = Handler(Looper.getMainLooper())

    /** Names the last secret, so that only that one is taken away again. */
    private var secret: String? = null
    private var count = 0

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

    private fun copy(text: String, seconds: Int): Boolean {
        val name = "secret ${++count}"
        val clip = ClipData.newPlainText(name, text)
        // Android 13 names it so: not shown on the screen, not kept. Older
        // keyboards may look for it too.
        clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
        try {
            clipboard.setPrimaryClip(clip)
        } catch (_: RuntimeException) {
            return false
        }
        secret = name
        later.removeCallbacksAndMessages(null)
        later.postDelayed({ forget() }, seconds * 1000L)
        return true
    }

    /** The description says whether it is still ours. Reading that tells nobody. */
    private fun forget() {
        val name = secret ?: return
        val description = clipboard.primaryClipDescription
        // In the background Android says nothing. The next call tries again.
        if (description == null && !activity.hasWindowFocus()) return
        secret = null
        later.removeCallbacksAndMessages(null)
        if (description?.label?.toString() != name) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            clipboard.clearPrimaryClip()
        } else {
            clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
        }
    }
}
