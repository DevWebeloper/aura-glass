#!/bin/bash
# gamescope exits (Switch to Desktop / crash) while the watcher's `freezer freeze` is still running
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
setup s3-race
LIB=$FR/usr/local/lib/game-mode-keep-apps; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps
mkdir -p $LIB/bin $FR/swap; cp $SRC/files/lib/{launcher,root-hook,freezer} $LIB/; cp $SRC/files/lib/bin/steamos-session-select $LIB/bin/; chmod +x $LIB/launcher $LIB/root-hook $LIB/freezer
{ cat $STUBS/_hdr; echo 'log "$*"'; } >$FR/home/$GM_USER/.local/bin/alienware-session-handler; chmod +x $FR/home/$GM_USER/.local/bin/alienware-session-handler
: >$ST/units.txt; for i in 1 2 3 4 5 6 7 8; do echo "app-gnome-app$i-$i.scope loaded active running d" >>$ST/units.txt; done
echo 0.3 >$ST/freeze_delay
mk_gnome_session 2; phase starthook; (cd $FR && renv bash $LIB/root-hook start >/dev/null 2>&1)
mk_game_session 7; phase launcher
(cd $FR && EXTRA_ENV="XDG_SESSION_ID=7 GM_UID=$GM_TUID" renv bash $LIB/launcher >$FR/launcher.out 2>&1) & LP=$!
for i in $(seq 1 300); do grep -q 'u=1 freeze' $LOG && break; /usr/bin/sleep 0.05; done
echo "first freeze call seen; now Steam quits (mid-freeze)"; touch $ST/steam_quit
wait $LP; echo "launcher exited"
echo "frozen at launcher exit: $(grep -l frozen $ST/fz/* 2>/dev/null | wc -l)"
phase stophook; (cd $FR && renv bash $LIB/root-hook stop >/dev/null 2>&1); echo "root-hook stop done"
echo "frozen right after root-hook stop: $(grep -l frozen $ST/fz/* 2>/dev/null | wc -l)"
/usr/bin/sleep 4
echo "frozen 4 s later (orphan freezer finished): $(grep -l frozen $ST/fz/* 2>/dev/null | sed 's|.*/||' | tr '\n' ' ')"
echo "frozen.list: $(cat $RT/frozen.list 2>/dev/null | wc -l) entries; state=$(cat $FR/run/game-mode-keep-apps/state)"
echo "freeze/thaw/activate timeline:"; grep -nE 'u=1 (freeze|thaw)|loginctl activate|swapoff' $LOG | sed "s|$FR||g;s|systemctl u=1 ||;s|-- app-gnome-||" | cut -c1-70 | head -40
