#!/bin/bash
# Undo "game mode keeps my apps": puts back every file exactly as it was before
# the first install, removes every file the installer added, and removes the
# swapfile and its subvolume if the installer created them.
#   sudo bash ~/.local/share/game-mode-keep-apps/undo.sh
# (the desktop user is $SUDO_USER, else the user of $PKEXEC_UID, else the one
# install.sh recorded in /var/lib/game-mode-keep-apps/user)
set -euo pipefail

VAR=/var/lib/game-mode-keep-apps
MANIFEST=$VAR/manifest
LIB=/usr/local/lib/game-mode-keep-apps
SWAPDIR=/swap
SWAPFILE=$SWAPDIR/game-mode.swapfile
UNIT=game-mode-keep-apps.service
SWAP_BUSY=0

[ "$(id -u)" = 0 ] || { echo "run it with sudo:  sudo bash $0" >&2; exit 1; }
if [ ! -f "$MANIFEST" ]; then
    # No record, so nothing can be restored. If our files are still in place that
    # is a problem to report, not "nothing to do".
    for f in "$LIB/launcher" "/etc/systemd/system/$UNIT" /etc/polkit-1/rules.d/50-game-mode-keep-apps.rules; do
        if [ -e "$f" ]; then
            echo "Cannot undo: $MANIFEST is missing, but $f is still installed. Nothing was changed; the backups (if any) are in $VAR." >&2
            exit 1
        fi
    done
    echo "Nothing to undo (no $MANIFEST)."
    exit 0
fi

# Refused while game mode runs, like install.sh's gate: stopping the unit here would
# close Steam and the game (and the apps game mode froze) with no warning, for
# example when the settings app's toggle turns the add-on off mid-game.
case "$(systemctl is-active "$UNIT" 2>/dev/null)" in
    active | activating | deactivating)
        echo "Cannot undo: game mode is running; end it first (return to the desktop), then run undo again. Nothing was changed." >&2
        exit 1 ;;
esac

# The controller combo is a user service of the desktop user; undo runs as root.
# Removing its unit is all the "End GNOME" long hold needs: end-gnome.sh is just
# a file next to combo.py, with no unit or install step of its own.
# Root is never that user (the first of these that names a real user wins). If
# there is none, or the user is gone, only this part is skipped: the restore
# below needs no user, it works from the manifest.
COMBO_USER=""
for cand in "${SUDO_USER:-}" \
    "$([ -z "${PKEXEC_UID:-}" ] || id -nu "$PKEXEC_UID" 2>/dev/null || true)" \
    "$(head -1 "$VAR/user" 2>/dev/null || true)"; do
    if [ -n "$cand" ] && [ "$cand" != root ]; then COMBO_USER="$cand"; break; fi
done
COMBO_UID="$(id -u "$COMBO_USER" 2>/dev/null || true)"
COMBO_HOME="$(getent passwd "$COMBO_USER" 2>/dev/null | cut -d: -f6 || true)"
if [ -n "$COMBO_UID" ] && [ "$COMBO_UID" != 0 ] && [ -n "$COMBO_HOME" ]; then
    runuser -u "$COMBO_USER" -- env XDG_RUNTIME_DIR="/run/user/$COMBO_UID" \
        systemctl --user disable --now game-mode-combo.service 2>/dev/null || true
    rm -f -- "$COMBO_HOME/.config/systemd/user/game-mode-combo.service" || true
    # The launcher's steam.desktop override (steam-guard is removed with the rest of
    # $LIB below). Only ours: the mark is the launcher's GUARD_MARK.
    sd="$COMBO_HOME/.local/share/applications/steam.desktop"
    if grep -qxF "# game-mode-keep-apps: steam-guard (removed when game mode ends)" "$sd" 2>/dev/null; then
        rm -f -- "$sd" && echo "   removed $sd"
    fi
    runuser -u "$COMBO_USER" -- env XDG_RUNTIME_DIR="/run/user/$COMBO_UID" \
        systemctl --user daemon-reload 2>/dev/null || true
else
    echo "   note: no desktop user found (${COMBO_USER:-none known}); skipping the user's game-mode-combo.service. Everything else is restored." >&2
fi

echo "== 1/4 Game mode is not running"
systemctl reset-failed "$UNIT" 2>/dev/null || true
# Ending game mode starts a background swapoff; end it and do it here instead.
systemctl stop game-mode-keep-apps-swapoff.service 2>/dev/null || true
if grep -q "^$SWAPFILE " /proc/swaps; then
    echo "   turning the disk swap off (may take a minute)"
    swapoff "$SWAPFILE" || { SWAP_BUSY=1; echo "   WARNING: could not turn $SWAPFILE off; the files are still restored, the swapfile is kept" >&2; }
