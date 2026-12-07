import XCTest
import Foundation
import ConversationCore
import ArchiveSource
import ExportEngine

final class ExporterTests: XCTestCase {
    func testActiveBranchAndHiddenNodes() throws {
        let data = Data("""
        {"id":"demo","title":"Synthetic","current_node":"c","mapping":{
          "root":{"parent":null,"message":null},
          "a":{"parent":"root","message":{"id":"a","author":{"role":"user"},"content":{"parts":["Question"]}}},
          "b":{"parent":"a","message":{"id":"b","author":{"role":"assistant"},"content":{"parts":["Old"]}}},
          "hidden":{"parent":"a","message":{"author":{"role":"assistant"},"channel":"analysis","content":{"parts":["Hidden"]}}},
          "c":{"parent":"hidden","message":{"id":"c","author":{"role":"assistant"},"content":{"parts":["Current"]}}}
        }}
        """.utf8)
        let result = try ConversationParser.parse(data)
        XCTAssertEqual(result.conversations[0].messages.map(\.content), ["Question","Current"])
        XCTAssertEqual(result.conversations[0].omittedNodes, 1)
    }

    func testCycleFails() throws {
        let data = Data(#"{"current_node":"a","mapping":{"a":{"parent":"a"}}}"#.utf8)
        XCTAssertThrowsError(try ConversationParser.parse(data))
    }

    func testExportRoundTrip() throws {
        let message = Message(id: "m", role: "user", content: "中文\n```swift\nlet x = 1\n```")
        let conversation = Conversation(id: "c", title: "Example", messages: [message])
        let output = try Exporter.make(conversations: [conversation], options: ExportOptions())
        defer { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        XCTAssertEqual(output.url.pathExtension, "json")
        let result = try ConversationParser.parse(Data(contentsOf: output.url))
        XCTAssertEqual(result.conversations[0].messages[0].content, message.content)
    }

    func testMissingAttachmentReported() throws {
        let a = Attachment(id: "file", filename: "missing.pdf", category: .uploaded)
        let c = Conversation(id: "c", title: "Example", messages: [Message(id: "m", role: "user", content: "File", attachments: [a])])
        let output = try Exporter.make(conversations: [c], options: ExportOptions(categories: [.uploaded]))
        defer { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        XCTAssertEqual(output.missingAttachments, 1)
        XCTAssertEqual(output.url.pathExtension, "zip")
    }

    func testLongConversation() throws {
        let messages = (0..<10000).map { Message(id: String($0), role: $0 % 2 == 0 ? "user" : "assistant", content: "Synthetic message \($0)") }
        let output = try Exporter.make(conversations: [Conversation(id: "long", title: "Long", messages: messages)], options: ExportOptions())
        defer { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        XCTAssertEqual(output.messageCount, 10000)
        let result = try ConversationParser.parse(Data(contentsOf: output.url))
        XCTAssertEqual(result.conversations[0].messages.count, 10000)
    }

    func testBatchZIPRoundTrip() async throws {
        let a = Conversation(id: "a", title: "Same title", messages: [Message(id: "m", role: "user", content: "One")])
        let b = Conversation(id: "b", title: "Same title", messages: [Message(id: "m", role: "assistant", content: "Two")])
        let output = try Exporter.make(conversations: [a, b], options: ExportOptions())
        defer { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        XCTAssertEqual(output.url.pathExtension, "zip")
        let result = try await LocalArchiveSource(url: output.url).load()
        XCTAssertEqual(result.conversations.map(\.id), ["a", "b"])
        XCTAssertEqual(result.conversations.map { $0.messages[0].content }, ["One", "Two"])
    }

    func testMergedJSONRoundTrip() throws {
        let conversations = ["a", "b"].map { Conversation(id: $0, title: "Example", messages: [Message(id: "m", role: "user", content: $0)]) }
        let output = try Exporter.make(conversations: conversations, options: ExportOptions(merge: true))
        defer { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        XCTAssertEqual(output.url.pathExtension, "json")
        XCTAssertEqual(try ConversationParser.parse(Data(contentsOf: output.url)).conversations.map(\.id), ["a", "b"])
    }

    func testAttachmentArchiveRoundTrip() async throws {
        let a = Attachment(id: "same", filename: "sample.txt", category: .uploaded)
        let b = Attachment(id: "same", filename: "other.txt", category: .uploaded)
        let first = Conversation(id: "a", title: "First", messages: [Message(id: "m", role: "user", content: "A", attachments: [a])])
        let second = Conversation(id: "b", title: "Second", messages: [Message(id: "m", role: "user", content: "B", attachments: [b])])
        let output = try Exporter.make(conversations: [first, second], options: ExportOptions(categories: [.uploaded], merge: true), resolver: { asset, destination in
            try Data(asset.filename.utf8).write(to: destination)
        })
        defer { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        XCTAssertEqual(output.missingAttachments, 0)
        let restored = try await LocalArchiveSource(url: output.url).load()
        let attachments = restored.conversations.flatMap { $0.messages.flatMap(\.attachments) }
        XCTAssertEqual(attachments.map(\.filename), ["sample.txt", "other.txt"])
        for (index, attachment) in attachments.enumerated() {
            let destination = output.url.deletingLastPathComponent().appendingPathComponent("verified-\(index)")
            try ArchiveAttachmentResolver.extract(attachment: attachment, from: output.url, to: destination)
            XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), attachment.filename)
        }
    }

    func testRejectIncompletePaginatedConversation() throws {
        let data = Data(#"{"id":"example","messages":[{"role":"user","content":"Recent only"}],"page_info":{"has_previous_page":true,"has_next_page":false}}"#.utf8)
        XCTAssertThrowsError(try ConversationParser.parse(data)) { error in
            XCTAssertEqual(error as? ExportFailure, .partialConversation)
        }
    }
    func testAcceptCompleteFlatConversation() throws {
        let data = Data(#"{"id":"example","messages":[{"role":"user","content":"Full"}],"page_info":{"has_previous_page":false,"has_next_page":false}}"#.utf8)
        XCTAssertEqual(try ConversationParser.parse(data).conversations.first?.messages.first?.content, "Full")
    }

    func testOverlappingPageBundle() throws {
        let data = Data(#"{"exporter_page_bundle":1,"conversation_id":"demo","pages":[{"id":"demo","messages":[{"id":"b","role":"assistant","content":"B"},{"id":"c","role":"user","content":"C"}],"page_info":{"has_previous_page":true,"has_next_page":false}},{"id":"demo","messages":[{"id":"a","role":"user","content":"A"},{"id":"b","role":"assistant","content":"B"}],"page_info":{"has_previous_page":false,"has_next_page":true}}]}"#.utf8)
        XCTAssertEqual(try ConversationParser.parse(data).conversations[0].messages.map(\.content), ["A","B","C"])
    }
    func testDisjointPageBundleRejected() throws {
        let data = Data(#"{"exporter_page_bundle":1,"conversation_id":"demo","pages":[{"id":"demo","messages":[{"id":"a","role":"user","content":"A"}],"page_info":{"has_previous_page":false,"has_next_page":true}},{"id":"demo","messages":[{"id":"c","role":"user","content":"C"}],"page_info":{"has_previous_page":true,"has_next_page":false}}]}"#.utf8)
        XCTAssertThrowsError(try ConversationParser.parse(data)) { XCTAssertEqual($0 as? ExportFailure, .partialConversation) }
    }
    func testConflictingOverlapRejected() throws {
        let data = Data(#"{"exporter_page_bundle":1,"conversation_id":"demo","pages":[{"messages":[{"id":"a","role":"user","content":"A"},{"id":"b","role":"assistant","content":"Old"}],"page_info":{"has_previous_page":false,"has_next_page":true}},{"messages":[{"id":"b","role":"assistant","content":"New"},{"id":"c","role":"user","content":"C"}],"page_info":{"has_previous_page":true,"has_next_page":false}}]}"#.utf8)
        XCTAssertThrowsError(try ConversationParser.parse(data)) { XCTAssertEqual($0 as? ExportFailure, .partialConversation) }
    }

    func testVisibleContentExcludesToolTrafficButPreservesUserJSON() throws {
        let envelope = #"{"path":"/Example/link_fixture/action","args":{"data":"synthetic"}}"#
        let records: [[String: Any]] = [
            ["id":"u", "role":"user", "content":envelope],
            ["id":"a", "role":"assistant", "recipient":"example.tool", "content":"internal request"],
            ["id":"b", "role":"assistant", "content":envelope],
            ["id":"c", "role":"tool", "content":"large internal result"],
            ["id":"d", "role":"assistant", "channel":"final", "content":envelope],
            ["id":"e", "role":"assistant", "content":"{\"status\":\"ok\"}"],
            ["id":"f", "role":"assistant", "content":"same"],
            ["id":"g", "role":"assistant", "content":"same"]
        ]
        let input = try JSONSerialization.data(withJSONObject: ["id":"demo","messages":records])
        let c = try ConversationParser.parse(input).conversations[0]
        XCTAssertEqual(c.messages.map(\.id), ["u","d","e","f","g"])
        XCTAssertEqual(c.omittedNodes,3)
        let output = try Exporter.make(conversations:[c],options:ExportOptions())
        defer { try? FileManager.default.removeItem(at:output.url.deletingLastPathComponent()) }
        let roundTrip = try ConversationParser.parse(Data(contentsOf:output.url)).conversations[0]
        XCTAssertEqual(roundTrip.messages.map(\.id), c.messages.map(\.id))
        XCTAssertGreaterThan(output.byteCount,0)
    }
    func testLegacyStandardJSONCleanup() throws {
        let data = Data(#"{"schema_version":"1.0","attachments":[],"conversations":[{"id":"demo","title":"Demo","omitted_nodes":1,"warnings":[],"messages":[{"id":"u","role":"user","content":"Question","references":[],"attachments":[]},{"id":"t","role":"tool","content":"Result","references":[],"attachments":[]},{"id":"a","role":"assistant","content":"Answer","references":[],"attachments":[]}]}]}"#.utf8)
        let c = try ConversationParser.parse(data).conversations[0]
        XCTAssertEqual(c.messages.map(\.id),["u","a"])
        XCTAssertEqual(c.omittedNodes,2)
    }

    func testExplicitVisibleCommentaryAndUnsupportedCount() throws {
        let data = Data(#"{"id":"demo","messages":[{"id":"u","role":"user","content":"Question"},{"id":"p","role":"assistant","channel":"commentary","recipient":"all","metadata":{"is_visually_hidden_from_conversation":false},"content":"Visible update"},{"id":"hidden","role":"assistant","channel":"analysis","recipient":"all","metadata":{"is_visually_hidden_from_conversation":false},"content":"Private reasoning"},{"id":"unknown","role":"assistant","channel":"final","content":{"content_type":"future_type"}},{"id":"a","role":"assistant","channel":"final","content":"Answer"}]}"#.utf8)
        let c = try ConversationParser.parse(data).conversations[0]
        XCTAssertEqual(c.messages.map(\.id), ["u","p","a"])
        XCTAssertEqual(c.unsupportedVisibleNodes, 1)
        XCTAssertEqual(c.omittedNodes, 2)
    }
    func testRenamePreservesBytesAndExtension() throws {
        let c = Conversation(id:"demo",title:"Example",messages:[Message(id:"m",role:"user",content:"Test")])
        let output = try Exporter.make(conversations:[c],options:ExportOptions())
        defer { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        let original = try Data(contentsOf:output.url)
        let renamed = try Exporter.renamed(output,name:"新名称.json")
        XCTAssertEqual(renamed.url.lastPathComponent,"新名称.json")
        XCTAssertEqual(try Data(contentsOf:renamed.url),original)
    }
}
