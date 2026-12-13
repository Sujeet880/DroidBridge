package com.droidbridge.android.data

import android.content.Context
import com.droidbridge.android.BuildConfig

class AppContainer(context: Context) {
    val isDemoModeEnabled: Boolean = BuildConfig.DEBUG
    val deviceRepository: DeviceRepository = MockDeviceRepository(isDemoModeEnabled = isDemoModeEnabled)
    val transferRepository: TransferRepository = MockTransferRepository(isDemoModeEnabled = isDemoModeEnabled)
    val settingsRepository = SettingsRepository(context.applicationContext)
}
