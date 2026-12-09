#!/bin/bash
# Debug helper: records what game mode is doing, every 2 s, to a log you read later.
# Writes a line when something changes, plus a heartbeat every 30 s.
# Start it by hand when debugging; stop with:  pkill -f game-mode-keep-apps/watch.sh
set -uo pipefail

LOG_DIR=$HOME/.local/state/game-mode-keep-apps
LOG=$LOG_DIR/watch.log
mkdir -p "$LOG_DIR"
CG=/sys/fs/cgroup/user.slice/user-$(id -u).slice/user@$(id -u).service
VRAM=$(ls /sys/class/drm/card*/device/mem_info_vram_used 2>/dev/null | head -1)

snap() {
    local vt unit swap frozen gs mem vram shell sess
    vt=$(cat /sys/class/tty/tty0/active 2>/dev/null)
    unit=$(systemctl is-active game-mode-keep-apps.service 2>/dev/null)
    swap=$(swapon --show=NAME --noheadings 2>/dev/null | tr '\n' ',' )
    frozen=$(grep -lx 'frozen 1' "$CG"/*.slice/*/cgroup.events 2>/dev/null | wc -l)
    gs=$(pgrep -f '^gamescope ' >/dev/null && echo up || echo down)
    mem=$(awk '/MemAvailable/ {printf "%d", $2/1024}' /proc/meminfo)
    vram=$([ -n "$VRAM" ] && echo $(( $(cat "$VRAM") / 1048576 )) || echo ?)
    # gnome-shell's own GPU memory: VRAM, and GTT (= moved to RAM by the driver).
    shell=$(cat /proc/$(pgrep -xo gnome-shell)/fdinfo/* 2>/dev/null | awk '/^drm-client-id/ {id=$2} /^drm-memory-(vram|gtt):/ {k=id $1; if(!(k in s)){s[k]=1; if($1~/vram/) v+=$2; else g+=$2}} END{printf "%d/%dM", v/1024, g/1024}')
    sess=$(loginctl list-sessions --no-legend 2>/dev/null | awk '$6=="user" {print $1":"$7}' | tr '\n' ' ')
    printf 'vt=%s unit=%s gamescope=%s frozen=%s swap=[%s] memfree=%sM vram=%sM shell-vram/gtt=%s sessions=[%s]' \
        "$vt" "$unit" "$gs" "$frozen" "$swap" "$mem" "$vram" "$shell" "$sess"
}

last="" n=0
echo "$(date '+%F %T') watch started" >>"$LOG"
while :; do
    s=$(snap)
    # memfree/vram change all the time: compare without them.
    key=$(sed -E 's/ memfree=[^ ]+ vram=[^ ]+ shell-vram\/gtt=[^ ]+//' <<<"$s")
    every=15                                   # heartbeat: 30 s, 10 s in game mode
    [[ $s == *unit=active* ]] && every=5
    if [ "$key" != "$last" ] || [ $((n % every)) -eq 0 ]; then
        echo "$(date '+%F %T') $s" >>"$LOG"
        last=$key
    fi
    n=$((n + 1))
    sleep 2
done
