import SwiftUI
import ConversationCore

/// A task's presentation does not own or restart its asynchronous work.
struct ExportTaskView: View {
    @ObservedObject var state: ExportState
    @ObservedObject var browser: BrowserSession
    let experimentalWeb: Bool
    let onClose: () -> Void
    let onNew: () -> Void
    @State private var search = ""
    @State private var showPreview = false
    @State private var showRename = false
    @State private var fileName = ""
    @State private var saveRequest: SaveRequest?
    @State private var saveError = false
    @State private var confirmCancel = false

    private func t(_ key: String) -> String { L10n.text(key) }
    private var pageSummary: String {
        if let total = state.knownTotalPages, total >= state.pagesLoaded {
            return String(format: t(state.totalIsExact ? "%lld / %lld pages" : "%lld / about %lld pages"),
                          Int64(state.pagesLoaded), Int64(total))
        }
        return String(format: t("%lld pages · total unknown"), Int64(state.pagesLoaded))
    }
    private var canStart: Bool {
        !state.busy && ((state.isWeb && state.conversations.isEmpty && browser.hasConversation) || !state.selected.isEmpty)
    }
    private var isFinished: Bool { state.phase == .completed && state.artifact != nil }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if state.busy { progressSection }
                    if state.phase == .failed || state.phase == .cancelled { failureSection }
                    if state.phase == .ready, let notice = state.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                    if !state.busy && !isFinished { configuration }
                    if isFinished { resultSection }
                }.padding(20)
            }
            .safeAreaInset(edge: .bottom) { actions.padding(.horizontal, 20).padding(.vertical, 12).background(.bar) }
            .navigationTitle(t("Export"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { onClose() } label: {
                        Text(t(state.busy ? "Minimize" : "Done"))
                    }.accessibilityLabel(t(state.busy ? "Minimize" : "Done"))
                }
            }
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .sheet(item: $saveRequest, onDismiss: { state.saveInProgress = false }) { request in
            FileSavePicker(url: request.url) { saved in
                if saved { state.markSaved() }
                saveRequest = nil
            }
        }
        .sheet(isPresented: $showPreview) {
            TranscriptPreview(conversations: state.selectedConversations)
        }
        .alert(t("Rename file"), isPresented: $showRename) {
            TextField(t("File name"), text: $fileName)
            Button(t("Cancel"), role: .cancel) {}
            Button(t("Done")) {
                do { try state.renameArtifact(fileName) } catch { saveError = true }
            }
        }
        .sensoryFeedback(.success, trigger: state.savedToFiles) { _, new in new }
        .sensoryFeedback(.success, trigger: isFinished) { _, new in new }
        .alert(t("Could not save the file."), isPresented: $saveError) {
            Button(t("Done"), role: .cancel) {}
        }
        .confirmationDialog(t("Stop this task?"), isPresented: $confirmCancel, titleVisibility: .visible) {
            Button(t("Cancel task"), role: .destructive) { state.cancel() }
            Button(t("Continue task"), role: .cancel) {}
        } message: { Text(t("Unread history will not be exported.")) }
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(state.taskTitle)
                .font(.title3.weight(.semibold)).lineLimit(2)
            Label(t(state.savedToFiles ? "Saved to Files" : state.cancelling ? "Cancelling…" : state.phase.label),
                  systemImage: isFinished ? "checkmark.circle.fill" : state.phase == .failed ? "exclamationmark.circle" : "doc.text")
                .font(.subheadline).foregroundStyle(isFinished ? Color.green : state.phase == .failed ? Color.red : Color.secondary)
            if state.preview != nil {
                HStack(alignment: .top, spacing: 16) {
                    metric(t("History pages"), pageSummary)
                    if state.conversations.isEmpty {
                        metric(t("Source records"), String(state.recordsLoaded))
                    } else {
                        metric(t("Visible messages"), String(state.selectedMessages))
                    }
                }
            } else if !state.conversations.isEmpty {
                HStack(spacing: 16) {
                    metric(t("Conversations"), String(state.selected.count))
                    metric(t("Visible messages"), String(state.selectedMessages))
                }
            }

        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if state.phase == .reading, let fraction = state.pageFraction {
                ProgressView(value: fraction)
                if !state.totalIsExact { Text(t("Estimated progress")).font(.caption).foregroundStyle(.secondary) }
            } else if state.phase == .writing && state.groupsTotal > 0 {
                ProgressView(value: Double(state.groupsDone), total: Double(state.groupsTotal))
            } else { ProgressView() }
            if state.phase == .reading && state.knownTotalPages == nil {
                Text(t("Total pages are not provided by the website.")).font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Text(t("Elapsed")).foregroundStyle(.secondary)
                Spacer()
                if let started = state.startedAt { Text(started, style: .timer).monospacedDigit() }
            }.font(.caption)
            if state.holdsBrowser { Text(t("Keep this conversation open while reading history.")).font(.footnote).foregroundStyle(.secondary) }
        }
    }
    private var failureSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let failed = state.failedStage { LabeledContent(t("Stopped at"), value: t(failed.label)) }
            if let notice = state.notice { Text(notice).font(.footnote) }
        }.foregroundStyle(state.phase == .failed ? Color.red : Color.secondary)
    }
    private var configuration: some View {
        VStack(alignment: .leading, spacing: 16) {
            if state.preview == nil && state.conversations.isEmpty {
                Text(t(experimentalWeb ? "Open a conversation on the website, or import an official archive." : "Import an official archive, or enable authorized web export in Settings.")).font(.footnote).foregroundStyle(.secondary)
                if !state.isWeb && experimentalWeb && browser.hasConversation { Button(t("Check again")) { state.startCurrent(browser) } }
            }
            if state.conversations.count > 1 {
                TextField(t("Search titles"), text: $search).textFieldStyle(.roundedBorder)
                Button(t(state.selected.count == state.conversations.count ? "Deselect all" : "Select all")) {
                    state.selected = state.selected.count == state.conversations.count ? [] : Set(state.conversations.map(\.id))
                }
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(state.conversations.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { chat in
                        Toggle(isOn: Binding(get: { state.selected.contains(chat.id) }, set: { value in
                            if value { state.selected.insert(chat.id) } else { state.selected.remove(chat.id) }
                        })) { Text(chat.title).lineLimit(2) }
                    }
                }
            }
            if canStart {
                Divider()
                LabeledContent(t("File format"), value: state.isWeb || (state.options.categories.isEmpty && (state.selected.count <= 1 || state.options.merge)) ? "JSON" : "ZIP")
                Text(t("Visible transcript only; internal tool requests and results are excluded.")).font(.footnote).foregroundStyle(.secondary)
                if state.isWeb {
                    Text(t("Web attachment bytes are not available in this version.")).font(.footnote).foregroundStyle(.secondary)
                } else {
                    DisclosureGroup(t("Include attachments")) {
                        ForEach(Attachment.Category.allCases, id: \.self) { category in
                            Toggle(t(category == .uploaded ? "Uploaded files" : category == .generated ? "Generated files" : "Images and media"),
                                isOn: Binding(get: { state.options.categories.contains(category) }, set: { value in
                                    if value { state.options.categories.insert(category) } else { state.options.categories.remove(category) }
                                }))
                        }
                        }
                    if state.conversations.count > 1 { Toggle(t("Merge selected chats"), isOn: $state.options.merge) }
                }

            }
        }
    }
    @ViewBuilder private var resultSection: some View {
        if let result = state.artifact {
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                LabeledContent(t("File size"), value: ByteCountFormatter.string(fromByteCount: result.byteCount, countStyle: .file))
                LabeledContent(t("Visible messages"), value: String(result.messageCount))
                LabeledContent(t("Excluded source records"), value: String(state.omittedRecords))
                let unsupported = state.selectedConversations.compactMap(\.unsupportedVisibleNodes).reduce(0, +)
                if unsupported > 0 { LabeledContent(t("Unsupported visible records"), value: String(unsupported)).foregroundStyle(.orange) }
                if state.rejected > 0 { LabeledContent(t("Rejected conversations"), value: String(state.rejected)) }
                if result.missingAttachments > 0 { LabeledContent(t("Unavailable attachments"), value: String(result.missingAttachments)) }
                LabeledContent(t("Export duration"), value: String(format: "%.1f s", state.elapsed))
                Button {
                    fileName = result.url.deletingPathExtension().lastPathComponent
                    showRename = true
                } label: {
                    HStack {
                        Text(result.url.lastPathComponent).font(.footnote).lineLimit(2)
                        Spacer()
                        Image(systemName: "pencil")
                    }
                }.disabled(state.saveInProgress)
                Button(t("Preview transcript")) { showPreview = true }
            }
        }
    }
    @ViewBuilder private var actions: some View {
        if state.busy {
            HStack {
                Button(t("Cancel task"), role: .destructive) { confirmCancel = true }.buttonStyle(.bordered).disabled(state.cancelling)
                Spacer()
                Button(t("Minimize")) { onClose() }.buttonStyle(.borderedProminent)
            }
        } else if let result = state.artifact, isFinished {
            VStack(spacing: 8) {
                Button {
                    guard FileManager.default.fileExists(atPath: result.url.path) else { saveError = true; return }
                    state.saveInProgress = true
                    saveRequest = SaveRequest(url: result.url)
                } label: {
                    Label(t(state.savedToFiles ? "Save another copy" : "Save to Files"), systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                HStack {
                    ShareLink(item: result.url) { Label(t("Share"), systemImage: "square.and.arrow.up") }
                    Spacer()
                    if experimentalWeb && browser.hasConversation { Button(t("New export"), action: onNew) }
                }.font(.subheadline)
            }
        } else if canStart {
            Button {
                if state.isWeb && state.conversations.isEmpty { state.startCurrent(browser, retry: true) }
                else { state.run() }
            } label: {
                Text(t(state.phase == .failed || state.phase == .cancelled ? "Retry" : "Start export")).frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            Button(t("Done"), action: onClose).frame(maxWidth: .infinity)
        }
    }
}
