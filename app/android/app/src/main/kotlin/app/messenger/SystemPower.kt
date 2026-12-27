// SPDX-License-Identifier: AGPL-3.0-or-later
package app.messenger

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Tells `SystemPower` in the app whether the battery saver is on. */
class SystemPower(private val context: Context) {
    private var channel: MethodChannel? = null
    private var receiver: BroadcastReceiver? = null

    private val isSaving: Boolean
        get() = (context.getSystemService(Context.POWER_SERVICE) as PowerManager).isPowerSaveMode

    fun connect(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "app/power").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "saving") result.success(isSaving) else result.notImplemented()
            }
        }
        if (receiver != null) return
        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                channel?.invokeMethod("saving", isSaving)
            }
        }
        // Only the system can send this one.
        context.registerReceiver(receiver, IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED))
    }

    fun disconnect() {
        receiver?.let(context::unregisterReceiver)
        receiver = null
        channel = null
    }
}
