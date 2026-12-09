#!/bin/bash
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
BIN=; RT=
prep() { # case-name
  setup "s4-$1"; BIN=$FR/home/$GM_USER/.local/bin; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps
  cp $SRC/files/switch-to-gamescope $BIN/switch-to-gamescope; chmod +x $BIN/switch-to-gamescope
  { cat $STUBS/_hdr; echo 'log "LOGOUT-STUB-RAN confirmed=${GAME_MODE_CONFIRMED:-}"'; } >$BIN/switch-to-gamescope.logout; chmod +x $BIN/switch-to-gamescope.logout
  mk_gnome_session 2; mkdir -p $RT
  EXTRA_ENV="GAME_MODE_CONFIRMED=1 GM_UID=$GM_TUID"
}
click() { (cd $FR && renv bash $BIN/switch-to-gamescope >$FR/click${1:-1}.out 2>&1); echo "click${1:-1} rc=$?"; }
summ() { # count the key calls
  printf 'starts=%s stops=%s logout=%s activate=%s notify=%s\n' "$(grep -c ' systemctl start ' $LOG)" "$(grep -c ' systemctl stop ' $LOG)" "$(grep -c LOGOUT-STUB $LOG)" "$(grep -c 'loginctl activate' $LOG)" "$(grep -c notify-send $LOG)"; }
order() { grep -E 'systemctl (start|stop)|LOGOUT-STUB|loginctl activate|notify-send|systemd-run|steam' $LOG | sed "s|$FR||g" | awk '{$1="";print}' | cut -c1-100; }
case "${1:-all}" in
a|all) echo "##### 4a new path success"; prep a; echo ok >$ST/start_mode; click; summ; order; echo "state marker: $(cat $RT/state)";;
esac
case "${1:-all}" in
b|all) echo "##### 4b unit starts but fails -> fallback"; prep b; echo unitfails >$ST/start_mode; click; summ; order
  echo "##### 4b2 systemctl start itself fails"; prep b2; echo fail >$ST/start_mode; click; summ; order
  echo "##### 4b3 unit active but never writes marker"; prep b3; echo nomarker >$ST/start_mode; click; summ; order
  echo "##### 4b4 unit missing"; prep b4; touch $ST/unit_missing; click; summ; order
  echo "##### 4b5 stop does not stop the unit (stuck) -> no logout"; prep b5; echo nomarker >$ST/start_mode; touch $ST/stop_stuck; click; summ; order;;
esac
case "${1:-all}" in
c|all) echo "##### 4c no GNOME session (Display empty)"; prep c; : >$ST/display; click; summ; order
  echo "##### 4c2 GNOME session is x11"; prep c2; echo x11 >$ST/sess/2/Type; click; summ; order
  echo "##### 4c3 GNOME session not active"; prep c3; echo no >$ST/sess/2/Active; click; summ; order
  echo "##### 4c4 tty3 occupied by a foreign session"; prep c4; mk_game_session 9; echo gdm >$ST/sess/9/Name; click; summ; order;;
esac
case "${1:-all}" in
d|all) echo "##### 4d already running (active), clicked again"; prep d; echo active >$ST/unit_state; echo 7 >$RT/game-session; mk_game_session 7; click; echo "asks=$(grep -c ASK-RUNNING $LOG)"; summ; order
  echo "##### 4d2 'activating' (launcher not yet written game-session)"; prep d2; echo activating >$ST/unit_state; click; summ; order
  echo "##### 4d3 active but game session id stale/gone (activate fails)"; prep d3; echo active >$ST/unit_state; echo 99 >$RT/game-session; touch $ST/activate_fail; click; summ; order
  echo "##### 4d4 deactivating -> inactive after a moment"; prep d4; echo deactivating >$ST/unit_state; ( /usr/bin/sleep 0.3; echo inactive >$ST/unit_state ) & click; wait; summ; order
  echo "##### 4d5 running dialog: 'End game mode' -> systemctl stop, no activate"; prep d5; echo active >$ST/unit_state; echo 7 >$RT/game-session; mk_game_session 7; echo end >$ST/zen_running; click; echo "asks=$(grep -c ASK-RUNNING $LOG)"; summ; order
  echo "##### 4d6 running dialog: Cancel -> nothing"; prep d6; echo active >$ST/unit_state; echo 7 >$RT/game-session; mk_game_session 7; echo cancel >$ST/zen_running; click; echo "asks=$(grep -c ASK-RUNNING $LOG)"; summ; order;;
esac
case "${1:-all}" in
e|all) echo "##### 4e two truly concurrent clicks"; prep e; echo ok >$ST/start_mode
  click 1 & click 2 & wait; summ; order; echo "state: $(cat $RT/state); click outputs:"; cat $FR/click1.out $FR/click2.out | head -5
  echo "##### 4e2 second click stalls (zenity dialog / steam-close wait) past the first one's marker"; prep e2; echo ok >$ST/start_mode
  click 1 & ( sleep 0.01; EXTRA_ENV="GAME_MODE_CONFIRMED=1 GM_UID=$GM_TUID GM_SLOW=1.5"; click 2 ) & wait; summ; order;;
esac
case "${1:-all}" in
f|all)
  zsum() { echo "asks=$(grep -c ASK-KEEP-CLOSE $LOG) logout=$(grep -c LOGOUT-STUB $LOG) $(grep LOGOUT-STUB $LOG | sed 's/.*LOGOUT-STUB/LOGOUT-STUB/' | head -1) starts=$(grep -c ' systemctl start ' $LOG) steam=$(grep -c ' steam ' $LOG) activate=$(grep -c 'loginctl activate' $LOG)"; }
  echo "##### 4f1 keep (default, no answer file) -> keep-apps path"; prep f1; echo ok >$ST/start_mode; click; zsum; echo "state marker: $(cat $RT/state)"
  echo "##### 4f2 close -> .logout with GAME_MODE_CONFIRMED=1, nothing started"; prep f2; echo ok >$ST/start_mode; echo close >$ST/zen_answer; click; zsum; echo "state marker: $(cat $RT/state 2>/dev/null || echo none)"
  echo "##### 4f3 esc/cancel/close-window -> nothing at all"; prep f3; echo ok >$ST/start_mode; echo esc >$ST/zen_answer; click; zsum
  echo "##### 4f4 timeout (rc 5) -> nothing at all"; prep f4; echo ok >$ST/start_mode; echo timeout >$ST/zen_answer; click; zsum
  echo "##### 4f5 tty3 busy -> refused BEFORE the question"; prep f5; mk_game_session 9; echo gdm >$ST/sess/9/Name; click; zsum
  echo "##### 4f6 already running -> goes back, no question"; prep f6; echo active >$ST/unit_state; echo 7 >$RT/game-session; mk_game_session 7; click; zsum
  echo "##### 4f7 close, but .logout missing -> notify, exit 1, nothing started"; prep f7; echo close >$ST/zen_answer; rm -f $BIN/switch-to-gamescope.logout; click; zsum; echo "notify=$(grep -c notify-send $LOG)";;
esac
