#!/usr/bin/env bash
#
# aura-glass — put the desktop back.
#
# Everything here is reversible because the installer only ever appended to
# generated files (inside a marked block) and kept a first-run copy of anything
# it overwrote. Extensions are left installed unless you ask for them to go —
# removing an extension also throws away its settings.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# A real uninstall changes the same generated targets as Apply, so it joins
# the coordinator before reading or removing any owned state.
_aura_lock=1
for _aura_arg in "$@"; do
    case "$_aura_arg" in
        -h|--help|-n|--dry-run) _aura_lock=0 ;;
    esac
done
if [ "$_aura_lock" = 1 ] \
   && ! "$REPO_ROOT/bin/aura-glass-operation" held >/dev/null 2>&1; then
    exec "$REPO_ROOT/bin/aura-glass-operation" run -- \
        bash "$REPO_ROOT/uninstall.sh" "$@"
fi
# shellcheck source=lib/common.sh
. "$REPO_ROOT/lib/common.sh"
# shellcheck source=lib/steps-gdm.sh
. "$REPO_ROOT/lib/steps-gdm.sh"
# shellcheck source=lib/steps-gamemode.sh
. "$REPO_ROOT/lib/steps-gamemode.sh"

CONF_DIR="$HOME/.config/aura-glass"
[ -d "$CONF_DIR" ] || [ ! -d "$HOME/.config/tahoe-glass" ] || CONF_DIR="$HOME/.config/tahoe-glass"
BACKUP_DIR="$CONF_DIR/backups"
EXT_DIR="$HOME/.local/share/gnome-shell/extensions"
SRC_CACHE="$HOME/.cache/aura-glass/src"
[ -d "$SRC_CACHE" ] || [ ! -d "$HOME/.cache/tahoe-glass/src" ] || SRC_CACHE="$HOME/.cache/tahoe-glass/src"

# Resolved once, the same way CONF_DIR is. An install that never migrated is
# still wearing Tahoe-Dark, and restoring into a directory that is not there
# fails a plain cp — which under set -e would end the uninstall half done, after
# the CSS strip but before the settings reset and the units come out.
THEME_NAME="Aura-Glass"
[ -d "$HOME/.themes/$THEME_NAME" ] || [ ! -d "$HOME/.themes/Tahoe-Dark" ] || THEME_NAME="Tahoe-Dark"

ASSUME_YES=0
DRY_RUN=0
REMOVE_EXTENSIONS=0
REMOVE_ASSETS=0
REMOVE_GDM=0
REMOVE_GDM_MONITORS=0
EXPLICIT_FLAGS=0
FORCE_INTERACTIVE=0

usage() {
    cat <<EOF
${C_BLD}aura-glass uninstall${C_OFF}

  ./uninstall.sh [options]

    --interactive   launch the interactive uninstall wizard explicitly
    --extensions    also remove the extensions this installed (and their settings)
    --assets        also remove the Tahoe theme, the icon pack (Colloid,
                    Reversal or Hatter), the AOSP or MacTahoe cursors and any
                    font --font downloaded (MiSans, Inter or SF Pro)
    --gdm           restore the stock GDM login screen (requires sudo)
    --gdm-monitors  revert synced GDM monitor layout back to default (requires sudo)
    --all           all of the above (--full is accepted as the same thing)
    -y, --yes       answer yes to every prompt
    -n, --dry-run   print what would happen, change nothing
    -h, --help      this

  With no options or in interactive mode, you can select which components to remove.
  By default, it removes the CSS tweaks, the dconf preset, the systemd
  unit and the theme settings, and leaves everything it downloaded in place.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --interactive)  FORCE_INTERACTIVE=1; shift ;;
        --extensions)   REMOVE_EXTENSIONS=1; EXPLICIT_FLAGS=1; shift ;;
        --assets)       REMOVE_ASSETS=1; EXPLICIT_FLAGS=1; shift ;;
        --gdm)          REMOVE_GDM=1; EXPLICIT_FLAGS=1; shift ;;
        --gdm-monitors) REMOVE_GDM_MONITORS=1; EXPLICIT_FLAGS=1; shift ;;
        --all|--full)   REMOVE_EXTENSIONS=1; REMOVE_ASSETS=1; REMOVE_GDM=1; REMOVE_GDM_MONITORS=1; EXPLICIT_FLAGS=1; shift ;;
        -y|--yes)       ASSUME_YES=1; EXPLICIT_FLAGS=1; shift ;;
        -n|--dry-run)   DRY_RUN=1; EXPLICIT_FLAGS=1; shift ;;
        -h|--help)      usage; exit 0 ;;
        *)              usage; die "unknown option: $1" ;;
    esac
