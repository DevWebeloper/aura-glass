#!/usr/bin/env bash
#
# aura-glass — a fluid frosted-glass desktop for GNOME.
#
#   https://github.com/DevWebeloper/aura-glass
#
# Nothing here needs root except the optional dependency install and the
# optional GDM login screen theme: every other asset lands under $HOME.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Help and dry-run remain side-effect free; every real installer invocation
# owns the shared descriptor before it can migrate or read remembered state.
_aura_lock=1
for _aura_arg in "$@"; do
    case "$_aura_arg" in
        -h|--help|-n|--dry-run) _aura_lock=0 ;;
    esac
done
if [ "$_aura_lock" = 1 ] \
   && ! "$REPO_ROOT/bin/aura-glass-operation" held >/dev/null 2>&1; then
    exec "$REPO_ROOT/bin/aura-glass-operation" run -- \
        bash "$REPO_ROOT/install.sh" "$@"
fi
# shellcheck source=lib/common.sh
. "$REPO_ROOT/lib/common.sh"
# shellcheck source=lib/distro.sh
. "$REPO_ROOT/lib/distro.sh"
# The steps were one file until they were split by concern, the same way css/
# was. steps.sh comes first because it defines CONF_DIR, which the flag parsing
# below reads; the rest are definitions only and their order does not matter.
# shellcheck source=lib/steps.sh
. "$REPO_ROOT/lib/steps.sh"
# shellcheck source=lib/steps-migrate.sh
. "$REPO_ROOT/lib/steps-migrate.sh"
# shellcheck source=lib/steps-look.sh
. "$REPO_ROOT/lib/steps-look.sh"
# shellcheck source=lib/steps-extensions.sh
. "$REPO_ROOT/lib/steps-extensions.sh"
# shellcheck source=lib/steps-assets.sh
. "$REPO_ROOT/lib/steps-assets.sh"
# shellcheck source=lib/steps-fonts.sh
. "$REPO_ROOT/lib/steps-fonts.sh"
# shellcheck source=lib/steps-modes.sh
. "$REPO_ROOT/lib/steps-modes.sh"
# shellcheck source=lib/steps-css.sh
. "$REPO_ROOT/lib/steps-css.sh"
# shellcheck source=lib/steps-dconf.sh
. "$REPO_ROOT/lib/steps-dconf.sh"
# shellcheck source=lib/steps-integration.sh
. "$REPO_ROOT/lib/steps-integration.sh"
# shellcheck source=lib/steps-gdm.sh
. "$REPO_ROOT/lib/steps-gdm.sh"
# shellcheck source=lib/steps-gamemode.sh
. "$REPO_ROOT/lib/steps-gamemode.sh"
# shellcheck source=lib/steps-gui.sh
. "$REPO_ROOT/lib/steps-gui.sh"
# shellcheck source=lib/steps-apply-plan.sh
. "$REPO_ROOT/lib/steps-apply-plan.sh"
# shellcheck source=lib/steps-apply.sh
. "$REPO_ROOT/lib/steps-apply.sh"
# shellcheck source=lib/steps-wizard.sh
. "$REPO_ROOT/lib/steps-wizard.sh"
# After common.sh, whose no-op progress hooks it replaces.
# shellcheck source=lib/progress.sh
. "$REPO_ROOT/lib/progress.sh"
# Values written down in more than one place live here, so that the copy in a
# stylesheet and the copy in a dconf key cannot drift apart unnoticed.
# tools/check-tokens.sh asserts they still agree.
# shellcheck source=tokens/tokens.sh
. "$REPO_ROOT/tokens/tokens.sh"

ACCENT=""          # empty = remembered choice, then $ACCENT_DEFAULT
ACCENT_EXPLICIT=""
TYPED_FLAGS=()
INCREMENTAL=0
PLAN_JSON=0
UPDATE_ONLY=0      # --update: only what changed since the last run (lib/steps-apply-plan.sh)
UPDATE_SELECTIVE=0 # --update with something narrower than everything to run
PROGRESS_WINDOW=0  # --progress-window; a wizard run turns it on too (lib/progress.sh)
VERIFY_ONLY=0      # --verify
VERIFY_DIR=""      # --progress-dir: where --verify writes its check events
ACCENT_DEFAULT="purple"
WANT_EXTRAS=1
EXT_LIST=""        # comma-separated UUIDs, replacing the pack. Empty = a pack
EXT_LIST_EXPLICIT=""
# Set by any flag, or any wizard answer, that picks the pack. Unset, the pack
# is the remembered one ($CONF_DIR/extension-pack), and then the Recommended seven.
EXT_PACK_EXPLICIT=""
WANT_ICONS=1
WANT_CURSORS=1
WANT_DEPS=1
WANT_OSD=1
OSD_EXPLICIT=""
# Joydesk is installed with the pack and enabled only on a yes. Empty is no
# answer yet: the `joydesk` memo, and then leaving it as it is (joydesk_choice).
WANT_JOYDESK=""
JOYDESK_EXPLICIT=""
# The game mode add-on (gamemode/) is installed only on a yes. Empty is no answer
# yet: the `game-mode-keep-apps` memo, and then leaving the machine as it is
# (game_mode_keep_apps_choice).
WANT_GAME_MODE_KEEP_APPS=""
GAME_MODE_KEEP_APPS_EXPLICIT=""
OSD_DEVICE_NAME=""  # empty = remembered choice, then 0
OSD_DEVICE_NAME_EXPLICIT=""
OSD_STYLE=""        # empty = remembered choice, then capsule
OSD_STYLE_EXPLICIT=""
OSD_OPACITY=""      # empty = remembered choice, then 60 (10..100)
OSD_OPACITY_EXPLICIT=""
OSD_TINT=""         # empty = remembered choice, then #000000
OSD_TINT_EXPLICIT=""
SYSTEM_ICONS=""     # empty = remembered choice, then lucide
SYSTEM_ICONS_EXPLICIT=""
WINDOW_MENU_EXPLICIT=""
# Empty = no answer yet: the remembered one, and then the monitor count,
# decide it further down.
WANT_GDM=0
GDM_EXPLICIT=""
WANT_GDM_MONITORS=0
GDM_MONITORS_EXPLICIT=""
WANT_BMS_GIT=1
BMS_GIT_EXPLICIT=""
WANT_BLUR=1
GLASS_MODE=""            # empty = the memo, then derived from the flags
GLASS_MODE_EXPLICIT=""
BLUR_EXPLICIT=""         # --blur / --no-blur were typed, so a mode must not move them
VALID_GLASS_MODES="frosted performance"
WANT_WINDOW_BLUR=1
WINDOW_BLUR_EXPLICIT=""
APP_BLUR_SCOPE="all"     # all (default, all application windows) | gtk (whitelisted GTK/GNOME apps)
APP_BLUR_SCOPE_EXPLICIT=""
APP_BLUR_ALLOW=""        # comma-separated wm_class patterns
APP_BLUR_ALLOW_EXPLICIT=""
APP_BLUR_BLOCK=""
APP_BLUR_BLOCK_EXPLICIT=""
WANT_POPUP_BLUR=1
POPUP_BLUR_EXPLICIT=""
WINDOW_BUTTONS=""        # empty = leave the titlebar as the system has it
WINDOW_BUTTONS_EXPLICIT=""
TITLEBUTTON_STYLE=""     # empty = remembered choice, then minimal
TITLEBUTTON_STYLE_EXPLICIT=""
QUICK_SETTINGS_SIZE=""   # empty = remembered choice, then normal
QUICK_SETTINGS_SIZE_EXPLICIT=""
APP_TRANSPARENCY=""   # empty = remembered choice, then off (e.g. 0.90 / 90%)
APP_TRANSPARENCY_EXPLICIT=""
APP_OPACITY=""        # empty = remembered choice, then 255 (e.g. 230)
APP_OPACITY_EXPLICIT=""
CURSORS=""          # empty = remembered choice, then adwaita | mactahoe
CURSORS_EXPLICIT=""
CURSOR_SIZE=""      # empty = left alone, never written unless asked
CURSOR_SIZE_EXPLICIT=""
FONT=""             # empty = remembered choice, then system (Cantarell, untouched)
FONT_EXPLICIT=""
ICONS=""            # empty = remembered choice, then colloid
ICONS_EXPLICIT=""
GRAIN=""          # empty keeps the preset's value, or the remembered choice
GLASS_STYLE=""      # empty = remembered choice, then frosted
GLASS_STYLE_EXPLICIT=""
LIQUID_WINDOWS=""   # empty = remembered choice, then 0
LIQUID_WINDOWS_EXPLICIT=""
FULLSCREEN_BLUR=""  # empty = remembered choice, then 0
FULLSCREEN_BLUR_EXPLICIT=""
MAXIMIZED_BLUR=""   # empty = remembered choice, then static
MAXIMIZED_BLUR_EXPLICIT=""
MAXIMIZED_OPACITY="" # empty = remembered choice, then 100
SMOOTH_ANIMATIONS=""  # empty = remembered choice, then 0
SMOOTH_ANIMATIONS_EXPLICIT=""
WINDOW_ANIMATION_SPEED=""       # empty = remembered choice, then 100 (GNOME's pace)
NOTIFICATION_ANIMATION_SPEED="" # empty = remembered choice, then 100
MENU_ANIMATION_SPEED=""         # empty = remembered choice, then 100
BLUR_STRENGTH=""    # empty = remembered choice, then the tuned radii (100)
BLUR_BRIGHTNESS=""  # empty = remembered choice, then the tuned brightness (100)
# Each surface's own blur amount and brightness, empty = remembered choice,
# then main (follow the two above). See BLUR_SURFACES in lib/steps-dconf.sh.
WINDOW_BLUR_STRENGTH="" POPUP_BLUR_STRENGTH="" LOCKSCREEN_BLUR_STRENGTH="" MAXIMIZED_BLUR_STRENGTH=""
WINDOW_BRIGHTNESS=""    POPUP_BRIGHTNESS=""    LOCKSCREEN_BRIGHTNESS=""    MAXIMIZED_BRIGHTNESS=""
POPUP_OPACITY=""    # empty = remembered choice, then main (follow the windows)
PANEL_HEIGHT=""     # empty = remembered choice, then the theme's 40px
ADAPTIVE_BLUR=""     # private transient writer: active | restore, never memoed
APP_TINT_COLOR=""   # empty = remembered choice, then black (#000000)
SHELL_TINT_COLOR="" # empty = remembered choice, then black (#000000)
DOCK_TINT_COLOR=""  # empty = remembered choice, then main (follow the shell tint)
PANEL_TINT_COLOR="" # empty = remembered choice, then main (clear glass)
MAXIMIZED_PANEL_TINT_COLOR="" # empty = remembered choice, then main (follow the shell tint)
MAXIMIZED_PANEL_BRIGHTNESS="" # empty = remembered choice, then 40 (60% black)
RADIUS_PRESET=""       # empty = remembered choice, then default
RADIUS_PRESET_EXPLICIT=""
RADIUS_CUSTOM=""       # eight comma-separated pixel values, in RADIUS_TOKENS order
RADIUS_CUSTOM_EXPLICIT=""
SETTINGS_ONLY=0
REFRESH_DISPLAY=0
DEPS_ONLY=0
WANT_GUI=1
WANT_WINDOW_MENU=1
TOP_BAR_ICON=""        # empty = remembered choice, then shown
GAME_MODE_BUTTON=""    # empty = remembered choice, then on
GAME_MODE_GAME_SOUND=""     # empty = leave the add-on's sound file as it is
GAME_MODE_DESKTOP_SOUND=""  # empty = leave the add-on's sound file as it is
WANT_UPDATE_CHECK=1
UPDATE_CHECK_EXPLICIT=""
UPDATE_CHANNEL=""
ASSUME_YES=0
DRY_RUN=0
FORCE=0
RESET=0
EXPLICIT_FLAGS=0
FORCE_INTERACTIVE=0

VALID_ACCENTS="blue teal green yellow orange red pink purple slate"
# system is the absence of an opinion rather than a font: it puts the three
# font keys back to whatever they held before this project first ran.
VALID_FONTS="system misans inter sf-pro"
VALID_REVERSAL="default black blue brown cyan green grey lightblue orange pink purple red"
# Hatter's nine are the accents under the same names. Yaru is its tenth and has
# no accent that reaches it, so it is only sayable as --icons hatter-yaru.
VALID_HATTER="$VALID_ACCENTS yaru"

