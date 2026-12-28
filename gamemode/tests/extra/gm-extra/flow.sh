#!/bin/bash
# Full flow, all on stubs and a fake root:
#   switch-to-gamescope (keep) -> root-hook start + launcher (fake session 7) -> freeze
#   -> combo swap to GNOME (thaw) -> combo swap back (freeze) -> combo long (systemd-run call)
#   -> end-gnome.sh (End GNOME answer) -> launcher ends -> root-hook stop (no GNOME: chvt 1)
# Nothing real is called: PATH holds only stubs plus a few coreutils; no uinput, no sudo.
# combo.py compares a session's User with os.getuid(), which no stub can fake, so the
# fake user's uid here is the real one of whoever runs this.
GM_TUID="${GM_TUID:-$(id -u)}"
source "$(dirname "${BASH_SOURCE[0]}")/../gm-tests/common.sh"
X="$GM_WORK"
COMBO_DIR=$PROD   # combo.py and end-gnome.sh sit in the add-on root
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "PASS  $1"; }
bad() { fail=$((fail+1)); echo "FAIL  $1${2:+  ($2)}"; }
chk() { if eval "$2"; then ok "$1"; else bad "$1" "$3"; fi; }

# ---- flow-specific stubs (in front of the shared ones) ------------------------
FS=$X/flow-stubs; rm -rf "$FS"; mkdir -p "$FS"
cat >"$FS/systemctl" <<'EOF'
#!/bin/bash
# Wraps the shared systemctl stub. Starting the game unit runs what systemd would:
# root-hook start (ExecStartPre), then the launcher in a new game session 7.
H=@H@
S="${GM_ST:?}"
if [ "${1:-}" = --user ] && [ "${2:-}" = show-environment ]; then echo "WAYLAND_DISPLAY=wayland-0"; exit 0; fi
case " $* " in
 *" start "*game-mode-keep-apps.service*)
   "$H/stubs/systemctl" "$@"; rc=$?
   if [ "$rc" = 0 ] && [ ! -e "$S/flow_started" ]; then
     touch "$S/flow_started"
     LIB="$GM_FR/usr/local/lib/game-mode-keep-apps"
     bash "$LIB/root-hook" start >"$GM_FR/hook-start.out" 2>&1 || { echo failed >"$S/unit_state"; exit 0; }
     source "$H/common.sh"; ST="$S"; mk_game_session 7
     ( cd "$GM_FR" && XDG_SESSION_ID=7 bash "$LIB/launcher" >"$GM_FR/launcher.out" 2>&1 </dev/null & echo $! >"$GM_FR/launcher.pid" )
   fi
   exit $rc ;;
esac
exec "$H/stubs/systemctl" "$@"
EOF
cat >"$FS/loginctl" <<'EOF'
#!/bin/bash
# activate on a session that no longer exists fails (as logind does), instead of
# the shared stub's "set active to it anyway".
H=@H@
S="${GM_ST:?}"
if [ "${1:-}" = activate ] && [ ! -d "$S/sess/${2:-}" ]; then
  printf '%s loginctl activate %s (FAILED: no such session)\n' "$(cat "$S/phase")" "${2:-}" >>"$GM_LOG"
  echo "Failed to activate session: no such session" >&2; exit 1
