import Foundation

/// User options that change how dig invokes Mole, stored per user.
enum MoleOptions {
    /// Mole's global `--debug`: detailed operation logs. Applied only to runs
    /// whose output dig streams to the screen (Clean, Optimize), never to the
    /// previews dig parses.
    static let debugKey = "moleDebugLogging"

    static var debugArguments: [String] {
        UserDefaults.standard.bool(forKey: debugKey) ? ["--debug"] : []
    }
}