usage() {
    cat <<EOF
${C_BLD}aura-glass${C_OFF} — a fluid frosted-glass desktop for GNOME 48-51

  ${C_BLD}usage${C_OFF}
    ./install.sh [options]

  ${C_BLD}interactive mode${C_OFF}
    Running ./install.sh with no options in an interactive terminal launches
    the step-by-step setup wizard to configure accent, blur, icons, font and
    extensions.

  ${C_BLD}options${C_OFF}
    --interactive     launch the interactive setup wizard explicitly
    --accent COLOR    accent to build around (default: $ACCENT_DEFAULT, and
                      remembered for later runs). One of: $VALID_ACCENTS
    --recommended     Core package: the foundation plus seven curated optional
                      extensions (the default)
    --full            Complete Experience: every optional piece at once — all
                      8 extra extensions, plus icons, cursors and OSD
    --extras          alias for --recommended (Core)
    --all-extras      Complete Experience extension package: all 8 optionals
    --no-extras       Minimal package: the foundation only, with no optionals
    --minimal         alias for --no-extras (Minimal)
    --extensions LIST comma-separated extension UUIDs to install instead of a
                      pack, e.g. 'tiling-assistant@leleat-on-github,restartto@tiagoporsch.github.io'.
                      Each must be one --all-extras would install. An empty list
                      is the same as --no-extras. This is what the setup
                      wizard's per-extension list sends
    --joydesk         switch on Joydesk (use a game controller on the desktop
                      and lock screen), which the packs install but leave off.
                      GNOME 51 only. Remembered for later runs
    --no-joydesk      keep Joydesk off, and switch it off if it was on
    --grain N         film grain over blurred surfaces, 0-1. Default is 0
    --no-grain        no grain at all (same as --grain 0, and the default)
    --glass-style S   the material on the glass: frosted (default, plain blur),
                      liquid (the dock's edges bend what is behind them like a
                      lens, with a light rim), vibrant (the colours behind come
                      through more saturated), tinted (toward the accent
                      colour) or smoked (darker and greyer, for white text).
                      Vibrant, tinted and smoked reach the top bar, the
                      overview and the lock screen together and leave the dock
                      frosted. Liquid reaches the dock alone, which then blurs
                      the wallpaper rather than the windows passing behind it;
                      the top bar stays the overview's blur. Frosted mode only. Remembered
                      for later runs
    --liquid-windows  liquid or vibrant behind app windows
                      too. Window blur turns static: a window blurs the
                      wallpaper, not the window under it
    --no-liquid-windows
                      app windows keep the frosted blur (the default)
    --fullscreen-blur keep the blur behind a window while it is fullscreen
    --no-fullscreen-blur
                      a fullscreen window (a video, a game) drops its blur
                      and goes opaque until it leaves fullscreen (the default)
    --maximized-blur static|dynamic
                      static (the default): a window covering its monitor blurs
                      only the wallpaper, with a blur amount and brightness of
                      its own. Lighter on the GPU. dynamic: it blurs what is
                      behind it and follows the other windows (remembered)
    --maximized-opacity P
                      how much of a maximized window's static blur shows: 0-100,
                      default 100 (remembered, per glass mode)
    --smooth-animations
                      menus, folders and notifications open faster, with no
                      stutter. No extra CPU or GPU load, but it uses a lot
                      of video memory: switch to Performance mode before
                      playing games. Fully applies at next login (remembered)
    --no-smooth-animations
                      off (the default)
    --window-animation-speed P
                      how fast windows open, close, minimize and maximize, as
                      a percentage of GNOME's own pace: 50-300, 200 twice as
                      fast, 100 the default (remembered)
    --notification-animation-speed P
                      the same, for notification banners sliding in and out
    --menu-animation-speed P
                      the same, for the top bar's menus, Quick Settings and
                      right-click menus
    --blur-strength P how far every blur reaches, as a percentage of the tuned
                      radii: 25-200, 100 is the tuned look (remembered)
    --blur-brightness P
                      how bright every blur comes out, as a percentage of the
                      tuned brightness: 50-100, 100 is the tuned look (remembered)
    --window-blur-strength P, --popup-blur-strength P,
    --lockscreen-blur-strength P, --maximized-blur-strength P
                      one surface's own blur amount, in --blur-strength's unit,
                      or main to follow it again. popup is menus, Quick
                      Settings and notifications; lockscreen the lock screen,
                      the overview and the top bar, which share one blur so
                      the bar matches the overview; maximized a window under
                      --maximized-blur static, whose main is the windows' own
                      value (remembered)
    --window-brightness P, --popup-brightness P, --lockscreen-brightness P,
    --maximized-brightness P
                      one surface's own brightness, in --blur-brightness's
                      unit, or main to follow it again (remembered)
    --panel-height PX the top bar's height in logical pixels: 24-48, 40 is the
                      theme's, 32 GNOME's own. Snapped to whole device pixels
                      at a fractional scale (remembered)
    --popup-opacity P how opaque popups, menus and notifications are, in
                      --app-transparency's unit: 70-100, or main (the default)
                      to follow the app windows (remembered)
    --app-tint-color HEX
                      the colour a translucent app window is darkened toward,
                      e.g. #101820. Default #000000 (remembered)
    --shell-tint-color HEX
                      the same, for the panel, menus and notifications.
                      Default #000000 (remembered)
    --dock-tint-color HEX
                      the overview's dock and search, in exactly this colour,
                      or main (the default) to follow the shell tint (remembered)
    --panel-tint-color HEX
                      the top bar over the desktop, in exactly this colour, or
                      main (the default) for clear glass (remembered)
    --maximized-panel-tint-color HEX
                      the top bar over a maximized window, in exactly this
                      colour, or main (the default) to follow the shell tint;
                      --maximized-panel-brightness sets how strong (remembered)
    --maximized-panel-brightness P
                      how bright the top bar is over a maximized window: 0-100,
                      0 solid black, 100 clear glass, 40 the default (remembered)
    --radius-preset P corner rounding for windows, menus, dialogs and
                      notifications. One of: $RADIUS_PRESETS (default: default,
                      and remembered for later runs)
    --radius-custom LIST
                      eight corner radii of your own, in pixels, comma separated:
                      window,menu,quick-settings,notification,dialog,popup,osd,button
                      (e.g. 30,26,33,20,20,20,12,9999). Each is bounded by what
                      the presets already cover. Overrides --radius-preset
    --icons WHICH     colloid (default), reversal or hatter, either bare to
                      follow --accent or with a colour of its own: colloid-teal,
                      reversal-purple, hatter-slate. Colloid and Hatter take
                      accent names (Hatter also has yaru), Reversal its own
                      ($VALID_REVERSAL). Or original, for whatever was set
                      before aura-glass first ran here.
                      Remembered for later runs
    --cursors WHICH   adwaita (default, ships with GNOME), aosp, mactahoe, moga, or
                      original (whatever was set before aura-glass first ran here)
    --cursor-size PX  pointer size in pixels, 16-128 (20 recommended for the
                      packs above). Left alone unless given. Remembered for
                      later runs
    --font WHICH      interface font: system (default, leaves GNOME's own font
                      alone), misans, inter or sf-pro. The three are downloaded
                      and installed into ~/.local/share/fonts if they are not
                      already present, and set as the interface, document and
                      titlebar font at whatever size those keys already carry.
                      system puts back the font from before aura-glass first ran
                      here. Remembered for later runs
    --osd             compact OSD for volume & brightness (default: on)
    --no-osd          keep stock volume and brightness popup
    --osd-device-name show the speaker or screen name on the OSD popup
    --no-osd-device-name
                      the OSD popup has no device name (the default)
    --system-icons lucide|pack
                      the small one-colour icons for sound, Wi-Fi, battery and
                      so on. lucide (the default) draws them with Lucide over
                      your icon pack. pack leaves them to the pack. Ignored with
                      --no-icons
    --osd-style capsule|tab
                      the OSD popup's design. capsule (the default) sits where
                      it always has, with a thick bar. tab slides out of the
                      top bar on one line, in the accent colour
    --osd-opacity N   volume & brightness popup opacity: 10-100% (default: 60)
    --osd-tint HEX    volume & brightness popup tint colour (default: #000000,
                      no tint: dark grey, and the accent colour on the tab)
    --no-popup-blur   keep flat translucent popups, menus and notifications, and
                      skip the blur behind them
    --no-bms-git      use Blur My Shell published build (implies --no-popup-blur)
    --app-transparency LEVEL
                      window transparency with blur: 90% (230, default), 82% (210),
                      94% (240), or custom 70%-100% (e.g. --app-transparency 90%)
    --window-opacity LEVEL
                      alias for --app-transparency (e.g. 90%, 82%, 94%, 230, 210, 240)
    --no-app-transparency keep app windows opaque
    --app-blur-allow LIST
                      comma-separated wm_class patterns to blur in GTK/GNOME mode,
                      replacing the shipped list (e.g. 'org.gnome.Nautilus,*term*').
                      Wildcards allowed. Remembered for later runs
    --app-blur-block LIST
                      comma-separated wm_class patterns to exclude in all-apps
                      mode, replacing the shipped list. Remembered for later runs
    --deps-only       install the missing command-line dependencies and stop.
                      Needs root, so it is the one step the settings window
                      hands to a terminal rather than running itself
    --progress-window show the install's progress, then a checklist of what
                      landed and a log out button, in a window beside this
                      terminal. Questions are still asked here. On by itself
                      when the setup wizard started the run
    --verify          check an existing install (stylesheets, theme, each
                      extension, icons, pointer,
                      settings app, login screen) and stop. Exits 1 if any
                      check fails
    --window-buttons WHICH
                      titlebar buttons: close (close alone) or all (minimize,
                      maximize and close). Left as the system has it unless given
    --titlebar-button-style STYLE
                      titlebar button look: minimal (default, no disc until
                      hover), adwaita (always-visible neutral disc), material
                      (solid discs, close filled red) or flat (glyph only, no
                      disc ever). Remembered for later runs
    --quick-settings-size SIZE
                      Quick Settings panel spacing: normal (default) or compact
                      (less space around and between the tiles). Remembered
                      for later runs
    --window-blur     blur behind app windows (default: on behind all apps)
    --gtk-apps-blur   blur behind GTK / GNOME applications only (Files, Settings, Terminal - low CPU)
    --all-apps-blur   blur behind all application windows (default, heavy on CPU/GPU)
    --no-window-blur  keep window blur off (opaque windows)
    --glass-mode M    frosted (blur behind windows and popups) or performance
                      (blur shaders disabled, zero GPU overhead, customizable
                      looks).
                      Remembered; each mode keeps its own opacity and tint
    --no-blur         no blur anywhere, opaque surfaces instead of translucent
                      ones, with the rest of the theme intact (best for low-end
                      GPUs or battery saver)
    --gdm             theme the GDM login screen with blurred Aura Glass style (requires sudo)
    --no-gdm          do not theme the GDM login screen (default)
    --gdm-monitors    sync primary monitor layout to GDM login screen (good for multi-monitor, requires sudo)
    --no-gdm-monitors keep default GDM monitor layout (default)
    --no-gui          skip the aura-glass-settings window (installed by default
                      where PyGObject and libadwaita are present)
    --no-window-menu  skip "Blur This App" in the window right-click menu
                      (installed by default alongside the blur itself)
    --no-top-bar-icon hide the Aura Glass icon from the top bar. Its menu is what
                      switches the adaptive profile, so that moves to
                      aura-glass-adaptive profile while it is hidden
    --top-bar-icon    bring the icon back (default)
    --game-mode-button
                      show a gamepad button in Quick Settings that logs out and
                      opens the installed gamescope session after a 5-second
                      countdown (default). It needs gamescope and a gamescope session,
                      and it is left out under GDM automatic login unless a
                      switch-to-gamescope command is in ~/.local/bin (that
                      runs instead, with GAME_MODE_CONFIRMED=1). The Helper
                      needs a full install and a new login before it can
                      show it
    --no-game-mode-button
                      leave the button out
    --game-mode-game-sound / --no-game-mode-game-sound
                      whether the game is heard while GNOME is on screen
                      (game-sound-on-gnome in the game mode add-on's sound
                      file). Needs the add-on installed; unset leaves the
                      file as it is
    --game-mode-desktop-sound / --no-game-mode-desktop-sound
                      whether GNOME apps are heard in game mode
                      (gnome-sound-in-game, same file and same rules)
    --game-mode-keep-apps
                      experimental: install the game mode add-on. Off unless
                      you choose it. GNOME stays open, with your
                      apps paused, while the game runs in gamescope. Hold View +
                      Menu (the - and + buttons) on a controller to switch.
                      CachyOS only, and it asks for sudo once (it installs a few
                      files outside your home folder). Remembered for later runs
    --no-game-mode-keep-apps
                      remove the add-on if it is installed (asks for sudo once)
    --no-update-check skip the daily check for a newer release. The check asks
                      the git remote for its tags and notifies once per release;
                      it never installs anything on its own
    --update-channel release|latest
                      what the update check follows on main: release tags
                      (default), or every commit, with a release still announced
                      as one. Remembered
    --no-icons        leave the icon theme alone, and keep leaving it alone
    --no-cursors      leave the cursor theme alone, and keep leaving it alone
    --settings-only   retune an existing install and nothing else: reapply the
                      dconf preset, the CSS and the gsettings, leaving the theme,
                      the extensions, the icons and the cursors alone. Needs no
                      network and no root. This is what aura-glass-settings runs
    --no-deps         never touch the package manager
    --force           reinstall things that are already present
    --reset           forget every remembered choice first, so the run (and
                      the wizard, with --interactive) starts from the defaults.
                      The old choices are kept in backups/reset-<time>/
    --save-look FILE  write the look (colours, glass, corners, sizes, animation
                      pace; not icons, cursors, fonts or app lists) to FILE and
                      stop. Also --save-look=FILE
    --load-look FILE  put a look from FILE on this install: a --settings-only
                      run, with its own glass mode. The file is checked whole
                      first. The look it replaces is kept for --undo-look
    --undo-look       go back to the look before the last change (run again to
                      redo). These three take no other setting flag
    -y, --yes         answer yes to every prompt (non-interactive)
    -n, --dry-run     print what would happen, change nothing
    -h, --help        this

  ${C_BLD}after installing${C_OFF}
    log out and back in, then use  aura-glass-apply  to re-apply the CSS
    after any theme update, and  ./uninstall.sh  to undo everything.
EOF
}

