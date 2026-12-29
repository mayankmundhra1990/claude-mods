import Foundation
import CoreGraphics

// Phase 2: the floating terminal beside the dock. Everything here is pure so it is unit tested.

public enum DockEdge: String, CaseIterable {
    case left, top, bottom, right
    public var title: String { rawValue.capitalized }
    public var vertical: Bool { self == .left || self == .right }
}

// MARK: - Keys → bytes written to the session

public enum KeyMap {
    /// macOS virtual key codes we translate specially.
    public enum Code {
        public static let returnKey: UInt16 = 36, enter: UInt16 = 76, tab: UInt16 = 48, delete: UInt16 = 51
        public static let escape: UInt16 = 53, forwardDelete: UInt16 = 117
        public static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
        public static let home: UInt16 = 115, end: UInt16 = 119, pageUp: UInt16 = 116, pageDown: UInt16 = 121
    }

    public struct Mods: OptionSet {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let shift = Mods(rawValue: 1), control = Mods(rawValue: 2)
        public static let option = Mods(rawValue: 4), command = Mods(rawValue: 8)
    }

    static let esc = "\u{1b}"

    /// Bytes for one key press, or nil when the key means nothing to a terminal (⌘ shortcuts are
    /// handled by the panel: ⌘V paste, ⌘C copy). `chars` is NSEvent.characters,
    /// `bare` is charactersIgnoringModifiers.
    public static func bytes(keyCode: UInt16, chars: String?, bare: String?, mods: Mods) -> String? {
        if mods.contains(.command) { return nil }
        switch keyCode {
        case Code.returnKey, Code.enter:
            // shift/option+Return = meta-Return, which Claude Code takes as "new line in the prompt"
            return mods.contains(.shift) || mods.contains(.option) ? esc + "\r" : "\r"
        case Code.tab: return mods.contains(.shift) ? esc + "[Z" : "\t"
        case Code.delete: return mods.contains(.option) ? esc + "\u{7f}" : "\u{7f}"
        case Code.escape: return esc
        case Code.forwardDelete: return esc + "[3~"
        case Code.up: return esc + "[A"
        case Code.down: return esc + "[B"
        case Code.right: return mods.contains(.option) ? esc + "f" : esc + "[C"
        case Code.left: return mods.contains(.option) ? esc + "b" : esc + "[D"
        case Code.home: return esc + "[H"
        case Code.end: return esc + "[F"
        case Code.pageUp: return esc + "[5~"
        case Code.pageDown: return esc + "[6~"
        default: break
        }
        if mods.contains(.control), let b = bare?.lowercased().unicodeScalars.first {
            switch b {
            case "a"..."z": return String(UnicodeScalar(UInt8(b.value - 96)))
            case "[": return esc
            case "\\": return "\u{1c}"
            case "]": return "\u{1d}"
            case " ", "@", "2": return "\u{0}"
            case "-", "_": return "\u{1f}"
            default: break
            }
        }
        guard let c = chars, !c.isEmpty else { return nil }
        // drop AppKit's private-use function-key characters (F-keys etc.)
        if c.unicodeScalars.contains(where: { (0xF700...0xF8FF).contains($0.value) }) { return nil }
        return c
    }

    /// Paste: single line goes in as typed; multi-line is wrapped in bracketed-paste markers so
    /// Claude Code keeps it as one prompt instead of submitting at each newline.
    public static func paste(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let t = text.replacingOccurrences(of: "\r\n", with: "\n")
        if !t.contains("\n") { return t }
        return esc + "[200~" + t + esc + "[201~"
    }
}

// MARK: - Placement

public enum TermPlacement {
    /// Frame for the terminal panel: beside the dock on its open side, centred on the clicked capsule,
    /// clamped inside the screen's visible frame (and shrunk if the screen is too small).
    public static func frame(edge: DockEdge, dock: CGRect, capsule: CGRect, size: CGSize,
                             screen: CGRect, gap: CGFloat = 10, margin: CGFloat = 8) -> CGRect {
        var w = size.width, h = size.height
        var x: CGFloat, y: CGFloat
        switch edge {
        case .left:
            x = dock.maxX + gap
            w = min(w, screen.maxX - margin - x)
            y = capsule.midY - h / 2
        case .right:
            w = min(w, dock.minX - gap - (screen.minX + margin))
            x = dock.minX - gap - w
            y = capsule.midY - h / 2
        case .top:
            h = min(h, dock.minY - gap - (screen.minY + margin))
            y = dock.minY - gap - h
            x = capsule.midX - w / 2
        case .bottom:
            y = dock.maxY + gap
            h = min(h, screen.maxY - margin - y)
            x = capsule.midX - w / 2
        }
        w = min(w, screen.width - 2 * margin)
        h = min(h, screen.height - 2 * margin)
        if edge.vertical {
            y = max(screen.minY + margin, min(y, screen.maxY - margin - h))
        } else {
            x = max(screen.minX + margin, min(x, screen.maxX - margin - w))
        }
        return CGRect(x: x, y: y, width: w, height: h).integral
    }
}

// MARK: - Show / hide rules

