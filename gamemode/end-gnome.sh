#!/bin/bash
# End GNOME while game mode runs, to free GNOME's memory (RAM and VRAM) for the game.
# Started by combo.py on a long View + Menu hold (5 s or more), as the transient
# user unit game-mode-end-gnome. It asks first; the default is to keep GNOME.
#
# Flow: find the GNOME session, check the D-Bus keeper, switch to GNOME (so the
# question is seen and the launcher's watcher thaws the apps), ask, and on
# "End GNOME" log GNOME out and put the game back on screen.
#
# Why each part is the way it is:
#  - The GNOME session id is resolved, not just read: the id the root-hook recorded
#    (/run/game-mode-keep-apps/gnome-session) is never rewritten, so after one
#    End GNOME and a new login it points at a dead session. It is used while it
#    still is "a GNOME session"; else the user's current Display session; else
#    there is none and we say so and stop. Never a guess by tty. The rule
#    (is_gnome_session) is the same in combo.py and the launcher: change them together.
#  - Before anything is shown or asked, the bus keeper must be loaded: the drop-in
#    keep-for-game-mode.conf on gnome-session-restart-dbus.service is what stops
#    the GNOME logout from restarting the user D-Bus under Steam. If gnome-session
#    ever renames that unit the drop-in silently stops applying, and logging out
#    would take Steam's bus (and the keyring) with it. So we refuse instead.
#  - The screen is switched to GNOME first: a dialog on a hidden session would
#    just time out. The launcher's watcher thaws GNOME's frozen apps by itself
#    whenever GNOME is the active session, so the freezer is NOT called here.
#  - The flag $XDG_RUNTIME_DIR/game-mode-switch is created BEFORE the logout.
#    Without it a GNOME logout restarts the user D-Bus, which would break Steam
#    running on tty3 (see gnome-session-restart-dbus.service.d/keep-for-game-mode.conf).
#    lock-on-autologin removes it at the next GNOME login. If the logout does not
#    finish (or gnome-session-quit fails), the flag stays: removing it while a
#    logout may still be pending could let the bus restart. The root side removes
#    a leftover flag when game mode stops.
#  - gnome-session-quit runs WITHOUT --force: an app that wants to save its work
#    may stop the logout. We then stay on GNOME instead of killing the app.
#  - After the session is gone GDM's greeter tends to grab the screen, so the game
#    session is activated again for 15 s.
# Test-only hooks (nothing else is overridable): commands come from PATH (stubs),
# GMKA_ROOT_STATE moves /run/game-mode-keep-apps, END_GNOME_WAIT_S shortens the
# 30 s logout wait.
set -uo pipefail

RT="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/game-mode-keep-apps"
ROOT_STATE="${GMKA_ROOT_STATE:-/run/game-mode-keep-apps}"
WAIT_S="${END_GNOME_WAIT_S:-30}"
FLAG="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/game-mode-switch"

# Log to the report file (same "HH:MM:SS text" lines the other parts write) and
# to the journal. printf's %T avoids calling date.
log() {
    local msg="end-gnome: $*"
    printf '%(%H:%M:%S)T %s\n' -1 "$msg" >> "$RT/report.txt" 2>/dev/null || true
    logger -t game-mode-end-gnome -- "$msg" 2>/dev/null || true
}

read_id() { local v=""; [ -r "$1" ] && read -r v < "$1"; printf '%s' "$v"; }

# Is session $1 "a GNOME session"? Type=wayland, Class=user, Remote=no, State
# active or online, User = this uid, and not the game session. Parsed as
# key=value lines: loginctl does not keep the order of the -p options.
is_gnome_session() {
    local id="$1" k v type="" class="" remote="" state="" user=""
    [ -n "$id" ] && [ "$id" != "$GAME" ] || return 1
    while IFS='=' read -r k v; do
        case "$k" in
            Type) type="$v" ;;
            Class) class="$v" ;;
            Remote) remote="$v" ;;
            State) state="$v" ;;
            User) user="$v" ;;
        esac
    done < <(loginctl show-session "$id" -p Type -p Class -p Remote -p State -p User 2>/dev/null)
    [ "$type" = wayland ] && [ "$class" = user ] && [ "$remote" = no ] \
        && { [ "$state" = active ] || [ "$state" = online ]; } && [ "$user" = "$(id -u)" ]
}

