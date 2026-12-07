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
}