# A function rather than a bare loop, because it is run twice: once over this
# script's own argv, and again over whatever the graphical setup wizard settled
# on. That is what makes the window a front end for the flags rather than a
# second way to configure anything — it produces a command line, and the command
# line is parsed here by the same code that parses a hand-typed one.
parse_flags() {
    while [ $# -gt 0 ]; do
    TYPED_FLAGS+=("$1")
    case "$1" in
        --interactive)   FORCE_INTERACTIVE=1; shift ;;
        --accent)        ACCENT="${2:-}"; ACCENT_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --accent=*)      ACCENT="${1#*=}"; ACCENT_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --recommended|--extras)
                         WANT_EXTRAS=1; EXT_EXTRA=("${EXT_EXTRA_RECOMMENDED[@]}"); EXT_PACK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --all-extras)    WANT_EXTRAS=1; EXT_EXTRA=("${EXT_EXTRA_ALL[@]}"); EXT_PACK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-extras|--minimal)
                         WANT_EXTRAS=0; EXT_EXTRA=(); EXT_PACK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --extensions)    EXT_LIST="${2:-}"; EXT_LIST_EXPLICIT=1; EXT_PACK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --extensions=*)  EXT_LIST="${1#*=}"; EXT_LIST_EXPLICIT=1; EXT_PACK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --full)          WANT_EXTRAS=1; EXT_EXTRA=("${EXT_EXTRA_ALL[@]}"); EXT_PACK_EXPLICIT=1; WANT_ICONS=1; WANT_CURSORS=1
                         WANT_OSD=1; OSD_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --grain)         GRAIN="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --grain=*)       GRAIN="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --no-grain)      GRAIN=0; EXPLICIT_FLAGS=1; shift ;;
        --glass-style)   GLASS_STYLE="${2:-}"; GLASS_STYLE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --glass-style=*) GLASS_STYLE="${1#*=}"; GLASS_STYLE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --liquid-windows)    LIQUID_WINDOWS=1; LIQUID_WINDOWS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-liquid-windows) LIQUID_WINDOWS=0; LIQUID_WINDOWS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --maximized-blur)     MAXIMIZED_BLUR="${2:-}"; MAXIMIZED_BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --maximized-blur=*)   MAXIMIZED_BLUR="${1#*=}"; MAXIMIZED_BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --maximized-opacity)  MAXIMIZED_OPACITY="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --maximized-opacity=*) MAXIMIZED_OPACITY="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --fullscreen-blur)    FULLSCREEN_BLUR=1; FULLSCREEN_BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-fullscreen-blur) FULLSCREEN_BLUR=0; FULLSCREEN_BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --smooth-animations)    SMOOTH_ANIMATIONS=1; SMOOTH_ANIMATIONS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-smooth-animations) SMOOTH_ANIMATIONS=0; SMOOTH_ANIMATIONS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --window-animation-speed) WINDOW_ANIMATION_SPEED="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --window-animation-speed=*) WINDOW_ANIMATION_SPEED="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --notification-animation-speed) NOTIFICATION_ANIMATION_SPEED="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --notification-animation-speed=*) NOTIFICATION_ANIMATION_SPEED="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --menu-animation-speed) MENU_ANIMATION_SPEED="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --menu-animation-speed=*) MENU_ANIMATION_SPEED="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --blur-strength) BLUR_STRENGTH="${2:-100}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --blur-strength=*) BLUR_STRENGTH="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --adaptive-blur) ADAPTIVE_BLUR="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --adaptive-blur=*) ADAPTIVE_BLUR="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --blur-brightness) BLUR_BRIGHTNESS="${2:-100}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --blur-brightness=*) BLUR_BRIGHTNESS="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        # The top bar's own blur and brightness, retired: the bar shares the
        # overview's pipeline (dconf/core.ini, above [blur-my-shell/panel]).
        # Accepted and ignored, so an old command line or memo-era script runs.
        --panel-blur-strength|--panel-brightness) shift 2 ;;
        --panel-blur-strength=*|--panel-brightness=*) shift ;;
        --window-blur-strength|--popup-blur-strength|--lockscreen-blur-strength|--maximized-blur-strength)
            _surface="${1#--}"; _surface="${_surface%-blur-strength}"
            printf -v "$(printf '%s' "$_surface" | tr '[:lower:]' '[:upper:]')_BLUR_STRENGTH" '%s' "${2:-main}"
            EXPLICIT_FLAGS=1; shift 2 ;;
        --window-blur-strength=*|--popup-blur-strength=*|--lockscreen-blur-strength=*|--maximized-blur-strength=*)
            _surface="${1%%=*}"; _surface="${_surface#--}"; _surface="${_surface%-blur-strength}"
            printf -v "$(printf '%s' "$_surface" | tr '[:lower:]' '[:upper:]')_BLUR_STRENGTH" '%s' "${1#*=}"
            EXPLICIT_FLAGS=1; shift ;;
        --popup-brightness|--lockscreen-brightness|--maximized-brightness)
            _surface="${1#--}"; _surface="${_surface%-brightness}"
            printf -v "$(printf '%s' "$_surface" | tr '[:lower:]' '[:upper:]')_BRIGHTNESS" '%s' "${2:-main}"
            EXPLICIT_FLAGS=1; shift 2 ;;
        --popup-brightness=*|--lockscreen-brightness=*|--maximized-brightness=*)
            _surface="${1%%=*}"; _surface="${_surface#--}"; _surface="${_surface%-brightness}"
            printf -v "$(printf '%s' "$_surface" | tr '[:lower:]' '[:upper:]')_BRIGHTNESS" '%s' "${1#*=}"
            EXPLICIT_FLAGS=1; shift ;;
        --window-brightness|--app-brightness|--window-blur-brightness)
            WINDOW_BRIGHTNESS="${2:-main}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --window-brightness=*|--app-brightness=*|--window-blur-brightness=*)
            WINDOW_BRIGHTNESS="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --panel-height) PANEL_HEIGHT="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --panel-height=*) PANEL_HEIGHT="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --popup-opacity) POPUP_OPACITY="${2:-main}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --popup-opacity=*) POPUP_OPACITY="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        # Retired with Blur My Shell v76, which blurs a notification banner
        # through the popup component: the banners follow --popup-blur, and
        # their ground follows --popup-opacity. Still accepted, so a script or
        # an older settings window that passes one does not stop the run.
        --notification-opacity) warn "--notification-opacity is retired — banners follow --popup-opacity"; shift 2 ;;
        --notification-opacity=*) warn "--notification-opacity is retired — banners follow --popup-opacity"; shift ;;
        --notification-blur|--no-notification-blur)
                         warn "$1 is retired — notifications follow --popup-blur"; shift ;;
        --app-tint-color) APP_TINT_COLOR="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --app-tint-color=*) APP_TINT_COLOR="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --shell-tint-color) SHELL_TINT_COLOR="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --shell-tint-color=*) SHELL_TINT_COLOR="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --dock-tint-color) DOCK_TINT_COLOR="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --dock-tint-color=*) DOCK_TINT_COLOR="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --panel-tint-color) PANEL_TINT_COLOR="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --panel-tint-color=*) PANEL_TINT_COLOR="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --maximized-panel-tint-color) MAXIMIZED_PANEL_TINT_COLOR="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --maximized-panel-tint-color=*) MAXIMIZED_PANEL_TINT_COLOR="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --maximized-panel-brightness) MAXIMIZED_PANEL_BRIGHTNESS="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --maximized-panel-brightness=*) MAXIMIZED_PANEL_BRIGHTNESS="${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --radius-custom) RADIUS_CUSTOM="${2:-}"; RADIUS_CUSTOM_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --radius-custom=*) RADIUS_CUSTOM="${1#*=}"; RADIUS_CUSTOM_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --radius-preset) RADIUS_PRESET="${2:-}"; RADIUS_PRESET_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --radius-preset=*)
                         RADIUS_PRESET="${1#*=}"; RADIUS_PRESET_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        # Retired with the rebuild service (see remove_panel_blur_unit). Still
        # accepted, so a script or an older settings window that passes one
        # does not stop the run; there is nothing left for either to choose.
        --panel-blur-fix|--no-panel-blur-fix) shift ;;
        --cursors)       CURSORS="${2:-}"; CURSORS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --cursors=*)     CURSORS="${1#*=}"; CURSORS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --cursor-size)   CURSOR_SIZE="${2:-}"; CURSOR_SIZE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --cursor-size=*) CURSOR_SIZE="${1#*=}"; CURSOR_SIZE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --font)          FONT="${2:-}"; FONT_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --font=*)        FONT="${1#*=}"; FONT_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --icons)         ICONS="${2:-}"; ICONS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --icons=*)       ICONS="${1#*=}"; ICONS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --system-icons)  SYSTEM_ICONS="${2:-}"; SYSTEM_ICONS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --system-icons=*) SYSTEM_ICONS="${1#*=}"; SYSTEM_ICONS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --joydesk)       WANT_JOYDESK=1; JOYDESK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-joydesk)    WANT_JOYDESK=0; JOYDESK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --osd)           WANT_OSD=1; OSD_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-osd)        WANT_OSD=0; OSD_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --osd-device-name)    OSD_DEVICE_NAME=1; OSD_DEVICE_NAME_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-osd-device-name) OSD_DEVICE_NAME=0; OSD_DEVICE_NAME_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --osd-style)     OSD_STYLE="${2:-}"; OSD_STYLE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --osd-style=*)   OSD_STYLE="${1#*=}"; OSD_STYLE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --osd-opacity)   OSD_OPACITY="${2:-60}"; OSD_OPACITY_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --osd-opacity=*) OSD_OPACITY="${1#*=}"; OSD_OPACITY_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --osd-tint)      OSD_TINT="${2:-}"; OSD_TINT_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --osd-tint=*)    OSD_TINT="${1#*=}"; OSD_TINT_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --bms-git)       WANT_BMS_GIT=1; BMS_GIT_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-bms-git)    WANT_BMS_GIT=0; BMS_GIT_EXPLICIT=1; WANT_POPUP_BLUR=0
                         POPUP_BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --popup-blur)    WANT_POPUP_BLUR=1; WANT_BMS_GIT=1; BMS_GIT_EXPLICIT=1
                         POPUP_BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-popup-blur) WANT_POPUP_BLUR=0; POPUP_BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --glass-mode)    GLASS_MODE="${2:-}"; GLASS_MODE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --glass-mode=*)  GLASS_MODE="${1#*=}"; GLASS_MODE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --blur)          WANT_BLUR=1; BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --all-apps-blur|--all-app-blur)
                         WANT_WINDOW_BLUR=1; WINDOW_BLUR_EXPLICIT=1; APP_BLUR_SCOPE="all"; APP_BLUR_SCOPE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --gtk-apps-blur|--gtk-app-blur)
                         WANT_WINDOW_BLUR=1; WINDOW_BLUR_EXPLICIT=1; APP_BLUR_SCOPE="gtk"; APP_BLUR_SCOPE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --app-blur-scope)
                         APP_BLUR_SCOPE="${2:-gtk}"; APP_BLUR_SCOPE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --app-blur-scope=*)
                         APP_BLUR_SCOPE="${1#*=}"; APP_BLUR_SCOPE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --app-blur-allow) APP_BLUR_ALLOW="${2:-}"; APP_BLUR_ALLOW_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --app-blur-allow=*) APP_BLUR_ALLOW="${1#*=}"; APP_BLUR_ALLOW_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --app-blur-block) APP_BLUR_BLOCK="${2:-}"; APP_BLUR_BLOCK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --app-blur-block=*) APP_BLUR_BLOCK="${1#*=}"; APP_BLUR_BLOCK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --window-blur)   WANT_WINDOW_BLUR=1; WINDOW_BLUR_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-window-blur) WANT_WINDOW_BLUR=0; WINDOW_BLUR_EXPLICIT=1; APP_BLUR_SCOPE="none"; APP_BLUR_SCOPE_EXPLICIT=1; [ -z "$APP_TRANSPARENCY_EXPLICIT" ] && APP_TRANSPARENCY=0.95; EXPLICIT_FLAGS=1; shift ;;
        --no-blur)       WANT_BLUR=0; BLUR_EXPLICIT=1; WANT_POPUP_BLUR=0; POPUP_BLUR_EXPLICIT=1
                         WANT_WINDOW_BLUR=0; WINDOW_BLUR_EXPLICIT=1
                         EXPLICIT_FLAGS=1; shift ;;
        # Retired with gnome-rounded-blur, which Blur My Shell v76 no longer
        # loads: it rounds its blur itself. Still accepted, so a script or an
        # older settings window that passes one does not stop the run.
        --rounded-blur|--no-rounded-blur) shift ;;
        --app-transparency|--window-opacity|--window-transparency)
                         APP_TRANSPARENCY="${2:-$TOKEN_APP_TRANSPARENCY_SHIPPED}"; APP_TRANSPARENCY_EXPLICIT=1; EXPLICIT_FLAGS=1; APP_OPACITY_EXPLICIT=1; shift 2 ;;
        --app-transparency=*|--window-opacity=*|--window-transparency=*)
                         APP_TRANSPARENCY="${1#*=}"; APP_TRANSPARENCY_EXPLICIT=1; EXPLICIT_FLAGS=1; APP_OPACITY_EXPLICIT=1; shift ;;
        --no-app-transparency|--no-window-opacity|--no-window-transparency)
                         APP_TRANSPARENCY=0; APP_TRANSPARENCY_EXPLICIT=1; APP_OPACITY=255; EXPLICIT_FLAGS=1; APP_OPACITY_EXPLICIT=1; shift ;;
        --gdm)           WANT_GDM=1; GDM_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-gdm)        WANT_GDM=0; GDM_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --gdm-monitors|--sync-monitors) WANT_GDM_MONITORS=1; GDM_MONITORS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-gdm-monitors) WANT_GDM_MONITORS=0; GDM_MONITORS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        # Retired: nothing ever read the path, and aura-glass-gdm-sync rewrites
        # aura-gdm.png from the desktop wallpaper regardless. Still accepted, and
        # still implies --gdm as it always did, so a script that passes it runs
        # and gets the login screen it asked for.
        --gdm-background) warn "--gdm-background is retired — the login screen follows the desktop wallpaper"; WANT_GDM=1; GDM_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --gdm-background=*) warn "--gdm-background is retired — the login screen follows the desktop wallpaper"; WANT_GDM=1; GDM_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --gui)           WANT_GUI=1; EXPLICIT_FLAGS=1; shift ;;
        --no-gui)        WANT_GUI=0; EXPLICIT_FLAGS=1; shift ;;
        --window-menu)   WANT_WINDOW_MENU=1; WINDOW_MENU_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-window-menu) WANT_WINDOW_MENU=0; WINDOW_MENU_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --top-bar-icon)    TOP_BAR_ICON=1; EXPLICIT_FLAGS=1; shift ;;
        --no-top-bar-icon) TOP_BAR_ICON=0; EXPLICIT_FLAGS=1; shift ;;
        --game-mode-button)    GAME_MODE_BUTTON=1; EXPLICIT_FLAGS=1; shift ;;
        --no-game-mode-button) GAME_MODE_BUTTON=0; EXPLICIT_FLAGS=1; shift ;;
        --game-mode-game-sound)       GAME_MODE_GAME_SOUND=on; EXPLICIT_FLAGS=1; shift ;;
        --no-game-mode-game-sound)    GAME_MODE_GAME_SOUND=off; EXPLICIT_FLAGS=1; shift ;;
        --game-mode-desktop-sound)    GAME_MODE_DESKTOP_SOUND=on; EXPLICIT_FLAGS=1; shift ;;
        --no-game-mode-desktop-sound) GAME_MODE_DESKTOP_SOUND=off; EXPLICIT_FLAGS=1; shift ;;
        --game-mode-keep-apps)    WANT_GAME_MODE_KEEP_APPS=1; GAME_MODE_KEEP_APPS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-game-mode-keep-apps) WANT_GAME_MODE_KEEP_APPS=0; GAME_MODE_KEEP_APPS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --update-check)  WANT_UPDATE_CHECK=1; UPDATE_CHECK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --no-update-check) WANT_UPDATE_CHECK=0; UPDATE_CHECK_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --update-channel)
            case "${2:-}" in
                release|latest) UPDATE_CHANNEL="$2" ;;
                *) die "--update-channel takes release or latest" ;;
            esac
            EXPLICIT_FLAGS=1; shift 2 ;;
        --no-icons)      WANT_ICONS=0; EXPLICIT_FLAGS=1; shift ;;
        --no-cursors)    WANT_CURSORS=0; EXPLICIT_FLAGS=1; shift ;;
        --no-wm-buttons|--wm-buttons) # Deprecated, and a no-op. --window-buttons
                         # replaces both: these two never said which layout they
                         # meant, so there was nothing to keep them doing.
                         EXPLICIT_FLAGS=1; shift ;;
        --window-buttons) WINDOW_BUTTONS="${2:-}"; WINDOW_BUTTONS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --window-buttons=*) WINDOW_BUTTONS="${1#*=}"; WINDOW_BUTTONS_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --titlebar-button-style) TITLEBUTTON_STYLE="${2:-}"; TITLEBUTTON_STYLE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --titlebar-button-style=*) TITLEBUTTON_STYLE="${1#*=}"; TITLEBUTTON_STYLE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --quick-settings-size) QUICK_SETTINGS_SIZE="${2:-}"; QUICK_SETTINGS_SIZE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift 2 ;;
        --quick-settings-size=*) QUICK_SETTINGS_SIZE="${1#*=}"; QUICK_SETTINGS_SIZE_EXPLICIT=1; EXPLICIT_FLAGS=1; shift ;;
        --save-look|--load-look)
                         [ $# -ge 2 ] || die "$1 needs a file name"
                         look_flag "$1" "$2"; EXPLICIT_FLAGS=1; shift 2 ;;
        --save-look=*|--load-look=*)
                         look_flag "${1%%=*}" "${1#*=}"; EXPLICIT_FLAGS=1; shift ;;
        --undo-look)     look_flag "$1"; EXPLICIT_FLAGS=1; shift ;;
        --settings-only) SETTINGS_ONLY=1; WANT_DEPS=0; EXPLICIT_FLAGS=1; shift ;;
        --refresh-display) REFRESH_DISPLAY=1; EXPLICIT_FLAGS=1; shift ;;
        --incremental)   INCREMENTAL=1; EXPLICIT_FLAGS=1; shift ;;
        --update)        UPDATE_ONLY=1; EXPLICIT_FLAGS=1; shift ;;
        --plan-json)     PLAN_JSON=1; EXPLICIT_FLAGS=1; shift ;;
        --deps-only)     DEPS_ONLY=1; EXPLICIT_FLAGS=1; shift ;;
        --progress-window) PROGRESS_WINDOW=1; shift ;;
        --verify)        VERIFY_ONLY=1; WANT_DEPS=0; EXPLICIT_FLAGS=1; shift ;;
        # The progress window's "Check again", so the results land in the
        # events file it is already reading. Not in --help: nothing else needs it.
        --progress-dir)  VERIFY_DIR="${2:-}"; EXPLICIT_FLAGS=1; shift 2 ;;
        --no-deps)       WANT_DEPS=0; EXPLICIT_FLAGS=1; shift ;;
        --force)         FORCE=1; EXPLICIT_FLAGS=1; shift ;;
        --reset)         RESET=1; EXPLICIT_FLAGS=1; shift ;;
        -y|--yes)        ASSUME_YES=1; EXPLICIT_FLAGS=1; shift ;;
        -n|--dry-run)    DRY_RUN=1; EXPLICIT_FLAGS=1; shift ;;
        -h|--help)       usage; exit 0 ;;
        *)               usage; die "unknown option: $1" ;;
    esac
    done
}

