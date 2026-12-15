import AppKit
import Foundation

public enum TextBridgeValidationError: Error, LocalizedError, Equatable, Sendable {
    case emptyOrWhitespace
    case exceedsMaxBytes(actual: Int, limit: Int)

    public var errorDescription: String? {
        switch self {
        case .emptyOrWhitespace:
            return "Enter or paste non-empty text before sending."
        case .exceedsMaxBytes(let actual, let limit):
            return "Text is \(actual) bytes; maximum allowed is \(limit) bytes (64 KiB UTF-8)."
        }
    }
}

public enum TextBridgeDeliveryState: Equatable, Sendable {
    case sending
    case delivered
    case failed(String)

    public var label: String {
        switch self {
        case .sending: return "Sending…"
        case .delivered: return "Delivered"
        case .failed(let reason): return "Failed: \(reason)"
        }
    }
}

public enum TextBridgeDirection: Equatable, Sendable {
    case incoming
    case outgoing
}

public struct TextBridgeMessage: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let pairId: UUID
    public let senderName: String
    public let text: String
    public let timestamp: Date
    public let direction: TextBridgeDirection
    public var deliveryState: TextBridgeDeliveryState

    public init(
        id: UUID = UUID(),
        pairId: UUID,
        senderName: String,
        text: String,
        timestamp: Date = Date(),
        direction: TextBridgeDirection,
        deliveryState: TextBridgeDeliveryState
    ) {
        self.id = id
        self.pairId = pairId
        self.senderName = senderName
        self.text = text
        self.timestamp = timestamp
        self.direction = direction
        self.deliveryState = deliveryState
    }
}

/// In-memory-only Text Bridge store (max 20 entries, zero disk persistence, zero clipboard polling).
@MainActor
public final class TextBridgeStore: ObservableObject {
    public static let maxUTF8Bytes: Int = 64 * 1024
    public static let maxInMemoryEntries: Int = 20

    @Published public private(set) var messages: [TextBridgeMessage] = []
    @Published public var lastErrorMessage: String?
    @Published public private(set) var unreadCount: Int = 0
    @Published public var isWorkspaceVisible: Bool = false {
        didSet {
            if isWorkspaceVisible {
                unreadCount = 0
            }
        }
    }
    @Published public var highlightedMessageID: UUID?

    public init() {}

    public static func validateOutgoingText(_ raw: String) -> Result<String, TextBridgeValidationError> {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failure(.emptyOrWhitespace)
        }
        let byteCount = raw.utf8.count
        if byteCount > maxUTF8Bytes {
            return .failure(.exceedsMaxBytes(actual: byteCount, limit: maxUTF8Bytes))
        }
        // Preserve exact original text (whitespace, newlines, Unicode, emojis, code, URLs).
        return .success(raw)
    }

    public func messages(for pairId: UUID) -> [TextBridgeMessage] {
        messages.filter { $0.pairId == pairId }
    }

    public func pasteFromClipboard() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    public func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    @discardableResult
    public func enqueueOutgoingMessage(id: UUID, pairId: UUID, validText: String, senderName: String = "This Mac") -> TextBridgeMessage {
        lastErrorMessage = nil
        let msg = TextBridgeMessage(
            id: id,
            pairId: pairId,
            senderName: senderName,
            text: validText,
            timestamp: Date(),
            direction: .outgoing,
            deliveryState: .sending
        )
        appendBounded(msg)
        return msg
    }

    public func markOutgoingDelivered(pairId: UUID, messageId: UUID) {
        guard let idx = messages.firstIndex(where: { $0.id == messageId && $0.pairId == pairId }) else { return }
        messages[idx].deliveryState = .delivered
    }

    public func markOutgoingFailed(pairId: UUID, messageId: UUID, reason: String) {
        guard let idx = messages.firstIndex(where: { $0.id == messageId && $0.pairId == pairId }) else { return }
        messages[idx].deliveryState = .failed(reason)
    }

    @discardableResult
    public func prepareOutgoingMessage(rawText: String, pairId: UUID, senderName: String = "This Mac") -> TextBridgeMessage? {
        switch Self.validateOutgoingText(rawText) {
        case .failure(let err):
            lastErrorMessage = err.localizedDescription
            return nil
        case .success(let validText):
            return enqueueOutgoingMessage(id: UUID(), pairId: pairId, validText: validText, senderName: senderName)
        }
    }

    @discardableResult
    public func recordIncomingMessage(id: UUID = UUID(), pairId: UUID, senderName: String, text: String, timestamp: Date = Date()) -> Bool {
        guard case .success(let validText) = Self.validateOutgoingText(text) else { return false }
        guard !messages.contains(where: { $0.id == id && $0.pairId == pairId }) else { return false }
        let msg = TextBridgeMessage(
            id: id,
            pairId: pairId,
            senderName: senderName,
            text: validText,
            timestamp: timestamp,
            direction: .incoming,
            deliveryState: .delivered
        )
        appendBounded(msg)
        if !isWorkspaceVisible {
            unreadCount += 1
        }
        return true
    }

    public func deleteMessage(id: UUID) {
        messages.removeAll { $0.id == id }
        if highlightedMessageID == id {
            highlightedMessageID = nil
        }
    }

    public func clearMessages(for pairId: UUID) {
        messages.removeAll { $0.pairId == pairId }
        unreadCount = 0
    }

    public func clearAll() {
        messages.removeAll()
        lastErrorMessage = nil
        unreadCount = 0
        highlightedMessageID = nil
    }

    private func appendBounded(_ message: TextBridgeMessage) {
        messages.insert(message, at: 0)
        if messages.count > Self.maxInMemoryEntries {
            messages = Array(messages.prefix(Self.maxInMemoryEntries))
        }
    }
}
