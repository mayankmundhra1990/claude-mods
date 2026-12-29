import AppKit

/// In-process AppleScript to iTerm for the floating terminal: one compiled script with handlers,
/// called with Apple-event parameters (no osascript process per poll, no string escaping).
/// NSAppleScript is used on the main thread only, so every handler carries a short Apple-event
/// timeout: a hung iTerm costs the dock a few seconds, not the default two minutes.
final class ITermBridge {
    struct Location: Equatable { var window: Int32; var tab: Int32; var session: String }
    struct Screen: Equatable { var text: String; var columns: Int; var rows: Int }
    enum Failure: Error, Equatable { case notAuthorized, missing, other(String) }

    private static let source = """
    on locate(sid)
      with timeout of 3 seconds
      tell application id "com.googlecode.iterm2"
        repeat with w in windows
          set ti to 0
          repeat with t in tabs of w
            set ti to ti + 1
            repeat with s in sessions of t
              if (id of s) is sid then return {id of w, ti}
            end repeat
          end repeat
        end repeat
      end tell
      end timeout
      return {}
    end locate

    on readat(wid, ti, sid)
      with timeout of 3 seconds
      tell application id "com.googlecode.iterm2"
        tell session id sid of tab ti of window id wid
          return {contents, columns, rows}
        end tell
      end tell
      end timeout
    end readat

    on writeat(wid, ti, sid, txt)
      with timeout of 3 seconds
      tell application id "com.googlecode.iterm2"
        tell session id sid of tab ti of window id wid
          write text txt without newline
        end tell
      end tell
      end timeout
      return true
    end writeat
    """

    private lazy var script: NSAppleScript? = {
        let s = NSAppleScript(source: Self.source)
        var err: NSDictionary?
        if s?.compileAndReturnError(&err) != true { NSLog("AgentDock: script compile failed \(String(describing: err))"); return nil }
        return s
    }()

    private func call(_ handler: String, _ args: [NSAppleEventDescriptor]) -> Result<NSAppleEventDescriptor, Failure> {
        guard let script else { return .failure(.other("script did not compile")) }
        let ev = NSAppleEventDescriptor(eventClass: 0x61736372 /* 'ascr' */, eventID: 0x70736272 /* 'psbr' */,
                                        targetDescriptor: .currentProcess(), returnID: -1 /* auto */, transactionID: 0)
        ev.setDescriptor(NSAppleEventDescriptor(string: handler), forKeyword: 0x736E616D /* 'snam' */)
        let list = NSAppleEventDescriptor.list()
        for (i, a) in args.enumerated() { list.insert(a, at: i + 1) }
        ev.setDescriptor(list, forKeyword: 0x2D2D2D2D /* keyDirectObject '----' */)
        var err: NSDictionary?
        let r = script.executeAppleEvent(ev, error: &err)
        if let err {
            let n = (err[NSAppleScript.errorNumber] as? Int) ?? 0
            if n == -1743 { return .failure(.notAuthorized) }
            if n == -1728 || n == -1719 { return .failure(.missing) }
            if n == -1712 { return .failure(.other("not responding")) }
            return .failure(.other("\(n) \(err[NSAppleScript.errorMessage] ?? "")"))
        }
        return .success(r)
    }

    func locate(_ session: String) -> Result<Location, Failure> {
        call("locate", [NSAppleEventDescriptor(string: session)]).flatMap { d in
            guard d.numberOfItems >= 2, let w = d.atIndex(1), let t = d.atIndex(2) else { return .failure(.missing) }
            return .success(Location(window: w.int32Value, tab: t.int32Value, session: session))
        }
    }

    private func args(_ l: Location) -> [NSAppleEventDescriptor] {
        [NSAppleEventDescriptor(int32: l.window), NSAppleEventDescriptor(int32: l.tab), NSAppleEventDescriptor(string: l.session)]
    }

    func read(_ l: Location) -> Result<Screen, Failure> {
        call("readat", args(l)).flatMap { d in
            guard d.numberOfItems >= 3 else { return .failure(.missing) }
            return .success(Screen(text: d.atIndex(1)?.stringValue ?? "",
                                   columns: Int(d.atIndex(2)?.int32Value ?? 0), rows: Int(d.atIndex(3)?.int32Value ?? 0)))
        }
    }

    func write(_ l: Location, _ text: String) -> Result<Void, Failure> {
        call("writeat", args(l) + [NSAppleEventDescriptor(string: text)]).map { _ in () }
    }
}