fi
exec "$H/stubs/loginctl" "$@"
EOF
cat >"$FS/gnome-session-quit" <<'EOF'
#!/bin/bash
# The logout works: session 2 disappears, the user's Display falls back to the game
# session, and the greeter (not a real session) takes the screen.
S="${GM_ST:?}"
flag=no; [ -e "$GM_FR/run/user/$GM_TUID/game-mode-switch" ] && flag=yes
printf '%s gnome-session-quit %s flag-at-quit=%s\n' "$(cat "$S/phase")" "$*" "$flag" >>"$GM_LOG"
grep -v '^2 ' "$S/sessions" >"$S/sessions.n"; mv "$S/sessions.n" "$S/sessions"
rm -rf "$S/sess/2"; echo 7 >"$S/display"; echo greeter >"$S/active_session"; touch "$S/gnome_gone"
EOF
sed -i "s|@H@|$H|g" "$FS"/*; chmod +x "$FS"/*

# ---- fake root ---------------------------------------------------------------
setup flow
LIB=$FR/usr/local/lib/game-mode-keep-apps; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps
ROOTST=$FR/run/game-mode-keep-apps; BIN=$FR/home/$GM_USER/.local/bin
FLAG=$FR/run/user/$GM_TUID/game-mode-switch
mkdir -p "$LIB/bin" "$RT" "$ROOTST" "$FR/swap"
cp "$SRC"/files/lib/{launcher,root-hook,freezer} "$LIB/"; cp "$SRC/files/lib/bin/steamos-session-select" "$LIB/bin/"; chmod +x "$LIB"/* "$LIB"/bin/*
cp "$SRC/files/switch-to-gamescope" "$BIN/"; chmod +x "$BIN/switch-to-gamescope"
{ cat "$STUBS/_hdr"; echo 'log "LOGOUT-STUB-RAN"'; } >"$BIN/switch-to-gamescope.logout"; chmod +x "$BIN/switch-to-gamescope.logout"
{ cat "$STUBS/_hdr"; echo 'log "$*"'; } >"$BIN/alienware-session-handler"; chmod +x "$BIN/alienware-session-handler"
echo swap >"$FR/swap/game-mode.swapfile"
cat >"$ST/units.txt" <<'EOF'
app-gnome-firefox-10.scope loaded active running d
app-discord-5719.scope loaded active running d
warp-taskbar.service loaded active running d
session-2.scope loaded active running d
app-gnome-steam-5000.scope loaded active running d
game-mode-end-gnome.service loaded active running d
EOF
APPS="app-gnome-firefox-10.scope app-discord-5719.scope warp-taskbar.service"
NOT="session-2.scope app-gnome-steam-5000.scope game-mode-end-gnome.service"
mk_gnome_session 2
echo nomarker >"$ST/start_mode"     # the wrapper starts the launcher; it writes the marker itself
touch "$ST/proc/steam" 2>/dev/null; rm -f "$ST/proc/steam"
EXTRA_ENV="PATH=$FS:$STUBS:$ALLOW GM_UID=$GM_TUID"

waitfor() { local i; for i in $(seq 1 400); do grep -qE "$2" "$1" 2>/dev/null && return 0; /usr/bin/sleep 0.05; done; return 1; }
countrep() { local n; n=$(grep -cE "$1" "$RT/report.txt" 2>/dev/null); echo "${n:-0}"; }
waitcount() { local i; for i in $(seq 1 400); do [ "$(countrep "$1")" -ge "$2" ] && return 0; /usr/bin/sleep 0.05; done; return 1; }
frozen_units() { grep -lx frozen "$ST"/fz/* 2>/dev/null | sed 's|.*/||' | sort | tr '\n' ' '; }
cleanup() { touch "$ST/steam_quit"; [ -r "$FR/launcher.pid" ] && kill "$(cat "$FR/launcher.pid")" 2>/dev/null; }
trap cleanup EXIT
combo() { (cd "$FR" && renv /usr/bin/python3 -I -B -c "import sys; sys.path.insert(0, '$COMBO_DIR'); import combo; combo.act('$1', '$RT', '$ROOTST')" 2>&1); }

# 1. the button, answer "Keep GNOME open"
phase switch
(cd "$FR" && renv bash "$BIN/switch-to-gamescope" >"$FR/switch.out" 2>&1); rc=$?
chk "1 switch-to-gamescope (keep) exits 0" '[ "$rc" = 0 ]' "rc=$rc: $(tail -3 "$FR/switch.out" | tr '\n' ' ')"
chk "1 launcher wrote state=running" '[ "$(cat "$RT/state" 2>/dev/null)" = running ]'
chk "1 root state is started/gnome id recorded" '[ "$(cat "$ROOTST/gnome-session" 2>/dev/null)" = 2 ]'
chk "1 the question was asked once, old logout not run" '[ "$(grep -c ASK-KEEP-CLOSE "$LOG")" = 1 ] && ! grep -q LOGOUT-STUB "$LOG"'
chk "1 disk swap turned on" 'grep -q "^$FR/swap/game-mode.swapfile " "$FR/proc/swaps"'
chk "1 game session id written" '[ "$(cat "$RT/game-session" 2>/dev/null)" = 7 ]'

# 2. apps frozen once the game is on screen
phase freeze1
waitfor "$RT/report.txt" 'freeze done'; f1=$?
# libseat hands gamescope's XDG_SESSION_TYPE to logind; "x11" there made GDM unlock the game session (KI-54)
chk "2 gamescope got no XDG_SESSION_TYPE" '[ "$(cat "$ST/gs_session_type" 2>/dev/null)" = unset ]' "got: $(cat "$ST/gs_session_type" 2>/dev/null)"
chk "2 launcher froze the apps (report: freeze done)" '[ "$f1" = 0 ]' "$(tail -5 "$RT/report.txt" 2>/dev/null | tr '\n' '|')"
fz="$(frozen_units)"
chk "2 exactly the allow-listed apps are frozen" '[ "$fz" = "$(printf "%s\n" $APPS | sort | tr "\n" " ")" ]' "frozen: $fz"
chk "2 frozen.list has them" '[ "$(sort "$RT/frozen.list" | tr "\n" " ")" = "$(printf "%s\n" $APPS | sort | tr "\n" " ")" ]'
chk "2 no deny-listed unit was frozen" 'for u in $NOT; do case " $fz " in *" $u "*) false; break;; esac; done'

