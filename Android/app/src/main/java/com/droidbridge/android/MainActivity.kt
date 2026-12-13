package com.droidbridge.android

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.droidbridge.android.ui.navigation.DroidBridgeApp
import com.droidbridge.android.ui.theme.DroidBridgeTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val container = (application as DroidBridgeApplication).container

        setContent {
            val themeMode by container.settingsRepository.themeMode.collectAsStateWithLifecycle()
            DroidBridgeTheme(themeMode = themeMode) {
                DroidBridgeApp(container = container)
            }
        }
    }
}
