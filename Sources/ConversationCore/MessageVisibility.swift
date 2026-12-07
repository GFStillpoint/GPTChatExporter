import Foundation

/// Decide on visible conversation content before parsing it. This module has
/// no knowledge of the source transport or output format.
enum MessageVisibility {
    static func isVisible(_ raw: [String: Any], role: String) -> Bool {
        guard role == "user" || role == "assistant" else { return false }
        let meta = raw["metadata"] as? [String: Any] ?? [:]
        guard meta["is_visually_hidden_from_conversation"] as? Bool != true else { return false }
        if let channel = raw["channel"] as? String, channel != "final", !channel.isEmpty {
            // Preserve only explicitly visible commentary addressed to the user.
            // Never include analysis, reasoning, system or private tool messages.
            guard role == "assistant", channel == "commentary",
                  meta["is_visually_hidden_from_conversation"] as? Bool == false,
                  let recipient = raw["recipient"] as? String, ["all", "user"].contains(recipient) else { return false }
        }
        if role == "assistant", let recipient = raw["recipient"] as? String,
           !recipient.isEmpty, !["all", "user"].contains(recipient) { return false }
        return true
    }

    /// Conservative fallback for older records missing recipient/channel
    /// metadata. Do not discard arbitrary JSON, code or repeated prose.
    static func isConnectorEnvelope(_ text: String) -> Bool {
        guard text.first == "{", let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == Set(["path", "args"]),
              let path = object["path"] as? String,
              object["args"] is [String: Any] else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        return path.hasPrefix("/") && components.count == 3 &&
            components[1].hasPrefix("link_") && components[1].count > 5
    }

    static func excludesEnvelope(_ raw: [String: Any], role: String, text: String) -> Bool {
        role == "assistant" && raw["channel"] as? String != "final" && isConnectorEnvelope(text)
    }

    static func cleanLegacy(_ conversation: Conversation) -> Conversation {
        let messages = conversation.messages.filter {
            $0.role != "tool" && !($0.role == "assistant" && isConnectorEnvelope($0.content))
        }
        let removed = conversation.messages.count - messages.count
        guard removed > 0 else { return conversation }
        return Conversation(id: conversation.id, title: conversation.title, createdAt: conversation.createdAt,
            updatedAt: conversation.updatedAt, messages: messages,
            omittedNodes: conversation.omittedNodes + removed,
            warnings: conversation.warnings + ["Legacy import: excluded tool output and recognized connector request envelopes."], unsupportedVisibleNodes: conversation.unsupportedVisibleNodes)
    }
}
