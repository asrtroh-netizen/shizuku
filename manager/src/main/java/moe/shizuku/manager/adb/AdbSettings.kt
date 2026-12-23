package moe.shizuku.manager.adb

import android.Manifest.permission.WRITE_SECURE_SETTINGS
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import moe.shizuku.manager.AppConstants

/**
 * ADB / wireless-debugging Settings.Global writes.
 *
 * Android 17+ may require the system-only MANAGE_DEBUGGING permission even when
 * WRITE_SECURE_SETTINGS is granted. A denied write must not crash the manager;
 * callers continue with an already-enabled debugging service.
 */
object AdbSettings {

    fun enableDebugging(context: Context): Boolean {
        val adb = putGlobalInt(context, Settings.Global.ADB_ENABLED, 1)
        val timeout = putGlobalLong(context, "adb_allowed_connection_time", 0L)
        return adb && timeout
    }

    fun setWirelessDebuggingEnabled(context: Context, enabled: Boolean): Boolean {
        return putGlobalInt(context, "adb_wifi_enabled", if (enabled) 1 else 0)
    }

    fun enableWirelessDebugging(context: Context): Boolean {
        val wireless = setWirelessDebuggingEnabled(context, true)
        val debugging = enableDebugging(context)
        return wireless && debugging
    }

    /**
     * True only when the app can see wireless debugging as on.
     * Android 17 QPR builds may redact this key to 0 even when shell reads 1.
     */
    fun isWirelessDebuggingEnabled(context: Context): Boolean {
        return try {
            Settings.Global.getInt(context.contentResolver, "adb_wifi_enabled", 0) == 1
        } catch (_: Throwable) {
            false
        }
    }

    fun shouldKeepDiscovering(context: Context): Boolean {
        if (isWirelessDebuggingEnabled(context)) return true
        // Redacted or currently unreadable: still hunt for a live TLS / TCP port.
        return Build.VERSION.SDK_INT >= 37
    }

    private fun putGlobalInt(context: Context, name: String, value: Int): Boolean {
        if (context.checkSelfPermission(WRITE_SECURE_SETTINGS) != PackageManager.PERMISSION_GRANTED) {
            return false
        }
        return try {
            Settings.Global.putInt(context.contentResolver, name, value)
        } catch (e: SecurityException) {
            Log.w(
                AppConstants.TAG,
                "Cannot change $name; debugging must be configured in Developer options",
                e,
            )
            false
        }
    }

    private fun putGlobalLong(context: Context, name: String, value: Long): Boolean {
        if (context.checkSelfPermission(WRITE_SECURE_SETTINGS) != PackageManager.PERMISSION_GRANTED) {
            return false
        }
        return try {
            Settings.Global.putLong(context.contentResolver, name, value)
        } catch (e: SecurityException) {
            Log.w(
                AppConstants.TAG,
                "Cannot change $name; debugging must be configured in Developer options",
                e,
            )
            false
        }
    }
}
