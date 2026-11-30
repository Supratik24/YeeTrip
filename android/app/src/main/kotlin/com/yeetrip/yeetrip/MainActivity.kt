package com.yeetrip.yeetrip

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.yeetrip.yeetrip/home_widget"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "updateWidget" -> {
                    val args = call.arguments as? Map<*, *>
                    val prefs = applicationContext.getSharedPreferences(
                        YeeTripHomeWidgetProvider.PREFS_NAME,
                        Context.MODE_PRIVATE
                    )
                    prefs.edit().apply {
                        putString("tripName", args?.get("tripName")?.toString() ?: "YeeTrip")
                        putString("spentFormatted", args?.get("spentFormatted")?.toString() ?: "₹0")
                        putString("budgetFormatted", args?.get("budgetFormatted")?.toString() ?: "₹0")
                        putString("remainingFormatted", args?.get("remainingFormatted")?.toString() ?: "")
                        putString("daysLeftLabel", args?.get("daysLeftLabel")?.toString() ?: "")
                        val pct = (args?.get("percentUsed") as? Number)?.toInt() ?: 0
                        putInt("percentUsed", pct)
                        apply()
                    }
                    YeeTripHomeWidgetProvider.updateAllWidgets(applicationContext)
                    result.success(true)
                }

                "requestPinWidget" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val manager = AppWidgetManager.getInstance(applicationContext)
                        if (manager.isRequestPinAppWidgetSupported) {
                            val provider = ComponentName(
                                applicationContext,
                                YeeTripHomeWidgetProvider::class.java
                            )
                            val requested = manager.requestPinAppWidget(provider, null, null)
                            result.success(requested)
                        } else {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.yeetrip.yeetrip/payment_listener"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isNotificationListenerEnabled" -> {
                    val flat = Settings.Secure.getString(
                        contentResolver,
                        "enabled_notification_listeners"
                    ) ?: ""
                    result.success(flat.contains(packageName))
                }

                "openNotificationListenerSettings" -> {
                    val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK
                    }
                    startActivity(intent)
                    result.success(true)
                }

                "setAutoLogEnabled" -> {
                    val enabled = call.arguments as? Boolean ?: true
                    applicationContext.getSharedPreferences(
                        YeeTripPaymentNotificationListener.PREFS_NAME,
                        Context.MODE_PRIVATE
                    ).edit().putBoolean(
                        YeeTripPaymentNotificationListener.KEY_ENABLED,
                        enabled
                    ).apply()
                    result.success(true)
                }

                "consumePendingPayments" -> {
                    result.success(
                        YeeTripPaymentNotificationListener.consumePending(applicationContext)
                    )
                }

                else -> result.notImplemented()
            }
        }
    }
}
