#!/bin/bash
# Install "game mode keeps my apps".
# Aura Glass runs this for you (./install.sh --game-mode-keep-apps). By hand:
#   sudo bash gamemode/install.sh [--user NAME]
# The desktop user is --user NAME, else $SUDO_USER, else the user of $PKEXEC_UID.
# Without root, to see whether this machine can take it (prints "ok" or why not;
# exit 0 = yes, 3 = no; changes nothing):
#   bash gamemode/install.sh --check-only
# Undo everything:
#   sudo bash gamemode/undo.sh
#
# Safe to run again: files it already replaced are not backed up a second time
# (the first backup, of YOUR original, is the one undo.sh restores).
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SRC="$HERE/files"
LIB=/usr/local/lib/game-mode-keep-apps
VAR=/var/lib/game-mode-keep-apps
MANIFEST=$VAR/manifest            # path <TAB> existed(0/1) <TAB> backup file
BACKUP=$VAR/backup-$(date +%Y%m%d-%H%M%S)
SWAPDIR=/swap
SWAPFILE=$SWAPDIR/game-mode.swapfile
SWAPSIZE=32G
UNIT=game-mode-keep-apps.service
MARK=GAME-MODE-KEEP-APPS

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok: %s\n' "$*"; }
die() { printf '\nERROR: %s\nStopped here. Run install.sh again after fixing it, or undo.sh to put everything back.\n' "$*" >&2; exit 1; }

TARGET_USER=""
CHECK_ONLY=0
while [ $# -gt 0 ]; do
    case "$1" in
        --user) [ $# -ge 2 ] || die "--user needs a name"; TARGET_USER="$2"; shift 2 ;;
        --user=*) TARGET_USER="${1#--user=}"; shift ;;
        --check-only) CHECK_ONLY=1; shift ;;
        *) die "unknown option '$1' (use --user NAME or --check-only)" ;;
    esac
done

# The one gate, used by --check-only and by the real install. Prints the reason
# and returns 1 on the first failure; prints nothing and returns 0 when this
# machine can take the add-on. It changes nothing.
# CachyOS-only: the launcher copies the environment of CachyOS's own
# gamescope-session, and the files this installs assume that package's layout,
# so on any other system (or another packaging of it) the result would be a
# black screen, not a clear error. ID_LIKE=arch is NOT enough on purpose: Arch,
# Manjaro and EndeavourOS are "like" it and do not ship that package.
# Each check is its own `if`: under `set -e -o pipefail` a failing grep/pacman in
# a pipeline would end the script silently, with no message.
OSREL=/etc/os-release
GS_SESSION=/usr/lib/steamos/gamescope-session
gate() {
    local os_id="" c
    [ -r "$OSREL" ] || OSREL=/usr/lib/os-release
    if [ -r "$OSREL" ]; then
        os_id="$(sed -n 's/^ID=//p' "$OSREL" | head -1 | tr -d "\"'")"
    fi
    if [ "$os_id" != cachyos ]; then
        echo "this add-on is for CachyOS only: $OSREL says ID='${os_id:-none}', not 'cachyos' (ID_LIKE does not count)"
        return 1
    fi
    if ! pacman -Qq gamescope-session-cachyos >/dev/null 2>&1; then
        echo "package gamescope-session-cachyos is not installed ('pacman -Qq gamescope-session-cachyos' failed)"
        return 1
    fi
    if [ ! -f "$GS_SESSION" ]; then
        echo "$GS_SESSION does not exist (it is the session script the launcher copies its environment from)"
        return 1
    fi
    for c in gamescope steam loginctl runuser systemd-run btrfs swapon swapoff setsid flock; do
        if ! command -v "$c" >/dev/null; then
            echo "command '$c' not found"
            return 1
        fi
    done
    case "$(systemctl is-active "$UNIT" 2>/dev/null)" in
        active | activating | deactivating)
            echo "game mode is running right now. Return to the desktop first."
            return 1 ;;
    esac
    return 0
}

if [ "$CHECK_ONLY" = 1 ]; then
    if reason="$(gate)"; then
        echo ok
        exit 0
    fi
    echo "$reason"
    exit 3
fi

[ "$(id -u)" = 0 ] || die "run it with sudo:  sudo bash $HERE/install.sh"

