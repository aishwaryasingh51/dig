import Foundation

/// Finds a usable `mo` executable.
///
/// dig eventually manages its own copy under Application Support (see
/// `MoleRuntime`), but it prefers a Homebrew install when one is present so the
/// CLI keeps tracking upstream releases through the user's own package manager.
public struct MoleLocator: Sendable {

    public enum Source: Sendable, Equatable {
        /// dig's own downloaded copy.
        case managed(URL)
        /// An existing system install, usually Homebrew.
        case system(URL)

        public var executable: URL {
            switch self {
            case .managed(let url), .system(let url): url
            }
        }

        public var isManaged: Bool {
            if case .managed = self { return true }
            return false
        }
    }

    /// Where dig keeps the copy it downloads and updates itself.
    public static var managedRoot: URL {
        URL.applicationSupportDirectory.appending(path: "dig/mole", directoryHint: .isDirectory)
    }

    /// The symlink pointing at the active managed version.
    public static var managedCurrent: URL {
        managedRoot.appending(path: "current", directoryHint: .isDirectory)
    }

    private static let systemCandidates = [
        "/opt/homebrew/bin/mo",
        "/usr/local/bin/mo",
        "/opt/homebrew/bin/mole",
        "/usr/local/bin/mole",
    ]

    public init() {}

    /// Resolves the CLI, preferring a system install unless `preferManaged`.
    ///
    /// Returns nil when neither exists — the caller should then run first-launch
    /// setup rather than treating it as an error.
    public func locate(preferManaged: Bool = false) -> Source? {
        let managed = managedExecutable()
        if preferManaged, let managed { return .managed(managed) }
        if let system = systemExecutable() { return .system(system) }
        return managed.map(Source.managed)
    }

    func systemExecutable() -> URL? {
        for path in Self.systemCandidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(filePath: path)
        }
        return nil
    }

    func managedExecutable() -> URL? {
        let candidate = Self.managedCurrent.appending(path: "bin/mo")
        guard FileManager.default.isExecutableFile(atPath: candidate.path(percentEncoded: false))
        else { return nil }
        return candidate
    }
}
