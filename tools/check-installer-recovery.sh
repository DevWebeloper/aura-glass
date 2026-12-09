#!/usr/bin/env bash
# Assert the installer steps recover from an interrupted earlier run.
#
# Wiggly is moved aside while it is fetched again, and a run killed in that
# window left only the aside copy and never restored it. And the cursor
# settings.ini edit dropped its key when the file had no [Settings] header,
# and turned a symlinked file into a regular one. Run in a throwaway HOME.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$HOME"
fail=0
check() { if ! "$@"; then echo "FAIL: $*"; fail=1; fi; }

# shellcheck source=/dev/null
. "$repo/lib/common.sh"
# shellcheck source=/dev/null
. "$repo/lib/steps-dconf.sh"
# shellcheck source=/dev/null
. "$repo/lib/steps-extensions.sh"

# Wiggly: only the aside copy exists, so it is put back.
EXT_DIR="$tmp/ext"; REPO_ROOT="$repo"; DRY_RUN=1
mkdir -p "$EXT_DIR/wiggly@mojarch.aura-glass-old"
echo marker > "$EXT_DIR/wiggly@mojarch.aura-glass-old/extension.js"
patch_wiggly_extension >/dev/null 2>&1 || true
check test -f "$EXT_DIR/wiggly@mojarch/extension.js"
check test ! -e "$EXT_DIR/wiggly@mojarch.aura-glass-old"

BMS_UUID="${BMS_UUID:-blur-my-shell@aunetx}"
# Blur My Shell: a run cut off mid-install left only the aside copy, so the
# next run puts it back before anything else (the EGO path is stubbed out).
mkdir -p "$EXT_DIR/.$BMS_UUID.aura-glass-old"
echo marker > "$EXT_DIR/.$BMS_UUID.aura-glass-old/extension.js"
(
    DRY_RUN=0 WANT_BMS_GIT=0 CONF_DIR="$tmp/conf"
    install_ext_ego() { :; }
    install_bms >/dev/null 2>&1 || true
)
check test -f "$EXT_DIR/$BMS_UUID/extension.js"
check test ! -e "$EXT_DIR/.$BMS_UUID.aura-glass-old"

# A header added to a file whose last line has no newline goes on its own line.
printf '# comment' > "$tmp/nonl.ini"
set_gtk_ini_key "$tmp/nonl.ini" gtk-cursor-theme-name Adwaita
check grep -qx '\[Settings\]' "$tmp/nonl.ini"
check grep -qx 'gtk-cursor-theme-name=Adwaita' "$tmp/nonl.ini"

# settings.ini with no [Settings] header gets one, and keeps the key.
ini="$tmp/a.ini"
printf '# comment\n' > "$ini"
set_gtk_ini_key "$ini" gtk-cursor-theme-name Adwaita
check grep -qx 'gtk-cursor-theme-name=Adwaita' "$ini"
check grep -qx '\[Settings\]' "$ini"
set_gtk_ini_key "$ini" gtk-cursor-theme-name Other
check test "$(grep -c '^gtk-cursor-theme-name=' "$ini")" = 1
check grep -qx 'gtk-cursor-theme-name=Other' "$ini"

# A symlinked settings.ini stays a symlink and the target is edited.
printf '[Settings]\ngtk-cursor-theme-size=24\n' > "$tmp/real.ini"
ln -s "$tmp/real.ini" "$tmp/link.ini"
set_gtk_ini_key "$tmp/link.ini" gtk-cursor-theme-size 32
check test -L "$tmp/link.ini"
check grep -qx 'gtk-cursor-theme-size=32' "$tmp/real.ini"

# --load-look and --undo-look replace the look memos before anything else runs.
# A run cut short after that (a write that fails, a SIGTERM) puts every memo back,
# the drawers under modes/ too, and leaves backups/last-look as it was. The real
# installer on a fixture install; the first dconf or gsettings write is where it
# is cut short, and that stub notes the accent memo it saw, to show the memos
# had already moved by then.
lh="$tmp/look"; lc="$lh/home/.config/aura-glass"
mkdir -p "$lh/stubs"
cat > "$lh/stubs/stub" <<'STUB'
#!/bin/sh
case "$(basename "$0") ${1:-}" in
    "gnome-shell "*) echo "GNOME Shell 50.0"; exit 0 ;;
    "pgrep "*) exit 1 ;;
    "gsettings set"|"dconf write")
        [ -n "${AG_CUT:-}" ] || exit 0
        cp "$HOME/.config/aura-glass/accent" "$AG_CUT.seen" 2>/dev/null || true
        if [ "${AG_CUT_KIND:-}" = term ]; then
            while [ ! -s "$AG_CUT.pid" ]; do sleep 0.05; done
            kill -TERM "$(cat "$AG_CUT.pid")"
            exit 0
        fi
        exit 1 ;;
