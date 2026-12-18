package com.droidbridge.android.lifecycle

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import com.droidbridge.android.DroidBridgeApplication
import com.droidbridge.android.MainActivity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * User-controlled connectedDevice foreground service for Phase 4 Background Availability.
 * Never started automatically at boot or without explicit user opt-in.
 */
class DroidBridgeConnectionService : Service() {

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var statusJob: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val container = (application as DroidBridgeApplication).container
        if (intent?.action == ACTION_STOP) {
            container.connectionSupervisor.stopBackgroundAvailability()
            stopSelf()
            return START_NOT_STICKY
        }

        ensureConnectionChannel(this)
        val initialText = container.connectionSupervisor.connectionSummary.value
        val notification = buildNotification(initialText)
        val promoted = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        }.isSuccess
        if (!promoted) {
            stopSelf()
            return START_NOT_STICKY
        }
        container.connectionSupervisor.onServiceForegroundPromoted()

        if (statusJob?.isActive != true) {
            statusJob = serviceScope.launch {
                container.connectionSupervisor.connectionSummary.collect { summary ->
                    val manager = getSystemService(NotificationManager::class.java)
                    manager?.notify(NOTIFICATION_ID, buildNotification(summary))
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        statusJob?.cancel()
        serviceScope.cancel()
        (application as? DroidBridgeApplication)?.container?.connectionSupervisor?.onServiceDestroyed()
        super.onDestroy()
    }

    private fun buildNotification(statusText: String): Notification {
        val openIntent = PendingIntent.getActivity(
            this,
            REQ_OPEN,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopIntent = PendingIntent.getService(
            this,
            REQ_STOP,
            Intent(this, DroidBridgeConnectionService::class.java).apply {
                action = ACTION_STOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_CONNECTION)
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentTitle("DroidBridge Background Availability")
            .setContentText(statusText)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(openIntent)
            .addAction(0, "Open", openIntent)
            .addAction(0, "Stop", stopIntent)
            .build()
    }

    companion object {
        const val CHANNEL_CONNECTION = "droidbridge_connection"
        const val NOTIFICATION_ID = 4101
        const val ACTION_START = "com.droidbridge.android.action.START_BACKGROUND_AVAILABILITY"
        const val ACTION_STOP = "com.droidbridge.android.action.STOP_BACKGROUND_AVAILABILITY"
        private const val REQ_OPEN = 4102
        private const val REQ_STOP = 4103

        fun ensureConnectionChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (manager.getNotificationChannel(CHANNEL_CONNECTION) == null) {
                val channel = NotificationChannel(
                    CHANNEL_CONNECTION,
                    "Background Availability",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Shows persistent status while DroidBridge Background Availability is active."
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }
}
