import SwiftUI
import ConversationCore
import ExportEngine

struct ExportTaskView: View {
    @Bindable var state: ExportState
    let onClose: () -> Void
    let onRetry: () -> Void
    let onSave: (URL) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showRename = false
    @State private var fileName = ""
    @State private var fileError = false
    @State private var details = false
    @State private var detent: PresentationDetent = .medium

    private var compactResult: Bool {
        guard state.phase == .completed, let result = state.artifact else { return false }
        return !typeSize.isAccessibilitySize && state.webAttachmentCount == 0 && result.missingAttachments == 0 && state.rejected == 0 &&
            !state.selectedConversations.contains { ($0.unsupportedVisibleNodes ?? 0) > 0 }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let result = state.artifact, state.phase == .completed {
                    resultView(result)
                } else if state.phase == .ready {
                    LocalSelection(state: state)
                } else if state.phase == .failed {
                    failure
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(state.phase == .ready ? L10n.text("Choose chats") : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if state.phase == .completed {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            detent = .large
                            details = true
                        } label: { Image(systemName: "info.circle") }
                            .accessibilityLabel(L10n.text("Export details"))
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    // The close action leaves any unsaved file available in the dock.
                    if state.phase != .completed {
                        Button(L10n.text("Close"), action: onClose)
                    }
                }
                if state.phase == .completed {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: onClose) { Image(systemName: "xmark") }
                            .accessibilityLabel(L10n.text("Close"))
                    }
                }
            }
            .navigationDestination(isPresented: $details) {
                if let result = state.artifact { ExportDetails(state: state, result: result) }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear { detent = (compactResult || (state.phase == .failed && !typeSize.isAccessibilitySize)) ? .medium : .large }
        .presentationDragIndicator(.visible)
        .alert(L10n.text("Rename file"), isPresented: $showRename) {
            TextField(L10n.text("File name"), text: $fileName)
            Button(L10n.text("Cancel"), role: .cancel) {}
            Button(L10n.text("Done")) {
                do { try state.renameArtifact(fileName) } catch { fileError = true }
            }.disabled(fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert(L10n.text("Could not save the file."), isPresented: $fileError) {
            Button(L10n.text("Done"), role: .cancel) {}
        }
    }

    private func resultView(_ artifact: ExportArtifact) -> some View {
        let url = artifact.url
        let size = ByteCountFormatter.string(fromByteCount: artifact.byteCount, countStyle: .file)
        let unsupported = state.selectedConversations.compactMap(\.unsupportedVisibleNodes).reduce(0,+)
        return GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    Spacer(minLength: 0)
                    FileEmblem(format: url.pathExtension.uppercased())
                    Button {
                        fileName = url.deletingPathExtension().lastPathComponent
                        showRename = true
                    } label: {
                        HStack(spacing: 7) {
                            Text(url.lastPathComponent)
                                .font(.title3.weight(.semibold)).lineLimit(3).truncationMode(.middle)
                            Image(systemName: "pencil").font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint(L10n.text("Rename file"))
                    .disabled(state.saveInProgress)
                    Text(String(format: L10n.text("%lld messages"), Int64(artifact.messageCount)) + "  ·  " + size)
                        .font(.subheadline).foregroundStyle(.secondary)
                    if state.savedToFiles {
                        Label(L10n.text("Saved to Files"), systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium)).foregroundStyle(ExportStyle.ink)
                    }
                    if unsupported > 0 { warning("Unsupported visible records", count: unsupported) }
                    if artifact.missingAttachments > 0 { warning("Unavailable attachments", count: artifact.missingAttachments) }
                    if state.rejected > 0 { warning("Rejected conversations", count: state.rejected) }
                    if state.isWeb, state.webAttachmentCount > 0 {
                        warning("Attachment names only", count: state.webAttachmentCount)
                    }
                    Spacer(minLength: 6)
                }.multilineTextAlignment(.center).padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button {
                    guard FileManager.default.fileExists(atPath: url.path) else { fileError = true; return }
                    onSave(url)
                } label: {
                    Label(L10n.text(state.savedToFiles ? "Save another copy" : "Save to Files"), systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(ExportButtonStyle()).disabled(state.saveInProgress)
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(ExportButtonStyle(primary: false)).accessibilityLabel(L10n.text("Share"))
            }.frame(maxWidth: 500).padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 14)
        }
    }

    private func warning(_ label: String, count: Int) -> some View {
        Label(L10n.text(label) + " · " + String(count), systemImage: "exclamationmark.triangle")
            .font(.footnote.weight(.medium))
    }

    private var failure: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.circle").font(.largeTitle).foregroundStyle(.secondary)
                Text(L10n.text("Task failed")).font(.title2.bold())
                Text(state.notice ?? L10n.text("Operation could not be completed."))
                    .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if state.issue != .rateLimited && state.issue != .notAuthorized {
                    Button(action: onRetry) {
                        Text(L10n.text(recoveryTitle)).frame(maxWidth: .infinity)
                    }.buttonStyle(ExportButtonStyle()).padding(.top, 6)
                }
            }.padding(24).frame(maxWidth: 480)
        }
    }

    private var recoveryTitle: String {
        if !state.isWeb && state.conversations.isEmpty { return "Import backup" }
        return state.issue == .staleConversation || state.issue == .captureUnavailable ? "Reload" : "Retry"
    }
}

