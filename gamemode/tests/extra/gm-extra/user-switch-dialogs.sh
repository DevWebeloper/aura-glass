#!/bin/bash
# Hermetic test of the two new dialogs in files/switch-to-gamescope:
#   "Game mode is running." (Back to the game / End game mode / Esc / timeout)
#   tty3 taken by another login (names the cause, offers the old logout, Cancel default)
# Nothing real runs: systemctl, loginctl, zenity, notify-send, logger, pgrep and the
# .logout script are stubs on a fail-closed PATH; XDG_RUNTIME_DIR is a temp dir.
# Each scenario sets what the zenity stub answers (rc + printed text) and asserts
# the actions that follow (rc -> action).
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../../../files/switch-to-gamescope"
[ -r "$SCRIPT" ] || { echo "no $SCRIPT"; exit 2; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
STUBS="$W/stubs" ALLOW="$W/allow" BIN="$W/bin" ST="$W/state" LOG="$W/calls.log"
mkdir -p "$STUBS" "$ALLOW" "$BIN"
for t in bash env cat dirname readlink mkdir flock seq sleep id timeout rm tr; do
    p="$(command -v "$t")" && ln -s "$p" "$ALLOW/$t"
done

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$STUBS/$1"; chmod +x "$STUBS/$1"; }
stub logger 'exit 0'
stub notify-send 'echo "notify-send $*" >> "$GM_LOG"'
stub setsid 'echo "setsid $*" >> "$GM_LOG"'
stub pgrep 'exit 1'
stub zenity 'echo "zenity $(printf "%s|" "$@")" >> "$GM_LOG"
[ -r "$GM_ST/zen_out" ] && cat "$GM_ST/zen_out"
exit "$(cat "$GM_ST/zen_rc" 2>/dev/null || echo 1)"'
stub systemctl 'echo "systemctl $*" >> "$GM_LOG"
case "$1" in
    cat) exit 0 ;;
    is-active) cat "$GM_ST/unit_state" 2>/dev/null || echo inactive ;;
    start) # the launcher would write its marker once the screen is on tty3
        mkdir -p "$XDG_RUNTIME_DIR/game-mode-keep-apps"; echo running > "$XDG_RUNTIME_DIR/game-mode-keep-apps/state" ;;
esac
exit 0'
# loginctl: show-session ID -p KEY --value reads $GM_ST/sess/ID/KEY.
stub loginctl 'echo "loginctl $*" >> "$GM_LOG"
case "$1" in
    activate) exit 0 ;;
    show-user) echo 2 ;;
    list-sessions) cat "$GM_ST/sessions" 2>/dev/null ;;
    show-session) cat "$GM_ST/sess/$2/$4" 2>/dev/null ;;
esac
exit 0'

me="$(id -un)"
pass=0 fail=0
chk() { # name, condition (eval'd), detail
    if eval "$2"; then pass=$((pass + 1)); echo "ok   $1"
    else fail=$((fail + 1)); echo "FAIL $1  [$3]"; fi
}
calls() { grep -c -- "$1" "$LOG" 2>/dev/null; true; }

# prep: fresh state. $1 = unit state; the GNOME session 2 and the game session 7 exist.
prep() {
    rm -rf "$ST" "$LOG" "$W/run"; mkdir -p "$ST/sess/2" "$W/run/game-mode-keep-apps" "$ST/sess/9" "$ST/sess/7"
    : > "$LOG"
    echo "$1" > "$ST/unit_state"
    echo wayland > "$ST/sess/2/Type"; echo yes > "$ST/sess/2/Active"
    cp "$SCRIPT" "$BIN/switch-to-gamescope"; chmod +x "$BIN/switch-to-gamescope"
    { echo '#!/bin/bash'; echo 'echo "LOGOUT-STUB-RAN confirmed=${GAME_MODE_CONFIRMED:-}" >> "$GM_LOG"'; } > "$BIN/switch-to-gamescope.logout"
    chmod +x "$BIN/switch-to-gamescope.logout"
}
game_running() { echo 7 > "$W/run/game-mode-keep-apps/game-session"; echo running > "$W/run/game-mode-keep-apps/state"; }
tty3_busy() { # a live login of someone on tty3 (session 9)
    printf '2 %s %s seat0\n9 %s %s seat0\n' "$(id -u)" "$me" "$(id -u)" "$me" > "$ST/sessions"
    echo tty2 > "$ST/sess/2/TTY"; echo tty3 > "$ST/sess/9/TTY"
    echo "$me" > "$ST/sess/9/Name"; echo active > "$ST/sess/9/State"
}
zen() { echo "$1" > "$ST/zen_rc"; if [ -n "${2:-}" ]; then printf '%s\n' "$2" > "$ST/zen_out"; else rm -f "$ST/zen_out"; fi; }
click() {
    (cd "$W" && env -i PATH="$STUBS:$ALLOW" HOME="$W" XDG_RUNTIME_DIR="$W/run" GM_LOG="$LOG" GM_ST="$ST" \
        GMKA_OWN_SCOPE=1 "$@" bash "$BIN/switch-to-gamescope" > "$W/out.txt" 2>&1)
    RC=$?
}
stops() { calls 'systemctl stop'; }
starts() { calls 'systemctl start'; }

