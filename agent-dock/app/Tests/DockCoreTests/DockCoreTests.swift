import Foundation
import Testing
@testable import DockCore

let now: Double = 1_800_000_000_000
let min = 60_000.0

func st(_ turn: String = "idle", since: Double = 30 * min, last: Double = 30 * min, prompt: String? = nil,
        error: String? = nil, pid: Int32? = nil, ended: Bool = false) -> SessionStatus {
    SessionStatus(session: "s", name: "S", iterm: "U", pid: pid, turn: turn, turnSince: now - since,
                  lastActivity: now - last, prompt: prompt, error: error, updatedAt: now - last, ended: ended)
}
func task(_ c: TaskColor, _ name: String = "t", ago: Double = 1 * min, id: String? = nil) -> TaskItem {
    TaskItem(id: id ?? "a:\(name)", name: name, state: c, updatedAt: now - ago)
}

// MARK: - State rules, one test per state and per precedence edge

@Suite struct StateRules {
    @Test func permissionPromptNeedsYou() {
        let e = Rules.evaluate(status: st("running", last: 2 * min, prompt: "permission"), tasks: [], now: now)
        #expect(e == Evaluation(state: .needsYou, sub: "needs you · 2 min", badge: 0))
    }
    @Test func questionNeedsYouEvenWhenStuckLong() {
        let e = Rules.evaluate(status: st("running", last: 30 * min, prompt: "question"), tasks: [], now: now)
        #expect(e.state == .needsYou)
    }
    @Test func redTaskNeedsYouWithBadgeAndOldestAge() {
        let e = Rules.evaluate(status: st(), tasks: [task(.red, "a", ago: 3 * min), task(.red, "b", ago: 7 * min), task(.blue)], now: now)
        #expect(e == Evaluation(state: .needsYou, sub: "needs you · 7 min", badge: 2))
    }
    @Test func redBeatsRunning() {
        #expect(Rules.evaluate(status: st("running", last: 0), tasks: [task(.red)], now: now).state == .needsYou)
    }
    @Test func stuckAfterTenMinutesOfSilence() {
        let e = Rules.evaluate(status: st("running", since: 20 * min, last: 14 * min), tasks: [task(.blue)], now: now)
        #expect(e == Evaluation(state: .stuck, sub: "no progress · 14 min", badge: 0))
    }
    @Test func notStuckAtNineMinutes() {
        #expect(Rules.evaluate(status: st("running", last: 9 * min), tasks: [], now: now).state == .working)
    }
    @Test func errorIsStuckEvenWhenIdle() {
        let e = Rules.evaluate(status: st("idle", error: "The model refused to continue."), tasks: [task(.yellow)], now: now)
        #expect(e.state == .stuck)
        #expect(e.sub == "error · The model refused to continue.")
    }
    @Test func workingShowsNewestBlueTask() {
        let e = Rules.evaluate(status: st("running", last: 1 * min),
                               tasks: [task(.blue, "old", ago: 9 * min), task(.blue, "new", ago: 1 * min), task(.yellow, "y")], now: now)
        #expect(e == Evaluation(state: .working, sub: "new", badge: 0))
    }
    @Test func workingWithoutBlueTask() {
        #expect(Rules.evaluate(status: st("running", last: 0), tasks: [], now: now).sub == "working")
    }
    @Test func waitingOnYellow() {
        let e = Rules.evaluate(status: st("idle"), tasks: [task(.yellow, "deploy"), task(.green)], now: now)
        #expect(e == Evaluation(state: .waiting, sub: "waiting · deploy", badge: 0))
    }
    @Test func justFinishedWithinAMinute() {
        #expect(Rules.evaluate(status: st("idle", since: 59_000), tasks: [], now: now).state == .justFinished)
        #expect(Rules.evaluate(status: st("idle", since: 61_000), tasks: [], now: now).state == .idle)
    }
    @Test func waitingBeatsJustFinished() {
        #expect(Rules.evaluate(status: st("idle", since: 10_000), tasks: [task(.yellow)], now: now).state == .waiting)
    }
    @Test func idle() {
        #expect(Rules.evaluate(status: st("idle"), tasks: [task(.green, ago: 90 * min)], now: now)
                == Evaluation(state: .idle, sub: "idle", badge: 0))
    }
    // Fallback (no status file yet)
    @Test func fallbackStates() {
        #expect(Rules.evaluate(status: nil, tasks: [task(.red)], now: now).state == .needsYou)
        #expect(Rules.evaluate(status: nil, tasks: [task(.blue, "apk")], now: now) == Evaluation(state: .working, sub: "apk", badge: 0))
        #expect(Rules.evaluate(status: nil, tasks: [task(.yellow, "w")], now: now).state == .waiting)
        #expect(Rules.evaluate(status: nil, tasks: [task(.green, ago: 20_000)], now: now).state == .justFinished)
        #expect(Rules.evaluate(status: nil, tasks: [task(.green, ago: 5 * min)], now: now).state == .idle)
        #expect(Rules.evaluate(status: nil, tasks: [], now: now).state == .idle)
    }
}

