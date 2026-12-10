#!/bin/bash
# Read-only health check for "game mode keeps my apps". No sudo, changes nothing.
#   bash ~/.local/share/game-mode-keep-apps/check.sh
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
LIB=/usr/local/lib/game-mode-keep-apps
UNIT=game-mode-keep-apps.service
RULE=/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules
BIN=$HOME/.local/bin
SWAPDIR=/swap
SWAPFILE=$SWAPDIR/game-mode.swapfile
RT="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/game-mode-keep-apps"
fails=0

pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'SKIP  %s\n' "$*"; }
info() { printf 'INFO  %s\n' "$*"; }
# Worth a look, but not a failure of the install: does not change the exit code.
warn() { printf 'WARN  %s\n' "$*"; }

# The installed files and the staged copies they come from. The three files that
# name the desktop user are staged with @USER@ @UID@ @HOME@; they are filled in
# for this user, as install.sh does.
STAGED_PAIRS=()
for f in launcher root-hook freezer steam-guard bin/steamos-session-select; do STAGED_PAIRS+=("$HERE/files/lib/$f|$LIB/$f"); done
STAGED_PAIRS+=("$HERE/files/game-mode-keep-apps.service|/etc/systemd/system/$UNIT"
               "$HERE/files/50-game-mode-keep-apps.rules|$RULE"
               "$HERE/files/switch-to-gamescope|$BIN/switch-to-gamescope"
               "$HERE/files/game-mode-sound|$BIN/game-mode-sound"
               "$HERE/files/game-mode-sound.desktop|$HOME/.local/share/applications/game-mode-sound.desktop")
# @BIN@ is only in game-mode-sound.desktop (install.sh points it at the user's bin).
staged_matches() { # staged installed
    sed -e "s#@USER@#$(id -un)#g" -e "s#@UID@#$(id -u)#g" -e "s#@HOME@#$HOME#g" -e "s#@BIN@#$BIN#g" -- "$1" | cmp -s - "$2"
}
# sha256 of a staged file as install.sh would render it (the polkit rule's .sha256 record).
staged_sha() { # staged
    sed -e "s#@USER@#$(id -un)#g" -e "s#@UID@#$(id -u)#g" -e "s#@HOME@#$HOME#g" -e "s#@BIN@#$BIN#g" -- "$1" | sha256sum | cut -d' ' -f1
}
# What install.sh writes to $LIB/gamescope-session.facts. It has no staged copy
# (it is made from the system), so --files-only compares against this.
GS_SESSION=/usr/lib/steamos/gamescope-session
facts_expected() {
    local pkg sha
    pkg="$(pacman -Q gamescope-session-cachyos 2>/dev/null)" || return 1
    sha="$(sha256sum <"$GS_SESSION" 2>/dev/null)" || return 1
    printf 'package=%s\nsession_sha256=%s\n' "$pkg" "${sha%% *}"
}

# --files-only: only the "installed == staged" compare below, for Aura Glass to
# tell, after a root install run by hand, that the files are the current ones.
# It needs no root: exit 0 only when EVERY file install.sh puts down was read and
# matches its staged copy; 1 on the first that differs, is missing, or cannot be
# read. A file this user cannot read and has no readable record of (the polkit
# rule, in a root-only folder, is judged by its recorded hash) is "not checkable",
# not "matching": the caller then keeps the root part due, or an edit to that
# file would never be installed.
if [ "${1:-}" = --files-only ]; then
    for pair in "${STAGED_PAIRS[@]}"; do
        staged="${pair%%|*}" installed="${pair#*|}"
        [ -r "$staged" ] || continue
        # The rule sits in a root-only folder: judge it by the hash install.sh
        # recorded in $LIB; with no readable record it is "not checkable" below.
        if [ "$installed" = "$RULE" ] && [ ! -r "$RULE" ] && [ -r "$LIB/polkit-rule.sha256" ]; then
            [ "$(cat "$LIB/polkit-rule.sha256")" = "$(staged_sha "$staged")" ] \
                || { echo "files differ: $RULE is not the staged copy (its recorded hash differs)"; exit 1; }
            continue
        fi
        if [ ! -e "$installed" ]; then
            [ -r "${installed%/*}" ] && [ -x "${installed%/*}" ] \
                || { echo "not checkable: $installed (its folder cannot be read without root)"; exit 1; }
            echo "files differ: $installed is missing"
            exit 1
        fi
        [ -r "$installed" ] || { echo "not checkable: $installed (cannot be read without root)"; exit 1; }
        staged_matches "$staged" "$installed" || { echo "files differ: $installed is not the staged copy"; exit 1; }
    done
    facts="$LIB/gamescope-session.facts"
    if [ ! -r "$facts" ]; then echo "not checkable: $facts (missing or cannot be read)"; exit 1; fi
    want="$(facts_expected)" || { echo "not checkable: $facts (this system's gamescope-session facts cannot be read)"; exit 1; }
    [ "$(cat "$facts")" = "$want" ] || { echo "files differ: $facts is not what install.sh would write now"; exit 1; }
    echo "installed files match the staged copies"
    exit 0