echo "## A. unit already running: the dialog"
prep active; game_running; zen 0; click
chk "A1 Back (rc0): activates game session 7" '[ "$(calls "loginctl activate 7")" = 1 ]' "$(cat "$LOG")"
chk "A2 Back: no stop, no start" '[ "$(stops)" = 0 ] && [ "$(starts)" = 0 ]' "$(cat "$LOG")"
chk "A3 Back: rc 0" '[ "$RC" = 0 ]' "rc=$RC"
chk "A4 asks 'Game mode is running.'" 'grep -q "Game mode is running\." "$LOG"' "$(grep zenity "$LOG")"
chk "A5 buttons: Back to the game / End game mode / Cancel" 'grep -q -- "--ok-label=Back to the game|" "$LOG" && grep -q -- "--extra-button=End game mode|" "$LOG" && grep -q -- "--cancel-label=Cancel|" "$LOG"' "$(grep zenity "$LOG")"
chk "A6 dialog asked exactly once" '[ "$(calls "^zenity")" = 1 ]' "$(cat "$LOG")"

prep active; game_running; zen 1 "End game mode"; click
chk "B1 End game mode (rc1 + label): systemctl stop of the unit" 'grep -q "^systemctl stop --no-ask-password game-mode-keep-apps.service" "$LOG"' "$(cat "$LOG")"
chk "B2 End: does not switch to the game" '[ "$(calls "loginctl activate")" = 0 ]' "$(cat "$LOG")"
chk "B3 End: rc 0, nothing started" '[ "$RC" = 0 ] && [ "$(starts)" = 0 ]' "rc=$RC"

prep active; game_running; zen 1 ""; click
chk "C1 Esc/Cancel (rc1, no output): nothing" '[ "$(stops)" = 0 ] && [ "$(calls "loginctl activate")" = 0 ] && [ "$(starts)" = 0 ]' "$(cat "$LOG")"
chk "C2 Esc: rc 0" '[ "$RC" = 0 ]' "rc=$RC"

prep active; game_running; zen 5 ""; click
chk "D1 timeout (rc5): nothing" '[ "$(stops)" = 0 ] && [ "$(calls "loginctl activate")" = 0 ]' "$(cat "$LOG")"
chk "D2 timeout: rc 0" '[ "$RC" = 0 ]' "rc=$RC"

prep active; game_running; zen 5 "End game mode"; click
chk "D3 timeout that still printed the label: nothing (only rc 1 counts)" '[ "$(stops)" = 0 ] && [ "$(calls "loginctl activate")" = 0 ]' "$(cat "$LOG")"
prep active; game_running; zen 255 "End game mode"; click
chk "D4 zenity crash (rc255): nothing" '[ "$(stops)" = 0 ] && [ "$(calls "loginctl activate")" = 0 ]' "$(cat "$LOG")"

prep active; game_running; zen 1 "something else"; click
chk "D5 unknown output with rc1: nothing" '[ "$(stops)" = 0 ] && [ "$(calls "loginctl activate")" = 0 ]' "$(cat "$LOG")"

prep activating; zen 1 "End game mode"; click   # no game-session id yet
chk "E1 starting up, no game session id: notify, no dialog, nothing stopped" '[ "$(calls "^zenity")" = 0 ] && [ "$(stops)" = 0 ] && [ "$(calls "already starting")" = 1 ] && [ "$RC" = 0 ]' "$(cat "$LOG")"

prep active; game_running; rm -f "$STUBS/zenity"; click
chk "E2 no zenity installed: old behaviour, goes back to the game" '[ "$(calls "loginctl activate 7")" = 1 ] && [ "$RC" = 0 ]' "$(cat "$LOG")"
stub zenity 'echo "zenity $(printf "%s|" "$@")" >> "$GM_LOG"
[ -r "$GM_ST/zen_out" ] && cat "$GM_ST/zen_out"
exit "$(cat "$GM_ST/zen_rc" 2>/dev/null || echo 1)"'

