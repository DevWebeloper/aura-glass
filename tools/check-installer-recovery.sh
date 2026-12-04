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

[ "$fail" = 0 ] && echo "installer recovery checks passed"
exit "$fail"