fi

[ -d /usr/local/lib/game-mode-keep-apps ] || echo "NOTE  not installed yet: ./install.sh --game-mode-keep-apps in the Aura Glass folder, or sudo bash $HERE/install.sh (until then most lines FAIL)"

# --- CachyOS gate: the same three checks install.sh makes before it changes anything
osrel=/etc/os-release
[ -r "$osrel" ] || osrel=/usr/lib/os-release
os_id=""
[ -r "$osrel" ] && os_id="$(sed -n 's/^ID=//p' "$osrel" | head -1 | tr -d "\"'")"
if [ "$os_id" = cachyos ]; then pass "system is CachyOS (ID=cachyos)"; else fail "not CachyOS: $osrel says ID='${os_id:-none}' (this add-on is CachyOS only)"; fi
if pacman -Qq gamescope-session-cachyos >/dev/null 2>&1; then pass "package gamescope-session-cachyos installed"; else fail "package gamescope-session-cachyos not installed"; fi
if [ -f "$GS_SESSION" ]; then pass "$GS_SESSION exists"; else fail "$GS_SESSION missing"; fi
# The launcher's environment was copied from that session script. install.sh saved
# the package version and the script's hash; a CachyOS update that changes them
# means the copy may be out of date.
facts="$LIB/gamescope-session.facts"
if [ -r "$facts" ]; then
    saved_pkg="$(sed -n 's/^package=//p' "$facts")"
    saved_sha="$(sed -n 's/^session_sha256=//p' "$facts")"
    now_pkg="$(pacman -Q gamescope-session-cachyos 2>/dev/null)"
    now_sha="$(sha256sum <"$GS_SESSION" 2>/dev/null | cut -d' ' -f1)"
    if [ "$saved_pkg" = "$now_pkg" ] && [ "$saved_sha" = "$now_sha" ]; then
        pass "gamescope-session unchanged since install ($now_pkg)"
    else
        warn "CachyOS changed gamescope-session; re-check the launcher env (installed with '$saved_pkg', now '${now_pkg:-none}'; script hash $([ "$saved_sha" = "$now_sha" ] && echo same || echo changed))"
    fi
else
    skip "no saved gamescope-session facts ($facts): installed before this check existed? re-run install.sh"
fi

# --- installed files
for f in launcher root-hook freezer steam-guard bin/steamos-session-select; do
    if [ -x "$LIB/$f" ]; then
        if bash -n "$LIB/$f" 2>/dev/null; then pass "$LIB/$f"; else fail "$LIB/$f has a syntax error"; fi
    else
        fail "$LIB/$f missing (not installed yet?)"
    fi
done

load="$(systemctl show -p LoadState --value "$UNIT" 2>/dev/null)"
[ "$load" = loaded ] && pass "$UNIT loaded" || fail "$UNIT LoadState=$load"
state="$(systemctl is-active "$UNIT" 2>/dev/null)"
info "$UNIT is $state"
[ "$state" = failed ] && fail "$UNIT failed last time: journalctl -u $UNIT -b | tail -50"

if [ -r "$RULE" ]; then
    pass "polkit rule present"
elif [ -r /etc/polkit-1/rules.d ]; then
    fail "polkit rule $RULE missing"
else
    skip "polkit rule: /etc/polkit-1/rules.d is not readable without sudo"