echo "## F. tty3 busy: cause named, old logout offered, Cancel default"
prep inactive; tty3_busy; zen 0; click
chk "F1 Log out (rc0): the old logout script runs, confirmed" 'grep -q "LOGOUT-STUB-RAN confirmed=1" "$LOG"' "$(cat "$LOG")"
chk "F2 Log out: game mode is not started" '[ "$(starts)" = 0 ]' "$(cat "$LOG")"
chk "F3 dialog names the cause (tty3, session 9)" 'grep "^zenity" "$LOG" | grep -q "tty3, session 9"' "$(grep zenity "$LOG")"
chk "F4 Cancel is the default" 'grep "^zenity" "$LOG" | grep -q -- "--default-cancel|"' "$(grep zenity "$LOG")"
chk "F5 buttons: Log out / Cancel" 'grep -q -- "--ok-label=Log out|" "$LOG" && grep -q -- "--cancel-label=Cancel|" "$LOG"' "$(grep zenity "$LOG")"
chk "F6 asked once (the logout script does not ask again)" '[ "$(calls "^zenity")" = 1 ]' "$(cat "$LOG")"

prep inactive; tty3_busy; zen 1 ""; click
chk "G1 Cancel (rc1): no logout, no start" '[ "$(calls LOGOUT-STUB)" = 0 ] && [ "$(starts)" = 0 ]' "$(cat "$LOG")"
chk "G2 Cancel: notifies the cause, rc 1" '[ "$RC" = 1 ] && grep -q "notify-send.*tty3" "$LOG"' "rc=$RC $(cat "$LOG")"

prep inactive; tty3_busy; zen 5 ""; click
chk "H1 timeout (rc5): no logout, no start, rc 1" '[ "$(calls LOGOUT-STUB)" = 0 ] && [ "$(starts)" = 0 ] && [ "$RC" = 1 ]' "rc=$RC $(cat "$LOG")"

prep inactive; tty3_busy; zen 0; rm -f "$BIN/switch-to-gamescope.logout"; click
chk "H2 Log out chosen but .logout missing: notify, rc 1, no start" '[ "$RC" = 1 ] && [ "$(starts)" = 0 ] && [ "$(calls "^zenity")" = 0 ]' "rc=$RC $(cat "$LOG")"

echo "## I. unchanged: the entry question (GAME_MODE_CONFIRMED does not skip it)"
prep inactive; zen 1 ""; click GAME_MODE_CONFIRMED=1
chk "I1 not busy, Esc on the entry question: asked once, nothing started" '[ "$(calls "^zenity")" = 1 ] && grep -q "Keep GNOME open?" "$LOG" && [ "$(starts)" = 0 ] && [ "$RC" = 0 ]' "rc=$RC $(cat "$LOG")"
prep inactive; zen 1 "Close GNOME"; click GAME_MODE_CONFIRMED=1
chk "I2 'Close GNOME' runs the logout script, confirmed" 'grep -q "LOGOUT-STUB-RAN confirmed=1" "$LOG"' "$(cat "$LOG")"

echo "## J. GAME_MODE_CHOICE: the Helper asked, so zenity stays quiet"
# unit_state active = game mode running; inactive = not running. A stray zenity
# would answer Esc, so a dialog that wrongly opens shows as a counted call.
ZEN_BODY='echo "zenity $(printf "%s|" "$@")" >> "$GM_LOG"
[ -r "$GM_ST/zen_out" ] && cat "$GM_ST/zen_out"
exit "$(cat "$GM_ST/zen_rc" 2>/dev/null || echo 1)"'
nozen() { [ "$(calls "^zenity")" = 0 ]; }

prep active; game_running; zen 1 ""; click GAME_MODE_CHOICE=back
chk "J1 running + back: activates the game session, no zenity" '[ "$(calls "loginctl activate 7")" = 1 ] && nozen && [ "$(stops)" = 0 ] && [ "$RC" = 0 ]' "$(cat "$LOG")"
prep active; game_running; zen 1 ""; click GAME_MODE_CHOICE=end
chk "J2 running + end: systemctl stop, no zenity, no activate" 'grep -q "^systemctl stop --no-ask-password game-mode-keep-apps.service" "$LOG" && nozen && [ "$(calls "loginctl activate")" = 0 ] && [ "$RC" = 0 ]' "$(cat "$LOG")"
prep active; game_running; rm -f "$STUBS/zenity"; click GAME_MODE_CHOICE=end
chk "J3 running + end, zenity not installed: still stops" 'grep -q "^systemctl stop" "$LOG" && [ "$RC" = 0 ]' "$(cat "$LOG")"
stub zenity "$ZEN_BODY"
prep activating; zen 1 ""; click GAME_MODE_CHOICE=end   # no game session id yet
chk "J4 starting up (no game session id) + end: nothing stopped, as without a choice" '[ "$(stops)" = 0 ] && nozen && [ "$(calls "already starting")" = 1 ]' "$(cat "$LOG")"