esac
exit 0
STUB
chmod +x "$lh/stubs/stub"
for name in dconf gsettings gnome-shell gnome-extensions systemctl gdbus busctl fc-match \
            fc-cache flatpak notify-send sudo gtk-update-icon-cache update-desktop-database \
            pgrep pkill setsid; do
    ln -s stub "$lh/stubs/$name"
done
for sheet in .themes/Aura-Glass/gnome-shell/gnome-shell.css .themes/Aura-Glass/gtk-4.0/gtk.css \
             .themes/Aura-Glass/gtk-3.0/gtk.css .config/gtk-4.0/gtk.css \
             .config/gtk-4.0/gtk-dark.css .config/gtk-3.0/gtk.css; do
    mkdir -p "$lh/home/$(dirname "$sheet")"
    printf '/* base */\n' > "$lh/home/$sheet"
done
printf '# aura-glass-look 1\naccent=teal\nglass-mode=frosted\nblur-strength=140\nglass-style=liquid\nmodes.frosted.blur-strength=140\n' > "$lh/loaded.look"

# An install with a look of its own: memos the loaded look sets, memos it leaves
# out (liquid-windows, a retired one, the performance drawer), and one it adds.
look_seed() {   # look_seed: LAST-LOOK-ACCENT
    rm -rf "$lc"
    mkdir -p "$lc/modes/frosted" "$lc/modes/performance" "$lc/backups"
    printf 'frosted\n' > "$lc/glass-mode"
    printf 'blue\n'    > "$lc/accent"
    printf '100\n'     > "$lc/blur-strength"
    printf '1\n'       > "$lc/liquid-windows"
    printf '70\n'      > "$lc/window-brightness"
    printf '90\n'      > "$lc/modes/frosted/blur-strength"
    printf '50\n'      > "$lc/modes/performance/blur-strength"
    printf '# aura-glass-look 1\naccent=%s\nglass-mode=frosted\n' "$1" > "$lc/backups/last-look"
}
look_memos() {   # every memo a look can replace, and what it holds now
    local name file
    for name in glass-mode accent blur-strength liquid-windows glass-style window-brightness; do
        printf '%s=%s\n' "$name" "$(cat "$lc/$name" 2>/dev/null || echo absent)"
    done
    for file in $(cd "$lc" && find modes -type f | LC_ALL=C sort); do
        printf '%s=%s\n' "$file" "$(cat "$lc/$file")"
    done
}
look_cut() {   # look_cut fail|term FLAG...: sets cut_rc
    local kind="$1" pid
    shift
    rm -f "$lh/cut.seen" "$lh/cut.pid"
    (
        export HOME="$lh/home" PATH="$lh/stubs:$PATH" AG_CUT="$lh/cut" AG_CUT_KIND="$kind" \
               XDG_CURRENT_DESKTOP=GNOME XDG_RUNTIME_DIR="$lh/home" DBUS_SESSION_BUS_ADDRESS=disabled:
        exec "$repo/install.sh" "$@" </dev/null >"$lh/out.log" 2>&1
    ) &
    pid=$!
    printf '%s\n' "$pid" > "$lh/cut.pid"
    cut_rc=0
    wait "$pid" || cut_rc=$?
}

for how in fail term; do
    for flag in "--load-look $lh/loaded.look" --undo-look; do
        case "$flag" in --undo-look) seen=pink ;; *) seen=teal ;; esac
        look_seed pink
        look_memos > "$lh/memos.before"
        cp "$lc/backups/last-look" "$lh/last-look.before"
        # shellcheck disable=SC2086 # FLAG is one flag and its file name
        look_cut "$how" $flag
        label="${flag%% *} cut short ($how)"
        check test "$cut_rc" != 0
        check test "$(cat "$lh/cut.seen" 2>/dev/null)" = "$seen"
        look_memos > "$lh/memos.after"
        if ! diff -u "$lh/memos.before" "$lh/memos.after"; then echo "FAIL: $label left the memos changed"; fail=1; fi
        if ! cmp -s "$lh/last-look.before" "$lc/backups/last-look"; then echo "FAIL: $label changed backups/last-look"; fail=1; fi
    done
done

