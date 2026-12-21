import BriefRelayPersistence
import Foundation

enum AppEnvironment {
    /// Environment variable that points debug builds at a different data directory,
    /// for example a temporary directory during local verification. Ignored in release builds.
    static let dataDirectoryVariable = "BRIEFRELAY_DATA_DIRECTORY"

    static func storageLayout() throws -> StorageLayout {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment[dataDirectoryVariable], !path.isEmpty {
            return StorageLayout(rootDirectory: URL(filePath: path, directoryHint: .isDirectory))
        }
        #endif
        return try StorageLayout.standard()
    }
}
