import Foundation
import CoreGraphics
import Testing
@testable import DockCore

@Suite struct KeyMapping {
    typealias C = KeyMap.Code
    func k(_ code: UInt16, _ chars: String? = nil, bare: String? = nil, _ m: KeyMap.Mods = []) -> String? {
        KeyMap.bytes(keyCode: code, chars: chars, bare: bare ?? chars, mods: m)
    }
    @Test func specialKeys() {
        #expect(k(C.returnKey, "\r") == "\r")
        #expect(k(C.enter, "\u{3}") == "\r")
        #expect(k(C.delete, "\u{7f}") == "\u{7f}")
        #expect(k(C.tab, "\t") == "\t")
        #expect(k(C.tab, "\u{19}", [.shift]) == "\u{1b}[Z")          // Claude's mode cycle
        #expect(k(C.escape, "\u{1b}") == "\u{1b}")                    // Esc reaches Claude (interrupt)
        #expect(k(C.up, "\u{F700}") == "\u{1b}[A")
        #expect(k(C.down, "\u{F701}") == "\u{1b}[B")
        #expect(k(C.right, "\u{F703}") == "\u{1b}[C")
        #expect(k(C.left, "\u{F702}") == "\u{1b}[D")
        #expect(k(C.forwardDelete, "\u{F728}") == "\u{1b}[3~")
        #expect(k(C.returnKey, "\r", [.shift]) == "\u{1b}\r")
        #expect(k(C.left, "\u{F702}", [.option]) == "\u{1b}b")
    }
    @Test func controlCombos() {
        #expect(k(8, "\u{3}", bare: "c", [.control]) == "\u{3}")       // ^C
        #expect(k(0, "\u{1}", bare: "a", [.control]) == "\u{1}")       // ^A
        #expect(k(2, "\u{4}", bare: "d", [.control]) == "\u{4}")       // ^D
        #expect(k(31, "\u{f}", bare: "o", [.control]) == "\u{f}")      // ^O (Claude transcript toggle)
        #expect(k(33, "\u{1b}", bare: "[", [.control]) == "\u{1b}")
        #expect(k(8, "C", bare: "C", [.control, .shift]) == "\u{3}")
    }
    @Test func printableAndIgnored() {
        #expect(k(0, "a") == "a")
        #expect(k(0, "A", [.shift]) == "A")
        #expect(k(0, "å", bare: "a", [.option]) == "å")
        #expect(k(9, "v", [.command]) == nil)                           // ⌘ keys are the panel's
        #expect(k(122, "\u{F704}") == nil)                              // F1: nothing
        #expect(k(0, "") == nil)
    }
    @Test func pasteText() {
        #expect(KeyMap.paste("hello") == "hello")
        #expect(KeyMap.paste("a\r\nb") == "\u{1b}[200~a\nb\u{1b}[201~")
        #expect(KeyMap.paste("") == nil)
    }
}

@Suite struct Placement {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let size = CGSize(width: 960, height: 580)
    @Test func leftDockOpensToTheRightCentredOnCapsule() {
        let dock = CGRect(x: 12, y: 250, width: 190, height: 400)
        let cap = CGRect(x: 22, y: 560, width: 170, height: 46)
        let f = TermPlacement.frame(edge: .left, dock: dock, capsule: cap, size: size, screen: screen)
        #expect(f.minX == dock.maxX + 10)
        #expect(f.midY == Swift.min(cap.midY, screen.maxY - 8 - size.height / 2))  // clamped at the top
        #expect(f.maxY <= screen.maxY - 8 && f.width == 960)
    }
    @Test func leftDockCentredWhenRoomy() {
        let dock = CGRect(x: 12, y: 250, width: 190, height: 400)
        let cap = CGRect(x: 22, y: 420, width: 170, height: 46)
        let f = TermPlacement.frame(edge: .left, dock: dock, capsule: cap, size: size, screen: screen)
        #expect(abs(f.midY - cap.midY) <= 1)
    }
    @Test func rightDockOpensToTheLeft() {
        let dock = CGRect(x: 1238, y: 250, width: 190, height: 400)
        let f = TermPlacement.frame(edge: .right, dock: dock, capsule: dock, size: size, screen: screen)
        #expect(f.maxX == dock.minX - 10)
    }
    @Test func topDockOpensBelowAndBottomAbove() {
        let top = CGRect(x: 300, y: 820, width: 840, height: 50)
        let cap = CGRect(x: 320, y: 826, width: 100, height: 38)
        let ft = TermPlacement.frame(edge: .top, dock: top, capsule: cap, size: size, screen: screen)
        #expect(ft.maxY == top.minY - 10)
        #expect(ft.minX == 8)                                    // centred on a left capsule, clamped
        let bottom = CGRect(x: 300, y: 12, width: 840, height: 50)
        let fb = TermPlacement.frame(edge: .bottom, dock: bottom, capsule: bottom, size: size, screen: screen)
        #expect(fb.minY == bottom.maxY + 10)
        #expect(abs(fb.midX - bottom.midX) <= 1)
    }
    @Test func shrinksOnSmallScreens() {
        let small = CGRect(x: 0, y: 0, width: 900, height: 500)
        let dock = CGRect(x: 12, y: 100, width: 190, height: 300)
        let f = TermPlacement.frame(edge: .left, dock: dock, capsule: dock, size: size, screen: small)
        #expect(f.maxX <= small.maxX - 8 && f.minY >= 8 && f.maxY <= small.maxY - 8)
    }
}

