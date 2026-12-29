import Foundation
import Testing
@testable import DockCore

@Suite struct AgentColors {
    func row(_ c: String, _ sid: String = "s") -> String { #"{"type":"agent-color","agentColor":"\#(c)","sessionId":"\#(sid)"}"# + "\n" }
    let noise = #"{"type":"assistant","message":{"content":"he said \"agentColor\":\"blue\" in a quote"}}"# + "\n"

    @Test func lastRowWins() {
        let t = row("green") + noise + row("purple") + noise
        #expect(AgentColorScan.lastColor(in: Array(t.utf8)) == .purple)
    }
    @Test func ignoresMentionsOutsideAgentColorRows() {
        let fake = #"{"type":"user","text":"\"agentColor\":\"red\""}"# + "\n"
        #expect(AgentColorScan.lastColor(in: Array((row("cyan") + fake).utf8)) == .cyan)
        #expect(AgentColorScan.lastColor(in: Array(fake.utf8)) == nil)
        #expect(AgentColorScan.lastColor(in: Array(row("chartreuse").utf8)) == nil)   // unknown name
        #expect(AgentColorScan.lastColor(in: []) == nil)
    }
    @Test func everyClaudeName() {
        for c in AgentColor.allCases {
            #expect(AgentColorScan.lastColor(in: Array(row(c.rawValue).utf8)) == c)
        }
    }

    func tmpProjects() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dock-colors-\(UUID().uuidString)")
        let proj = root.appendingPathComponent("-Users-x-Proj")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        return (root, proj.appendingPathComponent("sid-1.jsonl"))
    }
    func append(_ url: URL, _ s: String) throws {
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let h = try FileHandle(forWritingTo: url); try h.seekToEnd(); try h.write(contentsOf: Data(s.utf8)); try h.close()
    }

    @Test func incrementalScanReadsOnlyAppendedBytes() throws {
        let (root, file) = try tmpProjects()
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = AgentColorCache(projectsDir: root, minInterval: 0)
        cache.chunkSize = 64                       // force many chunks, rows straddling chunk edges
        #expect(cache.refresh("missing") == nil)   // no transcript: neutral
        try append(file, String(repeating: noise, count: 20) + row("green") + String(repeating: noise, count: 20))
        #expect(cache.refresh("sid-1") == .green)
        let size1 = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as! NSNumber
        #expect(cache.entry("sid-1")?.offset == size1.uint64Value)
        #expect(cache.entry("sid-1")?.path == file.path)
        // nothing new: colour kept
        #expect(cache.refresh("sid-1") == .green)
        // a resume re-appends the row with a new colour
        try append(file, noise + row("red"))
        #expect(cache.refresh("sid-1") == .red)
        // a row split across two appends is still found (overlap re-read)
        let r = row("pink")
        let cut = r.index(r.startIndex, offsetBy: 30)
        try append(file, String(r[..<cut]))
        #expect(cache.refresh("sid-1") == .red)
        try append(file, String(r[cut...]))
        #expect(cache.refresh("sid-1") == .pink)
        // truncated/replaced file: rescanned from the start
        try Data((noise + row("blue")).utf8).write(to: file)
        #expect(cache.refresh("sid-1") == .blue)
    }

    @Test func nonBlockingLookupFillsInBackground() async throws {
        let (root, file) = try tmpProjects()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(file, row("orange"))
        let cache = AgentColorCache(projectsDir: root, minInterval: 10)
        #expect(cache.color(for: "sid-1") == nil)  // first call returns at once, scan scheduled
        for _ in 0..<100 where cache.entry("sid-1") == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(cache.color(for: "sid-1") == .orange)
        try append(file, row("cyan"))
        #expect(cache.color(for: "sid-1") == .orange)  // throttled: not re-read within 10 s
    }
}
