import Foundation

public enum TextBridgeProtocol {
    public static let capability = "text_bridge_v1"
    public static let maxUtf8Bytes = 65_536
    public static let maxPendingPerPair = 50
    public static let pendingExpiryMs: Int64 = 600_000
}

public struct TextMessageSubmitRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let messageId: String
    public let text: String
    public let createdAtEpochMs: Int64

    public init(v: Int = WiFiProtocol.version, messageId: String, text: String, createdAtEpochMs: Int64) {
        self.v = v
        self.messageId = messageId
        self.text = text
        self.createdAtEpochMs = createdAtEpochMs
    }
}

public struct TextMessageSubmitResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let messageId: String
    public let state: String

    public init(v: Int = WiFiProtocol.version, messageId: String, state: String = "accepted") {
        self.v = v
        self.messageId = messageId
        self.state = state
    }
}

public struct TextInboxMessageDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let messageId: String
    public let text: String
    public let createdAtEpochMs: Int64

    public init(v: Int = WiFiProtocol.version, messageId: String, text: String, createdAtEpochMs: Int64) {
        self.v = v
        self.messageId = messageId
        self.text = text
        self.createdAtEpochMs = createdAtEpochMs
    }
}

public struct TextInboxResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let messages: [TextInboxMessageDTO]
    public let hasMore: Bool?

    public init(v: Int = WiFiProtocol.version, messages: [TextInboxMessageDTO], hasMore: Bool? = nil) {
        self.v = v
        self.messages = messages
        self.hasMore = hasMore
    }
}

public struct TextAckResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let messageId: String
    public let state: String

    public init(v: Int = WiFiProtocol.version, messageId: String, state: String = "delivered") {
        self.v = v
        self.messageId = messageId
        self.state = state
    }
}