private struct ExportDetails: View {
    let state: ExportState
    let result: ExportArtifact
    var body: some View {
        List {
            Section {
                LabeledContent(L10n.text("File format"), value: result.url.pathExtension.uppercased())
                LabeledContent(L10n.text("Conversations"), value: String(result.conversationCount))
                if state.isWeb { LabeledContent(L10n.text("History pages"), value: String(state.pagesLoaded)) }
                LabeledContent(L10n.text("Visible messages"), value: String(result.messageCount))
                LabeledContent(L10n.text("Excluded source records"), value: String(state.omittedRecords))
                LabeledContent(L10n.text("Export duration"), value: String(format: "%.1f s", state.elapsed))
            } footer: {
                Text(L10n.text("Visible transcript only; internal tool requests and results are excluded."))
            }
            NavigationLink(L10n.text("First and last messages")) {
                TranscriptPreview(conversations: state.selectedConversations)
            }
        }.navigationTitle(L10n.text("Export details")).navigationBarTitleDisplayMode(.inline)
    }
}

private struct LocalSelection: View {
    @Bindable var state: ExportState
    @State private var search = ""
    private var visible: [Conversation] {
        search.isEmpty ? state.conversations : state.conversations.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        let chats = visible
        let ids = Set(chats.map(\.id))
        let all = ids.isSubset(of: state.selected)
        List {
            if let notice = state.notice { Text(notice).foregroundStyle(.secondary) }
            if chats.isEmpty { ContentUnavailableView.search(text: search) }
            Section {
                if state.hasLocalArchive {
                    DisclosureGroup(L10n.text("Include attachments")) {
                        ForEach(Attachment.Category.allCases, id: \.self) { category in
                            Toggle(L10n.text(category == .uploaded ? "Uploaded files" : category == .generated ? "Generated files" : "Images and media"),
                                isOn: Binding(get: { state.options.categories.contains(category) }, set: { value in
                                    if value { state.options.categories.insert(category) } else { state.options.categories.remove(category) }
                                }))
                        }
                    }
                }
                if state.conversations.count > 1 { Toggle(L10n.text("Merge selected chats"), isOn: $state.options.merge) }
            }
            Section {
                ForEach(chats) { chat in
                    Button {
                        if state.selected.contains(chat.id) { state.selected.remove(chat.id) }
                        else { state.selected.insert(chat.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: state.selected.contains(chat.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(state.selected.contains(chat.id) ? ExportStyle.ink : Color.secondary)
                            Text(chat.title).lineLimit(2).foregroundStyle(.primary)
                        }.frame(minHeight: 44).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(state.selected.contains(chat.id) ? .isSelected : [])
                }
            } header: {
                if !chats.isEmpty {
                    Button(L10n.text(all ? "Deselect all" : "Select all")) {
                        if all { state.selected.subtract(ids) } else { state.selected.formUnion(ids) }
                    }.frame(minHeight: 44)
                }
            }
        }.searchable(text: $search, prompt: Text(L10n.text("Search titles")))
        .safeAreaInset(edge: .bottom) {
            Button { state.run() } label: {
                let format = state.options.categories.isEmpty && (state.selected.count <= 1 || state.options.merge) ? "JSON" : "ZIP"
                Text(String(format: L10n.text("Export selected (%lld)"), Int64(state.selected.count)) + " · " + format)
                    .frame(maxWidth: .infinity)
            }.buttonStyle(ExportButtonStyle()).disabled(state.selected.isEmpty)
                .frame(maxWidth: 500).padding(16).frame(maxWidth: .infinity).background(.bar)
        }
    }
}