done

printf '\n%s  aura-glass uninstall%s\n' "$C_BLD" "$C_OFF"
[ "$DRY_RUN" = 1 ] && printf '%s  dry run — nothing will be changed%s\n' "$C_DIM" "$C_OFF"

# Interactive wizard when no explicit mode flag is given in an interactive terminal
if { [ "$EXPLICIT_FLAGS" = 0 ] || [ "$FORCE_INTERACTIVE" = 1 ]; } && [ "$ASSUME_YES" = 0 ] && [ -t 0 ]; then
    cat <<EOF

${C_BLD}Choose uninstall scope:${C_OFF}
  ${C_BLD}[1]${C_OFF} Revert styling only (keep downloaded extensions & icon assets) ${C_DIM}[Default]${C_OFF}
  ${C_BLD}[2]${C_OFF} Revert styling + Remove Aura Glass extensions
  ${C_BLD}[3]${C_OFF} Full wipe (Revert styling, delete extensions, downloaded themes, icons & backups)
  ${C_BLD}[4]${C_OFF} Cancel

EOF
    printf '  Choice [1-4, default 1]: '
    read -r scope_choice || scope_choice=1
    case "${scope_choice:-1}" in
        1)
            REMOVE_EXTENSIONS=0
            REMOVE_ASSETS=0
            ;;
        2)
            REMOVE_EXTENSIONS=1
            REMOVE_ASSETS=0
            ;;
        3)
            REMOVE_EXTENSIONS=1
            REMOVE_ASSETS=1
            REMOVE_GDM=1
            REMOVE_GDM_MONITORS=1
            ;;
        4|q|quit)
            printf '\n  Uninstall cancelled.\n\n'
            exit 0
            ;;
        *)
            warn "unrecognised choice '$scope_choice' — defaulting to revert styling only"
            REMOVE_EXTENSIONS=0
            REMOVE_ASSETS=0
            ;;
    esac

    # If GDM theme is currently installed and not marked for removal by scope choice
    if [ "$REMOVE_GDM" = 0 ] && [ -f "$CONF_DIR/gdm-installed" ]; then
        if confirm "Restore stock GDM login screen & remove wallpaper sync (requires sudo)?" 0; then
            REMOVE_GDM=1
        fi
    fi

    # If GDM monitors were synced and not marked for removal by scope choice
    if [ "$REMOVE_GDM_MONITORS" = 0 ] && { [ -f "$CONF_DIR/gdm-monitors-synced" ] || [ -f "/var/lib/gdm/.config/monitors.xml" ] || [ -f "/etc/xdg/monitors.xml" ]; }; then
        if confirm "Revert GDM primary monitor sync back to system default (requires sudo)?" 0; then
            REMOVE_GDM_MONITORS=1
        fi
    fi
fi

# ---------------------------------------------------------------------- css --

step "Removing the CSS block"
strip_block() {
    local target="$1"
    [ -f "$target" ] || { skip "not present: $target"; return 0; }
    if [ "$DRY_RUN" = 1 ]; then info "dry-run: strip block from $target"; return 0; fi
    python3 - "$target" <<'PY'
import sys, re
target = sys.argv[1]
css = open(target, encoding="utf-8").read()
new = css
# "tahoe-tweaks" and "tahoe-glass" are prior markers.
for name in ("aura-glass", "tahoe-glass", "tahoe-tweaks"):
    new = re.sub(
        r"/\* >>> %s BEGIN <<< \*/.*?/\* >>> %s END <<< \*/\n?" % (name, name),
        "", new, flags=re.S,
    )
if new != css:
    open(target, "w", encoding="utf-8").write(new)
    print("cleaned", target)
else:
    print("no block in", target)
PY
}
for f in "$HOME/.themes/$THEME_NAME/gnome-shell/gnome-shell.css" \
         "$HOME/.config/gtk-4.0/gtk.css" \
         "$HOME/.config/gtk-4.0/gtk-dark.css" \
         "$HOME/.config/gtk-3.0/gtk.css"; do
    strip_block "$f" | sed 's/^/    /'
