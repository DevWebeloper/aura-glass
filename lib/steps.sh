# shellcheck shell=bash
# aura-glass — the shared values every step works from, and the two steps that
# bracket a run.
#
# The steps themselves were one 1300-line file until they were split by concern,
# the same way css/ was. What lives where:
#
#   lib/steps.sh              the upstream pins, the paths, the extension lists,
#                             preflight, the theme itself, and the closing note
#   lib/steps-extensions.sh   every extension: the ones fetched from EGO and
#                             the ones built from a pinned commit
#   lib/steps-assets.sh       icon and cursor themes
#   lib/steps-css.sh          the CSS tweaks and the display-density correction
#   lib/steps-dconf.sh        the dconf preset, and the gsettings beside it
#   lib/steps-integration.sh  the icon-sync agent, the Flatpak override and the
#                             panel blur unit
#
# install.sh sources all six. They are definitions only — nothing runs at source
# time — so the order between them does not matter, except that this file has to
# come first: it defines CONF_DIR, which install.sh reads while parsing flags.

# Upstreams are pinned. Both move regularly, and a theme that changes under the
# CSS tweaks is exactly how you get a half-applied look with no error message.
THEME_REPO="https://github.com/kayozxo/GNOME-macOS-Tahoe.git"
THEME_REF="6dfcd9d941e5"

# What upstream's installer writes into ~/.themes, and what we rename it to.
# The first is a string literal inside their install.sh with no flag to change
# it, so the theme is adopted after they run rather than installed under our
# name — see adopt_theme_dir in lib/steps-migrate.sh.
UPSTREAM_THEME_NAME="Tahoe-Dark"
THEME_NAME="Aura-Glass"

BMS_REPO="https://github.com/aunetx/blur-my-shell.git"
BMS_REF="66c7e7a282f6"            # the v78 tag (2026-11-10). v76 replaced the native
                                  # gaussian effects, which lost their radius after a
                                  # resume from suspend (upstream #700, #850). v77 was
                                  # left behind for what master carried past it, and
                                  # v78 includes all of that: what Aura used to
                                  # backport onto v77 (#1208, #1211, #1217, #1218),
                                  # and the preferences UI moved into a GResource
                                  # (#1220), which install_bms builds. Master past
                                  # v78 (#1273, a shared static blur) would need the
                                  # full-size-buffers and static-maximized patches
                                  # re-cut, so the pin stays on tags.
BMS_UUID="blur-my-shell@aunetx"

