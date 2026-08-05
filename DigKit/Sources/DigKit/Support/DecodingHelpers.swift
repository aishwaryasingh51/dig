import Foundation

extension KeyedDecodingContainer {
    /// Decodes `key`, falling back to `fallback` if it is missing, null, *or the
    /// wrong type*.
    ///
    /// dig auto-updates the Mole CLI underneath itself, so the JSON contract can
    /// change without warning — a field can vanish, go null (`sensors` already
    /// does), or change type between releases. Every model field goes through
    /// here so a single upstream change degrades one value instead of failing
    /// the whole decode and blanking the UI.
    ///
    /// `try?` flattens the `T??` from `decodeIfPresent` down to `T?` (SE-0230),
    /// so missing, null and type-mismatch all collapse to the fallback here.
    func v<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }

    /// Optional variant for values that are legitimately absent rather than
    /// defaulted (`sensors`, `gpu` on some hardware).
    func v<T: Decodable>(_ key: Key) -> T? {
        try? decodeIfPresent(T.self, forKey: key)
    }
}
