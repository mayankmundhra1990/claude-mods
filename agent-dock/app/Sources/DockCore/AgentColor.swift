import Foundation

/// The colour the user gave a chat (`/color`), as Claude Code records it in the session transcript:
/// top-level rows `{"type":"agent-color","agentColor":"green","sessionId":"…"}`. The last row wins
/// (it is re-appended on every resume). No row = neutral.
public enum AgentColor: String, CaseIterable {
    case red, blue, green, yellow, purple, orange, pink, cyan
}

public enum AgentColorScan {
    static let marker = Array(#""agentColor":""#.utf8)
    static let typeTag = Array(#""type":"agent-color""#.utf8)
    /// how far back from a marker the `"type"` tag may sit inside the same row
    static let window = 160
    /// bytes re-read at the start of each incremental scan, so a row split across scans is still seen
    public static let overlap = 256

    /// The last agent-color value in `bytes`, if any. Uses memmem, so a 500 MB transcript scans
    /// in well under a second.
    public static func lastColor(in bytes: [UInt8]) -> AgentColor? {
        var found: AgentColor?
        let n = bytes.count, mc = marker.count
        guard n >= mc else { return nil }
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            marker.withUnsafeBytes { mk in
                var off = 0
                while off <= n - mc, let hit = memmem(base + off, n - off, mk.baseAddress!, mc) {
                    let j = base.distance(to: UnsafeRawPointer(hit))
                    let start = j + mc
                    if start < n,
                       let end = bytes[start..<min(n, start + 16)].firstIndex(of: UInt8(ascii: "\"")),
                       let value = String(bytes: bytes[start..<end], encoding: .utf8),
                       let c = AgentColor(rawValue: value.lowercased()),
                       rowIsAgentColor(bytes, before: j) {
                        found = c
                    }
                    off = j + 1
                }
            }
        }
        return found
    }

    /// The marker must belong to an agent-color row: its `"type":"agent-color"` tag sits shortly
    /// before it (or after, if a writer ever reorders keys) with no newline in between.
    static func rowIsAgentColor(_ b: [UInt8], before j: Int) -> Bool {
        let lo = max(0, j - window), hi = min(b.count, j + window)
        let nl = UInt8(ascii: "\n")
        let rowStart = (b[lo..<j].lastIndex(of: nl).map { $0 + 1 }) ?? lo
        let rowEnd = b[j..<hi].firstIndex(of: nl) ?? hi
        let t = typeTag
        guard rowEnd - rowStart >= t.count else { return false }
        var k = rowStart
        while k <= rowEnd - t.count {
            if b[k] == t[0], b[k..<(k + t.count)].elementsEqual(t) { return true }
            k += 1
        }
        return false
    }
}

/// Per-session colour cache with incremental scanning. The first look at a transcript streams the
/// whole file once (in chunks, on whatever queue the caller uses); afterwards only bytes appended
/// since the last offset are read, at most every `minInterval` seconds.
public final class AgentColorCache {
    public struct Entry: Equatable {
        public var path: String
        public var offset: UInt64      // bytes already scanned
        public var color: AgentColor?
        public var checkedAt: Date
    }

    public let projectsDir: URL
    public let minInterval: TimeInterval
    private var entries: [String: Entry] = [:]
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "agentdock.colors", qos: .utility)
    private var inFlight = Set<String>()
    public var chunkSize = 4 << 20

    public init(projectsDir: URL, minInterval: TimeInterval = 10) {
        self.projectsDir = projectsDir
        self.minInterval = minInterval
    }

    /// Cached colour, never blocks. Schedules a background refresh when due; `onChange` runs on the
    /// main queue if the colour changed.
    public func color(for session: String, onChange: (() -> Void)? = nil) -> AgentColor? {
        lock.lock()
        let e = entries[session]
        let due = e == nil || Date().timeIntervalSince(e!.checkedAt) >= minInterval
        let start = due && !inFlight.contains(session)
        if start { inFlight.insert(session) }
        lock.unlock()
        if start {
            queue.async { [weak self] in
                guard let self else { return }
                let before = e?.color
                let after = self.refresh(session)
                self.lock.lock(); self.inFlight.remove(session); self.lock.unlock()
                if after != before, let onChange { DispatchQueue.main.async(execute: onChange) }
            }
        }
        return e?.color
    }

    /// Synchronous refresh (used by the background queue and by tests). Returns the colour.
    @discardableResult
    public func refresh(_ session: String, now: Date = Date()) -> AgentColor? {
        lock.lock(); var e = entries[session]; lock.unlock()
        if e == nil || !FileManager.default.fileExists(atPath: e!.path) {
            guard let p = Self.findTranscript(session, in: projectsDir) else {
                store(session, Entry(path: "", offset: 0, color: nil, checkedAt: now)); return nil
            }
            e = Entry(path: p, offset: 0, color: nil, checkedAt: now)
        }
        var entry = e!
        let size = (try? FileManager.default.attributesOfItem(atPath: entry.path)[.size] as? NSNumber)?.uint64Value ?? 0
        if size < entry.offset { entry.offset = 0; entry.color = nil }          // truncated/replaced
        if size > entry.offset, let h = FileHandle(forReadingAtPath: entry.path) {
            defer { try? h.close() }
            var pos = entry.offset > UInt64(AgentColorScan.overlap) ? entry.offset - UInt64(AgentColorScan.overlap) : 0
            try? h.seek(toOffset: pos)
            var carry: [UInt8] = []
            var more = true
            while more, pos < size {
                // one pool per chunk: FileHandle hands back autoreleased data, and without this a
                // first scan of a 500 MB transcript held all of it in memory until the scan ended
                autoreleasepool {
                    let want = Int(min(UInt64(chunkSize), size - pos))
                    guard let d = try? h.read(upToCount: want), !d.isEmpty else { more = false; return }
                    pos += UInt64(d.count)
                    let buf = carry + [UInt8](d)
                    if let c = AgentColorScan.lastColor(in: buf) { entry.color = c }
                    carry = Array(buf.suffix(AgentColorScan.overlap))
                }
            }
            entry.offset = pos
        }
        entry.checkedAt = now
        store(session, entry)
        return entry.color
    }

    public func entry(_ session: String) -> Entry? { lock.lock(); defer { lock.unlock() }; return entries[session] }

    private func store(_ s: String, _ e: Entry) { lock.lock(); entries[s] = e; lock.unlock() }

    /// `~/.claude/projects/*/<sid>.jsonl`
    public static func findTranscript(_ session: String, in dir: URL) -> String? {
        guard let subs = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        for d in subs {
            let p = dir.appendingPathComponent(d).appendingPathComponent(session + ".jsonl").path
            if FileManager.default.fileExists(atPath: p) { return p }
        }
        return nil
    }
}
