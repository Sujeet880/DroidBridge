import Foundation

public struct ActivePairingInvitation: Equatable, Sendable {
    public let token: String
    public let createdAt: Date
    public let expiresAt: Date

    public init(token: String, createdAt: Date, expiresAt: Date) {
        self.token = token
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }
}

public struct PendingPairApproval: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let phoneId: UUID
    public let phoneName: String
    public let peerAddress: String
    public let requestedAt: Date
    public let expiresAt: Date

    public init(
        id: UUID = UUID(),
        phoneId: UUID,
        phoneName: String,
        peerAddress: String,
        requestedAt: Date,
        expiresAt: Date
    ) {
        self.id = id
        self.phoneId = phoneId
        self.phoneName = phoneName
        self.peerAddress = peerAddress
        self.requestedAt = requestedAt
        self.expiresAt = expiresAt
    }
}

public enum PairingHTTPResult: Sendable {
    case paired(PairResponseDTO)
    case rejected(status: Int, code: WiFiErrorCode, message: String)
}

/// Sliding-window rate limiter protecting pairing endpoints from brute-force/replay abuse.
public final class PairingRateLimiter: @unchecked Sendable {
    private let maxFailures: Int
    private let windowSeconds: TimeInterval
    private let cooldownSeconds: TimeInterval
    private let lock = NSLock()
    private var failureTimestampsByPeer: [String: [Date]] = [:]
    private var blockedUntilByPeer: [String: Date] = [:]

    public init(maxFailures: Int = 5, windowSeconds: TimeInterval = 60, cooldownSeconds: TimeInterval = 60) {
        self.maxFailures = maxFailures
        self.windowSeconds = windowSeconds
        self.cooldownSeconds = cooldownSeconds
    }

    public func isBlocked(peerKey: String, now: Date = Date()) -> Bool {
        lock.withLock {
            if let until = blockedUntilByPeer[peerKey] {
                if now < until {
                    return true
                }
                blockedUntilByPeer.removeValue(forKey: peerKey)
            }
            return false
        }
    }

    public func recordFailure(peerKey: String, now: Date = Date()) {
        lock.withLock {
            let cutoff = now.addingTimeInterval(-windowSeconds)
            var list = (failureTimestampsByPeer[peerKey] ?? []).filter { $0 >= cutoff }
            list.append(now)
            failureTimestampsByPeer[peerKey] = list
            if list.count >= maxFailures {
                blockedUntilByPeer[peerKey] = now.addingTimeInterval(cooldownSeconds)
                failureTimestampsByPeer.removeValue(forKey: peerKey)
            }
        }
    }

    public func reset(peerKey: String) {
        lock.withLock {
            failureTimestampsByPeer.removeValue(forKey: peerKey)
            blockedUntilByPeer.removeValue(forKey: peerKey)
        }
    }
}

/// Manages single-use in-memory pairing invitations, rate limits, and explicit user confirmations.
public final class PairingCoordinator: @unchecked Sendable {
    private struct InviteSlot {
        let token: String
        let createdAt: Date
        let expiresAt: Date
        var consumed: Bool
    }

    private let macId: UUID
    private let trustStore: TrustedDeviceStore
    private let rateLimiter: PairingRateLimiter
    private let lock = NSLock()
    private let nowProvider: @Sendable () -> Date

    private var activeSlot: InviteSlot?
    private var recentConsumedSlots: [InviteSlot] = []

    public init(
        macId: UUID,
        trustStore: TrustedDeviceStore,
        rateLimiter: PairingRateLimiter = PairingRateLimiter(),
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.macId = macId
        self.trustStore = trustStore
        self.rateLimiter = rateLimiter
        self.nowProvider = nowProvider
    }

    public func generateInvitation(ttl: TimeInterval = WiFiProtocol.inviteTTLSeconds) throws -> ActivePairingInvitation {
        let token = try SecureTokenGenerator.randomToken()
        let now = nowProvider()
        let boundedTTL = max(1, min(ttl, WiFiProtocol.inviteTTLSeconds))
        let expiresAt = now.addingTimeInterval(boundedTTL)

        lock.withLock {
            if let prev = activeSlot {
                archiveSlotLocked(prev, now: now)
            }
            activeSlot = InviteSlot(token: token, createdAt: now, expiresAt: expiresAt, consumed: false)
        }
        return ActivePairingInvitation(token: token, createdAt: now, expiresAt: expiresAt)
    }

    public func invalidateActiveInvitation() {
        let now = nowProvider()
        lock.withLock {
            if let prev = activeSlot {
                archiveSlotLocked(prev, now: now)
            }
            activeSlot = nil
        }
    }

