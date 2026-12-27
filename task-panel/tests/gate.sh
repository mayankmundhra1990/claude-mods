#!/bin/bash
# Release gate for task-panel. Edit a staging copy, never the live folder
# (live strips reload their code the moment a file changes):
#
#   rm -rf /tmp/tp-stage && mkdir /tmp/tp-stage && cp -R ~/Claude/claude-mods/task-panel /tmp/tp-stage/
#   ...edit /tmp/tp-stage/task-panel...
#   /tmp/tp-stage/task-panel/tests/gate.sh          # copies to live only if every check passes
#
# Checks: viewer suite on the Mac and on a Linux box, every AppleScript the
# viewer generated compiles, plugin validate + test.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
live="$HOME/Claude/claude-mods/task-panel"
[ "$here" = "$live" ] && { echo "Run this from a staging copy, not the live folder."; exit 2; }
fail=0
# The Linux test box: an ssh host name, from $TRACKER_TEST_HOST or ~/.config/task-panel/test-host
host="${TRACKER_TEST_HOST:-$(cat "$HOME/.config/task-panel/test-host" 2>/dev/null)}"
[ -n "$host" ] || { echo "Set TRACKER_TEST_HOST (or ~/.config/task-panel/test-host) to an ssh host to test on."; exit 2; }

echo "== Mac viewer suite"
OUT=/tmp/tp-out-mac python3 "$here/tests/viewer_test.py" | grep -v '^PASS' || true
OUT=/tmp/tp-out-mac python3 "$here/tests/viewer_test.py" >/dev/null || fail=1

echo "== Linux viewer suite ($host)"
COPYFILE_DISABLE=1 tar --no-xattrs -C "$(dirname "$here")" -cf - "$(basename "$here")" |
  ssh -o ConnectTimeout=10 "$host" 'rm -rf ~/tracker-test && mkdir -p ~/tracker-test && tar -C ~/tracker-test -xf - &&
    cd ~/tracker-test/'"$(basename "$here")"' && OUT=$HOME/tracker-test/out python3 tests/viewer_test.py | grep -v "^PASS"; exit ${PIPESTATUS[0]}' || fail=1
rm -rf /tmp/tp-out-linux && mkdir -p /tmp/tp-out-linux
ssh "$host" 'tar -C ~/tracker-test/out -cf - scripts' 2>/dev/null | tar -C /tmp/tp-out-linux -xf - 2>/dev/null

echo "== AppleScript compile"
for f in /tmp/tp-out-mac/scripts/* /tmp/tp-out-linux/scripts/*; do
  [ -f "$f" ] && { osacompile -o /tmp/tp-gate.scpt "$f" >/dev/null 2>&1 || { echo "does not compile: $f"; fail=1; }; }
done
rm -f /tmp/tp-gate.scpt

echo "== plugin validate + test"
claude plugin validate "$here" 2>&1 | tail -1 | grep -q 'passed' || { echo "validate failed"; fail=1; }
claude plugin test "$here" 2>&1 | grep -q ' 0 fail' || { echo "plugin test failed"; fail=1; }

if [ $fail -ne 0 ]; then echo; echo "GATE FAILED: live copy left unchanged."; exit 1; fi
for f in bin/tasks-view.py bin/sidebar.sh hooks/register.tsx types/index.d.ts tests/viewer_test.py tests/gate.sh tests/panel.test.tsx; do
  cp "$here/$f" "$live/$f"
done
echo; echo "GATE PASSED: copied to $live (strips restart themselves; sessions pick up mod changes on /reload-plugins)."
