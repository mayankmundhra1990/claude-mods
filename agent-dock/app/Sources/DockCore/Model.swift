import Foundation

// MARK: - Raw file shapes (all parsed leniently: unknown keys ignored, numbers may be int or float)

/// `<session>.status.json`, contract v1 (written by the task-panel mod's hooks).
public struct SessionStatus: Equatable {
    public var v: Int
    public var session: String
    public var name: String?
    public var cwd: String?
    public var iterm: String?
    public var pid: Int32?
    public var turn: String?          // "running" | "idle"
    public var turnSince: Double?     // ms
    public var lastActivity: Double?  // ms
    public var prompt: String?        // nil | "permission" | "question"
    public var error: String?
    public var updatedAt: Double?     // ms
    public var ended: Bool

    public init(v: Int = 1, session: String, name: String? = nil, cwd: String? = nil, iterm: String? = nil,
                pid: Int32? = nil, turn: String? = nil, turnSince: Double? = nil, lastActivity: Double? = nil,
                prompt: String? = nil, error: String? = nil, updatedAt: Double? = nil, ended: Bool = false) {
        self.v = v; self.session = session; self.name = name; self.cwd = cwd; self.iterm = iterm; self.pid = pid
        self.turn = turn; self.turnSince = turnSince; self.lastActivity = lastActivity; self.prompt = prompt
        self.error = error; self.updatedAt = updatedAt; self.ended = ended
    }

    public var isRunning: Bool { turn == "running" }
}

public enum TaskColor: String { case red, yellow, blue, green }

/// One row of `<session>.json`.
public struct TaskItem: Equatable {
    public var id: String
    public var name: String
    public var state: TaskColor
    public var detail: String
    public var updatedAt: Double
    public init(id: String, name: String, state: TaskColor, detail: String = "", updatedAt: Double = 0) {
        self.id = id; self.name = name; self.state = state; self.detail = detail; self.updatedAt = updatedAt
    }
}

/// One entry of `<session>.hidden.json`: a single task (`id`) or a group (`ids`) hidden together.
/// A snooze carries `until` (ms) and the task's `state` when it was snoozed.
public struct HiddenEntry: Equatable {
    public var ids: [String]
    public var at: Double
    public var until: Double?
    public var state: String?
    public init(ids: [String], at: Double, until: Double? = nil, state: String? = nil) {
        self.ids = ids; self.at = at; self.until = until; self.state = state
    }
}

// MARK: - Parsing

public enum Parse {
    static func num(_ any: Any?) -> Double? {
        if let n = any as? NSNumber, !(any is Bool) { return n.doubleValue }
        if let s = any as? String, let d = Double(s) { return d }
        return nil
    }
    static func str(_ any: Any?) -> String? {
        guard let s = any as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    public static func status(_ data: Data) -> SessionStatus? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let session = str(o["session"]) else { return nil }
        var s = SessionStatus(session: session)
        s.v = Int(num(o["v"]) ?? 1)
        s.name = str(o["name"])
        s.cwd = str(o["cwd"])
        s.iterm = str(o["iterm"]).map(Parse.itermUUID)
        if let p = num(o["pid"]), p > 0, p < Double(Int32.max) { s.pid = Int32(p) }
        s.turn = str(o["turn"])
        s.turnSince = num(o["turnSince"])
        s.lastActivity = num(o["lastActivity"])
        s.prompt = str(o["prompt"])
        s.error = str(o["error"])
        s.updatedAt = num(o["updatedAt"])
        s.ended = (o["ended"] as? Bool) ?? ((o["ended"] as? NSNumber)?.boolValue ?? false)
        return s
    }

    /// `$ITERM_SESSION_ID` looks like `w0t1p0:UUID`; AppleScript's `id of session` is just the UUID.
    public static func itermUUID(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = t.lastIndex(of: ":") { return String(t[t.index(after: i)...]) }
        return t
    }

    public static func tasks(_ data: Data) -> [TaskItem] {
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        return arr.compactMap { any in
            guard let o = any as? [String: Any], let id = str(o["id"]) ?? str(o["name"]) else { return nil }
            guard let st = (o["state"] as? String).flatMap(TaskColor.init(rawValue:)) else { return nil }
            return TaskItem(id: id, name: str(o["name"]) ?? id, state: st,
                            detail: (o["detail"] as? String) ?? "", updatedAt: num(o["updatedAt"]) ?? 0)
        }
    }

    public static func hidden(_ data: Data) -> [HiddenEntry] {
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        return arr.compactMap { any in
            guard let o = any as? [String: Any] else { return nil }
            var ids: [String] = []
            if let id = str(o["id"]) { ids.append(id) }
            if let more = o["ids"] as? [Any] { ids += more.compactMap { str($0) } }
            return ids.isEmpty ? nil : HiddenEntry(ids: ids, at: num(o["at"]) ?? 0,
                                                   until: num(o["until"]), state: str(o["state"]))
        }
    }

    public static func names(_ data: Data) -> [String: String] {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in o { if let s = str(v) { out[k] = s } }
        return out
    }

    /// `~/.claude-sessions-registry.json`: `[{name, uuid, host, cwd}]` → uuid → name.
    public static func registry(_ data: Data) -> [String: String] {
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [:] }
        var out: [String: String] = [:]
        for any in arr {
            if let o = any as? [String: Any], let u = str(o["uuid"]), let n = str(o["name"]) { out[u] = n }
        }
        return out
    }
}

