package com.droidbridge.android.data.identity

import java.io.File
import java.util.UUID

/**
 * Generates and persists a cryptographically random UUIDv4 per application installation.
 * Never derived from hardware identifiers, ADB serials, device names, or network addresses.
 */
class InstallationIdentityStore(
    private val storageFile: File,
) {
    private val lock = Any()

    @Volatile
    private var cachedId: String? = null

    fun getOrCreateInstallationId(): String {
        cachedId?.let { return it }
        synchronized(lock) {
            cachedId?.let { return it }
            if (storageFile.exists()) {
                val existing = runCatching { storageFile.readText(Charsets.UTF_8).trim() }.getOrNull()
                if (existing != null && isValidUuidV4(existing)) {
                    cachedId = existing
                    return existing
                }
            }
            val generated = UUID.randomUUID().toString().lowercase()
            storageFile.parentFile?.mkdirs()
            storageFile.writeText(generated, Charsets.UTF_8)
            cachedId = generated
            return generated
        }
    }

    companion object {
        private val UUID_V4_REGEX =
            Regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")

        fun isValidUuidV4(value: String): Boolean =
            UUID_V4_REGEX.matches(value.lowercase())
    }
}
