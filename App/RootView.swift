import SwiftUI
import UniformTypeIdentifiers
import ConversationCore
import UIKit

struct RootView: View {
    @StateObject private var browser = BrowserSession()
    @State private var state = ExportState()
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
    @State private var pendingSave: SaveRequest?
    @State private var saveRequest: SaveRequest?
    @State private var importAfterDismiss = false
    @State private var showEnableWeb = false
    @State private var confirmClear = false
    @State private var importError = false

    var body: some View {
        NavigationStack {
            BrowserView(session: browser)
                .allowsHitTesting(!state.holdsBrowser)
                .safeAreaInset(edge: .bottom) {
                    ExportDock(state: state, hasConversation: browser.hasConversation,
                        start: { requestNew(.web) }, open: { showExport = true; DebugJournal.shared.record(.taskRestored) },
                        importBackup: { requestNew(.local) })
                }
                .navigationTitle(browser.host)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button { browser.back() } label: { Image(systemName: "chevron.left") }.disabled(!browser.canGoBack || state.holdsBrowser).accessibilityLabel("Back")
                        Button { browser.forward() } label: { Image(systemName: "chevron.right") }.disabled(!browser.canGoForward || state.holdsBrowser).accessibilityLabel("Forward")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { browser.reload() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Reload").disabled(state.holdsBrowser)
                        Menu {
                            Button("Import backup", systemImage: "folder") { requestNew(.local) }.disabled(!state.canReplace)
                            Button("Home", systemImage: "house") { browser.home() }.disabled(state.holdsBrowser)
                            Button("Settings", systemImage: "gear") { showSettings = true }.disabled(state.busy)
                            Button("Clear temporary data", systemImage: "trash") {
                                if state.needsReplacementConfirmation { confirmClear = true } else { clearTask() }
                            }.disabled(!state.canReplace)
                            #if DEBUG
                            Button("Export diagnostics", systemImage: "ladybug") {
                                prepareDebugShare()
                            }
                            #endif
                        } label: { Image(systemName: "ellipsis") }.accessibilityLabel("More")
                    }
                }
        }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.json, .zip]) { result in
            switch result {
            case .success(let url): browser.cancelCapture(); state.importFile(url)
            case .failure(let error): if (error as NSError).code != NSUserCancelledError { importError = true }
            }
        }
        .onChange(of: state.phase) { _, phase in
            if phase == .ready || phase == .completed || phase == .failed {
                showExport = true
            } else if phase.busy || phase == .cancelled {
                showExport = false
            }
        }
        .sensoryFeedback(.success, trigger: state.savedToFiles) { _, now in now }
        .sheet(isPresented: $showExport, onDismiss: {
            if let pendingSave {
                saveRequest = pendingSave
                self.pendingSave = nil
            } else if importAfterDismiss {
                importAfterDismiss = false
                requestNew(.local)
            } else if state.savedToFiles { clearTask() }
        }) {
            ExportTaskView(state: state, onClose: { showExport = false }, onRetry: retry) { url in
                state.saveInProgress = true
                pendingSave = SaveRequest(url: url)
                showExport = false
            }
        }
        .sheet(item: $saveRequest, onDismiss: {
            state.saveInProgress = false
            if state.artifact != nil { showExport = true }
        }) { request in
            FileSavePicker(url: request.url) { saved in
                if saved { state.markSaved() }
                saveRequest = nil
            }
        }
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
            Button(L10n.text("Clear temporary data"), role: .destructive) { clearTask() }
            Button(L10n.text("Cancel"), role: .cancel) {}
        }
        .alert(L10n.text("Could not open the selected file."), isPresented: $importError) {
            Button(L10n.text("Done"), role: .cancel) {}
        }
        .environment(\.locale, Locale(identifier: interfaceLanguage))
        .tint(ExportStyle.ink)
        #if DEBUG && targetEnvironment(simulator)
        .task { await SimulatorSmoke.startIfRequested(browser: browser, state: state) }
        #endif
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
            state.startCurrent(browser)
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

    private func clearTask() {
        browser.cancelCapture()
        state.clear()
    }

    private func retry() {
        showExport = false
        if !state.conversations.isEmpty {
            state.run()
        } else if !state.isWeb {
            importAfterDismiss = true
        } else if state.issue == .staleConversation || state.issue == .captureUnavailable {
            clearTask()
            browser.reload()
        } else {
            state.startCurrent(browser, retry: true)
        }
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
