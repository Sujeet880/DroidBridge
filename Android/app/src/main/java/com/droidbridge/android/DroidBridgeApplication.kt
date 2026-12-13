package com.droidbridge.android

import android.app.Application
import com.droidbridge.android.data.AppContainer

class DroidBridgeApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
    }
}
