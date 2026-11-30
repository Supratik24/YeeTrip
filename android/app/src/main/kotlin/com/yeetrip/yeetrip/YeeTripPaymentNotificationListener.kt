package com.yeetrip.yeetrip

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject

class YeeTripPaymentNotificationListener : NotificationListenerService() {

    companion object {
        const val PREFS_NAME = "YeeTripPaymentPrefs"
        const val KEY_EVENTS = "pending_events"
        const val KEY_ENABLED = "auto_log_enabled"

        private val PAYMENT_PACKAGES = setOf(
            "com.google.android.apps.nbu.paisa.user",
            "com.phonepe.app",
            "net.one97.paytm",
            "in.org.npci.upiapp",
            "com.dreamplug.androidapp"
        )

        fun consumePending(context: Context): List<Map<String, Any>> {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_EVENTS, "[]") ?: "[]"
            prefs.edit().putString(KEY_EVENTS, "[]").apply()
            val list = mutableListOf<Map<String, Any>>()
            try {
                val arr = JSONArray(raw)
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    list.add(
                        mapOf(
                            "title" to obj.optString("title", ""),
                            "text" to obj.optString("text", ""),
                            "packageName" to obj.optString("packageName", ""),
                            "timestamp" to obj.optLong("timestamp", 0L)
                        )
                    )
                }
            } catch (_: Exception) {
            }
            return list
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        sbn ?: return
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, true)) return

        val extras = sbn.notification.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim() ?: ""
        if (title.isEmpty() && text.isEmpty()) return

        val pkg = sbn.packageName ?: ""
        val combinedLower = "$title $text".lowercase()
        val looksLikePayment = PAYMENT_PACKAGES.contains(pkg) ||
            (combinedLower.contains("paid") ||
                combinedLower.contains("sent") ||
                combinedLower.contains("debited")) &&
            (combinedLower.contains("₹") ||
                combinedLower.contains("rs") ||
                combinedLower.contains("inr") ||
                combinedLower.contains("upi"))

        if (!looksLikePayment) return

        try {
            val arr = JSONArray(prefs.getString(KEY_EVENTS, "[]") ?: "[]")
            val obj = JSONObject().apply {
                put("title", title)
                put("text", text)
                put("packageName", pkg)
                put("timestamp", sbn.postTime)
            }
            val next = JSONArray()
            next.put(obj)
            val cap = minOf(arr.length(), 14)
            for (i in 0 until cap) {
                next.put(arr.get(i))
            }
            prefs.edit().putString(KEY_EVENTS, next.toString()).apply()
        } catch (_: Exception) {
        }
    }
}
