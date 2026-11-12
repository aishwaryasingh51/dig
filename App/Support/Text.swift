import Foundation

extension String {
    /// Mole colourises some output even with `NO_COLOR` set; text shown
    /// verbatim would otherwise carry escape sequences as literals.
    ///
    /// Built from a string rather than a regex literal — `\u{1B}` inside a
    /// literal is parsed as Swift source, not as part of the pattern.
    func strippingANSI() -> String {
        guard let pattern = try? Regex("\u{1B}\\[[0-9;?]*[A-Za-z]") else { return self }
        return replacing(pattern, with: "")
    }
}

extension String {
    /// A path as Finder would show it: the home folder as `~`. For display
    /// only; tooltips, copies and anything handed to Mole keep the full path.
    var abbreviatingHome: String {
        (self as NSString).abbreviatingWithTildeInPath
    }
}
