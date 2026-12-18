package com.droidbridge.android.notifications

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.text.format.Formatter
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.droidbridge.android.MainActivity
import com.droidbridge.android.data.IncomingWifiOffer
import com.droidbridge.android.data.textbridge.ReceivedTextRecord
import com.droidbridge.android.lifecycle.ReceivingLifecycleReadiness
import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferStatus
import java.util.concurrent.ConcurrentHashMap

/**
 * Manages foreground incoming-offer, receiving-progress, and completion notifications.
 * Uses immutable PendingIntents and synchronizes offer notifications with
 * [com.droidbridge.android.data.WifiTransferCoordinator.pendingOffers].
 */
class TransferNotificationManager(
    context: Context,
) {
    private val appContext = context.applicationContext
    private val notificationManager = appContext.getSystemService(NotificationManager::class.java)
    private val shownOfferIds = ConcurrentHashMap<String, Int>()
    private val activeTransferNotifIds = ConcurrentHashMap<String, Int>()
    private val shownTextNotifIds = ConcurrentHashMap<String, Int>()
    private val notifiedTextKeys = ConcurrentHashMap.newKeySet<String>()

    companion object {
        const val CHANNEL_OFFERS = "droidbridge_incoming_offers"
        const val CHANNEL_TEXT_BRIDGE = "droidbridge_text_bridge"
        const val ACTION_ACCEPT_OFFER = "com.droidbridge.android.action.ACCEPT_OFFER"
        const val ACTION_DECLINE_OFFER = "com.droidbridge.android.action.DECLINE_OFFER"
        const val ACTION_COPY_TEXT = "com.droidbridge.android.action.COPY_TEXT"
        const val EXTRA_OFFER_KEY = "extra_offer_key"
        const val EXTRA_TEXT_PAIR_ID = "extra_text_pair_id"
        const val EXTRA_TEXT_MESSAGE_ID = "extra_text_message_id"
        const val EXTRA_OPEN_TEXT_BRIDGE = "extra_open_text_bridge"
        private const val OFFER_ID_BASE = 10_000
        private const val TRANSFER_ID_BASE = 20_000
        private const val TEXT_ID_BASE = 30_000

        fun shouldSuppressNotificationForPair(
            messagePairId: String,
            visiblePairId: String?,
        ): Boolean = !visiblePairId.isNullOrBlank() &&
            messagePairId.equals(visiblePairId, ignoreCase = true)
    }

    fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            appContext,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || notificationManager == null) return
        if (notificationManager.getNotificationChannel(CHANNEL_OFFERS) == null) {
            notificationManager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_OFFERS,
                    "Incoming File Offers",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Alerts for incoming file transfer offers while DroidBridge is active."
                },
            )
        }
        if (notificationManager.getNotificationChannel(CHANNEL_TEXT_BRIDGE) == null) {
            notificationManager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_TEXT_BRIDGE,
                    "Incoming Text",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Alerts for incoming Text Bridge messages while DroidBridge is active."
                },
            )
        }
        ReceivingLifecycleReadiness.ensureTransferNotificationChannel(appContext)
    }

    fun syncPendingOffers(offers: List<IncomingWifiOffer>) {
        val activeKeys = offers.map { it.offerKey }.toSet()
        val staleKeys = shownOfferIds.keys.filter { it !in activeKeys }
        for (staleKey in staleKeys) {
            shownOfferIds.remove(staleKey)?.let { id ->
                notificationManager?.cancel(id)
            }
        }
        if (!hasNotificationPermission() || notificationManager == null) return
        ensureChannels()

        offers.forEach { offer ->
            val id = shownOfferIds.computeIfAbsent(offer.offerKey) {
                OFFER_ID_BASE + (offer.offerKey.hashCode() and 0x7FFF)
            }
            val files = offer.status.manifest.files
            val totalBytes = files.sumOf { it.sizeBytes }
            val sizeLabel = Formatter.formatShortFileSize(appContext, totalBytes)
            val summaryText = if (files.size == 1) {
                "${files.first().path.lastOrNull() ?: "File"} ($sizeLabel)"
            } else {
                "${files.size} files ($sizeLabel)"
            }

            val viewIntent = Intent(appContext, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val viewPending = PendingIntent.getActivity(
                appContext,
                id,
                viewIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val acceptIntent = Intent(appContext, TransferNotificationActionReceiver::class.java).apply {
                action = ACTION_ACCEPT_OFFER
                putExtra(EXTRA_OFFER_KEY, offer.offerKey)
            }
            val acceptPending = PendingIntent.getBroadcast(
                appContext,
                id + 1,
                acceptIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val declineIntent = Intent(appContext, TransferNotificationActionReceiver::class.java).apply {
                action = ACTION_DECLINE_OFFER
                putExtra(EXTRA_OFFER_KEY, offer.offerKey)
            }
            val declinePending = PendingIntent.getBroadcast(
                appContext,
                id + 2,
                declineIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val notif = NotificationCompat.Builder(appContext, CHANNEL_OFFERS)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("${offer.senderName} wants to send files")
                .setContentText(summaryText)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setAutoCancel(false)
                .setOnlyAlertOnce(true)
                .setContentIntent(viewPending)
                .addAction(0, "Accept", acceptPending)
                .addAction(0, "Decline", declinePending)
                .addAction(0, "View Files", viewPending)
                .build()

            notificationManager.notify(id, notif)
        }
    }

    fun cancelOfferNotification(offerKey: String) {
        shownOfferIds.remove(offerKey)?.let { id ->
            notificationManager?.cancel(id)
        }
    }

    fun syncActiveTransfers(transfers: List<ActiveTransfer>) {
        if (!hasNotificationPermission() || notificationManager == null) return
        ensureChannels()
        val received = transfers.filter { it.direction == TransferDirection.RECEIVED }
        val activeIds = received.map { it.id }.toSet()
        activeTransferNotifIds.keys.filter { it !in activeIds }.forEach { gone ->
            activeTransferNotifIds.remove(gone)?.let { notificationManager.cancel(it) }
        }
        for (transfer in received) {
            val id = activeTransferNotifIds.computeIfAbsent(transfer.id) {
                TRANSFER_ID_BASE + (transfer.id.hashCode() and 0x7FFF)
            }
            val openIntent = Intent(appContext, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPending = PendingIntent.getActivity(
                appContext,
                id,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            when (transfer.status) {
                TransferStatus.PREPARING, TransferStatus.IN_PROGRESS -> {
                    val total = transfer.totalBytes?.takeIf { it > 0L }
                    val progressPct = if (total != null) {
                        ((transfer.transferredBytes * 100L) / total).toInt().coerceIn(0, 100)
                    } else {
                        0
                    }
                    val builder = NotificationCompat.Builder(appContext, ReceivingLifecycleReadiness.CHANNEL_TRANSFERS)
                        .setSmallIcon(android.R.drawable.stat_sys_download)
                        .setContentTitle("Receiving from ${transfer.deviceName}")
                        .setContentText(transfer.fileName)
                        .setOngoing(true)
                        .setOnlyAlertOnce(true)
                        .setContentIntent(openPending)
                        .setProgress(100, progressPct, total == null)
                    notificationManager.notify(id, builder.build())
                }
                TransferStatus.COMPLETED -> {
                    val builder = NotificationCompat.Builder(appContext, ReceivingLifecycleReadiness.CHANNEL_TRANSFERS)
                        .setSmallIcon(android.R.drawable.stat_sys_download_done)
                        .setContentTitle("Received from ${transfer.deviceName}")
                        .setContentText(transfer.fileName)
                        .setAutoCancel(true)
                        .setContentIntent(openPending)
                    notificationManager.notify(id, builder.build())
                }
                TransferStatus.FAILED, TransferStatus.CANCELLED -> {
                    notificationManager.cancel(id)
                    activeTransferNotifIds.remove(transfer.id)
                }
                TransferStatus.CANCELLING -> Unit
            }
        }
    }

    fun syncReceivedTexts(
        messages: List<ReceivedTextRecord>,
        visiblePairId: String?,
    ) {
        val activeKeys = messages.map { "${it.pairId.lowercase()}::${it.messageId.lowercase()}" }.toSet()
        // Remove notifications for deleted, cleared, or pair-revoked messages
        val goneKeys = shownTextNotifIds.keys.filter { it !in activeKeys }
        for (gone in goneKeys) {
            shownTextNotifIds.remove(gone)?.let { notificationManager?.cancel(it) }
        }
        notifiedTextKeys.retainAll(activeKeys)

        if (!visiblePairId.isNullOrBlank()) {
            // Clear active text alerts only for the currently visible conversation pair
            val visiblePrefix = "${visiblePairId.lowercase()}::"
            shownTextNotifIds.keys.filter { it.startsWith(visiblePrefix) }.forEach { key ->
                shownTextNotifIds.remove(key)?.let { notificationManager?.cancel(it) }
            }
            messages.filter { it.pairId.equals(visiblePairId, ignoreCase = true) }
                .forEach { notifiedTextKeys.add("${it.pairId.lowercase()}::${it.messageId.lowercase()}") }
        }

        if (!hasNotificationPermission() || notificationManager == null) return
        ensureChannels()

        for (record in messages) {
            if (shouldSuppressNotificationForPair(record.pairId, visiblePairId)) continue
            val key = "${record.pairId.lowercase()}::${record.messageId.lowercase()}"
            if (!notifiedTextKeys.add(key)) continue
            val id = shownTextNotifIds.computeIfAbsent(key) {
                TEXT_ID_BASE + (key.hashCode() and 0x7FFF)
            }

            val openIntent = Intent(appContext, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_OPEN_TEXT_BRIDGE, true)
            }
            val openPending = PendingIntent.getActivity(
                appContext,
                id,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val copyIntent = Intent(appContext, TransferNotificationActionReceiver::class.java).apply {
                action = ACTION_COPY_TEXT
                putExtra(EXTRA_TEXT_PAIR_ID, record.pairId)
                putExtra(EXTRA_TEXT_MESSAGE_ID, record.messageId)
            }
            val copyPending = PendingIntent.getBroadcast(
                appContext,
                id + 1,
                copyIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val builder = NotificationCompat.Builder(appContext, CHANNEL_TEXT_BRIDGE)
                .setSmallIcon(android.R.drawable.stat_notify_chat)
                .setContentTitle(record.senderName)
                .setContentText("New text received")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setAutoCancel(true)
                .setContentIntent(openPending)
                .addAction(0, "Copy Text", copyPending)
                .addAction(0, "Open", openPending)

            notificationManager.notify(id, builder.build())
        }
    }

    fun cancelTextNotification(pairId: String, messageId: String) {
        val key = "${pairId.lowercase()}::${messageId.lowercase()}"
        shownTextNotifIds.remove(key)?.let { id ->
            notificationManager?.cancel(id)
        }
    }
}