@Suite struct HideRules {
    @Test func toggleSwitchAndHide() {
        var l = TermPanelLogic()
        #expect(l.handle(.minimise) == .none)                    // nothing shown
        #expect(l.handle(.capsuleClicked("a")) == .show("a"))
        #expect(l.handle(.capsuleClicked("b")) == .show("b"))    // switch, one panel at a time
        #expect(l.handle(.capsuleClicked("b")) == .hide)         // same capsule again
        #expect(l.shown == nil)
        _ = l.handle(.capsuleClicked("a"))
        #expect(l.handle(.minimise) == .hide)
    }
    @Test func focusRules() {
        var l = TermPanelLogic(shown: "a")
        #expect(l.handle(.resignedKey(toDock: true)) == .none)   // clicking the dock keeps it
        #expect(l.shown == "a")
        #expect(l.handle(.resignedKey(toDock: false)) == .hide)  // clicked another app
        l = TermPanelLogic(shown: "a")
        #expect(l.handle(.clickOutside) == .hide)
        l = TermPanelLogic(shown: "a")
        #expect(l.handle(.sessionGone("b")) == .none)
        #expect(l.handle(.sessionGone("a")) == .hide)
    }
}

@Suite struct DockDragging {
    let vf = CGRect(x: 0, y: 25, width: 1440, height: 850)
    @Test func fractionRoundTripAndCentre() {
        let mid = DockPosition.origin(fraction: 0.5, length: 400, edge: .left, screen: vf)
        #expect(abs((mid + 200) - vf.midY) < 0.01)               // 0.5 = centred, as before
        for f in [0.0, 0.25, 1.0] {
            let o = DockPosition.origin(fraction: f, length: 400, edge: .left, screen: vf)
            #expect(abs(DockPosition.fraction(origin: o, length: 400, edge: .left, screen: vf) - f) < 1e-9)
        }
        #expect(DockPosition.origin(fraction: 0, length: 400, edge: .left, screen: vf) == vf.minY + 8)
        #expect(DockPosition.origin(fraction: 1, length: 400, edge: .left, screen: vf) == vf.maxY - 8 - 400)
        #expect(DockPosition.origin(fraction: 0, length: 600, edge: .top, screen: vf) == 8)
    }
    @Test func clamping() {
        #expect(DockPosition.origin(fraction: 7, length: 400, edge: .left, screen: vf) == vf.maxY - 8 - 400)
        #expect(DockPosition.origin(fraction: -1, length: 400, edge: .left, screen: vf) == vf.minY + 8)
        #expect(DockPosition.clamp(origin: -500, length: 400, edge: .right, screen: vf) == vf.minY + 8)
        #expect(DockPosition.clamp(origin: 5000, length: 600, edge: .bottom, screen: vf) == vf.maxX - 8 - 600)
        #expect(DockPosition.fraction(origin: 9999, length: 400, edge: .left, screen: vf) == 1)
        #expect(DockPosition.fraction(origin: 30, length: 2000, edge: .left, screen: vf) == 0.5)  // longer than the edge
    }
    @Test func snapping() {
        // pulled out across the screen to the right edge
        #expect(DockPosition.snapEdge(cursor: CGPoint(x: 1400, y: 400), screen: vf, current: .left) == .right)
        // dragged to the bottom, well away from the left edge
        #expect(DockPosition.snapEdge(cursor: CGPoint(x: 700, y: 60), screen: vf, current: .left) == .bottom)
        // sliding a left dock to its top corner does NOT flip it onto the top edge
        #expect(DockPosition.snapEdge(cursor: CGPoint(x: 40, y: 860), screen: vf, current: .left) == nil)
        // mid-screen: nothing
        #expect(DockPosition.snapEdge(cursor: CGPoint(x: 700, y: 400), screen: vf, current: .left) == nil)
        // a bottom dock dragged up to the top
        #expect(DockPosition.snapEdge(cursor: CGPoint(x: 700, y: 860), screen: vf, current: .bottom) == .top)
    }
}

@Suite struct TrackerAndScreen {
    @Test func trackerOrderMatchesStrip() {
        let now = 1_800_000_000_000.0
        let t = [TaskItem(id: "g-old", name: "old done", state: .green, updatedAt: now - 50 * 3_600_000),
                 TaskItem(id: "g", name: "done", state: .green, updatedAt: now - 1000),
                 TaskItem(id: "b", name: "blue", state: .blue, updatedAt: now - 5),
                 TaskItem(id: "r1", name: "red old", state: .red, updatedAt: now - 9000),
                 TaskItem(id: "r2", name: "red new", state: .red, updatedAt: now - 10),
                 TaskItem(id: "y", name: "yellow", state: .yellow, updatedAt: now)]
        #expect(trackerTasks(t, doneHours: 48, now: now).map(\.id) == ["r2", "r1", "y", "b", "g"])
        #expect(trackerTasks(t, doneHours: 72, now: now).map(\.id).last == "g-old")
    }
    @Test func screenNormalising() {
        #expect(normaliseScreen("a   \n❯ hi  \n   \n\n") == "a\n❯ hi")
        #expect(normaliseScreen("x\r\ny") == "x\ny")
    }
}