# First-party — no upstream repo or ref, since the source lives in
# extensions/ next to this script. See install_aura_ext in
# lib/steps-extensions.sh. It provides adaptive performance profile controls,
# the focused window/fullscreen D-Bus bridge, and the window-menu blur toggle.
AURA_EXT_UUID="aura-glass-blur@aura-glass.local"
# Applied on top of that pin: upstream's window_rules.js matches only
# get_wm_class() against one frame-type set that excludes ATTACHED (which is
# what an attached modal dialog reports once org.gnome.mutter
# attach-modal-dialogs is true, the GNOME default) and UTILITY. Together those
# left a blurred app's own dialogs and tool palettes unblurred. Re-cut for v76,
# which already re-checks a window on gtk-application-id and keeps one set of
# listeners per window, both of which the v73 patch had to add itself, and for
# v77, which accepts ATTACHED itself, so only UTILITY was still added. v78
# (#1262) accepts UTILITY itself too, so the patch adds no frame type any more:
# only the class and app-id match up the transient-for chain. Re-cut
# again for #1217: a rule now tests a window rather than a string, so the chain
# is a list of windows and title: entries follow it too. Re-cut for master,
# whose app menus (#1237) follow the rules of their root window through
# listed(); the chain goes into listed(), so menus see it as well. Upstream
# still matches only the window itself for dialogs and palettes. See the
# patch's own comments.
#
# v73 needed four more patches. v76 was checked live without them on
# 2026-10-27 and they were dropped: the overview previews no longer show a
# frozen window blur, notification blur now simply follows the popup blur (the
# separate `popup/notification` key is gone with its patch), and the top bar's
# blur stays aligned after login on two monitors. The fourth made a maximized
# window static. Without it such a window kept the dynamic blur, about five
# points of GPU busy over static, which was first accepted and then not: it is
# back as BMS_STATIC_PATCH below.
BMS_SUBWIN_PATCH="blur-my-shell-subwindows.patch"
# Applied after it: a `full-size-buffers` key that keeps every blur texture at
# its largest size, never shrunk or freed while its actor hides, instead of
# reallocating it as an animation resizes or fades the actor in. Off unless
# --smooth-animations asks; see apply_smooth_animations and the patch's own
# comments. Whether the key is on or not, the patch also gives dropped blur
# textures' VRAM back: GJS frees a Cogl texture only when it collects the
# wrapper, which left GNOME Shell up to 1.4 GB over its idle level after a few
# overview opens (KI-43).
BMS_BUFFERS_PATCH="blur-my-shell-full-size-buffers.patch"
# Applied after it: opening the overview fades the window blur out and the window
# content back to opaque, where the blur went in one frame and let the
# unblurred desktop through the windows still in place (a dark flash, seen
# frame by frame in a screencast on 2026-10-31). Leaving it fades the blur
# back in and eases the content to its translucent opacity, where both used
# to switch in one frame. Both ways take 200 ms (the fade upstream already
# gives a preview dropped in the overview) and run with the overview's own
# animation. The blur leads on the way in and trails on the way out, so GTK's
# own translucency never shows the desktop sharp before the blur is there.
# A touchpad swipe can hold or turn back mid-way, and the timed fade left the
# windows unblurred for the whole of it (reported 2026-11-01), so during a
# swipe both follow the overview's own progress with the same curves instead.
# Painting it in the zooming previews made BMS allocate a capture texture per
# window per frame (clone captures were keyed by exact size), so opening the
# overview repeatedly lagged; the patch keys them by 1.25x size steps.
BMS_FADE_PATCH="blur-my-shell-overview-fade.patch"
# Applied last: upstream picks static or dynamic window blur once, for every
# window, from `applications/static-blur`. This makes a window that covers its
# monitor (maximized both ways, fullscreen, or sized over the whole work area,
# which is how Tiling Assistant's drag-to-top with maximize-with-gap leaves it)
# static while it does, and leaves smaller and half-tiled windows dynamic. That
# is the largest blurred area there is, and static stops it being blurred again
# each time it redraws (the five points above; not measured on this build). What
# it gives up: static blur shows the wallpaper only, so windows stacked behind a
# maximized one no longer show through it, and the static copy shrinks with its
# preview during the overview fade. unblur-when-fullscreen=true leaves a true
# fullscreen window no blur at all, so static only shows on maximized and
# work-area windows. A crossing rebuilds the blur as the other type, but waits
# for the end of an interactive resize (it would rebuild per crossing) and for
# the overview to settle (a new actor would cut BMS_FADE_PATCH's fades short).
# See the patch's own comments.
BMS_STATIC_PATCH="blur-my-shell-static-maximized.patch"
# Applied after it: upstream rounds every popup's corners from one key,
# `popup/rounded-corners`. --osd-style tab has flat top corners and rounded bottom
# ones while every other popup stays round, and the blur behind a painted corner
# has to match it (CLAUDE.md rule 3), so the volume and brightness popup gets a
# key of its own, `popup/osd-window-rounded-corners`. apply_osd_style writes it.
BMS_OSD_PATCH="blur-my-shell-osd-corners.patch"


CUSTOMOSD_REPO="https://github.com/neuromorph/custom-osd.git"
CUSTOMOSD_REF="334ac17e9348"     # last upstream commit; patched for GNOME 50

