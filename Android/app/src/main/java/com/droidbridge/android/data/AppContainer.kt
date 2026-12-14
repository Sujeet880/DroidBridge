package com.droidbridge.android.data

import android.content.Context
import com.droidbridge.android.data.history.TransferHistoryStore
import com.droidbridge.android.data.identity.InstallationIdentityStore
import com.droidbridge.android.data.trust.TrustedPeerStore
import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.discovery.NsdDiscoveryManager
import java.io.File

class AppContainer(context: Context) {
    private val appContext = context.applicationContext

    val settingsRepository = SettingsRepository(appContext)
    val installationIdentityStore = InstallationIdentityStore(
        File(appContext.filesDir, "droidbridge_installation_id"),
    )
    val trustedPeerStore = TrustedPeerStore(
        File(appContext.filesDir, "droidbridge_trusted_peers.enc"),
    )
    val transferHistoryStore = TransferHistoryStore(
        File(appContext.filesDir, "droidbridge_transfer_history.json"),
    )
    val nsdDiscoveryManager = NsdDiscoveryManager(appContext)
    val apiClient = DroidBridgeApiClient()

    val wifiDeviceRepository = WifiDeviceRepository(
        trustedPeerStore = trustedPeerStore,
        identityStore = installationIdentityStore,
        nsdDiscoveryManager = nsdDiscoveryManager,
        apiClient = apiClient,
        settingsRepository = settingsRepository,
    )

    val deviceRepository: DeviceRepository = wifiDeviceRepository
    val transferRepository: TransferRepository = LocalTransferRepository(transferHistoryStore)
}
