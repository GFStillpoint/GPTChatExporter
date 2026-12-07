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
                .allowsHitTesting(!state.holdsBrowser)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 8) {
                        if state.hasTask {
                            Button {
                                showExport = true
                                DebugJournal.shared.record(.taskRestored)
                            } label: {
                                HStack(spacing: 10) {
                                    if state.busy { ProgressView().controlSize(.small) }
                                    else { Image(systemName: state.phase == .completed ? "checkmark.circle" : state.phase == .failed ? "exclamationmark.circle" : "doc.text") }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(L10n.text(state.phase.label)).font(.subheadline.weight(.medium))
                                        if state.pagesLoaded > 0 { Text(pageSummary).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.up").font(.caption)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain).padding(10).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                        HStack {
                            Button { showImport = true } label: { Label("Import", systemImage: "folder") }.disabled(state.busy)
                            Spacer()
                            Button {
                                search = ""; showExport = true
                                if experimentalWeb && browser.hasConversation { state.prepareCurrent(browser) }
                                else if state.hasTask { DebugJournal.shared.record(.taskRestored) }
                            } label: { Label("Export", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.borderedProminent)
                            .disabled(state.busy)
                        }
                    }.padding().background(.bar)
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
        .sheet(isPresented: $showExport, onDismiss: { if state.busy { DebugJournal.shared.record(.taskMinimized) } }) { exportSheet }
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

    private var pageSummary: String {
        if let total = state.knownTotalPages, total >= state.pagesLoaded {
            return String(format: L10n.text(state.totalIsExact ? "%lld / %lld pages" : "%lld / about %lld pages"), Int64(state.pagesLoaded), Int64(total))
        }
        return String(format: L10n.text("%lld pages · total unknown"), Int64(state.pagesLoaded))
    }

    private var exportSheet: some View {
        NavigationStack {
            Form {
                if state.hasTask {
                    Section {
                        HStack {
                            Text(L10n.text(state.cancelling ? "Cancelling…" : state.phase.label)).font(.headline)
                            Spacer()
                            if state.busy { ProgressView().controlSize(.small) }
                        }
                        if let preview = state.preview {
                            Text(preview.title).font(.subheadline).lineLimit(2)
                        }
                        if state.pagesLoaded > 0 {
                            LabeledContent(L10n.text("History pages"), value: pageSummary)
                            LabeledContent(L10n.text("Records loaded"), value: String(state.recordsLoaded))
                        }
                        if state.phase == .reading {
                            if let fraction = state.pageFraction, state.knownTotalPages != nil {
                                ProgressView(value: fraction)
                                if !state.totalIsExact { Text(L10n.text("Estimated progress")).font(.caption).foregroundStyle(.secondary) }
                            } else {
                                ProgressView()
                                Text(L10n.text("Total pages are not provided by the website.")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if state.phase == .writing && state.groupsTotal > 0 {
                            ProgressView(value: Double(state.groupsDone), total: Double(state.groupsTotal))
                            Text(String(format: L10n.text("%lld / %lld files"), Int64(state.groupsDone), Int64(state.groupsTotal))).font(.caption)
                        }
                        if state.busy, let started = state.startedAt {
                            HStack {
                                Text(L10n.text("Elapsed"))
                                Spacer()
                                Text(started, style: .timer).monospacedDigit()
                            }.font(.caption)
                            Button("Cancel task", role: .destructive) { state.cancel() }.disabled(state.cancelling)
                        }
                        if let failed = state.failedStage {
                            LabeledContent(L10n.text("Stopped at"), value: L10n.text(failed.label))
                        }
                        if let notice = state.notice { Text(notice).font(.footnote).foregroundStyle(state.phase == .failed ? Color.red : Color.secondary) }
                    }
                }
                if state.preview == nil && state.conversations.isEmpty && !state.busy {
                    Section {
                        Text(experimentalWeb ? L10n.text("Open a conversation on the website, or import an official archive.") : L10n.text("Import an official archive, or enable authorized web export in Settings.")).foregroundStyle(.secondary)
                        if experimentalWeb && browser.hasConversation { Button("Check again") { state.prepareCurrent(browser) } }
                    }
                }
                if !state.conversations.isEmpty {
                    Section("Conversations") {
                        if state.conversations.count > 1 {
                            TextField("Search titles", text: $search)
                            Button(state.selected.count == state.conversations.count ? L10n.text("Deselect all") : L10n.text("Select all")) {
                                state.selected = state.selected.count == state.conversations.count ? [] : Set(state.conversations.map(\.id))
                            }.disabled(state.busy)
                        }
                        ForEach(state.conversations.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { c in
                            Toggle(isOn: Binding(get: { state.selected.contains(c.id) }, set: { value in
                                if value { state.selected.insert(c.id) } else { state.selected.remove(c.id) }
                            })) {
                                VStack(alignment: .leading) { Text(c.title); Text("\(c.messages.count) messages").font(.caption).foregroundStyle(.secondary) }
                            }.disabled(state.busy)
                        }
                        LabeledContent(L10n.text("Selected messages"), value: String(state.selectedMessages))
                    }
                }
                if (state.preview != nil || !state.conversations.isEmpty) && state.phase != .completed {
                    Section("Include attachments") {
                        LabeledContent(L10n.text("File format"), value: state.options.categories.isEmpty && (state.selected.count <= 1 || state.options.merge) ? "JSON" : "ZIP")
                        ForEach(Attachment.Category.allCases, id: \.self) { category in
                            Toggle(categoryTitle(category), isOn: Binding(get: { state.options.categories.contains(category) }, set: { value in
                                if value { state.options.categories.insert(category) } else { state.options.categories.remove(category) }
                            }))
                        }
                        if state.isWeb {
                            Text(L10n.text("Web attachment bytes are not available in this version.")).font(.caption).foregroundStyle(.secondary)
                        }
                        if state.conversations.count > 1 { Toggle("Merge selected chats", isOn: $state.options.merge) }
                    }.disabled(state.busy)
                    if !state.busy {
                        Section {
                            if state.preview != nil && state.conversations.isEmpty {
                                Button("Start export") { state.readCurrent(browser, exportAfterReading: true) }.fontWeight(.semibold)
                                Button("Scan full history first") { state.readCurrent(browser, exportAfterReading: false) }
                                Text(L10n.text("Scan reads history once, then reuses it when exporting.")).font(.caption).foregroundStyle(.secondary)
                            } else {
                                Button("Start export") { state.run() }.fontWeight(.semibold).disabled(state.selected.isEmpty)
                            }
                        }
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
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(state.busy ? L10n.text("Minimize") : L10n.text("Done")) { showExport = false }
                }
            }
        }
        .presentationDetents([.large])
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
