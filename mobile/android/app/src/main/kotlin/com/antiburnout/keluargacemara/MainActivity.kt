package com.antiburnout.keluargacemara

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.Calendar

class MainActivity : FlutterActivity() {
    private val channelName = "com.antiburnout.keluargacemara/app_usage"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasUsageAccess" -> result.success(hasUsageAccess())
                    "openUsageSettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "getMostUsedApps" -> {
                        if (!hasUsageAccess()) {
                            result.error("permission_required", "Usage access is not enabled", null)
                        } else {
                            val days = (call.argument<Int>("days") ?: 7).coerceIn(1, 30)
                            result.success(getMostUsedApps(days))
                        }
                    }
                    "getTotalUsageTime" -> {
                        if (!hasUsageAccess()) {
                            result.error("permission_required", "Usage access is not enabled", null)
                        } else {
                            val days = (call.argument<Int>("days") ?: 1).coerceIn(1, 30)
                            result.success(getTotalUsageTime(days))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasUsageAccess(): Boolean {
        val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), packageName)
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun getStartOfRangeMillis(days: Int): Long {
        val calendar = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (days > 1) {
                add(Calendar.DAY_OF_YEAR, -(days - 1))
            }
        }
        return calendar.timeInMillis
    }

    private fun getLaunchableUserPackages(): Set<String> {
        val pm = packageManager
        val launcherIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)

        val homePackages = pm.queryIntentActivities(homeIntent, 0)
            .mapNotNull { it.activityInfo?.packageName }
            .toSet()

        val excluded = homePackages + setOf(
            packageName,
            "android",
            "com.android.systemui",
        )

        return pm.queryIntentActivities(launcherIntent, 0)
            .mapNotNull { it.activityInfo?.packageName }
            .filter { it !in excluded }
            .toSet()
    }

    private fun computeUsageTotals(days: Int): Map<String, Long> {
        val now = System.currentTimeMillis()
        val start = getStartOfRangeMillis(days)
        val manager = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val allowedPackages = getLaunchableUserPackages()

        // 1. Gunakan UsageEvents untuk perhitungan akurat per sesi foreground sejak jam 00:00
        val eventTotals = mutableMapOf<String, Long>()
        val activeStart = mutableMapOf<String, Long>()
        val events = manager.queryEvents(start, now)
        val event = UsageEvents.Event()

        val resumeEventType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            UsageEvents.Event.ACTIVITY_RESUMED
        } else {
            @Suppress("DEPRECATION")
            UsageEvents.Event.MOVE_TO_FOREGROUND
        }
        val pauseEventType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            UsageEvents.Event.ACTIVITY_PAUSED
        } else {
            @Suppress("DEPRECATION")
            UsageEvents.Event.MOVE_TO_BACKGROUND
        }

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val pkg = event.packageName ?: continue
            val ts = event.timeStamp

            when (event.eventType) {
                resumeEventType -> {
                    if (allowedPackages.isEmpty() || pkg in allowedPackages) {
                        activeStart[pkg] = ts
                    }
                }
                pauseEventType,
                UsageEvents.Event.ACTIVITY_STOPPED -> {
                    val started = activeStart.remove(pkg)
                    if (started != null && ts > started) {
                        eventTotals[pkg] = (eventTotals[pkg] ?: 0L) + (ts - started)
                    }
                }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE,
                UsageEvents.Event.KEYGUARD_SHOWN,
                UsageEvents.Event.DEVICE_SHUTDOWN -> {
                    for ((activePkg, started) in activeStart) {
                        if (ts > started) {
                            eventTotals[activePkg] = (eventTotals[activePkg] ?: 0L) + (ts - started)
                        }
                    }
                    activeStart.clear()
                }
            }
        }

        if (eventTotals.isNotEmpty()) {
            return eventTotals
        }

        // 2. Fallback jika UsageEvents kosong (misal rentang > 7 hari pada sebagian perangkat)
        val aggregated = manager.queryAndAggregateUsageStats(start, now)
        return aggregated.asSequence()
            .filter { (pkg, stat) ->
                stat.totalTimeInForeground > 0L &&
                    pkg != packageName &&
                    (allowedPackages.isEmpty() || pkg in allowedPackages)
            }
            .associate { (pkg, stat) -> pkg to stat.totalTimeInForeground }
    }

    private fun getMostUsedApps(days: Int): List<Map<String, Any?>> {
        val totals = computeUsageTotals(days)
            .toList()
            .sortedByDescending { it.second }
            .take(5)
        val pm = packageManager
        return totals.map { (pkg, time) ->
            val appInfo = try { pm.getApplicationInfo(pkg, 0) } catch (_: Exception) { null }
            val label = try {
                if (appInfo != null) pm.getApplicationLabel(appInfo).toString() else pkg
            } catch (_: Exception) { pkg }
            val iconBytes = try {
                if (appInfo == null) null else {
                    val drawable = pm.getApplicationIcon(appInfo)
                    val width = if (drawable.intrinsicWidth > 0) drawable.intrinsicWidth else 96
                    val height = if (drawable.intrinsicHeight > 0) drawable.intrinsicHeight else 96
                    val bitmap = Bitmap.createBitmap(width.coerceAtMost(192), height.coerceAtMost(192), Bitmap.Config.ARGB_8888)
                    val canvas = Canvas(bitmap)
                    drawable.setBounds(0, 0, canvas.width, canvas.height)
                    drawable.draw(canvas)
                    ByteArrayOutputStream().use { stream ->
                        bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
                        bitmap.recycle()
                        stream.toByteArray()
                    }
                }
            } catch (_: Exception) { null }
            mapOf("packageName" to pkg, "label" to label, "timeMs" to time, "icon" to iconBytes)
        }
    }

    private fun getTotalUsageTime(days: Int): Long {
        return computeUsageTotals(days).values.sum()
    }
}
