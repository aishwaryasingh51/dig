#if DEBUG
import AppKit
import SwiftUI
import DigKit

/// Debug-only visual check: `dig -digSnapshot <dir>` walks every section,
/// runs the read-only scans and previews, and writes each window as a PNG.
///
/// It exists because the screens otherwise go unseen in automated work: a
/// terminal without Screen Recording permission cannot capture the screen, but
/// an app may always render its own windows. Nothing destructive runs — only
/// dry runs and scans, the same calls the tests make.
@MainActor
enum SnapshotRunner {
    static var directory: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-digSnapshot"), i + 1 < args.count else { return nil }
        return URL(filePath: args[i + 1], directoryHint: .isDirectory)
    }

    static func run(models: AppModels, into directory: URL) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? await Task.sleep(for: .seconds(2))
        // An occluded window is not redrawn: SwiftUI content stays as first
        // drawn while AppKit chrome updates, which captures as blank screens.
        // Keep the window frontmost and unoccluded for the run.
        NSApp.activate()
        for window in NSApp.windows where window.isVisible && window.frame.width > 400 {
            window.level = .floating
            window.orderFrontRegardless()
        }
        try? await Task.sleep(for: .seconds(1))

        func shoot(_ name: String, wait: Double = 2) async {
            try? await Task.sleep(for: .seconds(wait))
            for (index, window) in NSApp.windows.enumerated() where window.isVisible {
                guard let view = window.contentView?.superview ?? window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let suffix = index == 0 ? "" : "-w\(index)"
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: directory.appending(path: "\(name)\(suffix).png"))
                // The window server's composite of this window: glass, toolbar
                // and controls included. An app may capture its own windows
                // without Screen Recording permission.
                if let image = WindowCapture.image(of: window) {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: directory.appending(path: "\(name)\(suffix)-window.png"))
                }
                // What Core Animation has composited. `cacheDisplay` above
                // misses SwiftUI's layer-rendered content on macOS 26+ (it
                // captures AppKit chrome only), so this is the useful image.
                if let layer = view.layer, let ctx = CGContext(
                    data: nil, width: Int(view.bounds.width * 2), height: Int(view.bounds.height * 2),
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) {
                    ctx.scaleBy(x: 2, y: 2)
                    layer.render(in: ctx)
                    if let image = ctx.makeImage() {
                        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                            .write(to: directory.appending(path: "\(name)\(suffix)-layer.png"))
                    }
                }
            }
        }

        func shootPair(_ baseName: String, wait: Double = 2) async {
            NSApp.appearance = NSAppearance(named: .aqua)
            await shoot("\(baseName)-light", wait: wait)
            NSApp.appearance = NSAppearance(named: .darkAqua)
            await shoot("\(baseName)-dark", wait: 1)
            NSApp.appearance = NSAppearance(named: .aqua)
        }

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSApp.appearance = NSAppearance(named: appearance)
            let tag = appearance == .aqua ? "light" : "dark"
            for section in DigSection.allCases {
                models.selection = section
                let sectionName = section == .mole ? "maintenance" : section.rawValue
                await shoot("\(sectionName)-\(tag)", wait: section == .burrow ? 5 : 2)
            }
            guard appearance == .aqua else { continue }

            // Read-only work, to see the populated states.
            models.selection = .clean
            await models.clean.scan()
            await shootPair("clean-review")
            if let first = models.clean.list?.categories.first?.candidates.first {
                models.clean.toggle(first)
                await shoot("clean-review-kept-light")
                models.clean.toggle(first)
            }
            models.selection = .purge
            await models.purge.scan()
            await shootPair("purge-ready")
            models.selection = .installers
            await models.installers.scan()
            await shoot("installers-ready-light")
            models.selection = .apps
            await models.apps.load()
            await shootPair("apps-ready")
            if let app = models.apps.apps.first(where: { !$0.isHomebrew }) {
                await models.apps.preview(app)
                await shoot("apps-uninstall-sheet-light", wait: 3)
                models.apps.cancelRemoval()
            }
            models.selection = .analyze
            models.analyze.start(at: URL(filePath: NSHomeDirectory()).appending(path: "Documents"))
            await shootPair("analyze-tree", wait: 8)
            models.selection = .optimize
            models.optimize.run(dryRun: true)
            await shootPair("optimize-preview", wait: 12)
            models.optimize.stop()
            models.selection = .history
            await models.history.load()
            await shootPair("history-ready")
        }
        // The Settings window, both panes in light and dark.
        NSApp.appearance = NSAppearance(named: .aqua)
        // SwiftUI ignores the old showSettingsWindow: selector; the app
        // menu's own item is the reliable way in.
        if let appMenu = NSApp.mainMenu?.items.first?.submenu,
           let index = appMenu.items.firstIndex(where: { $0.title.hasPrefix("Settings") }) {
            appMenu.performActionForItem(at: index)
        }
        UserDefaults.standard.set("general", forKey: "settingsPane")
        await shootPair("settings-general")
        UserDefaults.standard.set("alerts", forKey: "settingsPane")
        await shootPair("settings-alerts")
        UserDefaults.standard.set("general", forKey: "settingsPane")

        NSApp.appearance = nil
        FileHandle.standardError.write(Data("snapshots written to \(directory.path(percentEncoded: false))\n".utf8))
        NSApp.terminate(nil)
    }
}

/// `CGWindowListCreateImage` is marked unavailable to Swift on the macOS 15+
/// SDK in favour of ScreenCaptureKit, which needs Screen Recording permission
/// even for an app's own windows. The C symbol still ships, so this debug-only
/// path looks it up at run time.
enum WindowCapture {
    private typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let create: Create? = {
        guard let handle = dlopen(nil, RTLD_NOW), let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: Create.self)
    }()

    static func image(of window: NSWindow) -> CGImage? {
        guard let id = UInt32(exactly: window.windowNumber), id > 0 else { return nil }
        // .optionIncludingWindow = 1 << 3; .boundsIgnoreFraming = 1 << 0, .bestResolution = 1 << 3.
        return create?(.null, 1 << 3, id, (1 << 0) | (1 << 3))?.takeRetainedValue()
    }
}
#endif
