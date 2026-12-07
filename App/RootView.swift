import SwiftUI
import UniformTypeIdentifiers
import ConversationCore
import UIKit

struct RootView: View {
    @StateObject private var browser = BrowserSession()
    @StateObject private var state = ExportState()
    @AppStorage("experimentalWeb") private var experimentalWeb = false
    @AppStorage("interfaceLanguage") private var interfaceLanguage = "zh-Hans"
    @State private var showImport = false
    @State private var showExport = false
    @State private var showSettings = false
    @State private var debugShare: ShareRequest?
    @State private var debugCleanupURL: URL?
    @State private var showDebugError = false
    private enum Replacement { case web, local }
    @State private var replacement: Replacement = .web
    @State private var confirmReplace = false
    @State private var newAfterDismiss = false
    @State private var showEnableWeb = false
    @State private var confirmClear = false
    @State private var importError = false

    var body: some View {
        NavigationStack {
            BrowserView(session: browser)
                .allowsHitTesting(!state.holdsBrowser)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 0) {
                        if state.hasTask && !showExport {
                            Button {
                                showExport = true
                                DebugJournal.shared.record(.taskRestored)
                            } label: {
                                HStack(spacing: 12) {
                                    if state.busy { ProgressView().controlSize(.small) }
                                    else { Image(systemName: state.phase == .completed ? "checkmark.circle" : state.phase == .failed ? "exclamationmark.circle" : "doc.text") }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(state.taskTitle).font(.subheadline.weight(.medium)).lineLimit(1)
                                        Text(taskSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.up").font(.caption).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                            }.buttonStyle(.plain)
                            if state.busy, let fraction = state.pageFraction, state.phase == .reading {
                                ProgressView(value: fraction).padding(.bottom, 6)
                            }
                            if !state.busy { Divider() }
                        }
                        if !state.busy {
                            HStack {
                                Button { requestNew(.local) } label: { Label(L10n.text("Import"), systemImage: "folder") }
                                Spacer()
                                Button { requestNew(.web) } label: {
                                    Label(L10n.text(state.hasTask ? "New export" : "Export"), systemImage: "square.and.arrow.down")
                                }.buttonStyle(.borderedProminent)
                                .disabled(!browser.hasConversation)
                            }.padding(.vertical, 8)
                        }
                    }.padding(.horizontal, 16).background(.bar)
                }
                .navigationTitle("GPTChatExporter")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button { browser.back() } label: { Image(systemName: "chevron.left") }.disabled(!browser.canGoBack || state.holdsBrowser).accessibilityLabel("Back")
                        Button { browser.forward() } label: { Image(systemName: "chevron.right") }.disabled(!browser.canGoForward || state.holdsBrowser).accessibilityLabel("Forward")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { browser.reload() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Reload").disabled(state.holdsBrowser)
                        Menu {
                            Button("Home", systemImage: "house") { browser.home() }.disabled(state.holdsBrowser)
                            Button("Settings", systemImage: "gear") { showSettings = true }.disabled(state.busy)
                            Button("Clear temporary data", systemImage: "trash") {
                                if state.needsReplacementConfirmation { confirmClear = true } else { state.clear() }
                            }.disabled(!state.canReplace)
                            #if DEBUG
                            Button("Export diagnostics", systemImage: "ladybug") {
                                prepareDebugShare()
                            }
                            #endif
                        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("More")
                    }
                }
        }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.json, .zip]) { result in
            switch result {
            case .success(let url): state.importFile(url); showExport = true
            case .failure(let error): if (error as NSError).code != NSUserCancelledError { importError = true }
            }
        }
        .sheet(isPresented: $showExport, onDismiss: {
            if state.busy { DebugJournal.shared.record(.taskMinimized) }
            if state.savedToFiles { state.clear() }
            if newAfterDismiss { newAfterDismiss = false; requestNew(.web) }
        }) { exportSheet }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form {
                    Section("Language") {
                        Picker("Interface language", selection: $interfaceLanguage) {
                            Text("简体中文").tag("zh-Hans")
                            Text("English").tag("en")
                        }
                    }
                    Section("Experimental web source") {
                        Toggle("Enable authorized current-chat export", isOn: $experimentalWeb)
                            .onChange(of: experimentalWeb) { _, value in browser.configureCapture(value) }
                        Text("After enabling, reopen or refresh the conversation. Export reads the current conversation and its preceding pages using the existing website session. Partial history is not exported as complete. Enable only with applicable authorization.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Privacy") {
                        Text("No analytics or developer server. Diagnostic exports never contain conversation text, titles, URLs or credentials.")
                    }
                }.navigationTitle("Settings")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
            }
        }
        .sheet(item: $debugShare, onDismiss: {
            if let url = debugCleanupURL { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            debugCleanupURL = nil
            DebugJournal.shared.record(.shareDismissed)
        }) { item in
            ActivitySheet(url: item.url)
                .onAppear { DebugJournal.shared.record(.sharePresented) }
        }
        .alert(L10n.text("Diagnostics export failed."), isPresented: $showDebugError) {
            Button(L10n.text("Done"), role: .cancel) {}
        }
        .confirmationDialog(L10n.text("Replace current task?"), isPresented: $confirmReplace, titleVisibility: .visible) {
            Button(L10n.text(replacement == .web ? "New export" : "Import"), role: .destructive) { openReplacement() }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: { Text(L10n.text("Save any existing result before replacing the task.")) }
        .alert(L10n.text("Enable web export?"), isPresented: $showEnableWeb) {
            Button(L10n.text("Settings")) { showSettings = true }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: { Text(L10n.text("Enable authorized web export in Settings, then reopen the conversation.")) }
        .alert(L10n.text("Discard unsaved result?"), isPresented: $confirmClear) {
            Button(L10n.text("Clear temporary data"), role: .destructive) { state.clear() }
            Button(L10n.text("Cancel"), role: .cancel) {}
        }
        .alert(L10n.text("Could not open the selected file."), isPresented: $importError) {
            Button(L10n.text("Done"), role: .cancel) {}
        }
        .environment(\.locale, Locale(identifier: interfaceLanguage))
    }

    private func requestNew(_ kind: Replacement) {
        guard state.canReplace else { return }
        if kind == .web && !experimentalWeb { showEnableWeb = true; return }
        replacement = kind
        if state.needsReplacementConfirmation { confirmReplace = true } else { openReplacement() }
    }

    private func openReplacement() {
        switch replacement {
        case .local: showImport = true
        case .web:
            guard experimentalWeb && browser.hasConversation else { return }
            state.startCurrent(browser); showExport = true
        }
    }

    private func prepareDebugShare() {
        guard debugShare == nil else { return }
        do {
            DebugJournal.shared.record(.shareRequested)
            let url = try DebugJournal.shared.export()
            guard FileManager.default.fileExists(atPath: url.path),
                  (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else {
                throw ExportFailure.storageFailure
            }
            debugCleanupURL = url
            debugShare = ShareRequest(url: url)
        } catch {
            DebugJournal.shared.record(.failed, failure: .storageFailure)
            showDebugError = true
        }
    }

    private var taskSummary: String {
        if state.savedToFiles { return L10n.text("Saved to Files") }
        if state.phase == .reading { return pageSummary }
        if state.phase == .completed, let result = state.artifact {
            return L10n.text("Ready to save") + " · " + ByteCountFormatter.string(fromByteCount: result.byteCount, countStyle: .file)
        }
        return L10n.text(state.phase.label)
    }

    private var pageSummary: String {
        if let total = state.knownTotalPages, total >= state.pagesLoaded {
            return String(format: L10n.text(state.totalIsExact ? "%lld / %lld pages" : "%lld / about %lld pages"), Int64(state.pagesLoaded), Int64(total))
        }
        return String(format: L10n.text("%lld pages · total unknown"), Int64(state.pagesLoaded))
    }

    private var exportSheet: some View {
        ExportTaskView(state: state, browser: browser, experimentalWeb: experimentalWeb,
                       onClose: { showExport = false; if state.savedToFiles { state.clear() } },
                       onNew: { newAfterDismiss = true; showExport = false })
    }
}

private struct ShareRequest: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
