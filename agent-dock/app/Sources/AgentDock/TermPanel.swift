import AppKit
import DockCore

private func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
}

enum TermTheme {
    // The panel's chrome (title bar, tracker column) is Liquid Glass with these dims over it; the
    // terminal itself stays almost opaque so the mirrored text reads like a terminal.
    static let bg = rgb(21, 23, 28, 0.93)      // #15171c
    static let bar = rgb(22, 24, 30, 0.50)     // over glass (was solid #1d2027)
    static let line = rgb(255, 255, 255, 0.09)
    static let trackerBg = rgb(16, 18, 22, 0.55)   // over glass (was solid #121418)
    static let text = rgb(216, 219, 225)       // #d8dbe1
    static let dim = rgb(138, 144, 156)
    static let title = rgb(241, 242, 244)
    static let mono = NSFont(name: "Monaco", size: 12) ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
    static let trackerFont = NSFont(name: "Monaco", size: 12) ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
    static let detailFont = NSFont(name: "Monaco", size: 11) ?? .monospacedSystemFont(ofSize: 11, weight: .regular)
    static func dot(_ c: TaskColor) -> NSColor {
        switch c {
        case .red: return rgb(255, 90, 95)
        case .yellow: return rgb(231, 211, 90)
        case .blue: return rgb(76, 141, 255)
        case .green: return rgb(52, 199, 123)
        }
    }
    static func pill(_ s: DockState) -> (String, NSColor, NSColor) {
        switch s {
        case .needsYou: return ("needs you", rgb(255, 90, 95, 0.18), rgb(255, 179, 181))
        case .working: return ("working", rgb(76, 141, 255, 0.18), rgb(170, 200, 255))
        case .waiting: return ("waiting", rgb(231, 211, 90, 0.16), rgb(240, 226, 150))
        case .stuck: return ("stuck", rgb(245, 177, 61, 0.18), rgb(250, 210, 140))
        case .justFinished: return ("just finished", rgb(52, 199, 123, 0.18), rgb(150, 230, 185))
        case .idle: return ("idle", rgb(255, 255, 255, 0.08), rgb(190, 194, 202))
        }
    }
}

/// Non-activating, but it CAN become key: it takes typing without activating Agent Dock or
/// switching Spaces, and floats over full-screen apps.
final class TermPanel: NSPanel {
    var onResignKey: (() -> Void)?
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 960, height: 580),
                   styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(b)?.isHidden = true }
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = .clear        // the content view draws glass + dims
        isOpaque = false
        minSize = NSSize(width: 520, height: 300)
        animationBehavior = .utilityWindow
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func resignKey() { super.resignKey(); onResignKey?() }
}

/// The mirrored screen. Selectable (⌘C copies), never editable: every key goes to the session.
final class MirrorTextView: NSTextView {
    var onKey: ((NSEvent) -> Void)?
    var onPaste: (() -> Void)?
    var onMinimise: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { onKey?(event) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown,
              event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v": onPaste?(); return true
        case "c": copy(nil); return true
        case "a": selectAll(nil); return true
        case "w", "m": onMinimise?(); return true
        default: return true    // swallow other ⌘ keys rather than beep or act on the hidden app
        }
    }
    // keep AppKit from treating Esc/Tab/arrows as text-system commands
    override func doCommand(by selector: Selector) {}
    override func insertText(_ string: Any, replacementRange: NSRange) {}
}

/// Read-only tracker column: coloured dots and names; click a row to expand its detail.
final class TrackerView: NSView {
    override var isFlipped: Bool { true }
    var tasks: [TaskItem] = [] { didSet { if oldValue != tasks { relayout() } } }
    private var expanded = Set<String>()
    private var rows: [(id: String, rect: CGRect)] = []
    var contentHeight: CGFloat = 0

    func relayout() {
        let w = max(100, bounds.width)
        var y: CGFloat = 12 + 22
        rows = []
        for t in tasks {
            let nameH: CGFloat = 18
            var h = nameH
            if expanded.contains(t.id), !t.detail.isEmpty {
                h += detailRect(t.detail, width: w - 36).height + 6
            }
            rows.append((t.id, CGRect(x: 0, y: y, width: w, height: h)))
            y += h + 2
        }
        contentHeight = y + 12
        setFrameSize(NSSize(width: w, height: max(contentHeight, superview?.bounds.height ?? 0)))
        needsDisplay = true
    }

