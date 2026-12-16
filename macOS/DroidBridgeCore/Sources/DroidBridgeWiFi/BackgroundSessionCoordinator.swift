import Foundation
import NIOHTTP1

public enum BackgroundPeerLeaseState: String, Equatable, Sendable {
    case connected
    case reconnecting
    case offline
    case unavailable
    case legacy
}

public struct BackgroundHeartbeatRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let sessionId: String
    public let sequence: Int
    public let mode: String
    public let receivingEnabled: Bool
    public let notificationsEnabled: Bool

    public init(
        v: Int = WiFiProtocol.version,
        sessionId: String,
        sequence: Int,
        mode: String,
        receivingEnabled: Bool,
        notificationsEnabled: Bool
    ) {
        self.v = v
        self.sessionId = sessionId
        self.sequence = sequence
        self.mode = mode
        self.receivingEnabled = receivingEnabled
        self.notificationsEnabled = notificationsEnabled
    }
}

public struct BackgroundHeartbeatResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let sessionId: String
    public let acceptedSequence: Int
    public let leaseSeconds: Int
    public let heartbeatIntervalSeconds: Int
    public let pendingFileOffers: Int
    public let pendingTextMessages: Int

    public init(
        v: Int = WiFiProtocol.version,
        sessionId: String,
        acceptedSequence: Int,
        leaseSeconds: Int = BackgroundSessionCoordinator.leaseSeconds,
        heartbeatIntervalSeconds: Int = BackgroundSessionCoordinator.heartbeatIntervalSeconds,
        pendingFileOffers: Int,
        pendingTextMessages: Int
    ) {
        self.v = v
        self.sessionId = sessionId
        self.acceptedSequence = acceptedSequence
        self.leaseSeconds = leaseSeconds
        self.heartbeatIntervalSeconds = heartbeatIntervalSeconds
        self.pendingFileOffers = pendingFileOffers
        self.pendingTextMessages = pendingTextMessages
    }
}

/// Manages Phase 4 `background_v1` pair-scoped heartbeat sessions and monotonic lease evaluation.
public final class BackgroundSessionCoordinator: @unchecked Sendable {
    public static let capability = "background_v1"
    public static let heartbeatIntervalSeconds = 15
    public static let leaseSeconds = 45
    public static let reconnectGraceSeconds = 90
    public static let maxRetiredSessionsPerPair = 32

    private static let validModes: Set<String> = ["foreground", "background", "unavailable"]

    private struct SessionRecord {
        let sessionId: String
        var acceptedSequence: Int
        var lastRequest: BackgroundHeartbeatRequestDTO
        var lastAcceptedAt: ContinuousClock.Instant
        var retiredByUnavailable: Bool
    }

    private struct PairBucket {
        var activeSession: SessionRecord?
        var retiredSessionIds: [String] = []
    }

    private let lock = NSLock()
    private let nowProvider: @Sendable () -> ContinuousClock.Instant
    private var pairs: [UUID: PairBucket] = [:]

    public var onSessionUpdated: ((_ pairId: UUID, _ state: BackgroundPeerLeaseState) -> Void)?

    public init(nowProvider: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.nowProvider = nowProvider
    }

