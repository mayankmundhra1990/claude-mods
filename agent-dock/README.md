# Agent Dock

A native macOS app that keeps a small floating dock of your running Claude Code sessions on screen, over every app and Space, full-screen ones included. Each session is one capsule in that chat's own `/color`.

![mockup](mockup/agent-dock-mockup.png)

- **State at a glance:** a slow pulse means it needs you, a spinning ring means it's working, a blink means it's waiting, an amber "!" means it's stuck, a tick means it just finished, and a dimmed dot means it's idle. The badge counts the tasks waiting on you.
- **Click a capsule** and that session's iTerm screen floats in beside the dock, with its task list next to it. It's a live mirror: what you type goes to the session, and the Space doesn't change. Minimise it, click the capsule again, or click into another app to put it away. **Open in iTerm** takes you to the real window.
- **Move it:** drag it along its edge, or across the screen to another edge. The right-click menu has Edge, Compact mode (a thin rail of dots), Glass (See-through / Frosted), Reset position, Open at login and Quit.
- **Liquid Glass look:** the background and the capsules are see-through.

It reads the files that the [task-panel](../task-panel) mod writes in `~/.claude/task-panel/` (task lists, plus `<session>.status.json` for running, idle and waiting-on-you), so install that mod first. It needs iTerm2 and macOS 26 or later for the glass; older versions get a plain blur.

## Build

```bash
cd agent-dock/app
./build.sh          # → build/Agent Dock.app
./build.sh test     # unit tests
open "build/Agent Dock.app"
```

`build.sh` uses SwiftPM with the Command Line Tools, and works around a stale PackageDescription in some CLT installs. The first time you click a capsule, macOS asks to let Agent Dock control iTerm (Automation).

`app/demo/make_demo.py <tmpdir>` writes fake sessions; run the app with `--args --dir <tmpdir>` to see them.
