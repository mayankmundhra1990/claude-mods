# claude-mods — Tasks tracker strip for Claude Code

Each Claude Code window gets its **own** thin task list down the right edge of the
terminal, so you can see at a glance what every agent is doing:

| colour | state | meaning |
|---|---|---|
| 🔴 | `waiting_on_user` | needs your answer, approval, login or file |
| 🟡 | `waiting_on_agent` | queued, or waiting on a background agent / timer / deploy |
| 🔵 | `in_progress` | being worked on right now |
| 🟢 | `done` | finished (clears after 48 h by default; per-session setting) |

Sorted red → yellow → blue → green. Click a task to expand its details; the **✓** on the
right edge hides a task for good, and **↶ undo** at the top brings it back.

## How it works

- `task-panel/hooks/register.tsx` is a Claude Code **mod** (function hooks). It gives the
  model a `track` tool (`name`, `state`, `detail`), adds a standing instruction telling
  every session to keep its list current, and mirrors Claude's built-in task list
  (TaskCreate/TaskUpdate/TodoWrite) as a backstop. Each session's list is saved with the
  conversation and written to `~/.claude/task-panel/<session-id>.json`.
- On macOS in **iTerm2**, `bin/sidebar.sh` opens a 24-column iTerm split beside the
  window running `bin/tasks-view.py` (a small curses viewer that redraws when the file
  changes). A split is used instead of Claude Code's own docked pane because that only
  docks at 110+ columns, and two side-by-side windows on a 13" laptop are ~100 each.
  iTerm's AppleScript cannot set a split's width, so the script moves the divider with
  iTerm's ⌃⌘←/→ shortcut until the strip is exactly 24 columns (opens are serialized
  with a lock). It closes by sending `q` to the viewer, so iTerm never asks to confirm.
- Outside iTerm (or over SSH on another machine) it falls back to Claude Code's own
  pane, which docks beside the chat from 110 columns and sits above the prompt below that.

## Install

From a terminal:
```
claude plugin marketplace add mayankmundhra1990/claude-mods
claude plugin install task-panel@mayank-mods
```
or inside Claude Code: `/plugin install task-panel --marketplace mayankmundhra1990/claude-mods`

Then, in any session that is already running, type `/reload-plugins`; new sessions load it
by themselves. Requirements: Claude Code 2.1.358 or newer; for the side strip, macOS +
iTerm2, with Accessibility permission for iTerm (it presses iTerm's divider shortcut).

**Recommended:** add the iTerm profile that titles the strip "Tracker" and stops iTerm
asking before it closes:
```
curl -fsSL https://raw.githubusercontent.com/mayankmundhra1990/claude-mods/main/task-panel/bin/iterm-tracker-profile.json \
  -o ~/Library/Application\ Support/iTerm2/DynamicProfiles/tracker-strip.json
```
(Without it the strip falls back to iTerm's default profile.)

## Controls

- `/tracker` in a Claude window: hide / show its strip
- ⌘⇧↩ in the Claude pane: peek (maximize the Claude pane), again to restore
- In the strip: click a task to expand it **and scroll the Claude pane back to where that
  task was last updated** (the strip sends F12 to the Claude pane; the mod catches it and
  scrolls, since Claude Code only scrolls on the person's own input). **Double-click** a
  task to rename it (⏎ saves, esc cancels, an empty name restores the original; the agent
  keeps using the original name). Names too long for the strip end in "…". The ✓ at a task's right edge hides it (it
  comes back if its agent reopens it); the ✓ at the right of the counts line clears every
  done task; ↶ undo brings back the last thing hidden. After any click the keyboard
  returns to the Claude pane, so typing never lands in the strip.
- A 2×2 legend at the bottom: ● for you · ● pending · ● underway · ● done
- Footer **⤓ export** (or `/tracker export`): saves every completed task of the
  session, including hidden and expired ones, to `~/Downloads` as `.md` and `.csv`
- Footer **⏱ 48h**: done tasks clear automatically after this many hours (default 48).
  Click to cycle 24h / 48h / 72h / 7d, or type `/tracker hours N`. The setting is **per
  session** (kept in `~/.claude/task-panel/<session-id>.settings.json`, so it survives a resume)

## Rule for every agent (put in `~/.claude/CLAUDE.md`)

Add an item when the user asks for something; before ending every turn put each item in
its true state (a question or approval → red; nothing you stopped stays blue); names are
1-2 words and are the key (reuse to update); track work the user would recognise, not
every step; subagents don't track, the parent tracks for them.

## Developing

Live strips reload their code the moment a file changes, so edit a staging copy and let
the gate promote it:

```
rm -rf /tmp/tp-stage && mkdir /tmp/tp-stage && cp -R task-panel /tmp/tp-stage/
# edit /tmp/tp-stage/task-panel ...
/tmp/tp-stage/task-panel/tests/gate.sh
```

`tests/gate.sh` runs the viewer suite (`tests/viewer_test.py`, a pseudo-terminal driver
with iTerm faked) on the Mac and on a Linux box over SSH, compiles every AppleScript the
viewer generated, runs `claude plugin validate` and `claude plugin test`, and copies to the
live folder only if all of it passes. Put the Linux box's ssh host name in
`TRACKER_TEST_HOST` or `~/.config/task-panel/test-host`.

