package com.droidbridge.android.data.trust

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class TrustStoreCorruptedException(message: String, cause: Throwable? = null) :
    Exception(message, cause)

@Serializable
data class TrustedPeerRecord(
    val macId: String,
    val displayName: String,
    val spkiSha256: String,
    val pairId: String,
    val bearerToken: String,
    val lastKnownHost: String? = null,
    val lastKnownPort: Int? = null,
    val pairedAtEpochMs: Long,
) {
    override fun toString(): String =
        "TrustedPeerRecord(macId=$macId, displayName=$displayName, spkiSha256=$spkiSha256, pairId=$pairId, bearerToken=[REDACTED], lastKnownHost=$lastKnownHost, lastKnownPort=$lastKnownPort)"
}

interface TrustCipher {
    fun encrypt(plaintext: ByteArray): ByteArray
    fun decrypt(blob: ByteArray): ByteArray
}

/**
 * Android Keystore-backed AES-256-GCM cipher.
 * Uses a fresh 12-byte random IV per encryption and 128-bit GCM authentication tag.
 */
class AndroidKeystoreTrustCipher(
    private val keyAlias: String = DEFAULT_KEY_ALIAS,
) : TrustCipher {

    override fun encrypt(plaintext: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext)
        return ByteArray(1 + iv.size + ciphertext.size).apply {
            this[0] = iv.size.toByte()
            System.arraycopy(iv, 0, this, 1, iv.size)
            System.arraycopy(ciphertext, 0, this, 1 + iv.size, ciphertext.size)
        }
    }

    override fun decrypt(blob: ByteArray): ByteArray {
        if (blob.size < 2) throw TrustStoreCorruptedException("Encrypted trust store is truncated")
        val ivLen = blob[0].toInt() and 0xFF
        if (ivLen != 12 || blob.size <= 1 + ivLen) {
            throw TrustStoreCorruptedException("Invalid IV length in trust store")
        }
        val iv = blob.copyOfRange(1, 1 + ivLen)
        val ciphertext = blob.copyOfRange(1 + ivLen, blob.size)
        val key = getExistingKey()
            ?: throw TrustStoreCorruptedException("Missing Android Keystore key for trust store")
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            cipher.doFinal(ciphertext)
        } catch (e: Exception) {
            throw TrustStoreCorruptedException("Failed to decrypt trusted peer store", e)
        }
    }

    private fun getExistingKey(): SecretKey? {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        return ks.getKey(keyAlias, null) as? SecretKey
    }

    private fun getOrCreateKey(): SecretKey {
        getExistingKey()?.let { return it }
        val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            keyAlias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGen.init(spec)
        return keyGen.generateKey()
    }

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val DEFAULT_KEY_ALIAS = "droidbridge_trust_aes_key"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_TAG_BITS = 128
    }
}

/**
 * Persists independent [TrustedPeerRecord] entries in app-private encrypted storage.
 * Handles corruption explicitly without silently wiping or downgrading security.
 */
class TrustedPeerStore(
    private val storageFile: File,
    private val cipher: TrustCipher = AndroidKeystoreTrustCipher(),
) {
    private val lock = Any()
    private val json = Json { ignoreUnknownKeys = true }

    @Serializable
    private data class StoreEnvelope(
        val v: Int = 1,
        val peers: List<TrustedPeerRecord> = emptyList(),
    )

    fun loadPeers(): List<TrustedPeerRecord> = synchronized(lock) {
        if (!storageFile.exists()) return emptyList()
        val encrypted = runCatching { storageFile.readBytes() }
            .getOrElse { throw TrustStoreCorruptedException("Unable to read trust store file", it) }
        if (encrypted.isEmpty()) throw TrustStoreCorruptedException("Trust store file is empty")
        val plaintext = cipher.decrypt(encrypted)
        return try {
            json.decodeFromString<StoreEnvelope>(plaintext.toString(Charsets.UTF_8)).peers
        } catch (e: Exception) {
            throw TrustStoreCorruptedException("Corrupted trust store JSON", e)
        }
    }

    fun upsertPeer(record: TrustedPeerRecord) = synchronized(lock) {
        val current = loadPeers().filterNot { it.macId == record.macId }
        savePeersLocked(current + record)
    }

    fun removePeer(macId: String) = synchronized(lock) {
        val current = loadPeers().filterNot { it.macId == macId }
        savePeersLocked(current)
    }

    fun clearCorruptedStore() = synchronized(lock) {
        if (storageFile.exists()) {
            storageFile.delete()
        }
    }

    private fun savePeersLocked(peers: List<TrustedPeerRecord>) {
        val payload = json.encodeToString(StoreEnvelope.serializer(), StoreEnvelope(peers = peers))
            .toByteArray(Charsets.UTF_8)
        val encrypted = cipher.encrypt(payload)
        storageFile.parentFile?.mkdirs()
        storageFile.writeBytes(encrypted)
    }
}