# The recorded id if it still is a GNOME session, else the user's Display session
# if that is one, else nothing (empty output).
resolve_gnome() {
    local display
    if is_gnome_session "$1"; then printf '%s' "$1"; return; fi
    display="$(loginctl show-user "$(id -u)" -p Display --value 2>/dev/null)"
    [ "$display" != "$1" ] && is_gnome_session "$display" && printf '%s' "$display"
    return 0
}

# The D-Bus keeper (see the header) counts as there when the unit is loaded and
# the drop-in is among its drop-ins. Parsed as key=value lines, like above.
keeper_loaded() {
    local k v load="" dropins=""
    while IFS='=' read -r k v; do
        case "$k" in
            LoadState) load="$v" ;;
            DropInPaths) dropins="$v" ;;
        esac
    done < <(systemctl --user show gnome-session-restart-dbus.service -p LoadState -p DropInPaths 2>/dev/null)
    [ "$load" = loaded ] && [[ "$dropins" == *keep-for-game-mode.conf* ]]
}

# Used VRAM of the first GPU that reports it, in MB, or "n/a".
vram_total_mb() {
    local f v
    for f in /sys/class/drm/card*/device/mem_info_vram_used; do
        [ -r "$f" ] || continue
        read -r v < "$f" && { echo $((v / 1048576)); return; }
    done
    echo "n/a"
}

# VRAM held by gnome-shell itself, in MB: the sum of drm-memory-vram over its
# fdinfo files. One DRM client can show up on several file descriptors, so the
# sum counts each drm-client-id once.
gnome_shell_vram_mb() {
    local pid out
    pid="$(pgrep -xo -u "$(id -u)" gnome-shell 2>/dev/null)" || { echo "none"; return; }
    [ -n "$pid" ] || { echo "none"; return; }
    out="$(awk '
        function flush() { if (v != "" && !(id in seen)) { seen[id] = 1; sum += v } id = ""; v = "" }
        FNR == 1 { flush(); id = FILENAME }
        /^drm-client-id:/ { id = $2 }
        /^drm-memory-vram:/ {
            u = $3
            v = $2 * (u == "KiB" ? 1024 : u == "MiB" ? 1048576 : u == "GiB" ? 1073741824 : 1)
        }
        END { flush(); printf "%d", sum / 1048576 }
    ' /proc/"$pid"/fdinfo/* 2>/dev/null)"
    echo "${out:-n/a}"
}

# The GNOME session counts as alive while it is listed and still active/online.
# "closing" means the logout is through.
gnome_alive() {
    loginctl list-sessions --no-legend 2>/dev/null | awk -v id="$GNOME" '$1 == id { f = 1 } END { exit !f }' || return 1
    case "$(loginctl show-session "$GNOME" -p State --value 2>/dev/null)" in
        active | online) return 0 ;;
    esac
    return 1
}

active_session() { loginctl show-seat seat0 -p ActiveSession --value 2>/dev/null; }

# ---- 0. preconditions --------------------------------------------------------
if [ "$(read_id "$RT/state")" != "running" ]; then
    log "game mode is not running; nothing to do"
    exit 0
fi
GAME="$(read_id "$RT/game-session")"
if [ -z "$GAME" ]; then
    log "game session id not readable; nothing to do"
    exit 0
fi
GNOME="$(resolve_gnome "$(read_id "$ROOT_STATE/gnome-session")")"
if [ -z "$GNOME" ]; then
    log "no GNOME session to end"
    exit 0
fi
# One run at a time (a second long hold while the question is open).
exec 9> "$RT/end-gnome.lock" || exit 0
flock -n 9 || exit 0
# Before the screen is switched or anything is asked, see the header.
if ! keeper_loaded; then
    log "the D-Bus keeper drop-in is not loaded; not ending GNOME (Steam would lose its bus)"
    exit 0
fi

# ---- 1. show GNOME ------------------------------------------------------------
loginctl activate "$GNOME" 2>/dev/null
for ((i = 0; i < 10; i++)); do
    [ "$(active_session)" = "$GNOME" ] && break
    sleep 0.5
