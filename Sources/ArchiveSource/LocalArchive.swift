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
        }.sorted { $0.path.compare($1.path, options: .numeric) == .orderedAscending }
        guard !entries.isEmpty else { throw ExportFailure.archiveMissing }
        var all = [Conversation](); var rejected = 0
        var remaining = ConversationParser.maxInput
        for entry in entries {
            try Task.checkCancellation()
            guard entry.uncompressedSize <= UInt64(remaining) else { throw ExportFailure.inputTooLarge }
            var data = Data()
            let crc = try archive.extract(entry) { chunk in
                try Task.checkCancellation()
                guard data.count + chunk.count <= remaining else { throw ExportFailure.inputTooLarge }
                data.append(chunk)
            }
            guard UInt64(data.count) == entry.uncompressedSize, crc == entry.checksum else {
                throw ExportFailure.invalidArchive
            }
            remaining -= data.count
            let result = try ConversationParser.parse(data)
            all.append(contentsOf: result.conversations); rejected += result.rejectedCount
        }
        return SourceResult(conversations: all, rejectedCount: rejected)
    }
}

/// Index an archive once per export. ZIPFoundation reads through a shared
/// file handle, so concurrent consumers must serialize extraction.
public final class ArchiveAttachmentIndex: @unchecked Sendable {
    private let archive: Archive
    private let files: [String: [Entry]]
    private let names: [String: [Entry]]
    private let lock = NSLock()

    public init(source: URL) throws {
        guard source.pathExtension.lowercased() == "zip" else { throw ExportFailure.attachmentUnavailable }
        let input = try Archive(url: source, accessMode: .read)
        var paths = [String: [Entry]](), basenames = [String: [Entry]]()
        for item in input where item.type == .file {
            try Task.checkCancellation()
            paths[item.path, default: []].append(item)
            basenames[(item.path as NSString).lastPathComponent, default: []].append(item)
        }
        archive = input
        files = paths
        names = basenames
    }

    public func extract(_ attachment: Attachment, to destination: URL) throws {
        let matches: [Entry]?
        if let path = attachment.relativePath, path.hasPrefix("attachments/"),
           !path.split(separator: "/").contains(".."), !path.contains("\\") {
            matches = files[path]
        } else {
            matches = names[(attachment.filename as NSString).lastPathComponent]
        }
        guard let matches, matches.count == 1, let entry = matches.first else { throw ExportFailure.attachmentUnavailable }
        guard entry.uncompressedSize <= 500 * 1024 * 1024 else { throw ExportFailure.inputTooLarge }
        lock.lock()
        defer { lock.unlock() }
        try Task.checkCancellation()
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw ExportFailure.storageFailure }
        var success = false
        defer { if !success { try? FileManager.default.removeItem(at: destination) } }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        var size: UInt64 = 0
        let crc = try archive.extract(entry) { chunk in
            try Task.checkCancellation()
            size += UInt64(chunk.count)
            guard size <= entry.uncompressedSize else { throw ExportFailure.invalidArchive }
            try handle.write(contentsOf: chunk)
        }
        guard size == entry.uncompressedSize, crc == entry.checksum else { throw ExportFailure.invalidArchive }
        try handle.close()
        success = true
    }
}

public enum ArchiveAttachmentResolver {
    public static func extract(attachment: Attachment, from source: URL, to destination: URL) throws {
        try ArchiveAttachmentIndex(source: source).extract(attachment, to: destination)
    }
}
