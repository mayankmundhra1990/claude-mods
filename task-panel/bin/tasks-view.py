#!/usr/bin/python3
"""Thin side panel for one Claude session's tasks.

Reads the JSON list the task-panel mod writes for that session and redraws
whenever it changes. Click a row (or move with the arrows / j k and press
Enter) to expand its details; a click also scrolls the Claude pane back to where
that task was last updated, and a double-click renames it. The ✓ at the right edge hides a task (it comes
back if its agent reopens it); the z beside it snoozes a task for 24 hours (it comes back when the snooze
ends, or sooner if its agent moves it to another state), and "z snooze N red" under the title snoozes every
red task at once; the ✓ at the right of the counts line clears
every done task; ↶ undo brings back the last thing hidden. After a click the
keyboard goes back to the Claude pane, so typing never lands here.
"""
import curses
import json
import os
import sys
import textwrap
import csv
import subprocess
import time
from datetime import datetime

ORDER = {"red": 0, "yellow": 1, "blue": 2, "green": 3}
LABEL = {"red": "waiting on you", "yellow": "waiting on agent", "blue": "in progress", "green": "done"}
DEFAULT_DONE_HOURS = 48
DEFAULT_SNOOZE_HOURS = 24
HOUR_STEPS = [24, 48, 72, 168]


def settings_path(path):
    return path[:-5] + ".settings.json" if path.endswith(".json") else path + ".settings"


def load_settings(path):
    try:
        with open(settings_path(path)) as f:
            data = json.load(f)
        hours = data.get("doneHours", DEFAULT_DONE_HOURS)
        snooze = data.get("snoozeHours", DEFAULT_SNOOZE_HOURS)
        return {"doneHours": hours if isinstance(hours, (int, float)) and hours > 0 else DEFAULT_DONE_HOURS,
                "snoozeHours": snooze if isinstance(snooze, (int, float)) and snooze > 0 else DEFAULT_SNOOZE_HOURS}
    except (OSError, ValueError, AttributeError):
        return {"doneHours": DEFAULT_DONE_HOURS, "snoozeHours": DEFAULT_SNOOZE_HOURS}


def save_settings(path, settings):
    tmp = settings_path(path) + ".tmp"
    with open(tmp, "w") as f:
        json.dump(settings, f)
    os.replace(tmp, settings_path(path))


def names_path(path):
    return path[:-5] + ".names.json" if path.endswith(".json") else path + ".names"


def load_names(path):
    """Names the user gave tasks here (double-click), by task id. The agent keeps
    using the original name as the key; only the display changes."""
    try:
        with open(names_path(path)) as f:
            n = json.load(f)
        return n if isinstance(n, dict) else {}
    except (OSError, ValueError):
        return {}


def save_names(path, names):
    tmp = names_path(path) + ".tmp"
    with open(tmp, "w") as f:
        json.dump(names, f)
    os.replace(tmp, names_path(path))


def renamed(path, tasks):
    names = load_names(path)
    return [{**t, "name": names[t.get("id")]} if t.get("id") in names else t for t in tasks]


def goto_path(path):
    return path[:-5] + ".goto.json" if path.endswith(".json") else path + ".goto"


def load_all(path):
    try:
        with open(path) as f:
            tasks = json.load(f)
    except (OSError, ValueError):
        return []
    return renamed(path, [t for t in tasks if isinstance(t, dict)])


