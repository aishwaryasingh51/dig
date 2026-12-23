import Foundation
import Testing
@testable import DigKit

/// dig must find exactly what Mole finds. An earlier version reimplemented the
/// scan and diverged — 13 of Mole's 34 purge targets, `vendor` and `Pods`
/// wrongly excluded, no project-indicator requirement, 3 of 9 installer
/// locations. These tests compare dig against the installed CLI rather than
/// against dig's own idea of what a build artifact is.
@Suite("MoleScanner", .enabled(if: MoleLocator().locate() != nil))
struct MoleScannerTests {

    private var scanner: MoleScanner {
        get throws {
            let source = try #require(MoleLocator().locate(), "no mo installed")
            return MoleScanner(executable: source.executable)
        }
    }

    @Test("finds Mole's support libraries from the mo on PATH")
    func locatesLibexec() throws {
        let libexec = try #require(try scanner.locateLibexec())
        #expect(FileManager.default.fileExists(
            atPath: libexec.appending(path: "lib/clean/purge_shared.sh")
                .path(percentEncoded: false)
        ))
    }

    @Test("the bridge script ships in the bundle")
    func bridgeIsBundled() throws {
        let bridge = try #require(MoleScanner.bridgeURL)
        #expect(FileManager.default.isReadableFile(atPath: bridge.path(percentEncoded: false)))
    }

    /// The load-bearing test. dig reads the target list out of Mole rather than
    /// keeping one, so this asserts against Mole's file on disk — if upstream
    /// adds a target, dig gets it with no code change and this still passes.
    @Test("purge targets come from Mole, not from dig")
    func targetsMatchMole() async throws {
        let scanner = try scanner
        let libexec = try #require(try scanner.locateLibexec())

        let shared = try String(
            contentsOf: libexec.appending(path: "lib/clean/purge_shared.sh"),
            encoding: .utf8
        )
        // Parse MOLE_PURGE_TARGETS out of Mole's own source. The array closes on
        // a line that is just ")" — stopping at the first ")" character instead
        // truncates at the comment "# Python (pytest)".
        let start = try #require(shared.range(of: "readonly MOLE_PURGE_TARGETS=("))
        let expected = Set(
            shared[start.upperBound...]
                .split(separator: "\n")
                .prefix { $0.trimmingCharacters(in: .whitespaces) != ")" }
                .compactMap { line -> String? in
                    guard let open = line.firstIndex(of: "\""),
                          let close = line[line.index(after: open)...].firstIndex(of: "\"")
                    else { return nil }
                    return String(line[line.index(after: open)..<close])
                }
        )

        let actual = Set(try await scanner.purgeTargets())

        #expect(actual == expected, "dig's targets diverged from Mole's")
        #expect(actual.count > 30, "sanity: Mole ships ~34 targets")
        // The specific ones dig previously got wrong.
        #expect(actual.contains("vendor"))
        #expect(actual.contains("Pods"))
        #expect(actual.contains("DerivedData"))
        #expect(actual.contains(".build"))
    }

    @Test("purge scan returns candidates with real sizes")
    func purgeScan() async throws {
        let found = try await scanner.scan(.artifacts)

        // Cannot assert a count — it depends on the machine. Assert the shape.
        for candidate in found {
            #expect(!candidate.path.isEmpty)
            #expect(candidate.path.hasPrefix("/"))
            #expect(!candidate.path.hasSuffix("/"))
            #expect(FileManager.default.fileExists(atPath: candidate.path))
            #expect(candidate.bytes > 0, "\(candidate.path) reported zero bytes")
        }
        #expect(found.map(\.bytes) == found.map(\.bytes).sorted(by: >), "largest first")
    }

    @Test("installer scan returns files with real sizes")
    func installerScan() async throws {
        let found = try await scanner.scan(.installers)

        for candidate in found {
            #expect(FileManager.default.fileExists(atPath: candidate.path))
            #expect(candidate.bytes > 0, "\(candidate.path) reported zero bytes")
            // Mole's own extension set, including .xip and content-checked .zip.
            let ext = URL(filePath: candidate.path).pathExtension.lowercased()
            #expect(["dmg", "pkg", "mpkg", "iso", "xip", "zip"].contains(ext), "unexpected: \(ext)")
        }
    }

    /// Sizes must match what the CLI would report, or the totals dig shows are
    /// its own invention.
    @Test("reported sizes match the filesystem")
    func sizesAreReal() async throws {
        let found = try await scanner.scan(.artifacts)
        guard let candidate = found.first else { return }

        let process = Foundation.Process()
        process.executableURL = URL(filePath: "/usr/bin/du")
        process.arguments = ["-sk", candidate.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()

        let kb = Int(
            String(decoding: data, as: UTF8.self)
                .split(separator: "\t").first?
                .trimmingCharacters(in: .whitespaces) ?? "0"
        ) ?? 0

        // Within 5%: du and Mole's sizer can differ slightly on sparse files.
        let ratio = Double(candidate.bytes) / Double(max(kb * 1_024, 1))
        #expect(ratio > 0.95 && ratio < 1.05, "dig says \(candidate.bytes)B, du says \(kb * 1024)B")
    }

    @Test("removing nothing is a no-op that does not invoke Mole")
    func emptyRemoval() async throws {
        let outcome = try await scanner.remove([], kind: .artifacts)
        #expect(outcome.allSucceeded)
        #expect(outcome.removed.isEmpty)
        #expect(outcome.removedBytes == 0)
    }

    /// Removal must be *recoverable*, not merely gone. The previous version of
    /// this test only asserted the file disappeared, which `rm -rf` satisfies —
    /// and that is exactly what Mole's `safe_remove` does, whatever
    /// `MOLE_DELETE_MODE` says. Mole's test-only trash override makes the move
    /// observable without touching the real Trash.
    @Test("removal moves to the Trash through Mole, never deletes")
    func removalIsRecoverable() async throws {
        let source = try #require(MoleLocator().locate())
        let root = FileManager.default.temporaryDirectory
            .appending(path: "dig-molescan-\(UUID().uuidString)")
        let trash = root.appending(path: "Trash")
        // A Cargo target folder: unlike node_modules (which Mole keeps unless it
        // can prove nothing was edited), it is plainly a build product.
        let victim = root.appending(path: "proj/target")
        try FileManager.default.createDirectory(at: victim, withIntermediateDirectories: true)
        try Data("[package]\n".utf8).write(to: root.appending(path: "proj/Cargo.toml"))
        try Data(repeating: 7, count: 4_096).write(to: victim.appending(path: "blob.bin"))
        defer { try? FileManager.default.removeItem(at: root) }

        // Sandbox HOME too: Mole logs every removal under ~/Library/Logs/mole,
        // and a test must not write into the user's real history.
        let scanner = MoleScanner(
            executable: source.executable,
            home: root,
            environment: ["MOLE_TEST_MODE": "1", "MOLE_TEST_TRASH_DIR": trash.path(percentEncoded: false)]
        )
        let candidate = ScanCandidate(
            path: victim.path(percentEncoded: false), name: "target",
            container: "proj", kind: "build artifact", bytes: 4_096, modified: Date()
        )

        let outcome = try await scanner.remove([candidate], kind: .artifacts)

        #expect(outcome.allSucceeded, "Mole refused: \(outcome.failed.map(\.path))")
        #expect(!FileManager.default.fileExists(atPath: candidate.path))
        let landed = (try? FileManager.default.contentsOfDirectory(atPath: trash.path(percentEncoded: false))) ?? []
        #expect(landed.contains { $0.hasPrefix("target") },
                "gone but not in the Trash — it was deleted permanently")
    }

    // MARK: - Pre-delete protection (Mole's is_protected_purge_artifact)

    private struct RemovalSandbox {
        let root: URL
        let trash: URL
        let scanner: MoleScanner

        init() throws {
            let source = try #require(MoleLocator().locate())
            root = FileManager.default.temporaryDirectory.appending(path: "dig-rm-\(UUID().uuidString)")
            trash = root.appending(path: "Trash")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            scanner = MoleScanner(
                executable: source.executable,
                home: root,
                environment: ["MOLE_TEST_MODE": "1", "MOLE_TEST_TRASH_DIR": trash.path(percentEncoded: false)]
            )
        }

        func candidate(_ url: URL, kind: String = "build artifact") -> ScanCandidate {
            ScanCandidate(
                path: url.path(percentEncoded: false), name: url.lastPathComponent,
                container: "proj", kind: kind, bytes: 4_096, modified: Date()
            )
        }

        var trashed: [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: trash.path(percentEncoded: false))) ?? []
        }
    }

    @Test("a missing in-use check refuses purge removal instead of reading it as clear")
    func missingProtectionCheckFailsClosed() async throws {
        let box = try RemovalSandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let real = try #require(box.scanner.locateLibexec())
        // A copy of the engine's support files with the check renamed away,
        // and a stand-in executable that points at it.
        let fake = box.root.appending(path: "libexec")
        try FileManager.default.copyItem(at: real, to: fake)
        let project = fake.appending(path: "lib/clean/project.sh")
        let text = try String(contentsOf: project, encoding: .utf8)
            .replacingOccurrences(of: "is_protected_purge_artifact", with: "renamed_purge_check")
        try text.write(to: project, atomically: true, encoding: .utf8)
        let exe = box.root.appending(path: "bin/mo")
        try FileManager.default.createDirectory(at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/bash\nSCRIPT_DIR='\(fake.path(percentEncoded: false))'\n".write(to: exe, atomically: true, encoding: .utf8)
        let scanner = MoleScanner(
            executable: exe, home: box.root,
            environment: ["MOLE_TEST_MODE": "1", "MOLE_TEST_TRASH_DIR": box.trash.path(percentEncoded: false)]
        )

        let target = box.root.appending(path: "proj/target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 64).write(to: target.appending(path: "blob.bin"))
        await #expect(throws: (any Error).self) {
            _ = try await scanner.remove([box.candidate(target)], kind: .artifacts)
        }
        #expect(FileManager.default.fileExists(atPath: target.path(percentEncoded: false)))
        #expect(box.trashed.isEmpty)
    }

    /// Mole re-checks a build folder just before deleting it, because the scan
    /// may be minutes old. dig runs the same check and reports why it said no.
    @Test("a build folder something has open is refused at removal, with a reason")
    func inUseArtifactIsRefused() async throws {
        let box = try RemovalSandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let target = box.root.appending(path: "proj/target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("[package]\n".utf8).write(to: box.root.appending(path: "proj/Cargo.toml"))
        try Data(repeating: 1, count: 4_096).write(to: target.appending(path: "blob.bin"))

        // A process whose working directory is inside the folder: in use.
        let holder = Foundation.Process()
        holder.executableURL = URL(filePath: "/bin/sh")
        holder.arguments = ["-c", "cd \"$1\" && exec sleep 60", "sh", target.path(percentEncoded: false)]
        try holder.run()
        defer { holder.terminate() }
        try await Task.sleep(for: .milliseconds(500))

        let item = box.candidate(target)
        let outcome = try await box.scanner.remove([item], kind: .artifacts)

        #expect(outcome.removed.isEmpty)
        #expect(outcome.failed.map(\.path) == [item.path])
        #expect(outcome.refusals[item.path]?.hasPrefix("In use") == true, "got \(outcome.refusals)")
        #expect(FileManager.default.fileExists(atPath: item.path), "an in-use folder was removed")
        #expect(box.trashed.isEmpty)
    }

    @Test("an unproven node_modules folder is refused at removal")
    func authoredLookingArtifactIsRefused() async throws {
        let box = try RemovalSandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let modules = box.root.appending(path: "proj/node_modules")
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        try Data(repeating: 2, count: 4_096).write(to: modules.appending(path: "mine.js"))

        let item = box.candidate(modules)
        let outcome = try await box.scanner.remove([item], kind: .artifacts)

        #expect(outcome.failed.map(\.path) == [item.path])
        #expect(outcome.refusals[item.path] != nil, "refused, but with no reason")
        #expect(FileManager.default.fileExists(atPath: item.path))
        #expect(box.trashed.isEmpty)
    }

    /// Mole applies no such check to installers, so dig must not either
    /// (invariant 6): an installer is removed whatever kind of folder holds it.
    @Test("an installer is removed without the build-folder check")
    func installerSkipsArtifactCheck() async throws {
        let box = try RemovalSandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let installer = box.root.appending(path: "Downloads/App.dmg")
        try FileManager.default.createDirectory(at: installer.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 3, count: 4_096).write(to: installer)

        let item = box.candidate(installer, kind: "installer")
        let outcome = try await box.scanner.remove([item], kind: .installers)

        #expect(outcome.allSucceeded, "refused: \(outcome.refusals)")
        #expect(box.trashed.contains { $0.hasPrefix("App") })
    }

    @Test("the bridge insists on being told what it is removing")
    func removalNeedsAKind() async throws {
        let box = try RemovalSandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        await #expect(throws: (any Error).self) {
            try await box.scanner.bridge("remove", "trash", stdin: "/nonexistent\0")
        }
    }

    @Test("the bridge never removes through safe_remove, which ignores trash mode")
    func bridgeAvoidsSafeRemove() throws {
        let bridge = try String(contentsOf: try #require(MoleScanner.bridgeURL), encoding: .utf8)
        let code = bridge.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        #expect(!code.contains { $0.contains("safe_remove ") })
        #expect(code.contains { $0.contains("mole_delete ") })
    }

    /// Mole 1.71's installer scan emits NUL-separated paths. Reading them as
    /// lines returned nothing at all; reading them as lines *and* finding one
    /// would truncate a name containing a newline into a different, possibly
    /// real, path — and offer that for deletion.
    @Test("an installer whose name contains a newline comes back intact")
    func newlineInInstallerName() async throws {
        let source = try #require(MoleLocator().locate())
        let home = FileManager.default.temporaryDirectory
            .appending(path: "dig-inst-\(UUID().uuidString)")
        let downloads = home.appending(path: "Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let odd = downloads.appending(path: "Odd\nName.dmg")
        let plain = downloads.appending(path: "Plain.pkg")
        for url in [odd, plain] { try Data(repeating: 1, count: 8_192).write(to: url) }

        let found = try await MoleScanner(executable: source.executable, home: home)
            .scan(.installers).map(\.path)

        #expect(Set(found) == [odd.path(percentEncoded: false), plain.path(percentEncoded: false)])
    }

    /// installer.sh replaces the EXIT trap when sourced; without dig's trap put
    /// back, Mole's cleanup_temp_files never ran and a registry file leaked per call.
    @Test("an installer scan leaves no temporary files behind")
    func installerScanCleansUp() async throws {
        let source = try #require(MoleLocator().locate())
        let home = FileManager.default.temporaryDirectory.appending(path: "dig-leak-\(UUID().uuidString)")
        let tmp = home.appending(path: "tmp")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appending(path: "Downloads"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8_192).write(to: home.appending(path: "Downloads/A.dmg"))
        defer { try? FileManager.default.removeItem(at: home) }

        let scanner = MoleScanner(executable: source.executable, home: home,
                                  environment: ["TMPDIR": tmp.path(percentEncoded: false) + "/"])
        let found = try await scanner.scan(.installers)

        #expect(found.count == 1)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: tmp.path(percentEncoded: false))) ?? []
        #expect(left.isEmpty, "left behind: \(left)")
    }

    /// The Sweep screens tell the user where Mole looks. That list must be
    /// Mole's, read at run time — dig's old copy said "Downloads, Desktop and
    /// Documents" while Mole searched twelve places.
    @Test("search locations come from Mole's own configuration")
    func searchLocations() async throws {
        let source = try #require(MoleLocator().locate())
        let home = FileManager.default.temporaryDirectory.appending(path: "dig-loc-\(UUID().uuidString)")
        let config = home.appending(path: ".config/mole")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appending(path: "Code/mine"), withIntermediateDirectories: true)
        try "~/Code/mine\n".write(to: config.appending(path: "purge_paths"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: home) }

        let scanner = MoleScanner(executable: source.executable, home: home)
        #expect(try await scanner.searchLocations(.artifacts) == ["~/Code/mine"])
        let installers = try await scanner.searchLocations(.installers)
        #expect(installers.contains("~/Downloads"))
        #expect(installers.count > 3)
    }

    // MARK: - Purge folders (`mo purge --paths`)

    private func purgeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "dig-pp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appending(path: ".config/mole"), withIntermediateDirectories: true)
        return home
    }

    @Test("purge folders round-trip through Mole's own writer, in ~ form")
    func purgeFoldersRoundTrip() async throws {
        let source = try #require(MoleLocator().locate())
        let home = try purgeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for dir in ["Code/a", "Work b"] {
            try FileManager.default.createDirectory(at: home.appending(path: dir), withIntermediateDirectories: true)
        }
        let scanner = MoleScanner(executable: source.executable, home: home)
        let chosen = [home.appending(path: "Code/a").path(percentEncoded: false), "~/Work b"]

        try await scanner.savePurgeFolders(chosen)
        let config = try await scanner.purgeFolders()
        #expect(config.isCustom)
        #expect(config.folders == ["~/Code/a", "~/Work b"])
        let text = try String(contentsOf: home.appending(path: ".config/mole/purge_paths"), encoding: .utf8)
        #expect(text.hasPrefix("# Mole Purge Paths"), "Mole's own header, so mo purge --paths still recognises it")
    }

    @Test("saving no folders means Mole's defaults, as Mole's own editor does")
    func purgeFoldersReset() async throws {
        let source = try #require(MoleLocator().locate())
        let home = try purgeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let scanner = MoleScanner(executable: source.executable, home: home)

        try await scanner.savePurgeFolders([])
        let config = try await scanner.purgeFolders()
        #expect(!config.isCustom)
        #expect(config.folders.isEmpty)
        #expect(!config.defaults.isEmpty)
    }

    /// Mole runs project discovery — and writes `purge_paths` — whenever its
    /// purge library loads with no file present. Only purge commands load it;
    /// dig's whitelist and installer calls must not have that side effect.
    @Test("non-purge bridge calls leave purge_paths alone")
    func noPurgeSideEffects() async throws {
        let source = try #require(MoleLocator().locate())
        let home = try purgeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let scanner = MoleScanner(executable: source.executable, home: home)

        _ = try await MoleWhitelist(executable: source.executable, home: home).saved(.clean)
        _ = try await scanner.scan(.installers)
        #expect(!FileManager.default.fileExists(
            atPath: home.appending(path: ".config/mole/purge_paths").path(percentEncoded: false)
        ))
    }

    // MARK: - Mole's whitelist applies to Purge

    /// A real project under a sandbox HOME, with Mole's purge_paths pointing at
    /// it, and node_modules protected in Mole's whitelist.
    private func whitelistedProject() throws -> (home: URL, artifact: URL, other: URL) {
        // Physical path: Mole canonicalises (/var -> /private/var), and the
        // whitelist entry must be spelled as Mole will see the candidate.
        // (`resolvingSymlinksInPath` strips /private rather than adding it.)
        let tmp = FileManager.default.temporaryDirectory.path(percentEncoded: false)
        let physical = realpath(tmp, nil).map { defer { free($0) }; return String(cString: $0) } ?? tmp
        let home = URL(filePath: physical).appending(path: "dig-pw-\(UUID().uuidString)")
        let app = home.appending(path: "proj/app")
        let artifact = app.appending(path: "node_modules")
        let other = home.appending(path: "proj/web/node_modules")
        for dir in [artifact, other, app.appending(path: ".git"), home.appending(path: "proj/web/.git"),
                    home.appending(path: ".config/mole")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        for project in [app, home.appending(path: "proj/web")] {
            try "{}".write(to: project.appending(path: "package.json"), atomically: true, encoding: .utf8)
        }
        for dir in [artifact, other] {
            try Data(repeating: 1, count: 65_536).write(to: dir.appending(path: "blob"))
        }
        try "~/proj\n".write(to: home.appending(path: ".config/mole/purge_paths"), atomically: true, encoding: .utf8)
        try "\(artifact.path(percentEncoded: false))\n"
            .write(to: home.appending(path: ".config/mole/whitelist"), atomically: true, encoding: .utf8)
        return (home, artifact, other)
    }

    @Test("an artifact protected in Mole's whitelist is neither listed nor removable")
    func purgeHonoursWhitelist() async throws {
        let source = try #require(MoleLocator().locate())
        let (home, artifact, other) = try whitelistedProject()
        defer { try? FileManager.default.removeItem(at: home) }
        let scanner = MoleScanner(
            executable: source.executable, home: home,
            environment: ["MOLE_TEST_MODE": "1", "MOLE_TEST_TRASH_DIR": home.appending(path: "Trash").path(percentEncoded: false)]
        )

        let found = try await scanner.scan(.artifacts).map(\.path)
        #expect(found.contains(other.path(percentEncoded: false)), "precondition: the unprotected one is found")
        #expect(!found.contains(artifact.path(percentEncoded: false)), "Mole's purge leaves whitelisted artifacts out")

        let forced = ScanCandidate(path: artifact.path(percentEncoded: false), name: "node_modules",
                                   container: "app", kind: "build artifact", bytes: 65_536, modified: Date())
        let outcome = try await scanner.remove([forced], kind: .artifacts)
        #expect(outcome.removed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: artifact.path(percentEncoded: false)))
    }

    @Test("a path that is already gone is not reported as moved to the Trash")
    func goneIsNotRemoved() async throws {
        let source = try #require(MoleLocator().locate())
        let ghost = ScanCandidate(path: "/tmp/dig-does-not-exist-\(UUID().uuidString)/node_modules", name: "node_modules",
                                  container: "x", kind: "build artifact", bytes: 1, modified: Date())
        let home = try purgeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let outcome = try await MoleScanner(executable: source.executable, home: home).remove([ghost], kind: .artifacts)
        #expect(outcome.removed.isEmpty)
        #expect(outcome.failed.count == 1)
    }
}