done
if [ "$(active_session)" != "$GNOME" ]; then
    log "could not switch to GNOME in 5 s; not asking"
    exit 0
fi

# ---- 2. ask -------------------------------------------------------------------
# This runs from a user unit, which has no WAYLAND_DISPLAY. Read it from the
# user manager at run time (the number can change between logins).
wl="" xd="" bus=""
while IFS='=' read -r k v; do
    case "$k" in
        WAYLAND_DISPLAY) wl="$v" ;;
        DISPLAY) xd="$v" ;;
        DBUS_SESSION_BUS_ADDRESS) bus="$v" ;;
    esac
done < <(systemctl --user show-environment 2>/dev/null)
export WAYLAND_DISPLAY="${wl:-wayland-0}"
[ -n "$xd" ] && export DISPLAY="$xd"
# gnome-session-quit talks to the session over the user bus.
[ -n "$bus" ] && export DBUS_SESSION_BUS_ADDRESS="$bus"
: "${DBUS_SESSION_BUS_ADDRESS:=unix:path=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus}"
export DBUS_SESSION_BUS_ADDRESS

# Cancel is the default and the timeout answer: only a deliberate "End GNOME" ends it.
zenity --question --title="End GNOME?" \
    --text="End GNOME to free its memory for the game?\n\nYour open apps will close. The game keeps running.\nWhen you leave game mode, you log in again." \
    --ok-label="End GNOME" --cancel-label="Keep GNOME open" --default-cancel --timeout=30 --no-wrap
rc=$?
if [ "$rc" -ne 0 ]; then
    log "kept GNOME open (dialog rc=$rc)"
    exit 0
fi

# ---- 3. end GNOME -------------------------------------------------------------
touch "$FLAG"   # first, see the header
vram_before="$(vram_total_mb)"
shell_before="$(gnome_shell_vram_mb)"
log "ending GNOME session $GNOME; VRAM before: ${vram_before} MB used, gnome-shell ${shell_before} MB"
# The login-requested comparison in step 5 starts here, not at the pull-back loop:
# a swap pressed while the logout is still running (the session is "closing", so
# the combo shows the login screen) touches login-requested during the wait below.
end_start="$RT/.endgnome-start"
touch "$end_start"
gnome-session-quit --logout --no-prompt
qrc=$?
[ "$qrc" -eq 0 ] || log "gnome-session-quit returned $qrc"

# ---- 4. wait for the session to end --------------------------------------------
gone=0
for ((i = 0; i < WAIT_S * 2; i++)); do
    if ! gnome_alive; then gone=1; break; fi
    sleep 0.5
done
if [ "$gone" -ne 1 ]; then
    rm -f "$end_start"
    log "GNOME did not end in ${WAIT_S} s (an app may be asking to save); staying on GNOME"
    exit 0   # the flag stays on purpose
fi

# ---- 5. back to the game --------------------------------------------------------
# GDM's greeter can take the screen once GNOME is gone, and it may do so a moment
# later: keep putting the game back for 15 s. Except when the user asked for the
# login screen themselves (the controller combo's swap hold touches login-requested
# before asking GDM): that file newer than the start of End GNOME (not of this
# loop: the press may come during the logout wait above) ends the pull-back, or
# the game would be put straight back over the login screen they just opened.
login_mark="$RT/login-requested"
activations=0
asked=0
for ((i = 0; i < 30; i++)); do
    if [ "$login_mark" -nt "$end_start" ]; then
        asked=1
        break
    fi
    if [ "$(active_session)" != "$GAME" ]; then
        loginctl activate "$GAME" 2>/dev/null
        activations=$((activations + 1))
    fi
    sleep 0.5
done
rm -f "$end_start"
if [ "$asked" -eq 1 ]; then
    log "GNOME ended; the login screen was asked for, not putting the game back (activated ${activations}x)"
elif [ "$(active_session)" = "$GAME" ]; then
    log "GNOME ended; back to the game (activated ${activations}x)"
else
    log "GNOME ended; the game screen did not come back (activated ${activations}x)"
fi
sleep 10
log "VRAM after: $(vram_total_mb) MB used (before: ${vram_before} MB)"
exit 0
