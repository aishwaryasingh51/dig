import Foundation

/// Plain-English explanations of what a cleanup candidate actually is.
///
/// ## Why this is a table and not a language model
///
/// The on-device model was tried for this first and invented consequences with
/// complete confidence. Asked about `~/Library/Caches/com.apple.Safari` it said
/// deleting it "will remove your saved browsing history, cookies, and temporary
/// files" — history lives in `~/Library/Safari/History.db` and cookies in
/// `~/Library/Cookies`, neither of which is in Caches. Asked about
/// `~/Library/Caches/Homebrew` it said deleting it "will remove all of your
/// Homebrew packages", when packages live in `/opt/homebrew/Cellar` and are
/// untouched. It marked all three samples unsafe, including a 23 MB download
/// cache.
///
/// Grounding it in supplied facts fixed the invention but not the reasoning: it
/// still inverted a consequence, describing the state *before* deletion as the
/// state after. On a screen whose only purpose is helping someone decide what to
/// delete, prose that can silently flip meaning is worse than no prose.
///
/// So the facts live here, in a table that can be read, reviewed and tested.
///
/// ## The rule
///
/// **Never state something dig has not verified.** Every entry is either a
/// checked fact about a specific path, a claim that follows from the *structure*
/// of the path (anything under a `Caches` directory is by definition a cache),
/// or an admission that dig does not know. `confidence` carries which, and the
/// UI shows the difference — a user is entitled to know when dig is certain and
/// when it is pattern-matching.
///
/// dig also does not adjudicate safety. Mole decided the path is a cleanup
/// candidate; dig explains what it is so the user can make their own call.
public struct PathExplanation: Sendable, Equatable {

    public enum Confidence: Sendable, Equatable {
        /// A verified fact about this specific path.
        case known
        /// Follows from the path's structure. Generic, but true.
        case inferred
        /// dig has no idea. Said plainly rather than guessed.
        case unknown
    }

    /// What the thing is.
    public let summary: String
    /// What the user notices afterwards. Nil when dig cannot say.
    public let afterEffect: String?
    public let confidence: Confidence

    init(_ summary: String, after afterEffect: String? = nil, _ confidence: Confidence) {
        self.summary = summary
        self.afterEffect = afterEffect
        self.confidence = confidence
    }
}

public enum PathKnowledge {

    /// Verified entries, matched on a path suffix after `~` normalisation.
    ///
    /// Each of these was checked against a real filesystem rather than recalled.
    /// Add nothing here without doing the same.
    static let known: [(match: String, explanation: PathExplanation)] = [
        ("/Library/Caches/com.apple.Safari", PathExplanation(
            "Safari's cache of web page resources — images, scripts and stylesheets it saved to avoid re-downloading.",
            after: "Some sites take slightly longer to load the first time. Your history, cookies and saved passwords are stored elsewhere and are not affected.",
            .known)),
        ("/Library/Caches/Homebrew", PathExplanation(
            "Installer archives Homebrew already downloaded and used. The packages themselves live in the Homebrew Cellar.",
            after: "Nothing you have installed changes. Homebrew re-downloads an archive only if you reinstall that exact version.",
            .known)),
        ("/.npm/_cacache", PathExplanation(
            "npm's cache of package tarballs and metadata.",
            after: "The next install re-downloads packages instead of reading them locally, so it is slower once.",
            .known)),
        ("/Library/Caches/com.apple.parsecd", PathExplanation(
            "Cached results from Siri and Spotlight's suggestions service.",
            after: "Suggestions repopulate as you use search.",
            .known)),
        ("/Library/Caches/com.apple.helpd", PathExplanation(
            "Indexed copies of macOS and app help documentation.",
            after: "Help windows rebuild their index the next time you open one.",
            .known)),
        ("/Library/Caches/GeoServices", PathExplanation(
            "Cached map tiles and location lookups from Apple Maps.",
            after: "Maps re-downloads tiles for areas you look at again.",
            .known)),
        ("/Library/Developer/CoreSimulator", PathExplanation(
            "Caches for the iOS Simulator runtimes.",
            after: "The next simulator launch is slower while it rebuilds them. Your simulators and their installed apps are not removed.",
            .known)),
        ("/Library/Caches/SentryCrash", PathExplanation(
            "Crash-reporting scratch files left by apps that bundle the Sentry SDK.",
            after: "Nothing. These are already-sent or abandoned reports.",
            .known)),
        ("/.npm/_logs", PathExplanation(
            "Debug logs npm wrote after previous commands.",
            after: "Nothing, unless you are diagnosing a failed install and want the log.",
            .known)),
        ("/.npm/_npx", PathExplanation(
            "Packages npx downloaded to run one-off commands.",
            after: "The next `npx` run of that package downloads it again.",
            .known)),
        // Verified 2026-11-12: suggestd (CoreSuggestions) holds 35 files open
        // here; the names (email-to-name, phone-to-name, Harvesting) say what
        // it learns. Mole 1.71 lists several of them. Not a download cache.
        ("/Library/Suggestions", PathExplanation(
            "What Siri Suggestions has learned on this Mac (the suggestd service) — for example which names go with which email addresses and phone numbers, picked up from your mail and messages.",
            after: "Suggested names and contacts in Mail, Messages and search start over, and macOS relearns them as you use it. This is learned data, not a download cache.",
            .known)),
        // Verified: per-project folders (Build, Index.noindex, Logs,
        // SourcePackages) beside ModuleCache.noindex and CompilationCache.
        ("/Library/Developer/Xcode/DerivedData", PathExplanation(
            "Xcode's build output for your projects — compiled products, code indexes and shared module caches.",
            after: "The next build of each project takes longer and Xcode re-indexes for code completion. Your source code and project settings are not kept here.",
            .known)),
        ("/.Trash/.DS_Store", PathExplanation(
            "Finder's view settings for the Trash window — icon positions and sort order.",
            after: "Finder forgets how the Trash window was arranged.",
            .known)),
        ("/Library/Developer/XCTestDevices", PathExplanation(
            "Throwaway simulator devices Xcode creates while running tests.",
            after: "Xcode recreates them on the next test run.",
            .known)),
    ]

