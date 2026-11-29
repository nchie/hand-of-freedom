/// Counts consecutive failed posts on the trace writer's queue, so the main actor hears only about changes.
public struct PostFailureCounter: Sendable, Equatable {
    /// Consecutive failed posts that mark the injector dead.
    public static let limit = 3
    public private(set) var consecutive = 0
    public private(set) var failing = false

    public init() {}

    /// One posted event's return code. Returns the new failing state when it changed.
    public mutating func record(rc: Int32) -> Bool? {
        consecutive = rc == 0 ? 0 : consecutive + 1
        let now = consecutive >= Self.limit
        guard now != failing else { return nil }
        failing = now
        return now
    }
}

/// Whether mouse input can be sent: the injector opened and its posts are not failing. Pure: kept on the main actor.
public struct InjectorHealth: Sendable, Equatable {
    public var openFailed = false
    public var postsFailing = false

    public init() {}

    public var isHealthy: Bool { !openFailed && !postsFailing }
}

/// Watches how often the system disables the event gate. A storm usually means a grant was revoked.
public struct TapHealth: Sendable, Equatable {
    public var limit = 5
    public var windowNanos: UInt64 = 60_000_000_000
    private var lastCount: Int32 = 0
    private var reenables: [UInt64] = []

    public init() {}

    /// More than `limit` re-enables in the last `windowNanos`.
    public var isUnstable: Bool { reenables.count > limit }

    /// Feed the tap's running re-enable count. Returns true when stability changed.
    public mutating func sample(reenableCount: Int32, nowNanos: UInt64) -> Bool {
        let before = isUnstable
        let new = max(0, Int(reenableCount &- lastCount))
        lastCount = reenableCount
        reenables.append(contentsOf: repeatElement(nowNanos, count: new))
        reenables.removeAll { nowNanos &- $0 > windowNanos }
        return isUnstable != before
    }
}

/// Decides when the touch source needs another restart. The trackpad can come back from a long sleep
/// later than the wake notification, and a source started too early then stays silent without any error.
/// Pure: the controller feeds it the clock and the shared counters once a second, and does the restarts.
public struct TouchRecovery: Sendable, Equatable {
    public enum Reason: String, Sendable {
        /// The system woke.
        case wake
        /// The last start failed.
        case startFailed
        /// No frame has arrived since the wake.
        case quietSinceWake
        /// macOS reported trackpad scrolling while no frame arrived.
        case quietWhileScrolling
        /// The system says the started trackpad no longer runs.
        case notRunning

        /// For the diagnostics screen.
        public var title: String {
            switch self {
            case .wake: "after wake"
            case .startFailed: "start failed"
            case .quietSinceWake: "quiet since wake"
            case .quietWhileScrolling: "quiet while scrolling"
            case .notRunning: "stopped by the system"
            }
        }

        /// Reasons that rest on a guess, so they back off when a restart does not help.
        var isGuess: Bool { self == .quietWhileScrolling || self == .notRunning }
    }

    /// Restarts after a wake while the trackpad stays quiet: it may not have been ready at the first one.
    public static let wakeChecks: [UInt64] = [3_000_000_000, 10_000_000_000, 30_000_000_000]
    /// Scrolling this long after the last frame means frames are not arriving.
    public static let quietNanos: UInt64 = 1_000_000_000
    public static let firstBackoff: UInt64 = 10_000_000_000
    public static let longestBackoff: UInt64 = 300_000_000_000

    /// The last start threw: the trackpad cannot be read. Retried until it works.
    public private(set) var failing = false
    private var failures = 0
    private var retryAt: UInt64 = 0
    private var checks: [UInt64] = []
    /// `lastFrame` at the last restart or wake. A different value later means frames arrived since.
    private var baseline: UInt64 = 0
    private var restartedAt: UInt64 = 0
    private var guessAfter: UInt64 = 0
    private var backoff = TouchRecovery.firstBackoff

    public init() {}

    /// The system woke and the source was restarted: check again while it stays quiet.
    public mutating func woke(now: UInt64, lastFrame: UInt64) {
        baseline = lastFrame
        checks = Self.wakeChecks.map { now &+ $0 }
    }

    /// The result of a restart the controller just did.
    public mutating func restarted(_ reason: Reason, ok: Bool, now: UInt64, lastFrame: UInt64) {
        baseline = lastFrame
        restartedAt = now
        failing = !ok
        failures = ok ? 0 : failures + 1
        retryAt = now &+ (failures <= 10 ? 1_000_000_000 : 10_000_000_000)
        if reason.isGuess {
            guessAfter = now &+ backoff
            backoff = min(backoff * 2, Self.longestBackoff)
        }
    }

    /// Why the source should be restarted now, if it should. `lastScroll` is the last trackpad scroll
    /// macOS reported; `running` is what the system says about the started trackpad.
    public mutating func due(now: UInt64, lastFrame: UInt64, lastScroll: UInt64, running: Bool) -> Reason? {
        if failing { return now >= retryAt ? .startFailed : nil }
        if lastFrame != baseline {                      // frames arrive: the source works
            checks = []
            backoff = Self.firstBackoff
        }
        if let next = checks.first, now >= next {
            checks.removeFirst()
            return .quietSinceWake
        }
        guard now >= guessAfter else { return nil }
        if !running { return .notRunning }
        // Fresh evidence only: a scroll from before the last restart says nothing about this one.
        if lastScroll > restartedAt, lastScroll > lastFrame &+ Self.quietNanos { return .quietWhileScrolling }
        return nil
    }
}
