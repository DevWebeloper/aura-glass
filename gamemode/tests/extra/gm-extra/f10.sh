#!/bin/bash
# F10: watcher runs under real setsid; SIGTERM to the launcher kills the whole watcher group.
source "$(dirname "${BASH_SOURCE[0]}")/../gm-tests/common.sh"
setup x10
LIB=$FR/usr/local/lib/game-mode-keep-apps; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps
mkdir -p $LIB/bin; cp $SRC/files/lib/{launcher,root-hook,freezer} $LIB/; cp $SRC/files/lib/bin/steamos-session-select $LIB/bin/; chmod +x $LIB/launcher $LIB/root-hook $LIB/freezer $LIB/bin/*
printf '%s loaded active running d\n' app-gnome-firefox-10.scope app-discord-5719.scope >"$ST/units.txt"
mkdir -p $RT $FR/run/game-mode-keep-apps; mk_gnome_session 2; echo 2 >$FR/run/game-mode-keep-apps/gnome-session; mk_game_session 7
echo 4242 >$RT/watcher.pgid   # stale file from an "older run": must not be used
phase launcher
(cd $FR && EXTRA_ENV="XDG_SESSION_ID=7 GM_UID=$GM_TUID" renv bash $LIB/launcher >$FR/launcher.out 2>&1) & LP=$!
for i in $(seq 1 300); do grep -q 'freeze done' $RT/report.txt 2>/dev/null && break; /usr/bin/sleep 0.05; done
/usr/bin/sleep 0.3; pg=$(cat $RT/watcher.pgid); lpid=$(pgrep -f "bash $LIB/launcher\$" | head -1)
echo "watcher pgid=$pg (stale 4242 replaced: $([ "$pg" != 4242 ] && echo yes || echo no))"
echo "launcher pgid=$(ps -o pgid= -p $lpid | tr -d ' ') sid=$(ps -o sid= -p $lpid | tr -d ' ') | watcher sid=$(ps -o sid= -p $pg | tr -d ' ') tty=$(ps -o tty= -p $pg | tr -d ' ')"
echo "watcher group members before: $(pgrep -g $pg | wc -l)"
kill -TERM $lpid; wait $LP; echo "launcher rc=$?"
/usr/bin/sleep 0.5
echo "watcher group members after: $(pgrep -g $pg | wc -l) (want 0); pgid file left: $([ -e $RT/watcher.pgid ] && echo yes || echo no)"
touch $ST/steam_quit; pkill -f "$FR/" 2>/dev/null; true
