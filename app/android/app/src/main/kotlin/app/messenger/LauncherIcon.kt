package app.messenger

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * See `LauncherIcon` in the app. The manifest has one entry in the list of apps for each icon, and only one of
 * them is on.
 */
class LauncherIcon(private val activity: Activity) {
    /** Chosen, but not shown yet: see [left]. */
    private var next: String? = null

    fun connect(messenger: BinaryMessenger) {
        MethodChannel(messenger, "app/icon").setMethodCallHandler { call, result ->
            when (call.method) {
                "chosen" -> {
                    // A change that broke off in the middle leaves two entries. The next time the app is left, one goes.
                    if (next == null && entries().count { isOn(it) } != 1) next = shown()
                    result.success(next ?: shown())
                }
                "choose" -> {
                    val name = call.argument<String>("name")
                    val exists = name != null && entries().any { nameOf(it) == name }
                    if (exists) next = name
                    result.success(exists)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Nobody looks at the app any more. While somebody does, a change could take it away from them: some systems
     * end an app whose entry goes.
     */
    fun left() {
        val name = next ?: return
        next = null
        // The new one first, so that there is always one.
        for (entry in entries().sortedByDescending { nameOf(it) == name }) {
            val isChosen = nameOf(entry) == name
            if (isOn(entry) == isChosen) continue
            val state =
                if (isChosen) {
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                } else {
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                }
            activity.packageManager.setComponentEnabledSetting(entry, state, PackageManager.DONT_KILL_APP)
        }
    }

    private fun shown(): String = entries().firstOrNull { isOn(it) }?.let { nameOf(it) } ?: MAIN

    private fun isOn(entry: ComponentName) =
        when (activity.packageManager.getComponentEnabledSetting(entry)) {
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
            // As the manifest says.
            PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> nameOf(entry) == MAIN
            else -> false
        }

    /** Those of the manifest, on or off. */
    private fun entries(): List<ComponentName> {
        val asked = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(activity.packageName)
        return activity.packageManager
            .queryIntentActivities(asked, PackageManager.MATCH_DISABLED_COMPONENTS)
            .map { ComponentName(activity.packageName, it.activityInfo.name) }
            .filter { it.className.startsWith(PREFIX) }
    }

    private fun nameOf(entry: ComponentName) = entry.className.removePrefix(PREFIX).lowercase()

    private companion object {
        const val MAIN = "main"
        const val PREFIX = "app.messenger.icon."
    }
}
