import BriefRelayCore
import Foundation

/// On-disk layout of BriefRelay data (ARCHITECTURE.md §5).
///
/// ```
/// <root>/app.sqlite                          profile registry (non-sensitive)
/// <root>/Profiles/<profile-uuid>/profile.sqlite
/// ```
public struct StorageLayout: Sendable, Equatable {
    public static let directoryPermissions: Int = 0o700

    public let rootDirectory: URL

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory
    }

    /// `~/Library/Application Support/BriefRelay`.
    public static func standard() throws -> StorageLayout {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return StorageLayout(rootDirectory: base.appending(path: "BriefRelay", directoryHint: .isDirectory))
    }

    public var registryDatabaseURL: URL {
        rootDirectory.appending(path: "app.sqlite", directoryHint: .notDirectory)
    }

    public var profilesDirectory: URL {
        rootDirectory.appending(path: "Profiles", directoryHint: .isDirectory)
    }

    /// The directory name is the canonical profile UUID, so it cannot escape `Profiles/`.
    public func profileDirectory(for id: ProfileID) -> URL {
        profilesDirectory.appending(path: id.canonicalString, directoryHint: .isDirectory)
    }

    public func profileDatabaseURL(for id: ProfileID) -> URL {
        profileDirectory(for: id).appending(path: "profile.sqlite", directoryHint: .notDirectory)
    }

    /// Creates the root directory with owner-only permissions.
    func prepareRoot() throws {
        try Self.createPrivateDirectory(at: rootDirectory)
    }

    /// Creates the root, `Profiles/` and the profile directory with owner-only permissions.
    func prepareProfileDirectory(for id: ProfileID) throws {
        try Self.createPrivateDirectory(at: rootDirectory)
        try Self.createPrivateDirectory(at: profilesDirectory)
        try Self.createPrivateDirectory(at: profileDirectory(for: id))
    }

    private static func createPrivateDirectory(at url: URL) throws {
        let fileManager = FileManager.default
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: directoryPermissions]
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: attributes)
        // Enforce permissions on directories that already existed.
        try fileManager.setAttributes(attributes, ofItemAtPath: url.path)
    }
}
