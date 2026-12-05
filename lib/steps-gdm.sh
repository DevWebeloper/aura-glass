# shellcheck shell=bash
# aura-glass — GDM login screen theme installation, wallpaper sync, and restoration.
#
# Unlike user themes which live under $HOME, GDM runs as a separate system user
# and loads its theme from /usr/share/gnome-shell/gnome-shell-theme.gresource.
# Modifying it requires root/sudo privileges.
#
# Sourced by install.sh and uninstall.sh.

WHITESUR_REPO="https://github.com/vinceliuice/WhiteSur-gtk-theme.git"
WHITESUR_REF="1912dee2e48d"

# The files tweaks.sh -g may compile the login theme into, in WhiteSur's own
# order (install_only_gdm_theme in libs/lib-install.sh at WHITESUR_REF): it takes
# the first one the distribution ships. All of them belong to a distribution
# package, so a gnome-shell (or Yaru/Pop/Zorin theme) update puts the stock file
# back and the login screen silently loses the theme and its wallpaper.
GDM_GRESOURCE_CANDIDATES=(
    /usr/share/gnome-shell/theme/Pop/gnome-shell-theme.gresource
    /usr/share/gnome-shell/theme/Yaru/gnome-shell-theme.gresource
    /usr/share/gnome-shell/theme/ZorinBlue-Dark/gnome-shell-theme.gresource
    /usr/share/gnome-shell/theme/ZorinBlue-Light/gnome-shell-theme.gresource
    /usr/share/gnome-shell/gnome-shell-theme.gresource
)

# Where the login screen's cursor and icons live. GDM runs as its own user and
# can't read a home directory, and its theme keys come from its own dconf profile.
GDM_ICON_ROOT="/usr/share/icons"
GDM_DCONF_DIR="/etc/dconf"
GDM_DCONF_DEFAULT_PROFILE="/usr/share/dconf/profile/gdm"
# In each copy, so only what this project put in the shared directory is replaced
# or removed: a pack from a distribution package has the same shape and no marker.
GDM_THEME_MARKER=".aura-glass-gdm"
# The interface font, when it is one this project installed under $FONT_DIR: that
# is a home directory too, so the login screen gets its own marked copy.
GDM_FONT_ROOT="/usr/share/fonts/aura-glass"

# A 16x9 PNG in the #222226 the wallpaper layout paints between monitors.
GDM_PLAIN_PNG="iVBORw0KGgoAAAANSUhEUgAAABAAAAAJCAIAAAC0SDtlAAAAF0lEQVR42mNUUlJjIAUwMZAIRjXQRAMAxvwAfIOrJdMAAAAASUVORK5CYII="

