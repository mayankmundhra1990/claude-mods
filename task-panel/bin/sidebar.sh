#!/bin/zsh
# sidebar.sh open|close|status|resize <iterm-session-uuid> <tasks.json> [width]
# A thin iTerm split to the right of the given iTerm session, showing that
# Claude session's tasks. Opens one at a time (a lock), because sizing works by
# moving the divider with iTerm's ⌃⌘←/→ keys, which go to the front window.
# Closes by telling the viewer to quit (q), so iTerm never asks to confirm.
set -u
action=$1 sid=$2 file=$3 width=${4:-24}
here=${0:A:h}
viewer="/usr/bin/python3 ${here}/tasks-view.py ${file}"
state="${file%.json}.pane"
lock="${file:h}/.sidebar.lock"

find_session='on findSession(theId)
  tell application "iTerm2"
    repeat with w in windows
      set wid to id of w
      set ti to 0
      repeat with t in tabs of w
        set ti to ti + 1
        set si to 0
        repeat with s in sessions of t
          set si to si + 1
          if id of s is theId then return {session si of tab ti of window id wid, window id wid}
        end repeat
      end repeat
    end repeat
  end tell
  return missing value
end findSession'

size_pane='on sizePane(vid, tid, wanted)
  repeat with attempt from 1 to 8
    set r to my findSession(vid)
    if r is missing value then return 0
    tell application "iTerm2"
      select (item 2 of r)
      activate
      delay 0.3
      select (item 1 of r)
      delay 0.3
      set delta to (columns of (item 1 of (my findSession(vid)))) - wanted
    end tell
    if delta is 0 then exit repeat
    tell application "System Events"
      if delta > 0 then
        repeat delta times
          key code 124 using {control down, command down}
          delay 0.01
        end repeat
      else
        repeat (-delta) times
          key code 123 using {control down, command down}
          delay 0.01
        end repeat
      end if
    end tell
    delay 0.7
  end repeat
  set c to my findSession(tid)
  if c is not missing value then tell application "iTerm2" to select (item 1 of c)
  tell application "iTerm2" to return columns of (item 1 of (my findSession(vid)))
end sizePane'

pane_exists() {
  [[ -f $state ]] || return 1
  [[ $(osascript -e "$find_session
    if findSession(\"$(<$state)\") is missing value then return \"no\"
    return \"yes\"" 2>/dev/null) == yes ]]
}

take_lock() {
  local i
  for i in {1..120}; do
    mkdir $lock 2>/dev/null && return 0
    # a lock older than 2 minutes is stale
    [[ -n $(find $lock -maxdepth 0 -mmin +2 2>/dev/null) ]] && rmdir $lock 2>/dev/null
    sleep 0.5
  done
  return 1
}

case $action in
  status)
    pane_exists && echo open || echo closed ;;
  close)
    if pane_exists; then
      osascript -e "$find_session
        set r to findSession(\"$(<$state)\")
        tell application \"iTerm2\" to tell (item 1 of r) to write text ((ASCII character 27) & \"[21~\") newline no" >/dev/null 2>&1
    fi
    rm -f $state
    echo closed ;;
  resize)
    pane_exists || { echo closed; exit 0; }
    take_lock || { echo "busy" >&2; exit 1; }
    trap 'rmdir $lock 2>/dev/null' EXIT
    osascript -e "$find_session
$size_pane
return sizePane(\"$(<$state)\", \"$sid\", $width)"
    echo open ;;
  open)
    if pane_exists; then echo open; exit 0; fi
    take_lock || { echo "busy" >&2; exit 1; }
    trap 'rmdir $lock 2>/dev/null' EXIT
    vid=$(osascript -e "$find_session
$size_pane
set c to findSession(\"$sid\")
if c is missing value then return \"ERR no iTerm session $sid\"
try
  tell application \"iTerm2\" to tell (item 1 of c) to set v to (split vertically with profile \"Tracker Strip\" command \"$viewer\")
on error
  tell application \"iTerm2\" to tell (item 1 of c) to set v to (split vertically with default profile command \"$viewer\")
end try
tell application \"iTerm2\" to set name of v to \"Tracker\"
tell application \"iTerm2\" to set vid to id of v
try
  sizePane(vid, \"$sid\", $width)
end try
return vid" 2>&1)
    if [[ $vid == ERR* || -z $vid || $vid == *error* ]]; then echo "$vid" >&2; exit 1; fi
    print -r -- $vid > $state
    echo open ;;
  *) echo "usage: sidebar.sh open|close|status|resize <iterm-session-uuid> <tasks.json> [width]" >&2; exit 2 ;;
esac
