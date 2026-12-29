import Testing
import Foundation
@testable import DockCore

@Suite struct PacingTests {
    /// #expect cannot call a mutating method inside its expression, so tick through this.
    func tick(_ p: inout MirrorPacer) -> Bool { p.tick() }

    @Test func mirrorReadsEveryTickWhileTheScreenChanges() {
        var p = MirrorPacer()
        for _ in 0..<50 {
            #expect(tick(&p))
            p.read(changed: true)
        }
        #expect(!p.isQuiet)
    }

    @Test func mirrorSlowsWhenQuietAndWakesOnChangeOrKey() {
        var p = MirrorPacer(quietAfter: 3, slowEvery: 4)
        for _ in 0..<3 { #expect(tick(&p)); p.read(changed: false) }
        #expect(p.isQuiet)
        // quiet: one read every 4 ticks
        var reads = 0
        for _ in 0..<12 { if p.tick() { reads += 1; p.read(changed: false) } }
        #expect(reads == 3)
        // a changed screen returns to every tick
        while !p.tick() {}
        p.read(changed: true)
        #expect(!p.isQuiet)
        #expect(tick(&p))
        // quiet again, then a keystroke wakes it at once
        for _ in 0..<3 { p.read(changed: false) }
        #expect(p.isQuiet)
        p.wake()
        #expect(tick(&p))
    }

    @Test func mirrorPausesAfterAFailureAndWakeCancelsThePause() {
        var p = MirrorPacer(failPause: 8)
        #expect(tick(&p))
        p.failed()
        for _ in 0..<8 { #expect(!tick(&p)) }
        #expect(tick(&p))
        p.failed()
        p.wake()
        #expect(tick(&p))
    }

    @Test func snapshotIntervalRelaxesAndResets() {
        var p = SnapshotPacer(base: 5, relaxed: 15, relaxAfter: 3)
        #expect(p.interval == 5)
        p.note(changed: false); p.note(changed: false)
        #expect(p.interval == 5)
        p.note(changed: false)
        #expect(p.interval == 15)
        p.note(changed: true)
        #expect(p.interval == 5)
        for _ in 0..<5 { p.note(changed: false) }
        #expect(p.interval == 15)
        p.wake()
        #expect(p.interval == 5)
    }

    @Test func dockStaysOnItsDisplay() {
        // saved display connected: always wins, wherever the dock is now
        #expect(dockDisplay(saved: 2, current: 1, connected: [1, 2], main: 1) == 2)
        // saved display unplugged: stay where it is
        #expect(dockDisplay(saved: 2, current: 1, connected: [1, 3], main: 3) == 1)
        // both gone: main
        #expect(dockDisplay(saved: 2, current: 4, connected: [1, 3], main: 3) == 3)
        // first launch
        #expect(dockDisplay(saved: nil, current: nil, connected: [1, 3], main: 1) == 1)
        // no main reported: first connected; nothing connected: nil
        #expect(dockDisplay(saved: nil, current: nil, connected: [7], main: nil) == 7)
        #expect(dockDisplay(saved: 1, current: 1, connected: [Int](), main: nil) == nil)
    }
}
