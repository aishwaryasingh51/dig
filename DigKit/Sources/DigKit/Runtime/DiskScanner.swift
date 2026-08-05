import Foundation

/// Something dig found on disk and could remove.
public struct ScanCandidate: Sendable, Identifiable, Hashable {
    public var id: String { path }

    /// Absolute path, never with a trailing slash.
    ///
    /// Normalised in the initialiser because `URL.path(percentEncoded:)` appends
    /// a separator for directory URLs — which `contentsOfDirectory` returns and
    /// `contentsOfDirectory` on files does not. Left alone, directory candidates
    /// would carry a trailing slash and file candidates would not, so `id`,
    /// deduplication and any path comparison would quietly disagree with itself.
    public let path: String
    public let name: String
    /// Project folder or containing directory, for context in the list.
    public let container: String
    /// What kind of thing this is — "npm", "Swift", "disk image"…
    public let kind: String
    public let bytes: Int
    public let modified: Date

    public init(
        path: String, name: String, container: String,
        kind: String, bytes: Int, modified: Date
    ) {
        self.path = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        self.name = name
        self.container = container
        self.kind = kind
        self.bytes = bytes
        self.modified = modified
    }

    public var url: URL { URL(filePath: path) }

    public var age: TimeInterval { Date().timeIntervalSince(modified) }
    public var ageInDays: Int { max(0, Int(age / 86_400)) }
}

/// Finds build artifacts and leftover installers.
///
/// ## Why dig enumerates these itself
///
/// The plan was to enumerate via `mo purge --dry-run` / `mo installer --dry-run`
/// and only do the deletion natively. Running both against a non-TTY stdin shows
/// that is not possible:
///
/// - **`purge --dry-run` never lists anything.** With no terminal it prints
///   "No items selected" and exits — the candidate list exists only inside the
///   interactive selector.
/// - **`installer --dry-run` renders a paginated TUI**, complete with cursor
///   control and redraws. Scraping it would capture only the first page, so dig
///   would silently under-report on any machine with more installers than fit
///   one screen.
///
/// Scraping either would mean showing the user a subset while implying it was
/// the whole list. Enumerating natively is exact, and dig was already doing the
/// deletion for these two commands, so no Mole logic is being duplicated —
/// only a directory walk.
///
/// Roots still come from Mole's own `~/.config/mole/purge_paths`, so dig scans
/// where the CLI would.
public enum DiskScanner {

    /// Directory names that are always regenerable, mapped to their ecosystem.
    ///
    /// Deliberately conservative: every entry here is something a build tool
    /// recreates from source on the next build. Anything requiring judgement —
    /// `.git`, `vendor`, `Pods` — is excluded, because a wrong entry means
    /// deleting work.
    static let artifactDirectories: [String: String] = [
        "node_modules": "npm",
        ".build": "Swift",
        "DerivedData": "Xcode",
        "target": "Rust or Maven",
        ".next": "Next.js",
        ".nuxt": "Nuxt",
        ".turbo": "Turborepo",
        ".parcel-cache": "Parcel",
        "__pycache__": "Python",
        ".pytest_cache": "pytest",
        ".gradle": "Gradle",
        ".dart_tool": "Dart",
        "Carthage": "Carthage",
    ]

    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "iso"]

    /// Reads the scan roots Mole itself uses.
    public static func purgeRoots(home: URL = URL(filePath: NSHomeDirectory())) -> [URL] {
        let config = home.appending(path: ".config/mole/purge_paths")
        guard let text = try? String(contentsOf: config, encoding: .utf8) else {
            return [home.appending(path: "Documents")]
        }
        let roots = text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { line -> URL in
                line.hasPrefix("~")
                    ? home.appending(path: String(line.dropFirst(2)))
                    : URL(filePath: line)
            }
        return roots.isEmpty ? [home.appending(path: "Documents")] : roots
    }

    public static func installerRoots(home: URL = URL(filePath: NSHomeDirectory())) -> [URL] {
        ["Downloads", "Desktop", "Documents"].map { home.appending(path: $0) }
    }

    // MARK: - Scanning

    /// Finds regenerable build artifacts.
    ///
    /// - Parameter minimumAge: Skip anything touched more recently. Deleting the
    ///   build directory of something being worked on right now is technically
    ///   safe but wastes the user's next build.
    public static func scanArtifacts(
        roots: [URL],
        minimumAge: TimeInterval = 7 * 86_400,
        maxDepth: Int = 6
    ) async -> [ScanCandidate] {
        await withTaskGroup(of: [ScanCandidate].self) { group in
            for root in roots {
                group.addTask { scanArtifacts(root: root, minimumAge: minimumAge, maxDepth: maxDepth) }
            }
            var all: [ScanCandidate] = []
            for await found in group { all += found }
            return all.sorted { $0.bytes > $1.bytes }
        }
    }

    private static func scanArtifacts(
        root: URL, minimumAge: TimeInterval, maxDepth: Int
    ) -> [ScanCandidate] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: root.path(percentEncoded: false), isDirectory: &isDirectory),
              isDirectory.boolValue else { return [] }

        var found: [ScanCandidate] = []
        var queue: [(url: URL, depth: Int)] = [(root, 0)]
        let cutoff = Date().addingTimeInterval(-minimumAge)

        while let (directory, depth) = queue.popLast() {
            guard depth <= maxDepth else { continue }
            // Hidden directories are included on purpose: `.build`, `.next`,
            // `.gradle` and `.dart_tool` are all hidden and all regenerable.
            guard let children = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey,
                ],
                options: []
            ) else { continue }

            for child in children {
                let values = try? child.resourceValues(
                    forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
                )
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }

                let name = child.lastPathComponent
                if let ecosystem = artifactDirectories[name] {
                    let modified = values?.contentModificationDate ?? .distantPast
                    guard modified <= cutoff else { continue }
                    found.append(
                        ScanCandidate(
                            path: child.path(percentEncoded: false),
                            name: name,
                            container: directory.lastPathComponent,
                            kind: ecosystem,
                            bytes: directorySize(child),
                            modified: modified
                        )
                    )
                    // Do not descend into a matched artifact: a nested
                    // node_modules inside one already counted is part of it,
                    // and listing both would double-count the bytes.
                    continue
                }
                queue.append((child, depth + 1))
            }
        }
        return found
    }

    /// Finds leftover disk images and installer packages.
    public static func scanInstallers(roots: [URL]) async -> [ScanCandidate] {
        await withTaskGroup(of: [ScanCandidate].self) { group in
            for root in roots {
                group.addTask { scanInstallers(root: root) }
            }
            var all: [ScanCandidate] = []
            for await found in group { all += found }
            return all.sorted { $0.bytes > $1.bytes }
        }
    }

    private static func scanInstallers(root: URL) -> [ScanCandidate] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsSubdirectoryDescendants]
        ) else { return [] }

        return children.compactMap { child in
            guard installerExtensions.contains(child.pathExtension.lowercased()) else { return nil }
            let values = try? child.resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
            )
            guard values?.isRegularFile == true else { return nil }
            return ScanCandidate(
                path: child.path(percentEncoded: false),
                name: child.lastPathComponent,
                container: root.lastPathComponent,
                kind: child.pathExtension.lowercased() == "dmg" ? "disk image" : "installer package",
                bytes: values?.fileSize ?? 0,
                modified: values?.contentModificationDate ?? .distantPast
            )
        }
    }

    /// Allocated size on disk, which is what removing it actually frees.
    static func directorySize(_ url: URL) -> Int {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]
        ) else { return 0 }

        var total = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            total += values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0
        }
        return total
    }
}
