import Foundation

/// Parsing for the human-readable size strings Mole emits in places where it
/// does not give raw bytes — `uninstall --list` sizes and `clean-list.txt`
/// annotations.
///
/// These are display strings, so treat parsed values as approximate: use them
/// for sorting and rough totals, and show the CLI's original string whenever
/// the number itself is what the user reads.
public enum ByteString {
    private static let units: [(String, Double)] = [
        ("TB", 1_000_000_000_000), ("GB", 1_000_000_000),
        ("MB", 1_000_000), ("KB", 1_000), ("B", 1),
    ]

    /// Parses "798.1MB", "16KB", "0B", "1.2 GB". Returns nil if unrecognised.
    public static func parse(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces).uppercased()
        guard !t.isEmpty else { return nil }
        for (suffix, scale) in units where t.hasSuffix(suffix) {
            let numeric = t.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
            guard let value = Double(numeric) else { return nil }
            return Int(value * scale)
        }
        return Double(t).map(Int.init)
    }

    /// Formats bytes the way macOS does, for values dig computes itself.
    public static func format(_ bytes: Int) -> String {
        // The system style spells zero as a word ("Zero KB"), which reads
        // oddly beside numbers in a total.
        guard bytes != 0 else { return "0 kB" }
        return ByteCountFormatStyle(style: .file).format(Int64(bytes))
    }
}
