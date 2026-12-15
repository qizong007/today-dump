import Foundation

public struct DetectedObsidianVault: Equatable, Sendable {
    public let vaultName: String
    public let vaultRootURL: URL

    public init(vaultName: String, vaultRootURL: URL) {
        self.vaultName = vaultName
        self.vaultRootURL = vaultRootURL
    }
}

public enum ObsidianVaultDetector {
    /// Walks up ancestor directories from `path` looking for a `.obsidian` directory.
    /// Returns the enclosing Vault root if found, or nil if the path is not inside an Obsidian Vault.
    public static func detectVault(containing path: String, maxDepth: Int = 12) -> DetectedObsidianVault? {
        let fm = FileManager.default
        var current = URL(fileURLWithPath: path).standardizedFileURL

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: current.path, isDirectory: &isDir), !isDir.boolValue {
            current = current.deletingLastPathComponent()
        } else if current.pathExtension.lowercased() == "md" {
            current = current.deletingLastPathComponent()
        }

        for _ in 0..<maxDepth {
            let marker = current.appendingPathComponent(".obsidian", isDirectory: true)
            var markerIsDir: ObjCBool = false
            if fm.fileExists(atPath: marker.path, isDirectory: &markerIsDir), markerIsDir.boolValue {
                return DetectedObsidianVault(
                    vaultName: current.lastPathComponent,
                    vaultRootURL: current
                )
            }

            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }

        return nil
    }
}