parse_flags "$@"
look_check_flags

# Run through sudo, everything in the home folder would end up owned by root
# (or land in /root, with no session bus for gsettings), and later runs as the
# desktop user would fail on it. The installer asks for sudo itself, for the
# few parts that need it. A dry run writes nothing, so it is allowed.
if [ "${EUID:-$(id -u)}" = 0 ] && [ "$DRY_RUN" != 1 ] && [ "${AURA_GLASS_ALLOW_ROOT:-0}" != 1 ]; then
    die "do not run the installer as root: run it as the desktop user (it asks for sudo itself)"
fi

# Before the first $CONF_DIR read below, and so before the accent, the packs,
# the font, the transparency and the glass mode are all resolved from it. An
# install made under the old name keeps its settings somewhere else entirely,
# and reading the new path first would answer every one of those from defaults.
# This is also the earliest point at which DRY_RUN is known. The solid-era
# migration goes straight after, for the same reason: it rewrites the glass-mode
# memo that the resolution below reads.
migrate_legacy_names
migrate_solid_era
# The look as it stands, before --reset or a load changes it: what Undo goes back to.
look_snapshot_begin
# After the migrations, which may rewrite memos this then moves aside, and
# before anything below reads one.
reset_remembered_choices
# --save-look ends here; --load-look and --undo-look replace the look memos and
# carry on as the --settings-only run they imply.
look_handle

# Resolve remembered accent or default
if [ -z "$ACCENT" ] && [ -r "$CONF_DIR/accent" ]; then
    ACCENT="$(cat "$CONF_DIR/accent" 2>/dev/null || true)"
fi
ACCENT="${ACCENT:-$ACCENT_DEFAULT}"

# Interactive setup wizard when running without flags in an interactive terminal.
#
# There are two of them and they ask the same questions: gui/aura_glass_setup_
# wizard.py in a window, and the text one below when no window is available. The
# window is tried first and falls back here for any reason at all — no display,
# no PyGObject, a declined package install, a crash — so an install is never
# blocked on a toolkit. Cancelling is the one answer that stops it, because that
# is a person saying no rather than a machine being unable to ask.
#
#   ┌─ PARITY ────────────────────────────────────────────────────────────────┐
#   │ Any question added below must also be added to the window, and any       │
#   │ question added to the window must also be added below. They are two      │
#   │ front ends for one flag surface; a question in only one of them is a     │
#   │ setting that half the users on half the machines are never offered.      │
#   └──────────────────────────────────────────────────────────────────────────┘
WIZARD_RC=3          # 3 = never attempted, so the text wizard below stays out
if { [ "$EXPLICIT_FLAGS" = 0 ] || [ "$FORCE_INTERACTIVE" = 1 ]; } && [ "$ASSUME_YES" = 0 ] && [ -t 0 ]; then
    WIZARD_RC=0
    run_setup_wizard || WIZARD_RC=$?
    case "$WIZARD_RC" in
        0)
            parse_flags "${WIZARD_ARGS[@]}"
            ASSUME_YES=1
            FROM_GUI_WIZARD=1
            ;;
        1) restore_reset_choices; printf '\n  Installation cancelled.\n\n'; exit 0 ;;
    esac
fi

# The same questions, asked here, when nothing could ask them in a window.
if [ "$WIZARD_RC" = 2 ]; then
    cat <<EOF

${C_BLD}┌─────────────────────────────────────────────────────────────┐${C_OFF}
${C_BLD}│  aura-glass — Fluid Frosted Glass Desktop for GNOME 48-51   │${C_OFF}
${C_BLD}└─────────────────────────────────────────────────────────────┘${C_OFF}

