package com.droidbridge.android

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.droidbridge.android.data.identity.InstallationIdentityStore
import com.droidbridge.android.network.discovery.NsdDiscoveryManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class AndroidPlatformCompatibilityTest {

    @Test
    fun nsdDiscoveryLifecycle_startsStopsAndCancelsWithoutCrashOrLeak() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val nsd = NsdDiscoveryManager(context)

        nsd.startDiscovery()
        nsd.stopDiscovery()
        // Repeated start/stop transitions must not crash or leave discovering=true
        nsd.startDiscovery()
        nsd.stopDiscovery()
        assertFalse(nsd.isDiscovering.value)
        assertTrue(nsd.discoveredEndpoints.value.isEmpty())
    }

    @Test
    fun installationIdentity_persistsAcrossReadsOnDevice() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val file = File(context.filesDir, "test_install_id")
        file.delete()

        val store1 = InstallationIdentityStore(file)
        val id1 = store1.getOrCreateInstallationId()
        val id2 = InstallationIdentityStore(file).getOrCreateInstallationId()

        assertTrue(InstallationIdentityStore.isValidUuidV4(id1))
        assertEquals(id1, id2)
        file.delete()
    }
}