# 3. combo: swap to GNOME, apps thaw; swap back, apps freeze again
phase swap1
out="$(combo swap)"
chk "3 combo swap -> GNOME on screen" '[ "$(cat "$ST/active_session")" = 2 ]' "$out"
waitcount '=== thaw done' 1; w=$?
chk "3 watcher thawed the apps for GNOME" '[ "$w" = 0 ] && [ -z "$(frozen_units)" ]' "frozen now: $(frozen_units)"
phase swap2
out="$(combo swap)"
chk "3 combo swap again -> game on screen" '[ "$(cat "$ST/active_session")" = 7 ]' "$out"
waitcount 'freeze done' 2; w=$?
chk "3 watcher froze the apps again" '[ "$w" = 0 ] && [ "$(frozen_units)" = "$(printf "%s\n" $APPS | sort | tr "\n" " ")" ]' "frozen: $(frozen_units)"
chk "3 each swap logged 'combo: switched'" '[ "$(countrep "combo: switched to session")" = 2 ]'

# 4. long hold: combo starts the end-gnome unit (the shared systemd-run stub does not run it)
phase long
out="$(combo long)"
chk "4 combo long calls systemd-run for game-mode-end-gnome" 'grep -E "systemd-run .*--unit=game-mode-end-gnome bash $COMBO_DIR/end-gnome.sh" "$LOG" >/dev/null' "$(grep systemd-run "$LOG" | tail -1)"

# 5. end-gnome.sh itself, answer "End GNOME" (non-extra-button zenity stub answers rc 0)
phase endgnome
(cd "$FR" && EXTRA_ENV="$EXTRA_ENV GMKA_ROOT_STATE=$ROOTST END_GNOME_WAIT_S=3" renv bash "$COMBO_DIR/end-gnome.sh" >"$FR/endgnome.out" 2>&1); rc=$?
chk "5 end-gnome.sh exits 0" '[ "$rc" = 0 ]' "rc=$rc $(tail -3 "$FR/endgnome.out" | tr '\n' ' ')"
chk "5 flag exists" '[ -e "$FLAG" ]'
chk "5 flag was there BEFORE gnome-session-quit" 'grep -q "gnome-session-quit --logout --no-prompt flag-at-quit=yes" "$LOG"'
chk "5 GNOME session is gone" '! grep -q "^2 " "$ST/sessions"'
chk "5 greeter took the screen and the game was put back" '[ "$(cat "$ST/active_session")" = 7 ]' "active=$(cat "$ST/active_session")"
chk "5 report says GNOME ended, back to the game" 'grep -q "end-gnome: GNOME ended; back to the game" "$RT/report.txt"' "$(grep end-gnome "$RT/report.txt" | tail -2 | tr '\n' '|')"

# 6. Steam quits: launcher cleanup
phase launcher-end
touch "$ST/steam_quit"
waitfor "$RT/report.txt" 'launcher: game mode ended'; w=$?
chk "6 launcher cleanup finished (game mode ended)" '[ "$w" = 0 ]' "$(tail -3 "$RT/report.txt" | tr '\n' '|')"
chk "6 launcher state ended" '[ "$(cat "$RT/state")" = ended ]'
chk "6 nothing frozen after launcher cleanup" '[ -z "$(frozen_units)" ] && [ ! -e "$RT/frozen.list" ]' "frozen: $(frozen_units)"

# 7. unit stop: root-hook stop with no GNOME session left
phase stophook
(cd "$FR" && renv bash "$LIB/root-hook" stop >"$FR/hook-stop.out" 2>&1); rc=$?
chk "7 root-hook stop exits 0" '[ "$rc" = 0 ]' "rc=$rc"
awk '$1=="stophook"' "$LOG" >"$FR/stop.calls"
chk "7 stop took the chvt 1 path" 'grep -qE " chvt 1$" "$FR/stop.calls" && grep -q "no GNOME session found" "$FR/hook-stop.out"' "$(sed "s|$FR||g" "$FR/hook-stop.out" | tr '\n' '|')"
chk "7 stop did not try loginctl activate on the dead GNOME id" '! grep -E "loginctl activate 2$" "$FR/stop.calls" | grep -v FAILED | grep -q .'
chk "7 root state ended, gnome-session file removed" '[ "$(cat "$ROOTST/state")" = ended ] && [ ! -e "$ROOTST/gnome-session" ]'
chk "7 disk swap turned off (background unit)" '! grep -q "^$FR/swap/game-mode.swapfile " "$FR/proc/swaps" && grep -q "systemd-run.*game-mode-keep-apps-swapoff" "$FR/stop.calls"'