EOF

    # 0. Quick Start
    #
    #   ┌─ PARITY ────────────────────────────────────────────────────────────┐
    #   │ This choice's twin is the "Complete Experience" / "Customize" pair  │
    #   │ the GUI wizard's welcome page (gui/aura_glass_setup_wizard.py,       │
    #   │ page_welcome and Answers.best). Both mean: the recommended look,     │
    #   │ every extension, and the login screen themed with monitor sync where │
    #   │ it would fix something. A change to what "best" means belongs in     │
    #   │ both places.                                                         │
    #   └───────────────────────────────────────────────────────────────────────┘
    printf '%sStep 0: Quick Start%s\n' "$C_BLD" "$C_OFF"
    printf '  %s[1]%s Complete Experience %s[Default — recommended look, every extension, login screen themed]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  %s[2]%s Customize %s[Answer each question below]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  Choice [1-2, default 1]: '
    read -r ans_quick || ans_quick="1"
    case "$ans_quick" in
        2|customize)
            WANT_QUICK_START=0
            printf '\n'
            ;;
        *)
            WANT_QUICK_START=1
            # The recommended pair, Reversal and Moga, stated explicitly the way
            # the GUI wizard's Answers() defaults do. install.sh's own flagless
            # default stays Colloid and Adwaita (ICONS/CURSORS below) on
            # purpose: a bare ./install.sh in a script should not start
            # fetching packs it never asked for (KI-05).
            ICONS="reversal"
            WANT_ICONS=1
            CURSORS="moga"
            WANT_CURSORS=1
            WANT_OSD=1
            # Every extension: the same array --all-extras and the GUI
            # wizard's "Complete Experience" preset button both build.
            WANT_EXTRAS=1
            EXT_EXTRA=("${EXT_EXTRA_ALL[@]}")
            gdm_note=""
            if have gdm || have gdm3 || [ -e /usr/sbin/gdm3 ]; then
                WANT_GDM=1
                if multi_monitor_detected; then
                    WANT_GDM_MONITORS=1
                    gdm_note=", login screen themed with monitor sync"
                else
                    WANT_GDM_MONITORS=0
                    gdm_note=", login screen themed"
                fi
            fi
            # The window's Complete Experience states every answer
            # (Answers.best: frosted, all apps, 90%, popup blur, the pointer
            # size this display calls for), so a re-run on a machine that
            # remembers something else lands on the same look from either
            # wizard. These are the same answers Steps 1-2 and 3 below default
            # to.
            GLASS_MODE="frosted"
            GLASS_MODE_EXPLICIT=1
            WANT_BLUR=1
            WANT_POPUP_BLUR=1
            POPUP_BLUR_EXPLICIT=1
            WANT_WINDOW_BLUR=1
            WINDOW_BLUR_EXPLICIT=1
            APP_BLUR_SCOPE="all"
            APP_BLUR_SCOPE_EXPLICIT=1
            APP_TRANSPARENCY=0.90
            APP_OPACITY=230
            APP_TRANSPARENCY_EXPLICIT=1
            APP_OPACITY_EXPLICIT=1
            CURSOR_SIZE="$(recommended_cursor_size)"
            CURSOR_SIZE_EXPLICIT=1
            printf '  %s✓%s Complete Experience selected — recommended look, every extension%s\n\n' \
                "$C_GRN" "$C_OFF" "$gdm_note"
            ;;
    esac

    if [ "${WANT_QUICK_START:-0}" = 0 ]; then
    # 1. Accent Color
    printf '%sStep 1: Choose Accent Color%s\n' "$C_BLD" "$C_OFF"
    printf '  Current default / remembered: %s%s%s\n' "$C_GRN" "$ACCENT" "$C_OFF"
    printf '  Available: [1] purple  [2] blue   [3] teal    [4] green   [5] yellow\n'
    printf '             [6] orange  [7] red    [8] pink    [9] slate\n'
    printf '  Select accent [1-9 or name, default: %s]: ' "$ACCENT"
    read -r ans_accent || ans_accent=""
    # ASCII lowercasing: bash's ${x,,} follows LC_CTYPE, and under tr_TR it
    # turns the I of PINK into a dotless ı, so the name matched nothing.
    ans_accent="$(printf '%s' "$ans_accent" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
    case "$ans_accent" in
        1|purple) ACCENT="purple" ;;
        2|blue)   ACCENT="blue" ;;
        3|teal)   ACCENT="teal" ;;
        4|green)  ACCENT="green" ;;
        5|yellow) ACCENT="yellow" ;;
        6|orange) ACCENT="orange" ;;
        7|red)    ACCENT="red" ;;
        8|pink)   ACCENT="pink" ;;
        9|slate)  ACCENT="slate" ;;
        "")       ;; # Keep default
        *)
            if [[ " $VALID_ACCENTS " =~ [[:space:]]${ans_accent}[[:space:]] ]]; then
                ACCENT="$ans_accent"
            else
                warn "Unknown accent '$ans_accent' — using $ACCENT"
            fi
            ;;
    esac
    printf '  %s✓%s Accent set to %s%s%s\n\n' "$C_GRN" "$C_OFF" "$C_BLD" "$ACCENT" "$C_OFF"

    # 2. Window Glass. The same two questions as the GTK wizard's page_glass.
    # Every wizard install is frosted, popups and notifications blurred with
    # it: Performance is not a question here because it is not an install
    # choice. Nothing it needs is fetched, so the settings window's mode switch
    # reaches it from any install, and that is where it is offered.
    printf '%sStep 2: Window Glass%s\n' "$C_BLD" "$C_OFF"
    GLASS_MODE="frosted"
    GLASS_MODE_EXPLICIT=1
    WANT_BLUR=1
    WANT_POPUP_BLUR=1
    POPUP_BLUR_EXPLICIT=1
    WANT_WINDOW_BLUR=1
    WINDOW_BLUR_EXPLICIT=1
    printf '  Blur behind app windows:\n'
    printf '    %s[1]%s Every app window %s[Default — browsers, Electron apps and the rest; heavy on the CPU and GPU]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[2]%s GTK and GNOME apps %s[Files, Settings, Console and the rest; light on the CPU]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  Choice [1-2, default: 1]: '
    read -r ans_scope || ans_scope="1"
    APP_BLUR_SCOPE_EXPLICIT=1
    case "$ans_scope" in
        2|gtk|gnome)
            APP_BLUR_SCOPE="gtk"
            printf '  %s✓%s Window blur enabled for GTK and GNOME apps\n' "$C_GRN" "$C_OFF"
            ;;
        *)
            APP_BLUR_SCOPE="all"
            printf '  %s✓%s Window blur enabled for every app window\n' "$C_GRN" "$C_OFF"
            ;;
    esac

    # The settings window's Opacity bar in a list: its three marks (82 deep,
    # 90 balanced, 95 subtle, TRANSPARENCY_MARKS) by number, and anywhere on its
    # 70-100 range by typing it. A typed level goes through the same
    # normalisation as --app-transparency further down, snapping included, so
    # APP_OPACITY is left empty for that to work out.
    printf '\n  Window Opacity %s[lower is more see-through, 70%% is the lowest]%s:\n' "$C_DIM" "$C_OFF"
    printf '    %s[1]%s 90%% balanced %s[Default]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[2]%s 82%% deep %s[More of the wallpaper]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[3]%s 95%% subtle %s[The easiest to read text on]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  Choice [1-3, or a level from 70 to 100, default: 1 (90%%)]: '
    read -r ans_trans || ans_trans="1"
    ans_trans="${ans_trans%\%}"
    case "$ans_trans" in
        2)
            APP_TRANSPARENCY=0.82
            APP_OPACITY=210
            ;;
        3)
            APP_TRANSPARENCY=0.95
            APP_OPACITY=242
            ;;
        7[0-9]|8[0-9]|9[0-9]|100)
            APP_TRANSPARENCY="$ans_trans"
            APP_OPACITY=""
            ;;
        *)
            case "$ans_trans" in
                ""|1) ;;
                *) warn "Unknown opacity '$ans_trans' — using 90%" ;;
            esac
            APP_TRANSPARENCY=0.90
            APP_OPACITY=230
            ;;
    esac
    # An answer, the same as the window wizard's --app-transparency flag: left
    # unmarked, load_glass_mode_memos would replace it with the drawer's level.
    APP_TRANSPARENCY_EXPLICIT=1
    APP_OPACITY_EXPLICIT=1
    printf '  %s✓%s Window opacity set to %s%%\n\n' "$C_GRN" "$C_OFF" \
        "$(case "$ans_trans" in 2) printf 82 ;; 3) printf 95 ;; 7[0-9]|8[0-9]|9[0-9]|100) printf '%s' "$ans_trans" ;; *) printf 90 ;; esac)"

    # 3. Icons & Cursors
    printf '%sStep 3: Icons, Cursors & Font%s\n' "$C_BLD" "$C_OFF"
    printf '  Icon Theme:\n'
    # Same options, order and recommendation as the GTK wizard's page_icons.
    printf '    %s[1]%s Reversal %s[Recommended — round, flatter, a colour of its own]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[2]%s Hatter %s[Rounded squares, matches accent (%s)]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$ACCENT" "$C_OFF"
    printf '    %s[3]%s Colloid %s[Matches accent (%s)]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$ACCENT" "$C_OFF"
    printf '    %s[4]%s Default %s[Your current icon theme, left alone]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  Choice [1-4, default 1]: '
    read -r ans_icon || ans_icon="1"
    case "$ans_icon" in
        3|colloid)
            ICONS="colloid"
            WANT_ICONS=1
            printf '  %s✓%s Colloid icon theme selected\n' "$C_GRN" "$C_OFF"
            ;;
        2|hatter)
            # Bare for the same reason as Reversal below, though Hatter is the
            # easy case: it has a variant for all nine accents under the
            # accents' own names.
            ICONS="hatter"
            WANT_ICONS=1
            printf '  %s✓%s Hatter icon theme selected (%s)\n' "$C_GRN" "$C_OFF" "$ACCENT"
            ;;
        4|default|keep|none)
            WANT_ICONS=0
            printf '  %s✓%s Icons left alone — nothing here writes the icon theme\n' "$C_GRN" "$C_OFF"
            ;;
        *)
            # Bare, so accent_to_reversal picks a colour Reversal actually ships.
            # "reversal-$ACCENT" was three broken answers out of nine here.
            ICONS="reversal"
            WANT_ICONS=1
            printf '  %s✓%s Reversal icon theme selected (%s)\n' "$C_GRN" "$C_OFF" "$ACCENT"
            ;;
    esac

    # Same options, order, recommendation and pre-fill as the GTK wizard's
    # page_icons. Not asked of a theme left alone: --no-icons ignores the answer.
    if [ "$WANT_ICONS" = 1 ]; then
        SYSTEM_ICONS=lucide
        system_icons_default=1
        if [ "$(cat "$CONF_DIR/system-icons" 2>/dev/null || true)" = pack ]; then
            SYSTEM_ICONS=pack
            system_icons_default=2
        fi
        printf '  System Icons:\n'
        printf '    %s[1]%s Lucide %s[Thin modern icons for sound, Wi-Fi, battery and more. Recommended]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
        printf '    %s[2]%s From the icon pack %s[Whatever the pack above draws]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
        printf '  Choice [1-2, default %s]: ' "$system_icons_default"
        read -r ans_system_icons || ans_system_icons=""
        case "$ans_system_icons" in
            1) SYSTEM_ICONS=lucide ;;
            2) SYSTEM_ICONS=pack ;;
        esac
        SYSTEM_ICONS_EXPLICIT=1
    fi

    printf '  Cursor Theme:\n'
    # Same options, order and recommendation as the GTK wizard's page_cursors.
    printf '    %s[1]%s Aura Moga Neon %s[Recommended — accent-matched neon pointers]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[2]%s AOSP %s[Android pointers, scalable with a soft shadow]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[3]%s MacTahoe %s[macOS Tahoe style pointers]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[4]%s Default %s[Your current cursor theme, left alone]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  Choice [1-4, default 1]: '
    read -r ans_cursor || ans_cursor="1"
    case "$ans_cursor" in
        2|aosp)
            CURSORS="aosp"
            WANT_CURSORS=1
            printf '  %s✓%s AOSP cursors selected\n\n' "$C_GRN" "$C_OFF"
            ;;
        3|mactahoe)
            CURSORS="mactahoe"
            WANT_CURSORS=1
            printf '  %s✓%s MacTahoe cursors selected\n\n' "$C_GRN" "$C_OFF"
            ;;
        4|default|keep|none)
            WANT_CURSORS=0
            printf '  %s✓%s Pointer left alone — nothing here writes the cursor theme\n\n' "$C_GRN" "$C_OFF"
            ;;
        *)
            CURSORS="moga"
            WANT_CURSORS=1
            printf '  %s✓%s Aura Moga Neon cursors selected (%s)\n' "$C_GRN" "$C_OFF" "$ACCENT"
            ;;
    esac

    # Independent of the theme choice above — a --no-cursors "leave my pointer
    # alone" and a chosen size are not in conflict, since they are two
    # different gsettings keys. Same rows as the GTK wizard's page_cursors, and
    # the same one recommended: whichever recommended_cursor_size says this
    # display calls for, which is also what Enter takes.
    rec_size="$(recommended_cursor_size)"
    case "$rec_size" in
        24) rec_choice=1 ;;
        48) rec_choice=3 ;;
        *)  rec_choice=2 ;;
    esac
    printf '  Cursor Size:\n'
    size_choice=0
    for size_row in "24:1080p displays" "32:1440p displays" "48:4K displays" "64:Extra large"; do
        size_choice=$((size_choice + 1))
        size_note="${size_row#*:}"
        [ "${size_row%%:*}" = "$rec_size" ] && size_note="Recommended for this display — $size_note"
        printf '    %s[%d]%s %spx %s[%s]%s\n' "$C_BLD" "$size_choice" "$C_OFF" "${size_row%%:*}" "$C_DIM" "$size_note" "$C_OFF"
    done
    printf '    %s[5]%s Default %s[Your current size, left alone]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  Choice [1-5, default %d]: ' "$rec_choice"
    read -r ans_cursor_size || ans_cursor_size="$rec_choice"
    case "$ans_cursor_size" in
        1|24) CURSOR_SIZE="24" ;;
        2|32) CURSOR_SIZE="32" ;;
        3|48) CURSOR_SIZE="48" ;;
        4|64) CURSOR_SIZE="64" ;;
        5|default|keep|none) CURSOR_SIZE="" ;;
        *)    CURSOR_SIZE="$rec_size" ;;
    esac
    if [ -n "$CURSOR_SIZE" ]; then
        printf '  %s✓%s %spx selected\n\n' "$C_GRN" "$C_OFF" "$CURSOR_SIZE"
    else
        printf '  %s✓%s Pointer size left alone — nothing here writes cursor-size\n\n' "$C_GRN" "$C_OFF"
    fi

    # The twin of the setup window's font rows. Three fonts and the way out of
    # them; each of the three is downloaded here and now if it is not already
    # on the machine, which is why the sizes are on the screen.
    printf '  Interface Font:\n'
    printf '    %s[1]%s System default %s[Default — whatever GNOME is using, left alone]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[2]%s MiSans %s[Xiaomi’s interface font, Latin + Arabic — 7M download]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[3]%s Inter %s[The screen-first grotesque — 34M download]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[4]%s San Francisco %s[Apple’s SF Pro, from a mirror — 49M download]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  Choice [1-4, default 1]: '
    read -r ans_font || ans_font="1"
    case "$ans_font" in
        2|misans)          FONT="misans" ;;
        3|inter)           FONT="inter" ;;
        4|sf-pro|sf|apple) FONT="sf-pro" ;;
        *)                 FONT="system" ;;
    esac
    FONT_EXPLICIT=1
    if [ "$FONT" = system ]; then
        printf '  %s✓%s Font left alone — nothing here writes the interface font\n\n' "$C_GRN" "$C_OFF"
    else
        printf '  %s✓%s %s selected\n\n' "$C_GRN" "$C_OFF" "$(font_family)"
    fi

    # 4. Extensions
    printf '%sStep 4: Shell Extensions%s\n' "$C_BLD" "$C_OFF"
    printf '  %sFoundation:%s User Themes, Blur My Shell\n' "$C_BLD" "$C_OFF"
    printf '  Install Custom OSD? (compact popup for volume & brightness) %s[Y/n]%s: ' "$C_DIM" "$C_OFF"
    read -r ans_osd || ans_osd="y"
    case "${ans_osd,,}" in
        n|no) WANT_OSD=0; printf '  %s✓%s Keeping stock GNOME OSD\n' "$C_GRN" "$C_OFF" ;;
        *)    WANT_OSD=1; printf '  %s✓%s Custom OSD popup enabled\n' "$C_GRN" "$C_OFF" ;;
    esac
    # Same question and pre-fill as the GTK wizard's page_extensions.
    if [ "$WANT_OSD" = 1 ]; then
        OSD_DEVICE_NAME=0
        osd_name_hint='[y/N]'
        if [ "$(cat "$CONF_DIR/osd-device-name" 2>/dev/null || true)" = 1 ]; then
            OSD_DEVICE_NAME=1
            osd_name_hint='[Y/n]'
        fi
        printf '  Show the device name on the popup? (the speaker or screen it changes) %s%s%s: ' "$C_DIM" "$osd_name_hint" "$C_OFF"
        read -r ans_osd_name || ans_osd_name=""
        case "${ans_osd_name,,}" in
            y|yes) OSD_DEVICE_NAME=1 ;;
            n|no)  OSD_DEVICE_NAME=0 ;;
        esac
        OSD_DEVICE_NAME_EXPLICIT=1

        # Same options, order, recommendation and pre-fill as the GTK wizard's
        # page_extensions.
        OSD_STYLE=capsule
        osd_style_default=1
        if [ "$(cat "$CONF_DIR/osd-style" 2>/dev/null || true)" = tab ]; then
            OSD_STYLE=tab
            osd_style_default=2
        fi
        printf '  OSD design:\n'
        printf '    1) Capsule %s(recommended)%s - a thick bar, where the popup has always been\n' "$C_DIM" "$C_OFF"
        printf '    2) Top bar tab - hangs from the top bar, everything on one line\n'
        printf '  Choose %s[%s]%s: ' "$C_DIM" "$osd_style_default" "$C_OFF"
        read -r ans_osd_style || ans_osd_style=""
        case "$ans_osd_style" in
            1) OSD_STYLE=capsule ;;
            2) OSD_STYLE=tab ;;
        esac
        OSD_STYLE_EXPLICIT=1
    fi

    # Same options, order and recommendation as the GTK wizard's page_extensions:
    # the whole optional set, or none of it. The window has no middle tier and
    # no per-extension list, so neither does this.
    printf '\n  Extension Package:\n'
    printf '    %s[1]%s Full Experience %s[Recommended — foundation plus all optional extensions (tray icons, tiling, effects, clipboard)]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '    %s[2]%s Minimal %s[Foundation only (blur, panel & user themes) — no optional extensions]%s\n' "$C_BLD" "$C_OFF" "$C_DIM" "$C_OFF"
    printf '  Choice [1-2, default 1]: '
    read -r ans_pkg || ans_pkg="1"
    case "$ans_pkg" in
        2|minimal|none)
            WANT_EXTRAS=0
            EXT_EXTRA=()
            printf '  %s✓%s Minimal selected — foundation only\n\n' "$C_GRN" "$C_OFF"
            ;;
        *)
            WANT_EXTRAS=1
            EXT_EXTRA=("${EXT_EXTRA_ALL[@]}")
            printf '  %s✓%s Full Experience selected (%d optional extensions)\n\n' "$C_GRN" "$C_OFF" "${#EXT_EXTRA[@]}"
            ;;
    esac

    # Same question, wording and default as the GTK wizard's Joydesk switch on
    # page_extensions: asked only where the answer can matter, a pack that
    # includes it on GNOME 51 (its metadata supports nothing else). Pre-filled
    # from the memo the way the device-name question is, so Enter keeps what
    # was chosen last time.
    case " ${EXT_EXTRA[*]} " in
        *" $JOYDESK_UUID "*)
            if [ "$(gnome_major 2>/dev/null || echo 0)" = 51 ]; then
                WANT_JOYDESK=0
                joydesk_hint='[y/N]'
                if [ "$(cat "$CONF_DIR/joydesk" 2>/dev/null || true)" = 1 ]; then
                    WANT_JOYDESK=1
                    joydesk_hint='[Y/n]'
                fi
                printf '  Use a game controller on the desktop (Joydesk)? %s%s%s: ' "$C_DIM" "$joydesk_hint" "$C_OFF"
                read -r ans_joydesk || ans_joydesk=""
                case "${ans_joydesk,,}" in
                    y|yes) WANT_JOYDESK=1 ;;
                    n|no)  WANT_JOYDESK=0 ;;
                esac
                JOYDESK_EXPLICIT=1
                printf '\n'
            fi
            ;;
    esac

    # 5. GDM Login Screen Theme
    if have gdm || have gdm3 || [ -e /usr/sbin/gdm3 ]; then
        printf '%sStep 5: GDM Login Screen Theme%s\n' "$C_BLD" "$C_OFF"
        printf '  Theme GDM login screen with Aura Glass (dynamic desktop wallpaper sync, requires sudo)? [Y/n]: '
        read -r ans_gdm || ans_gdm="y"
        case "${ans_gdm,,}" in
            n|no)
                WANT_GDM=0
                printf '  %s-%s GDM login screen left at stock\n\n' "$C_DIM" "$C_OFF"
                ;;
            *)
                WANT_GDM=1
                printf '  %s✓%s GDM login screen theme will be installed (with live wallpaper sync)\n\n' "$C_GRN" "$C_OFF"
                ;;
        esac

        # 6. GDM Primary Monitor Sync
        printf '%sStep 6: GDM Primary Monitor Sync%s\n' "$C_BLD" "$C_OFF"
        printf '  Sync primary monitor to GDM login screen (good for multi-monitor / external displays, requires sudo)? [Y/n]: '
        read -r ans_mon || ans_mon="y"
        case "${ans_mon,,}" in
            n|no)
                WANT_GDM_MONITORS=0
                printf '  %s-%s GDM monitor layout left at system default\n\n' "$C_DIM" "$C_OFF"
                ;;
            *)
                WANT_GDM_MONITORS=1
                printf '  %s✓%s Primary monitor layout will be synced to GDM\n\n' "$C_GRN" "$C_OFF"
                ;;
        esac
    fi
    fi

    # 7. Summary & Confirmation
    win_desc="GTK and GNOME apps (light on the CPU)"
    [ "$APP_BLUR_SCOPE" = "all" ] && win_desc="Every app window (heavy on the CPU and GPU)"
    icon_desc="Colloid ($ACCENT)"
    [ "$WANT_ICONS" = 0 ] && icon_desc="Default (left alone)"
    [ -n "$ICONS" ] && [ "$ICONS" != colloid ] && icon_desc="$ICONS"
    [ "$WANT_ICONS" = 0 ] || icon_desc="$icon_desc, $(system_icons_choice) system icons"
    cursor_desc="$CURSORS"
    [ "$CURSORS" = moga ] && cursor_desc="Aura Moga Neon ($ACCENT)"
    [ "$WANT_CURSORS" = 0 ] && cursor_desc="Default (left alone)"
    cursor_size_desc="${CURSOR_SIZE}px"
    [ -n "$CURSOR_SIZE" ] || cursor_size_desc="Default (left alone)"
    font_desc="$(font_family)"
    [ -n "$font_desc" ] || font_desc="System default (left alone)"
    osd_desc="Capsule"
    [ "${OSD_STYLE:-$(cat "$CONF_DIR/osd-style" 2>/dev/null || true)}" = tab ] && osd_desc="Top bar tab"
    [ "$WANT_OSD" = 0 ] && osd_desc="Stock GNOME"
    gdm_desc="Stock (Untouched)"
    [ "$WANT_GDM" = 1 ] && gdm_desc="Aura Glass (syncs desktop wallpaper)"
    mon_desc="System default"
    [ "$WANT_GDM_MONITORS" = 1 ] && mon_desc="Synced from ~/.config/monitors.xml (multi-monitor fix)"

    trans_desc="Opaque"
    if [ -n "${APP_TRANSPARENCY:-}" ] && [ "$APP_TRANSPARENCY" != 0 ] && [ "$APP_TRANSPARENCY" != "0.0" ]; then
        pct="$(python3 -c "