public enum TermEvent: Equatable {
    case capsuleClicked(String)
    case minimise
    /// the panel stopped being key; `toDock` when focus went to (or the click was on) the dock
    case resignedKey(toDock: Bool)
    /// a mouse click anywhere outside Agent Dock's own windows
    case clickOutside
    case sessionGone(String)
}

public enum TermAction: Equatable { case show(String), hide, none }

public struct TermPanelLogic {
    public private(set) var shown: String?
    public init(shown: String? = nil) { self.shown = shown }

    public mutating func handle(_ e: TermEvent) -> TermAction {
        switch e {
        case .capsuleClicked(let id):
            if shown == id { shown = nil; return .hide }   // same capsule again: toggle off
            shown = id; return .show(id)                    // first open, or switch sessions
        case .minimise:
            return hideIfShown()
        case .resignedKey(let toDock):
            return toDock ? .none : hideIfShown()
        case .clickOutside:
            return hideIfShown()
        case .sessionGone(let id):
            return shown == id ? hideIfShown() : .none
        }
    }
    private mutating func hideIfShown() -> TermAction {
        guard shown != nil else { return .none }
        shown = nil
        return .hide
    }
}

// MARK: - Tracker column (same order and done-expiry as the tracker strip)

public func trackerTasks(_ tasks: [TaskItem], doneHours: Double, now: Double) -> [TaskItem] {
    let order: [TaskColor: Int] = [.red: 0, .yellow: 1, .blue: 2, .green: 3]
    return tasks
        .filter { $0.state != .green || now - $0.updatedAt < doneHours * 3_600_000 }
        .enumerated()
        .sorted { a, b in
            let (oa, ob) = (order[a.element.state]!, order[b.element.state]!)
            if oa != ob { return oa < ob }
            if a.element.updatedAt != b.element.updatedAt { return a.element.updatedAt > b.element.updatedAt }
            return a.offset < b.offset
        }
        .map(\.element)
}

/// Mirror text: iTerm pads every row with spaces to the full width; trim trailing blanks per line
/// and trailing empty lines so the bottom (the prompt) sits at the bottom of the view.
public func normaliseScreen(_ raw: String) -> String {
    var lines = raw.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        .map { l -> String in
            var s = Substring(l)
            while let last = s.last, last == " " { s.removeLast() }
            return String(s)
        }
    while let last = lines.last, last.isEmpty { lines.removeLast() }
    return lines.joined(separator: "\n")
}

// MARK: - Dock position along its edge (dragging)

public enum DockPosition {
    /// The along-edge range a dock of `length` can occupy: y for left/right, x for top/bottom.
    static func span(_ edge: DockEdge, _ screen: CGRect, inset: CGFloat) -> (lo: CGFloat, hi: CGFloat) {
        edge.vertical ? (screen.minY + inset, screen.maxY - inset) : (screen.minX + inset, screen.maxX - inset)
    }

    /// Origin coordinate along the edge for a saved fraction (0 = bottom/left end, 1 = top/right end,
    /// 0.5 = centred). Out-of-range fractions are clamped, so the dock always stays on screen.
    public static func origin(fraction f: Double, length: CGFloat, edge: DockEdge, screen: CGRect, inset: CGFloat = 8) -> CGFloat {
        let (lo, hi) = span(edge, screen, inset: inset)
        let room = max(0, hi - lo - length)
        return lo + room * CGFloat(min(1, max(0, f)))
    }

    /// Inverse of `origin`: where a dragged dock sits, as a 0–1 fraction (0.5 if it fills the edge).
    public static func fraction(origin: CGFloat, length: CGFloat, edge: DockEdge, screen: CGRect, inset: CGFloat = 8) -> Double {
        let (lo, hi) = span(edge, screen, inset: inset)
        let room = hi - lo - length
        guard room > 0.5 else { return 0.5 }
        return Double(min(1, max(0, (origin - lo) / room)))
    }

    /// Clamp a dragged origin to the screen.
    public static func clamp(origin: CGFloat, length: CGFloat, edge: DockEdge, screen: CGRect, inset: CGFloat = 8) -> CGFloat {
        let (lo, hi) = span(edge, screen, inset: inset)
        return max(lo, min(origin, max(lo, hi - length)))
    }

    /// While dragging: if the cursor gets within `threshold` of a *different* screen edge, snap there.
    /// The cursor must also have been pulled at least `leave` away from the current edge, so sliding a
    /// left dock up to the top corner does not flip it onto the top edge. The nearest edge wins.
    public static func snapEdge(cursor p: CGPoint, screen s: CGRect, current: DockEdge,
                                threshold: CGFloat = 60, leave: CGFloat = 200) -> DockEdge? {
        let d: [(DockEdge, CGFloat)] = [(.left, p.x - s.minX), (.right, s.maxX - p.x),
                                        (.bottom, p.y - s.minY), (.top, s.maxY - p.y)]
        guard let fromCurrent = d.first(where: { $0.0 == current })?.1, fromCurrent >= leave else { return nil }
        return d.filter { $0.0 != current && $0.1 <= threshold }.min { $0.1 < $1.1 }?.0
    }
}
