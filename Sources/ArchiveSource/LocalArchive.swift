import Foundation
import ZIPFoundation
import ConversationCore

public struct LocalArchiveSource: ConversationSource {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() async throws -> SourceResult {
        if url.pathExtension.lowercased() != "zip" {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= ConversationParser.maxInput else { throw ExportFailure.inputTooLarge }
            return try ConversationParser.parse(Data(contentsOf: url, options: .mappedIfSafe))
        }
        let archive = try Archive(url: url, accessMode: .read)
        let entries = archive.filter {
            let name = ($0.path as NSString).lastPathComponent.lowercased()
            return $0.type == .file && !$0.path.split(separator: "/").contains("attachments") && name.hasPrefix("conversations") && name.hasSuffix(".json")
        }.sorted { $0.path < $1.path }
        guard !entries.isEmpty else { throw ExportFailure.archiveMissing }
        var all = [Conversation](); var rejected = 0
        for entry in entries {
            try Task.checkCancellation()
            guard entry.uncompressedSize <= UInt64(ConversationParser.maxInput) else { throw ExportFailure.inputTooLarge }
            var data = Data()
            _ = try archive.extract(entry) { chunk in
                try Task.checkCancellation()
                guard data.count + chunk.count <= ConversationParser.maxInput else { throw ExportFailure.inputTooLarge }
                data.append(chunk)
            }
            let result = try ConversationParser.parse(data)
            all.append(contentsOf: result.conversations); rejected += result.rejectedCount
        }
        return SourceResult(conversations: all, rejectedCount: rejected)
    }
}

public enum ArchiveAttachmentResolver {
    public static func extract(attachment: Attachment, from source: URL, to destination: URL) throws {
        guard source.pathExtension.lowercased() == "zip" else { throw ExportFailure.attachmentUnavailable }
        let archive = try Archive(url: source, accessMode: .read)
        let safeName = (attachment.filename as NSString).lastPathComponent
        let matches: [Entry]
        if let path = attachment.relativePath, path.hasPrefix("attachments/"),
           !path.split(separator: "/").contains(".."), !path.contains("\\") {
            matches = archive.filter { $0.type == .file && $0.path == path }
        } else {
            matches = archive.filter { $0.type == .file && ($0.path as NSString).lastPathComponent == safeName }
        }
        guard matches.count == 1, let entry = matches.first else { throw ExportFailure.attachmentUnavailable }
        // Extract to a generated path, never to the archive's supplied path.
        guard entry.uncompressedSize <= 500 * 1024 * 1024 else { throw ExportFailure.inputTooLarge }
        _ = try archive.extract(entry, to: destination)
    }
}