done

# ------------------------------------------------------------------ backups --

step "Restoring the files that were overwritten"
restore() {
    local orig="$BACKUP_DIR/$1.orig" dst="$2"
    if [ -f "$orig" ]; then
        run cp -a "$orig" "$dst"
        ok "restored $dst"
        return 0
    fi
    # No .orig because there was no file here before — the theme's own
    # installer created it. Stripping our marked block out of it leaves the
    # whole libadwaita override in place, which keeps every GTK4 app themed
    # after an uninstall, so the file goes rather than stays.
    if [ -e "$BACKUP_DIR/$1.absent" ]; then
        [ -e "$dst" ] || { skip "$dst already gone"; return 0; }
        run rm -f "$dst"
        ok "removed $dst (nothing was there before install)"
        return 0
    fi
    skip "no backup of $1"
}
restore "gtk4-gtk.css"      "$HOME/.config/gtk-4.0/gtk.css"
restore "gtk4-gtk-dark.css" "$HOME/.config/gtk-4.0/gtk-dark.css"
restore "gtk3-gtk.css"      "$HOME/.config/gtk-3.0/gtk.css"
# The shell sheet needs restoring rather than just un-blocking: apply flattens
# the theme's own shadow and gradient values in place, so stripping the appended
# block leaves a theme that is still flat. Unlike the GTK files this one has no
# .absent marker — the theme's installer always creates it — so a missing backup
# falls through to "no backup of", which is correct.
restore "gnome-shell.css"   "$HOME/.themes/$THEME_NAME/gnome-shell/gnome-shell.css"

# ----------------------------------------------------------------- settings --

step "Resetting theme settings"
run gsettings reset org.gnome.desktop.interface gtk-theme
run gsettings reset org.gnome.desktop.interface icon-theme
# Generated over whichever pack was in use, by apply_icon_theme.
for d in "$HOME"/.local/share/icons/Aura-Lucide--*; do
    if [ -d "$d" ]; then run rm -rf "$d"; fi
done
run gsettings reset org.gnome.desktop.interface cursor-theme
run gsettings reset org.gnome.desktop.interface cursor-size
run gsettings reset org.gnome.desktop.interface accent-color
# The three --font wrote. Reset rather than restored from the backup, unlike
# --font system's own way back: this is the uninstaller, and GNOME's default is
# what it puts everything else back to as well.
run gsettings reset org.gnome.desktop.interface font-name
run gsettings reset org.gnome.desktop.interface document-font-name
run gsettings reset org.gnome.desktop.wm.preferences titlebar-font
if [ -f "$HOME/.config/gtk-3.0/settings.ini" ]; then
    run sed -i "/^gtk-cursor-theme-name=Aura-Glass-Moga-/d;/^gtk-cursor-theme-name=MacTahoe/d" "$HOME/.config/gtk-3.0/settings.ini"
fi
for idx in "$HOME/.icons/default/index.theme" "$HOME/.local/share/icons/default/index.theme"; do
    if [ -f "$idx" ] && grep -qE "Inherits=Aura-Glass-Moga-|Inherits=MacTahoe" "$idx" 2>/dev/null; then
        run rm -f "$idx"
    fi
done
ok "back to the GNOME defaults (window buttons left intact)"

step "Resetting extension settings to GNOME defaults"
# Core extensions (dconf/core.ini)
run dconf reset -f /org/gnome/shell/extensions/openbar/
run dconf reset -f /org/gnome/shell/extensions/blur-my-shell/
run dconf reset -f /org/gnome/shell/extensions/custom-osd/
run dconf reset -f /org/gnome/shell/extensions/user-theme/
# Optional extensions (dconf/extras.ini)
run dconf reset -f /org/gnome/shell/extensions/just-perfection/
run dconf reset -f /org/gnome/shell/extensions/gnome-ui-tune/
run dconf reset -f /org/gnome/shell/extensions/space-bar/
run dconf reset -f /org/gnome/shell/extensions/vitals/
run dconf reset -f /org/gnome/shell/extensions/clipboard-indicator/
run dconf reset -f /org/gnome/shell/extensions/hotedge/
run dconf reset -f /org/gnome/shell/extensions/wiggly/
run dconf reset -f /org/gnome/shell/extensions/appindicator/
run dconf reset -f /org/gnome/shell/extensions/status-tray/
run dconf reset -f /org/gnome/shell/extensions/joydesk/
ok "all extension configs reset to their defaults"

