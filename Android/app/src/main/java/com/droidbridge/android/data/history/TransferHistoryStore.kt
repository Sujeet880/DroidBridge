package com.droidbridge.android.data.history

import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File

@Serializable
private data class PersistedTransferRecord(
    val id: String,
    val fileName: String,
    val sizeBytes: Long? = null,
    val deviceId: String,
    val deviceName: String,
    val direction: String,
    val status: String,
    val timestampLabel: String,
    val timestampEpochMs: Long? = null,
    val destinationUri: String? = null,
    val errorDetail: String? = null,
)

@Serializable
private data class HistoryEnvelope(
    val v: Int = 1,
    val records: List<PersistedTransferRecord> = emptyList(),
)

/**
 * Persists completed, failed, and cancelled transfer records locally in app-private storage.
 * Never stores credentials, invitations, or sensitive file contents.
 */
class TransferHistoryStore(
    private val storageFile: File,
) {
    private val lock = Any()
    private val json = Json { ignoreUnknownKeys = true }

    fun loadHistory(): List<TransferRecord> = synchronized(lock) {
        if (!storageFile.exists()) return emptyList()
        return runCatching {
            val raw = storageFile.readText(Charsets.UTF_8)
            json.decodeFromString<HistoryEnvelope>(raw).records.mapNotNull { dto ->
                val dir = TransferDirection.entries.firstOrNull { it.name == dto.direction }
                    ?: return@mapNotNull null
                val status = TransferStatus.entries.firstOrNull { it.name == dto.status }
                    ?: return@mapNotNull null
                TransferRecord(
                    id = dto.id,
                    fileName = dto.fileName,
                    sizeBytes = dto.sizeBytes,
                    deviceId = dto.deviceId,
                    deviceName = dto.deviceName,
                    direction = dir,
                    status = status,
                    timestampLabel = dto.timestampLabel,
                    timestampEpochMs = dto.timestampEpochMs,
                    destinationUri = dto.destinationUri,
                    errorDetail = dto.errorDetail,
                    isSimulated = false,
                )
            }
        }.getOrDefault(emptyList())
    }

    fun appendRecord(record: TransferRecord): List<TransferRecord> = synchronized(lock) {
        val current = loadHistory()
        if (current.any { it.id == record.id }) {
            return current
        }
        val updated = (listOf(record) + current).take(MAX_HISTORY_RECORDS)
        saveLocked(updated)
        updated
    }

    fun clear() = synchronized(lock) {
        if (storageFile.exists()) {
            storageFile.delete()
        }
    }

    private fun saveLocked(records: List<TransferRecord>) {
        val dtos = records.map {
            PersistedTransferRecord(
                id = it.id,
                fileName = it.fileName,
                sizeBytes = it.sizeBytes,
                deviceId = it.deviceId,
                deviceName = it.deviceName,
                direction = it.direction.name,
                status = it.status.name,
                timestampLabel = it.timestampLabel,
                timestampEpochMs = it.timestampEpochMs,
                destinationUri = it.destinationUri,
                errorDetail = it.errorDetail,
            )
        }
        storageFile.parentFile?.mkdirs()
        val tmp = File(storageFile.parentFile, "${storageFile.name}.tmp")
        tmp.writeText(
            json.encodeToString(HistoryEnvelope.serializer(), HistoryEnvelope(records = dtos)),
            Charsets.UTF_8,
        )
        if (!tmp.renameTo(storageFile)) {
            storageFile.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
            tmp.delete()
        }
    }

    companion object {
        const val MAX_HISTORY_RECORDS = 200
    }
}
