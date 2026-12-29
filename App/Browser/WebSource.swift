import Foundation
import ConversationCore

struct WebPreview: Sendable {
    let id: String
    let title: String
    let initialRecords: Int
    let totalPages: Int?
    let exact: Bool
    let revision: Int
}

@MainActor
protocol WebSource: AnyObject {
    func previewCurrent() async throws -> WebPreview
    func loadCurrent(_ preview: WebPreview, resume: Bool,
                     onProgress: (Int, Int) -> Void, onFinishing: () -> Void) async throws -> SourceResult
    func cancelCapture()
}
