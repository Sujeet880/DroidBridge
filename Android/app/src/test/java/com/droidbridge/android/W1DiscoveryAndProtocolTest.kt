package com.droidbridge.android

import com.droidbridge.android.data.identity.InstallationIdentityStore
import com.droidbridge.android.data.trust.TrustCipher
import com.droidbridge.android.data.trust.TrustStoreCorruptedException
import com.droidbridge.android.data.trust.TrustedPeerRecord
import com.droidbridge.android.data.trust.TrustedPeerStore
import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.network.discovery.TxtRecordValidator
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.ProtocolValidationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.net.InetAddress
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class W1DiscoveryAndProtocolTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private val validMacId = "11111111-1111-4111-8111-111111111111"
    private val validMacId2 = "22222222-2222-4222-8222-222222222222"
    private val validPairId = "33333333-3333-4333-8333-333333333333"
    private val validSpki = "a".repeat(64)
    private val validToken = "A".repeat(43)

    @Test
    fun installationIdentity_persistsAcrossReadsAndIsIndependent() {
        val file1 = tempFolder.newFile("id1")
        file1.delete()
        val file2 = tempFolder.newFile("id2")
        file2.delete()

        val store1 = InstallationIdentityStore(file1)
        val id1a = store1.getOrCreateInstallationId()
        val id1b = InstallationIdentityStore(file1).getOrCreateInstallationId()
        val id2 = InstallationIdentityStore(file2).getOrCreateInstallationId()

        assertTrue(InstallationIdentityStore.isValidUuidV4(id1a))
        assertEquals(id1a, id1b)
        assertNotEquals(id1a, id2)
    }

    @Test
    fun txtRecordValidator_validatesVersionUuidAndName() {
        val valid = TxtRecordValidator.parse(
            mapOf(
                "v" to "1".toByteArray(),
                "id" to validMacId.toByteArray(),
                "name" to "MacBook Pro".toByteArray(),
            ),
        )
        assertNotNull(valid)
        assertEquals(1, valid?.version)
        assertEquals(validMacId, valid?.macId)
        assertEquals("MacBook Pro", valid?.displayName)

        // Unsupported version rejected
        assertNull(
            TxtRecordValidator.parse(
                mapOf(
                    "v" to "2".toByteArray(),
                    "id" to validMacId.toByteArray(),
                    "name" to "MacBook Pro".toByteArray(),
                ),
            ),
        )

        // Invalid UUID rejected
        assertNull(
            TxtRecordValidator.parse(
                mapOf(
                    "v" to "1".toByteArray(),
                    "id" to "not-a-uuid".toByteArray(),
                    "name" to "MacBook Pro".toByteArray(),
                ),
            ),
        )
    }

    @Test
    fun localNetworkValidator_acceptsLocalAndRejectsPublicOrHostnames() {
        assertTrue(LocalNetworkValidator.isValidLocalLiteralIp("192.168.1.42"))
        assertTrue(LocalNetworkValidator.isValidLocalLiteralIp("10.0.0.5"))
        assertTrue(LocalNetworkValidator.isValidLocalLiteralIp("fe80::1%wlan0"))
        assertFalse(LocalNetworkValidator.isValidLocalLiteralIp("8.8.8.8"))
        assertFalse(LocalNetworkValidator.isValidLocalLiteralIp("127.0.0.1"))
        assertFalse(LocalNetworkValidator.isValidLocalLiteralIp("macbook.local"))

        val ipv4 = InetAddress.getByName("192.168.1.42")
        val ipv6LinkLocal = InetAddress.getByName("fe80::1234")
        val selected = TxtRecordValidator.selectPreferredLocalHost(listOf(ipv6LinkLocal, ipv4))
        assertEquals(listOf("192.168.1.42", "fe80:0:0:0:0:0:0:1234"), selected)
    }

    @Test
    fun qrParser_acceptsValidAndIgnoresUnknownOptionalFields() {
        val raw = """
            {
              "v": 1,
              "macId": "$validMacId",
              "name": "MacBook Air",
              "host": "192.168.1.20",
              "port": 54321,
              "spki": "$validSpki",
              "invite": "$validToken",
              "extraFutureField": "ignored"
            }
        """.trimIndent()
        val parsed = ProtocolJsonParser.parseQrPairingPayload(raw)
        assertEquals("MacBook Air", parsed.name)
        assertFalse(parsed.toString().contains(validToken))
    }

    @Test(expected = ProtocolValidationException::class)
    fun qrParser_rejectsDuplicateKeys() {
        val raw = """
            {
              "v": 1,
              "v": 1,
              "macId": "$validMacId",
              "name": "Mac",
              "host": "192.168.1.20",
              "port": 54321,
              "spki": "$validSpki",
              "invite": "$validToken"
            }
        """.trimIndent()
        ProtocolJsonParser.parseQrPairingPayload(raw)
    }

    @Test(expected = ProtocolValidationException::class)
    fun qrParser_rejectsUnsupportedVersion() {
        val raw = """
            {"v":2,"macId":"$validMacId","name":"Mac","host":"192.168.1.20","port":54321,"spki":"$validSpki","invite":"$validToken"}
        """.trimIndent()
        ProtocolJsonParser.parseQrPairingPayload(raw)
    }

    @Test(expected = ProtocolValidationException::class)
    fun qrParser_rejectsInvalidSpki() {
        val raw = """
            {"v":1,"macId":"$validMacId","name":"Mac","host":"192.168.1.20","port":54321,"spki":"ZZZZ","invite":"$validToken"}
        """.trimIndent()
        ProtocolJsonParser.parseQrPairingPayload(raw)
    }

    @Test(expected = ProtocolValidationException::class)
    fun qrParser_rejectsInvalidInviteLength() {
        val raw = """
            {"v":1,"macId":"$validMacId","name":"Mac","host":"192.168.1.20","port":54321,"spki":"$validSpki","invite":"short"}
        """.trimIndent()
        ProtocolJsonParser.parseQrPairingPayload(raw)
    }

    @Test(expected = ProtocolValidationException::class)
    fun qrParser_rejectsOversizedPayload() {
        val pad = "x".repeat(ProtocolJsonParser.MAX_JSON_BYTES + 100)
        val raw = """{"v":1,"name":"$pad"}"""
        ProtocolJsonParser.parseQrPairingPayload(raw)
    }

    @Test
    fun trustedPeerStore_encryptsPersistsRedactsAndHandlesCorruption() {
        val file = tempFolder.newFile("peers.enc")
        file.delete()
        val store = TrustedPeerStore(file, InMemoryAesGcmCipher())

        val peer1 = TrustedPeerRecord(
            macId = validMacId,
            displayName = "MacBook Pro",
            spkiSha256 = validSpki,
            pairId = validPairId,
            bearerToken = validToken,
            pairedAtEpochMs = 1000L,
        )
        val peer2 = peer1.copy(
            macId = validMacId2,
            displayName = "MacBook Pro", // identical display name, distinct ID
            pairId = "44444444-4444-4444-8444-444444444444",
            bearerToken = "B".repeat(43),
        )

        assertFalse(peer1.toString().contains(validToken))

        store.upsertPeer(peer1)
        store.upsertPeer(peer2)
        val loaded = store.loadPeers()
        assertEquals(2, loaded.size)

        // Independent unpairing removes only peer1
        store.removePeer(validMacId)
        val remaining = store.loadPeers()
        assertEquals(1, remaining.size)
        assertEquals(validMacId2, remaining.first().macId)

        // Tampering ciphertext throws TrustStoreCorruptedException
        file.writeBytes(byteArrayOf(12, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 99, 98))
        var threw = false
        try {
            store.loadPeers()
        } catch (_: TrustStoreCorruptedException) {
            threw = true
        }
        assertTrue(threw)
    }

    private class InMemoryAesGcmCipher : TrustCipher {
        private val key: SecretKey = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
        private val rng = SecureRandom()

        override fun encrypt(plaintext: ByteArray): ByteArray {
            val iv = ByteArray(12).also { rng.nextBytes(it) }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(128, iv))
            val out = cipher.doFinal(plaintext)
            return byteArrayOf(12) + iv + out
        }

        override fun decrypt(blob: ByteArray): ByteArray {
            if (blob.size <= 13) throw TrustStoreCorruptedException("Truncated")
            val iv = blob.copyOfRange(1, 13)
            val ct = blob.copyOfRange(13, blob.size)
            return try {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
                cipher.doFinal(ct)
            } catch (e: Exception) {
                throw TrustStoreCorruptedException("Corrupted", e)
            }
        }
    }
}
