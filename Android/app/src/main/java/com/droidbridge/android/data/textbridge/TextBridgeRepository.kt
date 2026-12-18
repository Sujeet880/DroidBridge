package com.droidbridge.android.data.textbridge

import com.droidbridge.android.data.AuthenticatedPeerConnection
import com.droidbridge.android.network.api.TextBridgeApiClient
import com.droidbridge.android.network.api.W2ApiResult
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import java.util.UUID

/**
 * In-memory Text Bridge store and coordinator.
 * - Keeps at most [TextBridgeValidation.MAX_IN_MEMORY_HISTORY] (20) recent received entries in RAM only.
 * - Never persists text messages to disk and never logs message content.
 * - Clears all per-pair state immediately upon pairing revocation.
 */
class TextBridgeRepository(
    private val textApiClient: TextBridgeApiClient,
) {
    private val _receivedMessages = MutableStateFlow<List<ReceivedTextRecord>>(emptyList())
    val receivedMessages: StateFlow<List<ReceivedTextRecord>> = _receivedMessages.asStateFlow()

    private val _sentMessages = MutableStateFlow<List<SentTextRecord>>(emptyList())
    val sentMessages: StateFlow<List<SentTextRecord>> = _sentMessages.asStateFlow()

    private val registeredIds = HashSet<String>()
    private val acknowledgedIds = HashSet<String>()
    private val lock = Any()

    suspend fun sendText(
        peer: AuthenticatedPeerConnection,
        text: String,
        messageId: String = UUID.randomUUID().toString(),
        nowEpochMs: Long = System.currentTimeMillis(),
    ): Result<Unit> {
        val validationError = TextBridgeValidation.validateOutgoingText(text)
        if (validationError != null) {
            return Result.failure(IllegalArgumentException(validationError))
        }
        if (!peer.supportsTextBridge) {
            return Result.failure(
                IllegalStateException("${peer.displayName} has not enabled Text Bridge yet."),
            )
        }

        val pendingRecord = SentTextRecord(
            messageId = messageId,
            pairId = peer.pairId,
            macDisplayName = peer.displayName,
            text = text,
            createdAtEpochMs = nowEpochMs,
            status = SentTextStatus.SENDING,
        )
        upsertSentRecord(pendingRecord)

        val dto = TextBridgeMessageDto(
            v = 1,
            messageId = messageId,
            text = text,
            createdAtEpochMs = nowEpochMs,
        )
        return when (
            val result = textApiClient.submitMessage(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                message = dto,
            )
        ) {
            is W2ApiResult.Success -> {
                upsertSentRecord(pendingRecord.copy(status = SentTextStatus.DELIVERED, errorMessage = null))
                Result.success(Unit)
            }
            is W2ApiResult.HttpError -> {
                val friendly = when (result.httpCode) {
                    401 -> "Pairing authorization was rejected. Re-pair with ${peer.displayName}."
                    404, 501 -> "${peer.displayName} does not support Text Bridge yet."
                    409 -> "Message ID conflicted with another submission."
                    413 -> "Message exceeds 64 KiB UTF-8 limit."
                    429, 507 -> "${peer.displayName} text queue is full (max 50 pending)."
                    else -> result.message
                }
                upsertSentRecord(pendingRecord.copy(status = SentTextStatus.FAILED, errorMessage = friendly))
                Result.failure(IllegalStateException(friendly))
            }
            is W2ApiResult.Unauthorized -> {
                val msg = "Pairing authorization was rejected. Re-pair with ${peer.displayName}."
                upsertSentRecord(pendingRecord.copy(status = SentTextStatus.FAILED, errorMessage = msg))
                Result.failure(IllegalStateException(msg))
            }
            is W2ApiResult.CertificateMismatch -> {
                val msg = "Could not verify ${peer.displayName} certificate."
                upsertSentRecord(pendingRecord.copy(status = SentTextStatus.FAILED, errorMessage = msg))
                Result.failure(IllegalStateException(msg))
            }
            is W2ApiResult.NetworkError -> {
                val msg = "Could not reach ${peer.displayName} over Wi-Fi."
                upsertSentRecord(pendingRecord.copy(status = SentTextStatus.FAILED, errorMessage = msg))
                Result.failure(IllegalStateException(msg))
            }
        }
    }

    suspend fun pollInboxForPeer(
        peer: AuthenticatedPeerConnection,
        nowEpochMs: Long = System.currentTimeMillis(),
    ) {
        if (!peer.supportsTextBridge) return
        val inbox = when (
            val result = textApiClient.fetchInbox(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
            )
        ) {
            is W2ApiResult.Success -> result.data
            else -> return
        }

        for (msg in inbox.messages) {
            if (!TextBridgeValidation.isValidIncomingMessage(msg)) continue
            val dedupKey = "${peer.pairId.lowercase()}::${msg.messageId.lowercase()}"
            val newlyRegistered = synchronized(lock) { registeredIds.add(dedupKey) }
            if (newlyRegistered) {
                val record = ReceivedTextRecord(
                    messageId = msg.messageId,
                    pairId = peer.pairId,
                    senderName = peer.displayName,
                    text = msg.text,
                    createdAtEpochMs = msg.createdAtEpochMs,
                    receivedAtEpochMs = nowEpochMs,
                )
                _receivedMessages.update { current ->
                    val filtered = current.filterNot {
                        it.pairId.equals(peer.pairId, ignoreCase = true) &&
                            it.messageId.equals(msg.messageId, ignoreCase = true)
                    }
                    val thisPair = (listOf(record) + filtered.filter { it.pairId.equals(peer.pairId, ignoreCase = true) })
                        .take(TextBridgeValidation.MAX_IN_MEMORY_HISTORY)
                    val otherPairs = filtered.filterNot { it.pairId.equals(peer.pairId, ignoreCase = true) }
                    thisPair + otherPairs
                }
            }

            val alreadyAcked = synchronized(lock) { dedupKey in acknowledgedIds }
            if (!alreadyAcked) {
                val ackResult = textApiClient.acknowledgeMessage(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    messageId = msg.messageId,
                )
                if (ackResult is W2ApiResult.Success) {
                    synchronized(lock) { acknowledgedIds.add(dedupKey) }
                }
            }
        }
    }

    fun deleteReceived(pairId: String, messageId: String) {
        _receivedMessages.update { list ->
            list.filterNot {
                it.pairId.equals(pairId, ignoreCase = true) &&
                    it.messageId.equals(messageId, ignoreCase = true)
            }
        }
    }

    fun clearAllReceived() {
        _receivedMessages.value = emptyList()
    }

    fun clearReceivedForPair(pairId: String) {
        _receivedMessages.update { list ->
            list.filterNot { it.pairId.equals(pairId, ignoreCase = true) }
        }
    }

    fun clearForPair(pairId: String) {
        val prefix = "${pairId.lowercase()}::"
        synchronized(lock) {
            registeredIds.removeAll { it.startsWith(prefix) }
            acknowledgedIds.removeAll { it.startsWith(prefix) }
        }
        _receivedMessages.update { list ->
            list.filterNot { it.pairId.equals(pairId, ignoreCase = true) }
        }
        _sentMessages.update { list ->
            list.filterNot { it.pairId.equals(pairId, ignoreCase = true) }
        }
    }

    private fun upsertSentRecord(record: SentTextRecord) {
        _sentMessages.update { current ->
            val filtered = current.filterNot {
                it.pairId.equals(record.pairId, ignoreCase = true) &&
                    it.messageId.equals(record.messageId, ignoreCase = true)
            }
            val thisPair = (listOf(record) + filtered.filter { it.pairId.equals(record.pairId, ignoreCase = true) })
                .take(TextBridgeValidation.MAX_IN_MEMORY_HISTORY)
            val otherPairs = filtered.filterNot { it.pairId.equals(record.pairId, ignoreCase = true) }
            thisPair + otherPairs
        }
    }
}
