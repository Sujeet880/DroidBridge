import Foundation
import NIOHTTP1

public enum TextBridgeEnqueueError: Error, LocalizedError, Equatable, Sendable {
    case emptyOrWhitespace
    case payloadTooLarge(actual: Int, limit: Int)
    case queueFull(limit: Int)

    public var errorDescription: String? {
        switch self {
        case .emptyOrWhitespace:
            return "Enter or paste non-empty text before sending."
        case .payloadTooLarge(let actual, let limit):
            return "Text is \(actual) bytes; maximum allowed is \(limit) bytes (64 KiB UTF-8)."
        case .queueFull(let limit):
            return "Pending message queue is full (\(limit) unacknowledged messages)."
        }
    }
}

/// Pair-scoped, in-memory-only Text Bridge v1.0 coordinator.
/// Never persists messages to disk and never logs message text contents.
public final class TextBridgeCoordinator: @unchecked Sendable {
    private struct QueuedEntry {
        let dto: TextInboxMessageDTO
        let enqueuedAt: Date
    }

    private struct ReceivedEntry {
        let messageId: String
        let text: String
        let receivedAt: Date
    }

    private let lock = NSLock()
    private var macToAndroidPending: [UUID: [QueuedEntry]] = [:]
    private var macToAndroidAcked: [UUID: [String: Date]] = [:]
    private var androidToMacReceived: [UUID: [String: ReceivedEntry]] = [:]

    public var onIncomingMessage: (@Sendable (_ pairId: UUID, _ peerName: String, _ message: TextInboxMessageDTO) -> Void)?
    public var onOutgoingDelivered: (@Sendable (_ pairId: UUID, _ messageId: UUID) -> Void)?

    public init() {}

    public func enqueueOutgoing(
        pairId: UUID,
        text: String,
        now: Date = Date()
    ) -> Result<TextInboxMessageDTO, TextBridgeEnqueueError> {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failure(.emptyOrWhitespace)
        }
        let byteCount = text.utf8.count
        if byteCount > TextBridgeProtocol.maxUtf8Bytes {
            return .failure(.payloadTooLarge(actual: byteCount, limit: TextBridgeProtocol.maxUtf8Bytes))
        }

        let dto = TextInboxMessageDTO(
            v: WiFiProtocol.version,
            messageId: UUID().uuidString.lowercased(),
            text: text,
            createdAtEpochMs: max(1, Int64((now.timeIntervalSince1970 * 1000.0).rounded()))
        )