    private func detailRect(_ s: String, width: CGFloat) -> CGRect {
        (s as NSString).boundingRect(with: NSSize(width: width, height: 10_000),
                                     options: [.usesLineFragmentOrigin, .usesFontLeading],
                                     attributes: [.font: TermTheme.detailFont])
    }

    override func draw(_ dirty: NSRect) {
        let counts: [(TaskColor, Int)] = [TaskColor.red, .yellow, .blue, .green].map { c in (c, tasks.filter { $0.state == c }.count) }
        let head = NSMutableAttributedString(string: "Tracker ", attributes: [.font: NSFont(name: "Monaco-Bold", size: 12) ?? TermTheme.trackerFont, .foregroundColor: NSColor.white])
        for (c, n) in counts where n > 0 {
            head.append(NSAttributedString(string: "\(n) ", attributes: [.font: TermTheme.trackerFont, .foregroundColor: TermTheme.dot(c)]))
        }
        head.draw(at: NSPoint(x: 12, y: 12))
        if tasks.isEmpty {
            NSAttributedString(string: "no tasks", attributes: [.font: TermTheme.detailFont, .foregroundColor: TermTheme.dim])
                .draw(at: NSPoint(x: 12, y: 36))
        }
        for (t, r) in zip(tasks, rows) {
            let open = expanded.contains(t.id)
            NSAttributedString(string: "●", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: TermTheme.dot(t.state)])
                .draw(at: NSPoint(x: 12, y: r.rect.minY + 2))
            let nameAttrs: [NSAttributedString.Key: Any] = [.font: open ? (NSFont(name: "Monaco-Bold", size: 12) ?? TermTheme.trackerFont) : TermTheme.trackerFont,
                                                            .foregroundColor: TermTheme.text]
            let marker = t.detail.isEmpty ? "" : (open ? " ▾" : " ▸")
            let name = NSAttributedString(string: t.name + marker, attributes: nameAttrs)
            name.draw(with: CGRect(x: 26, y: r.rect.minY, width: r.rect.width - 34, height: 16),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            if open, !t.detail.isEmpty {
                let dr = CGRect(x: 28, y: r.rect.minY + 18, width: r.rect.width - 36, height: r.rect.height - 18)
                (t.detail as NSString).draw(with: dr, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                           attributes: [.font: TermTheme.detailFont, .foregroundColor: TermTheme.dim])
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let hit = rows.first(where: { $0.rect.contains(p) }) else { return }
        if expanded.contains(hit.id) { expanded.remove(hit.id) } else { expanded.insert(hit.id) }
        relayout()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Title bar: name, state pill, cwd, "Open in iTerm", "— Minimise". Dragging it moves the panel.
final class TermBar: NSView {
    let name = NSTextField(labelWithString: "")
    let pill = NSTextField(labelWithString: "")
    let path = NSTextField(labelWithString: "")
    let openButton = NSButton(title: "Open in iTerm", target: nil, action: nil)
    let minButton = NSButton(title: "— Minimise", target: nil, action: nil)
    private let accent = CALayer()     // the agent's chat colour

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = TermTheme.bar.cgColor
        layer?.addSublayer(accent)
        name.font = .systemFont(ofSize: 12.5, weight: .semibold); name.textColor = TermTheme.title
        pill.font = .systemFont(ofSize: 11); pill.wantsLayer = true; pill.layer?.cornerRadius = 8
        pill.alignment = .center
        path.font = .systemFont(ofSize: 12.5); path.textColor = rgb(201, 204, 211); path.lineBreakMode = .byTruncatingMiddle
        for (b, bg) in [(openButton, rgb(255, 255, 255, 0.07)), (minButton, rgb(255, 255, 255, 0.12))] {
            b.isBordered = false; b.wantsLayer = true; b.layer?.cornerRadius = 7; b.layer?.backgroundColor = bg.cgColor
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: rgb(214, 217, 223)])
        }
        for v in [name, pill, path, openButton, minButton] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(name n: String, state: DockState, cwd: String?, color: AgentColor?) {
        accent.backgroundColor = Palette.agent(color)
        name.stringValue = n
        let (t, bg, fg) = TermTheme.pill(state)
        pill.stringValue = t; pill.textColor = fg; pill.layer?.backgroundColor = bg.cgColor
        path.stringValue = cwd.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        name.sizeToFit()
        accent.frame = CGRect(x: 0, y: 0, width: 4, height: h)
        name.frame.origin = CGPoint(x: 14, y: (h - name.frame.height) / 2)
        let pw = ceil((pill.stringValue as NSString).size(withAttributes: [.font: pill.font!]).width) + 16
        pill.frame = CGRect(x: name.frame.maxX + 10, y: (h - 16) / 2, width: pw, height: 16)
        let bh: CGFloat = 22
        minButton.frame = CGRect(x: bounds.width - 12 - 92, y: (h - bh) / 2, width: 92, height: bh)
        openButton.frame = CGRect(x: minButton.frame.minX - 8 - 104, y: (h - bh) / 2, width: 104, height: bh)
        path.frame = CGRect(x: pill.frame.maxX + 10, y: (h - 17) / 2, width: max(0, openButton.frame.minX - pill.frame.maxX - 20), height: 17)
    }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class TermRoot: NSView {
    private let glass = GlassBackdrop(look: .regular)
    let bar = TermBar()
    let termScroll = NSScrollView()
    let mirror: MirrorTextView
    let trackerScroll = NSScrollView()
    let tracker = TrackerView()
    let status = NSTextField(labelWithString: "")
    static let barHeight: CGFloat = 34
    static let trackerWidth: CGFloat = 236

    override init(frame: NSRect) {
        let tv = MirrorTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        mirror = tv
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .clear
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.drawsBackground = true
        tv.backgroundColor = TermTheme.bg
        tv.font = TermTheme.mono
        tv.textColor = TermTheme.text
        tv.textContainerInset = NSSize(width: 12, height: 10)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.autoresizingMask = []
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: 100_000, height: CGFloat.greatestFiniteMagnitude)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.selectedTextAttributes = [.backgroundColor: rgb(76, 141, 255, 0.35)]
        tv.insertionPointColor = .clear
        termScroll.documentView = tv
        termScroll.hasVerticalScroller = true
        termScroll.hasHorizontalScroller = true
        termScroll.autohidesScrollers = true
        termScroll.drawsBackground = false     // the text view paints the (translucent) terminal colour once
        termScroll.scrollerStyle = .overlay
        trackerScroll.documentView = tracker
        trackerScroll.hasVerticalScroller = true
        trackerScroll.autohidesScrollers = true
        trackerScroll.drawsBackground = false
        trackerScroll.wantsLayer = true
        trackerScroll.layer?.backgroundColor = TermTheme.trackerBg.cgColor
        trackerScroll.scrollerStyle = .overlay
        status.font = .systemFont(ofSize: 11.5); status.textColor = rgb(255, 179, 181); status.isHidden = true
        status.wantsLayer = true; status.layer?.backgroundColor = rgb(40, 22, 24).cgColor
        for v in [glass, termScroll, trackerScroll, bar, status] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let b = bounds
        glass.frame = b
        glass.setShape(radius: 0, flush: nil)      // the window's own corners clip it
        bar.frame = CGRect(x: 0, y: 0, width: b.width, height: Self.barHeight)
        let tw = min(Self.trackerWidth, b.width * 0.4)
        let bodyY = Self.barHeight + 1
        termScroll.frame = CGRect(x: 0, y: bodyY, width: b.width - tw - 1, height: b.height - bodyY)
        trackerScroll.frame = CGRect(x: b.width - tw, y: bodyY, width: tw, height: b.height - bodyY)
        tracker.setFrameSize(NSSize(width: tw, height: tracker.frame.height))
        tracker.relayout()
        status.frame = CGRect(x: 0, y: b.height - 22, width: b.width - tw - 1, height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        TermTheme.line.setFill()
        CGRect(x: 0, y: Self.barHeight, width: bounds.width, height: 1).fill()
        CGRect(x: bounds.width - min(Self.trackerWidth, bounds.width * 0.4) - 1, y: Self.barHeight, width: 1, height: bounds.height).fill()
    }
}

/// Owns the floating terminal: shows one session at a time, mirrors its iTerm screen every 250 ms
/// while visible (nothing polls while hidden) and forwards the user's keystrokes to it.
final class TermController: NSObject, NSWindowDelegate {
    let panel = TermPanel()
    private let root = TermRoot(frame: NSRect(x: 0, y: 0, width: 960, height: 580))
    private let bridge = ITermBridge()
    private(set) var session: SessionInfo?
    private var location: ITermBridge.Location?
    private var timer: Timer?
    private var lastText: String?
    private var pending = ""
    private var flushScheduled = false
    private var pendingText: String?          // screen update held back while the user has a selection
    private var pacer = MirrorPacer()
    private var shownHeader: Header?          // what the title bar currently shows
    private struct Header: Equatable { var name: String; var state: DockState; var cwd: String?; var color: AgentColor? }
    var onMinimise: (() -> Void)?
    var onOpenInITerm: ((SessionInfo) -> Void)?
    var onResignKey: (() -> Void)?
    private var resizeSaveWork: DispatchWorkItem?

    static let sizeKey = "termSize"

    override init() {
        super.init()
        panel.contentView = root
        panel.delegate = self
        panel.onResignKey = { [weak self] in self?.onResignKey?() }
        root.bar.minButton.target = self; root.bar.minButton.action = #selector(minimise)
        root.bar.openButton.target = self; root.bar.openButton.action = #selector(openInITerm)
        root.mirror.onKey = { [weak self] e in self?.key(e) }
        root.mirror.onPaste = { [weak self] in self?.paste() }
        root.mirror.onMinimise = { [weak self] in self?.minimise() }
    }

    var isVisible: Bool { panel.isVisible }

    /// Default ~100×34 Monaco 12 cells plus the tracker column; the user's last size wins.
    var preferredSize: CGSize {
        if let s = UserDefaults.standard.string(forKey: Self.sizeKey) {
            let v = NSSizeFromString(s); if v.width >= 520, v.height >= 300 { return v }
        }
        let cw = ("M" as NSString).size(withAttributes: [.font: TermTheme.mono]).width
        let lh = NSLayoutManager().defaultLineHeight(for: TermTheme.mono)
        return CGSize(width: ceil(cw * 100 + 24 + TermRoot.trackerWidth + 1 + 14),
                      height: ceil(lh * 34 + 20 + TermRoot.barHeight + 1))
    }

    func show(_ s: SessionInfo, frame: CGRect) {
        let switching = session?.id != s.id
        session = s
        if switching { location = nil; lastText = nil; pendingText = nil; pending = ""; root.mirror.string = "" }
        pacer.wake()
        update(s)
        panel.setFrame(frame, display: true)
        if takesKey {
            panel.makeKeyAndOrderFront(nil)    // key without activating Agent Dock: no Space switch
            panel.makeFirstResponder(root.mirror)
        } else {
            panel.orderFrontRegardless()
        }
        poll()
        startPolling()
    }

    func update(_ s: SessionInfo) {
        guard s.id == session?.id else { return }
        session = s
        // called every second while open: only touch the title bar when it would read differently
        let h = Header(name: s.name, state: s.eval.state, cwd: s.cwd, color: s.color)
        if h != shownHeader {
            shownHeader = h
            root.bar.set(name: h.name, state: h.state, cwd: h.cwd, color: h.color)
        }
        root.tracker.tasks = trackerTasks(s.tasks, doneHours: s.doneHours, now: Date().timeIntervalSince1970 * 1000)
    }

    func hide() {
        stopPolling()
        flush()
        panel.orderOut(nil)
    }

    private func startPolling() {
        stopPolling()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.pacer.tick() else { return }
            self.poll()
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func stopPolling() { timer?.invalidate(); timer = nil }

    private func setStatus(_ s: String?) {
        root.status.stringValue = s.map { "  " + $0 } ?? ""
        root.status.isHidden = s == nil
    }

    private func resolve() -> ITermBridge.Location? {
        if let l = location { return l }
        guard let s = session else { return nil }
        guard let pane = s.claudePane else {
            setStatus("No iTerm pane is known for this session yet."); return nil
        }
        switch bridge.locate(pane) {
        case .success(let l): location = l; setStatus(nil); return l
        case .failure(.notAuthorized): setStatus("Agent Dock may not control iTerm: allow it in System Settings › Privacy & Security › Automation.")
        case .failure(.missing): setStatus("This session's iTerm pane is not open.")
        case .failure(.other(let m)): setStatus("iTerm: \(m)")
        }
        return nil
    }

    private func poll() {
        guard panel.isVisible else { return }
        guard let l = resolve() else { pacer.failed(); return }
        switch bridge.read(l) {
        case .success(let screen):
            let text = normaliseScreen(screen.text)
            pacer.read(changed: text != lastText)
            render(text)
        case .failure(.missing): location = nil      // tab moved or closed: locate again next tick
        case .failure(let f): setStatus("iTerm: \(f)"); pacer.failed()
        }
    }

    private func render(_ text: String) {
        let tv = root.mirror
        if tv.selectedRange().length > 0 { pendingText = text; return }   // don't wipe a selection mid-copy
        guard text != lastText else { return }
        lastText = text
        let clip = root.termScroll.contentView
        let atBottom = clip.bounds.maxY >= tv.frame.height - 24
        tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: TermTheme.mono, .foregroundColor: TermTheme.text]))
        tv.sizeToFit()
        if atBottom || pendingText != nil { tv.scrollToEndOfDocument(nil) }
        pendingText = nil
    }

    // MARK: input — only the user's own keystrokes are ever sent

    private func key(_ e: NSEvent) {
        if root.mirror.selectedRange().length > 0 { root.mirror.setSelectedRange(NSRange(location: 0, length: 0)) }
        pacer.wake()
        var m: KeyMap.Mods = []
        let f = e.modifierFlags
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.control) { m.insert(.control) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.command) { m.insert(.command) }
        guard let b = KeyMap.bytes(keyCode: e.keyCode, chars: e.characters, bare: e.charactersIgnoringModifiers, mods: m) else { return }
        send(b)
    }