# ---------------------------------------------------------- game mode add-on --

# Aura Glass installs the add-on from its gamemode/ folder (lib/steps-gamemode.sh),
# and takes out only what it installed: the choice was remembered as 1, or the
# stamp of a root install is there. A copy put in place by hand is left completely
# alone, root files, controller unit and user copy, and the line says how to
# remove it. Its root files come out through the add-on's own undo.sh, which
# lives in the user copy, so the copy's files go only after the undo succeeded.
# Declined or failed, nothing is half removed: the root files, the controller
# unit (skipped in the units step below) and the user copy all stay, and undo.sh
# can be run again. With the root files already gone there is nothing to undo.
# GAME_MODE_RETRY is set when the add-on stays after Aura Glass tried to take it
# out: the memo and stamp then stay too, so the next run still knows Aura Glass
# installed it and offers the removal again instead of calling it a hand install.
GAME_MODE_KEPT=1
GAME_MODE_RETRY=0
if [ "$(cat "$CONF_DIR/game-mode-keep-apps" 2>/dev/null || true)" = 1 ] \
   || [ -e "$CONF_DIR/game-mode-keep-apps-ref" ]; then
    # undo-owed: an earlier undo failed after taking the launcher out, so undo
    # is still due and the user copy that holds undo.sh must stay.
    if [ ! -e "$GAME_MODE_ADDON_LAUNCHER" ] && [ ! -e "$GAME_MODE_STATE_DIR/undo-owed" ]; then
        GAME_MODE_KEPT=0
        if [ -d "$GAME_MODE_USER_DIR" ]; then
            step "Removing the game mode add-on's files"
            remove_game_mode_user_copy
            ok "removed what Aura Glass put in $GAME_MODE_USER_DIR"
        fi
    elif game_mode_running; then
        # Undo stops the game, and with it Steam and whatever was open in it.
        GAME_MODE_RETRY=1
        step "Removing the game mode add-on"
        warn "game mode is running; end it first, then run again — the add-on is kept"
    else
        step "Removing the game mode add-on"
        if confirm "Remove the game mode add-on (requires sudo)?" 1; then
            if game_mode_run_root "$(game_mode_undo_script)"; then
                GAME_MODE_KEPT=0
                remove_game_mode_user_copy
                ok "removed the game mode add-on"
            else
                GAME_MODE_RETRY=1
                run mkdir -p "$GAME_MODE_STATE_DIR" && run touch "$GAME_MODE_STATE_DIR/undo-owed" || true
                warn "could not remove the game mode add-on — to retry: sudo bash $(game_mode_undo_script)"
            fi
        else
            GAME_MODE_RETRY=1
            skip "game mode add-on kept"
        fi
    fi
    [ "$GAME_MODE_KEPT" = 1 ] || remove_game_mode_user_state
elif [ -e "$GAME_MODE_ADDON_LAUNCHER" ]; then
    step "Game mode add-on"
    skip "installed by hand, not by Aura Glass, so it is left alone — to remove it: sudo bash ~/.local/share/game-mode-keep-apps/undo.sh"
fi

# ------------------------------------------------------------------- units --

step "Removing systemd units"
found=0
for u in aura-glass-panel-blur.service tahoe-glass-panel-blur.service bms-panel-blur-rebuild.service \
         aura-glass-icon-sync.service tahoe-glass-icon-sync.service \
         aura-glass-gdm-sync.service tahoe-glass-gdm-sync.service \
         aura-glass-update-check.timer aura-glass-update-check.service \
         aura-glass-adaptive.service game-mode-combo.service; do
    [ -f "$HOME/.config/systemd/user/$u" ] || continue
    # Kept with the add-on it belongs to when its removal was declined or failed,
    # and left alone when Aura Glass did not install the add-on.
    if [ "$u" = game-mode-combo.service ] && [ "$GAME_MODE_KEPT" = 1 ]; then
        skip "$u left with the game mode add-on"
        continue
    fi
    found=1
    run systemctl --user disable --now "$u" >/dev/null 2>&1 || true
    run rm -f "$HOME/.config/systemd/user/$u"
    ok "removed $u"