# Joydesk (use a game controller on the desktop and lock screen) is not on
# extensions.gnome.org, so it is cloned at a pinned commit like Custom OSD and
# installed by its own ./install.sh (install_joydesk). Its metadata supports
# GNOME 51 only, so nothing else fetches it.
JOYDESK_UUID="joydesk@devwebeloper.github.io"
JOYDESK_REPO="https://github.com/DevWebeloper/joydesk.git"
JOYDESK_REF="e871639f2c08"     # the v0.2.3 tag (2026-12-10): the middle button leaves a full screen game that cannot be minimized (a Wine window without a minimize box) by putting it under the other windows; v0.2.2: a full screen browser, web app or video player no longer pauses the pad (a full screen YouTube video stopped it); v0.2.1 brought the new default buttons (D-pad volume and workspaces, LT slow pointer, RT Backspace, stick clicks mute and play/pause), dead zone 0.05, middle button leaves a game; v0.2.0 moved pause to Select+Guide, so View+Menu stays free for the game mode popup

COLLOID_REPO="https://github.com/vinceliuice/Colloid-icon-theme.git"
COLLOID_REF="c9e702beb96f"

REVERSAL_REPO="https://github.com/yeyushengfan258/Reversal-icon-theme.git"
REVERSAL_REF="2c8122287e3b"

MACTAHOE_REPO="https://github.com/vinceliuice/MacTahoe-icon-theme.git"
MACTAHOE_REF="b85923bb87f5"

# Hatter has no tags and no releases, so the pin is a bare commit. It is also
# the one pack big enough for that to matter: a full clone is over a gigabyte
# of history, and a checkout of everything in it is 328M. install_hatter fetches
# it shallow and sparse for that reason — see the comment there.
HATTER_REPO="https://github.com/Mibea/Hatter.git"
# Full length, unlike the pins above it: those are resolved locally after a full
# clone, where an abbreviation is enough. This one is asked for by name in a
# shallow fetch, and a server will only hand over a SHA spelled out in full.
HATTER_REF="89287fa3f1bdc25d94a2ef358ecd27696e1ee09a"

# The only pack here that is not built from a checkout. Upstream ships no
# installer and no prebuilt theme in the tree — building it needs bun,
# kcursorgen and xcursorgen — but every release carries a ready Linux theme,
# so the release is what gets fetched. Pinned by version and by hash, which is
# what a tarball has instead of a commit.
AOSP_CURSORS_VERSION="1.3.1"
AOSP_CURSORS_URL="https://github.com/Tech-Tac/aosp-cursors/releases/download/$AOSP_CURSORS_VERSION/aosp-cursors-linux-$AOSP_CURSORS_VERSION.tar.xz"
AOSP_CURSORS_SHA256="d271d2be20a6d7ac13747e4d9224a28ddbf7e2c1fab2e805cdf03bde05a0a3ae"
MOGA_PAGE_URL="https://www.gnome-look.org/p/2302110"

# The three fonts --font can install. None of them is packaged widely enough to
# assume, so each is fetched the way its upstream publishes it.
#
# Inter ships one release asset with everything in it. Inter.ttc is the static
# collection and the only file taken: its family is `Inter`, which is the name
# the gsettings keys will carry. The InterVariable pair beside it registers as
# a separate family called `Inter Variable`, so installing them as well would
# put a second name in every font list for no gain.
INTER_VERSION="4.1"
INTER_URL="https://github.com/rsms/inter/releases/download/v$INTER_VERSION/Inter-$INTER_VERSION.zip"
INTER_SHA256="9883fdd4a49d4fb66bd8177ba6625ef9a64aa45899767dde3d36aa425756b11e"

# MiSans comes from Xiaomi as one zip per script. The Latin one is the interface
# font — 3.4M against 218M for the full family, whose extra 214M is the CJK
# coverage GNOME already has from Noto — and the Arabic one is there because the
# Latin zip has no Arabic at all, so without it every Arabic string on the
# desktop would drop back to Noto and read as a different typeface mid-sentence.
# fonts/misans-arabic.conf is what points fontconfig at it.
#
# Both URLs are unversioned: Xiaomi overwrite them in place. The checksums are
# a notice rather than a pin for that reason — see fetch_zip_pinned.
MISANS_LATIN_URL="https://hyperos.mi.com/font-download/MiSans_Latin.zip"
MISANS_LATIN_SHA256="d24091ccd409a4152ffcc12cd659c16df9cdcdb4c702d8ae355b321e711f0004"
MISANS_ARABIC_URL="https://hyperos.mi.com/font-download/MiSans_Arabic.zip"
MISANS_ARABIC_SHA256="f2cc4939d202d6c645c5cb06133fbdf7caa420d43250682f9d3792884c8b72e5"

