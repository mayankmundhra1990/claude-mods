import Foundation

// How often the dock talks to iTerm. Both pacers are pure counters, so they are unit tested.

/// The floating terminal's timer ticks every 250 ms while the panel is visible. Reading the iTerm
/// screen is an Apple event each time, so once the screen has sat unchanged for a while only every
/// few ticks read it; any change, keystroke or (re)open goes straight back to every tick. After a
/// failure (pane gone, Automation denied) reads pause briefly instead of failing four times a second.
public struct MirrorPacer: Equatable {
    /// unchanged reads in a row before slowing down (20 × 250 ms = 5 s)
    public var quietAfter: Int
    /// while quiet, read on every Nth tick (4 × 250 ms = 1 s)
    public var slowEvery: Int
    /// ticks skipped after a failed read (8 × 250 ms = 2 s)
    public var failPause: Int
    public private(set) var unchanged = 0
    private var sinceRead = 0
    private var paused = 0

    public init(quietAfter: Int = 20, slowEvery: Int = 4, failPause: Int = 8) {
        self.quietAfter = quietAfter; self.slowEvery = slowEvery; self.failPause = failPause
    }

    public var isQuiet: Bool { unchanged >= quietAfter }

    /// Call once per timer tick; true when this tick should read the screen.
    public mutating func tick() -> Bool {
        if paused > 0 { paused -= 1; return false }
        sinceRead += 1
        guard !isQuiet || sinceRead >= slowEvery else { return false }
        sinceRead = 0
        return true
    }

    /// Outcome of a read: did the screen text differ from the previous read?
    public mutating func read(changed: Bool) { unchanged = changed ? 0 : unchanged + 1 }

    public mutating func failed() { paused = failPause }

    /// The user typed, or the panel was (re)opened: read on every tick again, starting now.
    public mutating func wake() { unchanged = 0; paused = 0; sinceRead = 0 }
}

/// Interval between the dock's iTerm snapshots (one `osascript` run each, needed only for sessions
/// without a status file). It starts at `base` and, once several snapshots in a row came back
/// identical, stretches to `relaxed`; a different snapshot or a change in the watched folder
/// (a session starting or stopping) returns it to `base`.
public struct SnapshotPacer: Equatable {
    public var base: TimeInterval
    public var relaxed: TimeInterval
    public var relaxAfter: Int
    public private(set) var same = 0

    public init(base: TimeInterval = 5, relaxed: TimeInterval = 15, relaxAfter: Int = 6) {
        self.base = base; self.relaxed = relaxed; self.relaxAfter = relaxAfter
    }

    public var interval: TimeInterval { same >= relaxAfter ? relaxed : base }
    public mutating func note(changed: Bool) { same = changed ? 0 : same + 1 }
    public mutating func wake() { same = 0 }
}

/// Which display the dock belongs on after a launch or a change of displays: the one the user
/// last put it on if that is connected, else the one it is on now, else the main display.
/// Unplugging a monitor therefore moves the dock to the main display, and plugging it back in
/// returns it, without ever jumping to wherever the mouse happens to be.
public func dockDisplay<ID: Equatable>(saved: ID?, current: ID?, connected: [ID], main: ID?) -> ID? {
    if let s = saved, connected.contains(s) { return s }
    if let c = current, connected.contains(c) { return c }
    return main ?? connected.first
}