done
if [ -f "$HOME/.config/systemd/user/org.gnome.Shell@.service.d/aura-glass-login-veil.conf" ]; then
    found=1
    run rm -f "$HOME/.config/systemd/user/org.gnome.Shell@.service.d/aura-glass-login-veil.conf"
    run rmdir "$HOME/.config/systemd/user/org.gnome.Shell@.service.d" 2>/dev/null || true
    ok "removed the login veil drop-in"
fi
if [ "$found" = 1 ]; then
    # || true: with no user manager to reach (a TTY, a container) a failed
    # reload used to stop the uninstall halfway, extensions and commands kept.
    run systemctl --user daemon-reload || true
else
    skip "not installed"
fi

# -------------------------------------------------------------- extensions --

dequeue_extension() {
    python3 - "$1" <<'PYDEQ'
import subprocess, sys
uuid = sys.argv[1]
KEY = ["org.gnome.shell", "enabled-extensions"]
cur = subprocess.run(["gsettings", "get", *KEY], capture_output=True, text=True).stdout.strip()
if cur.startswith("@as "):
    cur = cur[4:]
try:
    items = [x.strip().strip("'\"") for x in cur.strip("[]").split(",") if x.strip()]
except Exception:
    items = []
if uuid not in items:
    sys.exit(0)
items = [i for i in items if i != uuid]
new = "[" + ", ".join("'" + i + "'" for i in items) + "]"
subprocess.run(["gsettings", "set", *KEY, new], check=True)
PYDEQ
}

dequeue_from_disabled_extensions() {
    python3 - "$1" <<'PY'
import subprocess, sys
uuid = sys.argv[1]
KEY = ["org.gnome.shell", "disabled-extensions"]
cur = subprocess.run(["gsettings", "get", *KEY], capture_output=True, text=True).stdout.strip()
if cur.startswith("@as "):
    cur = cur[4:]
try:
    items = [x.strip().strip("'\"") for x in cur.strip("[]").split(",") if x.strip()]
except Exception:
    items = []
if uuid not in items:
    sys.exit(0)
items = [i for i in items if i != uuid]
new = "[" + ", ".join("'" + i + "'" for i in items) + "]"
subprocess.run(["gsettings", "set", *KEY, new], check=True)
PY
}

if [ "$REMOVE_EXTENSIONS" = 1 ]; then
    step "Removing extensions"
    # Only the ones installed under $HOME are touched: a distro-packaged copy
    # in /usr/share belongs to the system, not to us.
    for u in openbar@neuromorph custom-osd@neuromorph blur-my-shell@aunetx \
             aura-glass-blur@aura-glass.local \
             aura-glass-adaptive@aura-glass.local \
             just-perfection-desktop@just-perfection gnome-ui-tune@itstime.tech \
             space-bar@luchrioh auto-accent-colour@Wartybix \
             Vitals@CoreCoding.com clipboard-indicator@tudmotu.com \
             ddterm@amezin.github.com kiwimenu@kemma \
             hotedge@jonathan.jdoda.ca restartto@tiagoporsch.github.io \
             xwayland-indicator@swsnr.de appindicatorsupport@rgcjonas.gmail.com \
             status-tray@keithvassallo.com \
             compiz-alike-magic-lamp-effect@hermes83.github.com \
             tiling-assistant@leleat-on-github \
             quick-settings-audio-panel@rayzeq.github.io \
             add-to-steam@pupper.space copyous@boerdereinar.dev \
             wiggly@mojarch joydesk@devwebeloper.github.io; do
        if [ -d "$EXT_DIR/$u" ]; then
            run gnome-extensions disable "$u" 2>/dev/null || true
            dequeue_extension "$u" 2>/dev/null || true
            dequeue_from_disabled_extensions "$u" 2>/dev/null || true
            run rm -rf "$EXT_DIR/$u"
            ok "removed $u"
        else
            skip "$u not installed here"
        fi
    done
    # user-theme is deliberately left alone: it is a stock GNOME extension that
    # plenty of other setups depend on.
    info "user-theme left installed — it is a stock GNOME extension"
fi

# ------------------------------------------------------------------ assets --