    private func paste() {
        guard let t = NSPasteboard.general.string(forType: .string), let b = KeyMap.paste(t) else { return }
        pacer.wake()
        send(b)
    }

    /// Fast typing is batched: keys arriving before the next run-loop turn go in one write.
    private func send(_ s: String) {
        pending += s
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.async { [weak self] in self?.flush() }
    }

    private func flush() {
        flushScheduled = false
        guard !pending.isEmpty else { return }
        let text = pending
        pending = ""
        guard let l = resolve() else { NSSound.beep(); return }
        if case .failure(.missing) = bridge.write(l, text) {
            location = nil
            if let l2 = resolve() { _ = bridge.write(l2, text) }
        }
        // show the echo quickly instead of waiting for the next tick
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.poll() }
    }

    /// Test hook (AGENT_DOCK_PASSIVE): open without taking the keyboard, so a screenshot run never
    /// steals focus from whatever the user is typing in, and show `sample` as the mirrored screen.
    var takesKey = true
    func showSample(_ sample: String) { render(sample) }

    /// Test hook: real keyDown NSEvents delivered to the mirror view, exactly as typing would.
    func typeForTest(_ text: String) {
        func ev(_ chars: String, _ code: UInt16) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: panel.windowNumber, context: nil, characters: chars,
                             charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
        }
        for ch in text { if let e = ev(String(ch), 0) { root.mirror.keyDown(with: e) } }
        if let e = ev("\r", KeyMap.Code.returnKey) { root.mirror.keyDown(with: e) }
    }

    @objc private func minimise() { onMinimise?() }
    @objc private func openInITerm() { if let s = session { onOpenInITerm?(s) } }

    func windowDidEndLiveResize(_ n: Notification) {
        resizeSaveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.panel.isVisible else { return }
            UserDefaults.standard.set(NSStringFromSize(self.panel.frame.size), forKey: Self.sizeKey)
        }
        resizeSaveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
}
