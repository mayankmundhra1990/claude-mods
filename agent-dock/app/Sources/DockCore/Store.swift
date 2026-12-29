import Foundation

/// Everything the dock needs to draw and click one capsule.
public struct SessionInfo: Equatable {
    public var id: String
    public var name: String
    public var cwd: String?
    public var status: SessionStatus?
    public var tasks: [TaskItem]          // visible tasks only
    /// iTerm session UUID of the Claude pane itself, when the status file names it.
    public var claudePane: String?
    /// iTerm session UUID of the tracker strip (`<session>.pane`); the Claude pane is its sibling.
    public var stripPane: String?
    public var lastUpdate: Double
    public var eval: Evaluation
    /// tracker strip's "show done tasks for N hours" (`<session>.settings.json`, default 48)
    public var doneHours: Double = 48
    /// the chat's own colour (`/color`), read from its transcript; nil = neutral
    public var color: AgentColor? = nil
}

/// Live view of iTerm, refreshed by the app every few seconds when iTerm is running.
public struct ITermSnapshot: Equatable {
    /// every session UUID currently open in iTerm
    public var sessions: Set<String>
    /// session UUID → its title (used only as a last-resort display name)
    public var names: [String: String]
    /// tracker-strip UUID → the other session in the same tab (the Claude pane)
    public var claudeForStrip: [String: String]
    public init(sessions: Set<String>, names: [String: String], claudeForStrip: [String: String] = [:]) {
        self.sessions = sessions; self.names = names; self.claudeForStrip = claudeForStrip
    }

    /// Parses the dock's AppleScript dump: one line per session, `<window>:<tab>\t<uuid>\t<name>`.
    public static func parse(_ text: String) -> ITermSnapshot {
        var tabs: [String: [String]] = [:]
        var order: [String] = []
        var names: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 2 else { continue }
            if tabs[f[0]] == nil { order.append(f[0]) }
            tabs[f[0], default: []].append(f[1])
            if f.count >= 3 { names[f[1]] = cleanTitle(f[2]) }
        }
        var sibling: [String: String] = [:]
        for key in order {
            let ss = tabs[key] ?? []
            for (i, s) in ss.enumerated() where ss.count > 1 {
                // The tracker strip is split off to the right of its Claude pane, so the pane is the
                // session just before it in layout order (or just after, if the strip comes first).
                sibling[s] = i > 0 ? ss[i - 1] : ss[i + 1]
            }
        }
        return ITermSnapshot(sessions: Set(tabs.values.flatMap { $0 }), names: names, claudeForStrip: sibling)
    }

    /// "◐ YouTube (slack-mcp-server-darwin-arm64)" → "YouTube": drop the spinner glyph and the job suffix.
    public static func cleanTitle(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespaces)
        while let c = t.unicodeScalars.first, !CharacterSet.alphanumerics.contains(c) { t.removeFirst() }
        if t.hasSuffix(")"), let i = t.range(of: " (", options: .backwards) { t = String(t[..<i.lowerBound]) }
        return t.trimmingCharacters(in: .whitespaces)
    }
}

/// Reads `~/.claude/task-panel/` (or a `--dir` override). Read-only. Re-parses a file only when
/// its mtime or size changed, so a 1 s poll costs a directory listing and a few `stat`s.
public final class TaskPanelStore {
    public let dir: URL
    public let registryURL: URL?
    private let fm = FileManager.default
    private var cache: [String: (stamp: String, value: Any)] = [:]
    /// Optional: chat colours from the transcripts. Lookups never block; `onColorChange` fires
    /// (on main) when a background scan finds a new colour.
    public var colors: AgentColorCache?
    public var onColorChange: (() -> Void)?

    public init(dir: URL, registryURL: URL?) {
        self.dir = dir
        self.registryURL = registryURL
    }