if [ "$REMOVE_ASSETS" = 1 ]; then
    step "Removing downloaded themes, icons and cursors"
    # Both names, plus the timestamped copies upstream's own installer left
    # behind on every run before the rename collected them.
    run rm -rf "$HOME/.themes/Aura-Glass" \
               "$HOME/.themes/Tahoe-Dark" "$HOME/.themes/Tahoe-Light"
    for d in "$HOME/.themes/Tahoe-Dark".backup.[0-9]*-[0-9]* \
             "$HOME/.themes/Aura-Glass".replacing.*; do
        [ -e "$d" ] || continue
        run rm -rf "$d"
        ok "removed $(basename "$d")"
    done
    # Reversal is matched as well as Colloid: --icons reversal installs it, and
    # install rewrites its pan-*.svg in place with no backup, so leaving the
    # theme on disk leaves patched files behind with nothing to restore them.
    for d in "$HOME"/.local/share/icons/Colloid* "$HOME"/.local/share/icons/Reversal* \
             "$HOME"/.local/share/icons/Hatter* "$HOME"/.local/share/icons/MacTahoe* \
             "$HOME"/.local/share/icons/aosp-cursors \
             "$HOME"/.local/share/icons/Aura-Glass-Moga-*; do
        [ -e "$d" ] && { run rm -rf "$d"; ok "removed $(basename "$d")"; }
    done
    for d in "$HOME"/.icons/Aura-Glass-Moga-* "$HOME"/.icons/MacTahoe* "$HOME"/.icons/aosp-cursors; do
        if [ -e "$d" ] || [ -L "$d" ]; then
            run rm -rf "$d"
            ok "removed $(basename "$d") from ~/.icons"
        fi
    done
    # Everything --font downloaded lives under this one directory, and nothing
    # else does — a font installed by the distro or dropped in by hand sits
    # elsewhere in ~/.local/share/fonts and is not ours to remove. The
    # fontconfig rule goes with it: it names MiSans and would otherwise sit
    # there pointing at a family that is no longer installed.
    if [ -d "$HOME/.local/share/fonts/aura-glass" ]; then
        run rm -rf "$HOME/.local/share/fonts/aura-glass"
        run rm -f "$HOME/.config/fontconfig/conf.d/60-aura-glass-misans.conf"
        if [ "${DRY_RUN:-0}" != 1 ] && have fc-cache; then
            fc-cache -f >/dev/null 2>&1 || true
        fi
        ok "removed the fonts aura-glass installed"
    fi
fi

# GDM revert runs before the cache wipe so it can still reach WhiteSur's
# tweaks.sh inside $SRC_CACHE.
if [ "$REMOVE_GDM" = 1 ] || { [ "$REMOVE_ASSETS" = 1 ] && [ -f "$CONF_DIR/gdm-installed" ]; }; then
    uninstall_gdm
fi

if [ "$REMOVE_GDM_MONITORS" = 1 ] || [ "$REMOVE_GDM" = 1 ]; then
    unsync_gdm_monitors
fi

if [ "$REMOVE_ASSETS" = 1 ]; then
    run rm -rf "$HOME/.cache/aura-glass" "$HOME/.cache/tahoe-glass"
fi

# ------------------------------------------------------------------ our own --

if [ -f "$CONF_DIR/rounded-blur" ]; then
    step "gnome-rounded-blur"
    # Not removed from here: it is the one thing this project installs outside
    # $HOME, and an uninstaller that runs sudo on your behalf is worse than one
    # that tells you what to run.
    info "installed into /usr by an older release; nothing uses it since Blur My Shell v76. To remove it:"
    info "    sudo pacman -Rs gnome-rounded-blur       # if it came from the AUR"
    info "    sudo ninja -C ~/.cache/aura-glass/src/gnome-rounded-blur/build uninstall"
fi
# The rootless build older releases compiled into $HOME (KI-12) — removable
# without sudo, so it goes rather than being explained.
if [ -e "$HOME/.local/lib/libblur-effect-1.0.so.1" ] \
    || [ -e "$HOME/.local/share/girepository-1.0/Blur-1.0.typelib" ]; then
    run rm -f "$HOME/.local/lib/libblur-effect-1.0.so" \
              "$HOME/.local/lib/libblur-effect-1.0.so.1" \
              "$HOME/.local/share/girepository-1.0/Blur-1.0.typelib"
    ok "removed the old rootless gnome-rounded-blur build from ~/.local"