fi
if command -v pkcheck >/dev/null; then
    if pk_out=$(pkcheck --action-id org.freedesktop.systemd1.manage-units --process $$ \
        --detail unit "$UNIT" --detail verb start 2>&1); then
        pass "polkit lets $(id -un) start $UNIT without a password"
    elif grep -q "Only trusted callers" <<<"$pk_out"; then
        # polkit only accepts --detail from root; systemd (root) passes them for
        # real, so this cannot be tested without sudo.
        printf 'INFO  polkit rule: cannot be tested without sudo (the Game Mode button is the test)\n'
    else
        fail "polkit would ask for a password to start $UNIT"
    fi
fi

# --- Game Mode button
if grep -q GAME-MODE-KEEP-APPS "$BIN/switch-to-gamescope" 2>/dev/null; then
    pass "$BIN/switch-to-gamescope is the new version"
else
    fail "$BIN/switch-to-gamescope is still the old logout version"
fi
if [ -x "$BIN/switch-to-gamescope.logout" ] && grep -q gnome-session-quit "$BIN/switch-to-gamescope.logout"; then
    pass "old logout switch kept as fallback (switch-to-gamescope.logout)"
else
    fail "no fallback $BIN/switch-to-gamescope.logout"
fi
# Not shipped: a private logout setup some users kept from before this add-on. Not
# needed (the fallback is switch-to-gamescope.logout above), so never a FAIL.
for f in "$BIN/set-login-session" /etc/systemd/system/session-switch.service; do
    [ -e "$f" ] && info "older logout setup still present: $f"
done

# --- swap
if [ -d "$SWAPDIR" ] && [ "$(stat -c %i "$SWAPDIR")" = 256 ]; then
    pass "$SWAPDIR is its own btrfs subvolume (not in snapshots)"
else
    fail "$SWAPDIR subvolume missing"
fi
if [ -f "$SWAPFILE" ]; then
    pass "$SWAPFILE exists ($(du -h --apparent-size "$SWAPFILE" 2>/dev/null | cut -f1))"
else
    fail "$SWAPFILE missing: apps stay in RAM in game mode (still works)"
fi
grep -q "$SWAPFILE" /etc/fstab 2>/dev/null && fail "$SWAPFILE is in /etc/fstab (should not be)" || pass "swapfile not in fstab"
if grep -q "^$SWAPFILE " /proc/swaps; then
    case "$state" in
        active | activating) info "swapfile on (game mode is running)" ;;
        deactivating) info "swapfile still turning off after game mode (can take minutes)" ;;
        *) if systemctl is-active -q game-mode-keep-apps-swapoff.service 2>/dev/null; then
               info "swapfile turning off in the background (journalctl -u game-mode-keep-apps-swapoff)"
           else fail "swapfile is on but game mode is not running"; fi ;;
    esac
else
    pass "swapfile off"
fi

# --- leftovers / current session
if [ -s "$RT/frozen.list" ]; then
    fail "apps still recorded as frozen ($RT/frozen.list): $LIB/freezer thaw"
else
    pass "no frozen apps left over"
fi
frozen="$(systemctl --user list-units --type=service,scope --state=active --no-legend --plain 2>/dev/null \
    | while read -r u _; do
        [ "$(systemctl --user show -p FreezerState --value "$u" 2>/dev/null)" = frozen ] && echo "$u"
    done)"
[ -z "$frozen" ] && pass "nothing in your session is frozen" || fail "frozen now: $(echo "$frozen" | tr '\n' ' ')"

disp="$(loginctl show-user "$(id -un)" -p Display --value 2>/dev/null)"
if [ -n "$disp" ] && [ "$(loginctl show-session "$disp" -p Type --value 2>/dev/null)" = wayland ]; then
    pass "GNOME session found: $disp on $(loginctl show-session "$disp" -p TTY --value 2>/dev/null)"
else
    fail "no GNOME wayland session found (game mode would use the old logout way)"
fi
t3=""
while read -r id _; do
    [ "$(loginctl show-session "$id" -p TTY --value 2>/dev/null)" = tty3 ] && t3="$id"
done < <(loginctl list-sessions --no-legend 2>/dev/null)
if [ -z "$t3" ]; then pass "tty3 free"
elif [ "$state" != inactive ] && [ "$state" != failed ]; then info "tty3 session $t3 (game mode $state)"
else fail "tty3 is used by session $t3 (game mode would refuse to start)"
fi
for g in getty@tty3.service autovt@tty3.service; do
    systemctl is-active -q "$g" 2>/dev/null \
        && info "$g shows a login prompt on tty3 (fine: game mode stops it when it starts)"
