#!/bin/bash
source "$(dirname "${BASH_SOURCE[0]}")/../gm-tests/common.sh"
X="$GM_WORK"
mkdir -p $X/nozen; { cat $STUBS/_hdr; echo 'log "$*"; exit 1'; } >$X/nozen/zenity; chmod +x $X/nozen/zenity
inst() { LIB=$FR/usr/local/lib/game-mode-keep-apps; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps; mkdir -p $LIB/bin $RT $FR/run/game-mode-keep-apps
  cp $SRC/files/lib/{launcher,root-hook,freezer} $LIB/; chmod +x $LIB/*; mkdir -p $FR/swap; echo s >$FR/swap/game-mode.swapfile; }
stop() { phase stophook; (cd $FR && renv bash $LIB/root-hook stop >$FR/stop.out 2>&1); }
term() { grep -c 'terminate-session' $LOG; }

echo "## F1a refused start, GNOME (id 2) sits on tty3, stale game-session=2"
setup x1a; inst; mk_gnome_session 2; echo tty3 >$ST/sess/2/TTY; echo 3 >$ST/sess/2/VTNr; echo 2 >$RT/game-session; echo failed >$FR/run/game-mode-keep-apps/state
stop; echo "terminate calls=$(term) (want 0); game-session file left: $([ -e $RT/game-session ] && echo yes || echo no)"
echo "## F1b recorded id is a tty3 session but Service=gdm-autologin"
setup x1b; inst; mk_gnome_session 2; mk_game_session 7; echo gdm-autologin >$ST/sess/7/Service; echo 7 >$RT/game-session
stop; echo "terminate calls=$(term) (want 0)"
echo "## F1c recorded id 7 is the real game session; a 2nd user session 8 also on tty3"
setup x1c; inst; mk_gnome_session 2; mk_game_session 7; mk_game_session 8; echo 7 >$RT/game-session
stop; echo "terminated: $(grep terminate-session $LOG | awk '{print $NF}' | tr '\n' ' ') (want: 7)"
echo "## F1d switch: user's own non-closing session on tty3 -> notify, no logout"
setup x1d; BIN=$FR/home/$GM_USER/.local/bin; mkdir -p $FR/run/user/$GM_TUID/game-mode-keep-apps; cp $SRC/files/switch-to-gamescope $BIN/; chmod +x $BIN/switch-to-gamescope
{ cat $STUBS/_hdr; echo 'log LOGOUT-STUB-RAN'; } >$BIN/switch-to-gamescope.logout; chmod +x $BIN/switch-to-gamescope.logout
mk_gnome_session 2; mk_game_session 9
(cd $FR && EXTRA_ENV="GAME_MODE_CONFIRMED=1 GM_UID=$GM_TUID" renv bash $BIN/switch-to-gamescope >/dev/null 2>&1); echo "rc=$? logout=$(grep -c LOGOUT-STUB $LOG) starts=$(grep -c 'systemctl start' $LOG) notify=$(grep -c notify-send $LOG)"
echo "## F2 fallback (unit missing): user presses Cancel -> no logout"
setup x2; BIN=$FR/home/$GM_USER/.local/bin; mkdir -p $FR/run/user/$GM_TUID/game-mode-keep-apps; cp $SRC/files/switch-to-gamescope $BIN/; chmod +x $BIN/switch-to-gamescope
{ cat $STUBS/_hdr; echo 'log LOGOUT-STUB-RAN'; } >$BIN/switch-to-gamescope.logout; chmod +x $BIN/switch-to-gamescope.logout
mk_gnome_session 2; touch $ST/unit_missing
(cd $FR && EXTRA_ENV="PATH=$X/nozen:$STUBS:$ALLOW GAME_MODE_CONFIRMED=1 GM_UID=$GM_TUID" renv bash $BIN/switch-to-gamescope >/dev/null 2>&1); echo "rc=$? logout=$(grep -c LOGOUT-STUB $LOG) (want 0)"
grep zenity $LOG | grep -o -- '--default-cancel.*Log out instead' | head -1 | cut -c1-80
echo "## F6 freezer check: empty list = done (0), no list = 1"
setup x6; inst; : >$RT/frozen.list; (cd $FR && renv bash $LIB/freezer check); echo "empty list rc=$?"; rm $RT/frozen.list; (cd $FR && renv bash $LIB/freezer check); echo "no list rc=$?"
echo "## F3b freeze after ended does nothing"
setup x3b; inst; echo "app-gnome-a-1.scope loaded active running d" >$ST/units.txt; echo ended >$RT/state; (cd $FR && renv bash $LIB/freezer freeze); echo "freeze calls=$(grep -c 'u=1 freeze' $LOG) (want 0)"
echo "## F7 swapoff fails -> background unit tries twice"
setup x7; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; echo "$FR/swap/game-mode.swapfile file 1 0 200" >>$FR/proc/swaps; touch $ST/swapoff_fail
stop; grep -E 'systemd-run' $LOG | sed "s|$FR||g" | cut -c1-140; grep -o 'retry scheduled.*' $FR/stop.out
echo "## F8 GNOME gone -> chvt 1"
setup x8; inst; : >$ST/display; stop; grep chvt $LOG | awk '{print $2,$3}'
for how in stopping rebootjob; do
echo "## F9-$how shutdown: quick stop, no swapoff, no waits"
setup x9$how; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7; echo 7 >$RT/game-session
echo "$FR/swap/game-mode.swapfile file 1 0 200" >>$FR/proc/swaps
[ $how = stopping ] && echo stopping >$ST/sysstate || echo "412 reboot.target start waiting" >$ST/jobs
{ cat $STUBS/_hdr; echo 'log "$*"'; } >$FR/home/$GM_USER/.local/bin/alienware-session-handler; chmod +x $FR/home/$GM_USER/.local/bin/alienware-session-handler
stop; echo "swapoff=$(grep -cE 'stophook swapoff ' $LOG) systemd-run=$(grep -c 'systemd-run' $LOG) handler=$(grep -c session-handler $LOG) TasksCurrent=$(grep -c TasksCurrent $LOG) terminate=$(grep -c terminate-session $LOG) thaws=$(grep -c 'T=20' $LOG; grep -c runuser $LOG)"
grep -o 'quick stop.*\|disk swap left on.*' $FR/stop.out
done
echo "## F11 reboot asked during stop (job appears at step 4) -> no swapoff"
setup x11; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session
echo "$FR/swap/game-mode.swapfile file 1 0 200" >>$FR/proc/swaps
{ cat $STUBS/_hdr; echo 'log "$*"; echo "77 reboot.target start waiting" >"$S/jobs"'; } >$FR/home/$GM_USER/.local/bin/alienware-session-handler; chmod +x $FR/home/$GM_USER/.local/bin/alienware-session-handler
stop; echo "handler=$(grep -c session-handler $LOG) swapoff=$(grep -cE 'stophook swapoff ' $LOG) systemd-run=$(grep -c systemd-run $LOG)"; grep -o 'disk swap left on.*' $FR/stop.out
echo "## F12 systemd-run refused because shutdown began -> no inline swapoff"
setup x12; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session
echo "$FR/swap/game-mode.swapfile file 1 0 200" >>$FR/proc/swaps; touch $ST/sdrun_fail $ST/sdrun_fail_shutdown
stop; echo "systemd-run=$(grep -c systemd-run $LOG) swapoff=$(grep -cE 'stophook swapoff ' $LOG)"; grep -o 'shutting down: disk swap.*\|turning swap off here' $FR/stop.out
echo "## F13 systemd-run refused, not shutting down -> inline swapoff once"
setup x13; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session
echo "$FR/swap/game-mode.swapfile file 1 0 200" >>$FR/proc/swaps; touch $ST/sdrun_fail
stop; echo "swapoff=$(grep -cE 'stophook swapoff ' $LOG)"; grep -o 'turning swap off here' $FR/stop.out
echo "## F14 swapoff unit already running -> no second one"
setup x14; inst; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session
echo "$FR/swap/game-mode.swapfile file 1 0 200" >>$FR/proc/swaps; touch $ST/swapoff_active
stop; echo "systemd-run=$(grep -c systemd-run $LOG) swapoff=$(grep -cE 'stophook swapoff ' $LOG)"; grep -o 'already running.*' $FR/stop.out