prep inactive; zen 1 ""; click GAME_MODE_CHOICE=keep
chk "J5 not running + keep: starts game mode, no zenity, no logout" '[ "$(starts)" = 1 ] && nozen && ! grep -q LOGOUT-STUB "$LOG"' "$(cat "$LOG")"
prep inactive; zen 1 ""; click GAME_MODE_CHOICE=close
chk "J6 not running + close: old logout script runs confirmed, nothing started, no zenity" 'grep -q "LOGOUT-STUB-RAN confirmed=1" "$LOG" && [ "$(starts)" = 0 ] && nozen' "$(cat "$LOG")"
prep inactive; zen 1 ""; rm -f "$BIN/switch-to-gamescope.logout"; click GAME_MODE_CHOICE=close
chk "J7 close but .logout missing: notify, rc 1, nothing started, no zenity" '[ "$RC" = 1 ] && [ "$(starts)" = 0 ] && nozen && grep -q "notify-send.*is missing" "$LOG"' "rc=$RC $(cat "$LOG")"
prep inactive; zen 1 ""; click GAME_MODE_CHOICE=close GAME_MODE_CONFIRMED=1
chk "J8 close + GAME_MODE_CONFIRMED=1: same logout, confirmed" 'grep -q "LOGOUT-STUB-RAN confirmed=1" "$LOG" && nozen' "$(cat "$LOG")"
prep inactive; zen 1 ""; click GAME_MODE_CHOICE=keep GAME_MODE_CONFIRMED=1
chk "J9 keep + GAME_MODE_CONFIRMED=1: still starts, no zenity" '[ "$(starts)" = 1 ] && nozen' "$(cat "$LOG")"
prep inactive; zen 1 ""; rm -f "$STUBS/zenity"; click GAME_MODE_CHOICE=keep
chk "J10 keep, zenity not installed: starts" '[ "$(starts)" = 1 ]' "$(cat "$LOG")"
stub zenity "$ZEN_BODY"
prep inactive; tty3_busy; zen 1 ""; click GAME_MODE_CHOICE=keep
chk "J11 keep with tty3 busy: the fallback question still comes (error dialogs stay zenity), nothing started" '[ "$(calls "^zenity")" = 1 ] && grep "^zenity" "$LOG" | grep -q "tty3, session 9" && [ "$(starts)" = 0 ]' "$(cat "$LOG")"
prep inactive; tty3_busy; zen 1 ""; click GAME_MODE_CHOICE=close
chk "J12 close with tty3 busy: the fallback comes before any logout, nothing started" '[ "$(calls "^zenity")" = 1 ] && [ "$(calls LOGOUT-STUB)" = 0 ] && [ "$(starts)" = 0 ]' "$(cat "$LOG")"

echo "## K. mismatch: the state changed after the answer, so the normal question is asked"
prep active; game_running; zen 0; click GAME_MODE_CHOICE=keep
chk "K1 running + keep: logged, asks the running question, OK = back to the game" 'grep -q "GAME_MODE_CHOICE=keep" "$W/out.txt" && [ "$(calls "^zenity")" = 1 ] && grep -q "Game mode is running" "$LOG" && [ "$(calls "loginctl activate 7")" = 1 ] && [ "$(starts)" = 0 ]' "$(cat "$LOG")"
prep active; game_running; zen 1 "End game mode"; click GAME_MODE_CHOICE=close
chk "K2 running + close: logged, asks the running question, its End answer is honoured, no logout" 'grep -q "GAME_MODE_CHOICE=close" "$W/out.txt" && [ "$(calls "^zenity")" = 1 ] && grep -q "^systemctl stop" "$LOG" && ! grep -q LOGOUT-STUB "$LOG"' "$(cat "$LOG")"
prep active; game_running; zen 1 ""; click GAME_MODE_CHOICE=keep
chk "K3 running + keep + Esc: nothing happens" '[ "$(calls "^zenity")" = 1 ] && [ "$(calls "loginctl activate")" = 0 ] && [ "$(stops)" = 0 ] && [ "$(starts)" = 0 ]' "$(cat "$LOG")"
prep inactive; zen 0; click GAME_MODE_CHOICE=back
chk "K4 not running + back: logged, asks the entry question, OK = starts" 'grep -q "GAME_MODE_CHOICE=back" "$W/out.txt" && [ "$(calls "^zenity")" = 1 ] && grep -q "Keep GNOME open?" "$LOG" && [ "$(starts)" = 1 ]' "$(cat "$LOG")"
prep inactive; zen 1 ""; click GAME_MODE_CHOICE=end
chk "K5 not running + end + Esc: asked, nothing started, nothing stopped" 'grep -q "GAME_MODE_CHOICE=end" "$W/out.txt" && [ "$(calls "^zenity")" = 1 ] && [ "$(starts)" = 0 ] && [ "$(stops)" = 0 ]' "$(cat "$LOG")"
prep inactive; zen 1 "Close GNOME"; click GAME_MODE_CHOICE=end
chk "K6 not running + end + zenity Close GNOME: its answer is honoured" 'grep -q "LOGOUT-STUB-RAN confirmed=1" "$LOG" && [ "$(stops)" = 0 ]' "$(cat "$LOG")"