get_desktop_wallpaper() {
    local uri
    uri="$(gsettings get org.gnome.desktop.background picture-uri-dark 2>/dev/null || true)"
    uri="${uri//\'/}"
    if [ -z "$uri" ] || [ "$uri" = "nothing" ] || [ "$uri" = "''" ]; then
        uri="$(gsettings get org.gnome.desktop.background picture-uri 2>/dev/null || true)"
        uri="${uri//\'/}"
    fi
    if [[ "$uri" =~ ^file://(.*) ]]; then
        python3 -c "import urllib.parse, sys; print(urllib.parse.unquote(sys.argv[1][7:]))" "$uri" 2>/dev/null || echo "${uri#file://}"
    else
        echo "$uri"
    fi
}

generate_gdm_wallpaper() {
    local src="$1" dst="$2"
    [ -f "$src" ] || return 1

    python3 - "$src" "$dst" <<'PY' || return 1
import os, sys, urllib.parse, subprocess
# Without Pillow render() still has ImageMagick to fall back on.
try:
    from PIL import Image, ImageFilter, ImageEnhance, ImageOps
except ImportError:
    Image = None

src = sys.argv[1]
dst = sys.argv[2]

if not os.path.exists(src):
    sys.exit(1)


def render():
    if src.lower().endswith(('.svg', '.svgz')):
        try:
            subprocess.run([
                "magick", "-density", "150", src,
                "-resize", "2560x1440^", "-gravity", "center", "-extent", "2560x1440",
                "-blur", "0x30", "-fill", "black", "-colorize", "40%", dst
            ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return True
        except Exception:
            pass

    try:
        im = Image.open(src).convert('RGB')
        im.thumbnail((2560, 1440), Image.Resampling.LANCZOS)
        im = im.filter(ImageFilter.GaussianBlur(radius=30))
        enhancer = ImageEnhance.Brightness(im)
        im = enhancer.enhance(0.55)
        im.save(dst, format="PNG")
        return True
    except Exception:
        try:
            subprocess.run([
                "magick", src,
                "-resize", "2560x1440^", "-gravity", "center", "-extent", "2560x1440",
                "-blur", "0x30", "-fill", "black", "-colorize", "40%", dst
            ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return True
        except Exception:
            return False


def monitor_rects():
    """Logical rects of this session's monitors: the layout sync_monitors copies to GDM."""
    try:
        import gi
        gi.require_version('Gio', '2.0')
        from gi.repository import Gio
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        # 30 s like the sync's twin: a busy shell answered after 2 s and the
        # timeout fell back to one monitor (bin/aura-glass-gdm-sync says more).
        state = bus.call_sync(
            'org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig',
            'org.gnome.Mutter.DisplayConfig', 'GetCurrentState',
            None, None, Gio.DBusCallFlags.NONE, 30000, None).unpack()
    except Exception:
        return []
    serial, monitors, logical, props = state
    modes = {}
    for spec, mode_list, _ in monitors:
        for mode in mode_list:
            if mode[6].get('is-current'):
                modes[spec[0]] = (mode[1], mode[2])
    physical = props.get('layout-mode') == 2
    rects = []
    for x, y, scale, transform, _, specs, _ in logical:
        if not specs or specs[0][0] not in modes:
            continue
        w, h = modes[specs[0][0]]
        if transform % 2:
            w, h = h, w
        if not physical:
            w, h = round(w / scale), round(h / scale)
        rects.append((x, y, w, h))
    return rects


# The greeter has no per-monitor backgrounds (layout.js returns early from
# _updateBackgrounds when sessionMode.isGreeter), so this image is only ever
# drawn as the `#lockDialogGroup` CSS background, and that actor spans the whole
# stage. With one image, background-size: cover stretched it across every
# monitor at once. Instead lay it out like the stage: one zoomed copy per
# monitor rect, the canvas the size of the stage's bounding box, so cover maps
# it back 1:1. Gaps between unequal monitors are never on screen; they take the
# theme's #lockDialogGroup background-color.
def span_monitors():
    rects = monitor_rects()
    if len(rects) < 2:
        return
    x0 = min(r[0] for r in rects)
    y0 = min(r[1] for r in rects)
    width = max(r[0] + r[2] for r in rects) - x0
    height = max(r[1] + r[3] for r in rects) - y0
    # The image is blurred, so 3840 px across keeps the file small with no
    # visible loss on a wide two-monitor stage.
    k = min(1.0, 3840 / width)
    im = Image.open(dst).convert('RGB')
    canvas = Image.new('RGB', (max(1, round(width * k)), max(1, round(height * k))), (0x22, 0x22, 0x26))
    for x, y, w, h in rects:
        tile = ImageOps.fit(im, (max(1, round(w * k)), max(1, round(h * k))), Image.Resampling.LANCZOS)
        canvas.paste(tile, (round((x - x0) * k), round((y - y0) * k)))
    canvas.save(dst, format="PNG")


if not render():
    sys.exit(1)
try:
    span_monitors()
except Exception:
    pass
sys.exit(0)
PY
}

sync_gdm_monitors() {
    step "Syncing primary monitor to GDM login screen (requires sudo)"

    local user_monitors="$HOME/.config/monitors.xml"
    if [ ! -f "$user_monitors" ]; then
        warn "no ~/.config/monitors.xml found — monitor layout not configured in GNOME Settings"
        return 0
    fi

    local synced=0

    # 1. Global XDG config directory — standard for Mutter / GDM 40-50+ with systemd dynamic users
    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: sudo mkdir -p /etc/xdg && sudo cp -f $user_monitors /etc/xdg/monitors.xml"
        synced=1
    else
        sudo mkdir -p /etc/xdg
        sudo cp -f "$user_monitors" /etc/xdg/monitors.xml
        sudo chown "$(id -un):$(id -gn)" /etc/xdg/monitors.xml && sudo chmod 644 /etc/xdg/monitors.xml
        synced=1
    fi

    # 2. GDM user home & seat0 directories for legacy/standard setups across distributions
    for gdm_dir in /var/lib/gdm /var/lib/gdm3; do
        if [ -d "$gdm_dir" ] || [ "$gdm_dir" = "/var/lib/gdm" ]; then
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: sudo mkdir -p $gdm_dir/.config && sudo cp -f $user_monitors $gdm_dir/.config/monitors.xml"
                synced=1
            else
                sudo mkdir -p "$gdm_dir/.config"
                sudo cp -f "$user_monitors" "$gdm_dir/.config/monitors.xml"
                sudo chmod 755 "$gdm_dir/.config"
                sudo chown "$(id -un):$(id -gn)" "$gdm_dir/.config/monitors.xml" && sudo chmod 644 "$gdm_dir/.config/monitors.xml"
                synced=1
            fi
        fi
    done

    drop_gdm_seat_monitors

    if [ "$synced" = 1 ]; then
        if [ "${DRY_RUN:-0}" != 1 ]; then
            mkdir -p "$CONF_DIR"
            touch "$CONF_DIR/gdm-monitors-synced"
        fi
        ok "primary monitor synced to GDM login screen (good for multi-monitor setups)"
    fi
}

# GDM with dynamic greeter users (the .migrated-dyn-users marker in
# /var/lib/gdm; GDM 51.1 on the dev machine) runs the login screen with its
# config home in $gdm_dir/seat0/config, a 0700 directory owned by that user. Earlier installs
# copied monitors.xml in there (and into seat0/.config). Mutter reads
# /etc/xdg/monitors.xml first and the config home's file over it, key by key, so
# that copy pinned the login screen to the layout and scale of install day:
# aura-glass-gdm-sync runs as the desktop user and cannot reach it, only
# /etc/xdg. After a scale change the greeter kept the old scale under a
# wallpaper laid out for the new one. With the copies gone, the greeter falls
# back to /etc/xdg/monitors.xml, which the sync service keeps current.
drop_gdm_seat_monitors() {
    local gdm_dir target
    for gdm_dir in /var/lib/gdm /var/lib/gdm3; do
        [ -d "$gdm_dir/seat0" ] || continue
        for target in "$gdm_dir/seat0/config/monitors.xml" "$gdm_dir/seat0/.config/monitors.xml"; do
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: sudo rm -f $target"
            else
                sudo rm -f "$target" 2>/dev/null || true
            fi
        done
    done
}

unsync_gdm_monitors() {
    step "Removing synced GDM monitor configuration (requires sudo)"

    local targets=(
        "/etc/xdg/monitors.xml"
        "/var/lib/gdm/.config/monitors.xml"
        "/var/lib/gdm3/.config/monitors.xml"
        "/var/lib/gdm/seat0/config/monitors.xml"
        "/var/lib/gdm/seat0/.config/monitors.xml"
        "/var/lib/gdm3/seat0/config/monitors.xml"
        "/var/lib/gdm3/seat0/.config/monitors.xml"
    )
    for target in "${targets[@]}"; do
        if [ -f "$target" ]; then
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: sudo rm -f $target"
            else
                sudo rm -f "$target" 2>/dev/null || true
            fi
        fi
    done
    rm -f "$CONF_DIR/gdm-monitors-synced"
    ok "GDM monitor layout reverted to system default"
}

# One login wallpaper per saved monitor layout, chosen at boot for the outputs
# plugged in (bin/aura-glass-gdm-layout says why). The directory belongs to the
# desktop user so aura-glass-gdm-sync fills it without root; the picker runs as
# that same user before the display manager. The files it and the sync service
# write are owned by the desktop user and mode 644, never world-writable, so
# no other local account can swap the login wallpaper or GDM's monitor layout.
GDM_LAYOUT_DIR="/usr/share/backgrounds/aura-gdm.d"
GDM_LAYOUT_BIN="/usr/local/libexec/aura-glass-gdm-layout"
GDM_LAYOUT_UNIT="/etc/systemd/system/aura-glass-gdm-layout.service"

install_gdm_layout_unit() {
    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: sudo install $GDM_LAYOUT_DIR (owned by $(id -un)), $GDM_LAYOUT_BIN and $GDM_LAYOUT_UNIT, enable it"
        return 0
    fi
    sudo install -d -o "$(id -un)" -g "$(id -gn)" -m 755 "$GDM_LAYOUT_DIR" || return 0
    sudo install -Dm755 "$REPO_ROOT/bin/aura-glass-gdm-layout" "$GDM_LAYOUT_BIN" || return 0
    # The shipped unit names a placeholder user; the desktop user owns the files
    # the picker writes, so that is who it runs as. Rendered into a temp file so
    # a re-run installs identical bytes and replaces an old User=nobody unit.
    local unit_tmp; unit_tmp="$(mktemp)" || return 0
    sed "s|@AURA_USER@|$(id -un)|" "$REPO_ROOT/systemd/aura-glass-gdm-layout.service" > "$unit_tmp"
    sudo install -Dm644 "$unit_tmp" "$GDM_LAYOUT_UNIT" || { rm -f "$unit_tmp"; return 0; }
    rm -f "$unit_tmp"
    sudo systemctl daemon-reload 2>/dev/null || true
    sudo systemctl enable aura-glass-gdm-layout.service >/dev/null 2>&1 || true
    ok "login wallpaper follows the monitors connected at boot"
}

uninstall_gdm_layout_unit() {
    [ -e "$GDM_LAYOUT_UNIT" ] || [ -e "$GDM_LAYOUT_BIN" ] || [ -e "$GDM_LAYOUT_DIR" ] || return 0
    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: sudo remove $GDM_LAYOUT_UNIT, $GDM_LAYOUT_BIN and $GDM_LAYOUT_DIR"
        return 0
    fi
    sudo systemctl disable aura-glass-gdm-layout.service >/dev/null 2>&1 || true
    sudo rm -f "$GDM_LAYOUT_UNIT" "$GDM_LAYOUT_BIN" 2>/dev/null || true
    sudo rm -rf "$GDM_LAYOUT_DIR" 2>/dev/null || true
    sudo systemctl daemon-reload 2>/dev/null || true
}

install_gdm_sync_unit() {
    if [ -f "$HOME/.config/systemd/user/tahoe-glass-gdm-sync.service" ]; then
        run systemctl --user disable --now tahoe-glass-gdm-sync.service >/dev/null 2>&1 || true
        run rm -f "$HOME/.config/systemd/user/tahoe-glass-gdm-sync.service"
    fi

    run install -Dm755 "$REPO_ROOT/bin/aura-glass-gdm-sync" \
        "$HOME/.local/bin/aura-glass-gdm-sync"
    run ln -sf "$HOME/.local/bin/aura-glass-gdm-sync" "$HOME/.local/bin/tahoe-glass-gdm-sync" 2>/dev/null || true
    run install -Dm644 "$REPO_ROOT/systemd/aura-glass-gdm-sync.service" \
        "$HOME/.config/systemd/user/aura-glass-gdm-sync.service"
    # The login screen's picture carried into the desktop; the script says why.
    # Clearing pending re-arms it after a login where it stood down.
    run install -Dm755 "$REPO_ROOT/bin/aura-glass-login-veil" \
        "$HOME/.local/bin/aura-glass-login-veil"
    run install -Dm644 "$REPO_ROOT/systemd/aura-glass-login-veil.conf" \
        "$HOME/.config/systemd/user/org.gnome.Shell@.service.d/aura-glass-login-veil.conf"
    run rm -f "$HOME/.cache/aura-glass/login-veil/pending"
    run systemctl --user daemon-reload || true
    run systemctl --user enable aura-glass-gdm-sync.service >/dev/null 2>&1 || true

    if systemctl --user is-active --quiet graphical-session.target 2>/dev/null; then
        run systemctl --user restart aura-glass-gdm-sync.service 2>/dev/null || true
    fi
    ok "GDM dynamic wallpaper sync daemon enabled"
}

# Remember which gresource tweaks.sh wrote and its checksum, in sha256sum's own
# format, so bin/aura-glass-gdm-sync can tell at login that a package update
# replaced it (sha256sum -c) and ask for ./install.sh --gdm. The file is found by
# the wallpaper URL patched into its CSS above rather than by redoing WhiteSur's
# choice: the gresource xml compresses nothing, so the CSS sits in it as text.
record_gdm_gresource() {
    remembering || return 0
    local f
    for f in "${GDM_GRESOURCE_CANDIDATES[@]}"; do
        if [ -r "$f" ] && grep -qaF "file:///usr/share/backgrounds/aura-gdm.png" "$f"; then
            mkdir -p "$CONF_DIR"
            sha256sum "$f" > "$CONF_DIR/gdm-gresource"
            return 0
        fi
    done
    rm -f "$CONF_DIR/gdm-gresource"
    warn "could not find the installed GDM theme; a gnome-shell update that reverts it will go unnoticed"
}

# WhiteSur's GDM sources, freshly checked out by clone_pinned (which resets the
# checkout, so the appends below land once), patched for this project. Shared by
# install_gdm and rebuild_gdm_theme so both build the same login theme.
patch_gdm_theme_src() {
    local src="$1" css_file scss_file
    # Patch theme css so GDM directly loads file:///usr/share/backgrounds/aura-gdm.png
    sed -i 's|resource:///org/gnome/shell/theme/background.png|file:///usr/share/backgrounds/aura-gdm.png|g' \
        "$src"/other/gdm/theme/gnome-shell-*.css 2>/dev/null || true
    sed -i 's|assets/background.png|file:///usr/share/backgrounds/aura-gdm.png|g' \
        "$src"/src/main/gnome-shell/gnome-shell-*.css 2>/dev/null || true

    # Patch login auth prompt & dialog styles so GDM correctly aligns password entry and submit arrow
    if [ -f "$REPO_ROOT/css/shell-50-dialogs.css" ]; then
        for css_file in "$src"/other/gdm/theme/gnome-shell-*.css; do
            if [ -f "$css_file" ] && ! grep -q "login-dialog-button.next-button" "$css_file"; then
                cat "$REPO_ROOT/css/shell-50-dialogs.css" >> "$css_file"
            fi
        done
        for scss_file in "$src"/src/main/gnome-shell/_shell-base.scss; do
            if [ -f "$scss_file" ] && ! grep -q "login-dialog-button.next-button" "$scss_file"; then
                cat "$REPO_ROOT/css/shell-50-dialogs.css" >> "$scss_file"
            fi
        done
    fi

    # Login-only rules, kept out of the desktop theme (css/gdm-auth-menu.css says why)
    for css_file in "$src"/other/gdm/theme/gnome-shell-*.css "$src"/src/main/gnome-shell/_shell-base.scss; do
        if [ -f "$css_file" ]; then
            cat "$REPO_ROOT/css/gdm-auth-menu.css" >> "$css_file"
        fi
    done

    # Neutralize WhiteSur internal network & system package checks that can freeze/hang
    sed -i 's/prepare_deps/true/g' "$src"/libs/*.sh 2>/dev/null || true
    sed -i 's/get_utc_epoch_time/true/g' "$src"/libs/*.sh 2>/dev/null || true
}

# The root half: WhiteSur compiles the patched sources into the distribution's
# gresource. -nb -nd: the picture is blurred and darkened already. Without both,
# WhiteSur edits it with ImageMagick and, where that is missing, installs it by
# itself, on Arch through a full -Syyu.
compile_gdm_theme_root() {
    sudo bash "$1/tweaks.sh" -g -b "$2" -nb -nd --silent-mode
}

# KI-30: a gnome-shell update puts the stock gresource back, and the login screen
# loses the theme and its wallpaper (seen again 2026-12-03, 51.1 -> 51.2).
# aura-glass-gdm-sync calls this when the gdm-gresource memo stops matching, at
# login and right after the file is replaced. It is install_gdm's own build, from
# the pinned sources against the shell installed now, never a saved copy of the
# old file: WhiteSur picks its CSS by shell version, and every GNOME from 48 up
# gets the same. Root comes the way the look sync gets it (sudo -n, else one
# polkit prompt). It stands down, and the sync service only warns, where
# install.sh --gdm would want a person: no sassc (WhiteSur would install it with a
# full system upgrade), a shell outside the tested 48-51, or no picture yet.
rebuild_gdm_theme() {
    local src="$SRC_CACHE/WhiteSur-gtk-theme" target="${AURA_GDM_TARGET:-/usr/share/backgrounds/aura-gdm.png}" major log
    # A preview (aura-glass-preview exports PREVIEW_MODE to what it runs) records
    # nothing, so a rebuild there would ask for root and repeat at the next check.
    remembering || return 1
    [ -r "$CONF_DIR/gdm-installed" ] && [ -s "$target" ] || return 1
    have sassc && have glib-compile-resources || return 1
    major="$(gnome_major)" || return 1
    [ "$major" -ge 48 ] 2>/dev/null && [ "$major" -le 51 ] || return 1

    # An install run restarts the sync service and then calls --once, so two
    # callers can arrive together; the second waits here and finds the first's
    # rebuild already recorded instead of asking for root a second time.
    local lock="${XDG_CACHE_HOME:-$HOME/.cache}/aura-glass/gdm-rebuild.lock" fd
    mkdir -p "${lock%/*}"
    exec {fd}>"$lock"
    flock "$fd"
    if [ -r "$CONF_DIR/gdm-gresource" ] && sha256sum -c --status "$CONF_DIR/gdm-gresource" 2>/dev/null; then
        return 0
    fi
    # The memo as it stands, and the file it names. A build that leaves no Aura
    # Glass theme behind gets this memo back (record_gdm_gresource deletes it, and
    # with no memo the sync would go quiet for good), and the checksum of what it
    # left goes in gdm-rebuild-tried: the build itself rewrote the file, so the
    # sync's watcher would call this again at once, and so would every login.
    # While that file is unchanged this stands down and the sync only warns.
    local prev="" gr="" tried="${lock%/*}/gdm-rebuild-tried"
    if [ -r "$CONF_DIR/gdm-gresource" ]; then
        prev="$(cat "$CONF_DIR/gdm-gresource")"
        gr="${prev%%$'\n'*}"; gr="${gr#*  }"
    fi
    if [ -n "$gr" ] && [ -r "$gr" ] && [ -r "$tried" ] && [ "$(sha256sum <"$gr")" = "$(cat "$tried")" ]; then
        return 1
    fi

    clone_pinned "$WHITESUR_REPO" "$WHITESUR_REF" "$src" || return 1
    patch_gdm_theme_src "$src"
    log="$(mktemp)"
    if ! gdm_run_privileged compile_gdm_theme_root "$src" "$target" >"$log" 2>&1; then
        warn "login screen theme rebuild failed (log: $log)"
        return 1
    fi
    rm -f "$log"
    record_gdm_gresource
    if [ -r "$CONF_DIR/gdm-gresource" ] && sha256sum -c --status "$CONF_DIR/gdm-gresource"; then
        rm -f "$tried"
        return 0
    fi
    [ -z "$prev" ] || printf '%s\n' "$prev" >"$CONF_DIR/gdm-gresource"
    [ -z "$gr" ] || [ ! -r "$gr" ] || sha256sum <"$gr" >"$tried"
    return 1
}

# The name, plus what its links and lookups reach in the same directory:
# Reversal-red-dark is mostly relative links into ../Reversal-red, and index.theme
# names the packs a lookup falls through to.
gdm_theme_closure() {
    local name="$1" base="$1" dir="$HOME/.local/share/icons" parent
    base="${base%-dark}"; base="${base%-Dark}"; base="${base%-light}"; base="${base%-Light}"
    printf '%s\n' "$name"
    [ "$base" = "$name" ] || printf '%s\n' "$base"
    sed -n 's/^Inherits=//p' "$dir/$name/index.theme" 2>/dev/null | tr -d '"' | tr ',' '\n' \
        | while read -r parent; do
            [ -n "$parent" ] || continue
            printf '%s\n' "$parent"
            # The system icon overlay holds almost nothing itself: the pack it
            # inherits has links and parents of its own to bring along.
            case "$name" in Aura-Lucide--*) gdm_theme_closure "$parent" ;; esac
        done
}

copy_gdm_theme() {
    local name="$1" root="$HOME/.local/share/icons" dest="$GDM_ICON_ROOT/$1" tmp link target
    [ -d "$root/$name" ] || return 0
    # A package's copy is what the login screen should use, and isn't ours to replace.
    if [ -d "$dest" ] && [ ! -e "$dest/$GDM_THEME_MARKER" ]; then
        return 0
    fi
    tmp="$dest.aura-glass-tmp"
    sudo rm -rf "$tmp"
    sudo cp -a "$root/$name" "$tmp"
    # Reversal has an absolute link or two into the install's own home directory.
    while IFS= read -r -d '' link; do
        target="$(sudo readlink "$link")"
        case "$target" in
            "$root"/*) sudo ln -sfn "$GDM_ICON_ROOT/${target#"$root"/}" "$link" ;;
        esac
    done < <(sudo find "$tmp" -type l -lname '/*' -print0)
    sudo chown -R root:root "$tmp"
    # go-w too: cp -a kept the pack's own modes, and Moga's cursors/ is 0777. A
    # directory any local user can write must not feed the login screen.
    sudo chmod -R a+rX,go-w "$tmp"
    sudo touch "$tmp/$GDM_THEME_MARKER"
    sudo rm -rf "$dest"
    sudo mv "$tmp" "$dest"
}

# Marked copies not in the arguments: a pack from before the cursor or accent moved,
# or all of them with no arguments.
remove_gdm_themes() {
    local dir keep name
    for dir in "$GDM_ICON_ROOT"/*/; do
        dir="${dir%/}"
        [ -e "$dir/$GDM_THEME_MARKER" ] || continue
        name="${dir##*/}"
        for keep in "$@"; do
            [ "$keep" = "$name" ] && continue 2
        done
        sudo rm -rf "$dir"
    done
}

# One font family dir as a root-owned copy the login screen can read, marked like
# the icon packs so a font a package put there is never replaced or removed.
copy_gdm_font() {
    local src="$1" tmp="$GDM_FONT_ROOT.aura-glass-tmp"
    sudo rm -rf "$tmp"
    sudo mkdir -p "$tmp"
    sudo cp -a "$src/." "$tmp/"
    sudo chown -R root:root "$tmp"
    sudo chmod -R a+rX,go-w "$tmp"
    sudo touch "$tmp/$GDM_THEME_MARKER"
    sudo rm -rf "$GDM_FONT_ROOT"
    sudo mv "$tmp" "$GDM_FONT_ROOT"
    sudo fc-cache -f "$GDM_FONT_ROOT" >/dev/null 2>&1 || true
}

remove_gdm_font() {
    [ -e "$GDM_FONT_ROOT/$GDM_THEME_MARKER" ] || return 0
    sudo rm -rf "$GDM_FONT_ROOT"
    sudo fc-cache -f >/dev/null 2>&1 || true
}

# dconf only reads /etc/dconf/db/gdm when the profile names it, and not every
# distribution's does (Arch's has no system-db line). /etc/dconf/profile outranks
# the packaged profile, so that's where the line goes. Created is remembered:
# uninstall removes only a file this project made.
ensure_gdm_dconf_profile() {
    local profile="$GDM_DCONF_DIR/profile/gdm" from
    from="$profile"
    [ -r "$from" ] || from="$GDM_DCONF_DEFAULT_PROFILE"
    if grep -qs '^system-db:gdm$' "$from"; then
        return 0
    fi
    local content
    if [ -r "$from" ]; then
        content="$(sed '/^user-db:/a system-db:gdm' "$from")"
    else
        content="$(printf 'user-db:user\nsystem-db:gdm')"
    fi
    if [ ! -e "$profile" ] && remembering; then
        mkdir -p "$CONF_DIR"
        : > "$CONF_DIR/gdm-dconf-profile"
    fi
    sudo mkdir -p "$GDM_DCONF_DIR/profile"
    printf '%s\n' "$content" | sudo tee "$profile" >/dev/null
}

# The family dir under $FONT_DIR the desktop's font came from, empty for the
# system font or one a package installed (the login screen already reaches those).
gdm_font_dir() {
    local vendor="${FONT:-}"
    [ -n "$vendor" ] || vendor="$(cat "$CONF_DIR/font" 2>/dev/null || true)"
    case "$vendor" in
        inter|misans|sf-pro) [ -d "$FONT_DIR/$vendor" ] && printf '%s\n' "$FONT_DIR/$vendor" ;;
    esac
    return 0
}

gdm_run_privileged() {
    if sudo -n true 2>/dev/null || [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif command -v pkexec >/dev/null 2>&1; then
        local repo="${REPO_ROOT:-}"
        [ -n "$repo" ] || repo="$(cat "$CONF_DIR/repo-path" 2>/dev/null || true)"
        [ -n "$repo" ] || repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
        pkexec env HOME="$HOME" CONF_DIR="$CONF_DIR" REPO_ROOT="$repo" bash -c 'sudo() { "$@"; }; set -euo pipefail; conf="${CONF_DIR:-}"; . "$REPO_ROOT/lib/common.sh"; . "$REPO_ROOT/lib/steps.sh"; . "$REPO_ROOT/lib/steps-fonts.sh"; . "$REPO_ROOT/lib/steps-gdm.sh"; [ -n "$conf" ] && CONF_DIR="$conf"; "$@"' _ "$@"
    else
        warn "no way to get root for the login screen (install pkexec or run sudo once)"
        return 1
    fi
}

# The login screen's database alone, not "dconf update". That rebuilds every
# database in /etc/dconf/db and tells each running program that all its settings
# may have changed. GNOME Shell answers by disabling and enabling every extension,
# twice, and in a test session with this project's extensions it crashed on the
# second such broadcast (KI-50). compile writes the same bytes and tells nobody:
# the only reader is the greeter, which reads the file when it starts.
compile_gdm_dconf() {
    sudo dconf compile "$GDM_DCONF_DIR/db/gdm" "$GDM_DCONF_DIR/db/gdm.d"
}

gdm_look_apply_root() {
    local icon="$1" cursor="$2" size="$3" font="$4" fontdir="$5"
    local names=() name
    while IFS= read -r name; do
        [ -n "$name" ] && names+=("$name")
    done < <({ gdm_theme_closure "$icon"; gdm_theme_closure "$cursor"; } | sort -u)
    for name in "${names[@]}"; do
        copy_gdm_theme "$name"
    done
    remove_gdm_themes "${names[@]}"
    if [ -n "$fontdir" ]; then
        copy_gdm_font "$fontdir"
    else
        remove_gdm_font
    fi

    ensure_gdm_dconf_profile
    sudo mkdir -p "$GDM_DCONF_DIR/db/gdm.d"
    {
        printf '[org/gnome/desktop/interface]\n'
        printf "icon-theme='%s'\ncursor-theme='%s'\n" "$icon" "$cursor"
        [ -n "$size" ] && printf 'cursor-size=%s\n' "$size" || true
        [ -n "$font" ] && printf "font-name='%s'\n" "$font" || true
    } | sudo tee "$GDM_DCONF_DIR/db/gdm.d/90-aura-glass" >/dev/null
    compile_gdm_dconf
}

# The login screen's cursor and icons, as the desktop has them now. The settings
# are the resolved answer to --cursors, --icons and the accent, and this runs after
# apply_gsettings. A later change needs root to get here, so the choice is left in
# the gdm-look memo for aura-glass-gdm-sync to compare at login.
sync_gdm_look() {
    local icon cursor size font fontdir
    icon="$(gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null | tr -d "'")"
    cursor="$(gsettings get org.gnome.desktop.interface cursor-theme 2>/dev/null | tr -d "'")"
    size="$(gsettings get org.gnome.desktop.interface cursor-size 2>/dev/null || true)"
    size="${size##* }"
    font=""
    fontdir="$(gdm_font_dir)"
    if [ -n "$fontdir" ]; then
        font="$(gsettings get org.gnome.desktop.interface font-name 2>/dev/null | tr -d "'")"
    fi

    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: copy $icon and $cursor to $GDM_ICON_ROOT and set them in $GDM_DCONF_DIR/db/gdm.d/90-aura-glass"
        return 0
    fi

    gdm_run_privileged gdm_look_apply_root "$icon" "$cursor" "$size" "$font" "$fontdir" || return 1

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n%s\n%s\n%s\n' "$icon" "$cursor" "$size" "$font" > "$CONF_DIR/gdm-look"
    fi
    ok "login screen uses $icon icons and the $cursor cursor${font:+ and $font}"
}

unsync_gdm_look() {
    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: remove $GDM_DCONF_DIR/db/gdm.d/90-aura-glass, the theme copies in $GDM_ICON_ROOT and $GDM_FONT_ROOT"
        return 0
    fi
    remove_gdm_themes
    remove_gdm_font
    if [ -e "$GDM_DCONF_DIR/db/gdm.d/90-aura-glass" ]; then
        sudo rm -f "$GDM_DCONF_DIR/db/gdm.d/90-aura-glass"
        compile_gdm_dconf 2>/dev/null || true
    fi
    if [ -e "$CONF_DIR/gdm-dconf-profile" ]; then
        sudo rm -f "$GDM_DCONF_DIR/profile/gdm"
    fi
    rm -f "$CONF_DIR/gdm-dconf-profile" "$CONF_DIR/gdm-look"
}

uninstall_gdm_sync_unit() {
    for u in aura-glass-gdm-sync.service tahoe-glass-gdm-sync.service; do
        if [ -f "$HOME/.config/systemd/user/$u" ]; then
            run systemctl --user disable --now "$u" >/dev/null 2>&1 || true
            run rm -f "$HOME/.config/systemd/user/$u"
        fi
    done
    run rm -f "$HOME/.config/systemd/user/org.gnome.Shell@.service.d/aura-glass-login-veil.conf"
    run rmdir "$HOME/.config/systemd/user/org.gnome.Shell@.service.d" 2>/dev/null || true
    run rm -rf "$HOME/.cache/aura-glass/login-veil"
    run systemctl --user daemon-reload || true
    run rm -f "$HOME/.local/bin/aura-glass-gdm-sync" "$HOME/.local/bin/tahoe-glass-gdm-sync" "$HOME/.local/bin/aura-glass-login-veil"
}

# Every cursor in the desktop's pack is in the login screen's copy too. The memo
# holds names only, so a copy left half-made (one from 2026-10-31 had 88 of 187
# cursors and no default arrow, the rest nested a level down) or a pack rebuilt
# under the same name kept matching while GDM drew its fallback arrow. -e follows
# links, so a dangling one counts as missing. A package's copy isn't ours to
# replace (copy_gdm_theme), so it always passes. Twin: bin/aura-glass-gdm-sync.
gdm_cursor_copy_complete() {
    local name="$1" src="$HOME/.local/share/icons/$1/cursors" dest="$GDM_ICON_ROOT/$1" f
    [ -d "$src" ] || return 0
    [ -d "$dest" ] && [ ! -e "$dest/$GDM_THEME_MARKER" ] && return 0
    for f in "$src"/*; do
        [ -e "$dest/cursors/${f##*/}" ] || return 1
    done
}

gdm_look_matches_memo() {
    local memo="$CONF_DIR/gdm-look"
    [ -r "$memo" ] || return 1
    local want_icon want_cursor want_size want_font
    {
        read -r want_icon || true
        read -r want_cursor || true
        read -r want_size || true
        read -r want_font || true
    } < "$memo"
    local icon cursor size font fontdir
    icon="$(gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null | tr -d "'")"
    cursor="$(gsettings get org.gnome.desktop.interface cursor-theme 2>/dev/null | tr -d "'")"
    size="$(gsettings get org.gnome.desktop.interface cursor-size 2>/dev/null || true)"
    size="${size##* }"
    [ -n "$icon" ] && [ -n "$cursor" ] || return 1
    icon="${icon%-dark}"; want_icon="${want_icon%-dark}"
    [ "$icon" = "$want_icon" ] || return 1
    [ "$cursor" = "$want_cursor" ] || return 1
    [ "$size" = "$want_size" ] || return 1
    gdm_cursor_copy_complete "$cursor" || return 1
    fontdir="$(gdm_font_dir)"
    if [ -n "$fontdir" ]; then
        font="$(gsettings get org.gnome.desktop.interface font-name 2>/dev/null | tr -d "'")"
        [ "$font" = "$want_font" ] || return 1
    fi
    return 0
}

# After a change the login screen mirrors: the wallpaper, primary monitor, cursor,
# icons and font. The wallpaper and monitor need no root; the look does, so it
# follows every change, with a polkit prompt when sudo needs a password.
# The look goes first: the restarted unit and --once both compare the gdm-look memo
# at their start, so with the memo still old they copied the same packs at the same
# moment and removed each other's temp directories (KI-50).
sync_gdm_look_if_installed() {
    sync_gdm_look_only
    if [ -r "$CONF_DIR/gdm-installed" ] || [ -r "$CONF_DIR/gdm-monitors-synced" ]; then
        install_gdm_sync_unit
        # run, so a dry run reports it instead of copying into GDM's home.
        run "$REPO_ROOT/bin/aura-glass-gdm-sync" --once >/dev/null 2>&1 || true
    fi
}

# The look half alone: cursor, icons and font. An Apply that changed one of
# those runs only this, once, after its steps. The wallpaper and monitor half
# above regenerates the blurred picture (over a second) and re-enables the
# unit, and neither a cursor, an icon pack nor a font changes what it writes.
sync_gdm_look_only() {
    if [ -r "$CONF_DIR/gdm-look" ]; then
        if [ "${DRY_RUN:-0}" = 1 ] || ! gdm_look_matches_memo; then
            sync_gdm_look || warn "login screen sync skipped"
        fi
    fi
}

install_gdm() {
    step "Installing the GDM Login Screen theme (requires sudo)"

    if ! have gdm && ! have gdm3 && [ ! -e /usr/sbin/gdm3 ]; then
        skip "GDM is not installed on this system"
        return 0
    fi

    if ! have glib-compile-resources; then
        warn "glib-compile-resources is required to build the GDM theme"
        return 1
    fi

    # 1. Sync primary monitor layout to GDM if requested
    if [ "${WANT_GDM_MONITORS:-0}" = 1 ] && [ ! -f "$CONF_DIR/gdm-monitors-synced" ]; then
        sync_gdm_monitors
    fi

    # 2. Prepare initial blurred desktop wallpaper in /usr/share/backgrounds/aura-gdm.png
    install_pillow
    local target_wall="/usr/share/backgrounds/aura-gdm.png"
    local cur_wall; cur_wall="$(get_desktop_wallpaper)"

    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: generate $target_wall from $cur_wall and hand it to $(id -un) (mode 644) for live wallpaper sync"
    else
        sudo mkdir -p /usr/share/backgrounds
        local tmp_init="/tmp/aura-gdm-init.png"
        if [ -n "$cur_wall" ] && generate_gdm_wallpaper "$cur_wall" "$tmp_init"; then
            sudo cp -f "$tmp_init" "$target_wall"
            rm -f "$tmp_init"
            ok "GDM background configured from desktop wallpaper ($target_wall)"
        else
            # WhiteSur refuses a -b file that is not an image, so an empty
            # placeholder here failed the whole login theme (#23). A picture
            # from an earlier run is kept.
            if [ ! -s "$target_wall" ]; then
                base64 -d <<<"$GDM_PLAIN_PNG" > "$tmp_init"
                sudo cp -f "$tmp_init" "$target_wall"
                rm -f "$tmp_init"
            fi
            warn "could not make a login picture from the desktop wallpaper (${cur_wall:-none set})"
        fi
        sudo chown "$(id -un):$(id -gn)" "$target_wall" && sudo chmod 644 "$target_wall"
    fi
    install_gdm_layout_unit

    # 3. Compile and install GDM theme patched to link directly to file:///usr/share/backgrounds/aura-gdm.png
    info "Preparing WhiteSur GDM resources..."
    local src="$SRC_CACHE/WhiteSur-gtk-theme"
    clone_pinned "$WHITESUR_REPO" "$WHITESUR_REF" "$src"

    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: compile GDM theme with background linking to $target_wall"
    else
        patch_gdm_theme_src "$src"

        info "Compiling and applying GDM theme..."
        progress_wait "sudo password for the login screen"
        sudo -v || { progress_resume; warn "sudo authentication required for GDM installation"; return 1; }
        progress_resume

        local gdm_log="/tmp/aura-gdm-install.log"
        if compile_gdm_theme_root "$src" "$target_wall" >"$gdm_log" 2>&1; then
            mkdir -p "$CONF_DIR"
            printf '%s\n' "dynamic" > "$CONF_DIR/gdm-installed"
            record_gdm_gresource
            ok "GDM login screen theme installed (dynamic wallpaper sync)"
        else
            warn "GDM theme installation failed (log: $gdm_log)"
            if [ -f "$gdm_log" ]; then
                grep -E "ERROR|error|failed|fatal" "$gdm_log" | head -n 5 | while read -r err_line; do
                    warn "  $err_line"
                done
            fi
            return 1
        fi
    fi

    # 4. Same cursor and icons as the desktop
    sync_gdm_look

    # 5. Install and start user daemon for live wallpaper updates
    install_gdm_sync_unit
}

uninstall_gdm() {
    step "Restoring default GDM login screen"

    local src="$SRC_CACHE/WhiteSur-gtk-theme"
    local restored=0

    if [ -f "$src/tweaks.sh" ]; then
        if [ "${DRY_RUN:-0}" = 1 ]; then
            info "dry-run: sudo bash $src/tweaks.sh -r -g --silent-mode"
            restored=1
        else
            sudo -v 2>/dev/null || true
            sed -i 's/prepare_deps/true/g' "$src"/libs/*.sh 2>/dev/null || true
            sed -i 's/get_utc_epoch_time/true/g' "$src"/libs/*.sh 2>/dev/null || true
            if sudo bash "$src/tweaks.sh" -r -g --silent-mode >/dev/null 2>&1; then
                restored=1
            fi
        fi
    fi

    # Fallback to direct backup file restoration if tweaks.sh didn't run
    if [ "$restored" = 0 ]; then
        local gr_bak="/usr/share/gnome-shell/gnome-shell-theme.gresource.bak"
        local gr_file="/usr/share/gnome-shell/gnome-shell-theme.gresource"
        if [ -f "$gr_bak" ]; then
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: sudo cp -f $gr_bak $gr_file"
            else
                sudo cp -f "$gr_bak" "$gr_file" || true
            fi
            restored=1
        fi
    fi

    # Remove dynamic background file
    for bg_file in "/usr/share/backgrounds/aura-gdm.png" "/usr/share/backgrounds/tahoe-gdm.png"; do
        if [ -f "$bg_file" ]; then
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: sudo rm -f $bg_file"
            else
                sudo rm -f "$bg_file" 2>/dev/null || true
            fi
        fi
    done

    unsync_gdm_look
    uninstall_gdm_layout_unit

    # Disable sync unit
    uninstall_gdm_sync_unit

    rm -f "$CONF_DIR/gdm-installed" "$CONF_DIR/gdm-gresource"
    if [ "$restored" = 1 ]; then
        ok "GDM login screen restored to stock theme"
    else
        skip "GDM theme was not installed or backup not found"
    fi
}