# San Francisco is Apple's, and Apple do not license it for this. There is no
# upstream to pin, so the pin is a mirror that has carried the OTFs unchanged
# since 2019 — the same arrangement every "SF Pro on Linux" guide relies on, and
# it is called out in the README rather than left to be discovered.
SFPRO_REPO="https://github.com/sahibjotsaggu/San-Francisco-Pro-Fonts.git"
SFPRO_REF="8bfea09aa6f1"

EXT_DIR="$HOME/.local/share/gnome-shell/extensions"
CONF_DIR="$HOME/.config/aura-glass"
BACKUP_DIR="$CONF_DIR/backups"
SRC_CACHE="$HOME/.cache/aura-glass/src"

# Everything the look actually needs that comes straight from the extensions
# site. custom-osd and blur-my-shell are absent because each is built
# from a pinned commit instead — see install_custom_osd and
# install_bms.
EXT_CORE=(
    user-theme@gnome-shell-extensions.gcampax.github.com
)
# The rest of the reference desktop, in the order the shell lays them out.
# None of it is strictly required. Recommended pack is selected by default.
#
# Some of these may already be packaged by the distro. install_ext_ego checks
# /usr/share/gnome-shell/extensions before downloading, so those are enabled in
# place rather than shadowed by a second copy under $HOME that would then drift
# from whatever the system ships.
#
# Quick Settings Audio Panel and Vitals were catalogued here once and are no
# longer offered. They are not retired either (disable_retired_extensions): an
# install that has one keeps it, installed and enabled, and only stops being
# checked and updated by our runs, because a remembered pack drops a UUID the
# catalogue no longer names.
#
# Status Tray replaced AppIndicator Support as the tray: two watchers on the one
# StatusNotifierItem bus would fight over every icon, so an update takes the old
# one away once the new one is in (replace_appindicator).
EXT_EXTRA_RECOMMENDED=(
    status-tray@keithvassallo.com
    tiling-assistant@leleat-on-github
    hotedge@jonathan.jdoda.ca
    kiwimenu@kemma
    copyous@boerdereinar.dev
    wiggly@mojarch
    joydesk@devwebeloper.github.io
)

EXT_EXTRA_ALL=(
    status-tray@keithvassallo.com
    tiling-assistant@leleat-on-github
    hotedge@jonathan.jdoda.ca
    kiwimenu@kemma
    copyous@boerdereinar.dev
    wiggly@mojarch
    joydesk@devwebeloper.github.io
    restartto@tiagoporsch.github.io
)

# Recommended extensions added after the pack memo existed. A remembered pack
# is an explicit list, so an update would never install something catalogued
# after it was written. install_extensions records the catalogue the pack was
# chosen from ($CONF_DIR/extension-catalog); an extension recommended now but
# absent from that record was never offered, so the resolver adds it. A memo
# written before the record existed is taken to have seen everything except
# these.
EXT_EXTRA_ADDED_LATER=(
    wiggly@mojarch
    status-tray@keithvassallo.com
    joydesk@devwebeloper.github.io
)

# Catalogued and installable, but never switched on by a pack.
#
# Joydesk is in no list of this kind on purpose. It is installed with the pack
# and left off like these, but what turns it on is the user's yes (--joydesk or
# the Extensions page, remembered as the `joydesk` memo), not a setting the
# installer made that it would undo, so the accent opt-in these arrays serve
# (disable_accent_overriders, aura-glass-ext's accent-from-wallpaper memo) must
# not touch it. See joydesk_choice.
EXT_NO_AUTO_ENABLE=()

