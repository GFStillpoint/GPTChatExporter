import Foundation
import ConversationCore
import ZIPFoundation

public struct ExportArtifact: Sendable {
    public let url: URL
    public let messageCount: Int
    public let missingAttachments: Int
    public let conversationCount: Int
    public let byteCount: Int64
}

public typealias AttachmentResolver = @Sendable (Attachment, URL) throws -> Void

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
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let base = safeName(conversations.count == 1 ? conversations[0].title : "Conversations")
        let zipRequired = !options.categories.isEmpty || (conversations.count > 1 && !options.merge)
        struct AttachmentKey: Hashable { let conversation: String; let attachment: String }
        var resolved = [AttachmentKey: Attachment](); var missing = 0
        let attachmentsDir = payload.appendingPathComponent("attachments", isDirectory: true)
        if !options.categories.isEmpty {
            try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        }
        let allAttachments = conversations.flatMap { c in c.messages.flatMap(\.attachments).map { (c.id, $0) } }
        for (index, item) in allAttachments.enumerated() {
            let (conversationID, original) = item
            var attachment = original
            let key = AttachmentKey(conversation: conversationID, attachment: attachment.id)
            try Task.checkCancellation()
            if resolved[key] != nil { continue }
            attachment.relativePath = nil; attachment.status = "not_requested"
            if options.categories.contains(attachment.category) {
                let name = "\(index + 1)-" + safeName(attachment.filename)
                let destination = attachmentsDir.appendingPathComponent(name)
                do {
                    guard let resolver else { throw ExportFailure.attachmentUnavailable }
                    try resolver(original, destination)
                    attachment.relativePath = "attachments/" + name
                    attachment.status = "included"
                } catch is CancellationError { throw CancellationError() }
                catch ExportFailure.invalidArchive { throw ExportFailure.invalidArchive }
                catch ExportFailure.storageFailure { throw ExportFailure.storageFailure }
                catch {
                    try? FileManager.default.removeItem(at: destination)
                    attachment.status = "unavailable"; missing += 1
                }
            }
            resolved[key] = attachment
        }
        func document(_ values: [Conversation]) -> ExportDocument {
            let updated = values.map { value -> Conversation in
                var c = value
                c.messages = c.messages.map { m in
                    Message(id: m.id, role: m.role, timestamp: m.timestamp, content: m.content,
                            references: m.references, attachments: m.attachments.compactMap { resolved[AttachmentKey(conversation: value.id, attachment: $0.id)] })
                }
                return c
            }
            let keys = Set(updated.flatMap { c in c.messages.flatMap { $0.attachments.map { AttachmentKey(conversation: c.id, attachment: $0.id) } } })
            let assets = keys.sorted { ($0.conversation, $0.attachment) < ($1.conversation, $1.attachment) }.compactMap { resolved[$0] }
            return ExportDocument(conversations: updated, attachments: assets)
        }
        let groups = options.merge || conversations.count == 1 ? [conversations] : conversations.map { [$0] }
        for (index, group) in groups.enumerated() {
            try Task.checkCancellation()
            let name = zipRequired ? "conversations-\(index + 1)-" + safeName(group[0].title) : base
            let file = payload.appendingPathComponent(name + ".json")
            let expected = document(group)
            let data = try encoder.encode(expected)
            try data.write(to: file, options: .atomic)
            // Validate by decoding the bytes actually written.
            let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
            let verified = try decoder.decode(ExportDocument.self, from: Data(contentsOf: file))
            guard verified == expected else { throw ExportFailure.storageFailure }
            progress(index + 1, groups.count)
        }
        try Task.checkCancellation()
        let output = root.appendingPathComponent(base + (zipRequired ? ".zip" : ".json"))
        if zipRequired {
            try FileManager.default.zipItem(at: payload, to: output, shouldKeepParent: false)
            let verified = try Archive(url: output, accessMode: .read)
            let expectedFiles = try FileManager.default.subpathsOfDirectory(atPath: payload.path).filter {
                var directory: ObjCBool = false
                return FileManager.default.fileExists(atPath: payload.appendingPathComponent($0).path, isDirectory: &directory) && !directory.boolValue
            }
            let actual = verified.filter { $0.type == .file }
            guard Set(actual.map(\.path)) == Set(expectedFiles), actual.count == expectedFiles.count else { throw ExportFailure.storageFailure }
            for entry in actual {
                try Task.checkCancellation()
                // extract returns the computed CRC. Compare it explicitly to the entry.
                let original = payload.appendingPathComponent(entry.path)
                let size = try original.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1
                guard size >= 0, UInt64(size) == entry.uncompressedSize else { throw ExportFailure.storageFailure }
                var count = 0
                let crc = try verified.extract(entry) { chunk in
                    try Task.checkCancellation()
                    count += chunk.count
                }
                guard count == size, crc == entry.checksum else { throw ExportFailure.storageFailure }
            }
        } else {
            try FileManager.default.moveItem(at: payload.appendingPathComponent(base + ".json"), to: output)
        }
        let byteCount = Int64(try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        completed = true
        return ExportArtifact(url: output, messageCount: conversations.reduce(0) { $0 + $1.messages.count },
                              missingAttachments: missing, conversationCount: conversations.count, byteCount: byteCount)
    }

    public static func renamed(_ artifact: ExportArtifact, name: String) throws -> ExportArtifact {
        let ext = artifact.url.pathExtension
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ExportFailure.storageFailure }
        let stem = trimmed.lowercased().hasSuffix("." + ext.lowercased()) ? String(trimmed.dropLast(ext.count+1)) : trimmed
        let target = artifact.url.deletingLastPathComponent().appendingPathComponent(safeName(stem) + "." + ext)
        if target == artifact.url { return artifact }
        guard !FileManager.default.fileExists(atPath: target.path) else { throw ExportFailure.storageFailure }
        try FileManager.default.moveItem(at: artifact.url, to: target)
        return ExportArtifact(url: target, messageCount: artifact.messageCount, missingAttachments: artifact.missingAttachments,
                              conversationCount: artifact.conversationCount, byteCount: artifact.byteCount)
    }

    private static func safeName(_ name: String) -> String {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        for character in cleaned {
            let next = String(character)
            guard result.utf8.count + next.utf8.count <= 160 else { break }
            result += next
        }
        return result.isEmpty || result == "." || result == ".." ? "Conversation" : result
    }
}