    public func handlePairRequest(
        bodyData: Data,
        peerAddress: String,
        requestApproval: @escaping @Sendable (PendingPairApproval) async -> Bool
    ) async -> PairingHTTPResult {
        let now = nowProvider()
        if rateLimiter.isBlocked(peerKey: peerAddress, now: now) {
            return .rejected(status: 429, code: .rateLimited, message: "Too many invalid pairing attempts. Try again shortly.")
        }

        let req: PairRequestDTO
        do {
            req = try StrictJSONCodec.decodeValidated(PairRequestDTO.self, from: bodyData)
        } catch StrictJSONValidationError.payloadTooLarge {
            return .rejected(status: 413, code: .limitExceeded, message: "Pairing request exceeds maximum payload size.")
        } catch StrictJSONValidationError.unsupportedVersion {
            return .rejected(status: 426, code: .versionUnsupported, message: "Unsupported protocol version.")
        } catch {
            return .rejected(status: 400, code: .invalidRequest, message: "Invalid pairing request payload.")
        }

        let trimmedName = req.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ProtocolValidation.isValidUUID(req.phoneId),
              let phoneUUID = UUID(uuidString: req.phoneId),
              ProtocolValidation.isValidBearerOrInviteToken(req.invite),
              !trimmedName.isEmpty,
              trimmedName.count <= 120 else {
            return .rejected(status: 400, code: .invalidRequest, message: "Pairing request contains invalid device metadata.")
        }

        enum InviteCheck {
            case valid(expiresAt: Date)
            case expired
            case replayed
            case invalid
        }

        let checkResult: InviteCheck = lock.withLock {
            pruneRecentSlotsLocked(now: now)
            if let current = activeSlot, ConstantTime.equals(current.token, req.invite) {
                if now >= current.expiresAt {
                    archiveSlotLocked(current, now: now)
                    activeSlot = nil
                    return .expired
                }
                var consumedSlot = current
                consumedSlot.consumed = true
                activeSlot = nil
                archiveSlotLocked(consumedSlot, now: now)
                return .valid(expiresAt: current.expiresAt)
            }

            if let historic = recentConsumedSlots.first(where: { ConstantTime.equals($0.token, req.invite) }) {
                return historic.consumed ? .replayed : .expired
            }
            return .invalid
        }

        let inviteExpiresAt: Date
        switch checkResult {
        case .valid(let expiresAt):
            inviteExpiresAt = expiresAt
        case .expired:
            rateLimiter.recordFailure(peerKey: peerAddress, now: now)
            return .rejected(status: 410, code: .expired, message: "Pairing invitation has expired.")
        case .replayed:
            rateLimiter.recordFailure(peerKey: peerAddress, now: now)
            return .rejected(status: 410, code: .expired, message: "Pairing invitation has already been used.")
        case .invalid:
            rateLimiter.recordFailure(peerKey: peerAddress, now: now)
            return .rejected(status: 401, code: .unauthorized, message: "Pairing invitation is invalid or inactive.")
        }

        let remainingInvite = inviteExpiresAt.timeIntervalSince(now)
        let approvalTimeout = max(0.05, min(WiFiProtocol.approvalTimeoutSeconds, remainingInvite))
        let approvalDeadline = now.addingTimeInterval(approvalTimeout)

        let pending = PendingPairApproval(
            phoneId: phoneUUID,
            phoneName: trimmedName,
            peerAddress: peerAddress,
            requestedAt: now,
            expiresAt: approvalDeadline
        )

        enum ApprovalOutcome: Sendable {
            case decided(Bool)
            case timedOut
        }

        let outcome: ApprovalOutcome = await withTaskGroup(of: ApprovalOutcome.self) { group in
            group.addTask {
                .decided(await requestApproval(pending))
            }
            group.addTask {
                let ns = UInt64(max(50_000_000, approvalTimeout * 1_000_000_000))
                try? await Task.sleep(nanoseconds: ns)
                return .timedOut
            }
            let first = await group.next() ?? .timedOut
            group.cancelAll()
            return first
        }

        switch outcome {
        case .timedOut:
            return .rejected(status: 410, code: .expired, message: "Pairing confirmation timed out.")
        case .decided(false):
            return .rejected(status: 403, code: .denied, message: "Pairing request was declined on Mac.")
        case .decided(true):
            if nowProvider() >= approvalDeadline {
                return .rejected(status: 410, code: .expired, message: "Pairing invitation expired before approval completed.")
            }
            do {
                let bearerToken = try SecureTokenGenerator.randomToken()
                let saved = try trustStore.registerPairedDevice(
                    phoneId: phoneUUID,
                    name: trimmedName,
                    rawBearerToken: bearerToken,
                    now: nowProvider()
                )
                rateLimiter.reset(peerKey: peerAddress)
                let response = PairResponseDTO(
                    macId: macId.uuidString.lowercased(),
                    phoneId: phoneUUID.uuidString.lowercased(),
                    pairId: saved.pairId.uuidString.lowercased(),
                    token: bearerToken
                )
                return .paired(response)
            } catch {
                return .rejected(status: 500, code: .internal, message: "Unable to persist paired device credentials.")
            }
        }
    }

    private func archiveSlotLocked(_ slot: InviteSlot, now: Date) {
        pruneRecentSlotsLocked(now: now)
        recentConsumedSlots.append(slot)
    }

    private func pruneRecentSlotsLocked(now: Date) {
        let cutoff = now.addingTimeInterval(-600)
        recentConsumedSlots.removeAll { $0.createdAt < cutoff }
    }
}