v = '$APP_TRANSPARENCY'.rstrip('%')
f = float(v)
if f > 1.0: f = f / 100.0 if f <= 100 else f / 255.0
print(round(f * 100))
" 2>/dev/null || echo "$APP_TRANSPARENCY")"
        trans_desc="${pct}%"
    fi

    cat <<EOF
${C_BLD}================ Configuration Summary ================${C_OFF}
  ${C_BLD}Accent Color:${C_OFF}        $ACCENT
  ${C_BLD}Glass:${C_OFF}               Frosted (Performance stays a switch away in Settings)
  ${C_BLD}Window Blur:${C_OFF}         $win_desc
  ${C_BLD}Window Opacity:${C_OFF}      $trans_desc
  ${C_BLD}Icon Theme:${C_OFF}          $icon_desc
  ${C_BLD}Cursor Theme:${C_OFF}        $cursor_desc
  ${C_BLD}Cursor Size:${C_OFF}         $cursor_size_desc
  ${C_BLD}Interface Font:${C_OFF}      $font_desc
  ${C_BLD}Custom OSD:${C_OFF}          $osd_desc
  ${C_BLD}GDM Login Theme:${C_OFF}     $gdm_desc
  ${C_BLD}GDM Monitor Sync:${C_OFF}    $mon_desc
  ${C_BLD}Window Controls:${C_OFF}     Kept at system default
  ${C_BLD}Optional Extensions:${C_OFF} ${#EXT_EXTRA[@]} selected
${C_BLD}=======================================================${C_OFF}

EOF
    if ! confirm "Proceed with installation?" 1; then
        restore_reset_choices
        printf '\n  Installation cancelled.\n\n'
        exit 0
    fi
fi

# A wizard that ran has asked about the pack and the OSD, so its answer stands
# even when it sent no flag for it (the window's default pack is "no flag").
if [ "$WIZARD_RC" = 0 ] || [ "$WIZARD_RC" = 2 ]; then
    EXT_PACK_EXPLICIT=1
    OSD_EXPLICIT=1
fi

# Choices that no wizard re-asks on an update or a full reinstall (--gui,
# --force --gui --yes): a typed flag has already filled the variable and its
# *_EXPLICIT marker, so the memo is only read when the run was given neither.

if [ -z "$EXT_PACK_EXPLICIT" ] && [ -r "$CONF_DIR/extension-pack" ]; then
    # Unknown UUIDs are dropped, not fatal: a pack remembered by an older
    # release may name an extension the catalogue has since retired.
    EXT_EXTRA=()
    while IFS= read -r ext_uuid; do
        case " ${EXT_EXTRA_ALL[*]} " in
            *" $ext_uuid "*) [ -n "$ext_uuid" ] && EXT_EXTRA+=("$ext_uuid") ;;
        esac
    done < <(tr ',' '\n' < "$CONF_DIR/extension-pack" 2>/dev/null || true)
    # Recommended extensions the pack was never offered (see
    # EXT_EXTRA_ADDED_LATER) join it, so an update installs them. A Minimal
    # pack stays Minimal.
    if [ "${#EXT_EXTRA[@]}" -gt 0 ]; then
        if [ -r "$CONF_DIR/extension-catalog" ]; then
            ext_seen=" $(tr ',' ' ' < "$CONF_DIR/extension-catalog") "
        else
            ext_seen=" ${EXT_EXTRA_ALL[*]} "
            for ext_uuid in "${EXT_EXTRA_ADDED_LATER[@]}"; do
                ext_seen="${ext_seen/ $ext_uuid / }"
            done
        fi
        for ext_uuid in "${EXT_EXTRA_RECOMMENDED[@]}"; do
            case "$ext_seen" in *" $ext_uuid "*) continue ;; esac
            case " ${EXT_EXTRA[*]} " in *" $ext_uuid "*) continue ;; esac
            EXT_EXTRA+=("$ext_uuid")
        done
    fi
    if [ "${#EXT_EXTRA[@]}" -eq 0 ]; then WANT_EXTRAS=0; else WANT_EXTRAS=1; fi
fi
if [ -z "$OSD_EXPLICIT" ] && [ "$(cat "$CONF_DIR/osd" 2>/dev/null || true)" = 0 ]; then
    WANT_OSD=0
fi
# window-menu is written by install_aura_ext and read live by the helper.
if [ -z "$WINDOW_MENU_EXPLICIT" ] && [ "$(cat "$CONF_DIR/window-menu" 2>/dev/null || true)" = 0 ]; then
    WANT_WINDOW_MENU=0
fi
# bms-source is written by install_bms: "ego" is --no-bms-git having been used.
if [ -z "$BMS_GIT_EXPLICIT" ] && [ "$(cat "$CONF_DIR/bms-source" 2>/dev/null || true)" = ego ]; then
    WANT_BMS_GIT=0
fi

# --extensions replaces the pack with a list of your own, which is what the setup
# wizard's per-extension switches send: a pack name cannot say "the recommended
# six, but not Hot Edge".
#
# Every UUID is checked against what --all-extras would install rather than taken
# on trust. A misspelled one would otherwise be looked for on the extensions site,
# not found, and reported as that extension being unavailable — which reads as
# upstream having removed it rather than as a typo here.
if [ -n "$EXT_LIST_EXPLICIT" ]; then
    EXT_EXTRA=()
    while IFS= read -r ext_uuid; do
        [ -n "$ext_uuid" ] || continue
        case " ${EXT_EXTRA_ALL[*]} " in
            *" $ext_uuid "*) EXT_EXTRA+=("$ext_uuid") ;;
            *) die "unknown --extensions UUID '$ext_uuid' — it is not one of the ${#EXT_EXTRA_ALL[@]} that --all-extras installs" ;;
        esac
    done < <(printf '%s\n' "$EXT_LIST" | tr ',' '\n')
    # An empty list is a minimal install said the long way round, and reaching
    # enable_extensions with WANT_EXTRAS=1 and nothing to enable would be a step
    # that announces itself and does nothing.
    if [ "${#EXT_EXTRA[@]}" -eq 0 ]; then WANT_EXTRAS=0; else WANT_EXTRAS=1; fi
fi

if [ -z "$CURSORS" ] && [ -r "$CONF_DIR/cursor-pack" ]; then
    CURSORS="$(cat "$CONF_DIR/cursor-pack" 2>/dev/null || true)"
fi
# A remembered "keep" is what --no-cursors wrote: the pointer is not ours to
# set, so a later run that was given no flag of its own must not set it either.
# Only ever read here — an explicit --cursors fills CURSORS in before this and
# the memo is never reached, which is what makes picking a pack again work.
if [ "$CURSORS" = keep ]; then
    WANT_CURSORS=0
    CURSORS=""
fi
CURSORS="${CURSORS:-adwaita}"
case "$CURSORS" in
    adwaita|aosp|mactahoe|moga|original) ;;
    *)
        if [ -d "$HOME/.local/share/icons/$CURSORS" ] \
           || [ -d "/usr/share/icons/$CURSORS" ] \
           || [ -d "$HOME/.icons/$CURSORS" ]; then
            :
        else
            die "unknown --cursors '$CURSORS' — pick adwaita, aosp, mactahoe, moga, original, or an installed cursor theme"
        fi
        ;;
esac

# Independent of --cursors: the pointer theme and the pointer size are two
# separate gsettings keys, and picking your own theme with --no-cursors does
# not mean the size is not ours to set either. No memo read here — like
# --window-buttons, resolution against the remembered choice happens at the
# point of use in apply_cursor_size, so a run that dies before then never
# overwrites the memo with a size that was never actually applied.
if [ -n "$CURSOR_SIZE_EXPLICIT" ]; then
    case "$CURSOR_SIZE" in
        ''|*[!0-9]*) die "--cursor-size takes a whole number of pixels, got '$CURSOR_SIZE'" ;;
    esac
    if [ "$CURSOR_SIZE" -lt 16 ] || [ "$CURSOR_SIZE" -gt 128 ]; then
        die "--cursor-size '$CURSOR_SIZE' is out of range — pick 16 to 128"
    fi
fi

if [ -z "$ICONS" ] && [ -r "$CONF_DIR/icon-pack" ]; then
    ICONS="$(cat "$CONF_DIR/icon-pack" 2>/dev/null || true)"
fi
# The same for the icons, and the same reason.
if [ "$ICONS" = keep ]; then
    WANT_ICONS=0
    ICONS=""
fi
ICONS="${ICONS:-colloid}"

# The font has no "keep" spelling of its own: system is already the answer that
# writes nothing this project chose, and it is the default, so a machine that
# has never been given --font reads the memo, finds nothing, and leaves the keys
# where they are.
if [ -z "$FONT" ] && [ -r "$CONF_DIR/font" ]; then
    FONT="$(cat "$CONF_DIR/font" 2>/dev/null || true)"
fi
FONT="${FONT:-system}"
case " $VALID_FONTS " in
    *" $FONT "*) ;;
    *) die "unknown --font '$FONT' — pick one of: $VALID_FONTS" ;;
esac

# This is deliberately private to the adaptive worker. It is transient, so it
# writes no memo and no drawer (remembering() is false), but it resolves like
# the mode switch it stands in for: "active" is a retune to performance and
# "restore" a retune to whatever mode is remembered. Everything downstream,
# the sheets, the drawer's tints and level, the keys a mode owns, then comes
# out the same as the app's Glass mode switch rather than from a second,
# smaller copy of it (KI-25).
if [ -n "$ADAPTIVE_BLUR" ]; then
    if [ "$SETTINGS_ONLY" != 1 ] || [ "$INCREMENTAL" != 1 ]; then
        die "--adaptive-blur requires --settings-only --incremental"
    fi
    case "$ADAPTIVE_BLUR" in
        active|restore) ;;
        *) die "--adaptive-blur wants active or restore" ;;
    esac
    if [ "$ADAPTIVE_BLUR" = active ]; then
        GLASS_MODE=performance
        GLASS_MODE_EXPLICIT=1
    fi
fi

resolve_glass_mode
apply_glass_mode

# A dry run seeds and reads a scratch copy of the drawers (see modes_root
# in lib/steps-modes.sh), so it resolves like the real run without writing
# modes/ into $CONF_DIR. The adaptive transition is the same case: it resolves
# against the drawers but must not create or reseed one. AURA_GLASS_DRY_MODES
# names a drawer directory to use instead and keep: tools/check-glass-modes.sh
# points it at its fixture so it can assert on what seeding wrote, across
# several dry runs.
MODES_ROOT=""
if [ "$DRY_RUN" = 1 ] || [ -n "$ADAPTIVE_BLUR" ]; then
    if [ "$DRY_RUN" = 1 ] && [ -n "${AURA_GLASS_DRY_MODES:-}" ]; then
        MODES_ROOT="$AURA_GLASS_DRY_MODES"
    else
        MODES_ROOT="$(mktemp -d)"
        add_exit_trap 'rm -rf "$MODES_ROOT"'
        if [ -d "$CONF_DIR/modes" ]; then
            cp -a "$CONF_DIR/modes/." "$MODES_ROOT/"
        fi
    fi
fi
seed_glass_mode
load_glass_mode_memos

if [ "${WANT_BLUR:-1}" = 0 ]; then
    if [ "${GLASS_MODE:-}" = performance ]; then
        APP_TRANSPARENCY="${APP_TRANSPARENCY:-1.00}"
        if [ "$APP_TRANSPARENCY" = "1.00" ] || [ "$APP_TRANSPARENCY" = "1" ] || [ "$APP_TRANSPARENCY" = "1.0" ]; then
            APP_OPACITY=255
        elif [ -z "$APP_OPACITY" ]; then
            APP_OPACITY="$(python3 -c "print(round(float('$APP_TRANSPARENCY') * 255))" 2>/dev/null || echo 255)"
        fi
    else
        APP_TRANSPARENCY=0
        APP_OPACITY=255
    fi
elif [ -z "$APP_TRANSPARENCY" ]; then
    if [ -r "$CONF_DIR/app-transparency" ]; then
        APP_TRANSPARENCY="$(cat "$CONF_DIR/app-transparency" 2>/dev/null || true)"
    elif [ "${WANT_WINDOW_BLUR:-1}" = 0 ]; then
        APP_TRANSPARENCY=0.95
    else
        APP_TRANSPARENCY=0.90
    fi
fi
# Only when this run is not itself deciding the level. --app-transparency sets
# APP_OPACITY_EXPLICIT precisely so that the actor opacity follows the level it
# was given, and reading the memo here defeated that: the normalisation below
# takes a non-empty $APP_OPACITY as final, so `--app-transparency 0.88` rewrote
# the stylesheet to 0.88 while leaving the actor at the remembered 230.
#
# The two are the same setting seen twice — the alpha inside a GTK4 window, and
# the compositor-level opacity that is all an Electron or browser window has —
# so they drifting apart means one kind of window is more transparent than the
# other for no reason a user could see. It went unnoticed while the only levels
# anyone passed were the three buckets, whose remembered opacity already matched.
if [ -z "$APP_OPACITY" ] && [ -z "$APP_OPACITY_EXPLICIT" ] \
   && [ -z "$APP_TRANSPARENCY" ] \
   && [ -r "$CONF_DIR/app-opacity" ]; then
    APP_OPACITY="$(cat "$CONF_DIR/app-opacity" 2>/dev/null || true)"
