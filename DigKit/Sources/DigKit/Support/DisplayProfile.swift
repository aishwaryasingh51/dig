import Foundation
import AppKit

/// The refresh characteristics of the screen dig is on.
///
/// dig must not assume 120 Hz. A MacBook Air reports a fixed 60 Hz
/// (`minimumRefreshInterval == maximumRefreshInterval`), while a ProMotion
/// display reports an adaptive range up to 120. Animation and shader cadence
/// are derived from the actual screen so dig looks right on both, and does not
/// burn a fixed-rate panel's budget rendering frames it can never show.
public struct DisplayProfile: Sendable, Equatable {

    public let maximumFramesPerSecond: Int
    public let minimumRefreshInterval: Double
    public let maximumRefreshInterval: Double
    public let backingScaleFactor: Double

    /// True on ProMotion, where the system varies refresh between bounds.
    /// A fixed 60 Hz panel reports an identical min and max.
    public var isAdaptive: Bool {
        maximumRefreshInterval - minimumRefreshInterval > 0.0001
    }

    public init(screen: NSScreen?) {
        let screen = screen ?? NSScreen.main
        maximumFramesPerSecond = screen?.maximumFramesPerSecond ?? 60
        minimumRefreshInterval = screen?.minimumRefreshInterval ?? (1.0 / 60)
        maximumRefreshInterval = screen?.maximumRefreshInterval ?? (1.0 / 60)
        backingScaleFactor = screen.map { Double($0.backingScaleFactor) } ?? 2
    }

    @MainActor
    public static var current: DisplayProfile { DisplayProfile(screen: NSScreen.main) }

    /// Target rate for continuous animation.
    ///
    /// On an adaptive panel dig asks for half the ceiling: the content is
    /// ambient texture, not a game, and 60 on a 120 Hz display is
    /// indistinguishable while costing half the frames. Fixed panels get their
    /// native rate.
    public var ambientFrameRate: Int {
        isAdaptive ? max(60, maximumFramesPerSecond / 2) : maximumFramesPerSecond
    }

    /// Target rate for a transition the user is actively watching, where
    /// smoothness is the point. Uses the full ceiling.
    public var interactiveFrameRate: Int { maximumFramesPerSecond }

    /// Seconds per ambient frame, for driving a shader's time uniform.
    public var ambientFrameInterval: Double { 1.0 / Double(max(ambientFrameRate, 1)) }

    public var summary: String {
        isAdaptive
            ? "adaptive up to \(maximumFramesPerSecond) Hz"
            : "\(maximumFramesPerSecond) Hz"
    }
}
