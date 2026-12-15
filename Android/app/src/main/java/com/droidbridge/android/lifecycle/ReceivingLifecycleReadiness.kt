package com.droidbridge.android.lifecycle

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import androidx.core.content.ContextCompat

data class BackgroundReceivingReadiness(
    val hasNotificationPermission: Boolean,
    val isBatteryOptimizationExempt: Boolean,
    val supportsDataSyncForegroundService: Boolean,
    val channelRegistered: Boolean,
)

/**
 * Independent Android-only Phase 4 lifecycle, notification, foreground-service,
 * and battery-policy readiness helper.
 *
 * Does NOT register an active foreground service or enable background receiving
 * until Master Control approves the Phase 4 shared specification.
 */
object ReceivingLifecycleReadiness {
    const val CHANNEL_TRANSFERS = "droidbridge_transfers"
    const val CHANNEL_TRANSFERS_NAME = "File Transfers"

    fun ensureTransferNotificationChannel(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = context.getSystemService(NotificationManager::class.java) ?: return false
        if (manager.getNotificationChannel(CHANNEL_TRANSFERS) == null) {
            val channel = NotificationChannel(
                CHANNEL_TRANSFERS,
                CHANNEL_TRANSFERS_NAME,
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shows progress and completion for active DroidBridge transfers."
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }
        return manager.getNotificationChannel(CHANNEL_TRANSFERS) != null
    }

    fun inspectReadiness(context: Context): BackgroundReceivingReadiness {
        val appContext = context.applicationContext
        val hasNotifPerm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(appContext, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        val powerManager = appContext.getSystemService(PowerManager::class.java)
        val batteryExempt = powerManager?.isIgnoringBatteryOptimizations(appContext.packageName) ?: false
        val channelReady = ensureTransferNotificationChannel(appContext)
        return BackgroundReceivingReadiness(
            hasNotificationPermission = hasNotifPerm,
            isBatteryOptimizationExempt = batteryExempt,
            supportsDataSyncForegroundService = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q,
            channelRegistered = channelReady,
        )
    }
}
