import Foundation

@MainActor
final class DebugJournal {
    static let shared = DebugJournal()
    enum Kind: String, Codable {
        case pageFinished, navigationFailed, processTerminated, webRequested, webResponse
        case importStarted, importCompleted, exportStarted, exportCompleted, failed, cancelled
    }
    struct Event: Codable {
        let kind: Kind
        let secondsSinceLaunch: Int
        let status: Int?
        let count: Int?
    }
    struct Report: Codable {
        let schemaVersion: Int
        let appVersion: String
        let osMajor: Int
        let events: [Event]
    }
    private let start = Date()
    private var events: [Event] = []
    func record(_ kind: Kind, status: Int? = nil, count: Int? = nil) {
        #if DEBUG
        events.append(Event(kind: kind, secondsSinceLaunch: max(0, Int(Date().timeIntervalSince(start))),
                            status: status, count: count))
        if events.count > 500 { events.removeFirst(events.count - 500) }
        #endif
    }
    func export() throws -> URL {
        let report = Report(schemaVersion: 1,
                            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
                            osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion, events: events)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("debug-report.json")
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}
