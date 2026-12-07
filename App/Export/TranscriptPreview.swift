import SwiftUI
import ConversationCore

// A bounded, local preview: no full-file reader or persistent library.
struct TranscriptPreview: View {
    let conversations: [Conversation]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(conversations) { chat in
                    Section(chat.title) {
                        LabeledContent(L10n.text("Visible messages"), value: String(chat.messages.count))
                        if let first = chat.messages.first { snippet(first, label: "First message") }
                        if let last = chat.messages.last, last.id != chat.messages.first?.id { snippet(last, label: "Last message") }
                    }
                }
            }
            .navigationTitle(L10n.text("Preview transcript"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("Done")) { dismiss() } } }
        }
    }
    private func snippet(_ message: Message, label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text(label)).font(.caption).foregroundStyle(.secondary)
            Text(String(message.content.prefix(400))).font(.body).textSelection(.enabled)
        }
    }
}