    /// Change stamp (mtime + size) and mtime in ms. A bare `stat`: this runs for every file on every
    /// 1 s poll, and FileManager.attributesOfItem (which also reads extended attributes) made it
    /// the dock's main idle cost.
    private func stamp(_ url: URL) -> (String, Double)? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        let m = st.st_mtimespec
        return ("\(m.tv_sec).\(m.tv_nsec)-\(st.st_size)", Double(m.tv_sec) * 1000 + Double(m.tv_nsec) / 1_000_000)
    }

    /// Parse `url` with `parse`, reusing the cached value when the file is unchanged.
    private func load<T>(_ url: URL, _ parse: (Data) -> T) -> (value: T, mtime: Double)? {
        guard let (st, mtime) = stamp(url) else { cache[url.path] = nil; return nil }
        if let c = cache[url.path], c.stamp == st, let v = c.value as? T { return (v, mtime) }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let v = parse(data)
        cache[url.path] = (st, v)
        return (v, mtime)
    }

    static let sideSuffixes = [".hidden.json", ".names.json", ".settings.json", ".status.json"]

    public func scan(now: Double, iterm: ITermSnapshot?,
                     pidAlive: (Int32) -> Bool = Rules.pidAlive) -> [SessionInfo] {
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let files = Set(names)
        var ids = Set<String>()
        for f in names {
            if f.hasSuffix(".status.json") { ids.insert(String(f.dropLast(".status.json".count))) }
            else if f.hasSuffix(".json"), !Self.sideSuffixes.contains(where: { f.hasSuffix($0) }) {
                ids.insert(String(f.dropLast(".json".count)))
            }
        }
        let registry = registryURL.flatMap { load($0, Parse.registry)?.value } ?? [:]

        var out: [SessionInfo] = []
        for id in ids where !id.isEmpty && !id.hasPrefix(".") {
            let u = { (suffix: String) in self.dir.appendingPathComponent(id + suffix) }
            let status = files.contains(id + ".status.json") ? load(u(".status.json"), Parse.status) : nil
            let hasPane = files.contains(id + ".pane")
            // Without hooks, a session counts only if its tracker strip is (or was) open.
            if status?.value == nil && !hasPane { continue }

            // side files are optional: the directory listing says which exist, so absent ones cost nothing
            let has = { (suffix: String) in files.contains(id + suffix) }
            let rawTasks = has(".json") ? load(u(".json"), Parse.tasks) : nil
            let hidden = (has(".hidden.json") ? load(u(".hidden.json"), Parse.hidden)?.value : nil) ?? []
            let renames = (has(".names.json") ? load(u(".names.json"), Parse.names)?.value : nil) ?? [:]
            let doneHours = (has(".settings.json") ? load(u(".settings.json"), { d -> Double in
                let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
                let h = (o?["doneHours"] as? NSNumber)?.doubleValue ?? 48
                return h > 0 ? h : 48
            })?.value : nil) ?? 48
            let paneFile = hasPane ? load(u(".pane"), { String(decoding: $0, as: UTF8.self) }) : nil
            let pane = paneFile.map { Parse.itermUUID($0.value) }.flatMap { $0.isEmpty ? nil : $0 }
            let paneMtime = paneFile?.mtime ?? 0

            let st = status?.value
            var last = max(rawTasks?.mtime ?? 0, paneMtime)
            if let st { last = max(last, st.updatedAt ?? status!.mtime) }
            guard Rules.isVisible(status: st, lastUpdate: last, now: now, pidAlive: pidAlive) else { continue }

            // A strip-only session whose iTerm pane has gone (window closed) is not running.
            if st == nil, let snap = iterm, let pane, !snap.sessions.contains(pane) { continue }

            let tasks = visibleTasks(rawTasks?.value ?? [], hidden: hidden, names: renames, now: now)
            let claudePane = st?.iterm ?? pane.flatMap { iterm?.claudeForStrip[$0] }
            var name: String = String(id.prefix(8))
            // same precedence as the mod's status name: /rename (status), iTerm tab title, then the
            // launcher registry, then the folder
            if let n = st?.name { name = n }
            else if let c = claudePane, let n = iterm?.names[c], !n.isEmpty { name = n }
            else if let n = registry[id] { name = n }
            else if let c = st?.cwd { name = (c as NSString).lastPathComponent }
            out.append(SessionInfo(id: id, name: name, cwd: st?.cwd, status: st, tasks: tasks,
                                   claudePane: claudePane, stripPane: pane, lastUpdate: last,
                                   eval: Rules.evaluate(status: st, tasks: tasks, now: now),
                                   doneHours: doneHours,
                                   color: colors?.color(for: id, onChange: onColorChange)))
        }
        return Self.dedupe(out)
    }

    /// One capsule per iTerm pane. A headless `claude -p` started inside an iTerm session inherits
    /// its ITERM_SESSION_ID, and after /clear a new session id takes over the same pane, so among
    /// sessions naming the same pane only the newest survives. A hook-less (strip-only) session whose
    /// Claude pane is already claimed by a status file is dropped too. The survivor keeps the
    /// tracker-strip id if it has none of its own.
    public static func dedupe(_ all: [SessionInfo]) -> [SessionInfo] {
        var best: [String: SessionInfo] = [:]
        var loose: [SessionInfo] = []
        func newer(_ a: SessionInfo, _ b: SessionInfo) -> Bool {
            let ua = a.status?.updatedAt ?? a.lastUpdate, ub = b.status?.updatedAt ?? b.lastUpdate
            return ua != ub ? ua > ub : a.id > b.id
        }
        for s in all {
            guard s.status != nil, let pane = s.claudePane else { loose.append(s); continue }
            if var cur = best[pane] {
                var win = newer(s, cur) ? s : cur
                let lose = newer(s, cur) ? cur : s
                if win.stripPane == nil { win.stripPane = lose.stripPane }
                cur = win
                best[pane] = cur
            } else { best[pane] = s }
        }
        var out = Array(best.values)
        for s in loose {
            if let pane = s.claudePane, var owner = best[pane] {
                if owner.stripPane == nil, let strip = s.stripPane {
                    owner.stripPane = strip
                    best[pane] = owner
                    out = out.map { $0.id == owner.id ? owner : $0 }
                }
                continue
            }
            out.append(s)
        }
        return out
    }

    /// Base order is by name (stable across refreshes); `redFirst` lifts needs-you capsules to the top.
    public static func order(_ s: [SessionInfo], redFirst: Bool) -> [SessionInfo] {
        let base = s.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
        guard redFirst else { return base }
        return base.filter { $0.eval.state == .needsYou } + base.filter { $0.eval.state != .needsYou }
    }
}
