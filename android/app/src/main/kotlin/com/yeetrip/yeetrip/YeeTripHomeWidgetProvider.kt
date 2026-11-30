package com.yeetrip.yeetrip

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

class YeeTripHomeWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateAppWidget(context, appWidgetManager, appWidgetId)
        }
    }

    companion object {
        const val PREFS_NAME = "HomeWidgetPreferences"

        fun updateAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, YeeTripHomeWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            for (id in ids) {
                updateAppWidget(context, manager, id)
            }
        }

        private fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val tripName = prefs.getString("tripName", "YeeTrip") ?: "YeeTrip"
            val spent = prefs.getString("spentFormatted", "₹0") ?: "₹0"
            val budget = prefs.getString("budgetFormatted", "₹0") ?: "₹0"
            val remaining = prefs.getString("remainingFormatted", "Tap to open trip") ?: "Tap to open trip"
            val daysLeft = prefs.getString("daysLeftLabel", "Active trip") ?: "Active trip"
            val percentUsed = prefs.getInt("percentUsed", 0).coerceIn(0, 100)

            val views = RemoteViews(context.packageName, R.layout.yeetrip_home_widget)
            views.setTextViewText(R.id.widget_trip_name, tripName)
            views.setTextViewText(R.id.widget_days_left, daysLeft)
            views.setTextViewText(R.id.widget_burn_amounts, "$spent / $budget ($percentUsed%)")
            views.setProgressBar(R.id.widget_burn_bar, 100, percentUsed, false)
            views.setTextViewText(R.id.widget_remaining, remaining)

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val pendingIntent = PendingIntent.getActivity(
                context,
                0,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