fi
if [ -z "$APP_BLUR_SCOPE_EXPLICIT" ] && [ -r "$CONF_DIR/app-blur-scope" ]; then
    APP_BLUR_SCOPE="$(cat "$CONF_DIR/app-blur-scope" 2>/dev/null || true)"
fi
APP_BLUR_SCOPE="${APP_BLUR_SCOPE:-all}"
if [ -z "$OSD_OPACITY" ]; then
    if [ -r "$CONF_DIR/osd-opacity" ]; then
        OSD_OPACITY="$(cat "$CONF_DIR/osd-opacity" 2>/dev/null || true)"
    else
        OSD_OPACITY=60
    fi
fi
if [ -z "$OSD_TINT" ]; then
    if [ -r "$CONF_DIR/osd-tint" ]; then
        OSD_TINT="$(cat "$CONF_DIR/osd-tint" 2>/dev/null || true)"
    else
        OSD_TINT="#000000"
    fi
fi

# A typed blur, brightness, popup opacity or top bar height outside its bounds fails here,
# before anything is written, like --radius-preset below. A remembered one is
# only warned about where it is read (resolve_blur_pipelines).
_typed_percent() {  # FLAG VALUE LOW HIGH [main]
    case "$2" in
        main) [ "${5:-}" = main ] && return 0 ;;
        ''|*[!0-9]*) ;;
        *) [ "$2" -ge "$3" ] && [ "$2" -le "$4" ] && return 0 ;;
    esac
    die "$1 wants ${3}-${4}${5:+ or main}, got '$2'"
}
for _flag in "${TYPED_FLAGS[@]}"; do
    case "${_flag%%=*}" in
        --blur-strength) _typed_percent "$_flag" "$BLUR_STRENGTH" "$BLUR_STRENGTH_MIN" "$BLUR_STRENGTH_MAX" ;;
        --blur-brightness) _typed_percent "$_flag" "$BLUR_BRIGHTNESS" "$BLUR_BRIGHTNESS_MIN" "$BLUR_BRIGHTNESS_MAX" ;;
        --popup-opacity) _typed_percent "$_flag" "$POPUP_OPACITY" "$POPUP_OPACITY_MIN" "$POPUP_OPACITY_MAX" main ;;
        --maximized-opacity) _typed_percent "$_flag" "$MAXIMIZED_OPACITY" "$MAXIMIZED_OPACITY_MIN" "$MAXIMIZED_OPACITY_MAX" ;;
        --panel-height) _typed_percent "$_flag" "$PANEL_HEIGHT" "$PANEL_HEIGHT_MIN" "$PANEL_HEIGHT_MAX" ;;
        --panel-blur-strength|--panel-brightness) ;;   # retired, ignored
        --*-blur-strength)
            _surface="${_flag%%=*}"; _surface="${_surface#--}"; _surface="${_surface%-blur-strength}"
            _var="$(printf '%s' "$_surface" | tr '[:lower:]' '[:upper:]')_BLUR_STRENGTH"
            _typed_percent "$_flag" "${!_var}" "$BLUR_STRENGTH_MIN" "$BLUR_STRENGTH_MAX" main ;;
        --window-brightness|--app-brightness|--window-blur-brightness)
            _typed_percent "$_flag" "$WINDOW_BRIGHTNESS" "$BLUR_BRIGHTNESS_MIN" "$BLUR_BRIGHTNESS_MAX" main ;;
        --maximized-brightness)
            # Maximized static blur can go fully black (0); floor is for other surfaces
            _surface="${_flag%%=*}"; _surface="${_surface#--}"; _surface="${_surface%-brightness}"
            _var="$(printf '%s' "$_surface" | tr '[:lower:]' '[:upper:]')_BRIGHTNESS"
            _typed_percent "$_flag" "${!_var}" "$MAXIMIZED_BRIGHTNESS_MIN" "$BLUR_BRIGHTNESS_MAX" main ;;
        --popup-brightness|--lockscreen-brightness)
            _surface="${_flag%%=*}"; _surface="${_surface#--}"; _surface="${_surface%-brightness}"
            _var="$(printf '%s' "$_surface" | tr '[:lower:]' '[:upper:]')_BRIGHTNESS"
            _typed_percent "$_flag" "${!_var}" "$BLUR_BRIGHTNESS_MIN" "$BLUR_BRIGHTNESS_MAX" main ;;
    esac
done

# No default: empty means the key is not ours to write. apply_window_buttons
# reads the memo itself, so this only has to validate what a flag asked for —
# and validating here rather than there means a typo fails before the install
# has written anything, like --radius-preset below.
if [ -n "$WINDOW_BUTTONS_EXPLICIT" ]; then
    case "$WINDOW_BUTTONS" in
        close|all) ;;
        *) die "unknown --window-buttons '$WINDOW_BUTTONS' — pick close or all" ;;
    esac
fi

# Same shape, same reason: validated here so a typo fails before the install
# has written anything. install_window_control_style reads the memo itself.
if [ -n "$TITLEBUTTON_STYLE_EXPLICIT" ]; then
    case "$TITLEBUTTON_STYLE" in
        minimal|adwaita|material|flat) ;;
        *) die "unknown --titlebar-button-style '$TITLEBUTTON_STYLE' — pick minimal, adwaita, material or flat" ;;
    esac
fi

# Same again; install_quick_settings_size reads the memo itself.
if [ -n "$QUICK_SETTINGS_SIZE_EXPLICIT" ]; then
    case "$QUICK_SETTINGS_SIZE" in
        normal|compact) ;;
        *) die "unknown --quick-settings-size '$QUICK_SETTINGS_SIZE' — pick normal or compact" ;;
    esac
fi

# Validated here for the same reason; apply_glass_style reads the memo itself.
if [ -n "$OSD_STYLE_EXPLICIT" ]; then
    case "$OSD_STYLE" in
        capsule|tab) ;;
        *) die "unknown --osd-style '$OSD_STYLE' — pick capsule or tab" ;;
    esac
fi
if [ -n "$SYSTEM_ICONS_EXPLICIT" ]; then
    case "$SYSTEM_ICONS" in
        lucide|pack) ;;
        *) die "unknown --system-icons '$SYSTEM_ICONS' — pick lucide or pack" ;;
    esac
fi
if [ -n "$MAXIMIZED_BLUR_EXPLICIT" ]; then
    case "$MAXIMIZED_BLUR" in
        static|dynamic) ;;
        *) die "unknown --maximized-blur '$MAXIMIZED_BLUR' — pick static or dynamic" ;;
    esac
fi
if [ -n "$GLASS_STYLE_EXPLICIT" ]; then
    case " $VALID_GLASS_STYLES " in
        *" $GLASS_STYLE "*) ;;
        *) die "unknown --glass-style '$GLASS_STYLE' — pick one of: $VALID_GLASS_STYLES" ;;
    esac
fi

# Asking for eight values of your own is asking for the preset to be `custom`.
# One flag decides both so they cannot be remembered disagreeing with each other.
[ -n "$RADIUS_CUSTOM_EXPLICIT" ] && { RADIUS_PRESET="custom"; RADIUS_PRESET_EXPLICIT=1; }

# Resolve remembered GDM choice on updates or runs without explicit GDM flags
if [ -z "$GDM_EXPLICIT" ] && [ -r "$CONF_DIR/gdm-installed" ]; then
    WANT_GDM=1
fi
if [ -z "$GDM_MONITORS_EXPLICIT" ] && [ -r "$CONF_DIR/gdm-monitors-synced" ]; then
    WANT_GDM_MONITORS=1
fi

if [ -z "$RADIUS_PRESET_EXPLICIT" ] && [ -r "$CONF_DIR/radius-preset" ]; then
    RADIUS_PRESET="$(cat "$CONF_DIR/radius-preset" 2>/dev/null || true)"
fi
RADIUS_PRESET="${RADIUS_PRESET:-default}"

if [ "$RADIUS_PRESET" = custom ]; then
    # The eight values, from the flag or from the memo the last one wrote.
    if [ -z "$RADIUS_CUSTOM_EXPLICIT" ] && [ -r "$CONF_DIR/radius-custom" ]; then
        RADIUS_CUSTOM="$(cat "$CONF_DIR/radius-custom" 2>/dev/null || true)"
        # A memo written before TOKEN_RADIUS_BUTTON existed holds seven
        # fields. Filled in here rather than rejected: the button column did
        # not exist when this memo was written, so a run that never asked for
        # anything new should not start failing at `custom` because of it. A
        # --radius-custom typed today still has to be eight, below — this
        # only widens what an old memo is read as.
        if [ -n "$RADIUS_CUSTOM" ] \
                && [ "$(printf '%s' "$RADIUS_CUSTOM" | awk -F, '{print NF}')" = 7 ]; then
            RADIUS_CUSTOM="$RADIUS_CUSTOM,9999"
        fi
    fi
    [ -n "$RADIUS_CUSTOM" ] \
        || die "--radius-preset custom needs eight values — pass --radius-custom"

    # Bounded per surface rather than free. The ranges are the ones the curated
    # presets already cover, except the OSD's ceiling, which is lower than
    # arithmetic would suggest and is documented at TOKEN_RADIUS_OSD.
    radius_bounds
    _rc_names="WINDOW MENU QUICK_SETTINGS NOTIFICATION DIALOG POPUP OSD BUTTON"
    _rc_i=1
    for _rc_name in $_rc_names; do
        _rc_val="$(printf '%s' "$RADIUS_CUSTOM" | cut -d, -f"$_rc_i")"
        case "$_rc_val" in
            ''|*[!0-9]*) die "--radius-custom needs eight whole numbers of pixels, got '$RADIUS_CUSTOM'" ;;
        esac
        eval "_rc_min=\$RADIUS_MIN_$_rc_name; _rc_max=\$RADIUS_MAX_$_rc_name"
        if [ "$_rc_val" -lt "$_rc_min" ] || [ "$_rc_val" -gt "$_rc_max" ]; then
            die "--radius-custom: $_rc_name is $_rc_val, outside $_rc_min-$_rc_max"
        fi
        eval "TOKEN_RADIUS_$_rc_name=\$_rc_val"
        _rc_i=$((_rc_i + 1))
    done
    # A ninth field is a typo, not a value that happens not to be read.
    [ -z "$(printf '%s' "$RADIUS_CUSTOM" | cut -d, -f9)" ] \
        || die "--radius-custom takes eight values, got more"
else
    # Sets the eight TOKEN_RADIUS_* values for this run, which is what
    # apply_radius_css and apply_radius_dconf both read. Validated here rather
    # than at the point of use so a typo fails before anything has been written,
    # and rejected rather than defaulted: a --radius-preset that silently
    # installed the shipped look would be indistinguishable from the flag
    # working.
    radius_preset_values "$RADIUS_PRESET" \
        || die "unknown --radius-preset '$RADIUS_PRESET' — pick one of: $RADIUS_PRESETS custom"
fi

if [ -n "$APP_TRANSPARENCY" ]; then
    norm_res="$(python3 - "${APP_TRANSPARENCY:-0}" "${APP_OPACITY:-}" <<'PY'
import sys
raw_t = sys.argv[1].strip() if len(sys.argv) > 1 else "0"
raw_o = sys.argv[2].strip() if len(sys.argv) > 2 else ""

if raw_t in ("0", "0.0", "0%", "off", "none", "no"):
    print("0\n255")
    sys.exit(0)

val = raw_t.rstrip("%")
try:
    v = float(val) if val else 0.90
    if v > 100:
        op = max(0, min(255, int(round(v))))
        frac = round(op / 255.0, 2)
    elif v > 1.0:
        frac = round(v / 100.0, 2)
        op = max(0, min(255, int(round(frac * 255.0))))
    elif v > 0.0:
        frac = round(v, 2)
        op = max(0, min(255, int(round(frac * 255.0))))
    else:
        frac = 0.0
        op = 255
except Exception:
    frac = 0.90
    op = 230

if op in (209, 210) or frac == 0.82:
    op, frac = 210, 0.82
elif op in (229, 230) or frac == 0.90:
    op, frac = 230, 0.90
elif op in (239, 240, 241, 242, 243) or frac in (0.94, 0.95):
    op, frac = 242, 0.95

if raw_o:
    try:
        op = max(0, min(255, int(float(raw_o))))
    except Exception:
        pass

if frac < 0.70 and frac != 0.0:
    frac = 0.70
if frac > 1.00:
    frac = 1.00

print(f"{frac:.2f}\n{op}")
PY
)"
    APP_TRANSPARENCY="$(printf '%s\n' "$norm_res" | head -n 1)"
    APP_OPACITY="$(printf '%s\n' "$norm_res" | tail -n 1)"
fi
APP_TRANSPARENCY="${APP_TRANSPARENCY:-0}"
APP_OPACITY="${APP_OPACITY:-255}"
if [ -n "$OSD_OPACITY" ]; then
    OSD_OPACITY="$(python3 - "${OSD_OPACITY:-60}" <<'PY'
import sys
raw = sys.argv[1].strip().rstrip("%") if len(sys.argv) > 1 else "60"
try:
    val = float(raw)
    if 0.0 < val <= 1.0:
        pct = round(val * 100)
    else:
        pct = round(val)
except ValueError:
    pct = 60
if pct < 10:
    pct = 10
elif pct > 100:
    pct = 100
print(pct)
PY
)"
fi
OSD_OPACITY="${OSD_OPACITY:-60}"
case "$OSD_TINT" in
    \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
    [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) OSD_TINT="#$OSD_TINT" ;;
    *) OSD_TINT="#000000" ;;
esac

# The one line tools/check-glass-modes.sh reads. Printed on every dry run rather
# than behind a flag of its own: the resolution is the whole of what a mode is,
# and a dry run that did not say which mode it resolved to would be describing
# everything except the question that was asked.
if [ "$DRY_RUN" = 1 ] && [ "$PLAN_JSON" != 1 ]; then
    printf '  glass-mode: %s blur=%s window=%s popup=%s transparency=%s\n' \
        "$(glass_mode_from_state)" "$WANT_BLUR" "$WANT_WINDOW_BLUR" \
        "$WANT_POPUP_BLUR" "$APP_TRANSPARENCY"
fi

