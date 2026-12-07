#!/usr/bin/env fish
# Checks the Linux queue bridge against a running NaviVibe.
# Start the app, play a playlist of 6 or more songs, then:  fish tools/test_queue_bridge.fish
# It jumps, removes one song and moves one, so use a queue you can spare.
# Needs: busctl, jq. playerctl is optional.

set -g failed 0

function pass
    echo "PASS  $argv"
end

function fail
    echo "FAIL  $argv"
    set -g failed (math $failed + 1)
end

for tool in busctl jq
    if not command -q $tool
        echo "FAIL  $tool is not installed"
        exit 1
    end
end

if set -q XDG_RUNTIME_DIR
    set -g dir "$XDG_RUNTIME_DIR/navivibe"
else
    set -g dir "$HOME/.cache/navivibe"
end
set -g file "$dir/queue.json"

if not test -f $file
    echo "FAIL  $file does not exist (is NaviVibe running and playing?)"
    exit 1
end

function field
    jq -r $argv[1] $file
end

echo "== queue file"
set -l pid (field .pid)
if kill -0 $pid 2>/dev/null
    pass "written by a running process (pid $pid)"
else
    fail "pid $pid is not running: stale file"
end
if jq -e '.version == 1 and (.tracks | type) == "array" and (.currentIndex | type) == "number" and (.shuffle | type) == "boolean"' $file >/dev/null
    pass "schema"
else
    fail "schema"
end
echo "      current index "(field .currentIndex)", shuffle "(field .shuffle)", loop "(field .loop)
echo "      first titles:"
jq -r '.tracks[:8] | to_entries[] | "        \(.key)  \(.value.title)"' $file

if test (stat -c %a $dir) = 700
    pass "folder mode 700"
else
    fail "folder mode is "(stat -c %a $dir)
end
if test (stat -c %a $file) = 600
    pass "file mode 600"
else
    fail "file mode is "(stat -c %a $file)
end

echo "== nothing secret"
if grep -Eq 'u=|[?&]t=|[?&]s=|token|password|https?://' $file
    fail "the file matches u= t= s= token password or an address (check whether it is only a song title)"
else
    pass "no u= t= s= token password or address"
end

echo "== covers"
set -l cover (jq -r '[.tracks[].coverPath | select(. != null)][0] // empty' $file)
if test -n "$cover"; and test -s "$cover"
    pass "a cover file exists: $cover"
else
    fail "no coverPath yet (wait a few seconds; offline it is expected)"
end

echo "== control interface"
set -l control (jq -r '.controlBus // empty' $file)
if test -z "$control"
    fail "no controlBus in the file: another instance owns it, or no D-Bus"
    echo "== $failed failed"
    exit 1
end
if busctl --user introspect $control /com/navivibe/Control 2>/dev/null | grep -q GoToIndex
    pass "$control /com/navivibe/Control is visible"
else
    fail "introspect $control /com/navivibe/Control"
end

function call
    busctl --user call (field .controlBus) /com/navivibe/Control com.navivibe.Control $argv >/dev/null
    sleep 1
end

set -l count (field '.tracks | length')
if test $count -lt 6
    fail "need 6 or more songs in the queue, found $count"
else
    set -l want (field '.tracks[3].id')
    call GoToIndex i 3
    if test (field '.tracks[.currentIndex].id') = $want
        pass "GoToIndex 3 plays that track"
    else
        fail "GoToIndex 3"
    end

    set -l gone (field '.tracks[5].id')
    set -l before (field '.tracks | length')
    call RemoveAt i 5
    if test (field '.tracks | length') = (math $before - 1); and test (field '.tracks[5].id // ""') != $gone
        pass "RemoveAt 5"
    else
        fail "RemoveAt 5"
    end

    set -l moved (field '.tracks[4].id')
    call Move ii 4 1
    if test (field '.tracks[1].id') = $moved
        pass "Move 4 to 1"
    else
        fail "Move 4 to 1"
    end

    set -l sum (sha256sum $file | string split ' ')[1]
    call GoToIndex i 9999
    if busctl --user status $control >/dev/null 2>&1
        pass "a bad index is ignored and the app is still there"
    else
        fail "the app went away after a bad index"
    end
end

if command -q playerctl
    echo "== MPRIS"
    set -l p com.navivibe.audio
    if playerctl -p $p metadata >/dev/null 2>&1
        pass "playerctl metadata"
    else
        fail "playerctl metadata"
    end

    set -l loop (playerctl -p $p loop)
    playerctl -p $p loop Playlist
    sleep 1
    if test (playerctl -p $p loop) = Playlist; and test (field .loop) = playlist
        pass "LoopStatus writes"
    else
        fail "LoopStatus writes"
    end
    playerctl -p $p loop $loop

    set -l volume (playerctl -p $p volume)
    playerctl -p $p volume 0.5
    sleep 1
    if string match -q '0.5*' (playerctl -p $p volume)
        pass "Volume writes and reads back"
    else
        fail "Volume writes and reads back"
    end
    playerctl -p $p volume $volume

    set -l before (playerctl -p $p position)
    sleep 3
    set -l after (playerctl -p $p position)
    if test (math "$after - $before") -ge 2
        pass "Position advances (it must be playing)"
    else
        fail "Position stayed at $after (is it playing?)"
    end

    playerctl -p $p position 10+
    sleep 1
    if test (math (playerctl -p $p position)" - $after") -ge 8
        pass "relative Seek"
    else
        fail "relative Seek"
    end

    playerctl -p $p shuffle Toggle
    sleep 2
    if test (string lower (playerctl -p $p shuffle)) = on -a (field .shuffle) = true
        pass "Shuffle writes (on)"
    else if test (string lower (playerctl -p $p shuffle)) = off -a (field .shuffle) = false
        pass "Shuffle writes (off)"
    else
        fail "Shuffle writes"
    end
    playerctl -p $p shuffle Toggle
end

echo "== $failed failed"
test $failed -eq 0