# 8. end state
chk "8 no frozen.list" '[ ! -e "$RT/frozen.list" ]'
chk "8 every unit is running" '[ -z "$(frozen_units)" ]' "frozen: $(frozen_units)"
chk "8 flag present (stays until the next GNOME login)" '[ -e "$FLAG" ]'
chk "8 user state ended and root state ended" '[ "$(cat "$RT/state")" = ended ] && [ "$(cat "$ROOTST/state")" = ended ]'
chk "8 no game-session file left" '[ ! -e "$RT/game-session" ]'
chk "8 no stub saw an unknown verb" '! grep -q UNKNOWN-VERB "$LOG"' "$(grep UNKNOWN-VERB "$LOG" | head -3 | tr '\n' '|')"
chk "8 old logout script never ran" '! grep -q LOGOUT-STUB "$LOG"'
chk "8 the real flag of the real session is untouched" '[ ! -e /run/user/$(id -u)/game-mode-switch ]'

# order: freeze, thaw (GNOME), freeze, ... quit, ... chvt 1, swapoff
ord() { grep -nE "$1" "$LOG" | head -1 | cut -d: -f1; }
a=$(ord 'gnome-session-quit'); b=$(ord 'chvt 1$'); c=$(ord 'swapoff '"$FR")
chk "8 order: gnome-session-quit < chvt 1 < swapoff" '[ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]' "lines: quit=$a chvt=$b swapoff=$c"

# 9. The Aura Glass Helper asks the question itself and passes GAME_MODE_CHOICE: the
#    same launcher acts on it without a second dialog (the shared zenity stub logs
#    every question it is asked). Runs after the checks above: it re-creates the
#    sessions the flow ended and only looks at what the launcher does next.
asked() { grep -cE "ASK-(KEEP-CLOSE|RUNNING)|FALLBACK-DIALOG" "$LOG"; }
choice() { # CHOICE: one launcher click with the Helper's answer
    (cd "$FR" && EXTRA_ENV="$EXTRA_ENV GAME_MODE_CHOICE=$1" renv bash "$BIN/switch-to-gamescope" >"$FR/choice.out" 2>&1); rc=$?
}
down() { echo inactive >"$ST/unit_state"; rm -f "$RT/state" "$RT/game-session"; : >"$ST/sessions"; rm -rf "$ST/sess"/*; mk_gnome_session 2; }
up() { echo active >"$ST/unit_state"; mk_game_session 7; echo 7 >"$RT/game-session"; echo running >"$RT/state"; }
phase choice
q0=$(asked)
down; choice close
chk "9 Helper close (not running): the old logout script runs, no dialog" 'grep -q LOGOUT-STUB "$LOG" && [ "$(asked)" = "$q0" ]' "asked=$(asked)/$q0 $(tail -3 "$FR/choice.out" | tr '\n' ' ')"
down; echo ok >"$ST/start_mode"; n0=$(grep -c "systemctl start .*game-mode-keep-apps.service" "$LOG")
choice keep
chk "9 Helper keep (not running): game mode is started, no dialog, rc 0" '[ "$rc" = 0 ] && [ "$(grep -c "systemctl start .*game-mode-keep-apps.service" "$LOG")" -gt "$n0" ] && [ "$(asked)" = "$q0" ]' "rc=$rc asked=$(asked)/$q0 $(tail -3 "$FR/choice.out" | tr '\n' ' ')"
up; n1=$(grep -c "loginctl activate 7" "$LOG")
choice back
chk "9 Helper back (running): activates the game session, no dialog" '[ "$rc" = 0 ] && [ "$(grep -c "loginctl activate 7" "$LOG")" -gt "$n1" ] && [ "$(asked)" = "$q0" ]' "rc=$rc asked=$(asked)/$q0"
up; n2=$(grep -c " stop .*game-mode-keep-apps.service" "$LOG")
choice end
chk "9 Helper end (running): the unit is stopped, no dialog" '[ "$rc" = 0 ] && [ "$(grep -c " stop .*game-mode-keep-apps.service" "$LOG")" -gt "$n2" ] && [ "$(asked)" = "$q0" ]' "rc=$rc asked=$(asked)/$q0"
up
choice keep
chk "9 mismatch (running + keep): the normal running question is asked once" '[ "$(asked)" = "$((q0 + 1))" ] && grep -q "ASK-RUNNING" "$LOG"' "asked=$(asked)/$q0"

echo; echo "flow: $pass passed, $fail failed"
[ "$fail" = 0 ]