fi

echo "== 2/4 Restoring files"
# Pass 1: put back every original, newest entry first. Each is copied next to its
# target and renamed over it, so the target is never missing, and one failure is
# counted and does not stop the others. The loop reads a process substitution,
# not a pipe, so the count is not lost in a subshell.
FAILED=()
while IFS=$'\t' read -r path existed backup; do
    [ -n "$path" ] && [ "$existed" = 1 ] || continue
    if [ ! -e "$backup" ] && [ ! -L "$backup" ]; then
        echo "   FAILED: backup $backup is missing; left $path as it is" >&2
        FAILED+=("$path")
        continue
    fi
    tmp="$path.gmka-restore"
    rm -f -- "$tmp"
    if mkdir -p -- "$(dirname "$path")" && cp -a -- "$backup" "$tmp" && mv -f -- "$tmp" "$path"; then
        echo "   restored $path"
    else
        rm -f -- "$tmp"
        echo "   FAILED: could not restore $path from $backup; left as it is" >&2
        FAILED+=("$path")
    fi
done < <(tac "$MANIFEST")
if [ "${#FAILED[@]}" != 0 ]; then
    # Nothing is removed and the manifest stays, so a retry starts from the same
    # state: files we added can be the only fallback of a path that failed (the
    # .logout script of switch-to-gamescope).
    {
        echo
        echo "UNDO NOT COMPLETE: ${#FAILED[@]} file(s) could not be put back:"
        printf '   %s\n' "${FAILED[@]}"
        echo "Nothing was removed and $MANIFEST is kept. Fix the cause above and run undo.sh again."
    } >&2
    exit 1
fi
# Pass 2: remove what the installer added.
while IFS=$'\t' read -r path existed backup; do
    [ -n "$path" ] || continue
    if [ "$existed" = 2 ]; then
        # a directory the installer made; only if it is empty again
        if rmdir -- "$path" 2>/dev/null; then echo "   removed directory $path"; fi
    elif [ "$existed" != 1 ]; then
        if rm -f -- "$path"; then echo "   removed $path"; else echo "   FAILED: could not remove $path" >&2; FAILED+=("$path"); fi
    fi
done < <(tac "$MANIFEST")
if [ "${#FAILED[@]}" != 0 ]; then
    echo "UNDO NOT COMPLETE: could not remove: ${FAILED[*]}. $MANIFEST is kept; fix the cause and run undo.sh again." >&2
    exit 1
fi
rm -rf /run/game-mode-keep-apps
systemctl daemon-reload || true

echo "== 3/4 Swapfile"
if [ "$SWAP_BUSY" = 1 ]; then
    echo "   kept $SWAPFILE (still in use)"
elif [ -f "$VAR/created-swapfile" ]; then
    rm -f -- "$SWAPFILE"
    rm -f "$VAR/created-swapfile"
    echo "   removed $SWAPFILE"
fi
if [ "$SWAP_BUSY" = 0 ] && [ -f "$VAR/created-swap-subvolume" ]; then
    if [ -z "$(ls -A "$SWAPDIR" 2>/dev/null)" ]; then
        # Not fatal: the files are already restored and removed, so exiting here
        # would leave a half undone add-on that the next run mistakes for installed.
        # The marker stays so the subvolume is still known as ours.
        if btrfs subvolume delete "$SWAPDIR" >/dev/null; then
            echo "   removed subvolume $SWAPDIR"
            rm -f "$VAR/created-swap-subvolume"
        else
            echo "   WARNING: could not delete the subvolume $SWAPDIR; remove it yourself:  sudo btrfs subvolume delete $SWAPDIR" >&2
        fi
    else
        echo "   kept $SWAPDIR: it has other files in it"
        rm -f "$VAR/created-swap-subvolume"
    fi
fi

if [ "$SWAP_BUSY" = 1 ]; then
    # Keep the manifest: a second undo (it restores and removes again, harmlessly)
    # is then the way to finish, instead of "Nothing to undo" with the swapfile orphaned.
    {
        echo
        echo "UNDO NOT COMPLETE: the swapfile is still on. Everything else is restored."
        echo "Turn it off and run undo.sh again:  sudo swapoff $SWAPFILE && sudo bash $0"
        echo "(or remove it by hand:  sudo swapoff $SWAPFILE && sudo rm $SWAPFILE && sudo btrfs subvolume delete $SWAPDIR)"
        echo "$MANIFEST is kept."
    } >&2
    exit 1
fi

echo "== 4/4 Done"
ts=$(date +%Y%m%d-%H%M%S)
mv "$MANIFEST" "$VAR/manifest.undone-$ts"
echo "   Backups stay in $VAR (safe to delete later)."
echo "   The Game Mode button uses the old logout switch again."