# Colloid is named in accent terms rather than in its own: it calls blue
# "default" and slate "grey" on the command line, and accent_to_colloid_arg
# already knows that. Asking for colloid-blue and letting that function do the
# translation keeps one copy of the mapping instead of two.
case "$ICONS" in
    colloid|reversal|hatter|original) ;;
    colloid-*)
        case " $VALID_ACCENTS " in
            *" ${ICONS#colloid-} "*) ;;
            *) die "unknown Colloid colour '${ICONS#colloid-}' — pick one of: $VALID_ACCENTS" ;;
        esac ;;
    reversal-*)
        case " $VALID_REVERSAL " in
            *" ${ICONS#reversal-} "*) ;;
            *) die "unknown Reversal colour '${ICONS#reversal-}' — pick one of: $VALID_REVERSAL" ;;
        esac ;;
    # Lowercase here and capitalised on disk: icon_base does the one conversion,
    # so the flag stays spelled the way the other two packs' flags are.
    hatter-*)
        case " $VALID_HATTER " in
            *" ${ICONS#hatter-} "*) ;;
            *) die "unknown Hatter colour '${ICONS#hatter-}' — pick one of: $VALID_HATTER" ;;
        esac ;;
    *)
        if [ -d "$HOME/.local/share/icons/$ICONS" ] \
           || [ -d "/usr/share/icons/$ICONS" ] \
           || [ -d "$HOME/.icons/$ICONS" ]; then
            :
        else
            die "unknown --icons '$ICONS' — colloid, reversal, hatter, original, or an installed icon theme"
        fi
        ;;
esac

case " $VALID_ACCENTS " in
    *" $ACCENT "*) ;;
    *) die "unknown accent '$ACCENT' — pick one of: $VALID_ACCENTS" ;;
esac

# --no-blur does not install Blur My Shell at all, so asking it to blur behind
# windows cannot be honoured. Rejected rather than silently resolved either way:
# whichever of the two we picked would be the opposite of what half the users
# writing that line meant, and apply_app_blur would otherwise write a dconf key
# for an extension this mode deliberately leaves out.
if [ "$WANT_BLUR" != 1 ] && [ "$WANT_WINDOW_BLUR" = 1 ]; then
    die "--no-blur and --window-blur contradict each other — --no-blur disables blur entirely, so there is nothing to blur behind a window. Pick one."
fi

# The GUI consumes this protocol directly. Handle it before the normal banner
# and preflight output so stdout stays a single JSON document.
if [ "$UPDATE_ONLY" = 1 ]; then
    if [ "$SETTINGS_ONLY" = 1 ] || [ "$INCREMENTAL" = 1 ]; then
        die "--update is its own path; it does not combine with --settings-only or --incremental"
    fi
    select_update_parts
    if update_flags_are_plain && [ -z "$UPDATE_FULL_REASON" ]; then
        UPDATE_SELECTIVE=1
    fi
fi

if [ "$PLAN_JSON" = 1 ]; then
    if [ "$UPDATE_ONLY" = 1 ] && [ "$DRY_RUN" = 1 ]; then
        APPLY_ACTIONS=(update)
        APPLY_PARTS=("${UPDATE_STALE[@]}")
        APPLY_PENDING=()
        APPLY_FALLBACK_REASON="$UPDATE_FULL_REASON"
    elif [ "$SETTINGS_ONLY" = 1 ] && [ "$INCREMENTAL" = 1 ] && [ "$DRY_RUN" = 1 ]; then
        resolve_apply_plan
    else
        die "--plan-json requires --settings-only --incremental --dry-run, or --update --dry-run"
    fi
    python3 - "${APPLY_FALLBACK_REASON:-}" "${APPLY_ACTIONS[*]}" "${APPLY_PARTS[*]}" "${APPLY_PENDING[*]}" <<'PY'
import json
import sys
print(json.dumps({"schema_version": 1, "actions": sys.argv[2].split(),
                  "fallback_reason": sys.argv[1] or None,
                  "parts": sys.argv[3].split(),
                  "pending_update": sys.argv[4].split()}, separators=(",", ":")))
PY
    exit 0
fi

if [ "$VERIFY_ONLY" = 1 ]; then
    # Resolved like a flagless run, so it checks for what the remembered
    # choices install. Results go to the progress window's events file when it
    # asked, and always to the terminal.
    if [ -n "$VERIFY_DIR" ] && [ -d "$VERIFY_DIR" ]; then
        PROGRESS_DIR="$VERIFY_DIR"
    fi
    verify_install
    [ "$VERIFY_FAILS" = 0 ] || exit 1
    exit 0
fi

# A full install asks for the sudo password once, here, in its terminal and
# before the progress window opens over it, then holds it to the end: missing
# packages, the rounded-blur build and the login screen all want root, and a
# prompt that comes mid-run lands in a terminal the window is covering. A
# password that is refused, or no terminal to ask on, leaves each of those to
# ask for itself as before. bin/aura-glass-update asks the same way before it
# opens the update window, so this one is answered from sudo's cache there.
#
# An update that only changes things in the home folder never asks. One that
# does is already behind its window, so it says so there.
if [ "$SETTINGS_ONLY" = 0 ] && [ "$DEPS_ONLY" = 0 ] \
   && [ "${DRY_RUN:-0}" = 0 ] && [ "$EUID" -ne 0 ] \
   && { [ "$UPDATE_SELECTIVE" = 0 ] || update_needs_root; }; then
    info "Asking for the sudo password once, for the parts installed outside your home folder"
    if [ "$UPDATE_ONLY" = 1 ] && [ -d "${AURA_GLASS_PROGRESS_DIR:-}" ]; then
        PROGRESS_DIR="$AURA_GLASS_PROGRESS_DIR"
    fi
    progress_wait "sudo password, for the parts installed outside your home folder"
    if sudo -v; then
        ( while true; do sudo -n true; sleep 50; kill -0 "$$" || exit; done ) 2>/dev/null &
        SUDO_KEEP_ALIVE_PID=$!
        add_exit_trap 'kill $SUDO_KEEP_ALIVE_PID 2>/dev/null || true'
    fi
    progress_resume
fi

# The progress window is for a full install, which is everything that gets
# past the --settings-only and --deps-only exits below; those two never start
# it. The steps are planned here, from the choices just resolved, so the window
# knows how far along the run is and marks the ones this run skips.
if [ "$SETTINGS_ONLY" = 0 ] && [ "$DEPS_ONLY" = 0 ] \
   && { [ "${FROM_GUI_WIZARD:-0}" = 1 ] || [ "$PROGRESS_WINDOW" = 1 ] \
        || [ -n "${AURA_GLASS_PROGRESS_DIR:-}" ]; }; then
    progress_begin
    progress_plan \
        session "Checking your system" \
        deps "Dependencies" \
        theme "Aura Glass theme" \
        extensions "Shell extensions" \
        icons "Icons" \
        cursors "Pointer" \
        fonts "Fonts" \
        look "Glass look and settings" \
        services "Settings app and background helpers" \
        enable "Turning extensions on" \
        gdm "Login screen" \
        verify "Checking the result"
    progress_choices
fi

printf '\n%s  aura-glass%s  %saccent %s%s\n' \
    "$C_BLD" "$C_OFF" "$C_DIM" "$ACCENT" "$C_OFF"
[ "$DRY_RUN" = 1 ] && printf '%s  dry run — nothing will be changed%s\n' "$C_DIM" "$C_OFF"

progress_start session
preflight

[ -d "$CONF_DIR" ] && rm -f "$CONF_DIR/uninstalled"

# Retuning an existing install is the three steps that read a flag and write a
# setting. Everything skipped here either fetches something (the theme, the
# extensions, the icon and cursor packs) or wants root (GDM), which is what makes this path fast, offline and unprivileged — and
# therefore the one a GUI can drive without a terminal to answer prompts in.
#
# The three steps are the same functions a full install runs, in the same order,
# rather than a settings-only reimplementation of them: the precedence between a
# flag, a $CONF_DIR memo and a default lives in one place and is exercised the
# same way by both paths.
# The dependency check on its own, for the settings window to hand to a terminal.
# install_deps runs sudo, which is why the window cannot run it: there is no
# password prompt in a GTK dialog reading a pipe. A narrow entry point rather
# than telling someone to run the whole installer, so the command in the
# terminal says exactly what it is about to do.
if [ "$DEPS_ONLY" = 1 ]; then
    install_deps || die "dependencies are still missing"
    step "Done"
    exit 0
fi

if [ "$REFRESH_DISPLAY" = 1 ] && [ "$SETTINGS_ONLY" != 1 ]; then
    die "--refresh-display requires --settings-only"
fi

if [ "$SETTINGS_ONLY" = 1 ]; then
    # Either theme name counts as installed. migrate_legacy_names has normally
    # renamed the old one by now, but a dry run deliberately leaves it alone,
    # and this guard is what the settings window hits on every Apply.
    if [ ! -d "$CONF_DIR" ] \
       || { [ ! -d "$HOME/.themes/$THEME_NAME" ] && [ ! -d "$HOME/.themes/$UPSTREAM_THEME_NAME" ]; }; then
        die "--settings-only retunes an existing install, but there is nothing installed yet. Run ./install.sh first."
    fi
    # Only what depends on the screen, and no --reload-gtk: nothing GTK reads
    # changed, and bouncing every window's theme on a hotplug would be visible.
    if [ "$REFRESH_DISPLAY" = 1 ]; then
        write_display_sheet
        if [ "$DRY_RUN" = 1 ]; then
            info "dry-run: aura-glass-apply"
        else
            "$HOME/.local/bin/aura-glass-apply" | sed 's/^/    /'
        fi
        look_done
        exit 0
    fi
    if [ "$INCREMENTAL" = 1 ]; then
        resolve_apply_plan
        if [ "${APPLY_ACTIONS[0]}" != full ]; then
            run_incremental_apply
            look_done
            exit 0
        fi
        info "incremental Apply falls back to the complete refresh: $APPLY_FALLBACK_REASON"
    fi
    # Asking for a different pack is asking for it to be installed, so these run
    # here despite fetching — but only when the flag was actually given. A
    # flagless --settings-only stays offline, which is what makes it the thing a
    # window can press without warning anyone. Switching between packs already
    # on disk does not download either: both steps skip when the theme is there.
    if [ -n "$ICONS_EXPLICIT" ] && [ "$WANT_ICONS" = 1 ]; then install_icons; fi
    if [ "$WANT_CURSORS" = 1 ] && { [ -n "$CURSORS_EXPLICIT" ] || { [ "${CURSORS:-}" = moga ] && [ -n "${ACCENT_EXPLICIT:-}" ]; }; }; then install_cursors; fi
    # Same bargain for the font: asking for one is asking for it to be
    # installed, and a font already resolvable needs no network either — see
    # install_fonts, which skips on fc-match rather than on this flag.
    if [ -n "$FONT_EXPLICIT" ]; then install_fonts; fi
    load_dconf
    install_css
    apply_gsettings
    # Local, quick and needs nothing — the same grounds install_gui is here on,
    # and required rather than optional: the agent writes icon-theme on every
    # light/dark switch, so a window that changes the icon answer has to be
    # able to install it, repoint it, or stand it down in the same run.
    run_update_part icon-sync
    disable_retired_extensions
    # Not on a dry run: the two queue helpers write gsettings directly,
    # with no run in front of them to stop them (KI-08).
    if [ "$DRY_RUN" != 1 ]; then
        dequeue_from_disabled_extensions "user-theme@gnome-shell-extensions.gcampax.github.com" || true
        run gnome-extensions enable "user-theme@gnome-shell-extensions.gcampax.github.com" 2>/dev/null || true
        if [ -d "$EXT_DIR/tiling-assistant@leleat-on-github" ] || [ -d "/usr/share/gnome-shell/extensions/tiling-assistant@leleat-on-github" ]; then
            dequeue_from_disabled_extensions "tiling-assistant@leleat-on-github" || true
            run gnome-extensions enable "tiling-assistant@leleat-on-github" 2>/dev/null || true
            enqueue_extension "tiling-assistant@leleat-on-github" || true
        fi
    fi
    remember_glass_mode
    update_stamp look
    # Included because it is local, quick and needs nothing: it also refreshes
    # the installed copy of the window, so pulling the repo and pressing Apply
    # is enough to be running the current one.
    run_update_part gui
    run_update_part update-check
    run_update_part wallpapers
    # Local and quick, so a retune clears the retired rebuild service too and an
    # existing install does not wait for its next full run to lose the flash.
    run_update_part retired
    run_update_part adaptive
    # Only when asked for on this run: the add-on wants root, which a retune
    # otherwise never does (see apply_game_mode_keep_apps for how it gets it).
    if [ -n "$GAME_MODE_KEEP_APPS_EXPLICIT" ]; then run_update_part gamemode; fi
    sync_gdm_look_if_installed
    update_stamp other-local other
    step "Done"
    cat <<EOF

    The shell picked this up already — aura-glass-apply reloaded it. Restart any
    GTK app that is open to get the GTK side.

    Nothing else was touched: the theme, the extensions, the icons and the
    cursors are exactly as they were.

EOF
    look_done
    exit 0
fi

if [ "$UPDATE_SELECTIVE" = 1 ]; then
    run_selective_update
fi

progress_start deps
if [ "$WANT_DEPS" = 1 ]; then
    step "Checking dependencies"
    install_deps || die "dependencies are missing — re-run once they are installed, or pass --no-deps to try anyway"
else
    step "Checking dependencies"
    missing="$(missing_cmds | tr '\n' ' ')"
    if [ -n "${missing// /}" ]; then
        warn "missing (--no-deps given, continuing): $missing"
    else
        ok "all present"
    fi
fi

progress_start theme
run_update_part theme
progress_start extensions
run_update_part extensions
if [ "$WANT_ICONS" = 1 ]; then
    progress_start icons
    run_update_part icons
else
    progress_end; progress_skip icons "left alone (--no-icons)"
    step "Icons"; skip "left alone (--no-icons)"
    update_stamp icons
fi
if [ "$WANT_CURSORS" = 1 ]; then
    progress_start cursors
    run_update_part cursors
else
    progress_end; progress_skip cursors "left alone (--no-cursors)"
    step "Cursors"; skip "left alone (--no-cursors)"
    update_stamp cursors
fi
progress_start fonts
run_update_part fonts
progress_start look
run_update_part look
progress_start services
run_update_part icon-sync
run_update_part gui
run_update_part update-check
run_update_part wallpapers
run_update_part flatpak
run_update_part retired
run_update_part adaptive
run_update_part gamemode
progress_start enable
run_update_part enable
if [ "$WANT_GDM_MONITORS" = 1 ] || [ "$WANT_GDM" = 1 ]; then
    progress_start gdm
    run_update_part gdm
else
    progress_end; progress_skip gdm "not asked for"
fi
progress_start verify
verify_install
progress_end
# Last and only on a run that got here: these say every part above is current.
update_stamp other
update_stamp other-local other
look_done
finish
