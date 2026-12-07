import Foundation

/// Joins only pages already delivered by the website. No network access.
/// Never infers adjacency from timestamps, cursor strings, or missing flags.
enum PaginationAssembler {
    struct Page {
        let messages: [[String: Any]]
        let ids: [String]
        let previous: Bool
        let next: Bool
        let record: [String: Any]
    }

    static func assemble(_ bundle: [String: Any]) throws -> [String: Any] {
        guard let id = bundle["conversation_id"] as? String,
              let records = bundle["pages"] as? [[String: Any]],
              !records.isEmpty, records.count <= 300 else { throw ExportFailure.partialConversation }
        var pages = [Page]()
        for record in records {
            try Task.checkCancellation()
            let recordID = record["conversation_id"] as? String ?? record["id"] as? String ?? id
            guard recordID.lowercased() == id.lowercased(),
                  let info = record["page_info"] as? [String: Any],
                  let previous = info["has_previous_page"] as? Bool,
                  let next = info["has_next_page"] as? Bool,
                  let messages = record["messages"] as? [[String: Any]],
                  !messages.isEmpty else { throw ExportFailure.partialConversation }
            let ids = messages.compactMap { ($0["id"] as? String) ?? (($0["message"] as? [String: Any])?["id"] as? String) }
            guard ids.count == messages.count, Set(ids).count == ids.count,
                  ids.allSatisfy({ !$0.isEmpty }) else { throw ExportFailure.partialConversation }
            pages.append(Page(messages: messages, ids: ids, previous: previous, next: next, record: record))
        }
        let starts = pages.indices.filter { !pages[$0].previous }
        guard starts.count == 1, let start = starts.first else { throw ExportFailure.partialConversation }
        var current = pages[start]
        var messages = current.messages
        var seen = Set(current.ids)
        var used: Set<Int> = [start]
        var metadata = current.record
        while current.next {
            try Task.checkCancellation()
            var matches: [(Int, Int)] = []
            for i in pages.indices where !used.contains(i) && pages[i].previous {
                let candidate = pages[i]
                guard let first = current.ids.firstIndex(of: candidate.ids[0]) else { continue }
                let count = current.ids.count - first
                guard count > 0, count < candidate.ids.count,
                      current.ids.suffix(count).elementsEqual(candidate.ids.prefix(count)),
                      candidate.ids.dropFirst(count).allSatisfy({ !seen.contains($0) }) else { continue }
                let left = Array(current.messages.suffix(count))
                let right = Array(candidate.messages.prefix(count))
                guard try JSONSerialization.data(withJSONObject: left, options: [.sortedKeys]) ==
                    JSONSerialization.data(withJSONObject: right, options: [.sortedKeys]) else { continue }
                matches.append((i, count))
            }
            guard matches.count == 1, let (index, count) = matches.first else { throw ExportFailure.partialConversation }
            current = pages[index]
            used.insert(index)
            seen.formUnion(current.ids.dropFirst(count))
            messages.append(contentsOf: current.messages.dropFirst(count))
            metadata = current.record
        }
        guard used.count == pages.count else { throw ExportFailure.partialConversation }
        metadata["messages"] = messages
        metadata["page_info"] = ["has_previous_page": false, "has_next_page": false]
        metadata["conversation_id"] = id
        return metadata
    }
}
