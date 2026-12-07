import SwiftUI
import ConversationCore
import ArchiveSource
import ExportEngine

@MainActor
final class ExportState: ObservableObject {
    @Published var conversations: [Conversation] = []
    @Published var selected = Set<String>()
    @Published var options = ExportOptions()
    @Published var artifact: ExportArtifact?
    @Published var busy = false
    @Published var notice: String?
    @Published var rejected = 0
    @Published var progress = 0.0
    private var sourceURL: URL?
    private var task: Task<Void, Never>?
    private var localCopy: URL?
    private weak var activeBrowser: BrowserSession?

    func cancel() { task?.cancel(); activeBrowser?.cancelCapture() }
    func set(_ result: SourceResult, source: URL?) {
        conversations = result.conversations
        selected = Set(conversations.map(\.id))
        sourceURL = source
        rejected = result.rejectedCount
        if rejected > 0 { notice = String(format: L10n.text("%lld conversation records could not be parsed."), Int64(rejected)) }
    }
    func importFile(_ url: URL) {
        guard !busy else { return }
        clear(); busy = true; notice = nil; progress = 0
        DebugJournal.shared.record(.importStarted)
        task = Task {
            defer { busy = false }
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
                if let localCopy { try? FileManager.default.removeItem(at: localCopy.deletingLastPathComponent()) }
                localCopy = copy
                set(result, source: copy); DebugJournal.shared.record(.importCompleted, count: result.conversations.count)
            } catch is CancellationError { notice = L10n.text("Cancelled"); DebugJournal.shared.record(.cancelled) }
            catch { notice = L10n.text("Import failed: ") + Self.message(error); DebugJournal.shared.record(.failed, failure: error as? ExportFailure) }
        }
    }
    func importCurrent(_ session: BrowserSession) {
        guard !busy else { return }
        clear(); busy = true; notice = nil; progress = 0
        activeBrowser = session
        task = Task {
            defer { busy = false; activeBrowser = nil }
            do {
                let data = try await session.loadCurrent { [weak self] pages, count in
                    self?.notice = String(format: L10n.text("Loaded %lld pages, %lld records"), Int64(pages), Int64(count))
                }
                let worker = Task.detached { try ConversationParser.parse(data) }
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                if let localCopy { try? FileManager.default.removeItem(at: localCopy.deletingLastPathComponent()) }
                localCopy = nil
                notice = nil
                set(result, source: nil)
            } catch is CancellationError { notice = L10n.text("Cancelled"); DebugJournal.shared.record(.cancelled) }
            catch { notice = L10n.text("Web export unavailable: ") + Self.message(error); DebugJournal.shared.record(.failed, failure: error as? ExportFailure) }
        }
    }
    func run() {
        guard !busy else { return }
        let values = conversations.filter { selected.contains($0.id) }
        let opts = options; let source = sourceURL
        guard !values.isEmpty else { return }
        if let artifact { try? FileManager.default.removeItem(at: artifact.url.deletingLastPathComponent()) }
        busy = true; notice = nil; progress = 0; artifact = nil
        DebugJournal.shared.record(.exportStarted, count: values.count)
        task = Task {
            defer { busy = false }
            do {
                let resolver: AttachmentResolver?
                if let source {
                    resolver = { attachment, destination in try ArchiveAttachmentResolver.extract(attachment: attachment, from: source, to: destination) }
                } else { resolver = nil }
                let reportProgress: @Sendable (Int, Int) -> Void = { [weak self] done, total in
                    Task { @MainActor in self?.progress = Double(done) / Double(max(total, 1)) }
                }
                let worker = Task.detached(priority: .userInitiated) {
                    try Exporter.make(conversations: values, options: opts, resolver: resolver, progress: reportProgress)
                }
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: result.url.deletingLastPathComponent())
                    throw CancellationError()
                }
                artifact = result; progress = 1
                DebugJournal.shared.record(.exportCompleted, count: result.messageCount)
            } catch is CancellationError { notice = L10n.text("Cancelled"); DebugJournal.shared.record(.cancelled) }
            catch { notice = L10n.text("Export failed: ") + Self.message(error); DebugJournal.shared.record(.failed, failure: error as? ExportFailure) }
        }
    }
    func clear() {
        guard !busy else { return }
        if let localCopy { try? FileManager.default.removeItem(at: localCopy.deletingLastPathComponent()) }
        if let artifact { try? FileManager.default.removeItem(at: artifact.url.deletingLastPathComponent()) }
        localCopy = nil; sourceURL = nil; artifact = nil; conversations = []; selected = []; rejected = 0; notice = nil
    }
    private static func message(_ error: Error) -> String {
        if let failure = error as? ExportFailure { return L10n.text(failure.rawValue) }
        return L10n.text("Operation could not be completed.")
    }
}