fi

step "Removing aura-glass itself"
run rm -f "$HOME/.local/bin/aura-glass-apply" "$HOME/.local/bin/aura-glass-icon-sync" \
          "$HOME/.local/bin/aura-glass-panel-blur" "$HOME/.local/bin/aura-glass-gdm-sync" \
          "$HOME/.local/bin/aura-glass-login-veil" \
          "$HOME/.local/bin/aura-glass-adaptive" \
          "$HOME/.local/bin/aura-glass-operation" \
          "$HOME/.local/bin/aura-glass-display-sync" \
          "$HOME/.local/bin/aura-glass-preview" \
          "$HOME/.local/bin/aura-glass-settings" \
          "$HOME/.local/bin/aura-glass-open-once" \
          "$HOME/.local/bin/tahoe-glass-apply" "$HOME/.local/bin/tahoe-glass-icon-sync" \
          "$HOME/.local/bin/tahoe-glass-panel-blur" "$HOME/.local/bin/tahoe-glass-gdm-sync"
run rm -rf "$HOME/.cache/aura-glass/login-veil"
# The settings window: its Python, its launcher above, and the desktop entry that
# puts it in the overview. The entry has to go with the launcher — one left
# without the other is a search result that does nothing when clicked.
run rm -f "$HOME/.local/bin/aura-glass-update-check" "$HOME/.local/bin/aura-glass-update"
run rm -rf "$HOME/.local/share/aura-glass"
run rm -f "$HOME/.local/share/applications/io.github.DevWebeloper.AuraGlassSettings.desktop"
# An update pins the window to the dash (bin/aura-glass-update); a pin left
# behind without its entry is a blank icon.
favs="$(gsettings get org.gnome.shell favorite-apps 2>/dev/null || true)"
if [[ "$favs" == *"'io.github.DevWebeloper.AuraGlassSettings.desktop'"* ]]; then
    favs="$(printf '%s' "$favs" | sed -e "s/'io\.github\.DevWebeloper\.AuraGlassSettings\.desktop'//" \
        -e 's/, *,/,/; s/\[, */[/; s/, *\]/]/')"
    [ "$favs" = "[]" ] && favs="@as []"
    run gsettings set org.gnome.shell favorite-apps "$favs"
