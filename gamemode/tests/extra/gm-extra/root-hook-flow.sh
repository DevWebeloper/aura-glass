#!/bin/bash
# Root-side fixes, hermetic (fake root + stubs, nothing real runs):
#   R1  root-hook stop writes the user's state file AS THE USER (through runuser)
#   R2  stop finds the GNOME session by the shared rule (stale id, F1a still activates 2)
#   R3  the leftover game-mode-switch flag: removed when GNOME is alive, kept when gone
#   R4  the launcher's watcher thaws when the screen shows anything but the game
#   R5  freezer: aura-glass / joydesk / game-mode autostart scopes are never frozen
#   R6  steamos-session-select logs an argument it does not know; "plasma" swaps
#       to GNOME through combo.py --swap and closes Steam only when that fails
source "$(dirname "${BASH_SOURCE[0]}")/../gm-tests/common.sh"
P=0; F=0
chk() { # name 'condition' [detail]
  if eval "$2"; then echo "PASS  $1"; P=$((P + 1)); else echo "FAIL  $1"; [ -n "${3:-}" ] && printf '      %s\n' "$(printf '%s' "$3" | head -c 700)"; F=$((F + 1)); fi
}
inst() { LIB=$FR/usr/local/lib/game-mode-keep-apps; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps; mkdir -p $LIB/bin $RT $FR/run/game-mode-keep-apps
  cp $SRC/files/lib/{launcher,root-hook,freezer} $LIB/; cp $SRC/files/lib/bin/steamos-session-select $LIB/bin/; chmod +x $LIB/* $LIB/bin/*; mkdir -p $FR/swap; echo s >$FR/swap/game-mode.swapfile; }
stop() { phase stophook; (cd $FR && renv bash $LIB/root-hook stop >$FR/stop.out 2>&1); }
FLAG=; wf() { local i; for i in $(seq 1 400); do grep -qE "$2" "$1" 2>/dev/null && return 0; /usr/bin/sleep 0.05; done; return 1; }

# ---- R1 ------------------------------------------------------------------
setup r1; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session; echo running >$RT/state
stop
wline="$(grep -n 'runuser .*bash -c' $LOG | head -1 | cut -d: -f1)"; tline="$(grep -n 'runuser .*freezer thaw' $LOG | head -1 | cut -d: -f1)"
chk "R1a state running -> ended" '[ "$(cat $RT/state)" = ended ]' "$(cat $RT/state)"
chk "R1b the write went through runuser -u $GM_USER" 'grep -q "runuser -u $GM_USER -- env .*bash -c .*game-mode-keep-apps/state" $LOG' "$(grep runuser $LOG)"
chk "R1c ... before the first thaw" '[ -n "$wline" ] && [ -n "$tline" ] && [ "$wline" -lt "$tline" ]' "write line=$wline thaw line=$tline"
# control: with runuser that does nothing, root itself must not write the file
mkdir -p $GM_WORK/norun; { cat $STUBS/_hdr; echo 'log "NORUN $*"; exit 0'; } >$GM_WORK/norun/runuser; chmod +x $GM_WORK/norun/runuser
setup r1n; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session; echo running >$RT/state; touch $FR/run/user/$GM_TUID/game-mode-switch
phase stophook; (cd $FR && EXTRA_ENV="PATH=$GM_WORK/norun:$STUBS:$ALLOW" renv bash $LIB/root-hook stop >$FR/stop.out 2>&1)
chk "R1d root never writes the user's state itself (runuser is a no-op: still 'running')" '[ "$(cat $RT/state)" = running ]' "$(cat $RT/state)"
chk "R1e ... nor removes the user's game-session or flag itself" '[ -e $RT/game-session ] && [ -e $FR/run/user/$GM_TUID/game-mode-switch ]' "$(ls $RT $FR/run/user/$GM_TUID)"
setup r1f; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; echo failed >$RT/state
stop
chk "R1f a failed start stays 'failed' (only running becomes ended)" '[ "$(cat $RT/state)" = failed ]' "$(cat $RT/state)"

# ---- R2 ------------------------------------------------------------------
setup r2a; inst; mk_gnome_session 2; echo tty3 >$ST/sess/2/TTY; echo 3 >$ST/sess/2/VTNr; echo 2 >$RT/game-session; echo failed >$FR/run/game-mode-keep-apps/state; echo 2 >$FR/run/game-mode-keep-apps/gnome-session
stop
chk "R2a F1a: GNOME on tty3 named by a stale game-session file: still activated, no chvt 1" 'grep -q "loginctl activate 2" $LOG && ! grep -q chvt $LOG && [ "$(grep -c terminate-session $LOG)" = 0 ]' "$(cat $LOG | tail -8)"
# GNOME logged out and in during game mode: the recorded id 2 is dead, 5 is the Display session
setup r2b; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session
rm -rf $ST/sess/2; grep -v '^2 ' $ST/sessions >$ST/sessions.n; mv $ST/sessions.n $ST/sessions; mk_gnome_session 5
stop
chk "R2b stale recorded id: activates the Display session 5, not 2, not chvt" 'grep -q "loginctl activate 5" $LOG && ! grep -q "loginctl activate 2" $LOG && ! grep -q chvt $LOG' "$(grep -E 'activate|chvt' $LOG)"
# the recorded id exists but is no longer a GNOME session (x11 / class greeter): not trusted
setup r2c; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session; echo greeter >$ST/sess/2/Class
: >$ST/display
stop
chk "R2c recorded id is a greeter, Display empty: switches to the login screen (chvt 1), never activates it" 'grep -q "chvt 1" $LOG && ! grep -q "loginctl activate 2" $LOG' "$(grep -E 'activate|chvt' $LOG)"
# keys come back in any order
setup r2d; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session; touch $ST/shuffle
stop
chk "R2d shuffled loginctl key order: still found" 'grep -q "loginctl activate 2" $LOG' "$(grep -E 'activate|chvt' $LOG)"
# another user's session is never "the GNOME session"
setup r2e; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session; echo 1001 >$ST/sess/2/User
stop
chk "R2e GNOME session of another uid is refused (chvt 1)" 'grep -q "chvt 1" $LOG && ! grep -q "loginctl activate 2" $LOG' "$(grep -E 'activate|chvt' $LOG)"

# ---- R3 ------------------------------------------------------------------
setup r3a; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session; echo running >$RT/state
FLAG=$FR/run/user/$GM_TUID/game-mode-switch; touch $FLAG
stop
chk "R3a GNOME alive: flag removed" '[ ! -e $FLAG ]'
chk "R3b ... as the user" 'grep -q "runuser -u $GM_USER -- env .*rm -f .*game-mode-switch" $LOG' "$(grep runuser $LOG)"
setup r3b; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session; echo running >$RT/state
rm -rf $ST/sess/2; : >$ST/display; FLAG=$FR/run/user/$GM_TUID/game-mode-switch; touch $FLAG
stop
chk "R3c GNOME gone: flag kept for the next login" '[ -e $FLAG ]'
chk "R3d ... and says so" 'grep -q "leaving .*game-mode-switch" $FR/stop.out' "$(cat $FR/stop.out)"
setup r3c; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session; echo closing >$ST/sess/2/State; FLAG=$FR/run/user/$GM_TUID/game-mode-switch; touch $FLAG
stop
chk "R3e GNOME session closing (a logout is still running): flag kept" '[ -e $FLAG ]'

# ---- R4 ------------------------------------------------------------------
setup r4; inst; printf '%s loaded active running d\n' app-gnome-firefox-10.scope >$ST/units.txt
mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$ST/active_session; echo running >$RT/state
phase watcher
/usr/bin/sleep 60 & GS=$!
(cd $FR && EXTRA_ENV="GM_UID=$GM_TUID XDG_SESSION_ID=7" renv bash $LIB/launcher --watch $GS 7 2 >$FR/watch.out 2>&1) & WP=$!
wf $RT/report.txt 'freeze done'; chk "R4a game on screen: apps frozen" '[ "$(grep -c "u=1 freeze" $LOG)" -ge 1 ]' "$(tail -3 $RT/report.txt)"
mk_gnome_session 9                         # GNOME logged in again: a NEW id, active
wf $RT/report.txt "session '9' is on screen"; r=$?
chk "R4b new GNOME id on screen: thawed, and the log names session 9" '[ $r = 0 ] && grep -q "u=1 thaw" $LOG' "$(tail -4 $RT/report.txt)"
n1="$(grep -c 'freeze done' $RT/report.txt)"
echo 7 >$ST/active_session; wf $RT/report.txt 'freeze done.*|freeze done' ; /usr/bin/sleep 0.3
for i in $(seq 1 200); do [ "$(grep -c 'freeze done' $RT/report.txt)" -gt "$n1" ] && break; /usr/bin/sleep 0.05; done
chk "R4c game back on screen: frozen again" '[ "$(grep -c "freeze done" $RT/report.txt)" -gt "$n1" ]' "$(tail -4 $RT/report.txt)"
echo greeter-c1 >$ST/active_session        # the greeter: no session of this user
wf $RT/report.txt "session 'greeter-c1' is on screen"; r=$?
chk "R4d greeter on screen: thawed, log names it" '[ $r = 0 ]' "$(tail -4 $RT/report.txt)"
kill $GS 2>/dev/null; wait $WP 2>/dev/null; pkill -f "$FR/" 2>/dev/null

# ---- R5 ------------------------------------------------------------------
setup r5; inst
printf '%s loaded active running d\n' app-gnome-firefox-10.scope app-gnome-aura-glass-adaptive-123.scope app-gnome-joydesk-9.scope app-gnome-game-mode-combo-77.scope app-gnome-zero-1.scope >$ST/units.txt
echo 0 >$ST/mem/app-gnome-zero-1.scope          # a 0 MB unit is the LAST one listed
out="$(cd $FR && renv bash $LIB/freezer list 2>&1)"; rc=$?
chk "R5a list shows firefox" 'grep -q "app-gnome-firefox-10.scope" <<<"$out"' "$out"
chk "R5b aura-glass, joydesk and game-mode scopes are not listed" '! grep -qE "aura-glass|joydesk|game-mode" <<<"$out"' "$out"
chk "R5c list exits 0 when the last unit has 0 MB" '[ "$rc" = 0 ]' "rc=$rc"
setup r5b; inst; echo running >$RT/state
printf '%s loaded active running d\n' app-gnome-firefox-10.scope app-gnome-aura-glass-adaptive-123.scope app-gnome-joydesk-9.scope app-gnome-game-mode-combo-77.scope >$ST/units.txt
(cd $FR && renv bash $LIB/freezer freeze >/dev/null 2>&1)
chk "R5d freeze touches firefox only" '[ "$(grep -c "u=1 freeze" $LOG)" = 1 ] && grep -q "freeze -- app-gnome-firefox-10.scope" $LOG' "$(grep freeze $LOG)"

# ---- R6 ------------------------------------------------------------------
setup r6; inst
run6() { (cd $FR && renv env PATH="$LIB/bin:$STUBS:$ALLOW" bash $LIB/bin/steamos-session-select "$@"); }
run6 frobnicate --now; rc=$?
chk "R6a unknown argument: exit 0" '[ $rc = 0 ]'
chk "R6b ... logged to report.txt" 'grep -q "steamos-session-select: unknown argument .frobnicate --now. ignored" $RT/report.txt' "$(cat $RT/report.txt 2>&1)"
chk "R6c ... and to the journal (logger -t game-mode-keep-apps)" 'grep -q "logger -t game-mode-keep-apps -- steamos-session-select: unknown argument" $LOG' "$(grep logger $LOG)"
: >$RT/report.txt; run6 gamescope; run6 persistent
chk "R6d known no-op arguments log nothing" '[ ! -s $RT/report.txt ]' "$(cat $RT/report.txt)"
# Switch to Desktop: a stub combo.py exits with $GM_SWAP_RC; python3 is not in the allow-list.
mkdir -p $FR/pybin $FR/home/$GM_USER/.local/share/game-mode-keep-apps
printf '#!/bin/bash\nexec /usr/bin/python3 "$@"\n' >$FR/pybin/python3; chmod +x $FR/pybin/python3
printf 'import os, sys\nsys.exit(int(os.environ["GM_SWAP_RC"]) if sys.argv[1:] == ["--swap"] else 99)\n' >$FR/home/$GM_USER/.local/share/game-mode-keep-apps/combo.py
run6s() { (cd $FR && renv env GM_SWAP_RC=$1 PATH="$LIB/bin:$FR/pybin:$STUBS:$ALLOW" bash $LIB/bin/steamos-session-select plasma); }
: >$RT/report.txt; : >$LOG; run6s 0; rc=$?
chk "R6e plasma, swap rc 0: exit 0, reported, Steam not closed, no leave flag" '[ $rc = 0 ] && grep -q "switched to GNOME, game keeps running" $RT/report.txt && ! grep -q " steam " $LOG && [ ! -e $RT/leave-requested ]' "rc=$rc $(cat $RT/report.txt) $(cat $LOG)"
: >$LOG; run6s 3; rc=$?
chk "R6f plasma, swap rc 3 (game mode not running): exit 0, falls back to closing Steam" '[ $rc = 0 ] && [ -e $RT/leave-requested ] && wf $LOG " steam -shutdown"' "rc=$rc $(cat $LOG)"
rm -f $RT/leave-requested; : >$LOG; run6s 1; rc=$?
chk "R6f2 plasma, swap rc 1 (failed): exit 0, falls back to closing Steam" '[ $rc = 0 ] && [ -e $RT/leave-requested ] && wf $LOG " steam -shutdown"' "rc=$rc $(cat $LOG)"
rm -f $RT/leave-requested; : >$RT/report.txt; : >$LOG; run6s 124; rc=$?
chk "R6f3 plasma, swap rc 124 (timeout): exit 0, Steam NOT closed, no leave flag, reported" '[ $rc = 0 ] && ! grep -q " steam " $LOG && [ ! -e $RT/leave-requested ] && grep -q "swap timed out" $RT/report.txt' "rc=$rc $(cat $RT/report.txt) $(cat $LOG)"
rm -f $RT/leave-requested $FR/home/$GM_USER/.local/share/game-mode-keep-apps/combo.py; : >$LOG; run6s 0; rc=$?
chk "R6g plasma, no combo.py: falls back to closing Steam" '[ $rc = 0 ] && [ -e $RT/leave-requested ] && wf $LOG " steam -shutdown"' "rc=$rc $(cat $LOG)"

echo "root-hook-flow: $P passed, $F failed"
[ "$F" = 0 ]
