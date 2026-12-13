package com.droidbridge.android.data

import android.content.Context

class AppContainer(context: Context) {
    val deviceRepository = MockDeviceRepository()
    val transferRepository = MockTransferRepository()
    val settingsRepository = SettingsRepository(context.applicationContext)
}
