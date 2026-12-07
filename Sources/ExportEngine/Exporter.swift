import Foundation
import ConversationCore
import ZIPFoundation

public struct ExportArtifact: Sendable {
    public let url: URL
    public let messageCount: Int
    public let missingAttachments: Int
    public let conversationCount: Int
}

public typealias AttachmentResolver = @Sendable (String, URL) throws -> Void

public enum Exporter {
    public static func make(conversations: [Conversation], options: ExportOptions,
                            resolver: AttachmentResolver? = nil,
                            progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> ExportArtifact {
        guard !conversations.isEmpty else { throw ExportFailure.noSelection }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export-" + UUID().uuidString, isDirectory: true)
        let payload = root.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        var completed = false
        defer {
            if !completed { try? FileManager.default.removeItem(at: root) }
            else { try? FileManager.default.removeItem(at: payload) }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let base = safeName(conversations.count == 1 ? conversations[0].title : "Conversations")
        let zipRequired = !options.categories.isEmpty || (conversations.count > 1 && !options.merge)
        var resolved = [String: Attachment](); var missing = 0
        let attachmentsDir = payload.appendingPathComponent("attachments", isDirectory: true)
        if !options.categories.isEmpty {
            try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        }
        let allAttachments = conversations.flatMap { $0.messages.flatMap(\.attachments) }
        for (index, var attachment) in allAttachments.enumerated() {
            try Task.checkCancellation()
            if resolved[attachment.id] != nil { continue }
            attachment.relativePath = nil; attachment.status = "not_requested"
            if options.categories.contains(attachment.category) {
                let name = "\(index + 1)-" + safeName(attachment.filename)
                let destination = attachmentsDir.appendingPathComponent(name)
                do {
                    guard let resolver else { throw ExportFailure.attachmentUnavailable }
                    try resolver(attachment.filename, destination)
                    attachment.relativePath = "attachments/" + name
                    attachment.status = "included"
                } catch is CancellationError { throw CancellationError() }
                catch {
                    try? FileManager.default.removeItem(at: destination)
                    attachment.status = "unavailable"; missing += 1
                }
            }
            resolved[attachment.id] = attachment
        }
        func document(_ values: [Conversation]) -> ExportDocument {
            let updated = values.map { value -> Conversation in
                var c = value
                c.messages = c.messages.map { m in
                    Message(id: m.id, role: m.role, timestamp: m.timestamp, content: m.content,
                            references: m.references, attachments: m.attachments.compactMap { resolved[$0.id] })
                }
                return c
            }
            let ids = Set(updated.flatMap { $0.messages.flatMap { $0.attachments.map(\.id) } })
            return ExportDocument(conversations: updated, attachments: resolved.values.filter { ids.contains($0.id) }.sorted { $0.id < $1.id })
        }
        let groups = options.merge || conversations.count == 1 ? [conversations] : conversations.map { [$0] }
        for (index, group) in groups.enumerated() {
            try Task.checkCancellation()
            let name = zipRequired ? "conversations-\(index + 1)-" + safeName(group[0].title) : base
            let file = payload.appendingPathComponent(name + ".json")
            let data = try encoder.encode(document(group))
            try data.write(to: file, options: .atomic)
            // Validate by decoding the bytes actually written.
            let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
            let verified = try decoder.decode(ExportDocument.self, from: Data(contentsOf: file))
            guard verified.conversations.map({ $0.messages.count }) == group.map({ $0.messages.count }) else { throw ExportFailure.storageFailure }
            progress(index + 1, groups.count)
        }
        try Task.checkCancellation()
        let output = root.appendingPathComponent(base + (zipRequired ? ".zip" : ".json"))
        if zipRequired {
            try FileManager.default.zipItem(at: payload, to: output, shouldKeepParent: false)
            let verified = try Archive(url: output, accessMode: .read)
            guard verified.contains(where: { $0.type == .file && $0.path.hasSuffix(".json") }) else { throw ExportFailure.storageFailure }
        } else {
            try FileManager.default.moveItem(at: payload.appendingPathComponent(base + ".json"), to: output)
        }
        completed = true
        return ExportArtifact(url: output, messageCount: conversations.reduce(0) { $0 + $1.messages.count },
                              missingAttachments: missing, conversationCount: conversations.count)
    }

    private static func safeName(_ name: String) -> String {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        let result = String(cleaned.prefix(100))
        return result.isEmpty || result == "." || result == ".." ? "Conversation" : result
    }
}