echo "## L. junk values are ignored: zenity as before"
for junk in KEEP "keep " " keep" Keep 1 true yes "" "keep;close" "close
keep"; do
    label="$(printf %q "$junk")"
    prep inactive; zen 1 ""; click "GAME_MODE_CHOICE=$junk"
    chk "L1 not running, '$label' + Esc: entry question asked once, nothing started" '[ "$(calls "^zenity")" = 1 ] && grep -q "Keep GNOME open?" "$LOG" && [ "$(starts)" = 0 ] && [ "$RC" = 0 ]' "$(cat "$LOG")"
    prep inactive; zen 0; click "GAME_MODE_CHOICE=$junk"
    chk "L2 not running, '$label' + OK: asked once, then starts" '[ "$(calls "^zenity")" = 1 ] && [ "$(starts)" = 1 ]' "$(cat "$LOG")"
    prep active; game_running; zen 1 ""; click "GAME_MODE_CHOICE=$junk"
    chk "L3 running, '$label' + Esc: running question asked once, nothing done" '[ "$(calls "^zenity")" = 1 ] && grep -q "Game mode is running" "$LOG" && [ "$(calls "loginctl activate")" = 0 ] && [ "$(stops)" = 0 ]' "$(cat "$LOG")"
    prep active; game_running; zen 1 "End game mode"; click "GAME_MODE_CHOICE=$junk"
    chk "L4 running, '$label' + zenity End: still ends via its own answer" '[ "$(calls "^zenity")" = 1 ] && grep -q "^systemctl stop" "$LOG"' "$(cat "$LOG")"
done

echo "## M. a keep answer never acts silently at the re-check before the marker"
# Steam runs on the desktop; while it closes, game mode comes up by another way.
stub pgrep 'S="$GM_ST"
if [ ! -e "$S/pg_done" ]; then
    if [ -e "$S/pg_seen" ]; then
        echo > "$S/pg_done"; echo active > "$S/unit_state"
        mkdir -p "$XDG_RUNTIME_DIR/game-mode-keep-apps"
        echo 7 > "$XDG_RUNTIME_DIR/game-mode-keep-apps/game-session"; echo running > "$XDG_RUNTIME_DIR/game-mode-keep-apps/state"
        exit 1
    fi
    echo > "$S/pg_seen"; exit 0
fi
exit 1'
prep inactive; zen 1 ""; click GAME_MODE_CHOICE=keep
chk "M1 keep, game mode came up meanwhile: the running question is asked (once), Esc = nothing" '[ "$(calls "^zenity")" = 1 ] && grep -q "Game mode is running" "$LOG" && [ "$(calls "loginctl activate")" = 0 ] && [ "$(stops)" = 0 ] && [ "$(starts)" = 0 ]' "$(cat "$LOG")"
chk "M2 the running game mode marker was not deleted" '[ "$(cat "$W/run/game-mode-keep-apps/state")" = running ]' "$(cat "$LOG")"
prep inactive; zen 1 "End game mode"; rm -f "$ST/pg_seen" "$ST/pg_done"; click GAME_MODE_CHOICE=keep
chk "M3 keep, came up meanwhile, zenity End: its own answer ends it" '[ "$(calls "^zenity")" = 1 ] && grep -q "^systemctl stop" "$LOG"' "$(cat "$LOG")"
prep inactive; zen 0; rm -f "$ST/pg_seen" "$ST/pg_done"; click GAME_MODE_CHOICE=keep
chk "M4 keep, came up meanwhile, zenity OK: back to the game" '[ "$(calls "loginctl activate 7")" = 1 ] && [ "$(starts)" = 0 ]' "$(cat "$LOG")"
stub pgrep 'exit 1'

echo "user-switch-dialogs: $pass passed, $fail failed"
[ "$fail" = 0 ]