# Active selection of extra extensions (defaults to recommended pack)
EXT_EXTRA=("${EXT_EXTRA_RECOMMENDED[@]}")

# Helper to describe an extension UUID
ext_description() {
    case "$1" in
        # The four the theme is built out of. They had no entry here while this
        # was only read for the optional tiers; the settings window lists them
        # too, and a row titled with a bare UUID is not a description.
        user-theme@gnome-shell-extensions.gcampax.github.com)
            printf 'User Themes — lets the shell load a theme from your home directory' ;;
        blur-my-shell@aunetx)
            printf 'Blur My Shell — the blur behind windows, popups and the panel' ;;
        custom-osd@neuromorph)
            printf 'Custom OSD — the volume and brightness popup' ;;
        aura-glass-blur@aura-glass.local)
            printf 'Aura Glass helper — adaptive performance profile menu and per-app blur toggle' ;;
        status-tray@keithvassallo.com)
            printf 'Status Tray — System tray icons (Steam, Discord, Slack, etc.)' ;;
        tiling-assistant@leleat-on-github)
            printf 'Tiling Assistant — Window snap assist and 2x2 quarter tiling' ;;
        hotedge@jonathan.jdoda.ca)
            printf 'Hot Edge — Triggers dock/overview by touching bottom screen edge' ;;
        kiwimenu@kemma)
            printf 'Kiwi Menu — macOS-style Applications menu on left of top bar' ;;
        copyous@boerdereinar.dev)
            printf 'Copyous — Modern clipboard history manager with preview' ;;
        wiggly@mojarch)
            printf 'Wiggly — Shake the mouse to magnify the cursor and find it' ;;
        joydesk@devwebeloper.github.io)
            printf 'Joydesk — Use a game controller on the desktop and lock screen' ;;
        restartto@tiagoporsch.github.io)
            printf 'Restart To — Adds UEFI/BIOS reboot entries in power menu' ;;
        *)
            printf '%s' "$1" ;;
    esac
}

preflight() {
    step "Checking the session"

    [ -n "${BASH_VERSION:-}" ] || die "run this with bash, not sh"

    local desktop="${XDG_CURRENT_DESKTOP:-}"
    case "$desktop" in
        *GNOME*) ok "GNOME session detected ($desktop)" ;;
        '')      warn "XDG_CURRENT_DESKTOP is unset — cannot confirm this is GNOME" ;;
        *)       die "this is a GNOME desktop theme, but the session is '$desktop'" ;;
    esac

    GNOME_MAJOR="$(gnome_major)" || die "gnome-shell not found"
    if [ "$GNOME_MAJOR" -lt 48 ]; then
        die "GNOME $GNOME_MAJOR is older than this project supports (48+)"
    elif [ "$GNOME_MAJOR" -gt 51 ]; then
        warn "GNOME $GNOME_MAJOR is newer than this was tested against (48-51)"
    fi
    ok "GNOME Shell $GNOME_MAJOR"

    if [ "${XDG_SESSION_TYPE:-}" = x11 ]; then
        warn "X11 session — Blur My Shell is far less reliable here than on Wayland"
    fi

    detect_distro
    case "$DISTRO_FAMILY" in
        arch)    ok "$DISTRO_PRETTY (arch family)" ;;
        *)       warn "$DISTRO_PRETTY — untested family '$DISTRO_FAMILY', continuing anyway" ;;
    esac

    run mkdir -p "$CONF_DIR" "$BACKUP_DIR" "$SRC_CACHE" "$EXT_DIR"

    # Before anything is applied, and only ever the first time: this is what
    # --icons original and --cursors original restore to. Idempotent after that,
    # like the backup_once calls in install_theme.
    gsettings_backup_once org.gnome.desktop.interface icon-theme icon-theme
    gsettings_backup_once org.gnome.desktop.interface cursor-theme cursor-theme
    gsettings_backup_once org.gnome.desktop.interface cursor-size cursor-size
}

# ------------------------------------------------------------------- theme --

