import XCTest
import Foundation
import ConversationCore
import ArchiveSource
@testable import ExportEngine

final class StreamingTests: XCTestCase {
    func testIntervalIncludesNetworkTime() {
        XCTAssertEqual(HistoryPacing.wait(after: .milliseconds(130)), .milliseconds(120))
        XCTAssertEqual(HistoryPacing.wait(after: .milliseconds(330)), .zero)
    }

    func testAllHiddenChunkAndMixedMedia() async throws {
        let pages = WebPages(id: "chat")
        try await pages.append(text: #"{"id":"chat","title":"Example","messages":[{"id":"c","role":"assistant","content":{"parts":["done",{"kind":"new"}]}}]}"#,
                               page: 1, count: 1, tree: false, last: false)
        try await pages.append(text: #"{"id":"chat","messages":[{"id":"b","role":"tool","content":"skip"}]}"#,
                               page: 2, count: 2, tree: false, last: false)
        try await pages.append(text: #"{"id":"chat","messages":[{"id":"a","role":"user","content":"question"}]}"#,
                               page: 3, count: 3, tree: false, last: true)
        let result = try await pages.finish()
        let c = try XCTUnwrap(result.conversations.first)
        XCTAssertEqual(c.messages.map(\.id), ["a","c"])
        XCTAssertEqual(c.title, "Example")
        XCTAssertEqual(c.unsupportedVisibleNodes, 1)
        XCTAssertEqual(c.omittedNodes, 1)
    }

    func testIncompleteIsNeverWritten() async throws {
        let pages = WebPages(id: "chat")
        try await pages.append(text: #"{"id":"chat","messages":[{"id":"a","role":"user","content":"one"}]}"#,
                               page: 1, count: 1, tree: false, last: false)
        do { _ = try await pages.finish(); XCTFail() }
        catch { XCTAssertEqual(error as? ExportFailure, .partialConversation) }
    }

    func testRejectForeignOrMismatchedBatch() async throws {
        for (id, count, code) in [("other", 1, ExportFailure.noConversation),("chat", 2, .partialConversation)] {
            let pages = WebPages(id: "chat")
            do {
                try await pages.append(text: #"{"id":"\#(id)","messages":[{"id":"a","role":"user","content":"one"}]}"#,
                                       page: 1, count: count, tree: false, last: true)
                XCTFail()
            } catch { XCTAssertEqual(error as? ExportFailure, code) }
        }
    }

    func testFifteenPageExportEqualsReferenceTranscript() async throws {
        let pages = WebPages(id: "chat")
        var original = [[String: String]]()
        for i in 0..<660 {
            original.append(["id": String(i), "content": "示例 \(i)", "role": i % 4 == 1 ? "tool" : "user"])
        }
        for i in 1...15 {
            let start = 660 - i * 44
            let obj: [String: Any] = ["id":"chat", "title":"Example", "messages": Array(original[start..<(start + 44)])]
            let data = try JSONSerialization.data(withJSONObject: obj)
            try await pages.append(text: String(decoding: data, as: UTF8.self), page: i, count: i * 44, tree: false, last: i == 15)
        }
        let complete = try ConversationParser.parseRecord(["id":"chat", "title":"Example", "messages":original])
        let result = try await pages.finish()
        XCTAssertEqual(result.conversations, [complete])
    }

    func testNumericBatchOrdering() async throws {
        let chats = (1...12).map { n in
            Conversation(id:String(n), title:"Same", messages:[Message(id:"m", role:"user", content:String(n))])
        }
        let output = try Exporter.make(conversations: chats, options: ExportOptions())
        defer { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        let restored = try await LocalArchiveSource(url: output.url).load()
        XCTAssertEqual(restored.conversations, chats)
    }

    func testCorruptArchiveFailsIntegrityCheck() async throws {
        let c = Conversation(id:"a",title:"Test",messages:[Message(id:"1",role:"user",content:"input")])
        let out = try Exporter.make(conversations:[c],options:ExportOptions(categories:[.uploaded]))
        defer { try? FileManager.default.removeItem(at: out.url.deletingLastPathComponent()) }
        var data = try Data(contentsOf: out.url)
        // Change the stored checksum while leaving the actual content untouched.
        for (signature, shift) in [([UInt8](arrayLiteral:80,75,1,2),16),([UInt8](arrayLiteral:80,75,3,4),14)] {
            var cursor = 0
            while let range = data.range(of: Data(signature), in:cursor..<data.count) {
                data[range.lowerBound + shift] ^= 1
                cursor = range.upperBound
            }
        }
        try data.write(to: out.url)
        do { _ = try await LocalArchiveSource(url: out.url).load(); XCTFail() }
        catch { XCTAssertEqual(error as? ExportFailure, .invalidArchive) }
    }

    func testOnlyOwnedScratchDirectoriesAreCleaned() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let names = ["export-"+UUID().uuidString,"import-"+UUID().uuidString,"diagnostic-"+UUID().uuidString]
        for name in names + ["import-backup", "export-", "other-"+UUID().uuidString] {
            try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories:true)
        }
        try fm.createSymbolicLink(at: root.appendingPathComponent("import-"+UUID().uuidString), withDestinationURL:root)
        XCTAssertEqual(Set(ExportTemporaryFiles.candidates(in:root).map(\.lastPathComponent)), Set(names))
    }
}