# The desktop user the add-on is installed for. Root cannot be it: the button,
# the polkit rule and the combo all belong to a person's own session.
if [ -z "$TARGET_USER" ]; then TARGET_USER="${SUDO_USER:-}"; fi
if [ -z "$TARGET_USER" ] && [ -n "${PKEXEC_UID:-}" ]; then
    TARGET_USER="$(id -nu "$PKEXEC_UID" 2>/dev/null || true)"
fi
[ -n "$TARGET_USER" ] || die "no desktop user to install for: run it with sudo from that user's session, or pass --user NAME"
[ "$TARGET_USER" != root ] || die "the desktop user cannot be root: pass --user NAME"
USER_NAME=$TARGET_USER
USER_ID="$(id -u "$USER_NAME" 2>/dev/null || true)"
[ -n "$USER_ID" ] || die "user $USER_NAME not found"
[ "$USER_ID" != 0 ] || die "the desktop user cannot be root: pass --user NAME"
HOME_DIR="$(getent passwd "$USER_NAME" | cut -d: -f6 || true)"
[ -n "$HOME_DIR" ] || die "no home directory for $USER_NAME"
# root-hook gets both inside double quotes, and the manifest is tab-separated.
case "$USER_NAME$HOME_DIR" in
    *[\"\$\`\\]* | *$'\t'* | *$'\n'*) die "the user name or home directory has a character this installer cannot template safely (one of: double quote, dollar, backtick, backslash, tab, newline)" ;;
esac

for f in launcher root-hook freezer steam-guard bin/steamos-session-select; do
    [ -f "$SRC/lib/$f" ] || die "missing $SRC/lib/$f"
done
for f in switch-to-gamescope game-mode-keep-apps.service 50-game-mode-keep-apps.rules; do
    [ -f "$SRC/$f" ] || die "missing $SRC/$f"
done
if ! reason="$(gate)"; then die "$reason"; fi

step "1/6 Backups go to $BACKUP"
mkdir -p "$VAR"
chmod 700 "$VAR"
touch "$MANIFEST"
# undo.sh runs as root with no way to know whose desktop this was (no sudo
# user when it is run from a root shell), so it reads the name from here.
printf '%s\n' "$USER_NAME" >"$VAR/user"

# The few files that name the user, their uid or their home carry @USER@, @UID@
# and @HOME@; this turns them into the file put() installs. The values go into
# a sed replacement, where \ & | and the # delimiter would mean something else.
sed_val() { printf '%s' "$1" | sed 's/[\\&#|]/\\&/g'; }
render() { # template -> stdout
    sed -e "s#@USER@#$(sed_val "$USER_NAME")#g" -e "s#@UID@#$(sed_val "$USER_ID")#g" \
        -e "s#@HOME@#$(sed_val "$HOME_DIR")#g" -- "$1"
}

in_manifest() { cut -f1 "$MANIFEST" | grep -qxF -- "$1"; }

# Create the missing parent directories of DEST, outermost first, each recorded in
# the manifest (existed=2) BEFORE the file that needs it: undo walks the manifest
# newest first, so it empties the innermost directory first and removes only the
# ones this installer made. They get the owner of the file (mkdir -p as root would
# leave a root-owned ~/.local/share/applications in the user's home).
mkdir_for() { # dest owner
    local d missing=() m
    d="$(dirname "$1")"
    while [ ! -d "$d" ]; do missing=("$d" "${missing[@]}"); d="$(dirname "$d")"; done
    for m in "${missing[@]}"; do
        printf '%s\t2\t-\n' "$m" >>"$MANIFEST"
        install -d -m 755 -o "${2%:*}" -g "${2#*:}" -- "$m"
    done
}

# Back up DEST once (first install only), then put SRC there.
# Optional 5th argument ORIG: a file that IS the original of DEST (DEST itself
# is ours already), so that one is what gets backed up.
# A DEST that already carries our marker is never backed up as an "original":
# restoring it at undo would put OUR script back. That happens when the manifest
# has no record of it (a copy made by hand, or an earlier record that was lost).
put() { # src dest mode owner [orig]
    local src="$1" dest="$2" mode="$3" owner="$4" orig="${5:-}" b=""
    mkdir_for "$dest" "$owner"
    if ! in_manifest "$dest"; then
        if [ -n "$orig" ] && [ -f "$orig" ]; then
            mkdir -p "$BACKUP$(dirname "$dest")"
            b="$BACKUP$dest"
            cp -a -- "$orig" "$b"
            printf '%s\t1\t%s\n' "$dest" "$b" >>"$MANIFEST"
            ok "kept $orig as the original of $dest"
        elif [ -f "$dest" ] && [ ! -L "$dest" ] && grep -q "$MARK" "$dest"; then
            printf '%s\t0\t-\n' "$dest" >>"$MANIFEST"
            printf '   note: %s is already ours and no original is recorded; undo will remove it\n' "$dest"
        elif [ -e "$dest" ] || [ -L "$dest" ]; then
            mkdir -p "$BACKUP$(dirname "$dest")"
            b="$BACKUP$dest"
            cp -a -- "$dest" "$b"
            printf '%s\t1\t%s\n' "$dest" "$b" >>"$MANIFEST"
            ok "backed up $dest"
        else
            printf '%s\t0\t-\n' "$dest" >>"$MANIFEST"
        fi
    fi
    install -m "$mode" -o "${owner%:*}" -g "${owner#*:}" -- "$src" "$dest.gmka-new"
    mv -f -- "$dest.gmka-new" "$dest"
    ok "installed $dest"
}

step "2/6 Program files"
put "$SRC/lib/launcher" "$LIB/launcher" 755 root:root
tpl="$(mktemp)"
render "$SRC/lib/root-hook" >"$tpl"
put "$tpl" "$LIB/root-hook" 755 root:root
put "$SRC/lib/freezer" "$LIB/freezer" 755 root:root
put "$SRC/lib/steam-guard" "$LIB/steam-guard" 755 root:root
put "$SRC/lib/bin/steamos-session-select" "$LIB/bin/steamos-session-select" 755 root:root
# What the launcher's environment was copied from: the package version and the
# hash of its session script, for check.sh to compare (a CachyOS update that
# changes the session needs the launcher's environment re-checked). Kept in
# $LIB, not $VAR: $VAR is root-only (700) and check.sh runs without sudo. Put
# through put(), so undo removes it with everything else.
facts="$(mktemp)"
{
    printf 'package=%s\n' "$(pacman -Q gamescope-session-cachyos)"
    printf 'session_sha256=%s\n' "$(sha256sum <"$GS_SESSION" | cut -d' ' -f1)"
} >"$facts"
put "$facts" "$LIB/gamescope-session.facts" 644 root:root
rm -f "$facts"

step "3/6 System unit and permission rule"
render "$SRC/game-mode-keep-apps.service" >"$tpl"
put "$tpl" "/etc/systemd/system/$UNIT" 644 root:root
render "$SRC/50-game-mode-keep-apps.rules" >"$tpl"
put "$tpl" /etc/polkit-1/rules.d/50-game-mode-keep-apps.rules 644 root:root
# The rule's folder is root-only, so check.sh --files-only cannot read the rule
# itself. Its hash goes next to the other files, readable by anyone: that is what
# lets an unprivileged check still tell "installed rule is current" from "not known".
rulesum="$(mktemp)"
sha256sum <"$tpl" | cut -d' ' -f1 >"$rulesum"
put "$rulesum" "$LIB/polkit-rule.sha256" 644 root:root
rm -f "$tpl" "$rulesum"
systemctl daemon-reload
ok "systemd reloaded (the unit is NOT started or enabled; the Game Mode button starts it)"

step "4/6 Game Mode button script (old one kept as the automatic fallback)"
BIN=$HOME_DIR/.local/bin
CUR=$BIN/switch-to-gamescope
OLD=$BIN/switch-to-gamescope.logout
# The original logout script: the current file if it is not ours yet, else the
# backup taken at the first install. If our script is in place but the manifest
# has no record of it, the kept .logout (unless it is ours too) is the original.
orig="" kept=""
# Root copies these files: a planted symlink would make it read (and back up) its target.
for f in "$CUR" "$OLD"; do [ ! -L "$f" ] || die "$f is a symlink; remove it and run install.sh again"; done
if [ -f "$CUR" ] && ! grep -q "$MARK" "$CUR"; then
    orig="$CUR"
else
    orig="$(awk -F'\t' -v p="$CUR" '$1==p && $2==1 {print $3}' "$MANIFEST" | head -1)"
    if [ -z "$orig" ] && [ -f "$CUR" ] && ! in_manifest "$CUR" && [ -f "$OLD" ] && ! grep -q "$MARK" "$OLD"; then
        orig="$OLD" kept="$OLD"
    fi
fi
if [ -n "$orig" ] && [ -f "$orig" ]; then
    if [ -f "$OLD" ] && cmp -s "$orig" "$OLD"; then
        ok "$OLD already in place"
        # Kept as the original: the copy made by put() below is what undo restores
        # to $CUR, so undo removes .logout again, as after a normal first install.
        [ -z "$kept" ] || in_manifest "$OLD" || printf '%s\t0\t-\n' "$OLD" >>"$MANIFEST"
    else
        tmp="$(mktemp)"
        cp -- "$orig" "$tmp"
        put "$tmp" "$OLD" 755 "$USER_NAME:$USER_NAME"
        rm -f "$tmp"
    fi
else
    printf '   note: no original %s found; there is no logout fallback\n' "$CUR"
fi
put "$SRC/switch-to-gamescope" "$CUR" 755 "$USER_NAME:$USER_NAME" "$kept"
# The "Game mode sound" window (the two sound choices; see the script) and its
# app-grid entry, pointed at this user's bin. User-owned: it writes the user's
# own setting file, never needs sudo.
put "$SRC/game-mode-sound" "$BIN/game-mode-sound" 755 "$USER_NAME:$USER_NAME"
desk="$(mktemp)"
sed "s#@BIN@#$(sed_val "$BIN")#" "$SRC/game-mode-sound.desktop" >"$desk"
put "$desk" "$HOME_DIR/.local/share/applications/game-mode-sound.desktop" 644 "$USER_NAME:$USER_NAME"
rm -f "$desk"

step "5/6 Disk swapfile ($SWAPSIZE, own btrfs subvolume, not in fstab, only on in game mode)"
if [ "$(stat -f -c %T /)" != btrfs ]; then
    printf '   skipped: / is not btrfs. Game mode works; apps stay in RAM.\n'
elif [ -e "$SWAPDIR" ] && [ "$(stat -c %i "$SWAPDIR")" != 256 ]; then
    printf '   skipped: %s exists and is not a btrfs subvolume. Not touching it.\n' "$SWAPDIR"
else
    if [ ! -e "$SWAPDIR" ]; then
        # Nested subvolume inside @: snapper snapshots of @ do not include it.
        btrfs subvolume create "$SWAPDIR" >/dev/null
        touch "$VAR/created-swap-subvolume"
        ok "created subvolume $SWAPDIR"
    fi
    if [ -f "$SWAPFILE" ]; then
        ok "$SWAPFILE already exists"
    else
        avail_g=$(( $(df --output=avail -B1G "$SWAPDIR" | tail -1) ))
        if [ "$avail_g" -lt 64 ]; then
            printf '   skipped: only %s GB free; want 64+ for a %s swapfile.\n' "$avail_g" "$SWAPSIZE"
        else
            btrfs filesystem mkswapfile --size "$SWAPSIZE" "$SWAPFILE" >/dev/null
            chmod 600 "$SWAPFILE"
            touch "$VAR/created-swapfile"
            ok "created $SWAPFILE (off until game mode starts)"
        fi
    fi
fi

step "6/6 Check"
for f in "$LIB/launcher" "$LIB/root-hook" "$LIB/freezer" "$LIB/steam-guard" "$LIB/bin/steamos-session-select" "$CUR" "$BIN/game-mode-sound"; do
    bash -n "$f" || die "syntax error in $f"
done
[ "$(systemctl show -p LoadState --value "$UNIT")" = loaded ] || die "$UNIT did not load"
ok "all files in place"
# Not part of gate(): the add-on itself works without it, so a machine without it
# still gets the add-on. Only the controller combo (combo.py, copied for the user by
# Aura Glass) needs python-evdev. Asked as the desktop user with -I, the way the
# combo unit runs it. Nothing is installed here: this script never installs packages.
if ! runuser -u "$USER_NAME" -- python3 -I -c 'import evdev' >/dev/null 2>&1; then
    printf '   note: python-evdev is not installed: the controller combo (View + Menu) will not run until you install it (sudo pacman -S python-evdev) and log in again\n'
fi

cat <<EOF

Done. Nothing is running yet.
Test it (save your work first):  read $HERE/README.md, section "First test".
Check it any time (no sudo):     bash $HERE/check.sh
Undo everything:                 sudo bash $HERE/undo.sh
EOF
