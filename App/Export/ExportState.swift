import SwiftUI
import ConversationCore
import ArchiveSource
import ExportEngine

@MainActor
final class ExportState: ObservableObject {
    enum Phase: String {
        case idle, checking, ready, reading, importing, parsing, writing, packaging, completed, failed, cancelled
        var busy: Bool { [.checking, .reading, .importing, .parsing, .writing, .packaging].contains(self) }
        var label: String {
            switch self {
            case .idle: return "Export"
            case .checking: return "Checking conversation"
            case .ready: return "Ready to export"
            case .reading: return "Reading history"
            case .importing: return "Importing archive"
            case .parsing: return "Validating messages"
            case .writing: return "Writing files"
            case .packaging: return "Finalizing and checking files"
            case .completed: return "Export complete"
            case .failed: return "Task failed"
            case .cancelled: return "Cancelled"
            }
        }
    }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var failedStage: Phase?
    @Published private(set) var preview: BrowserSession.Preview?
    @Published private(set) var conversations: [Conversation] = []
    @Published var selected = Set<String>()
    @Published var options = ExportOptions()
    @Published private(set) var artifact: ExportArtifact?
    @Published private(set) var savedToFiles = false
    @Published var saveInProgress = false
    @Published var notice: String?
    @Published private(set) var rejected = 0
    @Published private(set) var pagesLoaded = 0
    @Published private(set) var recordsLoaded = 0
    @Published private(set) var actualPages: Int?
    @Published private(set) var groupsDone = 0
    @Published private(set) var groupsTotal = 0
    @Published private(set) var startedAt: Date?
    @Published private(set) var finishedAt: Date?
    @Published private(set) var webTask = false
    @Published private(set) var holdsBrowser = false
    @Published private(set) var cancelling = false
    private var sourceURL: URL?
    private var task: Task<Void, Never>?
    private var localCopy: URL?
    private weak var activeBrowser: BrowserSession?
    var busy: Bool { phase.busy }
    var hasTask: Bool { phase != .idle }
    var needsReplacementConfirmation: Bool { artifact != nil && !savedToFiles }
    var canReplace: Bool { !busy && !saveInProgress }
    var taskTitle: String { preview?.title ?? (conversations.count == 1 ? conversations[0].title : L10n.text("Export")) }
    var isWeb: Bool { webTask }
    var elapsed: TimeInterval { guard let startedAt else { return 0 }; return max(0, (finishedAt ?? Date()).timeIntervalSince(startedAt)) }
    var selectedConversations: [Conversation] { conversations.filter { selected.contains($0.id) } }
    var omittedRecords: Int { conversations.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.omittedNodes } }
    var selectedMessages: Int { conversations.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.messages.count } }
    var knownTotalPages: Int? { actualPages ?? preview?.totalPages }
    var totalIsExact: Bool { actualPages != nil || preview?.exact == true }
    var pageFraction: Double? {
        guard let total = knownTotalPages, total > 0, pagesLoaded <= total else { return nil }
        return min(Double(pagesLoaded) / Double(total), actualPages == nil ? 0.99 : 1)
    }

    func cancel() {
        guard busy, !cancelling else { return }
        cancelling = true; task?.cancel(); activeBrowser?.cancelCapture()
    }
    private func begin(_ phase: Phase, browser: BrowserSession? = nil) {
        self.phase = phase; notice = nil; failedStage = nil; startedAt = Date(); finishedAt = nil; cancelling = false
        holdsBrowser = browser != nil; activeBrowser = browser
    }
    private func finish() {
        finishedAt = Date(); holdsBrowser = false; activeBrowser = nil; cancelling = false; task = nil
    }
    private func fail(_ error: Error, prefix: String) {
        failedStage = phase
        if error is CancellationError || Task.isCancelled {
            notice = L10n.text("Cancelled"); phase = .cancelled
            DebugJournal.shared.record(.cancelled)
        } else {
            notice = L10n.text(prefix) + Self.message(error); phase = .failed
            DebugJournal.shared.record(.failed, failure: error as? ExportFailure)
        }
    }

    // A single task owns preflight, retrieval, parsing and export. The web
    // preview is internal metadata, not a separate user action.
    func startCurrent(_ session: BrowserSession, retry: Bool = false) {
        guard canReplace else { return }
        let retained = retry ? preview : nil
        if !retry { clear(); session.cancelCapture() }
        webTask = true
        options.categories = []
        let opts = options
        begin(.checking, browser: session)
        task = Task {
            defer { finish() }
            do {
                let value: BrowserSession.Preview
                if let retained { value = retained }
                else { value = try await session.previewCurrent() }
                try Task.checkCancellation()
                preview = value
                if !retry || pagesLoaded == 0 {
                    recordsLoaded = value.initialRecords; pagesLoaded = 1
                    actualPages = value.exact ? value.totalPages : nil
                }
                DebugJournal.shared.record(.preflight, count: value.totalPages)
                phase = .reading
                let networkStart = Date()
                let data = try await session.loadCurrent(expectedID: value.id, resume: retry) { [weak self] pages, count in
                    self?.pagesLoaded = pages; self?.recordsLoaded = count
                }
                DebugJournal.shared.record(.readCompleted, count: pagesLoaded, elapsedMS: Self.ms(since: networkStart))
                try Task.checkCancellation()
                actualPages = pagesLoaded; holdsBrowser = false; activeBrowser = nil
                phase = .parsing
                let parseStart = Date()
                DebugJournal.shared.record(.parsingStarted, count: recordsLoaded)
                let worker = Task.detached(priority: .userInitiated) { try ConversationParser.parse(data) }
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                set(result, source: nil)
                DebugJournal.shared.record(.filterCompleted, count: omittedRecords, elapsedMS: Self.ms(since: parseStart))
                try await writeFiles(options: opts)
            } catch {
                fail(error, prefix: (phase == .writing || phase == .packaging) ? "Export failed: " : "Web export unavailable: ")
            }
        }
    }
    private static func ms(since start: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(start) * 1000))
    }
    private func set(_ result: SourceResult, source: URL?) {
        conversations = result.conversations
        selected = Set(conversations.map(\.id))
        sourceURL = source; rejected = result.rejectedCount
        notice = rejected > 0 ? String(format: L10n.text("%lld conversation records could not be parsed."), Int64(rejected)) : nil
    }
    func importFile(_ url: URL) {
        guard !busy else { return }
        clear(); begin(.importing)
        DebugJournal.shared.record(.importStarted)
        task = Task {
            defer { finish() }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("import-" + UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let copy = directory.appendingPathComponent("source." + url.pathExtension)
                    do {
                        try FileManager.default.copyItem(at: url, to: copy)
                        try Task.checkCancellation()
                        let result = try await LocalArchiveSource(url: copy).load()
                        return (copy, result)
                    } catch { try? FileManager.default.removeItem(at: directory); throw error }
                }
                let (copy, result) = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
                    throw CancellationError()
                }
                localCopy = copy; set(result, source: copy); phase = .ready
                DebugJournal.shared.record(.importCompleted, count: result.conversations.count)
            } catch { fail(error, prefix: "Import failed: ") }
        }
    }
    func run() {
        guard !busy, !selected.isEmpty, !conversations.isEmpty else { return }
        let opts = options
        begin(.writing)
        task = Task {
            defer { finish() }
            do { try await writeFiles(options: opts) }
            catch { fail(error, prefix: "Export failed: ") }
        }
    }
    private func writeFiles(options opts: ExportOptions) async throws {
        let values = conversations.filter { selected.contains($0.id) }
        guard !values.isEmpty else { throw ExportFailure.noSelection }
        if let artifact { try? FileManager.default.removeItem(at: artifact.url.deletingLastPathComponent()) }
        artifact = nil; savedToFiles = false; phase = .writing; groupsDone = 0; groupsTotal = opts.merge ? 1 : values.count
        DebugJournal.shared.record(.exportStarted, count: values.count)
        DebugJournal.shared.record(.writingStarted)
        let resolver: AttachmentResolver?
        if let source = sourceURL {
            resolver = { attachment, destination in try ArchiveAttachmentResolver.extract(attachment: attachment, from: source, to: destination) }
        } else { resolver = nil }
        let report: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.phase == .writing || self.phase == .packaging else { return }
                self.groupsDone = done; self.groupsTotal = total
                if done == total && self.phase != .packaging {
                    self.phase = .packaging
                    DebugJournal.shared.record(.packagingStarted)
                }
            }
        }
        let writeStart = Date()
        let worker = Task.detached(priority: .userInitiated) {
            try Exporter.make(conversations: values, options: opts, resolver: resolver, progress: report)
        }
        let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: result.url.deletingLastPathComponent())
            throw CancellationError()
        }
        artifact = result; phase = .completed
        DebugJournal.shared.record(.exportCompleted, count: result.messageCount, elapsedMS: Self.ms(since: writeStart))
    }
    func renameArtifact(_ name: String) throws {
        guard canReplace, let value = artifact else { throw ExportFailure.storageFailure }
        artifact = try Exporter.renamed(value, name: name)
        savedToFiles = false
    }
    func markSaved() {
        guard artifact != nil else { return }
        savedToFiles = true
        DebugJournal.shared.record(.fileSaved)
    }
    func clear() {
        guard canReplace else { return }
        if let localCopy { try? FileManager.default.removeItem(at: localCopy.deletingLastPathComponent()) }
        if let artifact { try? FileManager.default.removeItem(at: artifact.url.deletingLastPathComponent()) }
        localCopy = nil; sourceURL = nil; artifact = nil; savedToFiles = false; conversations = []; selected = []; rejected = 0
        preview = nil; pagesLoaded = 0; recordsLoaded = 0; actualPages = nil; groupsDone = 0; groupsTotal = 0
        startedAt = nil; finishedAt = nil; webTask = false; notice = nil; failedStage = nil; phase = .idle
    }
    private static func message(_ error: Error) -> String {
        if let failure = error as? ExportFailure { return L10n.text(failure.rawValue) }
        return L10n.text("Operation could not be completed.")
    }
}
