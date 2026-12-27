# claude-mods — Tasks tracker strip for Claude Code

Each Claude Code window gets its **own** thin task list down the right edge of the
terminal, so you can see at a glance what every agent is doing:

| colour | state | meaning |
|---|---|---|
| 🔴 | `waiting_on_user` | needs your answer, approval, login or file |
| 🟡 | `waiting_on_agent` | queued, or waiting on a background agent / timer / deploy |
| 🔵 | `in_progress` | being worked on right now |
| 🟢 | `done` | finished (drops off after 24 h) |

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

```
git clone https://github.com/<owner>/claude-mods ~/Claude/claude-mods
claude plugin marketplace add ~/Claude/claude-mods
claude plugin install task-panel@mayank-mods
```
In a session that is already running, type `/reload-plugins`. New sessions load it by
themselves. Requirements: Claude Code 2.1.358 or newer; for the side strip, macOS +
iTerm2 with Accessibility permission for iTerm (used to press the divider shortcut).

Optional, recommended: add an iTerm Dynamic Profile so the strip is titled "Tracker"
and never prompts on close — save this as
`~/Library/Application Support/iTerm2/DynamicProfiles/tracker-strip.json`:
```json
{ "Profiles": [ { "Name": "Tracker Strip", "Guid": "7A3E0C2B-TRACKER-STRIP-0001",
  "Dynamic Profile Parent Name": "Default", "Title Components": 1,
  "Prompt Before Closing 2": 0, "Close Sessions On End": true } ] }
```
(The script opens the strip with that profile; if it is missing, edit `sidebar.sh` back
to `split vertically with default profile`.)

## Controls

- `/tracker` in a Claude window: hide / show its strip
- ⌘⇧↩ in the Claude pane: peek (maximize the Claude pane), again to restore
- In the strip: click or ↑↓/j k + Enter to expand; ✓ or `x` hides; ↶ undo or `u`; `q` closes

## Rule for every agent (put in `~/.claude/CLAUDE.md`)

Add an item when the user asks for something; before ending every turn put each item in
its true state (a question or approval → red; nothing you stopped stays blue); names are
1-2 words and are the key (reuse to update); track work the user would recognise, not
every step; subagents don't track, the parent tracks for them.
