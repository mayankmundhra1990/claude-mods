#!/usr/bin/env python3
"""Write fake status/task files for the mockup's scene 1 into a TEMP dir (never ~/.claude/task-panel).
Usage: make_demo.py <dir>   then   open -n "Agent Dock.app" --args --dir <dir>"""
import json, os, sys, time
d = sys.argv[1]
assert ".claude/task-panel" not in os.path.abspath(d), "use a temp dir"
os.makedirs(d, exist_ok=True)
now = int(time.time() * 1000); M = 60_000
def status(sid, name, turn, since, last, prompt=None, error=None):
    json.dump({"v": 1, "session": sid, "name": name, "cwd": f"/tmp/{name}", "iterm": None, "pid": None,
               "turn": turn, "turnSince": now - since, "lastActivity": now - last, "prompt": prompt,
               "error": error, "updatedAt": now - last}, open(f"{d}/{sid}.status.json", "w"))
def tasks(sid, rows):
    json.dump([{"id": f"a:{n}", "name": n, "state": s, "detail": "", "source": "agent", "updatedAt": now - ago}
               for n, s, ago in rows], open(f"{d}/{sid}.json", "w"))
status("d-backend", "Backend", "idle", 2*M, 2*M);           tasks("d-backend", [("Send APK", "red", 2*M), ("App tests", "blue", 9*M)])
status("d-frontend", "Frontend", "running", 5*M, 3000); tasks("d-frontend", [("editing signup form", "blue", M)])
status("d-android", "Android", "running", 8*M, 2000);   tasks("d-android", [("building APK", "blue", 2*M)])
status("d-video", "Video", "running", 20*M, 14*M)
status("d-deploy", "Website", "idle", 30*M, 30*M);  tasks("d-deploy", [("Worker deploy", "yellow", 4*M)])
status("d-done", "Finance", "idle", 5000, 5000)
status("d-mac", "Mac Admin", "idle", 3*60*M, 3*60*M)
print("wrote", len(os.listdir(d)), "files to", d)