done

# --- installed == staged (STAGED_PAIRS, at the top). A difference means
# install.sh was not re-run after an edit here (or the other way round). Only
# files this user can read are compared.
cmp_staged() { # staged installed
    [ -r "$2" ] || return 0
    [ -r "$1" ] || return 0
    if staged_matches "$1" "$2"; then
        pass "$2 is the staged copy"
    else
        warn "$2 differs from the staged $1 (re-run install.sh?)"
    fi
}
for pair in "${STAGED_PAIRS[@]}"; do cmp_staged "${pair%%|*}" "${pair#*|}"; done

# --- the desktop side
# The D-Bus keeper: without its drop-in a GNOME logout (End GNOME) would restart
# the user D-Bus under Steam. end-gnome.sh refuses when it is missing.
keeper_load="" keeper_dropins=""
while IFS='=' read -r k v; do
    case "$k" in LoadState) keeper_load="$v" ;; DropInPaths) keeper_dropins="$v" ;; esac
done < <(systemctl --user show gnome-session-restart-dbus.service -p LoadState -p DropInPaths 2>/dev/null)
if [ "$keeper_load" = loaded ] && [[ "$keeper_dropins" == *keep-for-game-mode.conf* ]]; then
    pass "gnome-session-restart-dbus.service loaded with keep-for-game-mode.conf"
else
    warn "gnome-session-restart-dbus.service: LoadState='${keeper_load:-none}', DropInPaths='${keeper_dropins:-none}' has no keep-for-game-mode.conf: End GNOME will refuse"
fi
if systemctl --user is-active game-mode-combo.service >/dev/null 2>&1; then
    pass "game-mode-combo.service active (pad combo)"
else
    warn "game-mode-combo.service is not active: the View + Menu combo does nothing"
fi
# A text login (for example the tty4 one used to test the emergency stop) is
# another session of this user; it can end up as the "active" one.
me="$(id -un)"
while read -r id _; do
    [ "$(loginctl show-session "$id" -p Name --value 2>/dev/null)" = "$me" ] || continue
    [ "$(loginctl show-session "$id" -p Type --value 2>/dev/null)" = tty ] || continue
    vt="$(loginctl show-session "$id" -p TTY --value 2>/dev/null)"
    [[ $vt =~ ^tty[0-9]+$ ]] && [ "$vt" != tty3 ] && warn "a text login is open on $vt (session $id): log out of it when you are done testing"
done < <(loginctl list-sessions --no-legend 2>/dev/null)
# end-gnome.sh makes this flag before a GNOME logout; the root side removes it
# when game mode stops and GNOME is alive, lock-on-autologin at the next login.
case "$state" in
    active | activating | deactivating) ;;
    *) [ -e "${RT%/game-mode-keep-apps}/game-mode-switch" ] \
        && warn "leftover ${RT%/game-mode-keep-apps}/game-mode-switch flag while game mode is not running (the next GNOME login removes it)" ;;
esac
# A debug helper (watch.sh run as a user unit) that watches the system; not part of the add-on.
if systemctl --user is-active game-mode-watch.service >/dev/null 2>&1; then
    warn "game-mode-watch (test helper) is running: systemctl --user stop game-mode-watch"
fi

# --- python-evdev: combo.py reads the pad with it; without it the combo does nothing
if python3 -I -c 'import evdev' 2>/dev/null; then
    pass "python-evdev installed (controller combo)"
else
    warn "python-evdev missing: the controller combo cannot run (sudo pacman -S python-evdev); the Game Mode button still works"
fi

# --- tools
for c in gamescope steam mangoapp systemd-run zenity notify-send; do
    command -v "$c" >/dev/null && pass "found $c" || fail "missing $c"
done

# --- what would be frozen right now
fz="$LIB/freezer"
[ -x "$fz" ] || fz="$HERE/files/lib/freezer"
info "what game mode would pause right now ($fz list):"
bash "$fz" list 2>&1 | head -40 | sed 's/^/      /'

echo
[ "$fails" = 0 ] && echo "All checks passed." || echo "$fails check(s) failed."
exit $((fails > 0))
