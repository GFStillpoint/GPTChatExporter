import SwiftUI
import UniformTypeIdentifiers
import ConversationCore
import UIKit

struct RootView: View {
    @StateObject private var browser = BrowserSession()
    @StateObject private var state = ExportState()
    @AppStorage("experimentalWeb") private var experimentalWeb = false
    @State private var showImport = false
    @State private var showExport = false
    @State private var showSettings = false
    @State private var debugURL: URL?
    @State private var showDebug = false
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
                                if let url = try? DebugJournal.shared.export() { debugURL = url; showDebug = true }
                                else { state.notice = "Diagnostics export failed." }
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
                    Section("Experimental web source") {
                        Toggle("Enable authorized current-chat export", isOn: $experimentalWeb)
                        Text("Private web endpoints are unsupported and may fail. Enable only with applicable authorization. The official archive import works independently.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Privacy") {
                        Text("No analytics or developer server. Diagnostic exports never contain conversation text, titles, URLs or credentials.")
                    }
                }.navigationTitle("Settings")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
            }
        }
        .sheet(isPresented: $showDebug, onDismiss: {
            if let debugURL { try? FileManager.default.removeItem(at: debugURL.deletingLastPathComponent()) }
            debugURL = nil
        }) { if let debugURL { ActivitySheet(url: debugURL) } }
    }

    private var exportSheet: some View {
        NavigationStack {
            Form {
                if state.busy {
                    Section {
                        ProgressView(value: state.progress)
                        Button("Cancel task", role: .cancel) { state.cancel() }
                    }
                }
                if let notice = state.notice { Section { Text(notice).font(.footnote) } }
                if state.conversations.isEmpty && !state.busy {
                    Section { Text(experimentalWeb ? "Open a conversation on the website, or import an official archive." : "Import an official archive, or enable authorized web export in Settings.").foregroundStyle(.secondary) }
                }
                if !state.conversations.isEmpty {
                    Section("Conversations") {
                        TextField("Search titles", text: $search)
                        Button(state.selected.count == state.conversations.count ? "Deselect all" : "Select all") {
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
        case .uploaded: return "Uploaded files"
        case .generated: return "Generated files"
        case .media: return "Images and media"
        }
    }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
