import Foundation

/// One installed application from `mo uninstall --list`.
///
/// The CLI emits a JSON array here only when stdout is *not* a TTY; run
/// interactively it prints a human table instead. `MoleProcess` always pipes
/// stdout, so this is what dig sees.
public struct AppInventoryItem: Decodable, Sendable, Identifiable {
    public var id: String { path.isEmpty ? name : path }

    public var name = ""
    public var bundleID = ""
    /// "Homebrew", "App" (direct/MAS), etc. Drives which removal path Mole uses.
    public var source = ""
    /// The token to pass back to `mo uninstall <name>` — not always `name`.
    /// Homebrew casks use their cask token here (e.g. "localsend").
    public var uninstallName = ""
    public var path = ""
    /// Human string like "798.1MB" — the CLI does not emit raw bytes here.
    public var size = ""

    enum CodingKeys: String, CodingKey {
        case name, bundleID = "bundle_id", source
        case uninstallName = "uninstall_name", path, size
    }

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.v(.name, ""); bundleID = c.v(.bundleID, "")
        source = c.v(.source, ""); uninstallName = c.v(.uninstallName, "")
        path = c.v(.path, ""); size = c.v(.size, "")
    }

    public var isHomebrew: Bool { source.caseInsensitiveCompare("Homebrew") == .orderedSame }

    /// Best-effort bytes from the CLI's human string, for sorting only.
    /// Never use this for anything the user sees as a total — show `size`.
    public var approximateBytes: Int {
        ByteString.parse(size) ?? 0
    }
}
