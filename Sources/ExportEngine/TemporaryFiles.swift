import Foundation

public enum ExportTemporaryFiles {
    /// Snapshot names once, before any scene can start a new job. Never follow
    /// a link or remove arbitrary items owned by WebKit, iOS or a file provider.
    public static func cleanPreviousLaunch() {
        let leftovers = candidates(in: FileManager.default.temporaryDirectory)
        Task.detached(priority: .utility) {
            for url in leftovers { try? FileManager.default.removeItem(at: url) }
        }
    }

    static func candidates(in directory: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let items = (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        return items.filter { url in
            let parts = url.lastPathComponent.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, ["export", "import", "diagnostic"].contains(String(parts[0])),
                  UUID(uuidString: String(parts[1])) != nil,
                  let attrs = try? url.resourceValues(forKeys: keys) else { return false }
            return attrs.isDirectory == true && attrs.isSymbolicLink != true
        }
    }
}