install_theme() {
    step "Installing the GTK + shell theme"

    local src="$SRC_CACHE/GNOME-macOS-Tahoe"
    clone_pinned "$THEME_REPO" "$THEME_REF" "$src"

    # Back up whatever libadwaita override was there before we overwrite it.
    # Three of these are called gtk.css, hence the explicit backup names.
    backup_once "$HOME/.config/gtk-4.0/gtk.css"      "$BACKUP_DIR" "gtk4-gtk.css"
    backup_once "$HOME/.config/gtk-4.0/gtk-dark.css" "$BACKUP_DIR" "gtk4-gtk-dark.css"
    backup_once "$HOME/.config/gtk-3.0/gtk.css"      "$BACKUP_DIR" "gtk3-gtk.css"

    # Upstream backs up anything already sitting on its target name, which is
    # how ~/.themes filled up with Tahoe-Dark.backup.<timestamp> copies that
    # nothing ever collected. We rename its output away on every run, so the
    # target is normally clear already; clearing it here makes that certain.
    run rm -rf "$HOME/.themes/$UPSTREAM_THEME_NAME"

    # -d installs the dark theme into ~/.themes, -la writes the libadwaita
    # override into ~/.config/gtk-4.0. Both are per-user, so this needs no
    # root. </dev/null keeps its gum prompts quiet.
    # sassc is deprecated and Dart Sass is its successor, but the pinned
    # upstream installer looks for `sassc` by name and would offer to install
    # it. Where only `sass` exists, a `sassc` of our own on its PATH forwards
    # the same `IN OUT` call (lib/distro.sh, REQUIRED_CMDS).
    local sass_shim=""
    if ! have sassc && have sass; then
        sass_shim="$SRC_CACHE/sassc-shim"
        if [ "${DRY_RUN:-0}" != 1 ]; then
            mkdir -p "$sass_shim"
            printf '#!/bin/sh\nexec sass --no-source-map "$@"\n' > "$sass_shim/sassc"
            chmod +x "$sass_shim/sassc"
        fi
        info "sassc not found — compiling with Dart Sass"
    fi

    info "running base theme installer (dark + libadwaita override)"
    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: $src/install.sh -d -la"
    else
        ( cd "$src" && PATH="${sass_shim:+$sass_shim:}$PATH" ./install.sh -d -la ) >/dev/null 2>&1 </dev/null \
            || die "the base theme installer failed"
    fi

    [ "${DRY_RUN:-0}" = 1 ] || [ -d "$HOME/.themes/$UPSTREAM_THEME_NAME" ] \
        || die "expected ~/.themes/$UPSTREAM_THEME_NAME after install, but it is not there"

    # Renamed before it is backed up or spliced, so every path from here on —
    # including the backup below — refers to the theme under our own name.
    adopt_theme_dir
    ok "$THEME_NAME installed"

    backup_once "$HOME/.themes/$THEME_NAME/gnome-shell/gnome-shell.css" "$BACKUP_DIR" "gnome-shell.css"
}

# -------------------------------------------------------------- extensions --

finish() {
    # Here rather than beside install_gui in the main sequence, because this is
    # the one thing that is about the logout below rather than about the
    # install: everything that reaches finish() ends with one, and nothing that
    # skips finish() — --settings-only, --deps-only — needs one.
    install_first_open_autostart
    step "Done"
    cat <<EOF

    Log out and back in. Extensions cannot be loaded into a running shell on
    Wayland, so the top bar, the blur and the quick settings will only look
    right on the next session. Aura Glass will open itself once when you get
    back, so you can see what landed — after that it stays out of the way.

    Afterwards:
      aura-glass-apply          re-apply the CSS (needed after any theme update)
      ./uninstall.sh            put everything back

    If ~/.local/bin is not on your PATH, add it:
      fish_add_path ~/.local/bin        # fish
      export PATH="\$HOME/.local/bin:\$PATH"   # bash / zsh

EOF
    # Before the logout question, so the progress window turns into its
    # checklist and log out screen while this terminal waits.
    progress_finish 0
    prompt_logout
}
