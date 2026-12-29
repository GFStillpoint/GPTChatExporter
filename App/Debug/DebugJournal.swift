import Foundation
import ConversationCore

@MainActor
final class DebugJournal {
    static let shared = DebugJournal()
    enum Kind: String, Codable {
        case pageFinished, navigationFailed, processTerminated, webRequested, webResponse
        case importStarted, importCompleted, exportStarted, exportCompleted, failed, cancelled
        case shareRequested, sharePresented, shareDismissed, fileSaved
        case pageDecoded, archiveIndexed, packagingCompleted, preflight, readCompleted, parsingStarted, filterCompleted, writingStarted, packagingStarted, taskMinimized, taskRestored
    }
    struct Event: Codable {
        let kind: Kind
        let secondsSinceLaunch: Int
        let millisecondsSinceLaunch: Int
        let elapsedMS: Int?
        let status: Int?
        let count: Int?
        let failure: ExportFailureCode?
    }
    enum ExportFailureCode: String, Codable {
        case invalidArchive, staleConversation, invalidJSON, unsupportedFormat, missingCurrentNode, brokenTree, noMessages, inputTooLarge, noSelection, noConversation, notAuthorized, invalidResponse, storageFailure, archiveMissing, ambiguousArchive, attachmentUnavailable, partialConversation, captureUnavailable, rateLimited, requestTimeout, serverUnavailable, other
    }
    struct Report: Codable {
        let schemaVersion: Int
        let appVersion: String
        let buildNumber: String
        let osMajor: Int
        let events: [Event]
    }
    private let start = Date()
    private var events: [Event] = []
    func record(_ kind: Kind, status: Int? = nil, count: Int? = nil, failure: ExportFailure? = nil, elapsedMS: Int? = nil) {
        #if DEBUG
        events.append(Event(kind: kind, secondsSinceLaunch: max(0, Int(Date().timeIntervalSince(start))),
                            millisecondsSinceLaunch: max(0, Int(Date().timeIntervalSince(start) * 1000)), elapsedMS: elapsedMS,
                            status: status, count: count, failure: kind == .failed ? failure.flatMap { ExportFailureCode(rawValue: $0.rawValue) } ?? .other : nil))
        if events.count > 500 { events.removeFirst(events.count - 500) }
        #endif
    }
    func export() throws -> URL {
        let report = Report(schemaVersion: 4,
                            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
                            buildNumber: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown",
                            osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion, events: events)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("debug-report.json")
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}
