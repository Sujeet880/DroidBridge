package com.droidbridge.android.notifications

import android.content.BroadcastReceiver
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
        val offerKey = intent.getStringExtra(TransferNotificationManager.EXTRA_OFFER_KEY) ?: return
        val app = context.applicationContext as? DroidBridgeApplication ?: return
        val container = app.container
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