        let added: Bool = lock.withLock {
            pruneLocked(pairId: pairId, now: now)
            let existing = macToAndroidPending[pairId] ?? []
            guard existing.count < TextBridgeProtocol.maxPendingPerPair else {
                return false
            }
            macToAndroidPending[pairId, default: []].append(QueuedEntry(dto: dto, enqueuedAt: now))
            return true
        }
        guard added else {
            return .failure(.queueFull(limit: TextBridgeProtocol.maxPendingPerPair))
        }
        return .success(dto)
    }

    public func handleSubmitAndroidMessage(
        pairId: UUID,
        peerName: String,
        bodyData: Data,
        now: Date = Date()
    ) -> (HTTPResponseStatus, Data) {
        guard let req = try? StrictJSONCodec.decodeValidated(TextMessageSubmitRequestDTO.self, from: bodyData),
              req.v == WiFiProtocol.version,
              ProtocolValidation.isValidUUID(req.messageId),
              req.createdAtEpochMs > 0 else {
            return (.badRequest, encodeError(code: .invalidRequest, message: "Invalid text message payload."))
        }
        if req.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (.badRequest, encodeError(code: .invalidRequest, message: "Text message must not be empty or whitespace-only."))
        }
        if req.text.utf8.count > TextBridgeProtocol.maxUtf8Bytes {
            return (.payloadTooLarge, encodeError(code: .limitExceeded, message: "Text message exceeds 64 KiB UTF-8 limit."))
        }

        let normalizedId = req.messageId.lowercased()
        enum Outcome {
            case created
            case identicalRetry
            case conflict
            case queueFull
        }

        let outcome: Outcome = lock.withLock {
            pruneLocked(pairId: pairId, now: now)
            var bucket = androidToMacReceived[pairId] ?? [:]
            if let existing = bucket[normalizedId] {
                return existing.text == req.text ? .identicalRetry : .conflict
            }
            if bucket.count >= TextBridgeProtocol.maxPendingPerPair {
                return .queueFull
            }
            bucket[normalizedId] = ReceivedEntry(messageId: normalizedId, text: req.text, receivedAt: now)
            androidToMacReceived[pairId] = bucket
            return .created
        }

        switch outcome {
        case .created:
            let dto = TextInboxMessageDTO(
                v: WiFiProtocol.version,
                messageId: normalizedId,
                text: req.text,
                createdAtEpochMs: req.createdAtEpochMs
            )
            onIncomingMessage?(pairId, peerName, dto)
            return (.created, encodeJSON(TextMessageSubmitResponseDTO(messageId: normalizedId, state: "accepted")))
        case .identicalRetry:
            return (.ok, encodeJSON(TextMessageSubmitResponseDTO(messageId: normalizedId, state: "accepted")))
        case .conflict:
            return (.conflict, encodeError(code: .conflict, message: "Message ID already exists with different content."))
        case .queueFull:
            return (.tooManyRequests, encodeError(code: .rateLimited, message: "Pending text queue limit reached."))
        }
    }

    public func pendingCount(for pairId: UUID, now: Date = Date()) -> Int {
        lock.withLock {
            pruneLocked(pairId: pairId, now: now)
            return (macToAndroidPending[pairId] ?? []).count
        }
    }

    public func handlePollInbox(pairId: UUID, now: Date = Date()) -> (HTTPResponseStatus, Data) {
        let allPending: [TextInboxMessageDTO] = lock.withLock {
            pruneLocked(pairId: pairId, now: now)
            return (macToAndroidPending[pairId] ?? []).map(\.dto)
        }
        // Bound inbox response to 256 KiB using oldest-first complete messages + hasMore.
        var batch: [TextInboxMessageDTO] = []
        var hasMore = false
        let encoder = JSONEncoder()
        let baseOverhead = 36 // {"v":1,"messages":[],"hasMore":true}
        var estimatedBytes = baseOverhead
        for message in allPending {
            let encodedMsgSize = (try? encoder.encode(message).count) ?? (message.text.utf8.count + 96)
            let nextTotal = estimatedBytes + encodedMsgSize + (batch.isEmpty ? 0 : 1)
            if !batch.isEmpty && nextTotal > WiFiProtocol.maxJSONBodyBytes {
                hasMore = true
                break
            }
            batch.append(message)
            estimatedBytes = nextTotal
        }
        let dto = TextInboxResponseDTO(messages: batch, hasMore: hasMore ? true : nil)
        return (.ok, encodeJSON(dto))
    }

    public func handleAckMessage(
        pairId: UUID,
        messageIdRaw: String,
        now: Date = Date()
    ) -> (HTTPResponseStatus, Data) {
        guard ProtocolValidation.isValidUUID(messageIdRaw),
              let messageUUID = UUID(uuidString: messageIdRaw) else {
            return (.badRequest, encodeError(code: .invalidRequest, message: "Invalid messageId."))
        }
        let normalizedId = messageIdRaw.lowercased()
        enum AckOutcome {
            case newlyDelivered
            case alreadyDelivered
            case notFound
        }

        let outcome: AckOutcome = lock.withLock {
            pruneLocked(pairId: pairId, now: now)
            if macToAndroidAcked[pairId]?[normalizedId] != nil {
                return .alreadyDelivered
            }
            guard var list = macToAndroidPending[pairId],
                  let idx = list.firstIndex(where: { $0.dto.messageId.caseInsensitiveCompare(normalizedId) == .orderedSame }) else {
                return .notFound
            }
            list.remove(at: idx)
            macToAndroidPending[pairId] = list.isEmpty ? nil : list
            macToAndroidAcked[pairId, default: [:]][normalizedId] = now
            return .newlyDelivered
        }

        switch outcome {
        case .newlyDelivered:
            onOutgoingDelivered?(pairId, messageUUID)
            return (.ok, encodeJSON(TextAckResponseDTO(messageId: normalizedId, state: "delivered")))
        case .alreadyDelivered:
            return (.ok, encodeJSON(TextAckResponseDTO(messageId: normalizedId, state: "delivered")))
        case .notFound:
            return (.notFound, encodeError(code: .notFound, message: "Text message not found or expired."))
        }
    }

    public func pendingOutgoingCount(for pairId: UUID, now: Date = Date()) -> Int {
        lock.withLock {
            pruneLocked(pairId: pairId, now: now)
            return macToAndroidPending[pairId]?.count ?? 0
        }
    }

    public func revokePair(_ pairId: UUID) {
        lock.withLock {
            macToAndroidPending.removeValue(forKey: pairId)
            macToAndroidAcked.removeValue(forKey: pairId)
            androidToMacReceived.removeValue(forKey: pairId)
        }
    }

    public func revokeAll() {
        lock.withLock {
            macToAndroidPending.removeAll()
            macToAndroidAcked.removeAll()
            androidToMacReceived.removeAll()
        }
    }

    private func pruneLocked(pairId: UUID, now: Date) {
        let expirySeconds = TimeInterval(TextBridgeProtocol.pendingExpiryMs) / 1000.0
        if var pending = macToAndroidPending[pairId] {
            pending.removeAll { now.timeIntervalSince($0.enqueuedAt) > expirySeconds }
            macToAndroidPending[pairId] = pending.isEmpty ? nil : pending
        }
        if var acked = macToAndroidAcked[pairId] {
            acked = acked.filter { now.timeIntervalSince($0.value) <= expirySeconds }
            macToAndroidAcked[pairId] = acked.isEmpty ? nil : acked
        }
        if var received = androidToMacReceived[pairId] {
            received = received.filter { now.timeIntervalSince($0.value.receivedAt) <= expirySeconds }
            androidToMacReceived[pairId] = received.isEmpty ? nil : received
        }
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
    }

    private func encodeError(code: WiFiErrorCode, message: String) -> Data {
        encodeJSON(WiFiErrorResponseDTO(code: code, message: message))
    }
}