// MARK: - Visible tasks

/// Same rule as the tracker strip (task-panel/bin/tasks-view.py): a hidden task stays hidden unless
/// its agent re-opened it (any state but green) after the moment it was hidden. A snoozed task stays
/// hidden until its snooze ends, or until its agent moves it to another state. Renames applied.
public func visibleTasks(_ tasks: [TaskItem], hidden: [HiddenEntry], names: [String: String],
                         now: Double = Date().timeIntervalSince1970 * 1000) -> [TaskItem] {
    var hiddenAt: [String: Double] = [:]
    var snoozed: [String: HiddenEntry] = [:]
    for h in hidden {   // later entries win, as in the viewer; ended snoozes count for nothing
        if let until = h.until {
            guard until > now else { continue }
            for id in h.ids { snoozed[id] = h; hiddenAt[id] = nil }
        } else {
            for id in h.ids { hiddenAt[id] = h.at; snoozed[id] = nil }
        }
    }
    return tasks.compactMap { t in
        if let at = hiddenAt[t.id], !(t.state != .green && t.updatedAt > at) { return nil }
        if let s = snoozed[t.id], s.state == t.state.rawValue { return nil }
        var t = t
        if let n = names[t.id] { t.name = n }
        return t
    }
}

// MARK: - State rules

public enum DockState: String, CaseIterable {
    case needsYou, stuck, working, waiting, justFinished, idle
}

public struct Evaluation: Equatable {
    public var state: DockState
    public var sub: String
    public var badge: Int      // number of visible red tasks
}

public enum Rules {
    public static let stuckAfterMs: Double = 10 * 60 * 1000
    public static let justFinishedMs: Double = 60 * 1000
    public static let staleAfterMs: Double = 24 * 3600 * 1000

    static func minutes(_ ms: Double) -> Int { max(0, Int((ms / 60000).rounded(.down))) }

    /// "7 min", "18 h", "3 d": a red task left for a day should not read "1101 min".
    public static func age(_ ms: Double) -> String {
        let m = minutes(ms)
        if m < 60 { return "\(m) min" }
        if m < 48 * 60 { return "\(m / 60) h" }
        return "\(m / 1440) d"
    }

    /// The one function that decides a capsule's state and sub-status.
    /// `status` is nil for sessions inferred from `<session>.json` + `.pane` only (no hooks yet);
    /// then there is no turn signal, so a blue task stands in for "running" and a green task
    /// finished within the last minute stands in for "turn went idle".
    public static func evaluate(status: SessionStatus?, tasks: [TaskItem], now: Double) -> Evaluation {
        let reds = tasks.filter { $0.state == .red }
        let blues = tasks.filter { $0.state == .blue }.sorted { $0.updatedAt > $1.updatedAt }
        let yellows = tasks.filter { $0.state == .yellow }.sorted { $0.updatedAt > $1.updatedAt }
        let badge = reds.count

        // 1. needs you
        if status?.prompt != nil || !reds.isEmpty {
            var since: Double? = reds.map(\.updatedAt).filter { $0 > 0 }.min()
            if status?.prompt != nil {
                let p = status?.lastActivity ?? status?.updatedAt
                if let p { since = min(since ?? p, p) }
            }
            let sub = since.map { "needs you · \(age(now - $0))" } ?? "needs you"
            return Evaluation(state: .needsYou, sub: sub, badge: badge)
        }

        if let s = status {
            let running = s.isRunning
            // 2. stuck
            if let err = s.error {
                return Evaluation(state: .stuck, sub: "error · \(err)", badge: badge)
            }
            if running, let last = s.lastActivity ?? s.turnSince, now - last > stuckAfterMs {
                return Evaluation(state: .stuck, sub: "no progress · \(age(now - last))", badge: badge)
            }
            // 3. working
            if running {
                return Evaluation(state: .working, sub: blues.first?.name ?? "working", badge: badge)
            }
            // 4. waiting
            if let y = yellows.first {
                return Evaluation(state: .waiting, sub: "waiting · \(y.name)", badge: badge)
            }
            // 5. just finished
            if let since = s.turnSince, s.turn == "idle", now - since >= 0, now - since < justFinishedMs {
                return Evaluation(state: .justFinished, sub: "just finished", badge: badge)
            }
            return Evaluation(state: .idle, sub: "idle", badge: badge)
        }

        // Fallback (no status file).
        if let b = blues.first {
            return Evaluation(state: .working, sub: b.name, badge: badge)
        }
        if let y = yellows.first {
            return Evaluation(state: .waiting, sub: "waiting · \(y.name)", badge: badge)
        }
        if let g = tasks.filter({ $0.state == .green }).map(\.updatedAt).max(), now - g >= 0, now - g < justFinishedMs {
            return Evaluation(state: .justFinished, sub: "just finished", badge: badge)
        }
        return Evaluation(state: .idle, sub: "idle", badge: badge)
    }

    /// Whether a session should appear at all. `pidAlive` is injected so tests don't depend on real pids.
    public static func isVisible(status: SessionStatus?, lastUpdate: Double, now: Double,
                                 pidAlive: (Int32) -> Bool = Rules.pidAlive) -> Bool {
        if let s = status {
            if s.ended { return false }
            if let pid = s.pid, !pidAlive(pid) { return false }
        }
        return now - lastUpdate <= staleAfterMs
    }

    public static func pidAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM   // exists, owned by someone else
    }
}