    /// Structural rules. These are true *because of where the path is*, which is
    /// why they can be stated without checking each one individually.
    static func inferred(for path: String) -> PathExplanation? {
        let p = path

        if p.contains("/Library/Containers/"), p.contains("/Data/Library/Caches/") {
            return PathExplanation(
                "Cache belonging to \(appName(in: p) ?? "a sandboxed app"), stored inside its private container.",
                after: "The app rebuilds what it needs on next launch.",
                .inferred)
        }
        if p.contains("/Library/Containers/"), p.contains("/Data/tmp/") {
            // A sandboxed app's private scratch area. macOS empties this on its
            // own; anything still needed would already have been moved out.
            return PathExplanation(
                "Scratch files in the private temporary area of \(appName(in: p) ?? "a sandboxed app").",
                after: "Nothing. macOS clears this area on its own anyway.",
                .inferred)
        }
        if p.contains("/.npm/") {
            return PathExplanation(
                "npm working data.",
                after: "npm recreates what it needs on the next command.",
                .inferred)
        }
        if p.contains("/Library/Group Containers/") {
            return PathExplanation(
                "Cache shared between \(appName(in: p) ?? "an app") and its extensions.",
                after: "Rebuilt as the app is used.",
                .inferred)
        }
        if p.contains("/Library/Caches/") {
            return PathExplanation(
                "Cache for \(appName(in: p) ?? "an app"). Anything in a Caches folder is by definition data the app can recreate.",
                after: "The app rebuilds it on next use, which may make one launch slower.",
                .inferred)
        }
        if p.contains("/Library/Logs/") {
            return PathExplanation(
                "Log files written by \(appName(in: p) ?? "an app") for diagnostics.",
                after: "Nothing, unless you are actively investigating a bug and need the history.",
                .inferred)
        }
        if p.hasPrefix("/var/folders/"), p.contains("/T/") {
            return PathExplanation(
                "A temporary file in the system scratch area, which macOS clears on its own schedule.",
                after: "Nothing. Anything still needed would be recreated.",
                .inferred)
        }
        if p.contains("/Library/Application Support/") {
            // Deliberately more cautious. Application Support is where apps keep
            // real state, not just disposable data, so dig does not claim this
            // is regenerable — only that Mole flagged this particular path.
            return PathExplanation(
                "Support files for \(appName(in: p) ?? "an app"). Mole flagged this specific path as cleanable, but Application Support also holds settings and saved data.",
                after: "Depends on what the app keeps here. Worth checking if this app's state matters to you.",
                .inferred)
        }
        return nil
    }

    /// The explanation for a path, always. Never returns nil, never guesses.
    public static func explain(_ path: String) -> PathExplanation {
        let normalised = path.replacingOccurrences(
            of: NSHomeDirectory(), with: ""
        )

        for entry in known where normalised.contains(entry.match) {
            return entry.explanation
        }
        if let inferred = inferred(for: normalised) {
            return inferred
        }
        return PathExplanation(
            "dig does not have a description for this one.",
            after: nil,
            .unknown
        )
    }

    /// Best-effort readable name from a bundle identifier or directory name.
    ///
    /// Returns nil rather than inventing something: "an app" is honest, a wrong
    /// app name is not.
    static func appName(in path: String) -> String? {
        let components = path.split(separator: "/").map(String.init)

        // A reverse-DNS bundle id is the most reliable signal available.
        if let bundle = components.first(where: { component in
            component.split(separator: ".").count >= 3
                && component.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        }) {
            let last = bundle.split(separator: ".").last.map(String.init) ?? bundle
            return last.isEmpty ? nil : last.capitalizedFirst
        }

        // Otherwise the directory immediately after a known container.
        for marker in ["Caches", "Logs", "Application Support", "Group Containers"] {
            if let index = components.firstIndex(of: marker), index + 1 < components.count {
                let name = components[index + 1]
                return name.contains(".") ? nil : name
            }
        }
        return nil
    }
}

private extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return String(first).uppercased() + dropFirst()
    }
}
