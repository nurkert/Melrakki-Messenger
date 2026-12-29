package app.messenger

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Links to Matrix from other apps, see `SystemLinks` in the app.
    private val links = Links("app/links")

    // The way back from a sign-in in the browser, see `AppLinkGate`.
    private val answers = Links("app/browser")
    private val notices by lazy { SystemNotices(this) }
    private val help by lazy { DeviceHelp(this) }
    private val power by lazy { SystemPower(this) }
    private val icon by lazy { LauncherIcon(this) }

    /** The app itself opened something else, such as the camera or a sign-in in the browser, and waits for it. */
    private var isWaiting = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keeps messages, passphrase and recovery key out of the pictures in the
        // app switcher, which Android stores unencrypted. It also stops
        // screenshots and screen recordings.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        // Not again when Android brings the activity back.
        if (savedInstanceState == null) open(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        links.connect(flutterEngine)
        answers.connect(flutterEngine)
        notices.connect(flutterEngine.dartExecutor.binaryMessenger)
        help.connect(flutterEngine.dartExecutor.binaryMessenger)
        power.connect(flutterEngine.dartExecutor.binaryMessenger)
        icon.connect(flutterEngine.dartExecutor.binaryMessenger)
    }

    // Everything that is started from here comes through this one, also without a result.
    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) {
        super.startActivityForResult(intent, requestCode, options)
        isWaiting = true
    }

    override fun onResume() {
        super.onResume()
        isWaiting = false
    }

    override fun onStop() {
        super.onStop()
        // The answer would be lost if the system ended the app now.
        if (!isWaiting) icon.left()
    }

    override fun onDestroy() {
        power.disconnect()
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) help.returned()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        notices.onAnswer(requestCode)
    }

    private fun open(intent: Intent?) {
        notices.open(intent)
        val link = intent?.data ?: return
        if (intent.action != Intent.ACTION_VIEW) return
        // The manifest lets in only these two, and the app looks at them again.
        (if (link.scheme?.lowercase() == "matrix") links else answers).open(link.toString())
    }
}

/** Hands links to the app. One that opened it waits here until somebody asks. */
private class Links(private val name: String) {
    private var channel: MethodChannel? = null
    private var waiting: String? = null
    private var isHeard = false

    fun connect(flutterEngine: FlutterEngine) {
        isHeard = false
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, name).also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    isHeard = true
                    result.success(waiting)
                    waiting = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    fun open(link: String) {
        if (isHeard) channel?.invokeMethod("open", link) else waiting = link
    }
}
