package com.droidbridge.android

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.droidbridge.android.data.trust.AndroidKeystoreTrustCipher
import com.droidbridge.android.data.trust.TrustedPeerRecord
import com.droidbridge.android.data.trust.TrustedPeerStore
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class AndroidKeystoreTrustTest {

    @Test
    fun androidKeystoreTrustStore_encryptsAndPersistsOnDevice() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val testFile = File(context.filesDir, "test_keystore_peers.enc")
        testFile.delete()

        val store = TrustedPeerStore(
            storageFile = testFile,
            cipher = AndroidKeystoreTrustCipher(keyAlias = "test_droidbridge_trust_key"),
        )
        val record = TrustedPeerRecord(
            macId = "11111111-1111-4111-8111-111111111111",
            displayName = "Test MacBook",
            spkiSha256 = "a".repeat(64),
            pairId = "22222222-2222-4222-8222-222222222222",
            bearerToken = "C".repeat(43),
            pairedAtEpochMs = 123456L,
        )

        store.upsertPeer(record)
        val loaded = store.loadPeers()
        assertEquals(1, loaded.size)
        assertEquals(record.bearerToken, loaded.first().bearerToken)

        testFile.delete()
    }
}
