#!/usr/bin/env python3
"""End-to-end test of bin/tasks-view.py in a pseudo-terminal.

Runs on macOS or Linux (e.g. a Linux box over SSH). iTerm is faked: ITERM_SESSION_ID is set
and TRACKER_OSASCRIPT points at a stub that records each AppleScript instead
of running it, so the code paths that talk to iTerm are exercised too. The
recorded scripts land in $OUT/scripts/ so the Mac can syntax-check them with
osacompile afterwards.

    python3 tests/viewer_test.py            # exit 0 = all passed
"""
import json
import os
import pty
import select
import shutil
import signal
import struct
import sys
import tempfile
import time
import fcntl
import termios

HERE = os.path.dirname(os.path.abspath(__file__))
VIEWER = os.path.join(HERE, "..", "bin", "tasks-view.py")
W, H = 24, 20
NOW = int(time.time() * 1000)

work = os.environ.get("OUT") or tempfile.mkdtemp(prefix="tracker-test-")
shutil.rmtree(work, ignore_errors=True)
os.makedirs(os.path.join(work, "home", "Downloads"))
os.makedirs(os.path.join(work, "home", ".claude", "task-panel"))
os.makedirs(os.path.join(work, "scripts"))
home = os.path.join(work, "home")
tasks_file = os.path.join(home, ".claude", "task-panel", "s.json")
crash_log = os.path.join(home, ".claude", "task-panel", "viewer-crash.log")
stub = os.path.join(work, "osascript-stub")
with open(stub, "w") as f:
    f.write(f'#!/bin/sh\nprintf "%s" "$2" > "{work}/scripts/$(date +%s%N)-$$.applescript"\n')
os.chmod(stub, 0o755)

TASKS = [
    {"id": "a:long", "name": "Extraordinarily long name", "state": "red", "detail": "needs you",
     "source": "agent", "updatedAt": NOW, "anchor": "toolu_LONG"},
    {"id": "a:short", "name": "Short", "state": "blue", "detail": "working", "source": "agent",
     "updatedAt": NOW - 1000},
    {"id": "a:done1", "name": "Done one", "state": "green", "detail": "evidence", "source": "agent",
     "updatedAt": NOW - 2000, "anchor": "toolu_D1"},
    {"id": "a:old", "name": "Old done", "state": "green", "detail": "30h ago", "source": "agent",
     "updatedAt": NOW - 30 * 3600 * 1000},
]
with open(tasks_file, "w") as f:
    json.dump(TASKS, f)

failures = []


def check(name, ok, info=""):
    print(("PASS " if ok else "FAIL ") + name + (f"  ({info})" if info and not ok else ""))
    if not ok:
        failures.append(name)


env = dict(os.environ, TERM="xterm-256color", HOME=home, ITERM_SESSION_ID="w0t0p1:FAKE-STRIP-ID",
           TRACKER_OSASCRIPT=stub, ESCDELAY="25")
pid, fd = pty.fork()
if pid == 0:
    os.execve(sys.executable, [sys.executable, VIEWER, tasks_file], env)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", H, W, 0, 0))
os.kill(pid, signal.SIGWINCH)
screen = b""


def pump(t=0.6):
    global screen
    end = time.time() + t
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.05)
        if r:
            try:
                screen += os.read(fd, 65536)
            except OSError:
                return


def alive():
    try:
        got, _ = os.waitpid(pid, os.WNOHANG)
        return got == 0
    except ChildProcessError:
        return False


import curses as _c
_c.setupterm("xterm-256color")
SGR = (_c.tigetstr("kmous") or b"").startswith(b"\x1b[<")  # Linux terminfo: SGR 1006; macOS: X10


def click(x, y):  # press then release, in the encoding this system's terminfo expects
    if SGR:
        os.write(fd, f"\x1b[<0;{x + 1};{y + 1}M".encode()); time.sleep(0.02)
        os.write(fd, f"\x1b[<0;{x + 1};{y + 1}m".encode())
    else:
        os.write(fd, b"\x1b[M" + bytes([32, 33 + x, 33 + y])); time.sleep(0.02)
        os.write(fd, b"\x1b[M" + bytes([35, 33 + x, 33 + y]))


def scripts():
    d = os.path.join(work, "scripts")
    return [open(os.path.join(d, n)).read() for n in sorted(os.listdir(d))]


def fresh():
    global screen
    screen = b""


def side(name):
    p = tasks_file[:-5] + name
    return json.load(open(p)) if os.path.exists(p) else None


