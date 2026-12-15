package com.example.nspl_odoo

import android.app.NotificationManager
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val NOTIFICATION_CHANNEL = "com.example.nspl_odoo/notifications"
        private const val CHAT_GROUP_KEY = "com.example.nspl_odoo.CHAT_MESSAGES"
        private const val CHAT_SUMMARY_ID = 999000
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NOTIFICATION_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getNotificationCapabilities" -> {
                    val enabled = NotificationManagerCompat.from(this).areNotificationsEnabled()
                    result.success(
                        mapOf(
                            "platform" to "android",
                            "sdkInt" to Build.VERSION.SDK_INT,
                            "areNotificationsEnabled" to enabled,
                            "supportsDirectReply" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N),
                            "supportsMessagingStyle" to true,
                            "supportsNotificationGrouping" to true
                        )
                    )
                }
                "cancelGroupSummaryIfEmpty" -> {
                    cancelGroupSummaryIfEmpty()
                    result.success(true)
                }
                "clearBadge" -> {
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun cancelGroupSummaryIfEmpty() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val activeChildren = manager.activeNotifications.count { sbn ->
                sbn.notification.group == CHAT_GROUP_KEY && sbn.id != CHAT_SUMMARY_ID
            }
            if (activeChildren == 0) {
                manager.cancel(CHAT_SUMMARY_ID)
            }
        }
    }
}