def export_done(path):
    """Write every finished task (hidden or expired too) to ~/Downloads as .md and .csv."""
    done = sorted((t for t in load_all(path) if t.get("state") == "green"), key=lambda t: -t.get("updatedAt", 0))
    sid = os.path.basename(path)[:8]
    stamp = datetime.now().strftime("%Y-%m-%d-%H%M")
    base = os.path.join(os.path.expanduser("~/Downloads"), f"tracker-done-{stamp}-{sid}")
    when = lambda t: datetime.fromtimestamp(t.get("updatedAt", 0) / 1000).strftime("%Y-%m-%d %H:%M")
    with open(base + ".md", "w") as f:
        f.write(f"# Completed tasks — session {sid}\n\n_exported {datetime.now():%Y-%m-%d %H:%M}_\n\n")
        f.write("| Finished | Task | Details |\n|---|---|---|\n")
        for t in done:
            detail = str(t.get("detail", "")).replace("|", "\\|").replace("\n", " ")
            f.write(f"| {when(t)} | {t.get('name', '')} | {detail} |\n")
        if not done:
            f.write("| | (none yet) | |\n")
    with open(base + ".csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["finished", "task", "details", "session"])
        for t in done:
            w.writerow([when(t), t.get("name", ""), t.get("detail", ""), sid])
    return len(done)


def load_all_raw(path):
    try:
        with open(path) as f:
            return [t for t in json.load(f) if isinstance(t, dict)]
    except (OSError, ValueError, TypeError):
        return []


def load(path, done_hours=DEFAULT_DONE_HOURS):
    try:
        with open(path) as f:
            tasks = json.load(f)
    except (OSError, ValueError):
        return []
    now = time.time()
    tasks = renamed(path, [t for t in tasks if isinstance(t, dict)])
    tasks = [t for t in tasks if t.get("state") != "green" or now - t.get("updatedAt", 0) / 1000 < done_hours * 3600]
    tasks.sort(key=lambda t: (ORDER.get(t.get("state"), 9), -t.get("updatedAt", 0)))
    return tasks


def hidden_path(path):
    return path[:-5] + ".hidden.json" if path.endswith(".json") else path + ".hidden"


def load_hidden(path):
    try:
        with open(hidden_path(path)) as f:
            data = json.load(f)
        return [h for h in data if isinstance(h, dict) and ("id" in h or "ids" in h)]
    except (OSError, ValueError):
        return []


def save_hidden(path, hidden):
    tmp = hidden_path(path) + ".tmp"
    with open(tmp, "w") as f:
        json.dump(hidden, f)
    os.replace(tmp, hidden_path(path))


def give_focus_back(keys=""):
    """After a click, return the keyboard to the Claude pane beside this strip, so
    whatever is typed next goes to Claude and not here. `keys` is sent to it
    first (F12 asks the mod to scroll to a task)."""
    me = os.environ.get("ITERM_SESSION_ID", "").split(":")[-1]
    if not me:
        return
    send_line = f'\n            tell s to write text (ASCII character 27) & "{keys}" newline no' if keys else ""
    script = f'''tell application "iTerm2"
  repeat with w in windows
    repeat with t in tabs of w
      set ids to id of sessions of t
      if ids contains "{me}" then
        repeat with s in sessions of t
          if (id of s) is not "{me}" then
            select s{send_line}
            return
          end if
        end repeat
      end if
    end repeat
  end repeat
end tell'''
    try:  # TRACKER_OSASCRIPT lets the tests capture the script instead of running it
        subprocess.Popen([os.environ.get("TRACKER_OSASCRIPT", "/usr/bin/osascript"), "-e", script],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError:
        pass


def jump(path, task):
    """Scroll the Claude pane to the call that last changed this task."""
    anchor = task.get("anchor")
    if not anchor:
        give_focus_back()
        return False
    tmp = goto_path(path) + ".tmp"
    with open(tmp, "w") as f:
        json.dump({"anchor": anchor, "at": int(time.time() * 1000)}, f)
    os.replace(tmp, goto_path(path))
    give_focus_back("[24~")  # F12
    return True


def age(ms):
    m = max(0, int((time.time() - ms / 1000) / 60))
    if m < 60:
        return f"{m}m"
    h = round(m / 60)
    return f"{h}h" if h < 48 else f"{round(h / 24)}d"


def main(scr, path):
    curses.curs_set(0)
    curses.use_default_colors()
    for i, c in enumerate([196, 220, 33, 40], start=1):  # red, yellow, blue, green
        curses.init_pair(i, c if curses.COLORS >= 256 else [1, 3, 4, 2][i - 1], -1)
    pair = {"red": 1, "yellow": 2, "blue": 3, "green": 4}
    curses.mousemask(curses.ALL_MOUSE_EVENTS | curses.REPORT_MOUSE_POSITION)
    curses.mouseinterval(0)
    scr.timeout(500)

    expanded, sel, mtime, tasks, rowmap, all_tasks = set(), 0, None, [], {}, []
    hidden = load_hidden(path)  # a stack: the last one hidden is undone first
    hover = None
    settings, settings_mtime = load_settings(path), None
    flash, flash_until = "", 0.0
    loaded_at = 0.0
    undo_drawn = False
    pending = None  # (task id, time) of a row click that may become a double-click
    editing, buf = None, ""  # task id being renamed, and the text typed so far
    script_mtime = os.stat(__file__).st_mtime
    print("\033[?1003h", end="", flush=True)  # report pointer motion, for hover
    while True:
        try:
            if os.stat(__file__).st_mtime != script_mtime:  # updated: restart in place
                print("\033[?1003l", end="", flush=True)
                curses.endwin()
                os.execv(sys.executable, [sys.executable, __file__, path])
        except OSError:
            pass
        try:
            m = os.stat(path).st_mtime
        except OSError:
            m = None
        try:
            sm = os.stat(settings_path(path)).st_mtime
        except OSError:
            sm = None
        if sm != settings_mtime:
            settings_mtime, settings, mtime = sm, load_settings(path), None  # reload list with new expiry
        if m != mtime or time.time() - loaded_at > 60:
            mtime, all_tasks, loaded_at = m, load(path, settings["doneHours"]), time.time()
        now_ms = int(time.time() * 1000)
        live = [hd for hd in hidden if not hd.get("until") or hd["until"] > now_ms]
        if len(live) != len(hidden):  # a snooze ran out: the task is back, and undo skips it
            hidden = live
            save_hidden(path, hidden)
        hidden_at, snoozed = {}, {}
        for hd in hidden:  # one task, or a group cleared together (undone together); later wins
            for i_ in hd.get("ids") or [hd.get("id")]:
                if hd.get("until"):
                    snoozed[i_] = hd
                    hidden_at.pop(i_, None)
                else:
                    hidden_at[i_] = hd.get("at", 0)
                    snoozed.pop(i_, None)
        # A hidden task comes back if its agent reopens it (any state but done) after the hide.
        # A snoozed one comes back when the snooze ends, or if its agent moves it to another state.
        tasks = [t for t in all_tasks
                 if (t.get("id") not in hidden_at
                     or (t.get("state") != "green" and t.get("updatedAt", 0) > hidden_at[t.get("id")]))
                 and (t.get("id") not in snoozed or t.get("state") != snoozed[t.get("id")].get("state"))]
        n_snoozed = sum(1 for t in all_tasks if t.get("id") in snoozed and t not in tasks)
        sel = min(sel, max(0, len(tasks) - 1))
        if pending and time.time() - pending[1] >= 0.35:  # a single click: expand and jump
            tid_ = pending[0]
            pending = None
            hit = next((t for t in tasks if t.get("id") == tid_), None)
            if hit:
                sel = tasks.index(hit)
                expanded.symmetric_difference_update({tid_})
                if not jump(path, hit):
                    flash, flash_until = "no jump point yet", time.time() + 3

        h, w = scr.getmaxyx()
        scr.erase()
        rowmap, detail_rows = {}, set()
        y = 0
        scr.addnstr(y, 0, "Tracker", w - 1, curses.A_BOLD)
        counts = [(s, sum(1 for t in tasks if t.get("state") == s)) for s in ORDER]
        x = 8
        for s, n in counts:
            if n and x < w - 3:
                scr.addnstr(y, x, f"{n}", w - 1 - x, curses.color_pair(pair[s]) | curses.A_BOLD)
                x += len(str(n)) + 1
        done_ids = [t.get("id") for t in tasks if t.get("state") == "green"]
        if done_ids:  # clear-all-done tick at the right edge of the counts line
            ca = curses.color_pair(4) | curses.A_BOLD | (curses.A_REVERSE if hover == ("clear",) else 0)
            scr.addnstr(y, w - 2, "✓", 1, ca)
        undo_label = "↶ undo"
        undo_x = w - 4 - len(undo_label)
        undo_drawn = bool(hidden) and undo_x > x
        if undo_drawn:
            scr.addnstr(y, undo_x, undo_label, len(undo_label), curses.A_BOLD | (curses.A_REVERSE if hover == ("undo",) else 0))
        zcount_x = None  # how many are snoozed, only where it fits beside undo
        if n_snoozed and x + len(f"z{n_snoozed}") < (undo_x if undo_drawn else w - 3):
            zcount_x = x
            scr.addnstr(y, x, f"z{n_snoozed}", 3, curses.A_DIM | (curses.A_REVERSE if hover == ("zcount",) else 0))
        y += 1
        hours = settings["doneHours"]
        hours_label = f"⏱ {int(hours)}h" if hours < 168 or hours % 24 else f"⏱ {int(hours // 24)}d"
        hints = {
            ("clear",): f"✓ clears all {len(done_ids)} done",
            ("export",): "⤓ download done tasks",
            ("hours",): f"done clears after {int(hours)}h",
            ("row",): "click jumps, 2× renames",
            ("zcount",): f"{n_snoozed} snoozed",
        }
        snooze_h = settings.get("snoozeHours", DEFAULT_SNOOZE_HOURS)
        if hover and hover[0] == "snooze":
            hints[hover] = f"z snoozes {int(snooze_h)}h"
        if hover and hover[0] == "tick":
            hints[hover] = "✓ hides it"

        red_ids = [t.get("id") for t in tasks if t.get("state") == "red"]
        zall_label = ""
        if red_ids and not editing and time.time() >= flash_until and hover not in hints:
            zall_label = f"z snooze {len(red_ids)} red" if w - 1 >= len(f"z snooze {len(red_ids)} red") + 1 else "z all"
        if editing:
            hint_text = "⏎ save · esc cancel"
        if editing:
            scr.addnstr(y, 0, hint_text, w - 1, curses.color_pair(4))
        elif time.time() < flash_until:
            scr.addnstr(y, 0, flash, w - 1, curses.color_pair(4))
        elif hover in hints:
            hint = hints[hover]
            scr.addnstr(y, max(0, w - 1 - len(hint)), hint, w - 1, curses.color_pair(4))
        else:
            scr.addnstr(y, 0, "─" * (w - 1), w - 1, curses.A_DIM)
            if zall_label:
                scr.addnstr(y, 0, zall_label, w - 1, curses.color_pair(2) | (curses.A_REVERSE | curses.A_BOLD if hover == ("zall",) else 0))
        y += 1
        legend = h >= 10
        footer_y = h - 3 if legend else h - 1
        bottom = footer_y  # rows the list may use
        if not tasks:
            scr.addnstr(y, 0, "No tasks yet", w - 1, curses.A_DIM)
        for i, t in enumerate(tasks):
            if y >= bottom:
                break
            st = t.get("state", "blue")
            tid = t.get("id", str(i))
            is_open = tid in expanded
            attr = curses.A_REVERSE if i == sel else 0
            scr.addnstr(y, 0, "●", 1, curses.color_pair(pair.get(st, 3)) | curses.A_BOLD)
            if tid == editing:
                box = max(1, w - 4)
                shown = (buf + "▏")[-box:]
                scr.addnstr(y, 2, shown.ljust(box), box, curses.A_REVERSE)
                rowmap[y] = i
                y += 1
                continue
            full, room = t.get("name", ""), max(2, w - 9)
            name = full if len(full) <= room else full[: room - 1] + "…"
            scr.addnstr(y, 2, name, w - 3, attr | (curses.A_BOLD if st == "red" else 0))
            scr.addnstr(y, min(w - 6, 3 + len(name)), "▾" if is_open else "▸", 1, curses.A_DIM)
            z_attr = curses.color_pair(2) | curses.A_BOLD | curses.A_REVERSE if hover == ("snooze", y) else curses.A_DIM
            scr.addnstr(y, w - 4, "z", 1, z_attr)
            tick_attr = curses.color_pair(4) | curses.A_BOLD | curses.A_REVERSE if hover == ("tick", y) else curses.A_DIM
            scr.addnstr(y, w - 2, "✓", 1, tick_attr)
            rowmap[y] = i
            y += 1
            if is_open:
                lines = [f"{LABEL.get(st, '')} · {age(t.get('updatedAt', 0))}"]
                lines += textwrap.wrap(t.get("detail", ""), max(8, w - 3)) or []
                for j, line in enumerate(lines):
                    if y >= bottom:
                        break
                    a = curses.color_pair(pair.get(st, 3)) if j == 0 else curses.A_DIM
                    scr.addnstr(y, 2, line, w - 5, a)
                    rowmap[y] = i
                    detail_rows.add(y)
                    y += 1
        export_label = "⤓ export"
        scr.addnstr(footer_y, 0, export_label, w - 1, curses.A_BOLD | (curses.A_REVERSE if hover == ("export",) else 0))
        hours_x = max(len(export_label) + 1, w - 1 - len(hours_label))
        scr.addnstr(footer_y, hours_x, hours_label, max(1, w - 1 - hours_x), curses.A_DIM | (curses.A_REVERSE if hover == ("hours",) else 0))
        if legend:  # 2x2 colour key
            names = {"red": "awaiting you", "yellow": "pending", "blue": "underway", "green": "done"}
            if w < 26:
                names["red"] = "for you"
            col = (w - 1) // 2
            for r, row in enumerate((("red", "yellow"), ("blue", "green"))):
                ly = h - 2 + r
                for c_, st in enumerate(row):
                    lx = c_ * col
                    scr.addnstr(ly, lx, "●", 1, curses.color_pair(pair[st]) | curses.A_BOLD)
                    scr.addnstr(ly, lx + 2, names[st], max(1, col - 3), curses.A_DIM)
        scr.refresh()

        scr.timeout(80 if pending else 500)
        try:
            k = scr.get_wch()
        except curses.error:
            continue
        if isinstance(k, str):
            k = ord(k) if len(k) == 1 else -1
        if k == curses.KEY_F10:  # sent by sidebar.sh close; never typed by accident
            break
        if editing and k != curses.KEY_MOUSE:
            if k in (10, 13, curses.KEY_ENTER):
                names = load_names(path)
                original = next((t.get("name") for t in load_all_raw(path) if t.get("id") == editing), None)
                if buf.strip() and buf.strip() != original:
                    names[editing] = buf.strip()
                else:
                    names.pop(editing, None)
                save_names(path, names)
                editing, mtime = None, None
                give_focus_back()
            elif k == 27:
                editing = None
                give_focus_back()
            elif k in (curses.KEY_BACKSPACE, 127, 8):
                buf = buf[:-1]
            elif k >= 32 and chr(k).isprintable() and len(buf) < 40:
                buf += chr(k)
            continue
        if k in (curses.KEY_DOWN, ord("j")):
            sel = min(sel + 1, max(0, len(tasks) - 1))
        elif k in (curses.KEY_UP, ord("k")):
            sel = max(sel - 1, 0)
        elif k in (10, 13, curses.KEY_ENTER, ord(" ")) and tasks:
            tid = tasks[sel].get("id", str(sel))
            expanded.symmetric_difference_update({tid})
        elif k == curses.KEY_MOUSE:
            try:
                _, mx, my, _, bstate = curses.getmouse()
            except curses.error:
                continue
            on_clear = my == 0 and mx >= w - 3 and any(t.get("state") == "green" for t in tasks)
            on_undo = my == 0 and undo_drawn and not on_clear and w - 4 - len("↶ undo") <= mx < w - 3
            on_tick = my in rowmap and mx >= w - 3 and my not in detail_rows
            on_snooze = my in rowmap and w - 5 <= mx < w - 3 and my not in detail_rows and tasks[rowmap[my]].get("id") != editing
            on_zall = my == 1 and bool(zall_label) and mx < len(zall_label)
            on_export = my == footer_y and mx < len("⤓ export")
            on_hours = my == footer_y and mx >= hours_x
            new_hover = (("clear",) if on_clear else ("undo",) if on_undo else ("tick", my) if on_tick
                         else ("snooze", my) if on_snooze
                         else ("zcount",) if my == 0 and zcount_x is not None and zcount_x <= mx < zcount_x + 3
                         else ("zall",) if on_zall
                         else ("export",) if on_export else ("hours",) if on_hours
                         else ("row",) if my in rowmap and my not in detail_rows else None)
            double = bstate & (curses.BUTTON1_DOUBLE_CLICKED | curses.BUTTON1_TRIPLE_CLICKED)
            if double and my in rowmap and not on_tick and not on_snooze:  # curses paired the clicks itself
                pending, editing, buf = None, tasks[rowmap[my]].get("id"), tasks[rowmap[my]].get("name", "")
                continue
            clicked = bstate & (curses.BUTTON1_CLICKED | curses.BUTTON1_PRESSED)
            if not clicked:
                hover = new_hover
                continue
            on_row = my in rowmap and not on_tick and not on_snooze
            if editing:
                if on_row and tasks[rowmap[my]].get("id") == editing:
                    continue  # clicks inside the field keep editing
                editing = None  # a click elsewhere cancels the rename
            if not on_row:
                give_focus_back()
            if on_export:
                n = export_done(path)
                flash, flash_until = f"saved {n} to Downloads", time.time() + 4
                continue
            if on_hours:
                cur = settings["doneHours"]
                nxt = next((x for x in HOUR_STEPS if x > cur), HOUR_STEPS[0])
                settings = {**settings, "doneHours": nxt}
                save_settings(path, settings)
                continue
            if on_clear:
                done = [t.get("id") for t in tasks if t.get("state") == "green"]
                hidden.append({"ids": done, "name": f"{len(done)} done", "at": int(time.time() * 1000)})
                save_hidden(path, hidden)
                hover = None
                continue
            if on_undo:
                hidden.pop()
                save_hidden(path, hidden)
                continue
            if on_zall:
                reds = [t.get("id") for t in tasks if t.get("state") == "red"]
                at = int(time.time() * 1000)
                hours_ = settings.get("snoozeHours", DEFAULT_SNOOZE_HOURS)
                hidden.append({"ids": reds, "name": f"{len(reds)} red", "at": at,
                               "until": at + int(hours_ * 3600 * 1000), "state": "red"})
                save_hidden(path, hidden)
                flash, flash_until = f"snoozed {len(reds)} · ↶ undo", time.time() + 3
                hover = None
                continue
            if on_snooze:
                t = tasks[rowmap[my]]
                at = int(time.time() * 1000)
                hours_ = settings.get("snoozeHours", DEFAULT_SNOOZE_HOURS)
                hidden.append({"id": t.get("id"), "name": t.get("name"), "at": at,
                               "until": at + int(hours_ * 3600 * 1000), "state": t.get("state")})
                save_hidden(path, hidden)
                flash, flash_until = f"snoozed {int(hours_)}h · ↶ undo", time.time() + 3
                hover = None
                continue
            if on_tick:
                t = tasks[rowmap[my]]
                hidden.append({"id": t.get("id"), "name": t.get("name"), "at": int(time.time() * 1000)})
                save_hidden(path, hidden)
                hover = None
                continue
            if bstate & (curses.BUTTON1_CLICKED | curses.BUTTON1_PRESSED | curses.BUTTON1_RELEASED) and my in rowmap:
                if bstate & curses.BUTTON1_RELEASED and not bstate & curses.BUTTON1_CLICKED:
                    continue
                sel = rowmap[my]
                tid = tasks[sel].get("id", str(sel))
                if pending and pending[0] == tid and time.time() - pending[1] < 0.35:
                    pending, editing, buf = None, tid, tasks[sel].get("name", "")
                else:
                    pending = (tid, time.time())


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: tasks-view.py <tasks.json>")
    os.environ.setdefault("ESCDELAY", "25")
    sys.stdout.write("\033]0;Tracker\007\033]1;Tracker\007")
    try:
        curses.wrapper(main, sys.argv[1])
    except KeyboardInterrupt:
        pass
    except Exception:  # keep a record, so a strip that vanishes can be diagnosed
        import traceback
        with open(os.path.expanduser("~/.claude/task-panel/viewer-crash.log"), "a") as f:
            f.write(f"--- {datetime.now():%Y-%m-%d %H:%M:%S} {sys.argv[1]}\n{traceback.format_exc()}")
        raise
