import Foundation

/// A dropped clean-list item as a person should hear about it: which one, why
/// it can't be kept, and what to do.
public struct UnkeepableItem: Sendable, Hashable, Identifiable {
    public enum Found: Sendable, Hashable { case emptyFolder, folder, file, other, missing }

    public let dropped: CleanList.DroppedItem
    public let found: Found
    private let home: String

    public var id: String { dropped.rawText }

    /// Looks at the rebuilt path, read only, to say what it is.
    public init(_ dropped: CleanList.DroppedItem, home: String = NSHomeDirectory()) {
        self.dropped = dropped
        self.home = home.count > 1 && home.hasSuffix("/") ? String(home.dropLast()) : home
        found = Self.look(dropped.displayPath)
    }

    private static func look(_ path: String?) -> Found {
        let files = FileManager.default
        guard let path, let type = try? files.attributesOfItem(atPath: path)[.type] as? FileAttributeType
        else { return .missing }
        switch type {
        case .typeRegular: return .file
        case .typeDirectory:
            let contents = try? files.contentsOfDirectory(atPath: path)
            return contents?.isEmpty == true ? .emptyFolder : .folder
        default: return .other
        }
    }

    /// Set only when something is there to show in Finder.
    public var url: URL? {
        found == .missing ? nil : dropped.displayPath.map { URL(filePath: $0) }
    }

    /// Line breaks drawn as ↵, so they can be seen.
    static func visible(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "↵")
            .replacingOccurrences(of: "\n", with: "↵")
            .replacingOccurrences(of: "\r", with: "↵")
    }

    var name: String? {
        dropped.displayPath.map { Self.visible(($0 as NSString).lastPathComponent) }
    }

    var location: String? {
        guard let path = dropped.displayPath else { return nil }
        var folder = (path as NSString).deletingLastPathComponent
        if folder == home || folder.hasPrefix(home + "/") { folder = "~" + folder.dropFirst(home.count) }
        return Self.visible(folder)
    }

    /// True when the line break is in the item's own name, not a folder above.
    var breakIsInName: Bool {
        dropped.displayPath.map { ($0 as NSString).lastPathComponent.contains("\n") } ?? false
    }

    var noun: String {
        switch found {
        case .emptyFolder: "empty folder"
        case .folder: "folder"
        case .file: "file"
        case .other, .missing: "item"
        }
    }

    var size: String? {
        guard let text = dropped.sizeText, let bytes = ByteString.parse(text), bytes > 0 else { return nil }
        return ByteString.format(bytes)
    }
}

public enum UnkeepableText {
    public static let dialogLimit = 3

    public static func title(_ items: [UnkeepableItem]) -> String {
        guard items.count == 1, let item = items.first else { return "\(items.count) items can’t be kept" }
        return item.name.map { "“\($0)” can’t be kept" } ?? "1 line of the list couldn’t be read"
    }

    public static func message(_ items: [UnkeepableItem]) -> String {
        if items.count == 1, let item = items.first {
            guard let location = item.location else {
                return "dig couldn’t read this line, so it doesn’t know which file or folder it means: “\(UnkeepableItem.visible(item.dropped.rawText))”. It can’t be kept, and is cleaned with everything else. Scan again for a fresh list."
            }
            let subject = "This \(item.noun)" + (item.size.map { " (\($0))" } ?? "") + " in \(location)"
            let why = item.breakIsInName
                ? "\(subject) has a line break in its name"
                : "\(subject) is under a folder with a line break in its name"
            let fix = item.found == .missing
                ? "Scan again for a fresh list."
                : "To keep it, \(item.breakIsInName ? "rename it" : "rename that folder") in Finder and scan again."
            return "\(why), so dig can’t protect it. It will be deleted with everything else. \(fix)"
        }
        let named = items.contains { $0.dropped.displayPath != nil }
        let unread = items.contains { $0.dropped.displayPath == nil }
        // Only something found on disk can be renamed.
        let findable = items.contains { $0.found != .missing }
        let why = switch (named, unread) {
        case (true, false): "Each has a line break in a name, so dig can’t protect it."
        case (false, _): "dig couldn’t read these lines, so it doesn’t know which files or folders they mean."
        default: "Some have a line break in a name; others are lines dig couldn’t read."
        }
        let fix = findable
            ? "To keep a named one, remove the line break by renaming it or its folder in Finder, then scan again."
            : "Scan again for a fresh list."
        return "\(why) They will be deleted with everything else. \(fix)"
    }

    /// The items still to warn about: not those inside a folder the person is
    /// keeping, since everything under a kept folder stays. A plain
    /// folder-by-folder check for display only; when unsure (an unknown path,
    /// or a kept path the engine would read as a pattern) the item stays.
    public static func atRisk(_ items: [UnkeepableItem], kept: Set<String>) -> [UnkeepableItem] {
        func parts(_ path: String) -> [Substring] { path.split(separator: "/") }
        let folders = kept.filter { !$0.contains(where: { "*?[".contains($0) }) }.map(parts)
        return items.filter { item in
            guard let path = item.dropped.displayPath.map(parts) else { return true }
            return !folders.contains { !$0.isEmpty && $0.count < path.count && path.starts(with: $0) }
        }
    }

    /// One line per item, in the notice's list and the confirmation.
    public static func row(_ item: UnkeepableItem) -> String {
        guard let name = item.name, let location = item.location else {
            return "Unreadable line: “\(UnkeepableItem.visible(item.dropped.rawText))”"
        }
        return "“\(name)” — \(item.noun) in \(location)" + (item.size.map { ", \($0)" } ?? "")
    }

    /// The part of the Clean confirmation that names them.
    public static func confirmation(_ items: [UnkeepableItem]) -> String {
        if items.count == 1, let item = items.first {
            guard let name = item.name, let location = item.location else {
                return "One line dig couldn’t read, “\(UnkeepableItem.visible(item.dropped.rawText))”, can’t be kept. What it refers to will be deleted too."
            }
            let why = item.breakIsInName ? "a line break in its name" : "a line break in a folder’s name"
            return "“\(name)” in \(location) can’t be kept because of \(why). It will be deleted too."
        }
        var lines = ["These \(items.count) can’t be kept and will be deleted too:"]
        lines += items.prefix(dialogLimit).map(row)
        if items.count > dialogLimit { lines.append("and \(items.count - dialogLimit) more.") }
        return lines.joined(separator: "\n")
    }
}

/// What a Purge or Installers removal says it did. Items that were already
/// gone are counted apart from those that weren't moved.
public enum RemovalText {
    public static func title(trashed: Int, gone: Int, notMoved: Int) -> String {
        if notMoved == 0 { return trashed > 0 ? "Moved to the Trash" : "Already Gone" }
        if trashed > 0 { return "Some Items Weren’t Moved" }
        return notMoved == 1 ? "Item Not Removed" : "Items Not Removed"
    }

    public static func summary(trashed: Int, size: String, gone: Int, notMoved: Int) -> String {
        var sentences: [String] = []
        if trashed > 0 {
            sentences.append("Moved \(trashed) \(trashed == 1 ? "item" : "items") to the Trash, freeing \(size).")
        } else if notMoved > 0 {
            sentences.append("Nothing was moved to the Trash.")
        }
        if gone > 0 { sentences.append("\(gone) \(gone == 1 ? "item was" : "items were") already gone.") }
        if notMoved > 0 { sentences.append("\(notMoved) \(notMoved == 1 ? "item wasn’t" : "items weren’t") moved.") }
        if trashed > 0, gone == 0, notMoved == 0 { sentences.append("You can put them back until you empty the Trash.") }
        return sentences.joined(separator: " ")
    }
}
