package com.droidbridge.android.notifications

import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import com.droidbridge.android.DroidBridgeApplication
import com.droidbridge.android.MainActivity
import com.droidbridge.android.ui.screens.ReceivingDestinationMode
import com.droidbridge.android.ui.screens.SafDestinationHelper

/**
 * Handles Accept / Decline actions from incoming offer notifications.
 * Revalidates offer identity, expiry, and receiving destination before acting.
 */
class TransferNotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext as? DroidBridgeApplication ?: return
        val container = app.container

        if (intent.action == TransferNotificationManager.ACTION_COPY_TEXT) {
            val pairId = intent.getStringExtra(TransferNotificationManager.EXTRA_TEXT_PAIR_ID) ?: return
            val messageId = intent.getStringExtra(TransferNotificationManager.EXTRA_TEXT_MESSAGE_ID) ?: return
            val isTrustedPair = container.trustedPeerStore.loadPeers()
                .any { it.pairId.equals(pairId, ignoreCase = true) }
            val record = container.textBridgeRepository.receivedMessages.value.firstOrNull {
                it.pairId.equals(pairId, ignoreCase = true) &&
                    it.messageId.equals(messageId, ignoreCase = true)
            }
            container.transferNotificationManager.cancelTextNotification(pairId, messageId)
            if (!isTrustedPair || record == null) return

            val copied = if (container.isAppInForeground || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                runCatching {
                    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                    clipboard?.setPrimaryClip(ClipData.newPlainText("DroidBridge Text", record.text))
                    clipboard != null
                }.getOrDefault(false)
            } else {
                false
            }
            if (!copied) {
                val openIntent = Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP
                    putExtra(TransferNotificationManager.EXTRA_OPEN_TEXT_BRIDGE, true)
                }
                context.startActivity(openIntent)
            }
            return
        }

        val offerKey = intent.getStringExtra(TransferNotificationManager.EXTRA_OFFER_KEY) ?: return
        val coordinator = container.wifiTransferCoordinator
        val offer = coordinator.pendingOffers.value.firstOrNull { it.offerKey == offerKey }

        if (offer == null) {
            container.transferNotificationManager.cancelOfferNotification(offerKey)
            return
        }

        when (intent.action) {
            TransferNotificationManager.ACTION_DECLINE_OFFER -> {
                coordinator.rejectOffer(offer)
            }
            TransferNotificationManager.ACTION_ACCEPT_OFFER -> {
                val safUri = container.settingsRepository.safDestinationTreeUri.value
                val hasValidSaf = SafDestinationHelper.hasValidPersistedTreePermission(
                    context.contentResolver,
                    safUri,
                )
                val mode = when {
                    hasValidSaf -> ReceivingDestinationMode.SAF_TREE
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> ReceivingDestinationMode.MEDIA_STORE_DOWNLOADS
                    else -> null
                }
                if (mode != null) {
                    coordinator.acceptOffer(offer, mode, safUri)
                } else {
                    val openIntent = Intent(context, MainActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP
                    }
                    context.startActivity(openIntent)
                }
            }
        }
    }
}