@Suite struct Visibility {
    @Test func rules() {
        let alive: (Int32) -> Bool = { $0 != 999 }
        #expect(Rules.isVisible(status: st(), lastUpdate: now, now: now, pidAlive: alive))
        #expect(!Rules.isVisible(status: st(ended: true), lastUpdate: now, now: now, pidAlive: alive))
        #expect(!Rules.isVisible(status: st(pid: 999), lastUpdate: now, now: now, pidAlive: alive))
        #expect(Rules.isVisible(status: st(pid: 5), lastUpdate: now, now: now, pidAlive: alive))
        #expect(!Rules.isVisible(status: st(), lastUpdate: now - 25 * 60 * min, now: now, pidAlive: alive))
        #expect(!Rules.isVisible(status: nil, lastUpdate: now - 25 * 60 * min, now: now, pidAlive: alive))
    }
    @Test func realPidCheck() {
        #expect(Rules.pidAlive(getpid()))
        #expect(Rules.pidAlive(1))            // launchd: EPERM still means alive
        #expect(!Rules.pidAlive(Int32.max - 7))
    }
}

@Suite struct Parsing {
    @Test func statusContract() throws {
        let j = #"{"v":1,"session":"abc","name":"Backend","cwd":"/x","iterm":"w0t1p0:UU-ID","pid":123,"turn":"running","turnSince":1.5e12,"lastActivity":1700000000000,"prompt":null,"error":null,"updatedAt":1700000000001,"extra":"ignored"}"#
        let s = try #require(Parse.status(Data(j.utf8)))
        #expect(s.session == "abc" && s.name == "Backend" && s.iterm == "UU-ID" && s.pid == 123)
        #expect(s.turn == "running" && s.turnSince == 1.5e12 && s.prompt == nil && !s.ended)
        #expect(Parse.status(Data(#"{"session":"x","ended":true,"pid":null,"iterm":null}"#.utf8))?.ended == true)
        #expect(Parse.status(Data("not json".utf8)) == nil)
        #expect(Parse.status(Data(#"{"name":"no session"}"#.utf8)) == nil)
    }
    @Test func tasksSkipBadRows() {
        let j = #"[{"id":"a","name":"A","state":"red","updatedAt":5},{"id":"b","state":"purple"},"junk",{"name":"C","state":"green"}]"#
        let t = Parse.tasks(Data(j.utf8))
        #expect(t.map(\.id) == ["a", "C"])
    }
    @Test func hiddenAndVisibleTasks() {
        let hidden = Parse.hidden(Data(#"[{"id":"x","name":"X"},{"ids":["y","z"],"at":100},{"id":"w","at":50}]"#.utf8))
        #expect(hidden == [HiddenEntry(ids: ["x"], at: 0), HiddenEntry(ids: ["y", "z"], at: 100), HiddenEntry(ids: ["w"], at: 50)])
        let tasks = [TaskItem(id: "x", name: "X", state: .green, updatedAt: 10),     // hidden, green: stays hidden
                     TaskItem(id: "y", name: "Y", state: .red, updatedAt: 200),      // reopened after hide: back
                     TaskItem(id: "z", name: "Z", state: .red, updatedAt: 90),       // before hide: hidden
                     TaskItem(id: "w", name: "W", state: .green, updatedAt: 60),     // green after hide: stays hidden
                     TaskItem(id: "v", name: "V", state: .blue, updatedAt: 1)]
        let vis = visibleTasks(tasks, hidden: hidden, names: ["v": "Renamed"])
        #expect(vis.map(\.id) == ["y", "v"])
        #expect(vis.last?.name == "Renamed")
    }
    @Test func snoozedTasks() {
        let hidden = Parse.hidden(Data(#"[{"id":"s","at":100,"until":5000,"state":"red"},{"id":"e","at":100,"until":900,"state":"red"},{"id":"m","at":100,"until":5000,"state":"red"}]"#.utf8))
        #expect(hidden.first == HiddenEntry(ids: ["s"], at: 100, until: 5000, state: "red"))
        let tasks = [TaskItem(id: "s", name: "S", state: .red, updatedAt: 200),    // snoozed, same state: hidden
                     TaskItem(id: "e", name: "E", state: .red, updatedAt: 50),     // snooze ended: back
                     TaskItem(id: "m", name: "M", state: .blue, updatedAt: 300)]   // agent moved it: back
        #expect(visibleTasks(tasks, hidden: hidden, names: [:], now: 1000).map(\.id) == ["e", "m"])
        #expect(visibleTasks(tasks, hidden: hidden, names: [:], now: 6000).map(\.id) == ["s", "e", "m"])
    }
    @Test func itermIDs() {
        #expect(Parse.itermUUID("w0t1p0:ABC-1\n") == "ABC-1")
        #expect(Parse.itermUUID("ABC-1") == "ABC-1")
    }
}

// MARK: - Whole-directory scan over the fixture folder (one session per state)

@Suite struct Scan {
    /// Copy Fixtures/panel to a temp dir, replacing "@NOW-<ms>" strings with real timestamps.
    static func render() throws -> (URL, URL, Double) {
        let src = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dock-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let t = (Date().timeIntervalSince1970 * 1000).rounded()
        let re = try NSRegularExpression(pattern: #""@NOW(?:-(\d+))?""#)
        let panel = src.appendingPathComponent("panel")
        for f in try FileManager.default.contentsOfDirectory(atPath: panel.path) {
            var s = try String(contentsOf: panel.appendingPathComponent(f), encoding: .utf8)
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                let off = m.range(at: 1).location == NSNotFound ? 0 : Double((s as NSString).substring(with: m.range(at: 1)))!
                s = (s as NSString).replacingCharacters(in: m.range, with: String(Int64(t - off)))
            }
            try s.write(to: dir.appendingPathComponent(f), atomically: true, encoding: .utf8)
        }
        return (dir, src.appendingPathComponent("registry.json"), t)
    }

    @Test func everyStateFromFixtures() throws {
        let (dir, reg, t) = try Self.render()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TaskPanelStore(dir: dir, registryURL: reg)
        let snap = ITermSnapshot(sessions: ["STRIP-1", "STRIP-4", "AAAA-4"], names: [:],
                                 claudeForStrip: ["STRIP-1": "CLAUDE-1", "STRIP-4": "AAAA-4"])
        let found = store.scan(now: t, iterm: snap, pidAlive: { $0 != 999999 })
        let by = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })

        #expect(by["s-perm"]?.eval == Evaluation(state: .needsYou, sub: "needs you · 2 min", badge: 0))
        #expect(by["s-perm"]?.claudePane == "AAAA-1")
        #expect(by["s-question"]?.eval.state == .needsYou)
        #expect(by["s-redtask"]?.eval == Evaluation(state: .needsYou, sub: "needs you · 3 min", badge: 1))
        #expect(by["s-working"]?.eval == Evaluation(state: .working, sub: "editing signup form", badge: 0))
        #expect(by["s-stuck"]?.eval == Evaluation(state: .stuck, sub: "no progress · 14 min", badge: 0))
        #expect(by["s-error"]?.eval.state == .stuck)
        #expect(by["s-waiting"]?.eval == Evaluation(state: .waiting, sub: "waiting · Worker deploy", badge: 0))
        #expect(by["s-finished"]?.eval.state == .justFinished)
        #expect(by["s-idle"]?.eval == Evaluation(state: .idle, sub: "idle", badge: 0))
        // hidden red tasks don't count; a hidden yellow that was re-opened later does
        #expect(by["s-hidden"]?.eval == Evaluation(state: .waiting, sub: "waiting · Back", badge: 0))

        // filtered out
        for gone in ["s-ended", "s-deadpid", "s-stale", "fb-nopane", "fb-closed"] {
            #expect(by[gone] == nil, "\(gone) should be hidden")
        }
        // one capsule per iTerm pane: the newer file wins (/clear, or `claude -p` inside the pane)
        #expect(by["s-dup-old"] == nil)
        #expect(by["s-dup-new"]?.eval.state == .working)
        // strip-only session whose Claude pane is already claimed by s-working: merged into it
        #expect(by["fb-claimed"] == nil)
        #expect(by["s-working"]?.stripPane == "STRIP-4")
        // hook-less fallback: named from the sessions registry, Claude pane from the snapshot
        #expect(by["fb-strip"]?.name == "Android")
        #expect(by["fb-strip"]?.claudePane == "CLAUDE-1")
        #expect(by["fb-strip"]?.eval == Evaluation(state: .working, sub: "building APK", badge: 0))
        #expect(found.count == 12)

        let ordered = TaskPanelStore.order(found, redFirst: true)
        #expect(ordered.prefix(3).allSatisfy { $0.eval.state == .needsYou })
        #expect(TaskPanelStore.order(found, redFirst: false).first?.name == "Android")
    }

    @Test func withoutITermSnapshotStripSessionsStay() throws {
        let (dir, reg, t) = try Self.render()
        defer { try? FileManager.default.removeItem(at: dir) }
        let found = TaskPanelStore(dir: dir, registryURL: reg).scan(now: t, iterm: nil, pidAlive: { _ in true })
        let ids = Set(found.map(\.id))
        #expect(ids.contains("fb-closed") && ids.contains("fb-strip") && ids.contains("s-deadpid"))
    }

    @Test func cachedRescanSeesEdits() throws {
        let (dir, reg, t) = try Self.render()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TaskPanelStore(dir: dir, registryURL: reg)
        #expect(store.scan(now: t, iterm: nil, pidAlive: { _ in true }).first { $0.id == "s-idle" }?.eval.state == .idle)
        let edited = #"{"v":1,"session":"s-idle","name":"Mac Admin","turn":"idle","prompt":"question","updatedAt":\#(Int64(t))}"#
        try edited.write(to: dir.appendingPathComponent("s-idle.status.json"), atomically: true, encoding: .utf8)
        #expect(store.scan(now: t, iterm: nil, pidAlive: { _ in true }).first { $0.id == "s-idle" }?.eval.state == .needsYou)
    }
}

@Suite struct ITermParsing {
    @Test func snapshotFromAppleScriptDump() {
        // real shape of the dump (window ids, spinner glyphs and the job suffix included)
        let dump = "7524:1\tSOLO\t◐ SSH Server (slack-mcp-server-darwin-arm64)\n"
            + "6521:1\tCLAUDE-YT\t◐ Video (slack-mcp-server-darwin-arm64)\n6521:1\tSTRIP-YT\tTracker\n"
            + "179:1\tSTRIP-FIRST\tTracker\n179:1\tCLAUDE-Backend\t✳ Backend\n"
        let s = ITermSnapshot.parse(dump)
        #expect(s.sessions == ["SOLO", "CLAUDE-YT", "STRIP-YT", "STRIP-FIRST", "CLAUDE-Backend"])
        #expect(s.claudeForStrip["STRIP-YT"] == "CLAUDE-YT")
        #expect(s.claudeForStrip["STRIP-FIRST"] == "CLAUDE-Backend")
        #expect(s.claudeForStrip["SOLO"] == nil)
        #expect(s.names["CLAUDE-YT"] == "Video")
        #expect(s.names["CLAUDE-Backend"] == "Backend")
        #expect(s.names["SOLO"] == "SSH Server")
    }
}

@Suite struct AgeText {
    @Test func units() {
        #expect(Rules.age(59 * min) == "59 min")
        #expect(Rules.age(1101 * min) == "18 h")
        #expect(Rules.age(3 * 1440 * min) == "3 d")
        #expect(Rules.evaluate(status: nil, tasks: [task(.red, ago: 1101 * min)], now: now).sub == "needs you · 18 h")
    }
}
