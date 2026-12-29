import Foundation

public enum ExportFailure: String, Error, Sendable {
    case invalidJSON, unsupportedFormat, missingCurrentNode, brokenTree, noMessages
    case inputTooLarge, noSelection, noConversation, notAuthorized, invalidResponse, storageFailure
    case invalidArchive, staleConversation
    case archiveMissing, ambiguousArchive, attachmentUnavailable, partialConversation, captureUnavailable, rateLimited, requestTimeout, serverUnavailable
}

public struct Attachment: Codable, Sendable, Hashable {
    public enum Category: String, Codable, Sendable, CaseIterable { case uploaded, generated, media }
    public let id: String
    public let filename: String
    public let category: Category
    public var status: String
    public var relativePath: String?
    public init(id: String, filename: String, category: Category, status: String = "not_requested", relativePath: String? = nil) {
        self.id = id; self.filename = filename; self.category = category
        self.status = status; self.relativePath = relativePath
    }
}

public struct Message: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let role: String
    public let timestamp: Double?
    public let content: String
    public let references: [String]
    public let attachments: [Attachment]
    public init(id: String, role: String, timestamp: Double? = nil, content: String,
                references: [String] = [], attachments: [Attachment] = []) {
        self.id = id; self.role = role; self.timestamp = timestamp; self.content = content
        self.references = references; self.attachments = attachments
    }
}

public struct Conversation: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let createdAt: Double?
    public let updatedAt: Double?
    public var messages: [Message]
    public let omittedNodes: Int
    public let unsupportedVisibleNodes: Int?
    public let warnings: [String]
    public init(id: String, title: String, createdAt: Double? = nil, updatedAt: Double? = nil,
                messages: [Message], omittedNodes: Int = 0, warnings: [String] = [], unsupportedVisibleNodes: Int? = nil) {
        self.id = id; self.title = title; self.createdAt = createdAt; self.updatedAt = updatedAt
        self.messages = messages; self.omittedNodes = omittedNodes; self.warnings = warnings; self.unsupportedVisibleNodes = unsupportedVisibleNodes
    }
}

public struct ExportDocument: Codable, Sendable, Equatable {
    public let schemaVersion: String
    public let visibilityPolicy: String?
    public let conversations: [Conversation]
    public let attachments: [Attachment]
    public init(conversations: [Conversation], attachments: [Attachment] = []) {
        self.schemaVersion = "1.0"; self.visibilityPolicy = "visible_transcript_v1"; self.conversations = conversations; self.attachments = attachments
    }
}

public struct ExportOptions: Sendable {
    public var categories: Set<Attachment.Category>
    public var merge: Bool
    public init(categories: Set<Attachment.Category> = [], merge: Bool = false) {
        self.categories = categories; self.merge = merge
    }
}

public struct SourceResult: Sendable {
    public let conversations: [Conversation]
    public let rejectedCount: Int
    public init(conversations: [Conversation], rejectedCount: Int = 0) {
        self.conversations = conversations; self.rejectedCount = rejectedCount
    }
}

public protocol ConversationSource: Sendable {
    func load() async throws -> SourceResult
}
