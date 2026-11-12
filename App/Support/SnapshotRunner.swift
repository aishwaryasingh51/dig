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

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSApp.appearance = NSAppearance(named: appearance)
            let tag = appearance == .aqua ? "light" : "dark"
            for section in DigSection.allCases {
                models.selection = section
                await shoot("\(section.rawValue)-\(tag)", wait: section == .burrow ? 5 : 2)
            }
            guard appearance == .aqua else { continue }

            // Read-only work, to see the populated states.
            models.selection = .clean
            await models.clean.scan()
            await shoot("clean-review-light")
            if let first = models.clean.list?.categories.first?.candidates.first {
                models.clean.toggle(first)
                await shoot("clean-review-kept-light")
                models.clean.toggle(first)
            }
            models.selection = .purge
            await models.purge.scan()
            await shoot("purge-ready-light")
            models.selection = .installers
            await models.installers.scan()
            await shoot("installers-ready-light")
            models.selection = .apps
            await models.apps.load()
            await shoot("apps-ready-light")
            if let app = models.apps.apps.first(where: { !$0.isHomebrew }) {
                await models.apps.preview(app)
                await shoot("apps-uninstall-sheet-light", wait: 3)
                models.apps.cancelRemoval()
            }
            models.selection = .analyze
            models.analyze.start(at: URL(filePath: NSHomeDirectory()).appending(path: "Documents"))
            await shoot("analyze-tree-light", wait: 8)
            models.selection = .optimize
            models.optimize.run(dryRun: true)
            await shoot("optimize-preview-light", wait: 12)
            models.optimize.stop()
            models.selection = .history
            await models.history.load()
            await shoot("history-ready-light")
        }
        NSApp.appearance = nil
        FileHandle.standardError.write(Data("snapshots written to \(directory.path(percentEncoded: false))\n".utf8))
        NSApp.terminate(nil)
    }
}
#endif