def still_ok(step):
    check(f"{step}: viewer still running", alive())
    check(f"{step}: no crash logged", not os.path.exists(crash_log),
          open(crash_log).read()[-400:] if os.path.exists(crash_log) else "")


pump(1.2)
text = screen.decode("utf-8", "replace")
check("renders header", "Tracker" in text)
check("long name ends in …", "…" in text and "Extraordinarily long name" not in text)
check("30h-old done hidden at 48h? no: still shown", "Old done" in text)
still_ok("start")

# Rows: y=2 red "Extraordinarily…", y=3 blue "Short", y=4 green "Done one", y=5 green "Old done"
n0 = len(scripts())
fresh(); click(4, 2); pump(0.9)
goto = side(".goto.json")
check("single click writes the jump point", goto and goto.get("anchor") == "toolu_LONG", goto)
new = scripts()[n0:]
check("single click sends F12 to the Claude pane", any("[24~" in s and "select s" in s for s in new), new)
check("single click expands the row", "needs you" in screen.decode("utf-8", "replace"))
still_ok("single click")

n0 = len(scripts())
fresh(); click(4, 5); pump(0.9)  # row 0 is expanded (2 detail lines), so Short is at y=5
check("no anchor: says so", b"no jump point" in screen)
check("no anchor: still hands focus back", len(scripts()) > n0)
still_ok("click without anchor")

# Double-click rename (row 0 is now expanded: rows y=2 name, y=3-4 detail, so Short is lower; use row 0)
fresh(); click(4, 2); pump(0.08); click(4, 2); pump(0.5)
check("double click opens the editor", "save" in screen.decode("utf-8", "replace"))
os.write(fd, b"\x7f" * 40 + "Renamed task".encode() + b"\r"); pump(0.8)
check("rename saved", (side(".names.json") or {}).get("a:long") == "Renamed task", side(".names.json"))
check("renamed name shown", b"Renamed task" in screen)
still_ok("rename")

fresh(); click(4, 2); pump(0.08); click(4, 2); pump(0.5)
os.write(fd, "zzz".encode()); pump(0.2); os.write(fd, b"\x1b"); pump(0.6)
check("Esc cancels a rename", (side(".names.json") or {}).get("a:long") == "Renamed task")
still_ok("rename cancel")

fresh(); click(4, 2); pump(0.08); click(4, 2); pump(0.5)
os.write(fd, b"\x7f" * 40 + b"\r"); pump(0.6)
check("empty rename restores the original", "a:long" not in (side(".names.json") or {}))
still_ok("rename reset")

# Both clicks of a double-click arriving in one read (iTerm can deliver them so)
def press_release(x, y):
    if SGR:
        return f"\x1b[<0;{x + 1};{y + 1}M\x1b[<0;{x + 1};{y + 1}m".encode()
    return b"\x1b[M" + bytes([32, 33 + x, 33 + y]) + b"\x1b[M" + bytes([35, 33 + x, 33 + y])
# Linux ncurses keeps only the first event of such a burst (a scripting artefact:
# a person's two clicks arrive ~100 ms apart, covered above), so macOS only.
if not SGR:
    fresh(); os.write(fd, press_release(4, 2) * 2); pump(0.6)
    os.write(fd, b"\x7f" * 40 + b"Burst\r"); pump(0.8)
    check("burst double-click renames", (side(".names.json") or {}).get("a:long") == "Burst", side(".names.json"))
    still_ok("burst double-click")
    fresh(); os.write(fd, press_release(4, 2) * 2); pump(0.6); os.write(fd, b"\x7f" * 40 + b"\r"); pump(0.6)

for ch in b"qxdeuh":
    os.write(fd, bytes([ch]))
pump(0.6)
check("stray letters do nothing", alive() and "a:long" not in (side(".names.json") or {}))

fresh(); click(W - 2, 0); pump(0.8)
hid = side(".hidden.json") or []
check("clear-all ✓ hides done tasks", any(set(h.get("ids") or []) >= {"a:done1", "a:old"} for h in hid), hid)
still_ok("clear all")
fresh(); click(16, 0); pump(0.8)
check("undo brings them back", not (side(".hidden.json") or []))
still_ok("undo")

fresh(); click(1, H - 3); pump(0.8)
outs = os.listdir(os.path.join(home, "Downloads"))
check("export writes .md and .csv", any(o.endswith(".md") for o in outs) and any(o.endswith(".csv") for o in outs), outs)
still_ok("export")

fresh(); click(W - 3, H - 3); pump(0.8)
st = json.load(open(tasks_file[:-5] + ".settings.json")) if os.path.exists(tasks_file[:-5] + ".settings.json") else {}
check("⏱ click cycles 48h → 72h", st.get("doneHours") == 72, st)
still_ok("hours")

