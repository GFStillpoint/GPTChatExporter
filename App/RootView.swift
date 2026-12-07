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
    @State private var search = ""

    var body: some View {
        NavigationStack {
            BrowserView(session: browser)
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Button { showImport = true } label: { Label("Import", systemImage: "folder") }.disabled(state.busy)
                        Spacer()
                        Button {
                            search = ""; showExport = true
                            if experimentalWeb && browser.hasConversation { state.importCurrent(browser) }
                        } label: { Label("Export", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderedProminent)
                        .disabled(state.busy)
                    }.padding().background(.bar)
                }
                .navigationTitle("GPTChatExporter")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button { browser.back() } label: { Image(systemName: "chevron.left") }.disabled(!browser.canGoBack).accessibilityLabel("Back")
                        Button { browser.forward() } label: { Image(systemName: "chevron.right") }.disabled(!browser.canGoForward).accessibilityLabel("Forward")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { browser.reload() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Reload")
                        Menu {
                            Button("Home", systemImage: "house") { browser.home() }
                            Button("Settings", systemImage: "gear") { showSettings = true }
                            Button("Clear temporary data", systemImage: "trash") { state.clear() }.disabled(state.busy)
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
            if case let .success(url) = result { search = ""; showExport = true; state.importFile(url) }
        }
        .sheet(isPresented: $showExport) { exportSheet }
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
        .environment(\.locale, Locale(identifier: interfaceLanguage))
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

    private var exportSheet: some View {
        NavigationStack {
            Form {
                if state.busy {
                    Section {
                        if state.progress == 0 { ProgressView(L10n.text("Preparing export…")) }
                        else { ProgressView(value: state.progress) }
                        Button("Cancel task", role: .cancel) { state.cancel() }
                    }
                }
                if let notice = state.notice { Section { Text(notice).font(.footnote) } }
                if state.conversations.isEmpty && !state.busy {
                    Section { Text(experimentalWeb ? L10n.text("Open a conversation on the website, or import an official archive.") : L10n.text("Import an official archive, or enable authorized web export in Settings.")).foregroundStyle(.secondary) }
                }
                if !state.conversations.isEmpty {
                    Section("Conversations") {
                        TextField("Search titles", text: $search)
                        Button(state.selected.count == state.conversations.count ? L10n.text("Deselect all") : L10n.text("Select all")) {
                            state.selected = state.selected.count == state.conversations.count ? [] : Set(state.conversations.map(\.id))
                        }.disabled(state.busy)
                        ForEach(state.conversations.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { c in
                            Toggle(isOn: Binding(get: { state.selected.contains(c.id) }, set: { value in
                                if value { state.selected.insert(c.id) } else { state.selected.remove(c.id) }
                            })) {
                                VStack(alignment: .leading) { Text(c.title); Text("\(c.messages.count) messages").font(.caption).foregroundStyle(.secondary) }
                            }.disabled(state.busy)
                        }
                    }
                    Section("Include attachments") {
                        ForEach(Attachment.Category.allCases, id: \.self) { category in
                            Toggle(categoryTitle(category), isOn: Binding(get: { state.options.categories.contains(category) }, set: { value in
                                if value { state.options.categories.insert(category) } else { state.options.categories.remove(category) }
                            }))
                        }
                        Toggle("Merge selected chats", isOn: $state.options.merge)
                    }.disabled(state.busy)
                    Section {
                        Button("Export selected (\(state.selected.count))") { state.run() }
                            .disabled(state.busy || state.selected.isEmpty)
                    }
                }
                if let result = state.artifact {
                    Section("Export result") {
                        LabeledContent("Conversations", value: String(result.conversationCount))
                        LabeledContent("Messages", value: String(result.messageCount))
                        LabeledContent("Skipped nodes", value: String(state.conversations.filter { state.selected.contains($0.id) }.reduce(0) { $0 + $1.omittedNodes }))
                        if state.rejected > 0 { LabeledContent("Rejected conversations", value: String(state.rejected)) }
                        LabeledContent("Unavailable attachments", value: String(result.missingAttachments))
                        ShareLink(item: result.url) { Label("Save or share file", systemImage: "square.and.arrow.up") }
                    }
                }
            }
            .navigationTitle("Export")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showExport = false } } }
            .interactiveDismissDisabled(state.busy)
        }
    }

    private func categoryTitle(_ category: Attachment.Category) -> String {
        switch category {
        case .uploaded: return L10n.text("Uploaded files")
        case .generated: return L10n.text("Generated files")
        case .media: return L10n.text("Images and media")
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