fi
run rm -f "$HOME/.local/share/icons/hicolor/scalable/apps/io.github.DevWebeloper.AuraGlassSettings.svg"
run rm -f "$HOME/.local/share/icons/hicolor/symbolic/apps/io.github.DevWebeloper.AuraGlassSettings-symbolic.svg"
# The bundled wallpapers and the entry that lists them in Settings > Appearance.
# The picture-uri key is left alone: it is the user's choice, not ours, even
# when it points at one of these (pick another in Settings > Appearance).
run rm -rf "$HOME/.local/share/backgrounds/aura-glass"
run rm -f "$HOME/.local/share/gnome-background-properties/aura-glass.xml"
# The open-once autostart entry, if an install armed it and no login has spent
# it yet. Left behind it would open a window that is no longer installed, on
# every login, forever — the entry only deletes itself when it manages to run.
run rm -f "$HOME/.config/autostart/aura-glass-open-once.desktop"
# --smooth-animations' frame-timing variable (apply_smooth_animations). Its
# Blur My Shell key goes with the dconf reset above.
run rm -f "$HOME/.config/environment.d/aura-glass.conf"
# Stamps describing artifacts that have just been removed, rather than choices
# the user made — so they go now instead of waiting on the $CONF_DIR prompt.
#
# The sheets go by glob rather than by name. They used to be listed one by one,
# which was already leaving some behind when there were three of them, and the
# split into per-concern sheets turned that into fourteen names to keep in step
# with css/. A glob cannot fall behind. The remembered choices that describe a
# theme still on disk — icons, icon-pack, grain — are deliberately not matched:
# those are answers the user gave rather than artifacts, and they wait for the
# prompt below.
run rm -f "$CONF_DIR"/shell-*.css "$CONF_DIR"/gtk3-*.css "$CONF_DIR"/gtk4-*.css
run rm -f "$CONF_DIR/bms-ref" "$CONF_DIR/bms-source" \
          "$CONF_DIR/popup-blur" \
          "$CONF_DIR/window-blur" \
          "$CONF_DIR/app-blur-scope" \
          "$BACKUP_DIR/last-look" \
          "$CONF_DIR/rounded-blur" \
          "$CONF_DIR/rounded-blur-choice" \
          "$CONF_DIR/extension-pack" \
          "$CONF_DIR/extension-catalog" \
          "$CONF_DIR/joydesk" "$CONF_DIR/joydesk-ref" \
          "$CONF_DIR/dconf-shipped" \
          "$CONF_DIR/osd" "$CONF_DIR/osd-device-name" "$CONF_DIR/osd-style" \
          "$CONF_DIR/osd-opacity" "$CONF_DIR/osd-tint" \
          "$CONF_DIR/window-menu" "$CONF_DIR/top-bar-icon" \
          "$CONF_DIR/game-mode-button" \
          "$CONF_DIR/app-transparency" \
          "$CONF_DIR/app-opacity" \
          "$CONF_DIR/app-tint-color" \
          "$CONF_DIR/shell-tint-color" \
          "$CONF_DIR/dock-tint-color" "$CONF_DIR/panel-tint-color" \
          "$CONF_DIR/maximized-panel-tint-color" \
          "$CONF_DIR/blur-strength" "$CONF_DIR/blur-brightness" \
          "$CONF_DIR"/*-blur-strength "$CONF_DIR"/*-blur-brightness \
          "$CONF_DIR/popup-opacity" "$CONF_DIR/panel-height" "$CONF_DIR/tray-icon-size" \
          "$CONF_DIR/maximized-panel-brightness" \
          "$CONF_DIR/glass-style" "$CONF_DIR/liquid-windows" "$CONF_DIR/fullscreen-blur" "$CONF_DIR/maximized-blur" "$CONF_DIR/blur-refresh" \
          "$CONF_DIR/smooth-animations" \
          "$CONF_DIR/window-animation-speed" "$CONF_DIR/notification-animation-speed" "$CONF_DIR/menu-animation-speed" \
          "$CONF_DIR/gdm-installed" "$CONF_DIR/gdm-gresource" \
          "$CONF_DIR/gdm-look" "$CONF_DIR/gdm-dconf-profile" \
          "$CONF_DIR/gdm-monitors-synced" \
          "$CONF_DIR/radius-preset" \
          "$CONF_DIR/repo-path" \
          "$CONF_DIR/update-check" \
          "$CONF_DIR/update-available" \
          "$CONF_DIR/app-blur-allow" \
          "$CONF_DIR/app-blur-block" \
          "$CONF_DIR/cursor-pack" \
          "$CONF_DIR/cursor-size" \
          "$CONF_DIR/titlebutton-style" "$CONF_DIR/quick-settings-size" \
          "$CONF_DIR/adaptive-profile" "$CONF_DIR/adaptive-install" \
          "$CONF_DIR/adaptive-fullscreen-apps" \
          "$CONF_DIR/adaptive-performance/active" \
          "$CONF_DIR/adaptive-performance/reason" \
          "$CONF_DIR/openbar-patch" "$CONF_DIR/custom-osd-patch" \
          "$CONF_DIR/accent" "$CONF_DIR/glass-mode"
# The add-on's memo and stamp go only with the add-on (GAME_MODE_RETRY above).
if [ "$GAME_MODE_RETRY" = 0 ]; then
    run rm -f "$CONF_DIR/game-mode-keep-apps" "$CONF_DIR/game-mode-keep-apps-ref"
fi
# Which What's new list the settings app's window has been shown (gui/aura_glass_settings.py).
run rm -f "$CONF_DIR/whats-new-seen"
# The last full install's progress record and log (lib/progress.sh).
run rm -rf "$CONF_DIR/last-install"
# What the next update trusts as already installed (lib/steps-apply-plan.sh).
run rm -f "$CONF_DIR/installed-parts" "$CONF_DIR/apply-source-fingerprint"
[ -d "$CONF_DIR" ] && run touch "$CONF_DIR/uninstalled"
if confirm "Delete $CONF_DIR (this also deletes the backups above)?" 0; then
    run rm -rf "$CONF_DIR"
    ok "removed"
else
    skip "kept — backups are still in $BACKUP_DIR"
fi

step "Done"
printf '\n    Log out and back in to finish.\n\n'
prompt_logout
