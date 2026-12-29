import AppKit
import DockCore

/// How a capsule click reaches its agent. Phase 1 = bring the iTerm pane forward.
/// Phase 2 will add a floating terminal attached to the session's tmux pane behind the same protocol.
protocol SessionActivator: AnyObject {
    func activate(_ s: SessionInfo, completion: @escaping (ActivationResult) -> Void)
}

enum ActivationResult: Equatable {
    case ok
    case notAuthorized          // Automation permission for iTerm denied / not yet granted
    case notFound               // pane id not in any iTerm window
    case iTermNotRunning
    case failed(String)
}

/// Talks to iTerm through `/usr/bin/osascript` run off the main thread, so a pending
/// Automation prompt (or a slow iTerm) never freezes the dock. The child is attributed to
/// Agent Dock, so macOS asks "Agent Dock wants to control iTerm" once.
final class ITerm: SessionActivator {
    static let bundleID = "com.googlecode.iterm2"
    private let queue = DispatchQueue(label: "agentdock.iterm", qos: .utility)

    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty }

    private func run(_ script: String, _ done: @escaping (Result<String, ITermError>) -> Void) {
        queue.async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            let out = Pipe(), err = Pipe()
            p.standardOutput = out; p.standardError = err
            do { try p.run() } catch { DispatchQueue.main.async { done(.failure(.other("\(error)"))) }; return }
            let o = out.fileHandleForReading.readDataToEndOfFile()
            let e = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let so = String(decoding: o, as: UTF8.self), se = String(decoding: e, as: UTF8.self)
            let r: Result<String, ITermError>
            if p.terminationStatus == 0 { r = .success(so) }
            else if se.contains("-1743") || se.localizedCaseInsensitiveContains("not authori") { r = .failure(.notAuthorized) }
            else if se.contains("-600") || se.contains("-1728") && se.contains("application") { r = .failure(.notRunning) }
            else { r = .failure(.other(se.trimmingCharacters(in: .whitespacesAndNewlines))) }
            DispatchQueue.main.async { done(r) }
        }
    }

    enum ITermError: Error { case notAuthorized, notRunning, other(String) }

    /// All sessions, grouped by tab. Never launches iTerm: callers check `isRunning` first.
    func snapshot(_ done: @escaping (Result<ITermSnapshot, ITermError>) -> Void) {
        // `tab` inside an iTerm tell block names iTerm's tab class, not the tab character.
        let script = """
        set TB to character id 9
        set LF to character id 10
        tell application id "\(Self.bundleID)"
          set out to ""
          repeat with w in windows
            set wid to id of w
            set ti to 0
            repeat with t in tabs of w
              set ti to ti + 1
              repeat with s in sessions of t
                set out to out & wid & ":" & ti & TB & (id of s) & TB & (name of s) & LF
              end repeat
            end repeat
          end repeat
          return out
        end tell
        """
        run(script) { r in
            done(r.map(ITermSnapshot.parse))
        }
    }

    func activate(_ s: SessionInfo, completion: @escaping (ActivationResult) -> Void) {
        guard isRunning else { completion(.iTermNotRunning); return }
        // Prefer the Claude pane id; otherwise find the strip and pick its sibling inside AppleScript.
        let (target, viaStrip): (String, Bool)
        if let c = s.claudePane { (target, viaStrip) = (c, false) }
        else if let p = s.stripPane { (target, viaStrip) = (p, true) }
        else { completion(.notFound); return }
        let safe = target.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let script = """
        tell application id "\(Self.bundleID)"
          repeat with w in windows
            repeat with t in tabs of w
              set ss to sessions of t
              set n to count of ss
              repeat with i from 1 to n
                if (id of item i of ss) is "\(safe)" then
                  set k to i
                  if \(viaStrip ? "true" : "false") and n > 1 then
                    if i > 1 then
                      set k to i - 1
                    else
                      set k to i + 1
                    end if
                  end if
                  select w
                  tell t to select
                  tell item k of ss to select
                  activate
                  return "ok"
                end if
              end repeat
            end repeat
          end repeat
          return "missing"
        end tell
        """
        run(script) { r in
            switch r {
            case .success(let o): completion(o.contains("ok") ? .ok : .notFound)
            case .failure(.notAuthorized): completion(.notAuthorized)
            case .failure(.notRunning): completion(.iTermNotRunning)
            case .failure(.other(let m)): completion(.failed(m))
            }
        }
    }
}