# Snooze: the z beside the row's ✓ hides the task until the snooze ends (row 0 is always y=2)
with open(tasks_file[:-5] + ".settings.json", "w") as f:
    json.dump({"doneHours": 72, "snoozeHours": 2.5 / 3600}, f)  # 2.5 s, so expiry can be watched
pump(0.8)
fresh(); click(W - 4, 2); pump(0.8)
hid = side(".hidden.json") or []
sn = [h for h in hid if h.get("id") == "a:long" and h.get("until")]
check("z snoozes the task", sn and sn[-1].get("state") == "red" and sn[-1]["until"] > sn[-1]["at"], hid)
check("snoozed task leaves the list", b"Extraordinaril" not in screen and b"noozed" in screen, screen[-600:])
check("snooze did not jump or rename", not os.path.exists(tasks_file[:-5] + ".names.json") or "a:long" not in (side(".names.json") or {}))
still_ok("snooze")
fresh(); pump(3.0)
check("snooze ends: task back", b"Extraordinaril" in screen)
check("ended snooze is pruned", not any(h.get("until") for h in (side(".hidden.json") or [])), side(".hidden.json"))
still_ok("snooze expiry")
with open(tasks_file[:-5] + ".settings.json", "w") as f:
    json.dump({"doneHours": 72}, f)  # back to the 24 h default
pump(0.8)
fresh(); click(W - 4, 2); pump(0.8)
sn = [h for h in (side(".hidden.json") or []) if h.get("until")]
check("default snooze is 24 h", sn and abs(sn[-1]["until"] - sn[-1]["at"] - 24 * 3600 * 1000) < 1000, sn)
fresh(); click(W - 4 - len("↶ undo"), 0); pump(0.8)
check("undo wakes a snoozed task", not (side(".hidden.json") or []) and b"Extraordinaril" in screen, side(".hidden.json"))
still_ok("snooze undo")
# The agent moving a snoozed task to another state brings it back early
fresh(); click(W - 4, 2); pump(0.8)
t2 = json.load(open(tasks_file)); t2[0]["state"] = "blue"; t2[0]["updatedAt"] = int(time.time() * 1000)
with open(tasks_file, "w") as f:
    json.dump(t2, f)
fresh(); pump(1.2)
check("state change wakes a snoozed task", b"Extraordinaril" in screen)
still_ok("snooze wake on change")

# Snooze all red: "z snooze N red" under the title (task a:long was moved to blue above, so add reds)
t3 = json.load(open(tasks_file))
t3 += [{"id": "a:r1", "name": "Red one", "state": "red", "detail": "", "source": "agent", "updatedAt": NOW},
       {"id": "a:r2", "name": "Red two", "state": "red", "detail": "", "source": "agent", "updatedAt": NOW}]
with open(tasks_file, "w") as f:
    json.dump(t3, f)
def move(x, y):  # pointer motion with no button, so hover moves off whatever it was on
    if SGR:
        os.write(fd, f"\x1b[<35;{x + 1};{y + 1}M".encode())
    else:
        os.write(fd, b"\x1b[M" + bytes([67, 33 + x, 33 + y]))
move(10, H - 5)
fresh(); pump(1.2)
check("snooze-all offered for the reds", b"snooze 2 red" in screen, screen[-400:])
fresh(); click(2, 1); pump(0.8)
grp = [h for h in (side(".hidden.json") or []) if h.get("until") and set(h.get("ids") or []) == {"a:r1", "a:r2"}]
check("snooze-all snoozes every red task together", grp and grp[-1].get("state") == "red", side(".hidden.json"))
check("snooze-all: reds leave the list", b"Red one" not in screen and b"Red two" not in screen)
still_ok("snooze all")
fresh(); pump(4.0)
check("no reds left: snooze-all not offered", b"snooze 2 red" not in screen)

# Resize, then quit the way sidebar.sh close does (F10)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", H, 18, 0, 0)); os.kill(pid, signal.SIGWINCH); pump(0.6)
still_ok("narrow resize")
os.write(fd, b"\x1b[21~"); pump(1.0)
try:
    _, status = os.waitpid(pid, 0)
except ChildProcessError:
    status = 0
check("F10 quits cleanly", os.WIFEXITED(status) and os.WEXITSTATUS(status) == 0, status)
check("no crash logged at all", not os.path.exists(crash_log))

print(f"\n{'ALL PASSED' if not failures else str(len(failures)) + ' FAILED'} · scripts in {work}/scripts")
sys.exit(1 if failures else 0)
