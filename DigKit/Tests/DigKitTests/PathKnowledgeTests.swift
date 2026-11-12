import Foundation
import Testing
@testable import DigKit

/// These exist because the alternative — an on-device model — produced
/// confident, false claims about what deleting a cache would cost the user.
/// A table is only better than that if it is actually checked, so the specific
/// falsehoods the model produced are pinned here as regression tests.
@Suite("PathKnowledge")
struct PathKnowledgeTests {

    private func explain(_ suffix: String) -> PathExplanation {
        PathKnowledge.explain(NSHomeDirectory() + suffix)
    }

    // MARK: - The claims the model got wrong

    /// The model said clearing Safari's cache "will remove your saved browsing
    /// history, cookies, and temporary files". History is in
    /// ~/Library/Safari/History.db and cookies in ~/Library/Cookies.
    @Test("Safari: does not claim history or cookies are lost")
    func safariDoesNotOverstate() {
        let e = explain("/Library/Caches/com.apple.Safari")

        #expect(e.confidence == .known)
        let after = try? #require(e.afterEffect)
        #expect(after?.localizedCaseInsensitiveContains("not affected") == true)
        #expect(after?.localizedCaseInsensitiveContains("history") == true,
                "must actively correct the assumption, not just omit it")
    }

    /// The model said clearing Homebrew's cache "will remove all of your
    /// Homebrew packages". Packages live in the Cellar.
    @Test("Homebrew: says installed packages are unaffected")
    func homebrewDoesNotOverstate() {
        let e = explain("/Library/Caches/Homebrew")

        #expect(e.confidence == .known)
        #expect(e.afterEffect?.localizedCaseInsensitiveContains("nothing you have installed") == true)
        #expect(e.summary.localizedCaseInsensitiveContains("cellar"))
    }

    // MARK: - Structure

    @Test("anything under Caches gets at least a true generic answer", arguments: [
        "/Library/Caches/com.example.someapp",
        "/Library/Caches/RandomVendorName",
    ])
    func cachesAreInferred(suffix: String) {
        let e = explain(suffix)
        #expect(e.confidence == .inferred)
        #expect(e.afterEffect != nil)
    }

    @Test("sandboxed container caches are recognised")
    func containerCaches() {
        let e = explain("/Library/Containers/com.apple.podcasts/Data/Library/Caches/x")
        #expect(e.confidence == .inferred)
        #expect(e.summary.localizedCaseInsensitiveContains("container"))
    }

    @Test("logs are described as logs")
    func logs() {
        let e = explain("/Library/Logs/Claude/main.log")
        #expect(e.confidence == .inferred)
        #expect(e.summary.localizedCaseInsensitiveContains("log"))
    }

    @Test("system temp files are recognised")
    func tempFiles() {
        let e = PathKnowledge.explain("/var/folders/2f/abc/T/mole.XYZ")
        #expect(e.confidence == .inferred)
        #expect(e.afterEffect?.hasPrefix("Nothing") == true)
    }

    /// Application Support is where apps keep real state. dig must not describe
    /// it with the same confidence as a cache.
    @Test("Application Support is described cautiously, not as disposable")
    func applicationSupportIsCautious() {
        let e = explain("/Library/Application Support/Claude/Cache/x")

        #expect(e.confidence == .inferred)
        #expect(e.summary.localizedCaseInsensitiveContains("settings and saved data"))
        #expect(e.afterEffect?.localizedCaseInsensitiveContains("depends") == true)
        // Must not reuse the breezy cache wording.
        #expect(!(e.afterEffect?.localizedCaseInsensitiveContains("rebuilds it on next use") ?? false))
    }

    // MARK: - Honesty

    @Test("an unrecognised path says so rather than guessing")
    func unknownIsAdmitted() {
        let e = PathKnowledge.explain("/opt/something/entirely/unexpected")

        #expect(e.confidence == .unknown)
        #expect(e.afterEffect == nil, "no invented consequence")
        #expect(e.summary.localizedCaseInsensitiveContains("does not have a description"))
    }

    @Test("every path yields an explanation, never nil or empty")
    func totalFunction() throws {
        let list = CleanListParser.parse(try Fixture.text("clean-list-1.48.txt"))
        #expect(list.count > 0)

        for candidate in list.allCandidates {
            let e = PathKnowledge.explain(candidate.path)
            #expect(!e.summary.isEmpty, "empty summary for \(candidate.path)")
            if e.confidence == .unknown {
                #expect(e.afterEffect == nil)
            } else {
                #expect(e.afterEffect?.isEmpty == false)
            }
        }
    }

    /// If dig cannot describe most of what it is about to delete, the feature is
    /// not pulling its weight and the table needs extending.
    @Test("most real candidates get better than 'unknown'")
    func coverageOfRealCandidates() throws {
        let list = CleanListParser.parse(try Fixture.text("clean-list-1.48.txt"))
        let explained = list.allCandidates.map { PathKnowledge.explain($0.path) }
        let unknown = explained.count { $0.confidence == .unknown }
        let ratio = Double(unknown) / Double(explained.count)

        let names = zip(list.allCandidates, explained)
            .filter { $0.1.confidence == .unknown }
            .map { $0.0.path.replacingOccurrences(of: "/Users/testuser", with: "~") }
        #expect(ratio < 0.1, "\(unknown) of \(explained.count) unexplained:\n\(names.joined(separator: "\n"))")
    }

    // MARK: - Naming

    @Test("app names come from bundle ids, or nothing at all", arguments: [
        ("/Library/Caches/com.anthropic.claudefordesktop", "Claudefordesktop"),
        ("/Library/Caches/company.thebrowser.dia", "Dia"),
        ("/Library/Logs/Claude", "Claude"),
    ])
    func appNaming(suffix: String, expected: String) {
        #expect(PathKnowledge.appName(in: suffix) == expected)
    }

    @Test("a name that cannot be derived returns nil rather than something wrong")
    func namingRefusesToGuess() {
        #expect(PathKnowledge.appName(in: "/var/folders/2f/abc/T/x") == nil)
    }

    /// Rows Mole 1.71 offers that the table did not recognise. Suggestions in
    /// particular is learned personal data, which a user deciding what to
    /// delete deserves to be told.
    @Test("Mole 1.71 candidates that were unrecognised now have checked entries", arguments: [
        "~/Library/Suggestions/email-to-name.kvcache",
        "~/Library/Suggestions/Harvesting",
        "~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex",
        "~/Library/Developer/Xcode/DerivedData/dig-aajligfcryjlfkdjnfgqcwwruwqm",
        "~/.Trash/.DS_Store",
    ])
    func newEntries(_ path: String) {
        let explanation = PathKnowledge.explain(path.replacingOccurrences(of: "~", with: NSHomeDirectory()))
        #expect(explanation.confidence == .known)
    }

    @Test("Suggestions is described as learned data, not a cache")
    func suggestionsIsNotCalledACache() {
        let e = PathKnowledge.explain(NSHomeDirectory() + "/Library/Suggestions/journals")
        #expect(e.afterEffect?.contains("not a download cache") == true)
    }
}

