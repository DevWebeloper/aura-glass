#!/bin/bash
# Scenario 3: return path. usage: s3.sh VARIANT   (normal|stoponly|nolist|emptylist|swapfail|noswapfile|crash|activatefail)
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
V=${1:-normal}
setup s3-$V
LIB=$FR/usr/local/lib/game-mode-keep-apps; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps
mkdir -p $LIB/bin; cp $SRC/files/lib/{launcher,root-hook,freezer} $LIB/; cp $SRC/files/lib/bin/steamos-session-select $LIB/bin/; chmod +x $LIB/launcher $LIB/root-hook $LIB/freezer $LIB/bin/*
{ cat $STUBS/_hdr; echo 'log "$*"'; } >$FR/home/$GM_USER/.local/bin/alienware-session-handler; chmod +x $FR/home/$GM_USER/.local/bin/alienware-session-handler
mkdir -p $FR/swap; [ "$V" = noswapfile ] || echo swap >$FR/swap/game-mode.swapfile
SWF=$FR/swap/game-mode.swapfile
printf '%s loaded active running d\n' app-gnome-firefox-10.scope app-discord-5719.scope warp-taskbar.service >"$ST/units.txt"
mk_gnome_session 2
[ "$V" = swapfail ] && touch $ST/swapon_fail
[ "$V" = crash ] && echo crash >$ST/gs_mode
RH="$LIB/root-hook"
hook() { (cd $FR && renv bash $RH "$1" >$FR/hook-$1.out 2>&1); echo "root-hook $1 rc=$?"; }
waitfor() { local i; for i in $(seq 1 300); do grep -qE "$2" "$1" 2>/dev/null && return 0; /usr/bin/sleep 0.05; done; echo "TIMEOUT waiting for $2 in $1"; return 1; }
LP=""; trap '[ -n "$LP" ] && { touch $ST/steam_quit; kill $LP 2>/dev/null; }' EXIT
t0=$(date +%s)
if [ "$V" != stoponly ] && [ "$V" != nolist ] && [ "$V" != emptylist ] && [ "$V" != activatefail ]; then
  phase starthook; hook start; cat $FR/hook-start.out | sed "s|$FR||g"
  mk_game_session 7
  phase launcher
  (cd $FR && EXTRA_ENV="XDG_SESSION_ID=7 GM_UID=$GM_TUID" renv bash $LIB/launcher >$FR/launcher.out 2>&1) & LP=$!
  if [ "$V" != crash ]; then
    waitfor $RT/report.txt 'freeze done' && echo "launcher froze apps (report: freeze done)"
    phase wrapper
    (cd $FR && renv env PATH="$LIB/bin:$STUBS:$ALLOW" bash $LIB/bin/steamos-session-select plasma) ; echo "wrapper rc=$?"
  fi
  wait $LP; echo "launcher exited rc=$?"; LP=""
  echo "launcher state: $(cat $RT/state)"
else
  # root-hook stop alone: models a launcher that died without running its cleanup
  mk_game_session 7; echo 2 >$ST/active_session; echo yes >$ST/sess/7/Active; echo no >$ST/sess/2/Active; echo 7 >$ST/active_session
  mkdir -p $FR/run/game-mode-keep-apps $RT; echo 2 >$FR/run/game-mode-keep-apps/gnome-session
  echo "$SWF file 33554432 0 200" >>$FR/proc/swaps
  case $V in
    stoponly) for u in app-gnome-firefox-10.scope app-discord-5719.scope; do echo frozen >$ST/fz/$u; echo $u >>$RT/frozen.list; done;;
    nolist) echo frozen >$ST/fz/app-discord-5719.scope;;      # no frozen.list, but one unit frozen (sweep case)
    emptylist) : >$RT/frozen.list; echo frozen >$ST/fz/app-discord-5719.scope;;
    activatefail) touch $ST/activate_fail; echo app-discord-5719.scope >$RT/frozen.list; echo frozen >$ST/fz/app-discord-5719.scope;;
  esac
fi
phase stophook; hook stop; sed "s|$FR||g" $FR/hook-stop.out
echo "elapsed: $(( $(date +%s) - t0 )) s"
echo "=== ordered calls by phase (short):"
sed "s|$FR||g" $LOG | awk '{ $1=$1; print }' | grep -vE ' (logger|steam|gamescope|mangoapp|setsid|pgrep) ' | cut -c1-110 | head -80
echo "=== STOP-HOOK phase assertions:"
awk '$1=="stophook"' $LOG >$FR/stop.calls
first_thaw=$(grep -nE 'runuser|systemctl u=1 thaw' $FR/stop.calls | head -1 | cut -d: -f1)
act=$(grep -nE 'loginctl activate' $FR/stop.calls | head -1 | cut -d: -f1)
swo=$(grep -nE 'stophook swapoff ' $FR/stop.calls | head -1 | cut -d: -f1); last=$(wc -l <$FR/stop.calls)
echo "first thaw/runuser line=$first_thaw ; loginctl activate line=${act:-none} ; swapoff line=${swo:-none} ; last call line=$last"
[ -n "$first_thaw" ] && [ -n "$act" ] && { [ "$first_thaw" -lt "$act" ] && echo "ASSERT thaw-before-activate: PASS" || echo "ASSERT thaw-before-activate: FAIL"; }
[ -n "$swo" ] && { [ "$swo" = "$last" ] && echo "ASSERT swapoff-last: PASS" || echo "ASSERT swapoff-last: FAIL"; } || echo "swapoff not called (n=$(grep -c swapoff $FR/stop.calls))"
echo "state=$(cat $FR/run/game-mode-keep-apps/state 2>/dev/null) ; swaps now: $(awk 'NR>1{print $1}' $FR/proc/swaps | sed "s|$FR||" | tr '\n' ' ')"
echo "still frozen: $(grep -l frozen $ST/fz/* 2>/dev/null | sed 's|.*/||' | tr '\n' ' ')"
