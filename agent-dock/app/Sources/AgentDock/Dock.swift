import AppKit
import QuartzCore
import ServiceManagement
import DockCore

typealias Edge = DockEdge

/// How much of what is behind the dock stays visible.
enum GlassMode: String, CaseIterable {
    case seeThrough, frosted
    var title: String { self == .seeThrough ? "See-through" : "Frosted" }
}

/// UserDefaults-backed settings (domain: ai.agentropic.agentdock).
final class Settings {
    private let d = UserDefaults.standard
    var edge: Edge {
        get { Edge(rawValue: d.string(forKey: "edge") ?? "") ?? .left }
        set { d.set(newValue.rawValue, forKey: "edge") }
    }
    var compact: Bool {
        get { d.bool(forKey: "compact") }
        set { d.set(newValue, forKey: "compact") }
    }
    /// Where the dock sits along `edge`, 0–1 (0.5 = centred, the default).
    func position(_ edge: Edge) -> Double { d.object(forKey: "pos.\(edge.rawValue)") as? Double ?? 0.5 }
    func setPosition(_ f: Double?, _ edge: Edge) {
        if let f { d.set(f, forKey: "pos.\(edge.rawValue)") } else { d.removeObject(forKey: "pos.\(edge.rawValue)") }
    }
    /// The display the dock was last put on (CGDirectDisplayID), nil until the user moves it.
    var display: CGDirectDisplayID? {
        get { (d.object(forKey: "display") as? NSNumber)?.uint32Value }
        set { if let v = newValue { d.set(NSNumber(value: v), forKey: "display") } else { d.removeObject(forKey: "display") } }
    }
    var glass: GlassMode {
        get { GlassMode(rawValue: d.string(forKey: "glass") ?? "") ?? .seeThrough }
        set { d.set(newValue.rawValue, forKey: "glass") }
    }
    var redFirst: Bool {
        get { d.object(forKey: "redFirst") as? Bool ?? true }
        set { d.set(newValue, forKey: "redFirst") }
    }
}

/// Borderless, non-activating, on every Space and over full-screen apps.
final class DockPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isMovable = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Glass background + capsules. Non-flipped (y up), matching CALayer defaults.
///
/// Two looks (Settings.glass):
///  - seeThrough: the body is a faint dim with a glass rim and no blur at all, so text behind the
///    dock stays readable; each capsule is drawn as coloured glass (CapsuleLayer.glassy), also
///    without blur, so text shows through the capsules too.
///  - frosted: the whole body is one Liquid Glass sheet (both public glass styles blur text behind
///    them beyond reading, which is why this is not the default).
final class DockView: NSView {
    weak var controller: DockController?
    private var frost: GlassBackdrop?            // frosted look only
    let chrome = CAShapeLayer()                  // dim fill + hairline
    private let rim = CAGradientLayer()          // specular edge: bright top-left, soft bottom-right
    private let rimMask = CAShapeLayer()
    let capsHost = CALayer()
    var capsules: [CapsuleLayer] = []
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .clear
        let overlay = NSView(frame: bounds)
        overlay.wantsLayer = true
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        chrome.lineWidth = 1
        rim.startPoint = CGPoint(x: 0, y: 1); rim.endPoint = CGPoint(x: 1, y: 0)
        rim.colors = [CGColor(gray: 1, alpha: 0.55), CGColor(gray: 1, alpha: 0.10), CGColor(gray: 1, alpha: 0.30)]
        rim.locations = [0, 0.5, 1]
        rimMask.fillColor = nil
        rimMask.strokeColor = CGColor.white
        rimMask.lineWidth = 1
        rim.mask = rimMask
        let none: [String: CAAction] = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(),
                                        "fillColor": NSNull(), "strokeColor": NSNull(), "hidden": NSNull()]
        for l in [chrome, rim, rimMask, capsHost] as [CALayer] { l.actions = none }
        overlay.layer?.addSublayer(chrome)
        overlay.layer?.addSublayer(rim)
        overlay.layer?.addSublayer(capsHost)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    func applyShape(radius: CGFloat, flushEdge: Edge?, glass: GlassMode) {
        let b = bounds
        let line = GlassBackdrop.path(b.insetBy(dx: 0.5, dy: 0.5), radius: radius, flush: flushEdge)
        chrome.frame = b
        chrome.path = line
        rim.frame = b
        rimMask.frame = b
        rimMask.path = line
        capsHost.frame = b
        switch glass {
        case .seeThrough:
            frost?.removeFromSuperview(); frost = nil
            chrome.fillColor = Palette.clearDim
            chrome.strokeColor = Palette.rgba(0, 0, 0, 0.28)     // keeps the edge visible on white pages
            rim.isHidden = false
        case .frosted:
            let f = frost ?? GlassBackdrop(look: .clear)
            if frost == nil { addSubview(f, positioned: .below, relativeTo: nil); frost = f }
            f.frame = b
            f.setShape(radius: radius, flush: flushEdge)
            chrome.fillColor = Palette.frostDim
            chrome.strokeColor = Palette.glassLine
            rim.isHidden = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }
    override func mouseEntered(with event: NSEvent) { controller?.hover(true) }
    override func mouseExited(with event: NSEvent) { controller?.hover(false) }

    func capsule(at p: NSPoint) -> CapsuleLayer? {
        capsules.first { $0.frame.insetBy(dx: -2, dy: -2).contains(p) }
    }
    /// A press that moves less than 4 px is a click (on a capsule: open it). More than that drags the
    /// whole dock along its edge, from the background or from a capsule.
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.control) { controller?.showMenu(event, in: self); return }
        guard let win = window, let controller else { return }
        let start = NSEvent.mouseLocation
        var dragging = false
        while let e = win.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let now = NSEvent.mouseLocation
            if e.type == .leftMouseUp {
                if dragging { controller.endDrag() }
                else if let c = capsule(at: p) { c.flash(); controller.clicked(c) }
                return
            }
            if !dragging, hypot(now.x - start.x, now.y - start.y) >= 4 {
                dragging = true
                controller.beginDrag()
            }
            if dragging { controller.drag(by: CGPoint(x: now.x - start.x, y: now.y - start.y), cursor: now) }
        }
    }
    override func rightMouseDown(with event: NSEvent) { controller?.showMenu(event, in: self) }
}