# The game mode add-on's deferred code. A refusal (game mode running, root
# declined) returns 2 and the update part is not stamped, so the next update
# tries again; a success stamps. Turning the add-on off while game mode runs
# refuses and never reaches undo, and a changed combo.py restarts a running
# controller unit. Functions stand in for sudo and systemctl; nothing real runs.
(
    export HOME="$tmp/gm/home"; mkdir -p "$HOME"
    CONF_DIR="$tmp/gm/conf"; REPO_ROOT="$tmp/gm/repo"; DRY_RUN=0
    GAME_MODE_ADDON_LAUNCHER="$tmp/gm/launcher"; GAME_MODE_USER_DIR="$HOME/.local/share/game-mode-keep-apps"
    mkdir -p "$CONF_DIR" "$REPO_ROOT/gamemode"
    # shellcheck source=/dev/null
    . "$repo/lib/steps-gamemode.sh"
    # shellcheck source=/dev/null
    . "$repo/lib/steps-apply-plan.sh"
    calls="$tmp/gm/calls"; : > "$calls"
    warn() { :; }; info() { :; }; ok() { :; }; skip() { :; }; step() { :; }
    systemctl() { printf 'systemctl %s\n' "$*" >> "$calls"; if [ "${1:-}" = is-active ]; then echo "${GM_RUNNING:-inactive}"; fi; return 0; }
    game_mode_run_root() { printf 'root %s\n' "$1" >> "$calls"; return "${ROOT_RC:-0}"; }
    update_stamp() { printf 'stamp %s\n' "$1" >> "$calls"; }
    game_mode_keep_apps_root_due() { return 1; }
    game_mode_tree_hash() { echo hash; }
    apply_game_mode_sound() { :; }

    # The part is not stamped on a 2, is not a failure, and is stamped on a 0.
    rc=0; ( apply_game_mode_keep_apps() { return 2; }; run_update_part gamemode ) || rc=$?
    check test "$rc" = 0
    check test "$(grep -c '^stamp' "$calls")" = 0
    ( apply_game_mode_keep_apps() { return 0; }; run_update_part gamemode )
    check grep -qx 'stamp gamemode' "$calls"

    # Install: a machine that cannot take it defers; one that can installs the
    # files, and a changed combo.py restarts a running controller (try-restart)
    # while an unchanged one does not.
    printf 'combo v1\n' > "$REPO_ROOT/gamemode/combo.py"
    printf '[Service]\n' > "$REPO_ROOT/gamemode/game-mode-combo.service"
    : > "$REPO_ROOT/gamemode/install.sh"
    game_mode_check_only() { echo "game mode is running"; return 3; }
    rc=0; install_game_mode_keep_apps || rc=$?
    check test "$rc" = 2
    game_mode_check_only() { echo ok; }
    : > "$calls"; rc=0; install_game_mode_keep_apps || rc=$?
    check test "$rc" = 0
    check test -f "$GAME_MODE_USER_DIR/combo.py"
    check grep -q 'try-restart game-mode-combo.service' "$calls"
    : > "$calls"; install_game_mode_keep_apps
    check test "$(grep -c 'try-restart' "$calls")" = 0
    printf 'combo v2\n' > "$REPO_ROOT/gamemode/combo.py"
    : > "$calls"; install_game_mode_keep_apps
    check grep -q 'try-restart game-mode-combo.service' "$calls"
    # Root declined: deferred, and no unit is started.
    rm -rf "$GAME_MODE_USER_DIR"; game_mode_keep_apps_root_due() { return 0; }
    : > "$calls"; ROOT_RC=1; rc=0; install_game_mode_keep_apps || rc=$?
    check test "$rc" = 2
    check test "$(grep -c 'enable --now' "$calls")" = 0
    # That run already copied the new combo.py; the run that finishes still restarts.
    : > "$calls"; ROOT_RC=0; install_game_mode_keep_apps
    check grep -q 'try-restart game-mode-combo.service' "$calls"
    check test ! -e "$HOME/.local/state/game-mode-keep-apps/combo-restart-owed"

    # Remove while game mode runs: refused with 2, undo never reached.
    : > "$GAME_MODE_ADDON_LAUNCHER"; mkdir -p "$HOME/.config/game-mode-keep-apps" "$HOME/.local/state/game-mode-keep-apps"
    : > "$calls"; GM_RUNNING=active; rc=0; remove_game_mode_keep_apps || rc=$?
    check test "$rc" = 2
    check test "$(grep -c '^root' "$calls")" = 0
    check test -d "$HOME/.config/game-mode-keep-apps"
    # Undo declined: deferred. Undo done: 0, the add-on's own folders are gone.
    GM_RUNNING=inactive; ROOT_RC=1; rc=0; remove_game_mode_keep_apps || rc=$?
    check test "$rc" = 2
    check test -d "$HOME/.local/state/game-mode-keep-apps"
    check test -e "$HOME/.local/state/game-mode-keep-apps/undo-owed"
    # Undo failed after taking the launcher out (swapfile still on): the next run
    # still runs undo and keeps the user copy that holds it.
    rm -f "$GAME_MODE_ADDON_LAUNCHER"; : > "$calls"; rc=0; remove_game_mode_keep_apps || rc=$?
    check test "$rc" = 2
    check test "$(grep -c '^root' "$calls")" = 1
    check test -d "$GAME_MODE_USER_DIR"
    : > "$calls"; ROOT_RC=0; rc=0; remove_game_mode_keep_apps || rc=$?
    check test "$rc" = 0
    check test "$(grep -c '^root' "$calls")" = 1
    check test -d "$HOME/.config/game-mode-keep-apps"   # the sound choice stays (CONFIG-REFERENCE §5)
    check test ! -e "$HOME/.local/state/game-mode-keep-apps"
    exit "$fail"
) || fail=1

[ "$fail" = 0 ] && echo "installer recovery checks passed"
exit "$fail"
