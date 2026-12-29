import SwiftUI
import ExportEngine

@main
struct GPTChatExporterApp: App {
    init() { ExportTemporaryFiles.cleanPreviousLaunch() }
    var body: some Scene {
        WindowGroup { RootView() }
    }
}