final class DockController: NSObject, NSMenuDelegate {
    let settings = Settings()
    let store: TaskPanelStore
    let iterm = ITerm()
    private let panel = DockPanel()
    private let view = DockView()
    private var sessions: [SessionInfo] = []
    private var models: [CapsuleModel] = []
    private var timer: Timer?
    private var dirSource: DispatchSourceFileSystemObject?
    private var snapshot: ITermSnapshot?
    private var lastSnapshotAt: Date = .distantPast
    private var snapshotInFlight = false
    private var automationDenied = false
    private var snapshotPacer = SnapshotPacer()
    private var lastClickError: String?
    private var hovering = false
    private var expanded = false
    private var collapseWork: DispatchWorkItem?
    private var screenID: CGDirectDisplayID?
    private var lastLayoutKey = ""
    private let term = TermController()
    private var termLogic = TermPanelLogic()
    private var outsideMonitor: Any?
    private var dragStartOrigin: CGPoint = .zero
    private var dragOffset: CGPoint = .zero      // mouse offset that the current drag started from

    init(dir: URL) {
        store = TaskPanelStore(dir: dir, registryURL: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude-sessions-registry.json"))
        super.init()
        // AGENT_DOCK_PROJECTS: test hook, a stand-in for ~/.claude/projects (where chat colours are read)
        let projects = ProcessInfo.processInfo.environment["AGENT_DOCK_PROJECTS"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        store.colors = AgentColorCache(projectsDir: projects)
        store.onColorChange = { [weak self] in self?.refresh() }
        view.controller = self
        panel.contentView = view
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // first launch: the display under the mouse; afterwards the one the dock was last put on
        screenID = dockDisplay(saved: settings.display, current: Self.displayID(Self.screenUnderMouse()),
                               connected: Self.connectedDisplays, main: Self.displayID(NSScreen.main))
        term.onMinimise = { [weak self] in self?.termEvent(.minimise) }
        term.onResignKey = { [weak self] in
            guard let self else { return }
            let toDock = NSMouseInRect(NSEvent.mouseLocation, self.panel.frame, false)
            self.termEvent(.resignedKey(toDock: toDock))
        }
        term.onOpenInITerm = { [weak self] s in
            guard let self else { return }
            self.termEvent(.minimise)
            self.openInITerm(s)
        }
    }

    let debugLog = ProcessInfo.processInfo.environment["AGENT_DOCK_DEBUG"] != nil

    /// Test hooks (environment, never set in normal use):
    ///   AGENT_DOCK_OPEN=<session id>   open that session's terminal 1.5 s after launch
    ///   AGENT_DOCK_PASSIVE=<file>      open it without taking keyboard focus and show <file>'s text
    ///                                  as the mirrored screen (for screenshots)
    ///   AGENT_DOCK_TYPE=<text>         then feed <text> + Return through the panel's own key handler
    ///                                  (real NSEvents into the mirror view, no system-wide key events)
    private func runTestHooks() {
        let env = ProcessInfo.processInfo.environment
        guard let id = env["AGENT_DOCK_OPEN"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            let sample = env["AGENT_DOCK_PASSIVE"]
            if sample != nil { self.term.takesKey = false }
            self.termEvent(.capsuleClicked(id))
            if let sample, let text = try? String(contentsOfFile: sample, encoding: .utf8) { self.term.showSample(text) }
            NSLog("AgentDock test: panel visible=\(self.term.panel.isVisible) key=\(self.term.panel.isKeyWindow) frame=\(self.term.panel.frame)")
            guard let text = env["AGENT_DOCK_TYPE"] else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.term.typeForTest(text)
                NSLog("AgentDock test: typed \(text.count) chars + Return")
            }
        }
    }

    func start() {
        defer { runTestHooks() }
        watchDir()
        refresh()
        panel.orderFrontRegardless()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: data

    /// Refresh as soon as anything in the folder changes. If the folder itself is replaced (or did
    /// not exist yet at launch) the watch is dropped and `tick` arms it again.
    private func watchDir() {
        guard dirSource == nil else { return }
        let fd = open(store.dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            if !src.data.intersection([.rename, .delete]).isEmpty {
                src.cancel()
                if self.dirSource === src { self.dirSource = nil }
            }
            self.snapshotPacer.wake()      // a session may have started or stopped
            self.refresh()
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        dirSource = src
    }

    private func tick() {
        if dirSource == nil { watchDir() }
        pollITermIfDue()
        refresh()
    }

    /// iTerm is only queried when some session needs it: a strip-only (hook-less) session, whose
    /// liveness and Claude pane come from iTerm. Sessions with status files carry their own pane id
    /// and pid, so with hooks everywhere the Automation prompt waits until the first click.
    private var needsITerm: Bool { sessions.contains { $0.status == nil } || snapshot == nil && hasStripFiles }
    private var hasStripFiles: Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: store.dir.path)) ?? []).contains { $0.hasSuffix(".pane") }
    }

    private func pollITermIfDue() {
        guard !snapshotInFlight, needsITerm else { return }
        guard iterm.isRunning else { snapshot = ITermSnapshot(sessions: [], names: [:]); return }
        let every: TimeInterval = automationDenied ? 60 : snapshotPacer.interval
        guard Date().timeIntervalSince(lastSnapshotAt) >= every else { return }
        snapshotInFlight = true
        lastSnapshotAt = Date()
        iterm.snapshot { [weak self] r in
            guard let self else { return }
            self.snapshotInFlight = false
            switch r {
            case .success(let s):
                self.snapshotPacer.note(changed: s != self.snapshot)
                self.snapshot = s; self.automationDenied = false
            case .failure(.notAuthorized): self.snapshot = nil; self.automationDenied = true
            case .failure: self.snapshot = nil; self.snapshotPacer.wake()
            }
            self.refresh()
        }
    }

    func refresh() {
        let now = Date().timeIntervalSince1970 * 1000
        let found = TaskPanelStore.order(store.scan(now: now, iterm: snapshot), redFirst: settings.redFirst)
        sessions = found
        var ms = found.map { CapsuleModel(id: $0.id, name: $0.name, sub: $0.eval.sub, state: $0.eval.state, badge: $0.eval.badge, color: $0.color) }
        if ms.isEmpty {
            ms = [CapsuleModel(id: "", name: "No agents", sub: "nothing running", state: .idle, badge: 0)]
        }
        if ms != models {
            models = ms
            layout()
        }
        if let shown = termLogic.shown {
            if let s = found.first(where: { $0.id == shown }) { term.update(s) }
            else { termEvent(.sessionGone(shown)) }
        }
    }

    // MARK: layout

    /// Displays were added, removed or rearranged: stay on the dock's own display (see `dockDisplay`).
    @objc private func screensChanged() {
        screenID = dockDisplay(saved: settings.display, current: screenID,
                               connected: Self.connectedDisplays, main: Self.displayID(NSScreen.main))
        layout(force: true)
    }

    static func displayID(_ s: NSScreen?) -> CGDirectDisplayID? {
        s?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
    static var connectedDisplays: [CGDirectDisplayID] { NSScreen.screens.compactMap { displayID($0) } }
    static func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    /// The user put the dock on this display (menu, or dragged it there): remember it.
    private func adopt(_ s: NSScreen?) {
        guard let id = Self.displayID(s) else { return }
        screenID = id
        settings.display = id
    }

    private var screen: NSScreen? {
        NSScreen.screens.first { Self.displayID($0) == screenID } ?? NSScreen.main ?? NSScreen.screens.first
    }

    func layout(force: Bool = false) {
        guard let scr = screen else { return }
        let edge = settings.edge
        let rail = settings.compact && !expanded
        let flush = settings.compact     // compact (rail or hover-expanded) hugs the edge
        let style: CapsuleStyle = rail ? .dot : (edge.vertical ? .full : .nameOnly)
        let pad: CGFloat = rail ? 7 : 10
        let padAlong: CGFloat = rail ? 12 : 10
        let gap: CGFloat = rail ? 10 : 8
        let sizes = models.map { CapsuleLayer.naturalSize($0, style) }

        var frames: [CGRect] = []
        var size: CGSize
        if edge.vertical {
            let w = sizes.map(\.width).max() ?? 30
            let total = sizes.map(\.height).reduce(0, +) + gap * CGFloat(max(0, sizes.count - 1))
            size = CGSize(width: w + pad * 2, height: total + padAlong * 2)
            var y = size.height - padAlong
            for s in sizes {
                y -= s.height
                frames.append(CGRect(x: pad, y: y, width: w, height: s.height))
                y -= gap
            }
        } else {
            let h = sizes.map(\.height).max() ?? 30
            let total = sizes.map(\.width).reduce(0, +) + gap * CGFloat(max(0, sizes.count - 1))
            size = CGSize(width: total + padAlong * 2, height: h + pad * 2)
            var x = padAlong
            for s in sizes {
                frames.append(CGRect(x: x, y: pad, width: s.width, height: h))
                x += s.width + gap
            }
        }
        // Never taller/wider than the screen.
        let vf = scr.visibleFrame
        size.width = min(size.width, vf.width - 24)
        size.height = min(size.height, vf.height - 24)

        let margin: CGFloat = flush ? 0 : 12
        var origin = CGPoint.zero
        // along the edge: the saved fraction (centred by default), clamped to the screen
        let along = DockPosition.origin(fraction: settings.position(edge), length: edge.vertical ? size.height : size.width,
                                        edge: edge, screen: vf)
        switch edge {
        case .left: origin = CGPoint(x: vf.minX + margin, y: along)
        case .right: origin = CGPoint(x: vf.maxX - margin - size.width, y: along)
        case .top: origin = CGPoint(x: along, y: vf.maxY - margin - size.height)
        case .bottom: origin = CGPoint(x: along, y: vf.minY + margin)
        }
        let frame = CGRect(origin: origin, size: size).integral
        let glass = settings.glass
        let key = "\(frame)\(style)\(glass)\(models)"
        if !force && key == lastLayoutKey { return }
        lastLayoutKey = key

        panel.setFrame(frame, display: false)
        view.frame = CGRect(origin: .zero, size: frame.size)
        view.applyShape(radius: rail ? 16 : 22, flushEdge: flush ? edge : nil, glass: glass)
        // see-through look: capsules are drawn coloured glass; the frosted sheet keeps plain ones
        let glassy = glass == .seeThrough

        let scale = scr.backingScaleFactor
        // reuse capsule layers by id so running animations are not restarted needlessly
        var byID: [String: CapsuleLayer] = [:]
        for c in view.capsules { if let id = c.model?.id { byID[id] = c } }
        var next: [CapsuleLayer] = []
        for (i, m) in models.enumerated() {
            let reused = byID.removeValue(forKey: m.id)
            let c = reused ?? CapsuleLayer()
            if reused == nil, !view.capsules.isEmpty { c.fadeIn() }
            c.setScale(scale)
            c.frame = frames[i]
            c.glassy = glassy
            c.configure(m, style: style)
            if c.superlayer == nil { view.capsHost.addSublayer(c) }
            next.append(c)
        }
        for (_, c) in byID { c.removeFromSuperlayer() }
        view.capsules = next
        panel.invalidateShadow()
        panel.orderFrontRegardless()
    }

    // MARK: hover (compact mode)

    func hover(_ inside: Bool) {
        hovering = inside
        guard settings.compact else { return }
        collapseWork?.cancel()
        if inside {
            if !expanded { expanded = true; layout(force: true) }
        } else {
            let w = DispatchWorkItem { [weak self] in
                guard let self, !self.hovering, self.expanded else { return }
                // still inside the panel (tracking can fire exited during a resize)?
                if NSMouseInRect(NSEvent.mouseLocation, self.panel.frame, false) { return }
                self.expanded = false
                self.layout(force: true)
            }
            collapseWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
        }
    }

    // MARK: click

    func clicked(_ c: CapsuleLayer) {
        guard let id = c.model?.id, !id.isEmpty else { return }
        termEvent(.capsuleClicked(id))
    }

    /// All show/hide decisions go through TermPanelLogic (unit tested).
    func termEvent(_ e: TermEvent) {
        let action = termLogic.handle(e)
        if debugLog { NSLog("AgentDock term event \(e) -> \(action)") }
        switch action {
        case .show(let id):
            guard let s = sessions.first(where: { $0.id == id }) else { _ = termLogic.handle(.sessionGone(id)); return }
            term.show(s, frame: termFrame(for: id))
            installOutsideMonitor()
        case .hide:
            term.hide()
            removeOutsideMonitor()
        case .none:
            break
        }
    }

    private func termFrame(for id: String) -> CGRect {
        let dock = panel.frame
        var cap = dock
        if let c = view.capsules.first(where: { $0.model?.id == id }) {
            cap = c.frame.offsetBy(dx: dock.minX, dy: dock.minY)
        }
        let vf = (panel.screen ?? screen)?.visibleFrame ?? dock
        return TermPlacement.frame(edge: settings.edge, dock: dock, capsule: cap, size: term.preferredSize, screen: vf)
    }

    /// Clicks in other apps hide the terminal (the panel resigning key covers most cases; this covers
    /// a click that lands somewhere that doesn't take key, e.g. the desktop or the menu bar).
    private func installOutsideMonitor() {
        guard outsideMonitor == nil else { return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.termEvent(.clickOutside)
        }
    }
    private func removeOutsideMonitor() {
        if let m = outsideMonitor { NSEvent.removeMonitor(m) }
        outsideMonitor = nil
    }

    /// Phase-1 behaviour, now only behind the panel's "Open in iTerm" button (switches Space if needed).
    func openInITerm(_ s: SessionInfo) {
        iterm.activate(s) { [weak self] r in
            guard let self else { return }
            switch r {
            case .ok: self.lastClickError = nil; self.automationDenied = false
            case .notAuthorized: self.automationDenied = true; self.lastClickError = nil; NSSound.beep()
            case .notFound: self.lastClickError = "Couldn't find \(s.name)'s iTerm pane"; NSSound.beep()
            case .iTermNotRunning: self.lastClickError = "iTerm isn't running"; NSSound.beep()
            case .failed(let m): self.lastClickError = String(m.prefix(80)); NSSound.beep()
            }
        }
    }

    // MARK: dragging along the edge

    func beginDrag() {
        termEvent(.minimise)
        collapseWork?.cancel()
        dragStartOrigin = panel.frame.origin
        dragOffset = .zero
    }

    func drag(by d: CGPoint, cursor: CGPoint) {
        // carried onto another display: the dock follows, on the same edge, centred on the cursor
        if let under = Self.screenUnderMouse(), Self.displayID(under) != screenID {
            adopt(under)
            recentre(on: cursor, edge: settings.edge, dragged: d)
            return
        }
        guard let vf = screen?.visibleFrame else { return }
        let edge = settings.edge
        if let snap = DockPosition.snapEdge(cursor: cursor, screen: vf, current: edge) {
            // snap to the edge the cursor reached; centre the dock on the cursor there
            settings.edge = snap
            recentre(on: cursor, edge: snap, dragged: d)
            return
        }
        var o = dragStartOrigin
        let dd = CGPoint(x: d.x - dragOffset.x, y: d.y - dragOffset.y)
        if edge.vertical {
            o.y = DockPosition.clamp(origin: dragStartOrigin.y + dd.y, length: panel.frame.height, edge: edge, screen: vf)
        } else {
            o.x = DockPosition.clamp(origin: dragStartOrigin.x + dd.x, length: panel.frame.width, edge: edge, screen: vf)
        }
        panel.setFrameOrigin(o)
    }

    /// Mid-drag jump to another edge or display: lay out there, centre the dock on the cursor along
    /// the edge, and carry on dragging from that spot.
    private func recentre(on cursor: CGPoint, edge: Edge, dragged d: CGPoint) {
        layout(force: true)                           // re-lays out (rotates) for the new edge first
        guard let vf = screen?.visibleFrame else { return }
        let len = edge.vertical ? panel.frame.height : panel.frame.width
        let along = (edge.vertical ? cursor.y : cursor.x) - len / 2
        settings.setPosition(DockPosition.fraction(origin: along, length: len, edge: edge, screen: vf), edge)
        layout(force: true)
        dragStartOrigin = panel.frame.origin
        dragOffset = d
    }

    func endDrag() {
        guard let vf = screen?.visibleFrame else { return }
        let edge = settings.edge
        let f = panel.frame
        settings.setPosition(DockPosition.fraction(origin: edge.vertical ? f.minY : f.minX,
                                                   length: edge.vertical ? f.height : f.width, edge: edge, screen: vf), edge)
        layout(force: true)
    }

    // MARK: menu

    func showMenu(_ event: NSEvent, in v: NSView) {
        let m = NSMenu()
        m.autoenablesItems = false
        if automationDenied {
            let h = NSMenuItem(title: "⚠︎ Allow Agent Dock to control iTerm (Automation)", action: #selector(openAutomation), keyEquivalent: "")
            h.target = self
            m.addItem(h)
            m.addItem(.separator())
        } else if let e = lastClickError {
            let h = NSMenuItem(title: "⚠︎ \(e)", action: nil, keyEquivalent: ""); h.isEnabled = false
            m.addItem(h); m.addItem(.separator())
        }
        let edgeItem = NSMenuItem(title: "Edge", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for e in Edge.allCases {
            let i = NSMenuItem(title: e.title, action: #selector(setEdge(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = e.rawValue; i.state = settings.edge == e ? .on : .off
            sub.addItem(i)
        }
        edgeItem.submenu = sub
        m.addItem(edgeItem)
        let compact = NSMenuItem(title: "Compact mode", action: #selector(toggleCompact), keyEquivalent: "")
        compact.target = self; compact.state = settings.compact ? .on : .off
        m.addItem(compact)
        let glassItem = NSMenuItem(title: "Glass", action: nil, keyEquivalent: "")
        let gsub = NSMenu()
        for g in GlassMode.allCases {
            let i = NSMenuItem(title: g.title, action: #selector(setGlass(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = g.rawValue; i.state = settings.glass == g ? .on : .off
            gsub.addItem(i)
        }
        glassItem.submenu = gsub
        m.addItem(glassItem)
        let red = NSMenuItem(title: "Sort red first", action: #selector(toggleRedFirst), keyEquivalent: "")
        red.target = self; red.state = settings.redFirst ? .on : .off
        m.addItem(red)
        let reset = NSMenuItem(title: "Reset position", action: #selector(resetPosition), keyEquivalent: "")
        reset.target = self
        reset.isEnabled = settings.position(settings.edge) != 0.5
        m.addItem(reset)
        m.addItem(.separator())
        let login = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        let info = NSMenuItem(title: "Watching \(store.dir.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))", action: nil, keyEquivalent: "")
        info.isEnabled = false
        m.addItem(info)
        m.addItem(.separator())
        let q = NSMenuItem(title: "Quit Agent Dock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); q.target = NSApp
        m.addItem(q)
        NSMenu.popUpContextMenu(m, with: event, for: v)
    }

    @objc private func setEdge(_ i: NSMenuItem) {
        guard let raw = i.representedObject as? String, let e = Edge(rawValue: raw) else { return }
        termEvent(.minimise)
        settings.edge = e; adopt(Self.screenUnderMouse()); layout(force: true)
    }
    @objc private func setGlass(_ i: NSMenuItem) {
        guard let raw = i.representedObject as? String, let g = GlassMode(rawValue: raw) else { return }
        settings.glass = g; layout(force: true)
    }
    @objc private func toggleCompact() { settings.compact.toggle(); expanded = false; layout(force: true) }
    @objc private func resetPosition() { settings.setPosition(nil, settings.edge); layout(force: true) }
    @objc private func toggleRedFirst() { settings.redFirst.toggle(); models = []; refresh() }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { lastClickError = "Login item: \(error.localizedDescription)" }
    }
    @objc private func openAutomation() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }
}
