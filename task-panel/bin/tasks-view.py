#!/usr/bin/python3
"""Thin side panel for one Claude session's tasks.

Reads the JSON list the task-panel mod writes for that session and redraws
whenever it changes. Click a row (or move with the arrows / j k and press
Enter) to expand its details. The ✓ at the right edge hides a task for good
(x on the keyboard); the ✓ at the right of the counts line clears every done
task (c); ↶ undo at the top, or u, brings back the last thing hidden.
q closes the panel.
"""
import curses
import json
import os
import sys
import textwrap
import time

ORDER = {"red": 0, "yellow": 1, "blue": 2, "green": 3}
LABEL = {"red": "waiting on you", "yellow": "waiting on agent", "blue": "in progress", "green": "done"}
GREEN_TTL = 24 * 3600


def load(path):
    try:
        with open(path) as f:
            tasks = json.load(f)
    except (OSError, ValueError):
        return []
    now = time.time()
    tasks = [t for t in tasks if isinstance(t, dict)]
    tasks = [t for t in tasks if t.get("state") != "green" or now - t.get("updatedAt", 0) / 1000 < GREEN_TTL]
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
        if m != mtime:
            mtime, all_tasks = m, load(path)
        hidden_ids = set()
        for hd in hidden:  # one task, or a group cleared together (undone together)
            hidden_ids.update(hd.get("ids") or [hd.get("id")])
        tasks = [t for t in all_tasks if t.get("id") not in hidden_ids]
        sel = min(sel, max(0, len(tasks) - 1))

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
        if hidden and undo_x > x:
            scr.addnstr(y, undo_x, undo_label, len(undo_label), curses.A_BOLD | (curses.A_REVERSE if hover == ("undo",) else 0))
        y += 1
        if hover == ("clear",):
            hint = f"✓ clears all {len(done_ids)} done"
            scr.addnstr(y, max(0, w - 1 - len(hint)), hint, w - 1, curses.color_pair(4))
        else:
            scr.addnstr(y, 0, "─" * (w - 1), w - 1, curses.A_DIM)
        y += 1
        legend = h >= 10
        bottom = h - 3 if legend else h - 1  # rows the list may use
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
            name = t.get("name", "")[: max(1, w - 8)]
            scr.addnstr(y, 2, name, w - 3, attr | (curses.A_BOLD if st == "red" else 0))
            scr.addnstr(y, min(w - 4, 3 + len(name)), "▾" if is_open else "▸", 1, curses.A_DIM)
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

        k = scr.getch()
        if k == -1:
            continue
        if k in (ord("q"), ord("Q")):
            print("\033[?1003l", end="", flush=True)
            return
        if k in (ord("u"), ord("U")) and hidden:
            hidden.pop()
            save_hidden(path, hidden)
            continue
        if k in (ord("c"), ord("C")):
            done = [t.get("id") for t in tasks if t.get("state") == "green"]
            if done:
                hidden.append({"ids": done, "name": f"{len(done)} done"})
                save_hidden(path, hidden)
            continue
        if k in (ord("x"), curses.KEY_DC) and tasks:
            hidden.append({"id": tasks[sel].get("id"), "name": tasks[sel].get("name")})
            save_hidden(path, hidden)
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
            on_undo = my == 0 and hidden and not on_clear and w - 4 - len("↶ undo") <= mx < w - 3
            on_tick = my in rowmap and mx >= w - 3 and my not in detail_rows
            new_hover = ("clear",) if on_clear else ("undo",) if on_undo else ("tick", my) if on_tick else None
            clicked = bstate & (curses.BUTTON1_CLICKED | curses.BUTTON1_PRESSED)
            if not clicked:
                hover = new_hover
                continue
            if on_clear:
                done = [t.get("id") for t in tasks if t.get("state") == "green"]
                hidden.append({"ids": done, "name": f"{len(done)} done"})
                save_hidden(path, hidden)
                hover = None
                continue
            if on_undo:
                hidden.pop()
                save_hidden(path, hidden)
                continue
            if on_tick:
                t = tasks[rowmap[my]]
                hidden.append({"id": t.get("id"), "name": t.get("name")})
                save_hidden(path, hidden)
                hover = None
                continue
            if bstate & (curses.BUTTON1_CLICKED | curses.BUTTON1_PRESSED | curses.BUTTON1_RELEASED) and my in rowmap:
                if bstate & curses.BUTTON1_RELEASED and not bstate & curses.BUTTON1_CLICKED:
                    continue
                sel = rowmap[my]
                tid = tasks[sel].get("id", str(sel))
                expanded.symmetric_difference_update({tid})


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: tasks-view.py <tasks.json>")
    os.environ.setdefault("ESCDELAY", "25")
    sys.stdout.write("\033]0;Tracker\007\033]1;Tracker\007")
    try:
        curses.wrapper(main, sys.argv[1])
    except KeyboardInterrupt:
        pass
