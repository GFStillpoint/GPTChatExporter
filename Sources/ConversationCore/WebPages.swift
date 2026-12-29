import Foundation

/// Only the wire adapter can declare a terminal page. Visibility filtering
/// happens per batch, even if a whole page consists of non-visible records.
public actor WebPages {
    private let id: String
    private var chunks = [Conversation]()
    private var records = 0
    private var finished = false
    private var totalBytes = 0

    public init(id: String) { self.id = id.lowercased() }

    public func append(text: String, page: Int, count: Int, tree: Bool, last: Bool) throws {
        try Task.checkCancellation()
        guard !finished, page == chunks.count + 1, page <= 300, count > records else {
            throw ExportFailure.partialConversation
        }
        let data = Data(text.utf8)
        totalBytes += data.count
        guard totalBytes <= ConversationParser.maxInput else { throw ExportFailure.inputTooLarge }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ExportFailure.invalidResponse
        }
        for key in ["id", "conversation_id"] {
            if let declared = obj[key] as? String, declared.lowercased() != id { throw ExportFailure.noConversation }
        }
        if tree {
            guard page == 1, last, (obj["mapping"] as? [String: Any])?.count == count else {
                throw ExportFailure.partialConversation
            }
        } else {
            guard obj["mapping"] == nil, obj["id"] != nil,
                  (obj["messages"] as? [[String: Any]])?.count == count - records else {
                throw ExportFailure.partialConversation
            }
        }
        chunks.append(try ConversationParser.parseRecord(obj, allowEmptyPage: true))
        records = count
        finished = last
    }

    public func finish() throws -> SourceResult {
        guard finished, let first = chunks.first else { throw ExportFailure.partialConversation }
        var messages = [Message]()
        messages.reserveCapacity(chunks.reduce(0) { $0 + $1.messages.count })
        var skipped = 0, unsupported = 0
        var seen = Set<String>()
        for chunk in chunks.reversed() {
            try Task.checkCancellation()
            for message in chunk.messages {
                guard seen.insert(message.id).inserted else { throw ExportFailure.partialConversation }
                messages.append(message)
            }
            skipped += chunk.omittedNodes
            unsupported += chunk.unsupportedVisibleNodes ?? 0
        }
        guard !messages.isEmpty else { throw ExportFailure.noMessages }
        let warnings = chunks.first(where: { !$0.warnings.isEmpty })?.warnings ?? []
        chunks.removeAll()
        return SourceResult(conversations: [
            Conversation(id: id, title: first.title, createdAt: first.createdAt, updatedAt: first.updatedAt,
                         messages: messages, omittedNodes: skipped, warnings: warnings, unsupportedVisibleNodes: unsupported)
        ])
    }
}

/// Keep only the remaining part of the interval between history request starts.
public enum HistoryPacing {
    public static func wait(after elapsed: Duration) -> Duration {
        max(.zero, .milliseconds(250) - max(.zero, elapsed))
    }
}
