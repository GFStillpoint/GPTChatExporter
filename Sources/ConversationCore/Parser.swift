import Foundation

public enum ConversationParser {
    public static let maxInput = 200 * 1024 * 1024

    public static func parse(_ data: Data) throws -> SourceResult {
        guard data.count <= maxInput else { throw ExportFailure.inputTooLarge }
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        if let document = try? decoder.decode(ExportDocument.self, from: data),
           document.schemaVersion == "1.0" {
            let imported = document.visibilityPolicy == "visible_transcript_v1" ? document.conversations : document.conversations.map(MessageVisibility.cleanLegacy)
            let valid = imported.filter { !$0.messages.isEmpty && $0.messages.allSatisfy { ["user","assistant"].contains($0.role) } }
            guard !valid.isEmpty else { throw ExportFailure.noMessages }
            return SourceResult(conversations: valid, rejectedCount: document.conversations.count - valid.count)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) else { throw ExportFailure.invalidJSON }
        let records: [[String: Any]]
        if let array = root as? [[String: Any]] { records = array }
        else if let object = root as? [String: Any] {
            if object["exporter_page_bundle"] as? Int == 1 {
                records = [try PaginationAssembler.assemble(object)]
            } else { records = [object] }
        }
        else { throw ExportFailure.unsupportedFormat }
        var result = [Conversation](); var rejected = 0
        for record in records {
            try Task.checkCancellation()
            do { result.append(try parseRecord(record)) }
            catch is CancellationError { throw CancellationError() }
            catch let error as ExportFailure {
                if records.count == 1 { throw error }
                rejected += 1
            } catch { rejected += 1 }
        }
        guard !result.isEmpty else { throw ExportFailure.unsupportedFormat }
        return SourceResult(conversations: result, rejectedCount: rejected)
    }

    public static func parseRecord(_ record: [String: Any]) throws -> Conversation {
        try parseRecord(record, allowEmptyPage: false)
    }

    static func parseRecord(_ record: [String: Any], allowEmptyPage: Bool) throws -> Conversation {
        let id = record["id"] as? String ?? record["conversation_id"] as? String ?? UUID().uuidString
        let title = record["title"] as? String ?? "Conversation"
        var messages = [Message](); var skipped = 0; var unsupported = 0; var warnings = [String]()
        // Mixed text and unrecognized parts can still yield a visible message.
        func append(_ raw: [String: Any], fallbackID: String) {
            let role = (raw["author"] as? [String: Any])?["role"] as? String ?? raw["role"] as? String ?? ""
            var unknownPart = false
            if let parsed = parseMessage(raw, fallbackID: fallbackID, unknownPart: &unknownPart) {
                messages.append(parsed)
                if unknownPart { unsupported += 1 }
            } else {
                skipped += 1
                if MessageVisibility.isVisible(raw, role: role) {
                    let content = raw["content"] as? [String: Any] ?? [:]
                    let type = content["content_type"] as? String ?? "text"
                    if !["text","multimodal_text","code","execution_output"].contains(type) { unsupported += 1 }
                }
            }
        }
        if let mapping = record["mapping"] as? [String: [String: Any]] {
            guard var cursor = record["current_node"] as? String else { throw ExportFailure.missingCurrentNode }
            var visited = Set<String>(); var path = [[String: Any]]()
            while true {
                try Task.checkCancellation()
                guard visited.insert(cursor).inserted, let node = mapping[cursor] else { throw ExportFailure.brokenTree }
                path.append(node)
                guard let parent = node["parent"] as? String else {
                    if let value = node["parent"], !(value is NSNull) { throw ExportFailure.brokenTree }
                    break
                }
                cursor = parent
            }
            for node in path.reversed() {
                if let raw = node["message"] as? [String: Any] {
                    append(raw, fallbackID: node["id"] as? String ?? UUID().uuidString)
                }
            }
            // Off-path historical branches are intentionally excluded.
        } else if let array = record["messages"] as? [[String: Any]] {
            if let page = record["page_info"] as? [String: Any],
               page["has_previous_page"] as? Bool != false || page["has_next_page"] as? Bool != false {
                throw ExportFailure.partialConversation
            }
            for (index, raw) in array.enumerated() {
                try Task.checkCancellation()
                append(raw["message"] as? [String: Any] ?? raw, fallbackID: raw["id"] as? String ?? "message-\(index)")
            }
        } else { throw ExportFailure.unsupportedFormat }
        guard allowEmptyPage || !messages.isEmpty else { throw ExportFailure.noMessages }
        if skipped > 0 { warnings.append("Non-visible, tool, unsupported, or empty records were excluded from the transcript.") }
        return Conversation(id: id, title: title,
            createdAt: number(record["create_time"]), updatedAt: number(record["update_time"]),
            messages: messages, omittedNodes: skipped, warnings: warnings, unsupportedVisibleNodes: unsupported)
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
    private static func parseMessage(_ raw: [String: Any], fallbackID: String, unknownPart: inout Bool) -> Message? {
        let author = raw["author"] as? [String: Any]
        guard let role = author?["role"] as? String ?? raw["role"] as? String,
              MessageVisibility.isVisible(raw, role: role) else { return nil }
        let meta = raw["metadata"] as? [String: Any] ?? [:]
        let content = raw["content"] as? [String: Any] ?? [:]
        let type = content["content_type"] as? String ?? "text"
        guard ["text","multimodal_text","code","execution_output"].contains(type) else { return nil }
        var pieces = [String](); var attachments = [Attachment]()
        let mid = raw["id"] as? String ?? fallbackID
        if let text = raw["content"] as? String { pieces.append(text) }
        if let text = content["text"] as? String { pieces.append(text) }
        if let parts = content["parts"] as? [Any] {
            for (index, part) in parts.enumerated() {
                if let text = part as? String { pieces.append(text) }
                else if let obj = part as? [String: Any] {
                    if let text = obj["text"] as? String { pieces.append(text) }
                    else if let name = obj["name"] as? String ?? obj["filename"] as? String {
                        attachments.append(Attachment(id: mid + "-media-\(index)", filename: name, category: .media))
                    } else {
                        unknownPart = true
                        pieces.append("[Unsupported visible content]")
                    }
                }
            }
        }
        let files = meta["attachments"] as? [[String: Any]] ?? raw["attachments"] as? [[String: Any]] ?? []
        for (index, file) in files.enumerated() {
            guard let name = file["name"] as? String ?? file["filename"] as? String else { continue }
            let cat: Attachment.Category = role == "user" ? .uploaded : .generated
            attachments.append(Attachment(id: mid + "-file-\(index)", filename: name, category: cat))
        }
        var references = [String]()
        for item in meta["citations"] as? [[String: Any]] ?? [] {
            if let url = item["url"] as? String, let parsed = URL(string: url), ["http","https"].contains(parsed.scheme ?? ""), parsed.user == nil, parsed.password == nil {
                references.append(url)
            }
        }
        let text = pieces.joined(separator: "\n")
        guard !MessageVisibility.excludesEnvelope(raw, role: role, text: text),
              !text.isEmpty || !attachments.isEmpty else { return nil }
        return Message(id: mid, role: role, timestamp: number(raw["create_time"] ?? raw["timestamp"]),
                       content: text, references: references, attachments: attachments)
    }
}

public struct JSONDataSource: ConversationSource {
    private let data: Data
    public init(data: Data) { self.data = data }
    public func load() async throws -> SourceResult { try ConversationParser.parse(data) }
}