    public func handleHeartbeat(
        pairId: UUID,
        request: BackgroundHeartbeatRequestDTO,
        pendingFileOffers: Int,
        pendingTextMessages: Int
    ) -> (HTTPResponseStatus, Data) {
        guard request.v == WiFiProtocol.version,
              ProtocolValidation.isValidUUID(request.sessionId),
              request.sequence >= 1,
              Self.validModes.contains(request.mode) else {
            return (.badRequest, encodeError(code: .invalidRequest, message: "Invalid heartbeat payload."))
        }

        let normalizedSessionId = request.sessionId.lowercased()
        let normalizedRequest = BackgroundHeartbeatRequestDTO(
            v: request.v,
            sessionId: normalizedSessionId,
            sequence: request.sequence,
            mode: request.mode,
            receivingEnabled: request.receivingEnabled,
            notificationsEnabled: request.notificationsEnabled
        )

        let now = nowProvider()
        enum Outcome {
            case accepted(state: BackgroundPeerLeaseState, unavailableStop: Bool)
            case idempotentRetry(state: BackgroundPeerLeaseState, unavailableStop: Bool)
            case conflict(String)
        }

        let outcome: Outcome = lock.withLock {
            var bucket = pairs[pairId] ?? PairBucket()
            if bucket.retiredSessionIds.contains(normalizedSessionId) {
                return .conflict("Heartbeat session has been retired.")
            }

            if var active = bucket.activeSession {
                if active.sessionId == normalizedSessionId {
                    if normalizedRequest.sequence == active.acceptedSequence {
                        if normalizedRequest == active.lastRequest {
                            // Idempotent retry: return 200 without extending lastAcceptedAt.
                            let state = Self.evaluateStateLocked(record: active, now: now)
                            return .idempotentRetry(state: state, unavailableStop: active.retiredByUnavailable)
                        } else {
                            return .conflict("Conflicting heartbeat payload for existing sequence.")
                        }
                    } else if normalizedRequest.sequence < active.acceptedSequence {
                        return .conflict("Stale heartbeat sequence.")
                    } else {
                        let isUnavailableStop = normalizedRequest.mode == "unavailable"
                        active.acceptedSequence = normalizedRequest.sequence
                        active.lastRequest = normalizedRequest
                        active.lastAcceptedAt = now
                        active.retiredByUnavailable = isUnavailableStop
                        if isUnavailableStop {
                            Self.appendRetiredLocked(&bucket, sessionId: normalizedSessionId)
                        }
                        bucket.activeSession = active
                        pairs[pairId] = bucket
                        let state = Self.evaluateStateLocked(record: active, now: now)
                        return .accepted(state: state, unavailableStop: isUnavailableStop)
                    }
                } else {
                    // Newer sessionId replaces previous active session and retires the old one.
                    Self.appendRetiredLocked(&bucket, sessionId: active.sessionId)
                }
            }

            let isUnavailableStop = normalizedRequest.mode == "unavailable"
            let record = SessionRecord(
                sessionId: normalizedSessionId,
                acceptedSequence: normalizedRequest.sequence,
                lastRequest: normalizedRequest,
                lastAcceptedAt: now,
                retiredByUnavailable: isUnavailableStop
            )
            if isUnavailableStop {
                Self.appendRetiredLocked(&bucket, sessionId: normalizedSessionId)
            }
            bucket.activeSession = record
            pairs[pairId] = bucket
            let state = Self.evaluateStateLocked(record: record, now: now)
            return .accepted(state: state, unavailableStop: isUnavailableStop)
        }

        switch outcome {
        case .accepted(let state, let unavailableStop):
            onSessionUpdated?(pairId, state)
            let dto = BackgroundHeartbeatResponseDTO(
                sessionId: normalizedSessionId,
                acceptedSequence: normalizedRequest.sequence,
                pendingFileOffers: unavailableStop ? 0 : max(0, pendingFileOffers),
                pendingTextMessages: unavailableStop ? 0 : max(0, pendingTextMessages)
            )
            return (.ok, encodeJSON(dto))
        case .idempotentRetry(_, let unavailableStop):
            let dto = BackgroundHeartbeatResponseDTO(
                sessionId: normalizedSessionId,
                acceptedSequence: normalizedRequest.sequence,
                pendingFileOffers: unavailableStop ? 0 : max(0, pendingFileOffers),
                pendingTextMessages: unavailableStop ? 0 : max(0, pendingTextMessages)
            )
            return (.ok, encodeJSON(dto))
        case .conflict(let message):
            return (.conflict, encodeError(code: .conflict, message: message))
        }
    }

    public func state(for pairId: UUID) -> BackgroundPeerLeaseState {
        let now = nowProvider()
        return lock.withLock {
            guard let record = pairs[pairId]?.activeSession else {
                return .legacy
            }
            return Self.evaluateStateLocked(record: record, now: now)
        }
    }

    public func clearPair(pairId: UUID) {
        _ = lock.withLock {
            pairs.removeValue(forKey: pairId)
        }
        onSessionUpdated?(pairId, .legacy)
    }

    private static func evaluateStateLocked(
        record: SessionRecord,
        now: ContinuousClock.Instant
    ) -> BackgroundPeerLeaseState {
        if record.retiredByUnavailable || record.lastRequest.mode == "unavailable" || !record.lastRequest.receivingEnabled {
            return .unavailable
        }
        let elapsed = record.lastAcceptedAt.duration(to: now)
        if elapsed <= .seconds(leaseSeconds) {
            return .connected
        }
        if elapsed <= .seconds(reconnectGraceSeconds) {
            return .reconnecting
        }
        return .offline
    }

    private static func appendRetiredLocked(_ bucket: inout PairBucket, sessionId: String) {
        if !bucket.retiredSessionIds.contains(sessionId) {
            bucket.retiredSessionIds.append(sessionId)
            if bucket.retiredSessionIds.count > maxRetiredSessionsPerPair {
                bucket.retiredSessionIds.removeFirst(bucket.retiredSessionIds.count - maxRetiredSessionsPerPair)
            }
        }
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data("{\"v\":1}".utf8)
    }

    private func encodeError(code: WiFiErrorCode, message: String) -> Data {
        encodeJSON(WiFiErrorResponseDTO(code: code, message: message))
    }
}
