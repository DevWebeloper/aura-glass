#!/usr/bin/env python3
"""aura-glass settings — retune an installed aura-glass without the terminal.

    aura-glass-settings

Every control here is a flag install.sh already had. This window reads the
current answer out of ~/.config/aura-glass, shows it, and on Apply runs

    install.sh --settings-only --yes <only the flags that changed>

rather than writing any theme file itself. That division is deliberate: the
precedence between a flag, a $CONF_DIR memo and a default is intricate — see the
resolution block in install.sh and the apply_* functions in lib/steps-dconf.sh —
and a GUI with its own copy of it would drift from the installer within one
release. Passing only what changed means every untouched setting is resolved by
exactly the code that resolved it last time.

--settings-only is what makes that safe to drive from a window: it reapplies the
dconf preset, the CSS and the gsettings, and skips the theme, the extensions and
everything that wants root (GDM). So Apply needs no
password and no terminal to answer a prompt in.

The icon pack, the pointer and the interface font are the exceptions, and only
when a row here has actually been changed: asking for a different one is asking
for it to be installed. Anything already on disk applies instantly — all three
steps skip when it is there — and anything that is not gets fetched, which is
why each of those rows says so. A flagless --settings-only still touches the
network not at all.

Accent is here, but as one of nine names install.sh understands rather than a
colour picker, because it is not this project's setting to own — the shell CSS
reads -st-accent-color and the GTK CSS reads @accent_bg_color, so
Settings -> Appearance already recolours the desktop live. The row exists to keep
the remembered value in step; the button beside it goes to the real thing.

Nor is a custom hex on offer, which looks like an omission and is not: -st-
accent-color is a read-only keyword backed by a nine-value C enum, so a hex
would reach every app window and none of the shell. tokens/tokens.sh has the
long version.

Not everything here rides on Apply. Three kinds of thing cannot:

  the extensions       instant, reversible and unprivileged, but not settings
                       install.sh resolves — so they apply as they are clicked,
                       through bin/aura-glass-ext
  the packages page    a filesystem delete for a pack under $HOME, with no flag
                       or memo behind it; and for one under /usr, a package
                       manager command handed to a terminal, because those
                       files are a package's and deleting them out from under
                       it would leave its database describing files that are
                       gone
  anything root        the dependency install, the login screen, the
                       monitor sync, the uninstall scopes

The last of those used to be absent for a good reason: sudo down a pipe that
nothing can type into blocks forever. The answer is not to run it here but to
open a terminal that has a keyboard attached, which is what run_in_terminal
does — and to say so, rather than starting something that would silently
decline. Those rows report the last state this window read, not a live one:
a spawned terminal is deliberately not waited on, so there is nothing to wait
for.

One thing on the per-app page is not a setting anyone is asked for. This
window's own wm_class is pinned onto the blur allow list and taken off the
block list on every install.sh run, and shown here already pinned, because the
window that explains the glass cannot be the one window without it — unblurred
it argues for an effect while demonstrating its absence. apply_app_blur in
lib/steps-dconf.sh is the copy that reaches dconf; pin_self_allow below is the
copy that decides what the lists here say, so that they say what the next run
will install rather than what the memos hold. That is also why every popup this
window opens is a window: an Adw.Dialog is drawn inside its parent, and Blur My
Shell blurs behind toplevels, so a sheet had the settings page behind it rather
than the desktop — and a sheet is pinned to the middle of what it covers, which
the apply log and the confirmations have as much reason to be dragged off as
the tint picker does.
"""
import fnmatch
import hashlib
import json
import math
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import threading

from preview_queue import PreviewQueue
import wallpaper_palette

import cairo
import gi

gi.require_version("Adw", "1")
gi.require_version("GdkPixbuf", "2.0")
gi.require_version("Gtk", "4.0")
from gi.repository import (Adw, Gdk, GdkPixbuf, Gio, GLib,  # noqa: E402
                           GObject, Gtk, Pango)

APP_ID = "io.github.DevWebeloper.AuraGlassSettings"

# This window's own wm_class, which is also what its desktop entry declares as
# StartupWMClass (see lib/steps-gui.sh).
#
# It is pinned onto the allow list and taken off the block list whenever there
# is any window blur at all, so the one window whose job is to show you the
# glass is never the one window without it. apply_app_blur in
# lib/steps-dconf.sh is the copy that reaches dconf; the copy here exists so
# the lists this window shows are the lists the next run will install, rather
# than the raw memos it is about to change.
SELF_WM_CLASS = APP_ID

CONF_DIR = os.path.join(GLib.get_user_config_dir(), "aura-glass")

# The id of the feature list the What's new window shows. Kept by hand, not
# derived from the installed version: that is never persisted, and a checkout
# on main reads v0.4.4+N, which changes with every commit. Bump it when the list
# changes and the window opens once more.
WHATS_NEW_ID = "0.4.5"
WHATS_NEW_SEEN = os.path.join(CONF_DIR, "whats-new-seen")
CHRISTMAS_WALLPAPER = os.path.expanduser(
    "~/.local/share/backgrounds/aura-glass/hex-and-sticky-christmas.jpg")
# The extension the What's new window can switch, by the UUID the catalogue
# (bin/aura-glass-ext list) knows it by.
JOYDESK_UUID = "joydesk@devwebeloper.github.io"

# Accents in the order install.sh lists them, with the default first so the row
# reads as "purple, and eight others" rather than as an alphabetical list.
ACCENTS = ["purple", "blue", "teal", "green", "yellow", "orange", "red", "pink",
           "slate"]

# (id, title, subtitle). The radius rows describe what moves rather than naming
# pixel values: the eight numbers per preset are not a thing to read in a
# subtitle, and tokens/tokens.sh is where they belong.
#
# Seven of them, running from square to one step above the shipped look, plus
# a libadwaita match. `pill` used to be the top of this list at 46px and is
# gone; tokens.sh records why, and still resolves the name so an old memo
# installs.
RADIUS_PRESETS = [
    ("flat", "Flat", "6px windows"),
    ("sharp", "Sharp", "10px windows, 8px menus"),
    ("adwaita", "Adwaita", "12px, like a plain GTK4 app"),
    ("soft", "Soft", "16px windows"),
    ("medium", "Medium", "22px windows"),
    ("default", "Default", "30px windows, the theme's own"),
    ("rounded", "Rounded", "38px windows, the roundest"),
]

# What a retired preset resolves to, for a $CONF_DIR memo written before it was
# retired. The same mapping radius_preset_values() in tokens/tokens.sh keeps,
# for the same reason — the window reads that memo directly and would otherwise
# fail on a name its own table no longer has.
RADIUS_PRESET_ALIASES = {"pill": "rounded"}

# The eight slots (seven have a row), in the order --radius-custom takes them, which is
# tools/token_manifest.py's RADIUS_TOKENS order.
#
# The bounds and the preset rows below are the same numbers as radius_bounds()
# and radius_preset_values() in tokens/tokens.sh, written twice. That is the
# arrangement tokens.sh itself describes and defends for the CSS — the values
# live literally where they are used, and a checker makes the duplication
# checked rather than trusted. tools/check-gui-radius.py is that checker for
# this copy.
#
# Button's bound is (4, 9999) to match radius_bounds() exactly — 9999 is the
# sentinel every preset but the curated pixel ones ships, so a bound short of
# it would make the shipped value unreachable by hand. The spin row a person
# actually turns is narrower: see BUTTON_SPIN_MAX below.
RADIUS_SURFACES = [
    ("window", "Windows", 6, 38,
     "Every app window, the blur behind it, and workspaces in the overview"),
    ("menu", "Menus", 5, 32,
     "Right-click menus and app menus"),
    ("quick_settings", "Quick Settings", 6, 40,
     "The system menu and calendar — grouped with menus, but larger"),
    ("notification", "Notifications", 4, 26,
     "Banners as they arrive, and the stack in the calendar"),
    ("dialog", "Dialogs", 4, 26,
     "Log out, restart, power off, Alt+Tab and the workspace switcher"),
    ("popup", "Other popups", 4, 26,
     "Anything the more specific ones above don't claim"),
    # No row: unused since KI-48 (switchers follow TOKEN_RADIUS_DIALOG, so the
    # Dialogs row rounds Alt+Tab and the workspace switcher); kept so older memos
    # and flags still parse. The slot stays in --radius-custom and the presets,
    # and the page carries its value through unchanged (RADIUS_HIDDEN).
    ("osd", "Window switcher", 2, 16, ""),
    ("button", "Buttons", 4, 9999,
     "Apply, Save and every other labelled button — pill-shaped by default"),
]

# The surface without a row, see its entry above.
RADIUS_HIDDEN = "osd"

# The spin row's own ceiling for the button surface. 9999 is a shape, not a
# pixel count worth a slider — past roughly half a button's own height every
# radius already reads as the same full capsule, so the row only needs to
# reach past that, and "Pill-shaped buttons" is what asks for the sentinel
# itself.
BUTTON_SPIN_MAX = 32

RADIUS_PRESET_VALUES = {
    "flat":    (6, 5, 6, 4, 4, 4, 2, 4),
    "sharp":   (10, 8, 10, 6, 6, 6, 4, 6),
    "adwaita": (12, 12, 18, 12, 12, 12, 12, 6),
    "soft":    (16, 14, 17, 10, 10, 10, 6, 8),
    "medium":  (22, 19, 24, 15, 15, 15, 9, 10),
    "default": (30, 26, 33, 20, 20, 20, 12, 9999),
    "rounded": (38, 32, 40, 26, 26, 26, 16, 9999),
}

# --app-transparency takes anything from 70% to 100%; install.sh clamps below 70
# because past that the text stops being readable over a bright wallpaper. The
# bar covers that whole range rather than offering the three buckets alone.
TRANSPARENCY_MIN = 70
TRANSPARENCY_MAX = 100

# The three levels that have been looked at on a screen, marked on the bar so
# they can be found again. install.sh snaps to them: a value that rounds to
# their actor opacity is pulled onto the bucket, so 94% installs as 95% and the
# bar shows 95 after Apply re-reads the memo. That is the truth rather than a
# rounding error, which is why nothing here tries to hide it.
#
# One word each, and no percentage. They used to read "82%\ndeep" over two
# lines, which put three numbers along a bar that was already drawing a fourth —
# the live readout — on top of them. The number moved to the row's own suffix,
# where it has somewhere to be, and these say the thing the number does not.
TRANSPARENCY_MARKS = [
    (82, "deep"),
    (90, "balanced"),
    (95, "subtle"),
]

# How near a mark a drag has to end to be taken as meaning it. Under the arrow
# key's step in both cases, so the keyboard can always walk off a mark.
TRANSPARENCY_SNAP = 1

OSD_OPACITY_MIN = 10
OSD_OPACITY_MAX = 100
OSD_OPACITY_MARKS = [
    (60, "default"),
]
OSD_OPACITY_SNAP = 2

# Byte-identical on both glass tabs, and kept as one constant rather than two
# copies of a sentence: shortening one without the other would visibly desync
# the two tabs' Opacity rows.
OPACITY_SUBTITLE = "Lower is more see-through. 70% is the lowest"

# The three answers the "Blur behind windows" row offers, which are
# install.sh's APP_BLUR_SCOPE values and the ones both wizards ask about.
WINDOW_BLUR_CHOICES = [
    ("all", "All apps", "Includes browsers. Heavy on the GPU"),
    ("gtk", "GTK apps only", "GNOME apps only. Lighter on the GPU"),
    ("none", "Off", "See-through windows, no blur"),
]

# The popup-blur switch's subtitle. Notifications ride on it since Blur My
# Shell v76, which blurs a banner through the popup component.
POPUP_BLUR_SUBTITLE = "Menus, Quick Settings, notifications and the top bar"

# --blur-strength scales every blur radius at once. The bounds are
# BLUR_STRENGTH_MIN and BLUR_STRENGTH_MAX in lib/steps-dconf.sh, which is where
# the reasoning for them is; 100 is the tuned set and the default.
BLUR_STRENGTH_MIN = 25
BLUR_STRENGTH_MAX = 200

# Marks on that bar. Percentages of the tuned radii, so the words are relative
# to what the theme ships rather than absolute descriptions of a blur.
BLUR_STRENGTH_MARKS = [
    (50, "crisp"),
    (100, "tuned"),
    (150, "soft"),
]

BLUR_STRENGTH_SNAP = 4

# --blur-brightness lights every blur at once, as a percentage of each
# pipeline's tuned brightness. The bounds are BLUR_BRIGHTNESS_MIN and
# BLUR_BRIGHTNESS_MAX in lib/steps-dconf.sh, which is where the reasoning for
# them is; 100 is the tuned set and the default.
BLUR_BRIGHTNESS_MIN = 50
BLUR_BRIGHTNESS_MAX = 100
# The user asked for a maximized static blur that can go fully black; the floor
# exists for the other surfaces only (0 allows fully black).
MAXIMIZED_BRIGHTNESS_MIN = 0


def surface_brightness_min(sid=None):
    # 0 allows maximized static blur to go fully black; the floor exists for other surfaces
    return MAXIMIZED_BRIGHTNESS_MIN if sid == "maximized" else BLUR_BRIGHTNESS_MIN

BLUR_BRIGHTNESS_MARKS = [
    (70, "dim"),
    (100, "tuned"),
]

BLUR_BRIGHTNESS_SNAP = 4

# The adaptive profiles `aura-glass-adaptive profile` takes, in the words the
# top bar menu uses (_profileLabels in the helper extension.js).
ADAPTIVE_PROFILES = [
    ("auto", "Auto"),
    ("full", "Glass"),
    ("performance", "Lite"),
]

# --popup-opacity, in the windows' own unit: POPUP_OPACITY_MIN and
# POPUP_OPACITY_MAX in lib/steps-css.sh, the same range as the windows' bar.
POPUP_OPACITY_MIN = 70
POPUP_OPACITY_MAX = 100

# --panel-height, the top bar's height in logical pixels. PANEL_HEIGHT_MIN,
# PANEL_HEIGHT_MAX, PANEL_HEIGHT_THEME and PANEL_HEIGHT_GNOME in
# lib/steps-css.sh, which is where the reasoning for them is: 40 is what the
# theme draws, 32 is GNOME's own bar and what the reset button goes back to.
PANEL_HEIGHT_MIN = 24
PANEL_HEIGHT_MAX = 48
PANEL_HEIGHT_THEME = 40
PANEL_HEIGHT_GNOME = 32

PANEL_HEIGHT_MARKS = [
    (PANEL_HEIGHT_GNOME, "GNOME"),
    (PANEL_HEIGHT_THEME, "Aura"),
]

# The surfaces that can step out of the main blur amount and brightness, as
# BLUR_SURFACES in lib/steps-dconf.sh names them: (id, title, subtitle). The id
# names the memos and the flags (--window-blur-strength, --window-brightness).
BLUR_SURFACES = [
    ("window", "Windows", "Behind app windows"),
    ("popup", "Popups & notifications",
     "Menus, Quick Settings and notifications"),
    # No top bar row: the bar shares the overview's blur, so it follows this
    # one (dconf/core.ini, above [blur-my-shell/panel]).
    ("lockscreen", "Lock screen", "Also the overview and the top bar"),
    # After window, whose bars it reads: its "main" follows those.
    ("maximized", "Maximized windows", "While their blur is static"),
]

# A surface whose "main" is another surface's answer rather than the main bar's,
# as apply_blur_pipelines in lib/steps-dconf.sh resolves it.
SURFACE_FOLLOWS = {"maximized": "window"}

# The two brightness memos an earlier release wrote under other names, and the
# values it wrote by default — read as `main`, as surface_brightness_legacy in
# lib/steps-dconf.sh reads them.
SURFACE_BRIGHTNESS_LEGACY = {
    "window": ("window-brightness", ("100",)),
    "popup": ("popup-brightness", ("100", "115")),
}

# --maximized-panel-brightness, the top bar over a maximized window: 0 solid
# black, 100 clear glass. MAXIMIZED_PANEL_BRIGHTNESS_MIN, _MAX and _SHIPPED in
# lib/steps-css.sh, where the reasoning is; 40 is the sheet's 60% black.
MAXIMIZED_PANEL_BRIGHTNESS_MIN = 0
MAXIMIZED_PANEL_BRIGHTNESS_MAX = 100
MAXIMIZED_PANEL_BRIGHTNESS_SHIPPED = 40

# --maximized-opacity, how much of the static blur shows: 0 clear, 100 whole.
# MAXIMIZED_OPACITY_MIN, _MAX and _SHIPPED in lib/steps-dconf.sh hold the shell copy.
MAXIMIZED_OPACITY_MIN = 0  # 0 is clear glass (no static blur)
MAXIMIZED_OPACITY_MAX = 100  # 100 is whole static blur
MAXIMIZED_OPACITY_SHIPPED = 100  # 100 is shipped default

MAXIMIZED_PANEL_BRIGHTNESS_MARKS = [
    (MAXIMIZED_PANEL_BRIGHTNESS_MIN, "black"),
    (MAXIMIZED_PANEL_BRIGHTNESS_SHIPPED, "tuned"),
    (MAXIMIZED_PANEL_BRIGHTNESS_MAX, "clear"),
]

# --window-, --notification- and --menu-animation-speed, as a percentage of
# GNOME's own pace. ANIMATION_SPEED_MIN, _MAX and _SHIPPED in
# lib/steps-dconf.sh, where the reasoning is; the helper extension keeps a
# third copy. Keyed by the memo's first word, which is also the registry key
# the Animations page files each bar under.
ANIMATION_SPEED_MIN = 50
ANIMATION_SPEED_MAX = 300
ANIMATION_SPEED_SHIPPED = 100
ANIMATION_SPEED_KINDS = ("window", "notification", "menu")
# GNOME's own duration at 100%, in ms, for the readout beside each bar:
# WINDOW_ANIMATION_TIME in windowManager.js, ANIMATION_TIME in messageTray.js
# and POPUP_ANIMATION_TIME in boxpointer.js. The shell's other window effects
# (minimize 200, destroy 150) scale by the same factor from their own base.
ANIMATION_BASE_MS = {"window": 250, "notification": 200, "menu": 150}

ANIMATION_SPEED_MARKS = [
    (ANIMATION_SPEED_MIN, "slower"),
    (ANIMATION_SPEED_SHIPPED, "GNOME"),
    (ANIMATION_SPEED_MAX, "faster"),
]

# What both tint memos hold, and the shipped answer for each. Black is not a
# colour anyone picked — it is the sheets as written, which is why choosing it
# again restores them byte-for-byte rather than approximately.
HEX_COLOR = re.compile(r"^#[0-9a-f]{6}$")
TINT_DEFAULT = "#000000"

# What a surface with a colour of its own holds while it has none. A value
# rather than an absence, so that asking for it is how a colour is undone. See
# apply_surface_tint_colors in lib/steps-css.sh.
TINT_MAIN = "main"

# The surfaces GlassStudio can open, in the order its chips show them. "all" is not a
# memo: it writes the two tints together and hands back the surfaces that
# follow them. It leaves the top bar over the desktop clear, because clear is
# what that bar is rather than a colour it follows.
TINT_TARGETS = (
    ("all", "Everything", "Windows, shell, dock and the shaded top bar"),
    ("app", "Windows", "GTK and libadwaita windows"),
    ("shell", "Shell", "Menus, Quick Settings, notifications and dialogs"),
    ("dock", "Dock & search", "The overview's dock and search"),
    ("panel", "Top bar", "The top bar over the desktop"),
    ("maximized", "Maximized top bar", "The top bar over a maximized window"),
)


def level_to_percent(level):
    """A memo value ("0.90") as a bar position (90)."""
    try:
        pct = round(float(level) * 100)
    except (TypeError, ValueError):
        return 90
    return max(TRANSPARENCY_MIN, min(TRANSPARENCY_MAX, pct))


def percent_to_level(percent):
    """A bar position (90) as the argument install.sh takes ("0.90")."""
    return "%.2f" % (percent / 100.0)


# Icon packs install.sh understands. Colloid follows the accent, so it is one
# entry rather than nine; Reversal ships a colour per accent and is named for the
# one it is built with. "Default" is --no-icons: the pack on the system now,
# whatever it is and wherever it was set from, left alone — and remembered, so
# every later run leaves it alone too rather than putting a pack back over a
# choice made in GNOME Tweaks or anything else since.
# "Default" and "Original" are different answers and both are worth having.
# Default is a choice not to touch whatever is set right now, whatever that is —
# which after one install is this theme's own pack. Original goes back to what
# the machine had before aura-glass first ran on it, from the snapshot
# gsettings_backup_once takes in preflight.
ICON_PACKS = [
    ("colloid", "Colloid", "Colourful folder icons"),
    ("reversal", "Reversal", "Round macOS-style icons. Recommended"),
    ("hatter", "Hatter", "Rounded squares in your accent colour"),
    ("keep", "Default", "Don't change"),
    ("original", "Original", "What you had before Aura Glass"),
]

# The colour the icons are built in, which is not the accent. install.sh has
# always taken it as part of --icons (reversal-purple), and takes it for Colloid
# now too — so this is one flag with two halves rather than a second setting.
#
# Each pack names its own colours. Colloid's are given in accent terms because
# accent_to_colloid_arg already translates them into Colloid's own spelling,
# where blue is "default" and slate is "grey"; naming them Colloid's way here
# would be a second copy of that mapping. Reversal's are its own, and are not
# the accent list — it ships browns and greys the accents do not, and no teal,
# yellow or slate.
ICON_COLOR_FOLLOW = ("", "Match the accent", "Follows the accent")
ICON_COLORS = {
    "colloid": [ICON_COLOR_FOLLOW] + [(a, a.capitalize(), "") for a in ACCENTS],
    "reversal": [ICON_COLOR_FOLLOW] + [
        (c, c.capitalize(), "") for c in
        ("default", "black", "blue", "brown", "cyan", "green", "grey",
         "lightblue", "orange", "pink", "purple", "red")],
    # Hatter's nine are the accents under the accents' own names, plus a tenth
    # no accent reaches. install.sh capitalises them on the way to the directory
    # name, so they are lowercase here like every other pack's.
    "hatter": [ICON_COLOR_FOLLOW] + [(a, a.capitalize(), "") for a in ACCENTS]
              + [("yaru", "Yaru", "")],
    # Neither of these is a pack with colours to pick from.
    "keep": [ICON_COLOR_FOLLOW],
    "original": [ICON_COLOR_FOLLOW],
}


def split_icons(value):
    """"colloid-teal" as ("colloid", "teal"). A bare family follows the accent."""
    if value in ("keep", "original"):
        return value, ""
    family, _, color = value.partition("-")
    if family not in ("colloid", "reversal", "hatter"):
        return value, ""
    if color not in [c[0] for c in ICON_COLORS[family]]:
        color = ""
    return family, color


def join_icons(family, color):
    """The other way, and the spelling install.sh's --icons takes."""
    if family in ("keep", "original") or not color:
        return family
    if family in ("colloid", "reversal", "hatter"):
        return "%s-%s" % (family, color)
    return family

CURSOR_PACKS = [
    ("adwaita", "Adwaita", "GNOME's default. Sharpest"),
    ("aosp", "AOSP", "Android pointers. Recommended"),
    ("mactahoe", "MacTahoe", "The macOS pointer set"),
    ("moga", "Aura Moga Neon", "Neon pointers in your accent colour"),
    ("keep", "Default", "Don't change"),
    ("original", "Original", "What you had before Aura Glass"),
]

# org.gnome.desktop.interface cursor-size, a separate key from the theme
# above and independent of it — see apply_cursor_size in lib/steps-dconf.sh.
# 32 is this project's recommendation at 1440p, the display it was looked at on;
# the wizards pick 24 at 1080p and 48 at 4K the same way (recommended_cursor_size
# in lib/common.sh). 24 is also GNOME's own shipped default, used when nothing
# has ever set the key.
CURSOR_SIZE_MIN = 16
CURSOR_SIZE_MAX = 128
CURSOR_SIZE_RECOMMENDED = 32
CURSOR_SIZE_GNOME = 24

# The four answers --font takes. The download size is in the subtitle for the
# same reason the setup wizard puts it on its rows: this is the one control in
# the window whose Apply can spend a minute on the network, and the size is the
# only warning of that anyone gets. A font already on the machine — installed
# here before, or by the distro — costs nothing and skips the download.
#
# "system" is not a font. It puts the three keys back to what they held before
# aura-glass first ran, which is what makes this row an undo rather than a
# fourth opinion. install.sh's apply_font is where that happens.
UPDATE_CHANNELS = [
    ("release", "Releases",
     "Tell me about new releases"),
    ("latest", "Latest commits",
     "Every change on main, and releases"),
]

FONTS = [
    ("system", "System default",
     "GNOME's default font"),
    ("misans", "MiSans",
     "Xiaomi's font, with Arabic. 7 MB download"),
    ("inter", "Inter",
     "Clean screen font. 34 MB download"),
    ("sf-pro", "San Francisco",
     "Apple's font. 49 MB download"),
]

# What install.sh calls the three answers. It was a dropdown once; it is two
# switches now, because it was never really one question — whether windows get a
# blur behind them at all, and whether that reaches past GTK and GNOME apps, are
# separate settings in install.sh (WANT_WINDOW_BLUR and APP_BLUR_SCOPE) and were
# only ever folded together here. This stays as the set of values Settings.scope
# is allowed to hold.
BLUR_SCOPES = ("gtk", "all", "none")

# The two modes, in the order the tabs show them.
GLASS_MODES = ["frosted", "performance"]

# Titlebar buttons. Two answers rather than the free string the key takes: see
# apply_window_buttons in lib/steps-dconf.sh for why the rest of what
# button-layout can express is not offered.
WINDOW_BUTTON_LAYOUTS = [
    ("", "Leave as it is", ""),
    ("close", "Close only", ""),
    ("all", "Minimize, maximize and close", ""),
]

# Titlebar button *style* — this project's own CSS, not a GNOME setting, so
# unlike the layout above it always has a value: "minimal" is what the base
# sheets already ship. Install-side: install_window_control_style in
# lib/steps-css.sh.
TITLEBUTTON_STYLES = [
    ("minimal", "Monochrome minimal",
     "Circle on hover, close turns red"),
    ("adwaita", "Adwaita discs",
     "GNOME's look, a grey circle on each"),
    ("material", "Material filled",
     "Solid circles, close always red"),
    ("flat", "Flat glyphs",
     "No circle, the icon lights up"),
]

# Quick Settings panel spacing — this project's own CSS (the un-prefixed
# shell-quick-settings-compact.css), so like the style above it always has a
# value: "normal" is what the numbered sheets already ship. Install-side:
# install_quick_settings_size in lib/steps-css.sh. Both options carry the same
# subtitle because _sync_subtitle writes the selected option's one into the
# row, and the sentence is about the choice, not about either answer.
QUICK_SETTINGS_SIZES = [
    ("normal", "Normal",
     "Compact uses less space around and between the tiles"),
    ("compact", "Compact",
     "Compact uses less space around and between the tiles"),
]

# The material on the glass. Install-side: apply_glass_style in
# lib/steps-dconf.sh, whose comment says which surfaces each style reaches, why
# liquid stays off the top bar and why it makes the dock's blur static.
# --system-icons. The same options, order and recommendation as both wizards.
SYSTEM_ICONS = [
    ("lucide", "Lucide", "Thin modern icons for sound, Wi-Fi, battery and more. Recommended"),
    ("pack", "From the icon pack", "Whatever the pack above draws"),
]

# --osd-style. The same options, order and recommendation as both wizards.
OSD_STYLES = [
    ("capsule", "Capsule", "A thick bar, where the popup has always been"),
    ("tab", "Top bar tab", "Hangs from the top bar, everything on one line"),
]

GLASS_STYLES = [
    ("frosted", "Frosted", "Blur alone"),
    ("liquid", "Liquid",
     "The dock's edges bend the view like a lens"),
    ("vibrant", "Vibrant",
     "Richer, brighter colours behind the top bar and overview"),
    ("tinted", "Tinted",
     "Top bar and overview take your accent colour"),
    ("smoked", "Smoked",
     "Darker top bar and overview, easier to read"),
]

# Appearance selectors share one small piece of row metadata.  Icon colour is
# the only dependent list today: the family decides which variants it can
# offer.  The other rows are still registered here so rebuilding Appearance
# refreshes their current value, subtitle and enabled state through the same
# path rather than leaving a second, almost-identical resolver beside icons.
#
# "has-variants" deliberately makes the colour row unavailable for Default and
# Original: their one Match the accent entry is a placeholder, not a colour
# setting.  Cursor Default/Original and the titlebar's empty "leave it" value
# remain ordinary choices, so their installer flags keep their existing meaning.
CONTEXTUAL_CHOICE_METADATA = {
    "icons": {"enabled_when": "available"},
    "icon_color": {"enabled_when": "has-variants"},
    "cursors": {"enabled_when": "available"},
    "window_buttons": {"enabled_when": "available"},
    "titlebutton_style": {"enabled_when": "available"},
    "quick_settings_size": {"enabled_when": "available"},
    "glass_style": {"enabled_when": "available"},
}

# The sidebar: (id, title, icon, builder method), in the order shown.
#
# Order is not only presentation — the builders run in it, and a page whose
# widgets another page's builder reads has to come first. Glass before Blur
# and Blur before Apps are the live cases: the Blur page's banner asks the
# Glass page's mode tabs which mode is being asked for, and the per-app list
# asks the Blur page's rows which list is active.
# ident, title, icon, builder, sidebar group. Two groups rather than one
# flat list: Appearance is everything that changes what the desktop looks
# like, System is everything about the install itself. A page with more
# than one kind of thing on it splits into tabs (_tab_stack) rather than
# growing past a screen, so the sidebar names what each page is for and a
# page never has to be scrolled to find what it holds. Uninstall carries no
# group — it is still built into the stack (_reload and _mark_dirty still
# need every widget to exist), but it does not get a sidebar row, because a
# destructive page has no business sitting in the same list as Look used to.
# The primary menu opens it instead; see _open_uninstall.
NAV_SECTIONS = [
    ("glass", "Glass", "weather-fog-symbolic", "_build_glass_page",
     "Appearance"),
    ("animations", "Animations", "media-playback-start-symbolic",
     "_build_animations_page", "Appearance"),
    ("appearance", "Appearance", "applications-graphics-symbolic",
     "_build_appearance_page", "Appearance"),
    ("game", "Game mode", "input-gaming-symbolic", "_build_game_mode_page",
     "Appearance"),
    ("radius", "Corner rounding", "circle-outline-thick-symbolic",
     "_build_radius_page", "Appearance"),
    ("apps", "Per-app blur", "view-list-symbolic", "_build_apps_page",
     "Appearance"),
    ("extensions", "Extensions", "application-x-addon-symbolic",
     "_build_extensions_page", "System"),
    ("packages", "Packages", "package-x-generic-symbolic",
     "_build_packages_page", "System"),
    ("system", "System", "emblem-system-symbolic", "_build_system_page",
     "System"),
    ("updates", "Updates", "software-update-available-symbolic",
     "_build_updates_page", "System"),
    ("uninstall", "Uninstall", "user-trash-symbolic", "_build_uninstall_page",
     None),
]

# Extra words each page answers to, beyond its own sidebar title, so a search
# for "icon pack" lands on Appearance and "gdm" lands on System without either
# word appearing in NAV_SECTIONS. Hand-kept rather than walked off the built
# widgets: several of these pages are not Adw.PreferencesPage at all — Glass
# is two tabs in a Box, System mixes custom rows with a refresh button — so
# a generic tree-walk would have to guess at each one's shape rather than
# simply saying what is on it, the same trade-off EXT_TIERS already makes
# elsewhere in this file.
SEARCH_INDEX = {
    "glass": ["frosted", "performance", "blur", "tint", "opacity", "dock",
             "search", "colour", "color", "maximized",
             "transparency", "popup blur", "window blur", "scope",
             "notification", "notifications", "banner", "brightness",
             "top bar", "panel", "height", "lock screen", "advanced"],
    "animations": ["animation", "speed", "fast", "slow", "smooth", "motion",
                   "minimize", "maximize", "open", "close"],
    "appearance": ["accent", "colour", "color", "font", "icon", "cursor",
                  "pointer", "cursor size", "pointer size", "titlebar",
                  "window buttons", "colloid", "reversal", "hatter",
                  "mactahoe", "aosp", "traffic lights", "button style",
                  "close button", "tray", "indicator", "top bar icon",
                  "quick settings", "quick settings size", "compact",
                  "volume", "device name", "speaker", "osd", "popup design",
                  "capsule", "tab", "save", "load", "export", "import",
                  "undo", "look", "backup"],
    "game": ["gamescope", "gamepad", "game sound", "steam", "joydesk",
             "controller", "paused apps", "keep apps", "combo"],
    "radius": ["corner", "rounding", "square", "rounded", "pill"],
    "apps": ["allow", "block", "per-app", "whitelist", "blacklist",
             "patterns", "wildcard", "window class",
             "games", "fullscreen games", "blur this app", "window menu",
             "adaptive profile", "profile", "auto"],
    "extensions": ["gnome extensions", "blur my shell", "space-bar",
                  "custom osd", "open bar"],
    "packages": ["icon pack", "cursor pack", "remove pack", "disk"],
    "system": ["gdm", "login screen", "monitor", "password", "sudo",
              "check installation", "verify"],
    "updates": ["release", "version", "changelog", "history", "tag",
                "downgrade", "maintenance", "update check", "notification",
                "repair", "reapply", "reinstall", "reset", "defaults",
                "dependencies"],
    "uninstall": ["remove", "revert", "delete"],
}

# Which tab of a tabbed page (_tab_stack) a search word is on, so the search
# opens the tab and not only the page. A word not listed here leaves the page
# on whichever tab it was showing. Every word here is also in SEARCH_INDEX
# under the same page, which is what found the page in the first place.
SEARCH_TABS = {
    "appearance": {
        "look": ["accent", "colour", "color", "font", "volume", "device name",
                 "speaker", "save", "load", "export", "import", "undo", "look",
                 "backup"],
        "packs": ["icon", "cursor", "pointer", "colloid", "reversal",
                  "hatter", "mactahoe", "aosp"],
        "bars": ["titlebar", "window buttons", "traffic lights",
                 "button style", "close button", "tray", "indicator",
                 "top bar icon", "quick settings", "quick settings size",
                 "compact"],
    },
    "apps": {
        "apps": ["allow", "block", "per-app", "whitelist", "blacklist",
                 "blur this app", "window menu"],
        "patterns": ["patterns", "wildcard", "window class"],
        "games": ["games", "fullscreen games", "adaptive profile", "profile",
                  "auto"],
    },
}

# install.sh flag -> (page ident, plain-words label), for the "N changes
# pending" popover and the sidebar's dirty dots. Read off flags_against's own
# output rather than folded into it: several of its flags carry a value that
# is not this table's business (--accent purple, --app-transparency 0.90),
# and building the label list from a separate table here is simpler and less
# risky than turning flags_against's own precedence logic — mode baselines,
# custom-vs-preset radius, the scope/level coupling — into data it would have
# to read back out of.
FLAG_LABELS = {
    "--accent": ("appearance", "Accent colour"),
    "--icons": ("appearance", "Icon pack"),
    "--no-icons": ("appearance", "Icon pack"),
    "--cursors": ("appearance", "Pointer"),
    "--no-cursors": ("appearance", "Pointer"),
    "--cursor-size": ("appearance", "Pointer size"),
    "--font": ("appearance", "Interface font"),
    "--window-buttons": ("appearance", "Titlebar buttons"),
    "--titlebar-button-style": ("appearance", "Titlebar button style"),
    "--quick-settings-size": ("appearance", "Quick Settings size"),
    "--glass-style": ("glass", "Glass style"),
    "--liquid-windows": ("glass", "Glass style behind app windows"),
    "--no-liquid-windows": ("glass", "Glass style behind app windows"),
    "--panel-height": ("glass", "Top bar height"),
    "--fullscreen-blur": ("glass", "Blur fullscreen windows"),
    "--no-fullscreen-blur": ("glass", "Blur fullscreen windows"),
    "--maximized-blur": ("glass", "Static blur on maximized windows"),
    "--osd-device-name": ("appearance", "Show device name"),
    "--no-osd-device-name": ("appearance", "Show device name"),
    "--osd-style": ("appearance", "Popup design"),
    "--system-icons": ("appearance", "System icons"),
    "--maximized-panel-brightness": ("glass", "Top bar over a maximized window"),
    "--smooth-animations": ("animations", "Smooth animations"),
    "--no-smooth-animations": ("animations", "Smooth animations"),
    "--window-animation-speed": ("animations", "Window animation speed"),
    "--notification-animation-speed": ("animations",
                                       "Notification animation speed"),
    "--menu-animation-speed": ("animations", "Menu animation speed"),
    "--update-check": ("updates", "Daily update check"),
    "--no-update-check": ("updates", "Daily update check"),
    "--update-channel": ("updates", "Update channel"),
    "--radius-preset": ("radius", "Corner rounding"),
    "--radius-custom": ("radius", "Corner rounding"),
    "--glass-mode": ("glass", "Glass mode"),
    "--gtk-apps-blur": ("glass", "Blur behind windows"),
    "--all-apps-blur": ("glass", "Blur behind windows"),
    "--no-window-blur": ("glass", "Blur behind windows"),
    "--app-transparency": ("glass", "Opacity"),
    "--no-app-transparency": ("glass", "Opacity"),
    "--popup-blur": ("glass", "Popup blur"),
    "--no-popup-blur": ("glass", "Popup blur"),
    "--app-tint-color": ("glass", "App tint"),
    "--shell-tint-color": ("glass", "Shell tint"),
    "--dock-tint-color": ("glass", "Dock and search tint"),
    "--panel-tint-color": ("glass", "Top bar tint"),
    "--maximized-panel-tint-color": ("glass", "Maximized top bar tint"),
    "--blur-strength": ("glass", "Blur amount"),
    "--blur-brightness": ("glass", "Brightness"),
    "--grain": ("glass", "Film grain"),
    "--no-grain": ("glass", "Film grain"),
    "--popup-opacity": ("glass", "Popups & notifications opacity"),
    "--maximized-opacity": ("glass", "Maximized windows blur opacity"),
    "--osd-opacity": ("glass", "Volume popup opacity"),
    "--osd-tint": ("glass", "Volume popup tint"),
    "--app-blur-allow": ("apps", "Blur allow list"),
    "--app-blur-block": ("apps", "Blur block list"),
    "--window-menu": ("apps", "Blur This App in the window menu"),
    "--no-window-menu": ("apps", "Blur This App in the window menu"),
    "--top-bar-icon": ("appearance", "Aura Glass icon in the top bar"),
    "--no-top-bar-icon": ("appearance", "Aura Glass icon in the top bar"),
    "--game-mode-button": ("game", "Enable game mode"),
    "--no-game-mode-button": ("game", "Enable game mode"),
    "--game-mode-keep-apps": ("game", "Keep apps open in game mode (experimental)"),
    "--no-game-mode-keep-apps": ("game", "Keep apps open in game mode (experimental)"),
    "--game-mode-game-sound": ("game", "Hear the game on GNOME"),
    "--no-game-mode-game-sound": ("game", "Hear the game on GNOME"),
    "--game-mode-desktop-sound": ("game", "Hear GNOME apps in game mode"),
    "--no-game-mode-desktop-sound": ("game", "Hear GNOME apps in game mode"),
}

# Each surface's own blur amount and brightness, in the Advanced group's words.
for _sid, _title, _subtitle in BLUR_SURFACES:
    FLAG_LABELS["--%s-blur-strength" % _sid] = ("glass", "%s blur amount" % _title)
    FLAG_LABELS["--%s-brightness" % _sid] = ("glass", "%s brightness" % _title)

# install.sh's incremental actions (lib/steps-apply-plan.sh), in the popover's
# words. full is not here: it is said with its reason instead.
PLAN_ACTIONS = {
    "accent": "the accent",
    "cursor-theme": "the pointer",
    "cursor-size": "the pointer size",
    "window-buttons": "the titlebar buttons",
    "blur-pipelines": "the blur amount and brightness",
    "grain": "the film grain",
    "app-blur": "the per-app blur lists",
    "css": "the stylesheets",
    "app-opacity": "the window opacity",
    "glass-style": "the tinted glass",
    "maximized-blur": "the maximized window blur",
    "top-bar-icon": "the top bar icon",
    "game-mode-button": "the game mode button",
    "game-mode-keep-apps": "keeping apps open in game mode",
    "game-mode-sound": "the game mode sound",
    "fullscreen-blur": "the fullscreen window blur",
    "osd-device-name": "the device name",
    "osd-style": "the volume and brightness popup",
    "osd-background": "the volume popup",
    "system-icons": "the system icons",
    "smooth-animations": "the smooth animations",
    "animation-speed": "the animation speed",
    "update-check": "the update check",
    "window-menu": "the window menu",
    "font": "the interface font",
    "icons": "the icons",
    "radius": "the corner rounding",
    "popup-blur": "the popup blur",
}

# install.sh's parts (lib/steps-apply-plan.sh): what an Apply also refreshes when
# Aura Glass changed underneath it, and what only an update can install.
PLAN_PARTS = {
    "theme": "the base theme",
    "extensions": "the extensions",
    "icons": "the icons",
    "cursors": "the pointer",
    "fonts": "the fonts",
    "look": "the look",
    "icon-sync": "the icon sync",
    "gui": "this window",
    "update-check": "the update check",
    "wallpapers": "the wallpapers",
    "flatpak": "the Flatpak override",
    "retired": "a retired service",
    "adaptive": "adaptive performance",
    "enable": "the extension switches",
    "gdm": "the login screen",
}


def plan_list(words):
    """words as a phrase: a, b and c."""
    return words[0] if len(words) == 1 else \
        ", ".join(words[:-1]) + " and " + words[-1]


def plan_summary(plan):
    """(title, subtitle) for what Apply will run, from --plan-json's document.

    The installer decides; this only says it. A quick apply names the steps it
    will run, a full one says why the quick path was not taken, in the
    settings window's own labels where the reason names a flag.
    """
    actions = plan.get("actions") or ["full"]
    if actions[0] != "full":
        words = [PLAN_ACTIONS.get(a, a) for a in actions]
        words += [PLAN_PARTS.get(p, p) for p in plan.get("parts") or []
                  if PLAN_PARTS.get(p, p) not in words]
        said = "Updates only %s, in a second or two" % plan_list(words)
        pending = [PLAN_PARTS.get(p, p) for p in plan.get("pending_update") or []]
        if pending:
            said += ". An update is needed for %s" % plan_list(pending)
        return ("Quick apply", said)
    reason = plan.get("fallback_reason") or ""
    if reason.startswith("unclassified flag: "):
        flag = reason[len("unclassified flag: "):]
        label = FLAG_LABELS.get(flag, (None, flag))[1]
        why = "%s needs one" % label
    elif "fingerprint" in reason:
        why = "Aura Glass changed since the last one"
    else:
        why = "nothing here has a quicker path"
    return ("Full reapply", "Reapplies the preset, the CSS and the gsettings: "
            "%s" % why)


# The families install.sh fetches, and the ones uninstall.sh --assets already
# knows to remove. Anything else under an icon directory belongs to the
# distribution or to the user and is not this window's to offer up.
#
# aosp-cursors is the one that is not a prefix of a family of variants — the
# pack is a single directory under that exact name — but it is matched the same
# way, and nothing else in an icon directory starts with it.
ICON_PACK_FAMILIES = ("Colloid", "Reversal", "Hatter", "MacTahoe", "aosp-cursors",
                      "Aura-Glass-Moga")
# Families that are one pack however many directories they arrive as. Moga's
# nine accent colours are installed together and the accent switch moves
# between them, so removing the eight not showing right now would break the
# next accent change.
SINGLE_ROW_FAMILIES = ("Aura-Glass-Moga",)

# Where a pack can be. The first two are ours to delete from; the rest are the
# package manager's, and a window that offered to rm -rf out of /usr would be
# picking a fight with pacman on the user's behalf.
PACK_DIRS_MINE = (os.path.join(GLib.get_user_data_dir(), "icons"),
                  os.path.expanduser("~/.icons"))
PACK_DIRS_SYSTEM = ("/usr/share/icons", "/usr/local/share/icons")


def pack_family(name):
    """Which family a directory belongs to, or None."""
    for family in ICON_PACK_FAMILIES:
        if name.lower().startswith(family.lower()):
            return family
    return None


# What apply_icon_theme names the theme it lays over a pack. The key holds this
# while the pack is what is really in use.
SYSTEM_ICONS_PREFIX = "Aura-Lucide--"


def theme_stem(name):
    """A theme name with any light/dark half stripped.

    Colloid ships -Light and -Dark, Reversal ships the bare name plus -dark, and
    the icon-sync agent swaps between them as the desktop's colour scheme
    changes. So the halves of a pair are both in use when either is set, and
    saying otherwise would offer to delete half of the theme in the screenshot.
    """
    stem = name.removeprefix(SYSTEM_ICONS_PREFIX)
    for suffix in ("-Dark", "-Light", "-dark", "-light"):
        if stem.endswith(suffix):
            stem = stem[:-len(suffix)]
    return stem.lower()


def installed_packs():
    """Every aura-glass icon or cursor pack on disk.

    Yields (name, path, mine) with mine saying whether it is under $HOME and so
    removable without root.
    """
    seen = set()
    for mine, roots in ((True, PACK_DIRS_MINE), (False, PACK_DIRS_SYSTEM)):
        for root in roots:
            try:
                names = sorted(os.listdir(root))
            except OSError:
                continue
            for name in names:
                path = os.path.join(root, name)
                if name in seen or not pack_family(name):
                    continue
                if not os.path.isdir(path):
                    continue
                seen.add(name)
                yield name, path, mine


def is_cursor_pack_installed(pack_id):
    if pack_id == "adwaita":
        return True
    if pack_id == "aosp":
        return any(os.path.isdir(os.path.join(r, "aosp-cursors")) for r in PACK_DIRS_SYSTEM + PACK_DIRS_MINE)
    if pack_id == "mactahoe":
        for r in PACK_DIRS_SYSTEM + PACK_DIRS_MINE:
            if os.path.isdir(os.path.join(r, "MacTahoe-dark")) or os.path.isdir(os.path.join(r, "MacTahoe")):
                return True
        return False
    if pack_id == "moga":
        for r in PACK_DIRS_MINE + PACK_DIRS_SYSTEM:
            if not os.path.exists(r):
                continue
            try:
                for entry in os.listdir(r):
                    if entry.startswith("Aura-Glass-Moga-") or entry.startswith("Moga-Neon"):
                        return True
            except OSError:
                pass
        return False
    for r in PACK_DIRS_MINE + PACK_DIRS_SYSTEM:
        if os.path.isdir(os.path.join(r, pack_id, "cursors")) or os.path.exists(os.path.join(r, pack_id, "cursor.theme")):
            return True
    return False


def is_icon_pack_installed(pack_id):
    if pack_id in ("colloid", "reversal", "hatter"):
        prefix = pack_id
    else:
        for r in PACK_DIRS_MINE + PACK_DIRS_SYSTEM:
            if os.path.isdir(os.path.join(r, pack_id)):
                return True
        return False

    for r in PACK_DIRS_MINE + PACK_DIRS_SYSTEM:
        if not os.path.exists(r):
            continue
        try:
            for entry in os.listdir(r):
                if entry.lower().startswith(prefix):
                    return True
        except OSError:
            pass
    return False


def find_system_cursor_themes():
    found = {}
    known = {"adwaita", "adwaitalegacy", "mactahoe", "mactahoe-dark", "mactahoe-light",
             "aosp-cursors", "default", "hicolor", "locolor"}
    for root in PACK_DIRS_MINE + PACK_DIRS_SYSTEM:
        if not os.path.exists(root):
            continue
        try:
            for name in os.listdir(root):
                path = os.path.join(root, name)
                if not os.path.isdir(path):
                    continue
                if name.lower() in known or name.startswith("Aura-Glass-Moga-") or name.startswith("Moga-"):
                    continue
                if os.path.isdir(os.path.join(path, "cursors")) or os.path.exists(os.path.join(path, "cursor.theme")):
                    if name not in found:
                        found[name] = path
        except OSError:
            pass
    return sorted(found.keys())


def find_system_icon_themes():
    found = {}
    known = {"colloid", "reversal", "hatter", "default", "hicolor", "locolor", "adwaita", "mactahoe"}
    for root in PACK_DIRS_MINE + PACK_DIRS_SYSTEM:
        if not os.path.exists(root):
            continue
        try:
            for name in os.listdir(root):
                path = os.path.join(root, name)
                if not os.path.isdir(path):
                    continue
                lower = name.lower()
                if any(lower.startswith(k) for k in known) or name.startswith(("Aura-Glass-Moga-", "Moga-", SYSTEM_ICONS_PREFIX)):
                    continue
                theme_file = os.path.join(path, "index.theme")
                if os.path.exists(theme_file):
                    if os.path.isdir(os.path.join(path, "cursors")) and not any(
                        os.path.isdir(os.path.join(path, sub)) for sub in ("scalable", "16x16", "24x24", "32x32", "48x48", "64x64", "128x128", "apps", "places")
                    ):
                        continue
                    try:
                        content = open(theme_file, encoding="utf-8", errors="ignore").read()
                        if "Directories=" in content and any(sub in content for sub in ("apps", "places", "status", "categories", "scalable")):
                            if name not in found:
                                found[name] = path
                    except Exception:
                        pass
        except OSError:
            pass
    return sorted(found.keys())


def get_cursor_packs():
    base_packs = [
        ("moga", "Aura Moga Neon", "Neon pointers in your accent colour"),
        ("adwaita", "Adwaita", "GNOME's default. Sharpest"),
        ("aosp", "AOSP", "Android pointers. Recommended"),
        ("mactahoe", "MacTahoe", "The macOS pointer set"),
    ]
    options = []
    for pid, label, desc in base_packs:
        installed = is_cursor_pack_installed(pid)
        indicator = "[✓ Installed]" if installed else "[⬇ Needs download]"
        options.append((pid, f"{label} {indicator}", desc))

    for sys_cursor in find_system_cursor_themes():
        options.append((sys_cursor, f"{sys_cursor} [✓ Installed]", "System cursor theme"))

    options.append(("keep", "Default", "Don't change"))
    options.append(("original", "Original", "What you had before Aura Glass"))
    return options


def get_icon_packs():
    base_packs = [
        ("reversal", "Reversal", "Round macOS-style icons. Recommended"),
        ("colloid", "Colloid", "Colourful folder icons"),
        ("hatter", "Hatter", "Rounded squares in your accent colour"),
    ]
    options = []
    for pid, label, desc in base_packs:
        installed = is_icon_pack_installed(pid)
        indicator = "[✓ Installed]" if installed else "[⬇ Needs download]"
        options.append((pid, f"{label} {indicator}", desc))

    for sys_icon in find_system_icon_themes():
        options.append((sys_icon, f"{sys_icon} [✓ Installed]", "System icon theme"))

    options.append(("keep", "Default", "Don't change"))
    options.append(("original", "Original", "What you had before Aura Glass"))
    return options


def dir_size(path):
    """Bytes under a directory. Best effort — an unreadable corner counts as 0."""
    total = 0
    for root, _dirs, files in os.walk(path, onerror=lambda _e: None):
        for name in files:
            try:
                st = os.lstat(os.path.join(root, name))
            except OSError:
                continue
            total += st.st_size
    return total


def human_size(count):
    for unit in ("B", "kB", "MB", "GB"):
        if count < 1024 or unit == "GB":
            return "%.0f %s" % (count, unit) if unit != "GB" \
                else "%.1f GB" % count
        count /= 1024.0


def distro_answer(repo, snippet):
    """Ask lib/distro.sh one question, on one line, or None.

    Shelled out rather than reimplemented. Which package manager this machine
    has, what it calls a query and what it calls a removal are all resolved in
    exactly one place — detect_distro and the two functions beside it — and a
    Python copy of that case statement would be a second thing to update the
    next time a family is added to it.

    Every caller here is answering a question about a directory that is already
    on screen, so a failure is a row without an extra fact on it rather than
    anything to report.
    """
    if repo is None:
        return None
    script = (". %s/lib/common.sh; . %s/lib/distro.sh; "
              "detect_distro >/dev/null 2>&1; %s"
              % (GLib.shell_quote(repo), GLib.shell_quote(repo), snippet))
    try:
        res = subprocess.run(["bash", "-c", script], capture_output=True,
                             text=True, timeout=20)
    except (OSError, subprocess.SubprocessError):
        return None
    answer = res.stdout.strip().splitlines()
    return answer[0].strip() if answer and answer[0].strip() else None


def pkg_owner(repo, path):
    """The distribution package a path belongs to, or None."""
    return distro_answer(repo, "pkg_owner %s" % GLib.shell_quote(path))


def pkg_remove_cmd(repo, package):
    """The command that would remove a package, for a terminal to run."""
    if not package:
        return None
    return distro_answer(repo,
                         "pkg_remove_cmd %s" % GLib.shell_quote(package))


# Terminals, and how each takes a command.
#
# They do not agree. gnome-terminal and the two GNOME terminals that followed it
# take everything after --, konsole and xterm take -e, and kitty and foot take
# the command as their own trailing arguments. Verified for ptyxis against its
# own --help on the machine this was written on; the rest are long-settled
# conventions.
#
# Order is "what this desktop most likely has", not preference: $TERMINAL first
# because someone who set it meant it, then GNOME's own, then the rest.
TERMINALS = [
    ("ptyxis",             lambda c: ["ptyxis", "--", "bash", "-c", c]),
    ("kgx",                lambda c: ["kgx", "--", "bash", "-c", c]),
    ("gnome-terminal",     lambda c: ["gnome-terminal", "--", "bash", "-c", c]),
    ("konsole",            lambda c: ["konsole", "-e", "bash", "-c", c]),
    ("alacritty",          lambda c: ["alacritty", "-e", "bash", "-c", c]),
    ("kitty",              lambda c: ["kitty", "bash", "-c", c]),
    ("foot",               lambda c: ["foot", "bash", "-c", c]),
    ("wezterm",            lambda c: ["wezterm", "start", "--",
                                      "bash", "-c", c]),
    ("x-terminal-emulator", lambda c: ["x-terminal-emulator", "-e",
                                       "bash", "-c", c]),
    ("xterm",              lambda c: ["xterm", "-e", "bash", "-c", c]),
]


def find_terminal():
    """(name, argv builder) for a terminal on this machine, or (None, None)."""
    preferred = os.environ.get("TERMINAL", "").strip()
    if preferred and shutil.which(preferred):
        for name, build in TERMINALS:
            if os.path.basename(preferred) == name:
                return preferred, build
        # Something we have no table entry for. -- is the commonest spelling and
        # the one every GNOME terminal takes, so it is the better guess than -e.
        return preferred, (lambda c, p=preferred: [p, "--", "bash", "-c", c])

    for name, build in TERMINALS:
        if shutil.which(name):
            return name, build
    return None, None


def keep_open(command):
    """A command, wrapped so the window stays up with its output on screen.

    A terminal that closes the instant the command ends is no better than the
    in-window log for anything that failed — and these are the runs that ask for
    a password, so the output is the whole point of using a terminal at all.
    """
    return (
        '%s\n'
        'status=$?\n'
        'printf "\\n"\n'
        'if [ "$status" -eq 0 ]; then printf "Finished.\\n"; '
        'else printf "Exited with status %%s.\\n" "$status"; fi\n'
        'read -r -p "Press Enter to close this window. " _\n' % command)


def parse_radius_custom(raw):
    """The radius-custom memo as eight ints, or None if it cannot be read as
    eight ints.

    A memo of seven is read as one written before TOKEN_RADIUS_BUTTON existed
    — install.sh's own reader widens the same memo the same way, for the same
    reason: the button column asked nothing new of a run that never mentioned
    it, so it should not start failing here either. A --radius-custom typed
    today, or a memo of any other length, is not that case and stays None:
    install.sh validates the same string and refuses a bad one, so a window
    that quietly repaired it would be showing something the installer would
    not accept.
    """
    parts = [p.strip() for p in (raw or "").split(",") if p.strip()]
    if len(parts) == len(RADIUS_SURFACES) - 1:
        parts = parts + [str(RADIUS_PRESET_VALUES["default"][-1])]
    if len(parts) != len(RADIUS_SURFACES):
        return None
    try:
        values = [int(p) for p in parts]
    except ValueError:
        return None
    for value, (_id, _title, low, high, _sub) in zip(values, RADIUS_SURFACES):
        if not low <= value <= high:
            return None
    return tuple(values)


def read_memo(name, default=""):
    """One value from one file, the way install.sh remembers things."""
    try:
        with open(os.path.join(CONF_DIR, name), encoding="utf-8") as fh:
            return fh.read().strip()
    except OSError:
        return default


# Where login screens look for Wayland sessions, and where GDM keeps its
# automatic login (Debian and Ubuntu call it gdm3). The same lists as the
# Helper's WAYLAND_SESSION_DIRS and GDM_CONF_FILES in its extension.js, which
# tools/check-gui-flags.py compares.
WAYLAND_SESSION_DIRS = ("/usr/local/share/wayland-sessions",
                        "/usr/share/wayland-sessions")
GDM_CONF_FILES = ("/etc/gdm/custom.conf", "/etc/gdm3/custom.conf",
                  "/etc/gdm3/daemon.conf")
GAME_MODE_COMMAND = os.path.expanduser("~/.local/bin/switch-to-gamescope")
GAME_MODE_SUBTITLES = {
    "ready": "A gamepad in Quick Settings that logs out and opens gamescope "
             "after a 5-second countdown",
    "missing": "Needs gamescope and a gamescope session installed",
    "autologin": "Not with automatic login on: there would be no way back "
                 "to GNOME",
}


def gamescope_session_installed():
    """A gamescope*.desktop in a Wayland session folder, as the Helper's
    gamescopeSession looks for."""
    for path in WAYLAND_SESSION_DIRS:
        try:
            names = os.listdir(path)
        except OSError:
            continue
        if any(re.match(r"gamescope.*\.desktop$", name) for name in names):
            return True
    return False


def gdm_logs_in_automatically():
    """GDM's automatic login, as the Helper's gdmLogsInAutomatically reads it."""
    for path in GDM_CONF_FILES:
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                text = fh.read()
        except OSError:
            continue
        if re.search(r"^\s*AutomaticLoginEnable\s*=\s*(true|1)\s*$", text,
                     re.I | re.M):
            return True
    return False


def game_mode_state():
    """Whether the Helper can show its game mode button: "ready", "missing"
    (no gamescope or no gamescope session) or "autologin" (GDM logs in by
    itself, so a switch would leave no way back to GNOME). The Helper's own
    rules, in its gamescopeSession, gameModeCommand and gdmLogsInAutomatically:
    a switch-to-gamescope command of the user's own knows its way back and
    beats the autologin check."""
    if not shutil.which("gamescope") or not gamescope_session_installed():
        return "missing"
    if os.access(GAME_MODE_COMMAND, os.X_OK):
        return "ready"
    if gdm_logs_in_automatically():
        return "autologin"
    return "ready"


def game_mode_checks():
    """game_mode_state's tests one by one, for the Game mode tab's checklist:
    (title, ok, required, what it says). The add-on line is not required:
    without it game mode works, only its two sound choices do not."""
    way_back = (os.access(GAME_MODE_COMMAND, os.X_OK)
                or not gdm_logs_in_automatically())
    addon = os.path.exists(GAME_MODE_ADDON_LAUNCHER)
    return [
        ("Gamescope", bool(shutil.which("gamescope")), True,
         "Installed" if shutil.which("gamescope")
         else "Not installed. Install the gamescope package"),
        ("Steam game session", gamescope_session_installed(), True,
         "Installed" if gamescope_session_installed()
         else "Not installed. Install a gamescope session, such as "
              "gamescope-session-steam"),
        ("A way back to GNOME", way_back, True,
         "Automatic login is off" if way_back
         else "Automatic login is on. Turn it off in GNOME Settings, "
              "Users"),
        ("Keep-apps add-on", addon, False,
         "Installed" if addon
         else "Optional. Needed to keep apps open and for the two sound "
              "choices"),
    ]


# The separate game mode add-on ("game mode keeps my apps") reads its two sound
# choices from this file, one `key=on|off` line each, and its own window writes
# it too. install.sh's apply_game_mode_sound is the only writer here: this
# window only reads it, and shows its two rows only where the add-on is
# installed (the same launcher that function looks for).
GAME_MODE_ADDON_LAUNCHER = "/usr/local/lib/game-mode-keep-apps/launcher"


def game_mode_sound_file():
    return os.path.join(GLib.get_user_config_dir(), "game-mode-keep-apps",
                        "sound")


def game_mode_sound_on(key):
    """One of the add-on's sound lines; a missing file or line is off."""
    try:
        with open(game_mode_sound_file(), encoding="utf-8") as fh:
            return any(line.strip() == key + "=on" for line in fh)
    except OSError:
        return False


def paused_app_name(unit):
    """A plain name for a unit the add-on's `freezer list` prints:
    app-gnome-com.discordapp.Discord-7879.scope -> Discord."""
    name = unit.replace("\\x2d", "-")
    name = re.sub(r"\.(scope|service)$", "", name)
    name = re.sub(r"^app-(gnome-|flatpak-)?", "", name)
    name = re.sub(r"-\d+$", "", name)
    name = re.sub(r"@.*$", "", name)
    name = name.rsplit(".", 1)[-1]
    return name[:1].upper() + name[1:]


def gdm_present():
    """A login manager to theme. The same test as lib/steps-wizard.sh's and the
    text wizard's GDM step."""
    return bool(shutil.which("gdm") or shutil.which("gdm3")
                or os.path.exists("/usr/sbin/gdm3"))


def gdm_theme_stale():
    """Why the installed login theme no longer matches, or None.

    The same two comparisons as check_gresource and check_look in
    bin/aura-glass-gdm-sync, which only warns at login. Light and dark of one
    icon pack count as the same, because icon-sync swaps between them. No memo
    means an install too old to have recorded one: nothing to compare.
    """
    gresource = read_memo("gdm-gresource")
    if gresource:
        digest, _sep, path = gresource.splitlines()[0].partition("  ")
        try:
            with open(path, "rb") as fh:
                current = hashlib.sha256(fh.read()).hexdigest()
        except OSError:
            current = None
        if current != digest:
            return ("A system update put GNOME's own login screen back. "
                    "Reinstall needs your password")

    look = read_memo("gdm-look")
    if look:
        lines = (look.split("\n") + ["", "", ""])[:3]
        iface = Gio.Settings.new("org.gnome.desktop.interface")
        icon = iface.get_string("icon-theme")
        cursor = iface.get_string("cursor-theme")
        size = str(iface.get_int("cursor-size"))
        if icon and cursor and (icon.removesuffix("-dark"),
                                cursor, size) != (lines[0].removesuffix("-dark"),
                                                  lines[1], lines[2]):
            return ("Your cursor or icons changed since the login screen was "
                    "themed. Apply will ask for your password to update it")
    return None


def read_mode_memo(mode, key, default):
    """One value out of a mode's drawer under $CONF_DIR/modes/<mode>/.

    The drawer is written by save_glass_mode_memos in lib/steps-modes.sh at the
    end of every run. Missing is normal — a mode that has never been applied on
    this machine has no drawer — so every read carries the seed that
    seed_glass_mode would have used, and the two lists have to stay in step.
    """
    try:
        with open(os.path.join(CONF_DIR, "modes", mode, key),
                  encoding="utf-8") as fh:
            value = fh.read().strip()
    except OSError:
        return default
    return value or default


def read_memo_lines(name):
    """A list memo — one wm_class pattern per line, blanks dropped."""
    raw = read_memo(name)
    return [line.strip() for line in raw.splitlines() if line.strip()]


def read_hex_memo(name):
    """A colour memo, or black — which is the shipped tint and the default."""
    value = read_memo(name, "").lower()
    return value if HEX_COLOR.match(value) else "#000000"


def read_surface_tint(mode, key):
    """A surface's own colour, from where load_glass_mode_memos reads it.

    The drawer first, then the top-level memo seed_glass_mode would copy in
    (performance seeds main whatever that holds), then main. Anything that is
    neither a colour nor main is main too, as apply_surface_tint_colors refuses
    it.
    """
    seed = TINT_MAIN if mode == "performance" else read_memo(key, TINT_MAIN)
    value = read_mode_memo(mode, key, seed).lower()
    return value if HEX_COLOR.match(value) else TINT_MAIN


def read_percent_memo(name, low=BLUR_STRENGTH_MIN, high=BLUR_STRENGTH_MAX):
    """A main blur memo, or 100 — the tuned values.

    Out of bounds is 100 too, as resolve_blur_pipelines in lib/steps-dconf.sh
    hands it back, rather than clamped to the nearest end.
    """
    try:
        value = int(read_memo(name, ""))
    except ValueError:
        return 100
    return value if low <= value <= high else 100


def read_grain_memo():
    """The film grain memo as a whole percentage, 0 when missing or malformed.

    install.sh writes it as given (0-1), so a hand-typed 0.125 is rounded to the
    bar's step; the same rounding reads it back, which is what keeps an
    untouched bar from sending a flag. Clamped to the range apply_grain takes.
    """
    try:
        value = float(read_memo("grain", ""))
    except ValueError:
        return 0
    if not math.isfinite(value):
        return 0
    return int(round(min(max(value, 0.0), 1.0) * 100))


# Saving, loading and undoing a look. install.sh owns all three (--save-look,
# --load-look, --undo-look in lib/steps-look.sh) and this window only builds
# their argv, the same way it does for Apply. The file name travels as one argv
# item behind an =, never through a shell and never as a separate word that
# could be read as a flag, so a path that starts with a dash still works.
LOOK_FILE_NAME = "my-look.aura-look"
LOOK_RUN_FLAGS = ("--load-look", "--undo-look")


def last_look_path():
    """The undo snapshot install.sh keeps (BACKUP_DIR/last-look, lib/steps.sh)."""
    return os.path.join(CONF_DIR, "backups", "last-look")


def look_flag(action, path=None):
    """The one install.sh flag for "save", "load" or "undo"."""
    if action == "undo":
        return "--undo-look"
    return "--%s-look=%s" % (action, path)


def is_look_run(args):
    """Whether args are a Load or an Undo rather than Apply's setting flags."""
    return any(a.split("=", 1)[0] in LOOK_RUN_FLAGS for a in args)


def installer_argv(repo, args):
    """install.sh with args: Apply's flags, or one load-look / undo-look flag.

    Load and Undo already mean --settings-only --yes, and install.sh refuses to
    mix them with --incremental or any setting flag, so they get no prefix.
    """
    installer = ["bash", os.path.join(repo, "install.sh")]
    if is_look_run(args):
        return installer + list(args)
    return installer + ["--settings-only", "--incremental", "--yes"] + list(args)


def look_rows_state(pending, running, preview, has_undo):
    """(rows usable, why not or None, Undo usable) for the Your look group.

    The same three things that keep Apply from running: a change nobody has
    applied yet (Load and Undo would replace it, and Save writes what is
    applied, which is not what the page shows), a run in progress, and a live
    preview. Undo also needs a snapshot to go back to.
    """
    if running:
        return False, "Wait until the current run is done", False
    if pending or preview:
        return False, "Apply or undo your pending changes first", False
    return True, None, has_undo


def read_adaptive_profile():
    """The adaptive profile memo, with the worker's own default: anything
    missing or unknown is auto (selected_profile in tools/aura_glass_adaptive.py)."""
    value = read_memo("adaptive-profile", "")
    return value if value in dict(ADAPTIVE_PROFILES) else "auto"


def read_dir_memo(directory, name):
    """One memo out of DIRECTORY, or None when it is not there."""
    try:
        with open(os.path.join(directory, name), encoding="utf-8") as fh:
            return fh.read().strip()
    except OSError:
        return None


def surface_value(raw, low, high):
    """A per-surface value as install.sh will use it: an int, or "main".

    surface_value_checked in lib/steps-dconf.sh: anything that is not a whole
    percentage inside the bounds follows the main slider.
    """
    try:
        value = int(raw)
    except (TypeError, ValueError):
        return "main"
    return value if low <= value <= high else "main"


def read_surface_memo(directory, key, low, high, surface=None):
    """A per-surface memo out of $CONF_DIR or a mode's drawer.

    surface_memo_read in lib/steps-dconf.sh: the memo itself, else for the two
    brightness memos the name an earlier release wrote, whose default values
    read as "main" and whose anything else is a choice, clamped to the top.
    """
    value = read_dir_memo(directory, key)
    if value is not None:
        return surface_value(value or "main", low, high)
    legacy = SURFACE_BRIGHTNESS_LEGACY.get(surface) if surface else None
    if legacy:
        value = read_dir_memo(directory, legacy[0])
        if value is not None:
            if value in legacy[1] or not value.isdigit():
                return "main"
            return surface_value(min(int(value), high), low, high)
    return "main"


def read_bounded_memo(name, low, high, default):
    """A whole-percentage memo, clamped, or the shipped answer for it.

    read_percent_memo above is the same thing pinned to the blur strength's own
    bounds, and stays as it is because it is the one this window had first.
    """
    try:
        value = int(read_memo(name, ""))
    except ValueError:
        return default
    return max(low, min(high, value))


def read_surface_memos(directory):
    """Every surface's own blur amount and brightness, as two dicts."""
    strength, brightness = {}, {}
    for sid, _title, _subtitle in BLUR_SURFACES:
        strength[sid] = read_surface_memo(
            directory, "%s-blur-strength" % sid, BLUR_STRENGTH_MIN,
            BLUR_STRENGTH_MAX)
        brightness[sid] = read_surface_memo(
            directory, "%s-blur-brightness" % sid, surface_brightness_min(sid),
            BLUR_BRIGHTNESS_MAX, surface=sid)
    return strength, brightness


def read_cursor_size():
    """The cursor-size memo, or the live key, or GNOME's own 24.

    Unlike the packs, this key is never left genuinely absent — GNOME always
    has *some* cursor-size — so there is no "keep" row to show here; the
    diff in Settings.flags_against is what keeps a flagless Apply from
    writing anything, the same way it does for every other bounded number.
    """
    raw = read_memo("cursor-size", "")
    if not raw:
        try:
            raw = subprocess.run(
                ["gsettings", "get", "org.gnome.desktop.interface",
                 "cursor-size"],
                capture_output=True, text=True, timeout=2).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            raw = ""
    try:
        value = int(raw)
    except ValueError:
        return CURSOR_SIZE_GNOME
    return max(CURSOR_SIZE_MIN, min(CURSOR_SIZE_MAX, value))


TITLE_PREFIX = "title:"


def pattern_matches(pattern, wm_class):
    """Whether one Blur My Shell pattern covers a wm_class.

    wildcardToRegex in the extension's components/applications.js anchors the
    pattern at both ends, turns * into .* and ? into ., and compiles with the i
    flag — which is fnmatch over two lowercased strings. The one difference is
    [abc]: the extension escapes the brackets and matches them literally, while
    fnmatch reads a character set. Nobody's wm_class has brackets in it, and
    the two things this is asked — does the allow list already cover this
    window, and would the block list exclude it — are both about a name that
    does not.

    A title: entry (upstream #1217) tests the window title, so it covers no
    class, and no class wildcard covers it: on this page it is its own row
    with its own switch, and *code* on the block list says nothing about
    title:Code. Its own row comes in as wm_class, prefix and all.
    """
    if pattern.strip().lower().startswith(TITLE_PREFIX) != wm_class.lower().startswith(TITLE_PREFIX):
        return False
    return fnmatch.fnmatchcase(wm_class.lower(), pattern.strip().lower())


def pin_self_allow(lines):
    """The allow list with this window on it, unless something already covers it."""
    if any(pattern_matches(p, SELF_WM_CLASS) for p in lines):
        return list(lines)
    return [SELF_WM_CLASS] + list(lines)


def pin_self_block(lines):
    """The block list with anything that would exclude this window dropped."""
    return [p for p in lines if not pattern_matches(p, SELF_WM_CLASS)]


def blur_state(wm, allow, block, scope):
    """Is `wm` blurred right now, and why — (on, reason, pattern).

    reason is "exact" for a pattern that is the class itself, "pattern" for a
    wildcard, or "default" for a class neither list mentions at all — the one
    case where the answer comes from `scope` alone rather than from a pattern
    that matched. `pattern` is the covering pattern, or None for "default".

    This is the one place the per-app blur page asks "is this on", so the
    two-list, scope-dependent model behind app_blur_lines in
    lib/steps-dconf.sh only has to be understood once.
    """
    if scope == "none":
        return False, "default", None
    allow_covered = [p for p in allow if pattern_matches(p, wm)]
    if allow_covered:
        pattern = allow_covered[0]
        reason = "exact" if pattern.lower() == wm.lower() else "pattern"
        return True, reason, pattern
    if scope == "all":
        block_covered = [p for p in block if pattern_matches(p, wm)]
        if block_covered:
            pattern = block_covered[0]
            reason = "exact" if pattern.lower() == wm.lower() else "pattern"
            return False, reason, pattern
        return True, "default", None
    return False, "default", None


def set_blur(wm, on, allow, block):
    """Put `wm` on both lists at once, the way the window-menu toggle's
    _toggleBlur does — present in allow and absent from block for "on",
    the reverse for "off" — so a later switch of which list is consulted
    (the Apps you haven't chosen toggle, or --gtk-apps-blur/--all-apps-blur
    on a later install.sh run) cannot silently reverse a choice made here.

    Mutates `allow` and `block` in place — callers hold the same objects
    flags_against diffs — and returns the wildcards that had to be removed
    from either list to honour the choice, so a caller can warn about a
    change wider than the one app before committing to it rather than after.
    """
    widened = []

    def apply_to(entries, want_present):
        covered = [p for p in entries if pattern_matches(p, wm)]
        if want_present:
            if not covered:
                entries.append(wm)
            return
        for p in covered:
            entries.remove(p)
        widened.extend(p for p in covered if p.lower() != wm.lower())

    apply_to(allow, on)
    apply_to(block, not on)
    # De-duplicated and order-preserved: apply_to can surface the same
    # wildcard from both lists when a caller passes malformed input (a
    # pattern on both allow and block at once), which is not a real state
    # any of this page's own writes ever produce, but is cheap to guard.
    seen = set()
    unique_widened = []
    for p in widened:
        key = p.lower()
        if key in seen:
            continue
        seen.add(key)
        unique_widened.append(p)
    return unique_widened


# Filled on first use, from every desktop entry on the machine rather than only
# the ones that should_show() — a hidden entry still knows what its app is
# called, and a name is all this map is for.
_APP_NAMES = None

# Words a title-case pass would get wrong. Short on purpose: this is a fallback
# for patterns no installed app claims, not a directory of software.
NAME_WORDS = {
    "gnome": "GNOME", "kde": "KDE", "xfce": "Xfce", "vlc": "VLC",
    "gimp": "GIMP", "obs": "OBS", "vs": "VS", "ding": "Desktop icons",
}


def app_names():
    """wm_class -> the name the app calls itself, lowercased keys."""
    global _APP_NAMES
    if _APP_NAMES is None:
        names = {}
        for info in Gio.AppInfo.get_all():
            wm = wm_class_for(info)
            if wm:
                names.setdefault(wm.lower(), info.get_display_name() or wm)
        _APP_NAMES = names
    return _APP_NAMES


def app_name(pattern):
    """A wm_class pattern as the name of the app it is for.

    "org.gnome.Nautilus" is what Blur My Shell needs and "Files" is what the
    user pointed at, so the lists show the name and keep the pattern under it.
    An installed app answers for itself; for a pattern nothing on this machine
    claims — most of the block list, which names browsers by wildcard — the
    name is read out of the pattern, because "Chrome" from *chrome* is still
    better than *chrome*.
    """
    core = pattern.strip().strip("*")
    if not core:
        return "Every window"
    names = app_names()
    for key in (pattern.strip().lower(), core.lower()):
        if key in names:
            return names[key]
    # org.gnome.Nautilus -> Nautilus, com.desktop.ding -> ding: the reverse-DNS
    # prefix is a vendor, and the last segment is the name.
    tail = core.rsplit(".", 1)[-1] or core
    words = [w for w in tail.replace("_", "-").split("-") if w]
    if not words:
        return core
    return " ".join(NAME_WORDS.get(w.lower(), w[:1].upper() + w[1:])
                    for w in words)


# Typed into the picker's entry, and read back under it as you type. The entry
# is the only place in the window that asks anyone to know what a wm_class is,
# so it is the one place worth spending a sentence of prose on.
#
# Written from the text as typed rather than from a real parse. What is wanted
# here is an intention read back — someone who typed "chrome" meaning "anything
# Chrome" needs to be told it will match only that exact class, and a matcher
# that agreed with Blur My Shell down to the last case fold would still not tell
# them that.
def describe_pattern(text):
    text = text.strip()
    if not text:
        return ""
    if "," in text:
        return ("Commas separate entries, so they cannot be part of one. This "
                "will be added with them dropped.")
    subject = "class"
    if text.lower().startswith(TITLE_PREFIX):
        subject = "title"
        text = text[len(TITLE_PREFIX):]
    core = text.strip("*")
    if not core:
        return "Only wildcards — that matches every window. Add something to it."
    lead, trail = text.startswith("*"), text.endswith("*")
    if lead and trail:
        return 'Matches any window whose %s contains "%s".' % (subject, core)
    if trail:
        return 'Matches any window whose %s starts with "%s".' % (subject, core)
    if lead:
        return 'Matches any window whose %s ends with "%s".' % (subject, core)
    return ('Matches only windows whose %s is exactly "%s" — put a * on '
            'either side to widen it.' % (subject, text))


# Shown in the picker above the entry. Three, because they are the three shapes
# the entry takes: one app named outright, a wildcard covering an app that
# spells itself several ways, and a bare lowercase name that looks like a typo
# until you know it is not.
PATTERN_EXAMPLES = [
    ("org.gnome.Nautilus",
     "One app, exactly. This is what picking from the list below writes"),
    ("*chrome*",
     "Every spelling Chrome uses — google-chrome, Google-chrome, chromium"),
    ("code",
     "VS Code, which announces itself under that bare name and no other"),
]


# Four things libadwaita has no style class for: the preset cards, the badge
# pill, the tip card and the dots that make a card read as a window.
#
# Generated rather than shipped as a file under css/, because none of it is the
# theme — it styles this window and nothing else, and the radius rules are read
# straight out of RADIUS_PRESET_VALUES so a card cannot show a corner its preset
# does not set.
def window_css():
    parts = ["""
.aura-tip {
  padding: 12px;
  border-radius: 12px;
  background-color: alpha(@window_fg_color, 0.05);
  border: 1px solid alpha(@window_fg_color, 0.10);
}
.aura-tip image {
  color: @warning_color;
}

.aura-badge {
  padding: 2px 10px;
  border-radius: 99px;
  background-color: alpha(@window_fg_color, 0.09);
}
.aura-badge.on {
  background-color: alpha(@accent_bg_color, 0.22);
  color: @accent_color;
}

/* One row's worth of unsaved changes, on the sidebar row that holds them —
 * the same accent a dirty Apply button already carries, so the two read as
 * one fact rather than two different ways of saying it. */
.aura-dirty-dot {
  background-color: @accent_bg_color;
  border-radius: 99px;
}

/* The button behind a preset card is there for the click, the focus ring and
 * the keyboard, and for nothing you can see — the frame inside it is the whole
 * of the picture, so the button gives up its own background and padding. */
button.aura-preset {
  padding: 0;
  border: none;
  background: none;
  box-shadow: none;
  min-width: 0;
  min-height: 0;
}
.aura-preset-window {
  background-color: alpha(@window_fg_color, 0.06);
  border: 2px solid alpha(@window_fg_color, 0.12);
}
button.aura-preset:hover .aura-preset-window {
  background-color: alpha(@window_fg_color, 0.11);
}
.aura-preset-window.on {
  border-color: @accent_bg_color;
  background-color: alpha(@accent_bg_color, 0.13);
}
.aura-preset-dot {
  border-radius: 99px;
  background-color: alpha(@window_fg_color, 0.25);
}

/* The per-app page's default for unchosen apps: two of the same cards, carrying
 * words rather than a drawing, because the difference is not a shape. */
.aura-app-default {
  padding: 12px;
  border-radius: 12px;
}
button.aura-preset:checked .aura-app-default {
  border-color: @accent_bg_color;
  background-color: alpha(@accent_bg_color, 0.13);
}

/* One app's blur on the per-app page. No fill when off, and the same accent
 * wash and edge as a chosen preset card when on, so a screen of them reads as
 * which are glass. The border is there when off too, transparent, or a tile
 * would shift 2px each way as it toggled. */
button.aura-app-tile {
  padding: 8px 6px;
  min-width: 0;
  min-height: 0;
  border: 2px solid transparent;
  border-radius: 12px;
  background: none;
  box-shadow: none;
}
button.aura-app-tile:hover {
  background-color: alpha(@window_fg_color, 0.08);
}
button.aura-app-tile:checked {
  color: @window_fg_color;
  border-color: @accent_bg_color;
  background-color: alpha(@accent_bg_color, 0.13);
}
button.aura-app-tile:checked:hover {
  background-color: alpha(@accent_bg_color, 0.2);
}
button.aura-app-tile .aura-app-tile-icon {
  opacity: 0.55;
}
button.aura-app-tile:checked .aura-app-tile-icon {
  opacity: 1;
}

/* The check on a blurred app, tile or row: the colour Apply and a chosen card
 * already use for "this one". */
.aura-app-check {
  color: @accent_color;
}

/* The palette buttons, for the same reason button.aura-preset gives: the chip
 * inside is the whole of the picture, and button chrome around a colour is a
 * second edge competing with the one the swatch draws. */
button.aura-swatch {
  padding: 4px;
  border: none;
  background: none;
  box-shadow: none;
  border-radius: 14px;
  min-width: 0;
  min-height: 0;
}
button.aura-swatch:hover {
  background-color: alpha(@window_fg_color, 0.12);
}

/* The tint editor's surface chips: small, so six of them sit in two rows, and
 * lit in the accent so which surface a pick lands on is never in doubt. */
button.aura-tint-chip {
  padding: 4px 10px;
  min-height: 0;
  border-radius: 99px;
}
button.aura-tint-chip:checked {
  background-color: alpha(@accent_bg_color, 0.4);
}

/* The badges on the Updates page's releases. Tinted rather than filled, so a
 * column of them reads as labels and not as a row of buttons. */
.aura-pill {
  border-radius: 99px;
  padding: 1px 9px;
  font-size: smaller;
  font-weight: bold;
  background-color: alpha(@window_fg_color, 0.10);
}
.aura-pill.installed {
  color: @success_color;
  background-color: alpha(@success_color, 0.18);
}
.aura-pill.latest {
  color: @accent_color;
  background-color: alpha(@accent_bg_color, 0.20);
}
.aura-graph {
  color: @accent_color;
}
"""]
    for ident, values in RADIUS_PRESET_VALUES.items():
        parts.append(".aura-preset-%s { border-radius: %dpx; }\n"
                     % (ident, values[0]))
    return "".join(parts)


def install_css():
    """Put window_css() on the display, above the theme's own sheet.

    Above it on purpose. install.sh writes the theme to ~/.config/gtk-4.0/gtk.css,
    which GTK loads at USER priority — higher than APPLICATION — so a plain
    application provider would lose `button` to gtk4-20-buttons.css and the
    preset cards would come back wearing button chrome.

    Two over USER rather than one, because _reload_preview_css loads that same
    gtk.css by hand at one over USER so a live preview shows in this window too.
    GTK breaks a priority tie by the order providers were added, and that one is
    added later — so at a shared +1 the theme copy won from the first preview
    tick onwards, and every preset card grew the chrome and the 9999px pill this
    provider exists to keep off them. +1 for the theme copy, +2 for this
    window's own four classes, and the two no longer depend on load order.
    """
    display = Gdk.Display.get_default()
    if display is None:
        return
    provider = Gtk.CssProvider()
    css = window_css()
    if hasattr(provider, "load_from_string"):    # GTK 4.12 and up
        provider.load_from_string(css)
    else:
        provider.load_from_data(css.encode("utf-8"))
    Gtk.StyleContext.add_provider_for_display(
        display, provider, Gtk.STYLE_PROVIDER_PRIORITY_USER + 2)


def tip_card(text):
    """A note to be read before the rows it is about, with markup allowed.

    A row would be shorter and this is not one, because Adw.PreferencesGroup
    puts every non-row child after its list box — so a warning about the
    switches below it cannot live in their group. It gets a group of its own.
    """
    box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
    box.add_css_class("aura-tip")
    icon = Gtk.Image.new_from_icon_name("dialog-warning-symbolic")
    icon.set_valign(Gtk.Align.START)
    box.append(icon)
    box.append(Gtk.Label(label=text, xalign=0, wrap=True, hexpand=True,
                         use_markup=True))
    group = Adw.PreferencesGroup()
    group.add(box)
    return group


def parse_hex(value):
    """A #rrggbb string as a Gdk.RGBA, falling back to the shipped black."""
    rgba = Gdk.RGBA()
    if not rgba.parse(value):
        rgba.parse(TINT_DEFAULT)
    return rgba


def rgba_hex(rgba):
    """A Gdk.RGBA as the #rrggbb install.sh takes. Alpha is dropped.

    The colour buttons are opened with_alpha=False, so there is none to keep —
    how much of a surface shows through is Opacity's question, and a tint that
    carried its own alpha would be a second answer to it.
    """
    return "#%02x%02x%02x" % (round(rgba.red * 255), round(rgba.green * 255),
                              round(rgba.blue * 255))


def accent_rgba(widget):
    """The desktop's accent colour, as the one thing this window paints in it.

    Read from libadwaita rather than parsed out of the CSS, so it follows
    Settings -> Appearance live like everything else here does. The literal is
    only reached on a libadwaita too old to answer, where a wrong purple is a
    better outcome than a traceback in a draw handler.
    """
    manager = Adw.StyleManager.get_default()
    if hasattr(manager, "get_accent_color_rgba"):
        return manager.get_accent_color_rgba()
    rgba = Gdk.RGBA()
    rgba.parse("#9141ac")
    return rgba


def tinted(rgba, alpha):
    """One colour at a different alpha, without mutating the original."""
    out = Gdk.RGBA()
    out.red, out.green, out.blue, out.alpha = (rgba.red, rgba.green, rgba.blue,
                                               alpha)
    return out


def rounded_path(cr, x, y, w, h, r):
    """A rounded rectangle on the context's current path."""
    # Clamped rather than trusted. The OSD is a 23px-tall strip in here and its
    # ceiling is 16, so an unclamped arc would cross the middle of the shape and
    # cairo would draw the corners inside out.
    r = max(0.0, min(r, w / 2.0, h / 2.0))
    cr.new_sub_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    cr.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    cr.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    cr.close_path()


# Each surface as a box inside the preview plate, in fractions of it:
# (width, height, y-centre). x is centred for all eight — the shapes are told
# apart by their proportions and their furniture, not by where they sit.
#
# Button is short and wide rather than a scaled-down capsule: rounded_path
# already clamps a radius past half the box's own height, so drawing it small
# is what makes a modest pixel value still read as visibly less round than the
# pill 9999 clamps to — the same exaggeration the window shape is drawn at.
PREVIEW_SHAPES = {
    "window":         (0.60, 0.70, 0.50),
    "menu":           (0.26, 0.62, 0.50),
    "quick_settings": (0.46, 0.66, 0.50),
    "notification":   (0.56, 0.30, 0.44),
    "dialog":         (0.44, 0.52, 0.48),
    "popup":          (0.30, 0.34, 0.48),
    "button":         (0.30, 0.16, 0.50),
}


class RadiusPreview(Gtk.DrawingArea):
    """The surface being edited, drawn at whatever its row currently says.

    One box for all eight rather than eight boxes. Every surface is a rounded
    rectangle and eight of them would have been eight rounded rectangles in a
    column, which is a lot of page for one shape repeated — so the box shows
    the surface whose row the pointer is on, and the row you are not touching
    does not need a picture of itself.

    Radii are drawn at 1:1 against a shape a fraction of a real window's size,
    which exaggerates them. That is the same deliberate choice the preset cards
    above make and for the same reason: scaled honestly, 38px on a 250px-wide
    drawing would land at 8 and every value would look alike.

    The two callables are read at draw time rather than being pushed in on
    every change, so there is one source for what is on screen — the eight spin
    rows — and nothing to keep in step with them.
    """

    def __init__(self, values, active):
        super().__init__(hexpand=True)
        self._values = values      # () -> {ident: pixels}
        self._active = active      # () -> ident being edited, or None
        self.set_draw_func(self._draw)

    def _draw(self, _area, cr, width, height):
        fg = self.get_color()
        accent = accent_rgba(self)
        values = self._values()
        live = self._active()
        ident = live or "window"
        radius = values.get(ident, 0)

        # The plate. Something for the shape to be rounded *against* — a
        # rounded corner over a flat background reads as a corner; over nothing
        # it reads as a gap.
        cr.set_source_rgba(fg.red, fg.green, fg.blue, 0.05)
        rounded_path(cr, 1, 1, width - 2, height - 2, 12)
        cr.fill()

        fraction_w, fraction_h, centre = PREVIEW_SHAPES[ident]
        w = width * fraction_w
        h = height * fraction_h
        x = (width - w) / 2.0
        y = height * centre - h / 2.0

        rounded_path(cr, x, y, w, h, radius)
        cr.set_source_rgba(fg.red, fg.green, fg.blue, 0.13)
        cr.fill_preserve()

        # Accent while the pointer is on the row that moves this value, plain
        # otherwise. The border is the answer to "which of these am I editing",
        # so it is only ever coloured while something is being edited.
        edge = accent if live else tinted(fg, 0.22)
        cr.set_source_rgba(edge.red, edge.green, edge.blue,
                           1.0 if live else 0.22)
        cr.set_line_width(2)
        cr.stroke()

        self._furniture(cr, ident, x, y, w, h, radius, fg)
        self._caption(cr, ident, radius, width, height, fg)

    def _furniture(self, cr, ident, x, y, w, h, radius, fg):
        """What makes a rounded rectangle read as the surface it stands for."""
        def bar(bx, by, bw, bh, alpha=0.20, r=None):
            cr.set_source_rgba(fg.red, fg.green, fg.blue, alpha)
            rounded_path(cr, bx, by, bw, bh, bh / 2.0 if r is None else r)
            cr.fill()

        pad = max(8.0, radius * 0.45)

        if ident == "window":
            for i in range(3):
                cr.set_source_rgba(fg.red, fg.green, fg.blue, 0.25)
                cr.arc(x + pad + i * 11, y + pad + 1, 3.5, 0, 2 * math.pi)
                cr.fill()
            bar(x + pad, y + h * 0.42, w * 0.55, 6)
            bar(x + pad, y + h * 0.42 + 14, w * 0.34, 6)
        elif ident == "menu":
            for i in range(3):
                bar(x + pad, y + pad + i * 16, w - pad * 2, 6)
        elif ident == "quick_settings":
            cell_w = (w - pad * 2 - 8) / 2.0
            cell_h = (h - pad * 2 - 8) / 2.0
            for row in range(2):
                for col in range(2):
                    bar(x + pad + col * (cell_w + 8),
                        y + pad + row * (cell_h + 8), cell_w, cell_h,
                        alpha=0.16, r=min(cell_h / 2.0, radius * 0.6))
        elif ident == "notification":
            icon = min(h - pad * 2, 22)
            bar(x + pad, y + (h - icon) / 2.0, icon, icon, alpha=0.22,
                r=icon / 3.0)
            bar(x + pad * 2 + icon, y + h * 0.34, w * 0.42, 6)
            bar(x + pad * 2 + icon, y + h * 0.34 + 13, w * 0.28, 6)
        elif ident == "dialog":
            bar(x + pad, y + pad, w - pad * 2, 6)
            bar(x + pad, y + pad + 13, (w - pad * 2) * 0.7, 6)
            button = (w - pad * 2 - 8) / 2.0
            for i in range(2):
                bar(x + pad + i * (button + 8), y + h - pad - 16, button, 16,
                    alpha=0.18, r=min(8, radius * 0.6))
        elif ident == "popup":
            bar(x + pad, y + h / 2.0 - 3, w - pad * 2, 6)
        elif ident == "button":
            label_w, label_h = w * 0.5, min(h * 0.3, 7)
            bar(x + (w - label_w) / 2.0, y + (h - label_h) / 2.0,
                label_w, label_h, alpha=0.30)

    def _caption(self, cr, ident, radius, width, height, fg):
        title = next(s[1] for s in RADIUS_SURFACES if s[0] == ident)
        cr.set_source_rgba(fg.red, fg.green, fg.blue, 0.55)
        cr.select_font_face("Cantarell", cairo.FONT_SLANT_NORMAL,
                            cairo.FONT_WEIGHT_NORMAL)
        cr.set_font_size(11)
        cr.move_to(14, height - 12)
        # 9999 is a shape, not a pixel count worth printing as one — the only
        # surface that can carry it is the button, via its own pill switch.
        label = "Pill" if radius >= 9999 else "%dpx" % radius
        cr.show_text("%s — %s" % (title, label))


def open_over(window, parent, modal=True):
    """Show one of this app's own windows over another.

    A real toplevel rather than the Adw.Dialog every one of these used to be. A
    dialog is drawn inside its parent, and Blur My Shell blurs behind windows —
    so an in-window sheet has the parent's own content behind it rather than the
    blur, which made these the places where the glass stopped. A toplevel
    carries this app's wm_class, which is the name the allow list has pinned, so
    it gets the same blur and the same translucency as the window it came out
    of.

    modal=False for the windows that are worth having beside the page they came
    out of rather than nailed on top of it — the two lists, the tint palette
    and the tint preview. GNOME ships org.gnome.mutter attach-modal-dialogs
    true, and an attached modal is welded to its parent's title bar: it cannot
    be dragged off, it cannot be resized, and it is drawn at whatever size the
    parent leaves it rather than the default_width it asked for. That is the
    opposite of what a preview is for — the whole job of the tint preview is to
    sit next to the two colour buttons while they move. The questions that
    really do block until they are answered — AlertWindow, ApplyDialog — stay
    modal and are welcome to be attached.

    Escape closes it, which is the one thing an Adw.Dialog gave for free.
    """
    window.set_transient_for(parent)
    window.set_modal(modal)
    # Registered with the application, walking up because the picker's parent is
    # the list window rather than the main one. Without this GTK does not count
    # it as one of the app's windows, and it outlives a quit.
    owner = parent
    while owner is not None and owner.get_application() is None:
        owner = owner.get_transient_for()
    if owner is not None:
        window.set_application(owner.get_application())
    # Nothing can reach the main window's close button through a modal, but a
    # compositor shortcut can, and a popup left behind by the window it belongs
    # to would keep the app alive with no way back to it.
    window.set_destroy_with_parent(True)
    escape = Gtk.ShortcutController()
    escape.add_shortcut(Gtk.Shortcut(
        trigger=Gtk.ShortcutTrigger.parse_string("Escape"),
        action=Gtk.CallbackAction.new(lambda w, _args: w.close() or True)))
    window.add_controller(escape)
    window.present()
    return window


class AlertWindow(Adw.Window):
    """A question or a warning, as a real window.

    Adw.AlertDialog's shape — add_response, an appearance per response, a
    default and a close response, one "response" signal that fires exactly once
    — over a toplevel, for open_over's reason and one more: a sheet is pinned
    to the middle of the window it came out of, and these ask about a path or a
    command that the page behind them is showing. This one can be dragged off
    it.

    No header bar: an alert has nothing to put in one, and a titlebar over two
    lines of text reads as a window that does more than it does. The whole
    surface is the drag handle instead — buttons and the entry take their own
    clicks first, so nothing that needs a click loses one.
    """

    __gsignals__ = {"response": (GObject.SignalFlags.RUN_FIRST, None, (str,))}

    def __init__(self, heading, body=None):
        super().__init__(title=heading, resizable=False, default_width=400)
        self._buttons = {}
        self._close_response = None
        self._answered = False

        title = Gtk.Label(label=heading, wrap=True, max_width_chars=32,
                          justify=Gtk.Justification.CENTER)
        title.add_css_class("title-2")

        self._body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12,
                             margin_top=24, margin_start=24, margin_end=24)
        self._body.append(title)
        if body:
            text = Gtk.Label(label=body, wrap=True, max_width_chars=40,
                             justify=Gtk.Justification.CENTER)
            self._body.append(text)

        # The uninstall bodies list every path they delete and can be taller
        # than the screen. The buttons are the part that must not scroll away.
        scroller = Gtk.ScrolledWindow(child=self._body,
                                      propagate_natural_height=True,
                                      max_content_height=420,
                                      hscrollbar_policy=Gtk.PolicyType.NEVER)

        self._row = Gtk.Box(homogeneous=True, spacing=12, margin_top=24,
                            margin_start=24, margin_end=24, margin_bottom=24)

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        box.append(scroller)
        box.append(self._row)
        self.set_content(Gtk.WindowHandle(child=box))

        self.connect("close-request", self._on_close_request)

    def add_response(self, ident, label):
        """A button, left to right in the order they are added."""
        button = Gtk.Button(label=label, receives_default=True)
        button.connect("clicked", lambda _b: self._answer(ident))
        self._row.append(button)
        self._buttons[ident] = button

    def set_response_appearance(self, ident, appearance):
        if appearance == Adw.ResponseAppearance.DESTRUCTIVE:
            self._buttons[ident].add_css_class("destructive-action")
        elif appearance == Adw.ResponseAppearance.SUGGESTED:
            self._buttons[ident].add_css_class("suggested-action")

    def set_default_response(self, ident):
        """What Return answers, and what opens focused."""
        button = self._buttons[ident]
        self.set_default_widget(button)
        button.grab_focus()

    def set_close_response(self, ident):
        """What Escape and the compositor's close count as."""
        self._close_response = ident

    def set_extra_child(self, widget):
        self._body.append(widget)

    def _answer(self, ident):
        if self._answered:
            return
        self._answered = True
        # Closed before the handler runs, the way an Adw.AlertDialog was: a
        # confirmation still standing while the thing it confirmed starts reads
        # as one that did not take the click.
        self.close()
        self.emit("response", ident)

    def _on_close_request(self, _window):
        # Escape and the compositor's close are the close response, unless a
        # button already answered — the close a button does is not a cancel.
        if not self._answered and self._close_response is not None:
            self._answered = True
            self.emit("response", self._close_response)
        return False


def notes_view(markup):
    """Changelog markup as widgets, each bullet's text in a column of its own.

    A wrapped "  •  text" line in one label runs its second line back under
    the bullet. Here the bullet is its own label and the text wraps beside it,
    so every line of an entry starts at the same edge. Lines that are not
    bullets (the New / Fixed headings, a note's prose) stay plain labels, and a
    blank line is a gap. gui/aura_glass_install_progress.py keeps the same helper; the two windows are
    separate processes and do not import each other.
    """
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
    plain = []

    def label(text, **kw):
        widget = Gtk.Label(xalign=0, wrap=True, selectable=True, **kw)
        widget.set_wrap_mode(Pango.WrapMode.WORD_CHAR)
        try:
            widget.set_markup(text)
        except GLib.Error:
            widget.set_text(re.sub(r"<[^>]+>", "", text))
        return widget

    def flush():
        if plain:
            box.append(label("\n".join(plain)))
            del plain[:]

    for line in markup.split("\n"):
        bullet = re.match(r"^(\s*)•\s+(.*)$", line)
        if bullet:
            flush()
            # Leading spaces are the markdown's nesting: two per level, past
            # the two every bullet line opens with.
            depth = max(0, len(bullet.group(1)) - 2) // 2
            row = Gtk.Box(spacing=8, margin_start=8 + 16 * depth)
            row.append(Gtk.Label(label="•", valign=Gtk.Align.START))
            row.append(label(bullet.group(2), hexpand=True))
            box.append(row)
        elif not line.strip():
            flush()
            box.append(Gtk.Box(height_request=8))
        else:
            plain.append(line)
    flush()
    return box


def plain_row(row, title, subtitle=None):
    """Set a row's text as text rather than as Pango markup.

    Every title in this window that is not a literal written here is somebody
    else's — an app's display name, a wm_class the user typed, a directory on
    disk, an extension description. An & in any of them is ordinary, and
    "Vitals — CPU, RAM & network monitor" is one of ours; with markup on, Pango
    rejects the whole string and the row renders empty.

    The title has to be set through this rather than at construction, because
    the markup is parsed when the title is set — turning it off afterwards is
    too late for a title the constructor already took.
    """
    row.set_use_markup(False)
    row.set_title(title)
    if subtitle is not None:
        row.set_subtitle(subtitle)
    return row


def tame_scale(scale, marks, step, page, snap):
    """The three things a bar in this window has to do that GtkScale does not.

    The wheel passes through. A GtkRange handles scroll itself and stops it
    there, so a wheel that happens to be over a bar while the page is being
    scrolled moves the bar instead of the page — the one gesture nobody aims at
    a slider is the one that changes it, and it changes it silently. Its scroll
    controller is switched off rather than removed, which leaves the event to
    bubble up to the GtkScrolledWindow the page sits in and scroll it, the way
    it does over a label.

    Values are whole numbers. Both bars stand for an integer setting, and
    round_digits is what stops a drag parking on 89.6, reporting 90 and
    installing neither.

    Drags land on the marks. A mark is a value someone has looked at on a
    screen, so a drag that ends within snap of one meant it. Drags only: the
    keyboard arrives here as STEP or PAGE and is left to GtkRange, because a
    step shorter than the snap radius would leave a mark and be pulled back
    onto it — a bar the arrow keys cannot walk off.
    """
    scale.set_round_digits(0)
    scale.set_increments(step, page)
    for controller in list(scale.observe_controllers()):
        if isinstance(controller, Gtk.EventControllerScroll):
            controller.set_propagation_phase(Gtk.PropagationPhase.NONE)
    scale.connect("change-value", snap_to_marks, marks, step, snap)
    return scale


def snap_to_marks(scale, scroll, value, marks, step, snap):
    """A dragged bar onto the mark it stopped next to, or onto its own step.

    Two pulls, mark first. The step is what makes a wide bar reportable: the
    blur bar is 175 points long, so a free drag stops on 137 as readily as on
    135, and neither the number nor the difference means anything to anyone.
    Landing every drag on the increment the arrow keys use gives the bar the
    same stops however it is moved. The opacity bar's step is 1, so this is the
    rounding it already had.

    The mark radius stays under the step, which is what keeps the stop either
    side of a mark reachable — at a radius of 5 on a step of 5, "tuned" would
    swallow 95 and 105 and the bar would jump 90, 100, 110.
    """
    if scroll != Gtk.ScrollType.JUMP:
        return False
    adjustment = scale.get_adjustment()
    value = min(max(value, adjustment.get_lower()), adjustment.get_upper())
    at = min((mark for mark, _label in marks), key=lambda mark: abs(mark - value))
    if abs(at - value) <= snap:
        scale.set_value(at)
    else:
        stop = round(value / step) * step
        scale.set_value(min(max(stop, adjustment.get_lower()),
                            adjustment.get_upper()))
    return True


def wm_class_for(appinfo):
    """The wm_class Blur My Shell will most likely see for an installed app.

    StartupWMClass is the app telling us outright, and is right when it is there.
    Otherwise the desktop id without its suffix is the convention GTK apps follow
    — org.gnome.Nautilus.desktop announces itself as org.gnome.Nautilus — and is
    a guess, which is why the picker shows it before it is added rather than
    adding it silently.
    """
    wm = appinfo.get_string("StartupWMClass")
    if wm:
        return wm
    ident = appinfo.get_id() or ""
    return ident[:-len(".desktop")] if ident.endswith(".desktop") else ident


def find_repo():
    """Where install.sh is.

    install_gui records the checkout it ran from, because install.sh needs css/,
    dconf/ and lib/ beside it and a settings window has no way to guess where
    those went. A recorded path that no longer holds an install.sh is reported
    rather than worked around — the repo having been moved or deleted is a thing
    the user has to fix, and silently doing nothing would look like Apply being
    broken.
    """
    recorded = read_memo("repo-path")
    if recorded and os.path.isfile(os.path.join(recorded, "install.sh")):
        return recorded
    # Running straight out of a checkout, before anything is installed.
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if os.path.isfile(os.path.join(here, "install.sh")):
        return here
    return None


def shipped_app_blur_defaults(repo):
    """APP_BLUR_ALLOW_DEFAULT / APP_BLUR_BLOCK_DEFAULT from lib/steps-dconf.sh.

    Read by sourcing the file rather than copied into Python a fourth time —
    the same standalone sourcing tools/check-app-blur-lists.sh already relies
    on to test app_blur_lines without running an install. Returns ([], [])
    if there is no repo to read it from or the source fails to parse, which
    is what an install.sh-less machine and a moved checkout both look like.
    """
    if not repo:
        return [], []
    script = ('. {}; printf "%s\\n" "${{APP_BLUR_ALLOW_DEFAULT[@]}}"; '
             'printf -- "--\\n"; '
             'printf "%s\\n" "${{APP_BLUR_BLOCK_DEFAULT[@]}}"').format(
        shlex.quote(os.path.join(repo, "lib", "steps-dconf.sh")))
    try:
        res = subprocess.run(["bash", "-c", script], capture_output=True,
                             text=True, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return [], []
    if res.returncode != 0:
        return [], []
    lines = res.stdout.splitlines()
    if "--" not in lines:
        return [], []
    at = lines.index("--")
    return lines[:at], lines[at + 1:]


AURA_GLASS_DBUS_NAME = "io.github.DevWebeloper.AuraGlass"
AURA_GLASS_DBUS_PATH = "/io/github/DevWebeloper/AuraGlass"


class ShellBridge:
    """A thin wrapper around the aura-glass-blur extension's D-Bus service.

    An unprivileged GTK app has no other way, on Wayland, to learn what
    windows exist — that is what ListWindows answers, over
    io.github.DevWebeloper.AuraGlass, exported by
    extensions/aura-glass-blur@aura-glass.local/extension.js whenever it is
    enabled.

    Every failure path here — the extension not installed, not enabled, Blur
    My Shell itself missing, or an older build with no bridge at all — leaves
    `available` False and every method calling back with nothing. The
    Per-app blur page treats that the same as Open now simply not being a
    feature on this machine, not as an error to surface: what the bridge
    answers is a convenience on top of the two lists, never something either
    list depends on.
    """

    def __init__(self, on_windows_changed=None):
        self.available = False
        self._proxy = None
        self._on_windows_changed = on_windows_changed
        Gio.DBusProxy.new_for_bus(
            Gio.BusType.SESSION, Gio.DBusProxyFlags.DO_NOT_AUTO_START,
            None, AURA_GLASS_DBUS_NAME, AURA_GLASS_DBUS_PATH,
            AURA_GLASS_DBUS_NAME, None, self._on_proxy_ready, None)

    def _on_proxy_ready(self, _source, result, _data):
        try:
            proxy = Gio.DBusProxy.new_for_bus_finish(result)
        except GLib.Error:
            return
        # A name with nobody owning it still builds a proxy — g-name-owner is
        # empty until something claims it, which is this service being
        # absent in every way that matters here.
        if not proxy.get_name_owner():
            return
        self._proxy = proxy
        self.available = True
        if self._on_windows_changed is not None:
            proxy.connect("g-signal", self._on_g_signal)

    def _on_g_signal(self, _proxy, _sender, signal, _params):
        if signal == "WindowsChanged" and self._on_windows_changed is not None:
            self._on_windows_changed()

    def list_windows(self, callback):
        """callback([(wm_class, name, count), ...]) — [] on any failure."""
        if not self.available:
            callback([])
            return
        self._proxy.call(
            "ListWindows", None, Gio.DBusCallFlags.NONE, 2000, None,
            self._on_list_windows_done, callback)

    def _on_list_windows_done(self, proxy, result, callback):
        try:
            (rows,) = proxy.call_finish(result).unpack()
        except GLib.Error:
            rows = []
        callback(rows)


def git_out(repo, *args):
    """A git command's stdout, or None if it failed. Never raises."""
    try:
        res = subprocess.run(["git", "-C", repo] + list(args),
                             capture_output=True, text=True, timeout=15)
    except (OSError, subprocess.SubprocessError):
        return None
    return res.stdout.strip() if res.returncode == 0 else None


# main and master are the released line. Anything else is a branch someone is
# testing, and a detached HEAD is a release tag checked out rather than a branch
# with commits to follow. bin/aura-glass-update-check splits on exactly this, and
# the two have to agree: it decides what "an update" means, and this decides what
# the window calls the thing that is installed.
RELEASE_BRANCHES = ("main", "master")


def current_branch(repo):
    """The branch this checkout is on, or None on a detached HEAD."""
    if not repo:
        return None
    branch = git_out(repo, "rev-parse", "--abbrev-ref", "HEAD")
    return None if branch in (None, "HEAD") else branch


def is_test_build(repo):
    """Whether this checkout follows a branch's commits instead of release tags."""
    branch = current_branch(repo)
    return branch is not None and branch not in RELEASE_BRANCHES


def follows_commits(repo):
    """Whether the update check compares commits rather than release tags.

    A branch other than main does; main and a detached HEAD are the released
    line, whose every commit is a tag of its own (see version_name). The same
    rule bin/aura-glass-update-check applies.
    """
    return is_test_build(repo)


# Paths nothing installs or runs from: a commit that touches only these is
# invisible to the update system (it stays in the repo, but is no version, no
# row and no update). bin/aura-glass-update-check's NOT_INSTALLED_PATHS is the
# same list, and the two must stay identical. tools/ and LICENSE are not in it:
# the installer runs tools/*.py and builds an extension package from LICENSE.
NOT_INSTALLED_PATHS = (
    "README.md", "llms.txt", "AGENTS.md", "CLAUDE.md", "RELEASING.md",
    "CONTRIBUTING.md", "CHANGELOG.md", "docs/", "screenshots/", ".github/",
    "packaging/", "tests/",
)
INSTALLED_PATHSPEC = ["--", "."] + [":(exclude)%s" % p
                                    for p in NOT_INSTALLED_PATHS]

# Subjects of maintenance commits: docs, chore, ci, build, test and style types
# (conventional `type(scope)!?: text`), and any type scoped `updates`, since a
# change to how versions are counted or shown is not a version itself. One that
# touches something installed is still not a version.
# bin/aura-glass-update-check's MAINTENANCE_SUBJECT is the same pattern, and the
# two must stay identical. A commit carrying a release tag is a version whatever
# its subject says.
MAINTENANCE_SUBJECT = re.compile(
    r"^((docs|chore|ci|build|test|style)(\([^)]*\))?|[a-z]+\(updates\))!?:",
    re.IGNORECASE)


def counted_commits(repo, *span_args):
    """SHAs, newest first, of the commits in span_args that count as versions:
    they touch something installed and their subject is not maintenance."""
    out = git_out(repo, "log", "--format=%H%x00%s", *span_args,
                  *INSTALLED_PATHSPEC)
    shas = []
    for line in (out or "").splitlines():
        sha, _, subject = line.partition("\0")
        if sha and not MAINTENANCE_SUBJECT.match(subject):
            shas.append(sha)
    return shas


def version_name(repo, ref="HEAD"):
    """A commit on the released line, named the way people read versions.

    The release tag at it (v0.3.5), or the release before it plus how many
    commits later that touch something installed and are not maintenance
    (v0.3.5+16) — every such commit
    on main is a "tag" of its own this way, with nothing to create on GitHub.
    bin/aura-glass-update-check's version_name says exactly the same, and the
    two must agree.
    """
    d = git_out(repo, "describe", "--tags", "--long", "--match", "v[0-9]*", ref)
    if not d:
        return git_out(repo, "rev-parse", "--short=7", ref)
    tag = d.rsplit("-g", 1)[0].rpartition("-")[0]
    count = len(counted_commits(repo, "refs/tags/%s..%s" % (tag, ref)))
    return "%s+%d" % (tag, count) if count else tag


def installed_commit(repo, ref="HEAD"):
    """The newest commit at or before ref that counts as a version: one that
    touches something installed and is not maintenance, or a release tag. A
    checkout on a docs-only commit past it is that version, so it is the one
    marked Installed.

    It walks the first-parent line, as the Releases list does: a merge counts
    as the one commit that brought its branch in. Without that, a checkout on a
    merge resolved to the branch commit inside it, which is not a row in the
    list, so the newest row offered Install over the version already there."""
    meaningful = (counted_commits(repo, "--first-parent", "--max-count=5000",
                                  ref) or [None])[0]
    tag = git_out(repo, "describe", "--tags", "--abbrev=0", "--match",
                  "v[0-9]*", ref)
    release = git_out(repo, "rev-parse", "-q", "--verify",
                      "refs/tags/%s^{commit}" % tag) if tag else None
    if meaningful and release and release != meaningful and git_out(
            repo, "merge-base", "--is-ancestor", meaningful, release) is not None:
        return release
    return meaningful or release


def installed_version(repo):
    """What is installed, in the terms its own line is measured in.

    A release is its tag, a later commit on main is v0.3.5+N. A test build has no
    tag of its own — the newest one it
    can see belongs to a release cut before the branch existed, and naming the
    checkout after it would claim it holds a release it does not — so it is named
    for the branch and the commit, the way the update check names it.
    """
    if not repo:
        return None
    package = packaged(repo)
    if package:
        return "%s %s" % package
    branch = current_branch(repo)
    if not follows_commits(repo):
        return version_name(repo)
    short = git_out(repo, "rev-parse", "--short=7", "HEAD")
    return "%s@%s" % (branch, short) if short else None


def packaged(repo):
    """(name, version) when repo is a distribution package's copy, else None.

    The PKGBUILD leaves .packaged in the root-owned copy it installs, which is
    not a git checkout; bin/aura-glass-update-check reads the same file.
    """
    if not repo or os.path.isdir(os.path.join(repo, ".git")):
        return None
    try:
        with open(os.path.join(repo, ".packaged"), encoding="utf-8") as stream:
            fields = stream.read().split()
    except OSError:
        return None
    return (fields[0], fields[1]) if len(fields) >= 2 else None


def update_remote(repo):
    """The remote an update comes from: what the branch tracks, then main, then origin.

    Not always origin, because someone who cloned their own fork and added the
    project as upstream has main tracking upstream and a stale fork as origin.
    A detached HEAD has no branch of its own, and a tracked remote that no longer
    exists falls through. bin/aura-glass-update-check's update_remote says the
    same, and so does bin/aura-glass-update; the three must agree.
    """
    for branch in (current_branch(repo), "main", "master"):
        if not branch:
            continue
        remote = git_out(repo, "config", "--get", "branch.%s.remote" % branch)
        if remote and git_out(repo, "remote", "get-url", remote) is not None:
            return remote
    return "origin"


def update_blockers(repo):
    """Why an update cannot be installed from this window. Empty means go ahead.

    Only the cases with nothing to switch: no checkout, a package, no remote.
    A dirty tree, a detached HEAD, a branch with no upstream and a diverged
    history used to be here too, and every one of them greyed the Install button
    out for someone who had done nothing but check out a tag or touch a file.
    bin/aura-glass-update now handles those itself — edits are stashed and local
    commits kept on a backup branch — so refusing them here would refuse an
    update that would work.
    """
    if not repo:
        return ["The aura-glass checkout is gone."]
    package = packaged(repo)
    if package:
        return ["Installed from the %s package — update it with your package "
                "manager (for example yay -Syu %s)." % (package[0], package[0])]
    if git_out(repo, "rev-parse", "--is-inside-work-tree") != "true":
        return ["%s is not a git checkout." % repo]
    remote = update_remote(repo)
    if git_out(repo, "remote", "get-url", remote) is None:
        return ["The checkout has no %s remote to update from." % remote]
    return []


# The tags that are releases of this project, the same set the update check's
# sed keeps. Anything else in refs/tags (a wip, an experiment) is not offered.
RELEASE_TAG = re.compile(r"^v[0-9][0-9.]*(-beta)?$")

# How many releases the Releases tab lists, after main's tip. The installed one
# is added when it is older; History shows everything.
SHOWN_VERSIONS = 5

def main_ref(repo):
    """The branch every release is cut from, as its remote-tracking ref."""
    return "refs/remotes/%s/main" % update_remote(repo)


def fetch_releases(repo):
    """Bring the remote's tags and branches into the checkout's .git. Never raises.

    --force for the same reason bin/aura-glass-update gives: a re-cut tag must
    replace the stale local copy, not stop the fetch. Only refs move — the
    working tree is untouched — so this is safe to run just because the Updates
    page was opened. True if it worked.
    """
    try:
        res = subprocess.run(
            ["git", "-C", repo, "fetch", "--quiet", "--force", "--tags",
             update_remote(repo)],
            capture_output=True, text=True, timeout=60,
            env=dict(os.environ, GIT_TERMINAL_PROMPT="0"))
    except (OSError, subprocess.SubprocessError):
        return False
    return res.returncode == 0


def list_releases(repo):
    """Every release tag the checkout knows, newest first.

    Each is a dict of tag, sha (the commit, peeled through an annotated tag),
    date and the tag's own subject line. versionsort.suffix puts v1.2.0-beta
    below v1.2.0, which is the order they were cut in.
    """
    out = git_out(repo, "-c", "versionsort.suffix=-beta", "for-each-ref",
                  "--sort=-v:refname",
                  "--format=%(refname:strip=2)%00%(objectname)%00"
                  "%(*objectname)%00%(creatordate:short)%00%(contents:subject)"
                  "%00%(creatordate:unix)",
                  "refs/tags")
    releases = []
    for line in (out or "").splitlines():
        fields = line.split("\0")
        if len(fields) != 6 or not RELEASE_TAG.match(fields[0]):
            continue
        tag, obj, peeled, date, subject, stamp = fields
        releases.append({"tag": tag, "sha": peeled or obj, "date": date,
                         "subject": subject,
                         "time": int(stamp) if stamp.isdigit() else 0})
    return releases


def commit_subjects(repo, since, until, limit=60, installed_only=True):
    """The non-merge commit subjects in since..until, newest first.

    The changelog of last resort: a release with no GitHub notes still shows
    what went into it. since may be None for the first release there is. Commits
    that touch nothing installed, and maintenance ones, are left out, as
    version_name does.
    """
    span = until if since is None else "%s..%s" % (since, until)
    if not installed_only:
        out = git_out(repo, "log", "--no-merges", "--format=%s",
                      "--max-count=%d" % limit, span)
        return [l for l in (out or "").splitlines() if l]
    out = git_out(repo, "log", "--no-merges", "--format=%s",
                  "--max-count=%d" % max(limit * 5, 500), span,
                  *INSTALLED_PATHSPEC)
    return [l for l in (out or "").splitlines()
            if l and not MAINTENANCE_SUBJECT.match(l)][:limit]


def count_commits(repo, since, until):
    out = git_out(repo, "rev-list", "--count", "%s..%s" % (since, until))
    return int(out) if out and out.isdigit() else 0


def history_lines(repo, ref, limit=150):
    """main's history as `git log --graph` draws it, one dict per line.

    A commit line has sha, short, date, refs (the release tags on it) and
    subject; a line that only continues the graph (the | and / lines) has just
    graph. Decorations are limited to release tags so a local branch name does
    not end up in someone's history view. Housekeeping commits are left out, as
    shown_on_main says.
    """
    out = git_out(repo, "log", "--graph", "--max-count=%d" % limit,
                  "--decorate=full", "--decorate-refs=refs/tags",
                  "--format=%x00%H%x00%h%x00%cs%x00%D%x00%s", ref)
    # A test build follows its own raw commits; only the released line hides
    # the ones that touch nothing installed — except a release's own commit,
    # which always shows.
    raw = is_test_build(repo)
    counted = None if raw else set(counted_commits(
        repo, "--max-count=5000", ref))
    head = git_out(repo, "rev-parse", "HEAD") if raw else (
        installed_commit(repo) or git_out(repo, "rev-parse", "HEAD"))
    tip = git_out(repo, "rev-parse", ref) if raw else (
        installed_commit(repo, ref) or git_out(repo, "rev-parse", ref))
    lines = []
    for raw in (out or "").splitlines():
        graph, sep, rest = raw.partition("\0")
        if not sep:
            lines.append({"graph": raw.rstrip()})
            continue
        sha, short, date, decor, subject = (rest.split("\0") + [""] * 5)[:5]
        tags = [d.strip()[len("tag: refs/tags/"):] for d in decor.split(",")
                if d.strip().startswith("tag: refs/tags/")]
        tags = [t for t in tags if RELEASE_TAG.match(t)]
        # Dropping a commit's line leaves the graph's | lines above and below
        # it meeting, so the drawing stays whole. A release is never dropped.
        if not tags and (not shown_on_main(sha, subject, head, tip)
                         or (counted is not None and sha not in counted)):
            continue
        lines.append({"graph": graph.rstrip(), "sha": sha, "short": short,
                      "date": date, "subject": subject, "tags": tags})
    return lines


def first_release_with(repo, sha):
    """The oldest release tag that contains sha, or None if none does yet."""
    out = git_out(repo, "-c", "versionsort.suffix=-beta", "tag", "--contains",
                  sha, "--sort=v:refname")
    for tag in (out or "").splitlines():
        if RELEASE_TAG.match(tag):
            return tag
    return None


def github_slug(repo):
    """owner/name when the update remote is on github.com, else None."""
    url = git_out(repo, "remote", "get-url", update_remote(repo)) or ""
    found = re.match(r"^(?:https://github\.com/|git@github\.com:|"
                     r"ssh://git@github\.com/)([^/]+/[^/]+?)(?:\.git)?/?$", url)
    return found.group(1) if found else None


def github_release_notes(repo):
    """{tag: (title, markdown body)} from GitHub's releases, or {} offline.

    The notes a release was published with are the changelog people actually
    wrote, so they are preferred over commit subjects when there are any. One
    unauthenticated request; GitHub allows sixty an hour, and the page asks once
    per refresh. Anything but github.com, or any failure at all, is {} and the
    commit subjects stand in.
    """
    slug = github_slug(repo)
    if not slug:
        return {}
    import urllib.request
    request = urllib.request.Request(
        "https://api.github.com/repos/%s/releases?per_page=100" % slug,
        headers={"Accept": "application/vnd.github+json",
                 "User-Agent": "aura-glass-settings"})
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            rows = json.loads(response.read().decode("utf-8"))
    except (OSError, ValueError):
        return {}
    notes = {}
    for row in rows if isinstance(rows, list) else []:
        if isinstance(row, dict) and row.get("tag_name") and not row.get("draft"):
            notes[row["tag_name"]] = (row.get("name") or "",
                                      row.get("body") or "")
    return notes


def markdown_markup(text, limit=4000):
    """Release-note markdown as Pango markup: headings, bullets, bold, code.

    Not a markdown parser — the four things release notes here use, and the
    rest left as text. Escaped first, so nothing in a note can break the label.
    """
    out = []
    for line in text.replace("\r", "")[:limit].splitlines():
        # The "What's New in vX" banner every release opens with repeats the
        # row it sits under.
        if re.match(r"^#{1,6}\s+.*what.s new in", line, re.I):
            continue
        line = GLib.markup_escape_text(line.rstrip())
        heading = re.match(r"^#{1,6}\s+(.*)$", line)
        if heading:
            line = "<b>%s</b>" % heading.group(1)
        else:
            line = re.sub(r"^(\s*)[-*]\s+", r"\1  •  ", line)
        line = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", line)
        line = re.sub(r"`([^`]+)`", r"<tt>\1</tt>", line)
        out.append(line)
    # Runs of blank lines collapse to one; markdown leaves plenty.
    return re.sub(r"\n{3,}", "\n\n", "\n".join(out)).strip()


# Commit subjects here follow `type(scope): what`. Read out in a changelog that
# is jargon, so the type becomes a plain word and the scope goes.
CHANGE_KINDS = {"feat": "New", "fix": "Fixed", "perf": "Faster"}
CHANGE_ORDER = ("New", "Fixed", "Faster", "Other")
# Housekeeping nobody installing the theme needs to read about.
CHANGE_HIDDEN = ("chore", "ci", "build", "test", "style")


def humanize_change(subject):
    """(kind, sentence) for a commit subject, or None if it is housekeeping.

    "feat(updates): name every commit" -> ("New", "Name every commit").
    Anything not in that shape is kept as it is, under Other.
    """
    found = re.match(r"^(\w+)(?:\([^)]*\))?!?:\s*(.+)$", subject)
    if not found:
        return ("Other", subject)
    kind, text = found.group(1).lower(), found.group(2).strip()
    if kind in CHANGE_HIDDEN:
        return None
    text = re.sub(r"\s*\[skip ci\]$", "", text)
    return (CHANGE_KINDS.get(kind, "Other"), text[:1].upper() + text[1:])


def changes_markup(subjects, empty="No changes recorded."):
    """Commit subjects as a short changelog: New, Fixed, Faster, Other."""
    groups = {}
    for subject in subjects:
        change = humanize_change(subject)
        if change and change[1] not in groups.get(change[0], []):
            groups.setdefault(change[0], []).append(change[1])
    if not groups:
        return GLib.markup_escape_text(empty)
    parts = []
    for kind in CHANGE_ORDER:
        if kind in groups:
            parts.append("<b>%s</b>\n%s" % (kind, "\n".join(
                "  •  " + GLib.markup_escape_text(t) for t in groups[kind])))
    return "\n\n".join(parts)


def shown_on_main(sha, subject, head, tip):
    """Whether a commit on main gets a row of its own on the Updates page.

    Housekeeping (the daily download-stats commit main used to carry, a ci
    tweak) changes nothing anyone installing the theme would see, so it is not
    listed as a version or a line of history. Two are kept whatever they say:
    the installed one, which carries the Installed badge, and main's tip, which
    is the only one Install goes to.
    """
    return humanize_change(subject) is not None or sha in (head, tip)


def update_changelog(repo, target, notes):
    """Everything an update to target brings, for the update window.

    One section per release between the installed commit and target, oldest
    boundary the installed commit, newest first, then one for the commits after
    the last of them (a tag like v0.3.7+5, or a branch's tip). Each section is
    the release's GitHub notes when it has any, then every commit it brought in,
    as changes_markup groups them. notes is the {tag: (title, body)} the Updates
    page already fetched; offline it is {} and the commits stand alone.

    Read from the refs the checkout already has: opening the Updates page
    fetched them, and aura-glass-update fetches again before it moves anything,
    so at worst a release published in the last minute is missing here and
    still installed.
    """
    if RELEASE_TAG.match(target) and git_out(
            repo, "rev-parse", "-q", "--verify", "refs/tags/%s^{commit}" % target):
        ref = "refs/tags/%s" % target
    else:
        ref = "refs/remotes/%s/%s" % (update_remote(repo), target)
    head = git_out(repo, "rev-parse", "HEAD")
    tip = git_out(repo, "rev-parse", "%s^{commit}" % ref)
    sections = []
    if not head or not tip or head == tip:
        return sections

    def ancestor(a, b):
        return git_out(repo, "merge-base", "--is-ancestor", a, b) is not None

    between = [r for r in list_releases(repo)
               if r["sha"] != head and ancestor(r["sha"], tip)
               and not ancestor(r["sha"], head)]
    between.sort(key=lambda r: r["time"])
    bounds = [head] + [r["sha"] for r in between]
    stops = between + [None]
    for since, release in zip(bounds, stops):
        until = release["sha"] if release else tip
        if release is None and between and until == between[-1]["sha"]:
            break
        subjects = commit_subjects(repo, since, until, limit=200)
        if release is None and not subjects:
            break
        body = notes.get(release["tag"], ("", ""))[1] if release else ""
        markup = markdown_markup(body) if body else ""
        changes = changes_markup(subjects, empty="")
        if changes:
            markup = (markup + "\n\n" if markup else "") + changes
        if release:
            title, date = release["tag"], release["date"]
        else:
            title = version_name(repo, tip)
            date = git_out(repo, "log", "-1", "--format=%cs", tip) or ""
        sections.append({"title": title, "date": date, "count": len(subjects),
                         "markup": markup or GLib.markup_escape_text(
                             "Housekeeping only — nothing you would see.")})
    sections.reverse()
    return sections


def updates_snapshot(repo, fetch):
    """Everything the Updates page lists, read in one go off the main thread.

    fetch also asks the network: the remote's refs, then GitHub's notes. Without it
    the page shows what the checkout already knows, which is instant and what
    the window opens with.
    """
    fetched = fetch_releases(repo) if fetch else None
    releases = list_releases(repo)
    for older, rel in zip(releases[1:] + [None], releases):
        rel["changes"] = commit_subjects(
            repo, older["sha"] if older else None, rel["sha"])
    main_tip = main_ref(repo)
    have_main = git_out(repo, "rev-parse", "-q", "--verify", main_tip) is not None
    main = None
    if have_main:
        # main's own line since the newest release, newest first: each commit
        # is a tag (v0.3.5+N). First-parent, so a merged branch counts as the
        # one commit that brought it in rather than as every commit on it.
        since = releases[0]["sha"] if releases else None
        span = main_tip if since is None else "%s..%s" % (since, main_tip)
        out = git_out(repo, "log", "--first-parent", "--max-count=200",
                      "--format=%H%x00%h%x00%cs%x00%s%x00%ct", span,
                      *INSTALLED_PATHSPEC)
        # Commits that touch only docs, and maintenance ones, are no versions,
        # so main's tip for the update system is the newest one that counts —
        # or the newest release when there is none since it. HEAD counts as at
        # the newest such commit at or before it.
        head = git_out(repo, "rev-parse", "HEAD") if is_test_build(repo) else (
            installed_commit(repo) or git_out(repo, "rev-parse", "HEAD"))
        lines = [l.split("\0") for l in (out or "").splitlines()]
        counted = set(counted_commits(repo, "--first-parent", span))
        lines = [f for f in lines if len(f) == 5 and f[0] in counted]
        tip = lines[0][0] if lines else (
            releases[0]["sha"] if releases
            else git_out(repo, "rev-parse", main_tip))
        tags = []
        for fields in lines:
            tag = dict(zip(("sha", "short", "date", "subject"), fields[:4]))
            tag["time"] = int(fields[4]) if fields[4].isdigit() else 0
            if not shown_on_main(tag["sha"], tag["subject"], head, tip):
                continue
            # Only main's tip is shown, so only it is named, and its changes
            # are everything since the newest release: the one row reads as
            # the whole changelog of what the next release will be.
            if tag["sha"] == tip:
                tag["name"] = version_name(repo, tip)
                tag["changes"] = commit_subjects(repo, since, tip, limit=200)
            tags.append(tag)
        main = {"tip": tip, "tags": tags}
    branch = current_branch(repo)
    test = None
    if branch and branch not in RELEASE_BRANCHES:
        remote = "refs/remotes/%s/%s" % (update_remote(repo), branch)
        if git_out(repo, "rev-parse", "-q", "--verify", remote) is not None:
            test = {"branch": branch,
                    "short": git_out(repo, "rev-parse", "--short=7", remote),
                    "behind": count_commits(repo, "HEAD", remote),
                    "changes": commit_subjects(repo, "HEAD", remote, limit=40,
                                               installed_only=False)}
    return {
        "fetched": fetched,
        "releases": releases,
        "main": main,
        "test": test,
        "head": git_out(repo, "rev-parse", "HEAD") if is_test_build(repo) else (
            installed_commit(repo) or git_out(repo, "rev-parse", "HEAD")),
        "head_tag": git_out(repo, "describe", "--tags", "--exact-match",
                            "HEAD"),
        "branch": branch,
        "dirty": bool(git_out(repo, "status", "--porcelain")),
        "history": history_lines(repo, main_tip) if have_main else [],
        "notes": github_release_notes(repo) if fetch else None,
        "slug": github_slug(repo),
    }


class Settings:
    """The state of the installed theme, as install.sh remembers it.

    Read once at startup and again after a successful Apply, so that what the
    window shows is what is on disk rather than what it last sent.
    """

    def __init__(self):
        self.accent = read_memo("accent", "purple")
        if self.accent not in ACCENTS:
            self.accent = "purple"

        self.radius = read_memo("radius-preset", "default")
        # A memo written by a version that had presets this one does not. It
        # names the row that replaced it rather than falling back to default,
        # so a machine that installed `pill` opens showing the rounding it is
        # actually wearing.
        self.radius = RADIUS_PRESET_ALIASES.get(self.radius, self.radius)
        if self.radius not in [p[0] for p in RADIUS_PRESETS] + ["custom"]:
            self.radius = "default"

        # Only meaningful while radius is "custom", but read either way so the
        # seven spin rows have somewhere to start from when someone moves one.
        self.radius_custom = parse_radius_custom(read_memo("radius-custom"))
        if self.radius == "custom" and self.radius_custom is None:
            # A custom preset with no values behind it is not a state install.sh
            # would accept, so it is not one to carry around either.
            self.radius = "default"

        # The mode is the memo install.sh wrote, and the marker outranks it for
        # the same reason install.sh's resolve_glass_mode gives it precedence:
        # the marker is the state the desktop is in, the memo is a note about
        # it. A machine from before modes existed has neither, so the mode is
        # read out of what is installed — which is exactly what the window used
        # to do for the one switch this replaces.
        mode = read_memo("glass-mode", "") or ""
        if mode not in GLASS_MODES:
            mode = ""
        self.glass_mode = mode

        # Blur is determined by whether the blur sheet is active.
        self.blur = not os.path.exists(
            os.path.join(CONF_DIR, "shell-80-solid.css"))

        self.transparency = read_memo("app-transparency", "0") or "0"
        self.scope = read_memo("app-blur-scope", "all") or "all"
        if read_memo("window-blur", "1") == "0":
            self.scope = "none"
        if self.scope not in BLUR_SCOPES:
            self.scope = "all"

        self.popup_blur = read_memo("popup-blur", "1") != "0"
        # A plain top-level memo, in no mode's drawer: it is the noise value in
        # the pipelines blob, whichever mode is installed.
        self.grain = read_grain_memo()

        if not self.glass_mode:
            # Derived exactly as glass_mode_from_state does in
            # lib/steps-modes.sh: the two have to agree, because the window
            # showing one tab while install.sh resolves another is the one bug
            # a mode can have that nothing else would catch.
            if not self.blur:
                self.glass_mode = "performance"
            else:
                self.glass_mode = "frosted"

        if self.glass_mode == "performance":
            self.transparency = read_mode_memo("performance", "app-transparency", "1.00") or "1.00"
            self.scope = "none"
            self.popup_blur = False
            self.blur = False
            self.app_tint = read_mode_memo("performance", "app-tint-color", "#000000") or "#000000"
            self.shell_tint = read_mode_memo("performance", "shell-tint-color", "#000000") or "#000000"
            self.dock_tint = read_surface_tint("performance", "dock-tint-color")
            self.panel_tint = read_surface_tint("performance", "panel-tint-color")
            self.maximized_panel_tint = read_surface_tint(
                "performance", "maximized-panel-tint-color")
            self.blur_strength = 100
            self.blur_brightness = 100
            self.surface_strength = {sid: "main" for sid, _t, _s in BLUR_SURFACES}
            self.surface_brightness = {sid: "main" for sid, _t, _s in BLUR_SURFACES}
            self.popup_opacity = "main"
            # 100 is whole static blur (performance default)
            self.maximized_opacity = 100
            self.osd_opacity = int(read_mode_memo("performance", "osd-opacity", "100") or "100")
            self.osd_tint = read_mode_memo("performance", "osd-tint", "#000000") or "#000000"
        else:
            try:
                self.osd_opacity = int(read_mode_memo(self.glass_mode, "osd-opacity", read_memo("osd-opacity", "60") or "60"))
            except ValueError:
                self.osd_opacity = 60
            self.osd_tint = read_mode_memo(self.glass_mode, "osd-tint", read_hex_memo("osd-tint"))
            self.app_tint = read_mode_memo(self.glass_mode, "app-tint-color", read_hex_memo("app-tint-color"))
            self.shell_tint = read_mode_memo(self.glass_mode, "shell-tint-color", read_hex_memo("shell-tint-color"))
            self.dock_tint = read_surface_tint(self.glass_mode, "dock-tint-color")
            self.panel_tint = read_surface_tint(self.glass_mode, "panel-tint-color")
            self.maximized_panel_tint = read_surface_tint(
                self.glass_mode, "maximized-panel-tint-color")
            self.blur_strength = read_percent_memo("blur-strength")
            self.blur_brightness = read_percent_memo(
                "blur-brightness", BLUR_BRIGHTNESS_MIN, BLUR_BRIGHTNESS_MAX)
            self.surface_strength, self.surface_brightness = \
                read_surface_memos(CONF_DIR)
            self.popup_opacity = read_surface_memo(
                CONF_DIR, "popup-opacity", POPUP_OPACITY_MIN, POPUP_OPACITY_MAX)
            # 0 clear, 100 whole; default 100
            self.maximized_opacity = read_bounded_memo(
                "maximized-opacity", MAXIMIZED_OPACITY_MIN,
                MAXIMIZED_OPACITY_MAX, MAXIMIZED_OPACITY_SHIPPED)

        # Which windows the applications component treats. Blur My Shell reads
        # one or the other depending on enable-all, which is the same choice
        # `scope` makes — so the allow list belongs to gtk mode and the block
        # list to all mode. apply_app_blur writes both memos every run, so an
        # empty one here means an empty list rather than a missing file.
        #
        # Normalised through the pin rather than read raw. apply_app_blur puts
        # this window's own class on the allow list and takes anything that
        # would block it off the other one on every run, so the raw memos are
        # not what the next run installs — and a window that showed them raw
        # would be reporting a list it is about to change.
        self.allow = pin_self_allow(read_memo_lines("app-blur-allow"))
        self.block = pin_self_block(read_memo_lines("app-blur-block"))

        # Kept whole, family and colour together, because that is what --icons
        # takes and what the memo holds: "colloid", "colloid-teal", "reversal",
        # "reversal-cyan". The window splits it across two rows and joins it
        # back. A bare family still means "follow the accent" — the mapping from
        # accent to each pack's own colour names lives in lib/steps-assets.sh
        # and is not copied here.
        #
        # "keep" is a memo value like any other: apply_gsettings writes it
        # under --no-icons, because a choice not to touch the key has to
        # survive to the next run or that run sets the key again.
        icons = read_memo("icon-pack", "colloid") or "colloid"
        self.icons = join_icons(*split_icons(icons))
        self.cursors = read_memo("cursor-pack", "moga") or "moga"
        cursor_ids = [c[0] for c in get_cursor_packs()]
        if self.cursors not in cursor_ids:
            self.cursors = "moga" if "moga" in cursor_ids else "adwaita"
        # Independent of the theme above — a different gsettings key, see
        # read_cursor_size.
        self.cursor_size = read_cursor_size()

        # No "keep" spelling to read here, unlike the two above: "system" is
        # already the answer that writes nothing of this project's, so a
        # machine that has never been asked reads no memo and shows it.
        self.font = read_memo("font", "system") or "system"
        if self.font not in [f[0] for f in FONTS]:
            self.font = "system"

        # Empty is a real answer here, and the default one: the key is shared
        # with GNOME Tweaks and with anyone who set it by hand, so until this
        # window is asked to have an opinion it does not have one.
        self.window_buttons = read_memo("window-buttons", "")
        if self.window_buttons not in [w[0] for w in WINDOW_BUTTON_LAYOUTS]:
            self.window_buttons = ""

        # Unlike the layout above, this is this project's own CSS rather than
        # a GNOME setting, so "minimal" — the base sheets' own look — is a
        # real default rather than an unopinionated "leave it" empty string.
        self.titlebutton_style = read_memo("titlebutton-style", "minimal") or "minimal"
        if self.titlebutton_style not in [s[0] for s in TITLEBUTTON_STYLES]:
            self.titlebutton_style = "minimal"

        # A top-level memo in no mode drawer: the sheet is installed or not,
        # whichever glass mode is on, as install_quick_settings_size has it.
        self.quick_settings_size = read_memo("quick-settings-size", "normal") or "normal"
        if self.quick_settings_size not in [q[0] for q in QUICK_SETTINGS_SIZES]:
            self.quick_settings_size = "normal"

        # A top-level memo, not a drawer field: Performance has no blur for a
        # style to shape, so there is nothing for a second copy to hold.
        self.glass_style = read_memo("glass-style", "frosted") or "frosted"
        if self.glass_style not in [g[0] for g in GLASS_STYLES]:
            self.glass_style = "frosted"
        # Kept whatever the style, as apply_glass_style keeps it, so going
        # back to liquid or vibrant brings the windows back the way they were.
        self.liquid_windows = read_memo("liquid-windows", "0") == "1"
        # Off unless asked, as apply_fullscreen_blur defaults it.
        self.fullscreen_blur = read_memo("fullscreen-blur", "0") == "1"
        # Static unless asked, as apply_maximized_blur defaults it.
        self.maximized_blur = ("dynamic" if read_memo("maximized-blur", "static")
                               == "dynamic" else "static")
        # Off unless asked, as apply_osd_device_name defaults it.
        self.osd_device_name = read_memo("osd-device-name", "0") == "1"
        # The capsule unless asked, as apply_osd_style defaults it.
        self.osd_style = "tab" if read_memo("osd-style", "capsule") == "tab" else "capsule"
        # Lucide unless asked, as system_icons_choice defaults it.
        self.system_icons = "pack" if read_memo("system-icons", "lucide") == "pack" else "lucide"
        # On unless asked, and only a 0 turns it off: the resolution block's
        # own reading of this memo, and the helper's.
        self.window_menu = read_memo("window-menu", "1") != "0"
        self.top_bar_icon = read_memo("top-bar-icon", "1") != "0"
        # On unless turned off: the Helper leaves it out only for a 0. With no
        # choice made, a machine that can't show it reads off, so the row isn't
        # a dimmed "on".
        memo = read_memo("game-mode-button")
        self.game_mode_button = (memo != "0" if memo
                                 else game_mode_state() == "ready")
        # Off unless the add-on's sound file says on, as the add-on reads it.
        # There is no memo behind these: the file is the stored choice.
        # The add-on's own root step is opt-in, so with no memo the installed
        # launcher is the stored choice: a machine that has it reads on.
        memo = read_memo("game-mode-keep-apps")
        self.game_mode_keep_apps = (memo == "1" if memo
                                    else os.path.exists(GAME_MODE_ADDON_LAUNCHER))
        self.game_sound_on_gnome = game_mode_sound_on("game-sound-on-gnome")
        self.gnome_sound_in_game = game_mode_sound_on("gnome-sound-in-game")
        # Top-level, and out of bounds is the shipped 40, as
        # resolve_maximized_panel_brightness has it.
        try:
            self.maximized_panel_brightness = int(
                read_memo("maximized-panel-brightness", ""))
        except ValueError:
            self.maximized_panel_brightness = MAXIMIZED_PANEL_BRIGHTNESS_SHIPPED
        if not (MAXIMIZED_PANEL_BRIGHTNESS_MIN <= self.maximized_panel_brightness
                <= MAXIMIZED_PANEL_BRIGHTNESS_MAX):
            self.maximized_panel_brightness = MAXIMIZED_PANEL_BRIGHTNESS_SHIPPED
        # Off unless asked, as apply_smooth_animations defaults it.
        self.smooth_animations = read_memo("smooth-animations", "0") == "1"
        # Top-level, and out of bounds is the shipped 100, as
        # resolve_animation_speed has it.
        self.animation_speed = {}
        for kind in ANIMATION_SPEED_KINDS:
            try:
                speed = int(read_memo("%s-animation-speed" % kind, ""))
            except ValueError:
                speed = ANIMATION_SPEED_SHIPPED
            if not ANIMATION_SPEED_MIN <= speed <= ANIMATION_SPEED_MAX:
                speed = ANIMATION_SPEED_SHIPPED
            self.animation_speed[kind] = speed
        # A top-level memo like the style: the bar is the same height in both
        # modes. Out of bounds is the theme's 40, as resolve_panel_height has it.
        self.panel_height = surface_value(read_memo("panel-height", ""),
                                          PANEL_HEIGHT_MIN, PANEL_HEIGHT_MAX)
        if self.panel_height == "main":
            self.panel_height = PANEL_HEIGHT_THEME

        self.update_check = read_memo("update-check", "1") != "0"
        self.update_channel = read_memo("update-channel", "release")
        if self.update_channel not in [c[0] for c in UPDATE_CHANNELS]:
            self.update_channel = "release"
        # Written by bin/aura-glass-update-check, so the window can say what is
        # waiting without going to the network itself. None means up to date.
        self.update_available = read_memo("update-available") or None

        # Every mode's own settings, so switching tabs can show them without
        # applying anything. The seeds match seed_glass_mode's in
        # lib/steps-modes.sh — which, for every field but the level, seeds a
        # fresh drawer from whatever the top-level memo already holds and
        # falls back to its literal only when that is empty too, so a
        # customised tint or blur strength survives onto a tab that has never
        # been opened rather than resetting to the shipped default. Read raw
        # here (not through self.app_tint and friends, which have already
        # applied their own defaults) so an absent top-level memo reaches the
        # mode-specific literal exactly as the shell's disk_app/disk_shell/
        # disk_strength/disk_scope do.
        disk_transparency = read_memo("app-transparency", "")
        disk_osd_opacity = read_memo("osd-opacity", "")
        disk_osd_tint = read_memo("osd-tint", "")
        disk_app_tint = read_memo("app-tint-color", "")
        disk_shell_tint = read_memo("shell-tint-color", "")
        disk_strength = read_memo("blur-strength", "")
        disk_scope = read_memo("app-blur-scope", "")
        disk_popup = read_memo("popup-blur", "")

        self.modes = {}
        for mode in GLASS_MODES:
            if mode == "performance":
                level = "1.00"
                tint_default = "#000000"
                shell_default = "#000000"
                osd_opacity_default = 100
                osd_tint_default = "#000000"
            else:
                level = disk_transparency or "0"
                tint_default = disk_app_tint or "#000000"
                shell_default = disk_shell_tint or "#000000"
                osd_opacity_default = int(disk_osd_opacity or "60")
                osd_tint_default = disk_osd_tint or "#000000"
            try:
                mode_osd_opacity = int(read_mode_memo(mode, "osd-opacity",
                                                      str(osd_opacity_default)))
            except ValueError:
                mode_osd_opacity = osd_opacity_default
            mode_osd_tint = read_mode_memo(mode, "osd-tint", osd_tint_default)
            try:
                strength = int(read_mode_memo(mode, "blur-strength",
                                              disk_strength or "100"))
            except ValueError:
                strength = 100
            # The main brightness, each surface's own blur and the popups'
            # opacity are read the way load_glass_mode_memos reads them: from
            # the drawer when there is one, missing keys and all, and from the
            # top-level memos seed_glass_mode would copy in when there is not.
            # Performance has no blur, so it has none of them to keep.
            drawer = os.path.join(CONF_DIR, "modes", mode)
            if mode == "performance":
                brightness = 100
                surface_strength = {sid: "main" for sid, _t, _s in BLUR_SURFACES}
                surface_brightness = dict(surface_strength)
                popup_opacity = "main"
                # 100 is whole static blur (performance default)
                maximized_opacity = 100
            else:
                source = drawer if os.path.isdir(drawer) else CONF_DIR
                brightness = surface_value(
                    read_dir_memo(source, "blur-brightness"),
                    surface_brightness_min(), BLUR_BRIGHTNESS_MAX)
                brightness = 100 if brightness == "main" else brightness
                surface_strength, surface_brightness = read_surface_memos(source)
                popup_opacity = read_surface_memo(
                    source, "popup-opacity", POPUP_OPACITY_MIN,
                    POPUP_OPACITY_MAX)
                # 0 clear, 100 whole; default 100
                maximized_opacity = surface_value(
                    read_dir_memo(source, "maximized-opacity"),
                    MAXIMIZED_OPACITY_MIN, MAXIMIZED_OPACITY_MAX)
                maximized_opacity = (MAXIMIZED_OPACITY_SHIPPED
                                     if maximized_opacity == "main"
                                     else maximized_opacity)

            if mode == "performance":
                def_popup = "0"
                def_scope = "none"
            else:
                def_popup = disk_popup or "1"
                def_scope = disk_scope or "all"

            self.modes[mode] = {
                "transparency": read_mode_memo(mode, "app-transparency", level),
                "app_tint": read_mode_memo(mode, "app-tint-color", tint_default),
                "shell_tint": read_mode_memo(mode, "shell-tint-color",
                                             shell_default),
                "dock_tint": read_surface_tint(mode, "dock-tint-color"),
                "panel_tint": read_surface_tint(mode, "panel-tint-color"),
                "maximized_panel_tint": read_surface_tint(
                    mode, "maximized-panel-tint-color"),
                "blur_strength": strength,
                "blur_brightness": brightness,
                "surface_strength": surface_strength,
                "surface_brightness": surface_brightness,
                "popup_opacity": popup_opacity,
                "maximized_opacity": maximized_opacity,
                "popup_blur": read_mode_memo(mode, "popup-blur", def_popup) != "0",
                "scope": read_mode_memo(mode, "app-blur-scope", def_scope),
                "osd_opacity": mode_osd_opacity,
                "osd_tint": mode_osd_tint,
            }

        # The mode in force is the live state whatever its drawer says: the
        # drawer is written at the end of a run, and a memo edited by hand must
        # not outrank the sheet that is actually installed.
        if self.glass_mode in self.modes:
            self.modes[self.glass_mode].update({
                "transparency": self.transparency,
                "app_tint": self.app_tint,
                "shell_tint": self.shell_tint,
                "dock_tint": self.dock_tint,
                "panel_tint": self.panel_tint,
                "maximized_panel_tint": self.maximized_panel_tint,
                "blur_strength": self.blur_strength,
                "blur_brightness": self.blur_brightness,
                "surface_strength": dict(self.surface_strength),
                "surface_brightness": dict(self.surface_brightness),
                "popup_opacity": self.popup_opacity,
                "maximized_opacity": self.maximized_opacity,
                "popup_blur": self.popup_blur,
                "scope": self.scope,
                "osd_opacity": self.osd_opacity,
                "osd_tint": self.osd_tint,
            })

    def flags_against(self, other):
        """The install.sh arguments that turn `other` into `self`.

        Only differences, because install.sh resolves an absent flag from the
        memo it wrote last time. Sending the full set every time would work but
        would make every Apply an assertion about settings the user did not
        touch, which is how a GUI ends up undoing a CLI choice it never showed.
        """
        args = []
        if self.accent != other.accent:
            args += ["--accent", self.accent]

        # Whole, family and colour together, which is the spelling --icons
        # takes. A bare family goes out bare: accent_to_reversal and
        # colloid_color in lib/steps-assets.sh turn that into each pack's own
        # colour name, which is not the accent's for several of them — Reversal
        # has no teal, yellow or slate, and Colloid calls blue "default".
        # Resolving it here would be a second copy of those mappings, and the
        # copy that used to exist in the wizard was wrong.
        if self.icons != other.icons:
            if self.icons == "keep":
                args.append("--no-icons")
            else:
                args += ["--icons", self.icons]
        if self.cursors != other.cursors:
            if self.cursors == "keep":
                args.append("--no-cursors")
            else:
                args += ["--cursors", self.cursors]
        # A separate flag rather than folded into --cursors: the size is a
        # different gsettings key, changeable with the theme kept as-is.
        if self.cursor_size != other.cursor_size:
            args += ["--cursor-size", str(self.cursor_size)]
        # One value with no "keep" beside it, because going back is one of the
        # four: --font system is the way out, not the absence of a flag.
        if self.font != other.font:
            args += ["--font", self.font]

        if self.update_check != other.update_check:
            args.append("--update-check" if self.update_check
                        else "--no-update-check")
        if self.update_channel != other.update_channel:
            args += ["--update-channel", self.update_channel]

        # Only ever on the way to a layout, never back to none. There is no flag
        # for "stop having an opinion" because there is nothing to restore to:
        # the value this overwrote was not recorded, and inventing GNOME's
        # default as the way back would assert a layout over whatever the user
        # actually had. Going back to "Leave as it is" leaves the last applied
        # layout standing, which the row says.
        if self.window_buttons != other.window_buttons and self.window_buttons:
            args += ["--window-buttons", self.window_buttons]
        if self.titlebutton_style != other.titlebutton_style:
            args += ["--titlebar-button-style", self.titlebutton_style]
        if self.quick_settings_size != other.quick_settings_size:
            args += ["--quick-settings-size", self.quick_settings_size]
        if self.glass_style != other.glass_style:
            args += ["--glass-style", self.glass_style]
        if self.liquid_windows != other.liquid_windows:
            args.append("--liquid-windows" if self.liquid_windows
                        else "--no-liquid-windows")
        if self.fullscreen_blur != other.fullscreen_blur:
            args.append("--fullscreen-blur" if self.fullscreen_blur
                        else "--no-fullscreen-blur")
        if self.maximized_blur != other.maximized_blur:
            args += ["--maximized-blur", self.maximized_blur]
        if self.osd_device_name != other.osd_device_name:
            args.append("--osd-device-name" if self.osd_device_name
                        else "--no-osd-device-name")
        if self.osd_style != other.osd_style:
            args += ["--osd-style", self.osd_style]
        if self.system_icons != other.system_icons:
            args += ["--system-icons", self.system_icons]
        if self.window_menu != other.window_menu:
            args.append("--window-menu" if self.window_menu
                        else "--no-window-menu")
        if self.top_bar_icon != other.top_bar_icon:
            args.append("--top-bar-icon" if self.top_bar_icon
                        else "--no-top-bar-icon")
        if self.game_mode_button != other.game_mode_button:
            args.append("--game-mode-button" if self.game_mode_button
                        else "--no-game-mode-button")
        if self.game_mode_keep_apps != other.game_mode_keep_apps:
            args.append("--game-mode-keep-apps" if self.game_mode_keep_apps
                        else "--no-game-mode-keep-apps")
        if self.game_sound_on_gnome != other.game_sound_on_gnome:
            args.append("--game-mode-game-sound" if self.game_sound_on_gnome
                        else "--no-game-mode-game-sound")
        if self.gnome_sound_in_game != other.gnome_sound_in_game:
            args.append("--game-mode-desktop-sound" if self.gnome_sound_in_game
                        else "--no-game-mode-desktop-sound")
        if self.maximized_panel_brightness != other.maximized_panel_brightness:
            args += ["--maximized-panel-brightness",
                     str(self.maximized_panel_brightness)]
        if self.smooth_animations != other.smooth_animations:
            args.append("--smooth-animations" if self.smooth_animations
                        else "--no-smooth-animations")
        for kind in ANIMATION_SPEED_KINDS:
            if self.animation_speed[kind] != other.animation_speed[kind]:
                args += ["--%s-animation-speed" % kind,
                         str(self.animation_speed[kind])]
        if self.panel_height != other.panel_height:
            args += ["--panel-height", str(self.panel_height)]
        # --radius-custom implies the custom preset, so it stands in for
        # --radius-preset rather than joining it. Sent when the eight values
        # moved even if the preset name did not, because "custom" says nothing
        # about which custom.
        if self.radius == "custom":
            if (other.radius != "custom"
                    or self.radius_custom != other.radius_custom):
                args += ["--radius-custom",
                         ",".join(str(v) for v in self.radius_custom)]
        elif self.radius != other.radius:
            args += ["--radius-preset", self.radius]

        # The mode first, and the flags it already implies are not restated.
        # install.sh resolves a mode into exactly these, so sending both would
        # be redundant.
        mode_changed = self.glass_mode != other.glass_mode
        if mode_changed:
            args += ["--glass-mode", self.glass_mode]

        # The honest baseline once the mode has moved is the drawer of the
        # mode being entered, not `other` itself: self.modes[mode] in
        # Settings.__init__ populates it from exactly the files install.sh's
        # load_glass_mode_memos (lib/steps-modes.sh) will read if this Apply
        # says nothing about a field, so comparing against it tells the truth
        # about whether the widgets are asking for something the drawer does
        # not already hold — nothing to send when they are not, the edit when
        # they are.
        into = other.modes.get(self.glass_mode) if mode_changed else None

        def base(field):
            return into[field] if into is not None else getattr(other, field)

        scope_base = base("scope")
        transparency_base = base("transparency")
        popup_base = base("popup_blur")
        app_tint_base = base("app_tint")
        shell_tint_base = base("shell_tint")
        osd_opacity_base = base("osd_opacity")
        osd_tint_base = base("osd_tint")

        # Only frosted has a scope to send: performance has blur disabled.
        if self.glass_mode == "frosted" and self.scope != scope_base:
            args.append({"gtk": "--gtk-apps-blur",
                         "all": "--all-apps-blur",
                         "none": "--no-window-blur"}[self.scope])

        # --no-window-blur moves the level to 0.95 unless the level is given,
        # so the level goes after the scope flag and always states itself
        # when either one is not what the baseline already holds.
        if (self.transparency != transparency_base
                or (self.glass_mode == "frosted"
                    and self.scope != scope_base)):
            if self.transparency == "0":
                args.append("--no-app-transparency")
            else:
                args += ["--app-transparency", self.transparency]

        if self.glass_mode != "performance":
            if self.popup_blur != popup_base:
                args.append("--popup-blur" if self.popup_blur
                            else "--no-popup-blur")

        # The two tints. Sent as the value rather than as an on/off, because
        # black is a value in its own right — it is the state the sheets ship
        # in, and asking for it again is how a tint is undone.
        #
        # The app tint rides inside the transparency sheet, which is only
        # installed while there is transparency to tint. Sending it with the
        # windows opaque would write a memo that install_transparency_css
        # returns before reading, so the window would show a colour that is not
        # on the disk — the row is insensitive there for the same reason.
        if self.app_tint != app_tint_base and self.transparency != "0":
            args += ["--app-tint-color", self.app_tint]
        if self.shell_tint != shell_tint_base:
            args += ["--shell-tint-color", self.shell_tint]
        # The surfaces with a colour of their own. Sent as a value for the same
        # reason, with main as the one that undoes it.
        if self.dock_tint != base("dock_tint"):
            args += ["--dock-tint-color", self.dock_tint]
        if self.panel_tint != base("panel_tint"):
            args += ["--panel-tint-color", self.panel_tint]
        if self.maximized_panel_tint != base("maximized_panel_tint"):
            args += ["--maximized-panel-tint-color", self.maximized_panel_tint]

        # The blur strength is not part of a mode's identity the way level and
        # tint are — every mode's drawer seeds it to the same 100, and nothing
        # in apply_glass_mode ever moves it — so unlike them it stays a plain
        # comparison against `other`, never the drawer.
        if self.glass_mode != "performance":
            if self.blur_strength != other.blur_strength:
                args += ["--blur-strength", str(self.blur_strength)]

            # Beside the strength and compared the same way, for the same reason
            # its comment gives: none of these is part of a mode's identity, so
            # each is a plain comparison against `other` rather than against
            # the drawer. A surface handed back to the main slider is sent as
            # "main", which is how install.sh is told to forget its own value.
            if self.blur_brightness != other.blur_brightness:
                args += ["--blur-brightness", str(self.blur_brightness)]
            # Not part of a mode's identity either, so the same plain
            # comparison. Zero is --no-grain, the way "off" is spelled
            # elsewhere in this list.
            if self.grain != other.grain:
                args += (["--grain", "%.2f" % (self.grain / 100)]
                         if self.grain else ["--no-grain"])
            for sid, _title, _subtitle in BLUR_SURFACES:
                if self.surface_strength[sid] != other.surface_strength[sid]:
                    args += ["--%s-blur-strength" % sid,
                             str(self.surface_strength[sid])]
                if self.surface_brightness[sid] != other.surface_brightness[sid]:
                    args += ["--%s-brightness" % sid,
                             str(self.surface_brightness[sid])]
            if self.popup_opacity != other.popup_opacity:
                args += ["--popup-opacity", str(self.popup_opacity)]
            if self.maximized_opacity != other.maximized_opacity:
                args += ["--maximized-opacity", str(self.maximized_opacity)]
            if self.osd_opacity != osd_opacity_base:
                args += ["--osd-opacity", str(self.osd_opacity)]
            if self.osd_tint != osd_tint_base:
                args += ["--osd-tint", self.osd_tint]

        # Whichever list changed, consulted by the mode in force or not.
        #
        # This used to send only the consulted one, on the grounds that a list
        # the user had never seen had no business appearing in the argument
        # line. That held while the window showed one list at a time. It edits
        # both now — they are two memos that survive every mode switch, and
        # apply_app_blur writes both keys every run — so the idle list is one
        # the user did see and did change, and dropping it here would throw the
        # edit away at the next reload without saying so.
        if self.allow != other.allow:
            args += ["--app-blur-allow", ",".join(self.allow)]
        if self.block != other.block:
            args += ["--app-blur-block", ",".join(self.block)]

        return args


class Swatch(Gtk.DrawingArea):
    """One colour as a rounded chip, with a ring on it when it is the one in use.

    Drawn rather than styled: a CSS class per colour would mean loading a
    provider every time a swatch changed, and there are dozens of them on
    screen at once. A colour of None is an empty chip with a slash through it,
    for the top bar over the desktop while it is clear glass.
    """

    def __init__(self, colour, size=22, radius=6):
        super().__init__(content_width=size, content_height=size)
        self._colour = colour
        self._radius = radius
        self._ring = False
        self.set_draw_func(self._draw)

    def set_colour(self, colour):
        if colour != self._colour:
            self._colour = colour
            self.queue_draw()

    def set_ring(self, on):
        if bool(on) != self._ring:
            self._ring = bool(on)
            self.queue_draw()

    def _draw(self, _area, cr, width, height):
        # Pulled in when a ring is around it, so the ring is outside the colour
        # rather than sitting on top of the edge of it.
        inset = 4.0 if self._ring else 0.0
        rounded_path(cr, inset, inset, width - inset * 2, height - inset * 2,
                     max(2.0, self._radius - inset))
        # Borderless. A hairline gave the near-black chips an edge against the
        # window's ground, but it read as a white border round every colour.
        if self._colour is not None:
            rgba = parse_hex(self._colour)
            cr.set_source_rgb(rgba.red, rgba.green, rgba.blue)
            cr.fill()
        else:
            # No colour to fill with, so the outline is all there is to see.
            cr.set_source_rgba(1, 1, 1, 0.22)
            cr.set_line_width(1)
            cr.stroke()
            cr.move_to(inset + 3, height - inset - 3)
            cr.line_to(width - inset - 3, inset + 3)
            cr.stroke()

        if self._ring:
            accent = accent_rgba(self)
            rounded_path(cr, 1, 1, width - 2, height - 2, self._radius)
            cr.set_source_rgba(accent.red, accent.green, accent.blue, 1)
            cr.set_line_width(2)
            cr.stroke()


class TintScene(Gtk.DrawingArea):
    """Three small desktops, wearing the tints, whose surfaces can be clicked.

    Desktop, overview and a maximized window, because those are the three
    places the surfaces differ: the top bar is two different colours across
    them, and the dock is only ever in one. It paints each surface at the alpha
    its sheet does, over a dark ground in this window's own family, so a
    low-alpha surface looks like one, and the bars and windows move with the
    sliders under it (set_look). The chips beside it do the same job for a
    keyboard or a screen reader.
    """

    # Dark and neutral rather than a picture: the thumbnails sit inside a dark
    # frosted window, and a bright stand-in wallpaper made every tint read
    # warmer and lighter than the sheet paints it. Flat enough that a surface's
    # own alpha is what lightens or darkens it, with a top-light so the three
    # still read as screens.
    GROUND = ((0.0, 0.32, 0.31, 0.31), (0.55, 0.27, 0.26, 0.27),
              (1.0, 0.18, 0.18, 0.19))
    LABEL_HEIGHT = 20
    GAP = 10

    def __init__(self, solid, on_select):
        super().__init__(content_height=136, hexpand=True)
        # The dock's alpha in the sheet this mode wears: shell-00-flat.css, or
        # shell-80-solid.css with no blur behind it.
        self._dock_alpha = 0.99 if solid else 0.42
        self._on_select = on_select
        self._tints = {}
        self._target = "all"
        self._hover = None
        self._regions = []
        self._window_alpha = 0.85
        self._bar_share = 0.13
        self._shade_alpha = 0.6
        self.set_draw_func(self._draw)

        click = Gtk.GestureClick()
        click.connect("released", self._on_released)
        self.add_controller(click)
        motion = Gtk.EventControllerMotion()
        motion.connect("motion", self._on_motion)
        motion.connect("leave", self._on_leave)
        self.add_controller(motion)
        self.set_has_tooltip(True)
        self.connect("query-tooltip", self._on_tooltip)

    def show_state(self, tints, target):
        self._tints = tints
        self._target = target
        self.queue_draw()

    def set_look(self, opacity, panel_height, maximized_brightness):
        """The sliders that show at this size: opacity 0-1, bar in px, shade %."""
        self._window_alpha = opacity
        # A thumbnail stands for about a 280 px tall screen: enough that the
        # bar's whole 24-48 px range is a visible move without it looking huge.
        self._bar_share = panel_height / 280
        self._shade_alpha = (100 - maximized_brightness) / 100
        self.queue_draw()

    def _surface_at(self, x, y):
        # Backwards, so what is painted on top is what gets the click.
        for surface, rx, ry, rw, rh, _radius in reversed(self._regions):
            if rx <= x <= rx + rw and ry <= y <= ry + rh:
                return surface
        return None

    def _on_released(self, _gesture, _count, x, y):
        surface = self._surface_at(x, y)
        if surface is not None:
            self._on_select(surface)

    def _on_motion(self, _controller, x, y):
        surface = self._surface_at(x, y)
        if surface != self._hover:
            self._hover = surface
            self.set_cursor_from_name("pointer" if surface else None)
            self.queue_draw()

    def _on_leave(self, _controller):
        self._hover = None
        self.queue_draw()

    def _on_tooltip(self, _widget, x, y, _keyboard, tooltip):
        surface = self._surface_at(x, y)
        if surface is None:
            return False
        tooltip.set_text(dict((t, title) for t, title, _s in TINT_TARGETS)[surface])
        return True

    def _paint(self, cr, surface, x, y, w, h, radius, alpha):
        """One surface, in its colour at its sheet's alpha, as a click target."""
        colour = resolve_tint(self._tints, surface) if self._tints else None
        rounded_path(cr, x, y, w, h, radius)
        if colour is None:
            # Clear glass: no colour of its own, so only a faint lift to find it by.
            cr.set_source_rgba(1, 1, 1, 0.06)
        else:
            rgba = parse_hex(colour)
            cr.set_source_rgba(rgba.red, rgba.green, rgba.blue, alpha)
        cr.fill()
        self._regions.append((surface, x, y, w, h, radius))

    @staticmethod
    def _marks(cr, x, y, size, count, step):
        """A row of small pale squares: the icons on a dock, the bar's items."""
        cr.set_source_rgba(1, 1, 1, 0.75)
        for index in range(count):
            rounded_path(cr, x + index * step, y, size, size, size * 0.25)
            cr.fill()

    def _draw_desktop(self, cr, x, y, w, h):
        bar = h * self._bar_share
        self._paint(cr, "panel", x, y, w, bar, 0, 0.42)
        self._marks(cr, x + 6, y + bar * 0.3, bar * 0.4, 3, bar * 0.7)
        self._paint(cr, "app", x + w * 0.08, y + h * 0.24, w * 0.56, h * 0.62, 5,
                    self._window_alpha)
        self._paint(cr, "shell", x + w * 0.58, y + h * 0.17, w * 0.34, h * 0.44, 4,
                    0.85)

    def _draw_overview(self, cr, x, y, w, h):
        self._paint(cr, "dock", x + w * 0.30, y + h * 0.08, w * 0.40, h * 0.12,
                    h * 0.06, self._dock_alpha)
        self._paint(cr, "app", x + w * 0.20, y + h * 0.27, w * 0.60, h * 0.42, 3,
                    self._window_alpha)
        dock_h = h * 0.17
        dock_y = y + h * 0.77
        self._paint(cr, "dock", x + w * 0.20, dock_y, w * 0.60, dock_h, 5,
                    self._dock_alpha)
        icon = dock_h * 0.55
        self._marks(cr, x + w * 0.20 + icon * 0.6, dock_y + dock_h * 0.22, icon,
                    4, icon * 1.5)

    def _draw_maximized(self, cr, x, y, w, h):
        bar = h * self._bar_share
        self._paint(cr, "app", x, y + bar, w, h - bar, 0, self._window_alpha)
        self._paint(cr, "maximized", x, y, w, bar, 0, self._shade_alpha)
        self._marks(cr, x + 6, y + bar * 0.3, bar * 0.4, 3, bar * 0.7)

    def _draw(self, _area, cr, width, height):
        self._regions = []
        accent = accent_rgba(self)
        fg = self.get_color()
        thumb_h = height - self.LABEL_HEIGHT
        thumb_w = (width - self.GAP * 2) / 3
        scenes = (("Desktop", self._draw_desktop),
                  ("Overview", self._draw_overview),
                  ("Maximized app", self._draw_maximized))
        for index, (title, paint) in enumerate(scenes):
            x = index * (thumb_w + self.GAP)
            cr.save()
            rounded_path(cr, x, 0, thumb_w, thumb_h, 8)
            cr.clip()
            gradient = cairo.LinearGradient(x, 0, x + thumb_w, thumb_h)
            for stop, red, green, blue in self.GROUND:
                gradient.add_color_stop_rgb(stop, red, green, blue)
            cr.set_source(gradient)
            cr.paint()
            paint(cr, x, 0, thumb_w, thumb_h)
            cr.restore()
            # A faint edge so each desktop reads as its own screen against the
            # window behind it. The selection outline stays per surface,
            # drawn later over this.
            rounded_path(cr, x + 0.5, 0.5, thumb_w - 1, thumb_h - 1, 8)
            cr.set_source_rgba(1, 1, 1, 0.14)
            cr.set_line_width(1)
            cr.stroke()

            cr.select_font_face("sans")
            cr.set_font_size(11)
            extents = cr.text_extents(title)
            cr.move_to(x + (thumb_w - extents.width) / 2, height - 5)
            cr.set_source_rgba(fg.red, fg.green, fg.blue, 0.7)
            cr.show_text(title)

        # Over everything, so an outline is never painted over by its neighbour.
        for surface, x, y, w, h, radius in self._regions:
            if tint_target_covers(self._target, surface):
                cr.set_source_rgba(accent.red, accent.green, accent.blue, 1)
                cr.set_line_width(2)
            elif surface == self._hover:
                cr.set_source_rgba(1, 1, 1, 0.8)
                cr.set_line_width(1)
            else:
                continue
            rounded_path(cr, x + 1, y + 1, w - 2, h - 2, max(0, radius - 1))
            cr.stroke()


class WallpaperWatch:
    """The wallpaper GNOME is showing, read for colour and kept current.

    One for the whole window, because there is one wallpaper and a palette per
    mode. The picture is decoded and sampled on a thread: the settings window
    must not stall on a 4K JPEG, or on a JXL, which takes far longer. A palette
    opened before that is done starts on the fixed set and is refilled.

    Dark first, then the other, because the theme is dark-only: picture-uri-dark
    is the key GNOME is using whenever this desktop is as it is meant to be.
    """

    SCHEMA = "org.gnome.desktop.background"
    # Sampling more than this finds nothing new: the colours that matter are
    # regions, and an edge's worth of pixels can't outvote them.
    SAMPLE_SIZE = 72

    _shared = None

    @classmethod
    def shared(cls):
        if cls._shared is None:
            cls._shared = cls()
        return cls._shared

    def __init__(self):
        self.analysis = None
        self._source = None
        self._generation = 0
        self._listeners = []
        self._settings = None
        schemas = Gio.SettingsSchemaSource.get_default()
        if schemas is not None and schemas.lookup(self.SCHEMA, True) is not None:
            self._settings = Gio.Settings(schema_id=self.SCHEMA)
            self._settings.connect("changed", lambda *_args: self.refresh())
        self.refresh()

    def subscribe(self, listener):
        self._listeners.append(listener)

    def unsubscribe(self, listener):
        self._listeners.remove(listener)

    def _colours(self):
        """A background with no picture: one colour, or the two of a gradient."""
        keys = ["primary-color"]
        if self._settings.get_string("color-shading-type") != "solid":
            keys.append("secondary-color")
        colours = []
        for key in keys:
            rgba = Gdk.RGBA()
            if not rgba.parse(self._settings.get_string(key)):
                return None
            colours.append((rgba.red, rgba.green, rgba.blue))
        return ("colours", tuple(colours))

    def _read_source(self):
        """What is being shown, as something that compares unequal if it changes."""
        if self._settings is None:
            return None
        if self._settings.get_string("picture-options") == "none":
            return self._colours()
        uri = self._settings.get_string("picture-uri-dark") \
            or self._settings.get_string("picture-uri")
        if not uri:
            return self._colours()
        path = Gio.File.new_for_uri(uri).get_path()
        if path is not None and path.endswith(".xml"):
            path = wallpaper_palette.slideshow_frame(path)
        if path is None:
            return None
        try:
            return ("picture", path, os.stat(path).st_mtime)
        except OSError:
            return None

    def refresh(self):
        """Read the wallpaper again if it is not the one last read."""
        source = self._read_source()
        if source == self._source and self.analysis is not None:
            return
        self._source = source
        self._generation += 1
        if source is None:
            self._finish(self._generation, None)
            return
        threading.Thread(target=self._analyse,
                         args=(source, self._generation), daemon=True).start()

    def _analyse(self, source, generation):
        analysis = None
        try:
            if source[0] == "colours":
                analysis = wallpaper_palette.analyse_colours(source[1])
            else:
                pixbuf = GdkPixbuf.Pixbuf.new_from_file_at_scale(
                    source[1], self.SAMPLE_SIZE, self.SAMPLE_SIZE, True)
                analysis = wallpaper_palette.analyse_pixels(
                    pixbuf.get_pixels(), pixbuf.get_width(), pixbuf.get_height(),
                    pixbuf.get_rowstride(), pixbuf.get_n_channels())
        except (GLib.Error, OSError, ValueError):
            pass                        # the fixed set is the answer to this
        GLib.idle_add(self._finish, generation, analysis)

    def _finish(self, generation, analysis):
        # A wallpaper changed twice quickly can finish out of order.
        if generation == self._generation:
            self.analysis = analysis
            for listener in list(self._listeners):
                listener()
        return GLib.SOURCE_REMOVE


def backdrop_surface(backdrop):
    """A blur's grid of averages as a tiny image, for GlassSwatch to stretch."""
    grid = backdrop.grid
    surface = cairo.ImageSurface(cairo.FORMAT_RGB24, len(grid[0]), len(grid))
    data = surface.get_data()
    for y, row in enumerate(grid):
        for x, (red, green, blue) in enumerate(row):
            pixel = (round(red * 255) << 16) | (round(green * 255) << 8) \
                | round(blue * 255)
            offset = y * surface.get_stride() + x * 4
            data[offset:offset + 4] = pixel.to_bytes(4, sys.byteorder)
    surface.mark_dirty()
    return surface


class GlassSwatch(Swatch):
    """A suggestion as it looks in use: its ground, at its alpha, over the blur.

    Rather than the flat hex, which tells nobody anything here: two tints a long
    way apart in hex can land together on the glass, and the one that looks
    vivid as paint is often the one that disappears there. Hover names the hex.
    """

    def __init__(self, size=36, radius=10):
        super().__init__(TINT_DEFAULT, size=size, radius=radius)
        self._backdrop = None
        self._ground = (0.0, 0.0, 0.0)
        self._alpha = 1.0

    def show_on_glass(self, backdrop, ground, alpha):
        self._backdrop = backdrop
        self._ground = ground
        self._alpha = alpha
        self.queue_draw()

    def _draw(self, _area, cr, width, height):
        inset = 4.0 if self._ring else 0.0
        radius = max(2.0, self._radius - inset)
        if self._backdrop is not None:
            cr.save()
            rounded_path(cr, inset, inset, width - inset * 2, height - inset * 2,
                         radius)
            cr.clip()
            cr.scale(width / self._backdrop.get_width(),
                     height / self._backdrop.get_height())
            cr.set_source_surface(self._backdrop, 0, 0)
            # Stretched smooth, so the grid looks like the blur it stands for.
            cr.get_source().set_filter(cairo.FILTER_BILINEAR)
            cr.get_source().set_extend(cairo.EXTEND_PAD)
            cr.paint()
            cr.restore()
        rounded_path(cr, inset, inset, width - inset * 2, height - inset * 2, radius)
        cr.set_source_rgba(*self._ground, self._alpha)
        cr.fill()

        if self._ring:
            accent = accent_rgba(self)
            rounded_path(cr, 1, 1, width - 2, height - 2, self._radius)
            cr.set_source_rgba(accent.red, accent.green, accent.blue, 1)
            cr.set_line_width(2)
            cr.stroke()


class TintPalette(Gtk.Box):
    """The colours on offer: three rows, for the wallpaper and the surface in hand.

    Worked out in wallpaper_palette.py, per surface, because each one does
    something else with a tint: the same hex is a hint of colour on a window and
    all of it on a dock. So the rows move when the chosen surface does, and when
    its sliders do, and when the wallpaper or the accent changes.

    Live rather than OK and Cancel, because what a tint does is only legible on the real
    desktop, which live preview repaints as this moves. Every click goes
    straight back to the editor, which is still nothing anyone has installed:
    Apply is the only thing that writes a tint to disk.

    GTK's stock chooser stays behind More colours, for anything not on here. It
    cannot be the palette itself: its swatches are GNOME's, with no way to
    replace them, and they are nearly all too light to be a tint.
    """

    # After the last move of a slider: filling the rows takes long enough to be
    # felt as a stutter in a drag.
    LOOK_SETTLE_MS = 150
    # A pick is a whole preview, so a drag asks for one each time it pauses.
    TONE_SETTLE_MS = 120

    def __init__(self, on_pick, target, look):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self._on_pick = on_pick
        self._current = None
        self._loading = False
        self._target = target
        self._look = look
        self._settle = 0
        self._painted = (None, None)

        self._rows = []
        for index in range(3):
            title = self._heading("")
            if index:
                title.set_margin_top(6)
            self.append(title)
            buttons = [self._swatch_button()
                       for _i in range(wallpaper_palette.ROW_LENGTH)]
            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL,
                          halign=Gtk.Align.CENTER)
            for button in buttons:
                row.append(button)
            self.append(row)
            self._rows.append((title, buttons))

        tone = Gtk.Grid(column_spacing=12, row_spacing=2, margin_top=6)
        self._brightness = self._tone_scale(tone, 0, "Brightness")
        self._intensity = self._tone_scale(tone, 1, "Intensity")
        self.append(tone)
        # What the sliders are holding, rather than read back from the hex each
        # move: a colour rounded to eight bits and pulled back into sRGB would
        # drift in hue as it was dragged, and one taken down to black would have
        # no hue left to come back up with. A grey starts from the accent's.
        self._tone_hue = wallpaper_palette.oklch_of(rgba_hex(Adw.AccentColor.to_rgba(
            Adw.StyleManager.get_default().get_accent_color())))[2]
        self._tone_colour = None
        self._tone_timer = 0

        custom = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6,
                         halign=Gtk.Align.CENTER, margin_top=6)
        self._entry = Gtk.Entry(width_chars=9, max_length=7,
                                placeholder_text="#rrggbb",
                                tooltip_text="Any colour, as hex")
        self._entry.add_css_class("monospace")
        self._entry.connect("changed", self._on_entry)
        custom.append(self._entry)
        more = Gtk.Button(label="More colours…")
        more.connect("clicked", self._on_custom)
        custom.append(more)
        self.append(custom)

        self._accent_handler = Adw.StyleManager.get_default().connect(
            "notify::accent-color", self._fill)
        self._watch = WallpaperWatch.shared()
        self._watch.subscribe(self._fill)
        self._fill()
        # A slideshow moves on, and a file can be replaced under the same name,
        # with nothing in gsettings to say so.
        self._watch.refresh()

    def release(self):
        """Let go of what would outlive this otherwise."""
        Adw.StyleManager.get_default().disconnect(self._accent_handler)
        self._watch.unsubscribe(self._fill)
        if self._settle:
            GLib.source_remove(self._settle)
            self._settle = 0
        self._cancel_tone()

    @staticmethod
    def _heading(text):
        label = Gtk.Label(label=text, xalign=0)
        label.add_css_class("caption-heading")
        label.add_css_class("dim-label")
        return label

    def _swatch_button(self):
        swatch = GlassSwatch()
        button = Gtk.Button(child=swatch)
        button.add_css_class("aura-swatch")
        button._swatch = swatch
        button._value = TINT_DEFAULT
        button.connect("clicked", lambda b: self._on_pick(b._value))
        return button

    def set_context(self, target, look):
        """The surface a pick lands on, and the sliders it is seen through."""
        if target != self._target:
            # A drag still settling was about the surface being left.
            self._cancel_tone()
            self._target = target
            self._look = look
            self._fill()
        elif look != self._look:
            self._look = look
            if self._settle:
                GLib.source_remove(self._settle)
            self._settle = GLib.timeout_add(self.LOOK_SETTLE_MS, self._on_settled)

    def _on_settled(self):
        self._settle = 0
        self._fill()
        return GLib.SOURCE_REMOVE

    def _backdrop_surface(self, backdrop):
        # Twenty-four swatches, one wallpaper. Kept until the wallpaper changes.
        if self._painted[0] is not backdrop:
            self._painted = (backdrop, backdrop_surface(backdrop))
        return self._painted[1]

    def _fill(self, *_args):
        """Fill the swatches for the wallpaper and accent showing right now."""
        analysis = self._watch.analysis
        accent = Adw.StyleManager.get_default().get_accent_color()
        rows = wallpaper_palette.suggest(
            analysis,
            wallpaper_palette.GlassModel(self._target, **self._look),
            rgba_hex(Adw.AccentColor.to_rgba(accent)), accent.value_nick)
        backdrop = self._backdrop_surface(
            analysis.backdrop if analysis is not None
            else wallpaper_palette.FALLBACK)
        for (label, buttons), (title, suggestions) in zip(self._rows, rows):
            label.set_label(title)
            for button, suggestion in zip(buttons, suggestions):
                button._value = suggestion.colour
                button.set_tooltip_text("%s · %s" % (suggestion.role,
                                                     suggestion.colour))
                button._swatch.show_on_glass(backdrop, suggestion.ground,
                                             suggestion.alpha)
        self.select(self._current)

    def select(self, colour):
        """Show a colour as the one in use, without asking for it again."""
        self._current = colour
        for _title, buttons in self._rows:
            for button in buttons:
                button._swatch.set_ring(button._value == colour)
        self._sync_tone(colour)
        # Empty for a surface with no colour, rather than the last one's hex.
        if self._entry.get_text().strip().lower() != (colour or ""):
            self._loading = True
            self._entry.set_text(colour or "")
            self._loading = False

    def _tone_scale(self, grid, line, title):
        label = Gtk.Label(label=title, xalign=0)
        label.add_css_class("caption")
        grid.attach(label, 0, line, 1, 1)
        scale = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
        scale.set_hexpand(True)
        scale.set_draw_value(False)
        scale.connect("value-changed", self._on_tone_changed)
        grid.attach(scale, 1, line, 1, 1)
        return scale

    def _sync_tone(self, colour):
        """Set the sliders to a colour that did not come from them."""
        # The shell keeps its grounds' own lightness and takes only hue and
        # saturation from a tint (tools/apply-shell-tint.py), so this slider would
        # do next to nothing there.
        shell = self._target == "shell"
        self._brightness.set_sensitive(colour is not None and not shell)
        self._brightness.set_tooltip_text(
            "The shell keeps its own lightness" if shell else None)
        self._intensity.set_sensitive(colour is not None)
        if colour is None or colour == self._tone_colour:
            return
        self._cancel_tone()
        self._tone_colour = None
        lightness, chroma, hue = wallpaper_palette.oklch_of(colour)
        # Under this it is a grey, and its "hue" is rounding error.
        if chroma >= 0.004:
            self._tone_hue = hue
        most = wallpaper_palette.max_chroma(lightness, self._tone_hue)
        self._loading = True
        self._brightness.set_value(lightness * 100)
        self._intensity.set_value(min(1.0, chroma / most) * 100 if most else 0)
        self._loading = False

    def _on_tone_changed(self, _scale):
        if self._loading:
            return
        lightness = self._brightness.get_value() / 100
        # Intensity as a share of what this hue can show at this lightness, not
        # as raw chroma: sRGB holds far less of it near black and near white, so
        # raw chroma would leave most of the slider doing nothing there, and full
        # is always the most this colour can be.
        chroma = self._intensity.get_value() / 100 \
            * wallpaper_palette.max_chroma(lightness, self._tone_hue)
        self._tone_colour = wallpaper_palette.hex_of(wallpaper_palette.oklch_to_rgb(
            lightness, chroma, self._tone_hue))
        if self._tone_timer:
            GLib.source_remove(self._tone_timer)
        self._tone_timer = GLib.timeout_add(self.TONE_SETTLE_MS, self._on_tone_settled)

    def _on_tone_settled(self):
        self._tone_timer = 0
        if self._tone_colour != self._current:
            self._on_pick(self._tone_colour)
        return GLib.SOURCE_REMOVE

    def _cancel_tone(self):
        if self._tone_timer:
            GLib.source_remove(self._tone_timer)
            self._tone_timer = 0

    def _on_entry(self, entry):
        if self._loading:
            return
        text = entry.get_text().strip().lower()
        if not text.startswith("#"):
            text = "#" + text
        # Silently, on every keystroke: half a hex colour is a colour being
        # typed, not a mistake, and an error label that flashed through six
        # characters of every entry would be noise.
        if HEX_COLOR.match(text) and text != self._current:
            self._on_pick(text)

    def _on_custom(self, _button):
        dialog = Gtk.ColorDialog(with_alpha=False, title="Tint")
        dialog.choose_rgba(self.get_root(),
                           parse_hex(self._current or TINT_DEFAULT), None,
                           self._on_custom_done)

    def _on_custom_done(self, dialog, result):
        try:
            rgba = dialog.choose_rgba_finish(result)
        except GLib.Error:
            return                      # dismissed
        if rgba is not None:
            self._on_pick(rgba_hex(rgba))


class TintPickerWindow(Adw.Window):
    """TintPalette in a window, behind GlassStudio's colour button.

    A window rather than more of the page: the palette is most of a screen of
    swatches, and it is only wanted while a colour is being chosen. Not modal,
    for the reason open_over gives: it has to be dragged clear of whatever it
    is recolouring. A window rather than an Adw.Dialog for the same reason.
    """

    def __init__(self, title, colour, on_pick, target, look):
        super().__init__(title=title, default_width=420)
        self.palette = TintPalette(on_pick, target, look)
        self.palette.set_margin_top(12)
        self.palette.set_margin_bottom(18)
        self.palette.set_margin_start(18)
        self.palette.set_margin_end(18)
        view = Adw.ToolbarView(content=self.palette)
        view.add_top_bar(Adw.HeaderBar())
        self.set_content(view)
        self.palette.select(colour)
        self.connect("close-request", self._on_close_request)

    def _on_close_request(self, _window):
        self.palette.release()
        return False


def resolve_tint(tints, surface):
    """The colour a surface shows, or None for a top bar left as clear glass."""
    value = tints["app" if surface == "all" else surface]
    if value != TINT_MAIN:
        return value
    return None if surface == "panel" else tints["shell"]


def tint_target_covers(target, surface):
    """Whether a pick on this chip lands on this surface. See TINT_TARGETS."""
    return surface == target or (target == "all" and surface != "panel")


class GlassStudio(Gtk.Box):
    """Pick a surface, by clicking it or its chip, and everything about it shows.

    Its colour button and whatever else that surface has: the window fills each
    one's settings in with add_settings. They all answer the same question,
    "what does this part of the desktop look like", and laid out by surface a
    page of a dozen bars comes down to the two or three of the part in hand.

    The palette the colour button opens follows the surface chosen here while it
    is open, so several surfaces can be coloured without closing it.

    Holds the mode's tints dict by reference: Window._current reads the same one
    this writes, and Window._reload fills it and calls reload().
    """

    def __init__(self, tints, solid, on_change, on_picker_open):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self._tints = tints
        self._on_change = on_change
        self._on_picker_open = on_picker_open
        self._picker = None
        self._target = self._opening_target()
        self._loading = False
        self._solid = solid
        self._window_alpha = 0.92
        self._shade_alpha = 0.6
        # Now rather than when the palette opens, so that it opens on the
        # wallpaper's colours and not on a blink of the fixed ones first.
        WallpaperWatch.shared()

        self._scene = TintScene(solid, self._select)
        self.append(self._scene)

        chips = Gtk.Grid(column_spacing=6, row_spacing=6,
                         column_homogeneous=True)
        self._chips = {}
        leader = None
        for index, (target, title, _subtitle) in enumerate(TINT_TARGETS):
            swatch = Swatch(TINT_DEFAULT, size=14, radius=7)
            box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6,
                          halign=Gtk.Align.CENTER)
            box.append(swatch)
            box.append(Gtk.Label(label=title))
            chip = Gtk.ToggleButton(child=box, group=leader)
            chip.add_css_class("aura-tint-chip")
            chip._swatch = swatch
            chip.connect("toggled", self._on_chip, target)
            leader = leader or chip
            self._chips[target] = chip
            chips.attach(chip, index % 3, index // 3, 1, 1)
        self.append(chips)

        status = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        words = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, hexpand=True)
        self._status_title = Gtk.Label(xalign=0, ellipsize=Pango.EllipsizeMode.END)
        self._status_title.add_css_class("heading")
        words.append(self._status_title)
        self._status_detail = Gtk.Label(xalign=0, ellipsize=Pango.EllipsizeMode.END)
        self._status_detail.add_css_class("caption")
        self._status_detail.add_css_class("dim-label")
        words.append(self._status_detail)
        status.append(words)
        self._colour_swatch = Swatch(TINT_DEFAULT, size=20, radius=5)
        # The hex next to the swatch, because two tints being a shade apart is
        # worth being able to see without opening anything.
        self._colour_label = Gtk.Label()
        self._colour_label.add_css_class("monospace")
        self._colour_label.add_css_class("dim-label")
        colour_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        colour_box.append(self._colour_swatch)
        colour_box.append(self._colour_label)
        colour_button = Gtk.Button(child=colour_box, valign=Gtk.Align.CENTER,
                                   tooltip_text="Choose a colour")
        colour_button.connect("clicked", self._on_colour_button)
        status.append(colour_button)
        self._reset = Gtk.Button(label="Reset", valign=Gtk.Align.CENTER)
        self._reset.add_css_class("flat")
        self._reset.connect("clicked", self._on_reset)
        status.append(self._reset)
        self.append(status)

        # Sized to the surface showing: most have far less than Everything.
        self._settings = Gtk.Stack(
            vhomogeneous=False, hhomogeneous=False,
            transition_type=Gtk.StackTransitionType.CROSSFADE,
            transition_duration=120, margin_top=6)
        self._settings_pages = {}
        for target, _title, _subtitle in TINT_TARGETS:
            page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18)
            self._settings.add_named(page, target)
            self._settings_pages[target] = page
        self.append(self._settings)
        self._refresh()

    def add_settings(self, target, widget):
        """Show a group of rows under this surface's chip."""
        self._settings_pages[target].append(widget)

    def add_note(self, target, text):
        """A line for a surface with nothing else to set, so it does not look broken."""
        label = Gtk.Label(label=text, xalign=0, wrap=True)
        label.add_css_class("dim-label")
        self.add_settings(target, label)

    def set_look(self, opacity, panel_height, maximized_brightness):
        self._scene.set_look(opacity, panel_height, maximized_brightness)
        self._window_alpha = opacity
        self._shade_alpha = (100 - maximized_brightness) / 100
        if self._picker is not None:
            self._picker.palette.set_context(self._target, self._glass_look())

    def _glass_look(self):
        """What wallpaper_palette.GlassModel needs of the sliders at this moment."""
        return {"window_alpha": self._window_alpha,
                "shade_alpha": self._shade_alpha, "solid": self._solid}

    def _opening_target(self):
        """Everything when the desktop is one colour, Windows when it is not."""
        tints = self._tints
        uniform = tints["app"] == tints["shell"] \
            and tints["panel"] == TINT_MAIN \
            and tints["dock"] == tints["maximized"] == TINT_MAIN
        return "all" if uniform else "app"

    def reload(self):
        # Only __init__ opens on _opening_target. This runs after Apply, Discard
        # and an outside mode change, and none of those is a reason to move
        # someone off the surface they were working on.
        self._refresh()

    def _select(self, target):
        self._target = target
        self._refresh()

    def _picker_title(self):
        titles = dict((t, title) for t, title, _s in TINT_TARGETS)
        return "%s colour" % titles[self._target]

    def _on_colour_button(self, _button):
        if self._picker is None:
            self._picker = open_over(
                TintPickerWindow(self._picker_title(),
                                 resolve_tint(self._tints, self._target),
                                 self._pick, self._target, self._glass_look()),
                self.get_root(), modal=False)
            self._picker.connect("close-request", self._on_picker_closed)
        else:
            self._picker.present()
        self._on_picker_open(self)

    def _on_picker_closed(self, _window):
        self._picker = None
        return False

    def close_picker(self):
        """Take the palette down from outside, as a mode switch does."""
        if self._picker is not None:
            self._picker.close()

    def _on_chip(self, chip, target):
        if chip.get_active() and not self._loading and target != self._target:
            self._select(target)

    def _pick(self, colour):
        if self._target == "all":
            self._tints["app"] = self._tints["shell"] = colour
            for surface in ("dock", "panel", "maximized"):
                self._tints[surface] = TINT_MAIN
        else:
            self._tints[self._target] = colour
        self._refresh()
        self._on_change()

    def _default(self, target):
        return TINT_DEFAULT if target in ("app", "shell") else TINT_MAIN

    def _is_default(self):
        if self._target != "all":
            return self._tints[self._target] == self._default(self._target)
        return all(self._tints[surface] == self._default(surface)
                   for surface in self._tints)

    def _on_reset(self, _button):
        for surface in self._tints:
            if self._target in ("all", surface):
                self._tints[surface] = self._default(surface)
        self._refresh()
        self._on_change()

    def _detail(self):
        """What this surface is, and what it does with no colour of its own."""
        what = dict((t, s) for t, _title, s in TINT_TARGETS)[self._target]
        if self._tints["app" if self._target == "all" else self._target] != TINT_MAIN:
            return what
        return "%s · %s" % (what, "clear glass" if self._target == "panel"
                            else "follows Shell")

    def _refresh(self):
        self._loading = True
        for target, chip in self._chips.items():
            chip._swatch.set_colour(resolve_tint(self._tints, target))
            chip.set_active(target == self._target)
        self._loading = False
        titles = dict((t, title) for t, title, _s in TINT_TARGETS)
        self._status_title.set_label(titles[self._target])
        self._status_detail.set_label(self._detail())
        self._reset.set_sensitive(not self._is_default())
        self._scene.show_state(self._tints, self._target)
        self._settings.set_visible_child_name(self._target)
        colour = resolve_tint(self._tints, self._target)
        self._colour_swatch.set_colour(colour)
        self._colour_label.set_label(colour or "none")
        if self._picker is not None:
            self._picker.set_title(self._picker_title())
            self._picker.palette.set_context(self._target, self._glass_look())
            self._picker.palette.select(colour)


class SurfaceBlurGroup(Adw.PreferencesGroup):
    """One surface's own blur bars, under its chip in GlassStudio.

    Takes rows and a summary as the expander it replaced did, because
    _surface_row and _sync_surface_summary only ever needed those two.
    """

    def __init__(self, sid, title):
        super().__init__(title=title)
        self._sid = sid

    def add_row(self, row):
        self.add(row)

    def set_subtitle(self, text):
        self.set_description(text)


class GlassColumn(Gtk.Box):
    """What Adw.PreferencesPage is, minus its scroller, for the Glass page.

    Same width, gutters and gap between groups, so these pages read as every
    other page does. Without the scroller because that page has one around its
    stack, and a page's own would give it two.
    """

    def __init__(self):
        super().__init__(orientation=Gtk.Orientation.VERTICAL)
        self._groups = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=24)
        self.append(Adw.Clamp(child=self._groups, maximum_size=600,
                              tightening_threshold=400, margin_top=24,
                              margin_bottom=24, margin_start=12, margin_end=12))

    def add(self, group):
        self._groups.append(group)


class AppTile(Gtk.ToggleButton):
    """One open app's blur as a tile, in the Open now grid.

    A few apps, each already in front of whoever is choosing, so the icon is
    enough to recognise it by. It has AppRow's set_active, get_active,
    notify::active and set_shown, so every caller treats the two alike. The
    window class AppRow subtitles is in the tooltip, and the search still
    matches it.
    """

    def __init__(self, name, wm, gicon=None, note=None):
        super().__init__()
        self.add_css_class("aura-app-tile")
        self._name = name
        self.set_tooltip_text("\n".join(t for t in (name, wm, note) if t))

        if gicon is not None:
            icon = Gtk.Image.new_from_gicon(gicon)
        else:
            icon = Gtk.Image.new_from_icon_name(
                "application-x-executable-symbolic")
        icon.set_pixel_size(40)
        icon.add_css_class("aura-app-tile-icon")
        # Ten characters, both ways, is what sizes the tile, so a long name
        # cannot widen every tile in the grid. Button text is bold, which makes
        # that about 130 wide with the padding, and the 600px the page clamps to
        # holds four on a line (measured, not chosen: 98 apps in a test HOME).
        label = Gtk.Label(label=name, width_chars=10, max_width_chars=10,
                          ellipsize=Pango.EllipsizeMode.END)
        # Which pattern decides this app, when one does: _apply_app_pill.
        self._pill = Gtk.Label(max_width_chars=10, visible=False,
                               ellipsize=Pango.EllipsizeMode.MIDDLE)
        self._pill.add_css_class("caption")
        self._pill.add_css_class("aura-badge")

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        box.append(icon)
        box.append(label)
        box.append(self._pill)

        # On says so in a shape too, not only in the accent: the accent is the
        # user's, and some of the nine sit close to a dimmed icon's greys.
        check = Gtk.Image(icon_name="object-select-symbolic", pixel_size=16,
                          halign=Gtk.Align.END, valign=Gtk.Align.START,
                          visible=False)
        check.add_css_class("aura-app-check")
        self.connect("toggled", lambda b: check.set_visible(b.get_active()))
        overlay = Gtk.Overlay(child=box)
        overlay.add_overlay(check)
        self.set_child(overlay)

    def set_shown(self, shown):
        # On the FlowBoxChild around it: a hidden tile inside a visible child
        # would leave a gap in the grid.
        self.get_parent().set_visible(shown)


class AppRow(Adw.ActionRow):
    """One app that isn't open: a line of the list, a check when it's blurred.

    The whole row is the control, because there are hundreds of them and a
    column of switches is a lot of furniture to read a yes or no off.
    """

    active = GObject.Property(type=bool, default=False)

    def __init__(self, name, wm, gicon=None, note=None):
        super().__init__(activatable=True)
        self._name = name
        plain_row(self, name, wm)
        self.set_tooltip_text(note)
        if gicon is not None:
            self.add_prefix(Gtk.Image.new_from_gicon(gicon))
        # Which pattern decides this app, when one does: _apply_app_pill.
        self._pill = Gtk.Label(visible=False)
        self._pill.add_css_class("caption")
        self._pill.add_css_class("aura-badge")
        self.add_suffix(self._pill)
        # Faded out rather than hidden, so the badge beside it stays put.
        check = Gtk.Image(icon_name="object-select-symbolic", opacity=0)
        check.add_css_class("aura-app-check")
        self.add_suffix(check)
        self.connect("notify::active", lambda r, _p: check.set_opacity(
            1 if r.get_active() else 0))
        self.connect("activated", lambda r: r.set_active(not r.get_active()))

    def get_active(self):
        return self.active

    def set_active(self, value):
        if self.active != value:
            self.active = value

    def set_shown(self, shown):
        self.set_visible(shown)


# Lines install.sh prints when part of what it did only lands at the next
# session. enqueue_extension writes the first, and it is the common one: on
# Wayland the running shell cannot load an extension that appeared after login,
# so it is written into enabled-extensions for the session after this one.
#
# Matched rather than inferred from the flags, because which flags need a logout
# is the installer's business and changes with it — a window that decided for
# itself would be a second copy of that knowledge, and would be wrong first.
LOGOUT_HINTS = ("after logout", "next login", "log out and back in")


def log_view():
    """A read-only monospace view for a command's output."""
    view = Gtk.TextView(
        editable=False, cursor_visible=False, monospace=True,
        top_margin=8, bottom_margin=8, left_margin=8, right_margin=8)
    view.add_css_class("card")
    return view


def log_append(view, line):
    """One line onto the end, with the view following its own tail."""
    buf = view.get_buffer()
    buf.insert(buf.get_end_iter(), line + "\n")
    # Follow the tail, so the interesting end is the part on screen.
    buf_end = buf.create_mark(None, buf.get_end_iter(), False)
    view.scroll_to_mark(buf_end, 0, False, 0, 0)


def stream_command(argv, on_line, on_done):
    """Run argv, hand back each output line as it arrives, then the verdict.

    Streamed rather than collected: --settings-only is quick but not instant and
    an update is neither, and anything that goes quiet for ten seconds is
    indistinguishable from something that has hung.

    NO_COLOR belongs to the environment install.sh reads rather than to argv, and
    a piped stdout already turns the colours off in lib/common.sh. Reading the
    pipe line by line is what keeps a view live.

    on_done(ok, message) runs exactly once, whether the failure was the command
    exiting non-zero or never starting at all.
    """
    try:
        proc = Gio.Subprocess.new(
            argv,
            Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_MERGE)
    except GLib.Error as exc:
        on_done(False, exc.message)
        return None

    def exited(finished, res):
        try:
            finished.wait_check_finish(res)
        except GLib.Error as exc:
            on_done(False, exc.message)
            return
        on_done(True, "")

    def read(src, res):
        try:
            line, _ = src.read_line_finish_utf8(res)
        except GLib.Error as exc:
            on_line("(could not read output: %s)" % exc.message)
            line = None
        if line is None:
            proc.wait_check_async(None, exited)
            return
        on_line(line.rstrip())
        src.read_line_async(GLib.PRIORITY_DEFAULT, None, read)

    stream = Gio.DataInputStream.new(proc.get_stdout_pipe())
    stream.read_line_async(GLib.PRIORITY_DEFAULT, None, read)
    return proc


class ApplyDialog(Adw.Window):
    """One extension being installed, removed, enabled or disabled.

    Apply used to come through here too and no longer does — it runs along the
    bottom of the window it was pressed in, where the page it changed is still
    readable. What is left is the extension work, which is the case that argues
    for a window of its own: it is started from a row rather than from a button
    that owns the whole window, several can be wanted in a row, and each one is
    a download this cannot promise the length of.

    A window rather than an Adw.Dialog, for the reason open_over gives.
    """

    def __init__(self, repo, args, on_done, title="Applying",
                 description="Reapplying the dconf preset, the CSS and the gsettings.",
                 argv=None):
        super().__init__(title=title, default_width=560, default_height=420)
        self._on_done = on_done
        self._failed = False
        self._argv = argv
        # What can_close was on the dialog. A toplevel can be closed from its
        # own button, from the compositor's, and from the Escape open_over
        # adds, so the refusal has to sit where all three arrive.
        self._running = True
        self.connect("close-request", lambda *_a: self._running)

        self._status = Adw.StatusPage(title=title, description=description)
        spinner = Adw.Spinner(width_request=32, height_request=32)
        self._status.set_child(spinner)

        self._log = log_view()
        scroller = Gtk.ScrolledWindow(child=self._log, vexpand=True,
                                      propagate_natural_height=True)
        self._log_reveal = Gtk.Expander(label="Details", child=scroller,
                                        margin_start=12, margin_end=12,
                                        margin_bottom=12)

        self._close = Gtk.Button(label="Close", sensitive=False)
        self._close.connect("clicked", lambda _b: self.close())
        # No window controls while it runs — there is nothing for them to do
        # that _running would not refuse, and a close button that declines is
        # worse than none. _finish puts them back.
        self._header = Adw.HeaderBar(show_end_title_buttons=False)
        self._header.pack_end(self._close)

        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        body.append(self._status)
        body.append(self._log_reveal)
        view = Adw.ToolbarView(content=body)
        view.add_top_bar(self._header)
        self.set_content(view)

        self._run(repo, args)

    def _append(self, line):
        log_append(self._log, line)

    def _run(self, repo, args):
        argv = self._argv or ["bash", os.path.join(repo, "install.sh"),
                              "--settings-only", "--yes"] + args
        self._append("$ " + " ".join(argv[1:]))
        stream_command(argv, self._append, self._done)

    def _done(self, ok, message):
        if not ok:
            self._finish(False, "install.sh failed", message)
            return
        self._finish(True, "Done" if self._argv else "Applied",
                     "The shell has already reloaded. Restart any open GTK app "
                     "to get the GTK side.")

    def _finish(self, ok, title, description):
        self._failed = not ok
        self._status.set_child(None)
        self._status.set_icon_name(
            "emblem-ok-symbolic" if ok else "dialog-error-symbolic")
        self._status.set_title(title)
        self._status.set_description(description)
        # The title bar as well as the page: a window still headed "Applying"
        # over a page reading "Done" is the one place this could still look
        # like it was working.
        self.set_title(title)
        if not ok:
            self._log_reveal.set_expanded(True)
        self._close.set_sensitive(True)
        self._close.grab_focus()
        self._running = False
        self._header.set_show_end_title_buttons(True)
        self._on_done(ok)


def mark_whats_new_seen():
    """UI state for the What's new window alone: nothing else reads the file,
    so it is not a resolver memo and does not go through remembering().
    uninstall.sh removes it."""
    try:
        os.makedirs(CONF_DIR, exist_ok=True)
        with open(WHATS_NEW_SEEN, "w", encoding="utf-8") as fh:
            fh.write(WHATS_NEW_ID + "\n")
    except OSError:
        pass


class WhatsNewWindow(Adw.Window):
    """What the latest release added that is off or unchosen until someone says
    so, with a switch for each one this window can set and a way to the rest.

    Its two switches start from the main window's rows, and Apply copies them
    back onto those rows and presses the main Apply, so the choice travels the
    one path every other setting does. A third, Joydesk, is an extension and so
    goes the Extensions page's way (aura-glass-ext enable/disable) first. Leave as is, Escape and the close button
    all mean the same thing: nothing is changed.

    A window rather than an Adw.Dialog, for the reason open_over gives. Not an
    AlertWindow, which is fixed at 400 wide and holds a body of text.
    """

    def __init__(self, window, auto=False):
        super().__init__(title="What's new", default_width=460)
        self._window = window
        # Opened by the app rather than asked for: only that one counts as the
        # list having been shown.
        if auto:
            self.connect("close-request", self._on_auto_close)

        title = Gtk.Label(label="New in Aura Glass %s" % WHATS_NEW_ID,
                          xalign=0)
        title.add_css_class("title-2")

        group = Adw.PreferencesGroup()
        size_row = window._quick_settings_size_row
        self._compact = Adw.SwitchRow(
            title="Compact Quick Settings",
            subtitle="Less space around the tiles",
            active=size_row._ids[size_row.get_selected()] == "compact")
        group.add(self._compact)

        game_row = window._game_mode_button_row
        ready = window._game_mode_state == "ready"
        self._game = Adw.SwitchRow(
            title="Game mode button",
            subtitle=("A gamepad in Quick Settings that switches to the "
                      "gamescope session. Shows after your next login"
                      if ready else GAME_MODE_SUBTITLES[window._game_mode_state]),
            active=game_row.get_active())
        # The main page's own rule (_on_game_mode_toggled): never turned on
        # where the machine cannot run it, always turnable off once on.
        self._game.set_sensitive(ready or window._applied.game_mode_button)
        group.add(self._game)

        # Only when the pack put it on this machine (GNOME 51 and a pack that
        # includes it); there is nothing to switch otherwise. It starts from
        # the extension's own state, which is what the Extensions page shows.
        self._joydesk = None
        for entry in window._ext_catalogue():
            if entry["uuid"] == JOYDESK_UUID and entry["installed"]:
                self._joydesk = Adw.SwitchRow(
                    title="Joydesk",
                    subtitle="Use a game controller on the desktop and "
                             "lock screen",
                    active=entry["enabled"])
                self._joydesk_was = entry["enabled"]
                group.add(self._joydesk)

        if os.path.exists(CHRISTMAS_WALLPAPER):
            wallpaper = Adw.ActionRow(
                title="Christmas wallpaper",
                subtitle="Added to your wallpapers")
            choose = Gtk.Button(label="Choose…", valign=Gtk.Align.CENTER)
            choose.connect("clicked", self._on_choose_wallpaper)
            wallpaper.add_suffix(choose)
            group.add(wallpaper)

        also = Gtk.Label(
            label="Also new: save, load and undo a look, and the adaptive "
                  "profile, in this app.",
            xalign=0, wrap=True)
        also.add_css_class("dim-label")
        also.add_css_class("caption")

        leave = Gtk.Button(label="Leave as is")
        leave.connect("clicked", lambda _b: self.close())
        self._apply_button = Gtk.Button(label="Apply")
        self._apply_button.add_css_class("suggested-action")
        self._apply_button.set_sensitive(not window._running)
        self._apply_button.connect("clicked", self._on_apply_choices)
        buttons = Gtk.Box(spacing=12, halign=Gtk.Align.END)
        buttons.append(leave)
        buttons.append(self._apply_button)

        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18,
                       margin_top=12, margin_bottom=24, margin_start=24,
                       margin_end=24)
        body.append(title)
        body.append(group)
        body.append(also)
        body.append(buttons)
        view = Adw.ToolbarView(content=body)
        view.add_top_bar(Adw.HeaderBar())
        self.set_content(view)

    def _on_auto_close(self, _window):
        mark_whats_new_seen()
        return False

    def _on_choose_wallpaper(self, _button):
        # Choosing a wallpaper stays the user's call (lib/steps-assets.sh), so
        # GNOME's picker opens rather than a gsettings key being written.
        try:
            Gio.Subprocess.new(["gnome-control-center", "background"],
                               Gio.SubprocessFlags.NONE)
        except GLib.Error:
            pass

    def _on_apply_choices(self, _button):
        win = self._window
        # A run, or a preview revert finishing (a stale preview-active marker
        # starts one at launch), makes _on_apply refuse with a toast. Checked
        # here, before the rows move or the window closes, so the click does
        # nothing instead of leaving the main window dirty and the choice lost.
        if win._running or win._preview_terminal_requested:
            return
        compact = self._compact.get_active()
        game = self._game.get_active()
        size_row = win._quick_settings_size_row
        size_row.set_selected(size_row._ids.index(
            "compact" if compact else "normal"))
        win._game_mode_button_row.set_active(game)
        changed = (compact != (win._applied.quick_settings_size == "compact")
                   or game != win._applied.game_mode_button)
        joydesk = (self._joydesk is not None
                   and self._joydesk.get_active() != self._joydesk_was)
        wanted = self._joydesk.get_active() if joydesk else None
        self.close()

        def apply_rest():
            if changed and win._apply.get_sensitive():
                win._on_apply(win._apply)

        if joydesk:
            # The Extensions page switch's own path. It marks the window as
            # running, which the main Apply refuses to start over, so the Apply
            # is handed on as `after` and starts when the switch has finished.
            win._run_ext_toggle(
                "enable" if wanted else "disable", JOYDESK_UUID,
                "Enabling the extension…" if wanted
                else "Disabling the extension…",
                "Extension enabled" if wanted else "Extension disabled",
                after=apply_rest)
        else:
            apply_rest()


class Window(Adw.ApplicationWindow):
    def __init__(self, app, repo):
        super().__init__(application=app, title="Aura Glass",
                         default_width=920, default_height=740)
        self._repo = repo
        self._applied = Settings()   # what is on disk
        self._loading = True
        # A run of install.sh is in flight. Every path that would make Apply
        # sensitive consults it, because a second run started over the first
        # would be two installers writing the same files.
        self._running = False
        self._needs_logout = False
        # The --plan-json answer for the pending flags: a debounce timer, and a
        # generation so an answer for flags that have since changed is dropped.
        self._plan_timer = 0
        self._plan_generation = 0
        # True while a --save-look run is going; the three Your look rows wait
        # for it, since it takes the same operation lock as every other run.
        self._look_saving = False

        self._apply = Gtk.Button(sensitive=False)
        self._apply.add_css_class("suggested-action")
        self._apply.connect("clicked", self._on_apply)
        # The spinner lives inside the button rather than beside it: the button
        # is what was pressed, so it is the thing that should look busy, and a
        # spinner that appears next to it moves the row while it runs.
        self._apply_spinner = Adw.Spinner(width_request=16, height_request=16,
                                          visible=False)
        self._apply_text = Gtk.Label(label="Apply")
        pressed = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        pressed.append(self._apply_spinner)
        pressed.append(self._apply_text)
        self._apply.set_child(pressed)

        # The Per-app blur page's window into the real desktop: what is open
        # right now (ListWindows), over D-Bus from the aura-glass-blur
        # extension. Built before NAV_SECTIONS below, since _build_apps_page
        # reads it — the proxy itself resolves asynchronously, so `available`
        # starts False and _on_shell_windows_changed is what notices it turning
        # True.
        self._app_open_wm_rows = {}
        self._shell_bridge = ShellBridge(
            on_windows_changed=self._on_shell_windows_changed)

        # The Glass page builds one set of these per mode and keys them by it.
        # They live here rather than in that builder because a dict created
        # inside the first tab's build would not be there for the second's.
        self._tints = {}
        # Tabbed pages' stacks, by page ident, for SEARCH_TABS. Filled by
        # _tab_stack as each one is built.
        self._page_stacks = {}
        self._speed_scales = {}
        self._studios = {}
        # The editor whose palette was opened last. Kept here rather than on the
        # editor because there is one per mode and only one may be open.
        self._tint_picker = None
        self._strength_scales = {}
        # Live preview: tint, transparency, radius, blur strength, popup blur
        # and window-blur scope show on the real desktop as they move, through
        # bin/aura-glass-preview — see that script for why calling it on every
        # tick is safe. _preview_active is whether a preview is currently on
        # the desktop (so Revert has something to do and the bar has something
        # to say); _preview_timer debounces a still-moving slider so a preview
        # is a good hundred milliseconds behind the pointer rather than a
        # subprocess per pixel; _preview_css_providers are this window's own
        # GTK4 half of it — see _reload_preview_css.
        #
        # One active preview writer and one terminal operation are sequenced by
        # PreviewQueue. Debouncing decides when to offer a candidate; it never
        # decides whether two subprocesses can write the same generated files.
        self._preview_enabled = True
        self._preview_active = False
        self._preview_timer = 0
        self._preview_proc = None
        self._preview_queue = PreviewQueue(self._launch_preview_operation)
        self._preview_now = False
        self._preview_terminal_requested = False
        self._preview_fast_by_argv = {}
        self._preview_generation = None
        self._preview_session = None
        self._preview_css_providers = []
        # Set only by _on_close_request, on the way to closing over a dirty
        # window that chose Apply rather than Discard — read once by
        # _on_apply's own done() and cleared there, so an ordinary Apply
        # elsewhere in the session never closes the window by accident.
        self._close_after_apply = False
        self._close_after_revert = False
        self._recovering_preview = False

        # Every page is built up front rather than on first visit. _reload and
        # _mark_dirty both read every widget in the window — a page built later
        # would be a page whose rows do not exist when they run.
        self._stack = Gtk.Stack(
            transition_type=Gtk.StackTransitionType.CROSSFADE)
        self._sidebar = Gtk.ListBox(selection_mode=Gtk.SelectionMode.SINGLE)
        self._sidebar.add_css_class("navigation-sidebar")
        self._sidebar_rows = {}
        for ident, title, icon, builder, group in NAV_SECTIONS:
            self._stack.add_named(getattr(self, builder)(), ident)
            if group is None:
                continue
            row = Adw.ActionRow(title=title)
            row.add_prefix(Gtk.Image.new_from_icon_name(icon))
            row._section = ident
            row._group = group
            # Shown once _sync_pending puts this page among the ones with an
            # unapplied edit on them — built here, hidden, rather than added
            # and removed on every keystroke.
            row._dot = Gtk.Box(width_request=6, height_request=6,
                               valign=Gtk.Align.CENTER, visible=False)
            row._dot.add_css_class("aura-dirty-dot")
            row.add_suffix(row._dot)
            self._sidebar.append(row)
            self._sidebar_rows[ident] = row
        self._sidebar.set_header_func(self._sidebar_header)
        self._sidebar.connect("row-selected", self._on_section)

        self._toasts = Adw.ToastOverlay(child=self._stack)

        # Apply lives on the content pane, not the sidebar: it applies whatever
        # changed anywhere in the window, and a bar that scrolled away with one
        # page would hide it from the others.
        #
        # Along the bottom rather than in the header, because it is no longer
        # only a button: what it has to say while it runs, and what it has to
        # show when a run fails, needs a line of its own — and a header bar is
        # the one place in the window with no room for one.
        #
        # The header stays where it is on every page and at every scroll
        # position, so the title, the mode and the window buttons are never
        # scrolled away from.
        self._content_view = Adw.ToolbarView(content=self._toasts)
        content_view = self._content_view
        header = Adw.HeaderBar()
        # The page's name over the mode in force, so the answer to "which
        # glass am I in?" is on every page rather than only on Glass. The
        # subtitle is filled by _sync_mode_status.
        # The pages are built before this header, so the first subtitle is
        # set here rather than by the _sync_mode_status the Glass page ran.
        self._window_title = Adw.WindowTitle(title=NAV_SECTIONS[0][1],
                                             subtitle=self._mode_summary())
        header.set_title_widget(self._window_title)
        self._preview_toggle = Gtk.ToggleButton(
            icon_name="view-reveal-symbolic", active=True,
            tooltip_text="Preview changes live on the desktop")
        self._preview_toggle.connect("toggled", self._on_preview_toggle)
        header.pack_end(self._preview_toggle)

        # The same answer at a glance, with the why in its tooltip, and the one
        # place the mode is changed from: a click applies the other one.
        self._mode_button = Gtk.Button()
        self._mode_button.connect("clicked", self._on_mode_button)
        self._sync_mode_icon()
        header.pack_end(self._mode_button)

        # Uninstall left the sidebar (see NAV_SECTIONS) and lives here now,
        # beside About rather than among the pages someone opens to retune a
        # setting. Copy as command is on-brand for a window that is
        # explicitly a front end for install.sh's own flags: it says so in
        # exactly those words, for anyone who would rather paste one line into
        # a terminal than keep clicking Apply.
        menu = Gio.Menu()
        general = Gio.Menu()
        general.append("Copy as command", "win.copy-command")
        menu.append_section(None, general)
        danger = Gio.Menu()
        danger.append("Uninstall…", "win.uninstall")
        menu.append_section(None, danger)
        about_section = Gio.Menu()
        about_section.append("About Aura Glass", "win.about")
        menu.append_section(None, about_section)
        menu_button = Gtk.MenuButton(icon_name="open-menu-symbolic",
                                     menu_model=menu,
                                     tooltip_text="Main menu")
        header.pack_end(menu_button)

        copy_action = Gio.SimpleAction.new("copy-command", None)
        copy_action.connect("activate", self._on_copy_command)
        self.add_action(copy_action)
        uninstall_action = Gio.SimpleAction.new("uninstall", None)
        uninstall_action.connect("activate", self._open_uninstall)
        self.add_action(uninstall_action)
        about_action = Gio.SimpleAction.new("about", None)
        about_action.connect("activate", self._on_about)
        self.add_action(about_action)

        content_view.add_top_bar(header)
        content_view.add_bottom_bar(self._build_apply_bar())
        self._content_page = Adw.NavigationPage(child=content_view,
                                                title=NAV_SECTIONS[0][1])

        # A search over eleven rows' worth of controls spread across eight
        # pages is not there because eleven rows are hard to scan — it is
        # there because "which of these has the icon pack" is a question
        # this window used to answer by clicking through pages one at a
        # time. See SEARCH_INDEX for what each page answers to.
        self._search_entry = Gtk.SearchEntry(placeholder_text="Search settings")
        self._search_entry.connect("search-changed", self._on_search_changed)
        self._search_entry.connect("activate", self._on_search_changed)

        sidebar_header = Adw.HeaderBar()
        sidebar_header.set_title_widget(self._search_entry)
        sidebar_view = Adw.ToolbarView(
            content=Gtk.ScrolledWindow(child=self._sidebar, vexpand=True))
        sidebar_view.add_top_bar(sidebar_header)
        sidebar_page = Adw.NavigationPage(child=sidebar_view,
                                          title="Aura Glass")

        split = Adw.NavigationSplitView(
            sidebar=sidebar_page, content=self._content_page,
            min_sidebar_width=210, max_sidebar_width=260)
        self.set_content(split)

        # Below 700sp the sidebar and the content pane no longer both fit at a
        # width either can read at, so the split collapses into the one
        # NavigationView the two pages already are — sidebar first, a back
        # button to return to it — rather than the 920px floor this window
        # used to have no way under.
        narrow = Adw.Breakpoint.new(
            Adw.BreakpointCondition.parse("max-width: 700sp"))
        narrow.add_setter(split, "collapsed", True)
        self.add_breakpoint(narrow)

        search_shortcut = Gtk.ShortcutController()
        search_shortcut.add_shortcut(Gtk.Shortcut(
            trigger=Gtk.ShortcutTrigger.parse_string("<Control>f"),
            action=Gtk.CallbackAction.new(
                lambda *_a: self._search_entry.grab_focus() or True)))
        # Ctrl+S applies, the save key of every other editor on the desktop.
        # Only when Apply itself could be pressed, so it can never start a
        # second run over one already going.
        search_shortcut.add_shortcut(Gtk.Shortcut(
            trigger=Gtk.ShortcutTrigger.parse_string("<Control>s"),
            action=Gtk.CallbackAction.new(
                lambda *_a: (self._apply.get_sensitive()
                             and self._on_apply(self._apply)) or True)))
        self.add_controller(search_shortcut)

        self._sidebar.select_row(self._sidebar.get_row_at_index(0))
        self._sync_sensitivity()

        self._loading = False
        if repo is None:
            self._apply.set_sensitive(False)
            self._banner_missing_repo()

        self.connect("close-request", self._on_close_request)
        # A preview left running is this window's own crash, not the user's
        # choice — the marker only outlives begin when nothing since has
        # called revert. Cleared before anything else so a window that opens
        # onto a stale preview is not mistaken for one still describing what
        # the desktop is showing.
        if repo is not None and os.path.exists(
                os.path.join(CONF_DIR, "preview-active")):
            self._preview_active = True
            self._recovering_preview = True
            self._preview_revert()

    def _build_apply_bar(self):
        """Apply, and everything a run of install.sh has to say, along the bottom.

        This replaces a modal window that opened on every Apply, showed a
        spinner over a live log, and had to be dismissed afterwards — a lot of
        furniture for a step that usually takes a couple of seconds and then
        says "Applied". What was worth keeping from it is the honesty: a run
        still going says so, and a run that failed shows its output rather than
        a toast that is gone before it can be read.

        So the button carries the spinner, the line beside it carries the last
        thing install.sh printed, and the log is folded away until there is
        something wrong to read in it. The page behind stays legible throughout,
        which the modal it replaces made impossible.
        """
        self._apply_status = Gtk.Label(xalign=0, hexpand=True,
                                       ellipsize=Pango.EllipsizeMode.END)
        self._apply_status.add_css_class("dim-label")
        self._apply_status.add_css_class("caption")

        self._apply_log = log_view()
        scroller = Gtk.ScrolledWindow(child=self._apply_log,
                                      min_content_height=180)
        self._apply_expander = Gtk.Expander(label="Details", child=scroller)
        # Revealed rather than merely collapsed: an empty expander sitting under
        # every page would be a control that does nothing until something goes
        # wrong, which is the same as a control nobody understands.
        self._apply_reveal = Gtk.Revealer(
            child=self._apply_expander,
            transition_type=Gtk.RevealerTransitionType.SLIDE_UP)

        # What flags_against actually found, in words — shown only while
        # there is something to show, beside the status line rather than
        # replacing it: apply_status is what install.sh last printed, and a
        # pending edit has not printed anything yet.
        self._pending_button = Gtk.MenuButton(valign=Gtk.Align.CENTER,
                                              visible=False)
        self._pending_button.add_css_class("flat")
        self._pending_list = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE)
        self._pending_list.add_css_class("boxed-list")
        pending_scroller = Gtk.ScrolledWindow(
            child=self._pending_list,
            min_content_width=320, propagate_natural_width=True,
            max_content_height=300, propagate_natural_height=True,
            hscrollbar_policy=Gtk.PolicyType.NEVER,
            margin_top=6, margin_bottom=6, margin_start=6, margin_end=6)
        # Undo every edit not yet applied, in one place, rather than hunting
        # down each row the dots point at. The same thing closing the window
        # and choosing Discard does, minus the closing.
        discard = Gtk.Button(label="Discard changes",
                             margin_start=6, margin_end=6, margin_bottom=6)
        discard.add_css_class("destructive-action")
        discard.connect("clicked", self._on_discard_changes)
        pending_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        pending_box.append(pending_scroller)
        pending_box.append(discard)
        pending_popover = Gtk.Popover(child=pending_box)
        self._pending_button.set_popover(pending_popover)

        self._log_toggle_btn = Gtk.Button(label="Show Log", valign=Gtk.Align.CENTER)
        self._log_toggle_btn.add_css_class("flat")
        self._log_toggle_btn.connect("clicked", self._on_toggle_apply_log)

        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        row.append(self._apply_status)
        row.append(self._pending_button)
        row.append(self._log_toggle_btn)
        row.append(self._apply)

        # Its own line above the Apply row, not folded into apply_status: that
        # label says what install.sh last printed, and "Previewing" is not
        # that — it is true continuously while nothing has run, which
        # apply_status never is.
        preview_label = Gtk.Label(
            label="Previewing — press Apply to keep it",
            xalign=0, hexpand=True, ellipsize=Pango.EllipsizeMode.END)
        preview_label.add_css_class("dim-label")
        preview_label.add_css_class("caption")
        preview_revert = Gtk.Button(label="Revert", valign=Gtk.Align.CENTER)
        preview_revert.add_css_class("flat")
        preview_revert.connect("clicked", self._on_preview_revert_clicked)
        preview_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL,
                              spacing=12)
        preview_row.append(preview_label)
        preview_row.append(preview_revert)
        self._preview_reveal = Gtk.Revealer(
            child=preview_row,
            transition_type=Gtk.RevealerTransitionType.SLIDE_DOWN)

        bar = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8,
                      margin_top=8, margin_bottom=8,
                      margin_start=12, margin_end=12)
        bar.append(self._preview_reveal)
        bar.append(self._apply_reveal)
        bar.append(row)
        return bar

    # ---- live preview -------------------------------------------------------
    #
    # The flags a change in one of these can ever produce. Checked against
    # flags_against's own output rather than kept as a second list of which
    # rows are previewable, so a flag this window learns to send later is
    # previewable the moment it is added here and not before — there is
    # exactly one place that spells out what --settings-only accepts, and
    # this borrows its answer rather than keeping a copy that could disagree
    # with it.
    # The subset of _PREVIEWABLE_FLAGS that aura-glass-preview's apps
    # subcommand alone can answer — four dconf writes through
    # apply_app_blur, no CSS. When every pending previewable flag is one of
    # these, _fire_preview takes that path instead of the full set, and
    # _schedule_preview debounces it shorter: a switch flipped on the
    # Per-app blur page has none of a still-moving slider's reason to wait.
    _APP_ONLY_FLAGS = frozenset((
        "--gtk-apps-blur", "--all-apps-blur", "--no-window-blur",
        "--app-blur-allow", "--app-blur-block",
    ))

    _PREVIEWABLE_FLAGS = frozenset((
        "--app-tint-color", "--shell-tint-color", "--dock-tint-color",
        "--panel-tint-color", "--maximized-panel-tint-color",
        "--app-transparency", "--no-app-transparency",
        "--radius-preset", "--radius-custom",
        "--blur-strength", "--blur-brightness", "--popup-opacity",
        "--maximized-opacity",
        "--popup-blur", "--no-popup-blur", "--panel-height",
        "--maximized-panel-brightness", "--maximized-blur",
    )) | frozenset(
        flag for sid, _t, _s in BLUR_SURFACES
        for flag in ("--%s-blur-strength" % sid, "--%s-brightness" % sid)
    ) | _APP_ONLY_FLAGS

    def _on_preview_toggle(self, button):
        self._preview_enabled = button.get_active()
        if not self._preview_enabled:
            self._preview_revert()

    def _schedule_preview(self, args):
        """Called from _mark_dirty on every control that touches Settings.

        Most of those are not previewable at all — icons, cursors, the font,
        the accent — so this only arms the debounce when flags_against says a
        previewable flag is actually among the pending ones, and lets a
        preview that is already on the desktop go if the last previewable
        edit was just undone by hand.
        """
        now, self._preview_now = self._preview_now, False
        if not self._preview_enabled or self._repo is None or self._running:
            return
        pending = [a for a in args if a in self._PREVIEWABLE_FLAGS]
        if not pending:
            self._preview_revert()
            return
        if self._preview_timer:
            GLib.source_remove(self._preview_timer)
        fast = all(a in self._APP_ONLY_FLAGS for a in pending)
        self._preview_timer = GLib.timeout_add(
            0 if now else 200 if fast else 400, self._fire_preview)

    def _fire_preview(self):
        """Send what the widgets are asking for to the real desktop.

        One shell invocation, begin chained onto set with &&, rather than two
        round trips through stream_command: begin is a no-op once a preview
        is already running, so chaining it here is what makes a still-moving
        slider one process per tick instead of two.
        """
        self._preview_timer = 0
        current = self._current()
        pending = [a for a in current.flags_against(self._applied)
                  if a in self._PREVIEWABLE_FLAGS]
        fast = bool(pending) and all(a in self._APP_ONLY_FLAGS for a in pending)

        script = os.path.join(self._repo, "bin", "aura-glass-preview")
        window_blur = "0" if current.scope == "none" else "1"
        scope = current.scope if current.scope != "none" else "gtk"
        q = shlex.quote
        if fast:
            # Four dconf writes through apply_app_blur, nothing about the
            # CSS pipeline — see aura-glass-preview's own header for why
            # that split exists.
            cmd = ("session=$(%s begin) && %s apps --session \"$session\" "
                  "--allow %s --block %s --window-blur %s --scope %s"
                  % (q(script), q(script), q(",".join(current.allow)),
                     q(",".join(current.block)), q(window_blur), q(scope)))
        else:
            cmd = ("session=$(%s begin) && %s set --session \"$session\" "
                  "--glass-mode %s --app-tint %s --shell-tint %s "
                  "--dock-tint %s --panel-tint %s --maximized-panel-tint %s "
                  "--transparency %s --radius-custom %s --blur-strength %s "
                  "--blur-brightness %s %s --popup-opacity %s "
                  "--maximized-opacity %s --popup-blur %s --panel-height %s "
                  "--maximized-panel-brightness %s --maximized-blur %s "
                  "--window-blur %s --scope %s "
                  "--app-blur-allow %s --app-blur-block %s"
                  % (q(script), q(script), q(current.glass_mode), q(current.app_tint),
                     q(current.shell_tint), q(current.dock_tint),
                     q(current.panel_tint), q(current.maximized_panel_tint),
                     q(current.transparency),
                     q(",".join(str(v) for v in current.radius_custom)),
                     q(str(current.blur_strength)),
                     q(str(current.blur_brightness)),
                     " ".join(
                         "--%s-blur-strength %s --%s-brightness %s"
                         % (sid, q(str(current.surface_strength[sid])),
                            sid, q(str(current.surface_brightness[sid])))
                         for sid, _t, _s in BLUR_SURFACES),
                     q(str(current.popup_opacity)),
                     q(str(current.maximized_opacity)),
                     q("1" if current.popup_blur else "0"),
                     q(str(current.panel_height)),
                     q(str(current.maximized_panel_brightness)),
                     q(current.maximized_blur),
                     q(window_blur),
                     q(scope), q(",".join(current.allow)),
                     q(",".join(current.block))))
        argv = ("bash", "-c", cmd)
        self._preview_fast_by_argv[argv] = fast
        self._preview_queue.request_preview(argv)
        return False

    def _launch_preview_operation(self, kind, argv, generation):
        """Launch the queue's next operation and bind its immutable metadata."""
        self._preview_generation = generation
        try:
            if kind == "apply":
                self._start_apply(list(argv), generation)
                return
            if kind == "revert":
                self._preview_proc = stream_command(
                    list(argv), lambda _line: None,
                    lambda ok, message: self._on_preview_reverted(
                        generation, ok, message))
                return
            fast = self._preview_fast_by_argv.pop(tuple(argv), False)
            self._preview_proc = stream_command(
                list(argv), lambda _line: None,
                lambda ok, message: self._on_preview_set_done(
                    generation, fast, ok, message))
        except Exception:
            # PreviewQueue frees its slot when a launch raises, but not what
            # this window raised for it. Left up, _preview_terminal_requested
            # answers every later Apply with "already finishing" and _running
            # keeps Apply greyed out, for the rest of the session.
            self._preview_proc = None
            self._preview_terminal_requested = False
            if kind == "apply":
                self._close_after_apply = False
                if self._running:
                    self._run_finished(False, "Could not start the apply")
            raise

    def _on_preview_set_done(self, generation, fast, ok, message):
        if self._preview_generation != generation:
            return
        self._preview_proc = None
        # try/finally because PreviewQueue holds its one slot until finish().
        # Anything below raising used to skip it, and then the preview never
        # fired again and Apply sat behind a request that could not complete.
        try:
            if ok:
                self._preview_active = True
                try:
                    with open(os.path.join(CONF_DIR, "preview-backup", "session"),
                              encoding="utf-8") as stream:
                        self._preview_session = stream.read().strip() or None
                except OSError:
                    self._preview_session = None
                self._sync_preview_bar()
                # The fast path never touches the CSS this window itself wears —
                # apps mode is four dconf writes — so there is nothing on disk
                # for a re-read to pick up.
                if not fast:
                    self._reload_preview_css()
            else:
                self._preview_active = False
                self._sync_preview_bar()
                self._toasts.add_toast(Adw.Toast(
                    title="Preview failed — %s" % message))
        finally:
            self._preview_queue.finish(generation)

    def _reload_preview_css(self):
        """The GTK4 half of the preview: this window wearing its own candidate.

        GTK only reads ~/.config/gtk-4.0/gtk.css at startup, so a window that
        is already open would otherwise show every previewed change but its
        own. What aura-glass-preview set just wrote there is already
        flattened and accent-rewritten — bin/aura-glass-apply did that — so
        this reads it back rather than a second copy of that rewrite, and
        loads it one priority above GTK's own automatic USER provider so a
        stale automatic load from startup cannot outrank it.
        """
        self._clear_preview_css()
        display = Gdk.Display.get_default()
        for name in ("gtk.css", "gtk-dark.css"):
            path = os.path.join(GLib.get_user_config_dir(), "gtk-4.0", name)
            if not os.path.exists(path):
                continue
            provider = Gtk.CssProvider()
            try:
                provider.load_from_path(path)
            except GLib.Error:
                continue
            Gtk.StyleContext.add_provider_for_display(
                display, provider, Gtk.STYLE_PROVIDER_PRIORITY_USER + 1)
            self._preview_css_providers.append(provider)

    def _clear_preview_css(self):
        display = Gdk.Display.get_default()
        for provider in self._preview_css_providers:
            Gtk.StyleContext.remove_provider_for_display(display, provider)
        self._preview_css_providers = []

    def _on_preview_revert_clicked(self, _button):
        self._preview_revert()

    def _preview_revert(self):
        if self._preview_timer:
            GLib.source_remove(self._preview_timer)
            self._preview_timer = 0
        if (not self._preview_active and self._preview_proc is None) or self._repo is None:
            return
        if self._preview_terminal_requested:
            return
        script = os.path.join(self._repo, "bin", "aura-glass-preview")
        self._preview_terminal_requested = True
        argv = ["bash", script, "revert"]
        if self._preview_session is not None:
            argv.extend(("--session", self._preview_session))
        self._preview_queue.request_terminal("revert", tuple(argv))

    def _on_preview_reverted(self, generation, ok, message):
        # Lowered here as well as in _preview_revert, because the stale-preview
        # revert at startup raises it without going through that path — and a
        # flag left up with no backup on disk would have _on_apply tear down a
        # preview that is not there and _preview_revert shell out for nothing,
        # for the rest of the session.
        if self._preview_generation != generation:
            return
        self._preview_proc = None
        self._preview_terminal_requested = False
        # Released in a finally for the reason _on_preview_set_done gives.
        try:
            if ok:
                self._preview_active = False
                self._preview_session = None
                self._sync_preview_bar()
                self._clear_preview_css()
                if hasattr(self, "_applied") and getattr(self._applied, "glass_mode", None) == "performance":
                    self._sync_live_window_opacity(level_to_percent(self._applied.transparency))
                if self._recovering_preview:
                    self._recovering_preview = False
                    self._toasts.add_toast(Adw.Toast(
                        title="A preview from before was reverted"))
                if self._close_after_revert:
                    self._close_after_revert = False
                    self.destroy()
            else:
                self._recovering_preview = False
                self._toasts.add_toast(Adw.Toast(
                    title="Could not revert the preview — %s" % message))
        finally:
            self._preview_queue.finish(generation)

    def _sync_preview_bar(self):
        self._preview_reveal.set_reveal_child(self._preview_active)
        self._sync_look_rows()

    def _on_close_request(self, _window):
        if not self._apply.get_sensitive():
            self._discard_and_close()
            return True

        dialog = AlertWindow(
            heading="Apply before closing?",
            body="Changes not applied yet will be lost.")
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("discard", "Discard")
        dialog.add_response("apply", "Apply")
        dialog.set_response_appearance("apply",
                                       Adw.ResponseAppearance.SUGGESTED)
        dialog.set_response_appearance("discard",
                                       Adw.ResponseAppearance.DESTRUCTIVE)
        dialog.set_default_response("cancel")
        dialog.set_close_response("cancel")

        def response(_d, answer):
            if answer == "discard":
                self._discard_and_close()
            elif answer == "apply":
                self._close_after_apply = True
                self._on_apply(self._apply)

        dialog.connect("response", response)
        open_over(dialog, self)
        return True

    def _on_discard_changes(self, _button):
        """Put every row back to what is installed, and the desktop with it."""
        self._pending_button.get_popover().popdown()
        if self._running:
            return
        if self._preview_timer:
            GLib.source_remove(self._preview_timer)
            self._preview_timer = 0
        # Asynchronous, and a no-op when nothing is previewing. A preview
        # never writes a memo, so the disk _reload reads is already the
        # installed state whether or not the revert has finished.
        self._preview_revert()
        self._reload()
        self._toasts.add_toast(Adw.Toast(title="Changes discarded"))

    def _discard_and_close(self):
        """Close only after an active preview has been asynchronously reverted."""
        if self._preview_timer:
            GLib.source_remove(self._preview_timer)
            self._preview_timer = 0
        if self._preview_active or self._preview_proc is not None:
            self._close_after_revert = True
            self._preview_revert()
            return
        self.destroy()

    # ---- one run of install.sh, in this window ----------------------------

    def _run_started(self, message):
        self._running = True
        self._needs_logout = False
        self._apply.set_sensitive(False)
        # Two installers over the same files is the one thing neither button
        # may allow, so each of them switches the other off for the duration.
        self._update_button.set_sensitive(False)
        self._repair_reapply.set_sensitive(False)
        self._repair_full.set_sensitive(False)
        self._apply_text.set_label("Applying…")
        self._sync_look_rows()
        self._apply_spinner.set_visible(True)
        self._apply_status.remove_css_class("error")
        self._apply_status.set_label(message)
        if not self._apply_reveal.get_reveal_child():
            self._apply_reveal.set_reveal_child(False)
            self._apply_expander.set_expanded(False)
            self._log_toggle_btn.set_label("Show Log")
        else:
            self._log_toggle_btn.set_label("Hide Log")
        self._apply_log.get_buffer().set_text("")

    def _on_toggle_apply_log(self, _button):
        revealed = not self._apply_reveal.get_reveal_child()
        self._apply_reveal.set_reveal_child(revealed)
        self._apply_expander.set_expanded(revealed)
        self._log_toggle_btn.set_label("Hide Log" if revealed else "Show Log")

    def _run_line(self, line):
        """One line of install.sh's output: into the log, and onto the status."""
        log_append(self._apply_log, line)
        text = line.strip()
        if text:
            self._apply_status.set_label(text)
        # Noticed while it streams rather than looked for at the end, because
        # the line that says so is one of many and the end is where the summary
        # has to be already written.
        lowered = line.lower()
        if any(hint in lowered for hint in LOGOUT_HINTS):
            self._needs_logout = True

    def _run_finished(self, ok, message):
        self._running = False
        self._repair_reapply.set_sensitive(self._repo is not None)
        self._repair_full.set_sensitive(self._repo is not None)
        self._sync_updates()
        self._apply_spinner.set_visible(False)
        self._apply_text.set_label("Apply")
        self._apply_status.set_label(message)
        if ok:
            self._apply_status.remove_css_class("error")
        else:
            self._apply_status.add_css_class("error")
            self._apply_expander.set_expanded(True)
            self._apply_reveal.set_reveal_child(True)
            self._log_toggle_btn.set_label("Hide Log")
        # A failed switch has to spring back: the button says what is in use.
        self._sync_mode_status()
        self._mark_dirty()

    def _applied_message(self):
        """What to say once a run has finished, which depends on what it did.

        A logout is only ever needed for part of what install.sh does — an
        extension the running shell would not load is the usual one — so it is
        said when it was actually printed rather than on every Apply, which
        would train people to ignore it.
        """
        if self._needs_logout:
            return "Applied — log out and back in to finish"
        if getattr(self._applied, "glass_mode", None) == "performance":
            return "Applied — live across all windows, menus and popups"
        return "Applied — restart any open GTK app for the GTK side"

    def _on_section(self, _list, row):
        if row is None:
            return
        self._stack.set_visible_child_name(row._section)
        # Opening Updates is asking what is out there, so the first visit in a
        # session fetches. Later ones show what that fetch found.
        if row._section == "updates" and not self._updates_fetched:
            self._refresh_updates(True)
        self._content_page.set_title(row.get_title())
        self._window_title.set_title(row.get_title())

    def _sidebar_header(self, row, before):
        """A caption above the first row of each group, and none above the rest.

        Gtk.ListBox asks for this once per row rather than once per group, so
        the group is read off the row itself (_group, set alongside _section
        when the row was built) and compared against whatever came before it
        — the only two ways that comparison can land are "new group, show a
        caption" and "same group, show nothing".
        """
        prev = before._group if before is not None else None
        if row._group == prev:
            row.set_header(None)
            return
        label = Gtk.Label(label=row._group.upper(), xalign=0)
        label.add_css_class("caption-heading")
        label.add_css_class("dim-label")
        box = Gtk.Box(margin_top=12 if before is not None else 2,
                      margin_bottom=2, margin_start=12, margin_end=6)
        box.append(label)
        row.set_header(box)

    def _open_uninstall(self, *_a):
        """Reached from the primary menu, not the sidebar — see NAV_SECTIONS."""
        self._sidebar.unselect_all()
        self._stack.set_visible_child_name("uninstall")
        self._content_page.set_title("Uninstall")
        self._window_title.set_title("Uninstall")

    def _on_search_changed(self, entry):
        text = entry.get_text().strip().lower()
        if not text:
            return
        # Titles before the extra words, so "blur" opens the Blur page rather
        # than the first page whose index happens to say "blur amount".
        sections = [s for s in NAV_SECTIONS if s[4] is not None]
        for haystack_of in (lambda ident, title: [title.lower()],
                            lambda ident, title: SEARCH_INDEX.get(ident, [])):
            for ident, title, _icon, _builder, _group in sections:
                if any(text in h for h in haystack_of(ident, title)):
                    self._sidebar.select_row(self._sidebar_rows[ident])
                    self._open_search_tab(ident, text)
                    return

    def _open_search_tab(self, ident, text):
        stack = self._page_stacks.get(ident)
        for tab, words in SEARCH_TABS.get(ident, {}).items():
            if stack is not None and any(text in w for w in words):
                stack.set_visible_child_name(tab)
                return

    def _tab_stack(self, ident, tabs):
        """A sidebar page as tabs, from (name, title, icon, page) each.

        The switcher over a stack the Glass and Updates pages build for
        themselves, kept under the page's ident in self._page_stacks so a
        search can open the tab its word is on (SEARCH_TABS), not only the
        page. Returns the box, so a page can put a banner above the tabs.
        """
        stack = Adw.ViewStack(vexpand=True)
        for name, title, icon, page in tabs:
            stack.add_titled_with_icon(page, name, title, icon)
        self._page_stacks[ident] = stack
        switcher = Adw.ViewSwitcher(stack=stack,
                                    policy=Adw.ViewSwitcherPolicy.WIDE,
                                    halign=Gtk.Align.CENTER,
                                    margin_top=12)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        box.append(switcher)
        box.append(stack)
        return box

    def _on_copy_command(self, *_a):
        args = self._current().flags_against(self._applied)
        if not args:
            self._toasts.add_toast(Adw.Toast(title="Nothing pending to copy"))
            return
        command = "./install.sh --settings-only --yes " + " ".join(
            shlex.quote(a) for a in args)
        self.get_clipboard().set(command)
        self._toasts.add_toast(Adw.Toast(title="Command copied"))

    def _on_about(self, *_a):
        about = Adw.AboutDialog(
            application_name="Aura Glass",
            application_icon=APP_ID,
            version=installed_version(self._repo) or "unknown",
            developer_name="DevWebeloper",
            website="https://github.com/DevWebeloper/aura-glass",
            issue_url="https://github.com/DevWebeloper/aura-glass/issues",
            license_type=Gtk.License.MIT_X11)
        about.present(self)

    # ---- construction -----------------------------------------------------

    def _combo(self, title, subtitle, options, current, key):
        """A ComboRow over (id, title, subtitle) options.

        The ids are kept beside the row rather than derived from the position, so
        reordering a list here cannot silently change which flag a row sends.
        """
        row = Adw.ComboRow(title=title, subtitle=subtitle)
        row.connect("notify::selected", self._on_changed, key)
        self._refill_contextual_choice(row, options, current, key)
        return row

    def _refill_contextual_choice(self, row, options, current, key):
        """Refresh one contextual ComboRow from its registered metadata.

        Used at build time and again whenever one choice changes another's
        context — icon family changes the colour variants it can offer. Cursor
        and titlebar rows use this same path on reload, so Default/Original and
        the empty titlebar-layout answer are restored from the row metadata,
        not resolved a second way in the window. A selection the new list does
        not have falls back to its first entry rather than being sent as
        something install.sh would reject.
        """
        metadata = CONTEXTUAL_CHOICE_METADATA.get(
            key, {"enabled_when": "available"})
        model = Gtk.StringList()
        for _, label, _sub in options:
            model.append(label)
        row._ids = [o[0] for o in options]
        row._subs = [o[2] for o in options]
        row._contextual_choice = metadata
        row._contextual_options = options
        row.set_model(model)
        row.set_selected(row._ids.index(current) if current in row._ids else 0)
        row.set_sensitive(
            bool(options) and
            (metadata["enabled_when"] != "has-variants" or len(options) > 1))
        self._sync_subtitle(row)

    def _sync_subtitle(self, row):
        i = row.get_selected()
        if 0 <= i < len(row._subs):
            row._contextual_current = row._ids[i]
            row.set_subtitle(row._subs[i])

    def _build_appearance_page(self):
        """Accent, font, icons, pointer, titlebar buttons and the top bar.

        These were three separate sidebar rows (Look, Icons and pointer,
        Window controls) for no reason stronger than having been added at
        different times, then one page, so that a sidebar did not have to be
        read past eight other rows to find "where is the icon pack". The
        page then grew a top bar group and had to be scrolled instead, so it
        is three tabs on the one sidebar row now: the sidebar stays as short
        as the merge made it, and each tab holds one kind of thing.
        """
        page = Adw.PreferencesPage()

        look = Adw.PreferencesGroup(
            title="Look")
        self._accent_row = self._combo(
            "Accent colour", "", [(a, a.capitalize(), "") for a in ACCENTS],
            self._applied.accent, "accent")
        # GNOME owns the accent; this button is the honest way to say so.
        settings_button = Gtk.Button(icon_name="external-link-symbolic",
                                    valign=Gtk.Align.CENTER,
                                    tooltip_text="Open GNOME Settings → Appearance")
        settings_button.add_css_class("flat")
        settings_button.connect("clicked", self._open_gnome_appearance)
        self._accent_row.add_suffix(settings_button)
        look.add(self._accent_row)

        # Under the accent, because it is the same kind of thing: a choice about
        # what the desktop is made of that every window then wears. The size the
        # three font keys already carry is kept — this row changes the family
        # and nothing else, so somebody who set 12pt for their screen keeps it.
        self._font_row = self._combo(
            "Interface font", "", FONTS, self._applied.font, "font")
        look.add(self._font_row)
        page.add(look)

        osd = Adw.PreferencesGroup(title="Volume and brightness")
        self._osd_style_row = self._combo(
            "Popup design", "", OSD_STYLES, self._applied.osd_style, "osd_style")
        osd.add(self._osd_style_row)
        self._osd_device_name_row = Adw.SwitchRow(
            title="Show device name",
            subtitle="Name the speaker or screen on the popup",
            active=self._applied.osd_device_name)
        self._osd_device_name_row.connect("notify::active", self._on_changed,
                                          "osd_device_name")
        osd.add(self._osd_device_name_row)
        page.add(osd)
        page.add(self._build_your_look_group())
        look_page = page
        page = Adw.PreferencesPage()

        # A pack you have already installed applies instantly. One you have
        # not is downloaded first, so Apply can take a minute and needs the
        # network — the two rows below say so themselves.
        packs = Adw.PreferencesGroup(
            title="Icons and pointer",
            description="Installed packs apply at once. New ones download "
                        "first.")
        family, color = split_icons(self._applied.icons)
        self._icons_row = self._combo(
            "Icon pack", "", get_icon_packs(), family, "icons")
        packs.add(self._icons_row)

        # Its own row rather than nine entries folded into the pack list: the
        # colour is not the accent, and a pack list that spelled out every
        # colour would say it was.
        self._icon_color_row = self._combo(
            "Icon colour", "", ICON_COLORS.get(family, [ICON_COLOR_FOLLOW]), color, "icon_color")
        packs.add(self._icon_color_row)
        self._system_icons_row = self._combo(
            "System icons", "", SYSTEM_ICONS, self._applied.system_icons, "system_icons")
        packs.add(self._system_icons_row)
        self._cursors_row = self._combo(
            "Pointer", "", get_cursor_packs(), self._applied.cursors, "cursors")
        packs.add(self._cursors_row)

        # Its own row and its own flag, not folded into the pack above: the
        # size is a different gsettings key, changeable with the pointer
        # theme kept exactly as it is — see read_cursor_size.
        self._cursor_size_row = Adw.SpinRow.new_with_range(
            CURSOR_SIZE_MIN, CURSOR_SIZE_MAX, 1)
        self._cursor_size_row.set_title("Pointer size")
        self._cursor_size_row.set_subtitle(
            "%dpx recommended at 1440p, %dpx at 1080p, 48px at 4K"
            % (CURSOR_SIZE_RECOMMENDED, CURSOR_SIZE_GNOME))
        self._cursor_size_row.set_value(self._applied.cursor_size)
        self._cursor_size_row.connect(
            "notify::value", self._on_changed, "cursor_size")
        packs.add(self._cursor_size_row)
        page.add(packs)
        packs_page = page
        page = Adw.PreferencesPage()

        buttons = Adw.PreferencesGroup(
            title="Titlebar buttons")
        self._window_buttons_row = self._combo(
            "Buttons", "", WINDOW_BUTTON_LAYOUTS,
            self._applied.window_buttons, "window_buttons")
        buttons.add(self._window_buttons_row)
        self._titlebutton_style_row = self._combo(
            "Style", "", TITLEBUTTON_STYLES,
            self._applied.titlebutton_style, "titlebutton_style")
        buttons.add(self._titlebutton_style_row)
        page.add(buttons)

        top_bar = Adw.PreferencesGroup(title="Top bar")
        self._top_bar_icon_row = Adw.SwitchRow(
            title="Aura Glass icon",
            subtitle="Its menu switches the adaptive profile. While hidden, "
                     "set it under Per-app blur, Games",
            active=self._applied.top_bar_icon)
        self._top_bar_icon_row.connect("notify::active", self._on_changed,
                                       "top_bar_icon")
        top_bar.add(self._top_bar_icon_row)
        self._quick_settings_size_row = self._combo(
            "Quick Settings size", "", QUICK_SETTINGS_SIZES,
            self._applied.quick_settings_size, "quick_settings_size")
        top_bar.add(self._quick_settings_size_row)
        page.add(top_bar)

        return self._tab_stack("appearance", [
            ("look", "Look", "preferences-color-symbolic", look_page),
            ("packs", "Icons & pointer", "view-app-grid-symbolic",
             packs_page),
            ("bars", "Titlebar & top bar",
             "preferences-desktop-display-symbolic", page),
        ])

    def _build_game_mode_page(self):
        """Its Enable switch is the Game mode button (--game-mode-button).
        Turning it on checks the machine again, and the checklist says what
        is missing. Everything else here is either one of the add-on's two
        sound choices, which go through Apply like the switch, or a button
        that only opens or asks something that already exists: the Helper's
        own switch question (AskGameMode), the add-on's `freezer list`, and
        Joydesk's own settings window. The add-on's groups show only where
        its launcher is installed."""
        page = Adw.PreferencesPage()
        addon = os.path.exists(GAME_MODE_ADDON_LAUNCHER)

        enable = Adw.PreferencesGroup(
            title="Game mode",
            description="Switch from GNOME to a full-screen Steam session "
                        "and back, from a gamepad button in Quick Settings.")
        self._game_mode_state = game_mode_state()
        self._game_mode_button_row = Adw.SwitchRow(
            title="Enable game mode",
            active=self._applied.game_mode_button)
        # Before _on_changed, so a switch-on the machine cannot take is put
        # back before the change is counted.
        self._game_mode_button_row.connect("notify::active",
                                           self._on_game_mode_toggled)
        self._game_mode_button_row.connect("notify::active", self._on_changed,
                                           "game_mode_button")
        enable.add(self._game_mode_button_row)
        # Not tied to the Enable switch: the add-on installs and removes on
        # its own, and its root step asks for the password once.
        self._game_mode_keep_apps_row = Adw.SwitchRow(
            title="Keep apps open in game mode (experimental)",
            subtitle="Experimental. CachyOS only. Asks for your password once. Hold \u2212 "
                     "and + on a controller to switch.",
            active=self._applied.game_mode_keep_apps)
        self._game_mode_keep_apps_row.connect("notify::active",
                                              self._on_changed,
                                              "game_mode_keep_apps")
        enable.add(self._game_mode_keep_apps_row)
        # The same question the Quick Settings button asks, from the Helper,
        # so the switch itself stays in one place. Live only once game mode
        # is applied on, since that is when the Helper offers it.
        self._game_mode_now_row = Adw.ActionRow(
            title="Switch to game mode now",
            subtitle="Asks first, the same as the Quick Settings button")
        now = Gtk.Button(label="Switch…", valign=Gtk.Align.CENTER)
        now.connect("clicked", self._on_game_mode_now)
        self._game_mode_now_row.add_suffix(now)
        enable.add(self._game_mode_now_row)
        page.add(enable)

        recheck = Gtk.Button(label="Check again", valign=Gtk.Align.CENTER)
        recheck.add_css_class("flat")
        recheck.connect("clicked", lambda _b: self._recheck_game_mode())
        needs = Adw.PreferencesGroup(title="What it needs",
                                     header_suffix=recheck)
        self._game_mode_check_rows = []
        for _title, _ok, required, _text in game_mode_checks():
            icon = Gtk.Image()
            row = Adw.ActionRow()
            row.add_prefix(icon)
            # The add-on line is for this machine's add-on only.
            row.set_visible(required or addon)
            needs.add(row)
            self._game_mode_check_rows.append((row, icon))
        page.add(needs)

        # They set the separate game mode add-on's two sound choices, which
        # live in its own file (game_mode_sound_file).
        self._game_sound_group = Adw.PreferencesGroup(
            title="Sound", visible=addon)
        for attr, title, subtitle in (
                ("_game_sound_row", "Hear the game on GNOME",
                 "The game keeps running; Steam gets no controller input "
                 "while GNOME is on screen"),
                ("_desktop_sound_row", "Hear GNOME apps in game mode",
                 "Apps playing sound when you switch keep running")):
            row = Adw.SwitchRow(title=title, subtitle=subtitle)
            setattr(self, attr, row)
            self._game_sound_group.add(row)
        self._game_sound_row.set_active(self._applied.game_sound_on_gnome)
        self._desktop_sound_row.set_active(self._applied.gnome_sound_in_game)
        self._game_sound_row.connect("notify::active", self._on_changed,
                                     "game_sound_on_gnome")
        self._desktop_sound_row.connect("notify::active", self._on_changed,
                                        "gnome_sound_in_game")
        page.add(self._game_sound_group)

        paused = Adw.PreferencesGroup(
            title="Your apps",
            description="While you play, open apps are paused and come back "
                        "where you left them.",
            visible=addon)
        self._game_mode_paused_row = Adw.ActionRow(
            title="Which apps pause",
            subtitle="A list of what would pause right now. Nothing pauses")
        show = Gtk.Button(label="Show", valign=Gtk.Align.CENTER)
        show.connect("clicked", self._on_show_paused_apps)
        self._game_mode_paused_row.add_suffix(show)
        paused.add(self._game_mode_paused_row)
        page.add(paused)

        page.add(self._build_joydesk_group())
        self._update_game_mode_tab()
        return page

    def _recheck_game_mode(self):
        self._game_mode_state = game_mode_state()
        self._update_game_mode_tab()

    def _on_game_mode_toggled(self, row, _pspec):
        self._game_mode_state = game_mode_state()
        # Not on a machine that cannot run it. Already on stays turnable off
        # and back on, whatever the machine looks like now.
        if (row.get_active() and self._game_mode_state != "ready"
                and not self._applied.game_mode_button):
            row.set_active(False)
            self._toasts.add_toast(Adw.Toast(
                title="Game mode needs a few things first: see What it needs"))
        self._update_game_mode_tab()

    def _update_game_mode_tab(self):
        on = self._game_mode_button_row.get_active()
        self._game_mode_button_row.set_subtitle(
            GAME_MODE_SUBTITLES[self._game_mode_state])
        for (row, icon), (title, ok, required, text) in zip(
                self._game_mode_check_rows, game_mode_checks()):
            row.set_title(title)
            row.set_subtitle(text)
            icon.set_from_icon_name("object-select-symbolic" if ok
                                    else "dialog-warning-symbolic")
            for css in ("success", "warning", "error"):
                icon.remove_css_class(css)
            icon.add_css_class("success" if ok
                               else "error" if required else "warning")
        for row in (self._game_sound_row, self._desktop_sound_row):
            row.set_sensitive(on)
        self._game_mode_now_row.set_sensitive(
            self._applied.game_mode_button and self._game_mode_state == "ready")

    def _on_game_mode_now(self, _button):
        bridge = self._shell_bridge
        if not bridge.available:
            self._toasts.add_toast(Adw.Toast(
                title="Needs the Aura Glass Helper extension turned on"))
            return

        def done(proxy, result, _data):
            try:
                (shown,) = proxy.call_finish(result).unpack()
            except GLib.Error:
                shown = False
            if not shown:
                self._toasts.add_toast(Adw.Toast(
                    title="Game mode is not ready yet. Apply, then try again"))

        bridge._proxy.call("AskGameMode", None, Gio.DBusCallFlags.NONE, 2000,
                           None, done, None)

    def _on_show_paused_apps(self, button):
        # `list` only: it reads, and pauses nothing.
        freezer = os.path.join(os.path.dirname(GAME_MODE_ADDON_LAUNCHER),
                               "freezer")
        try:
            proc = Gio.Subprocess.new(
                [freezer, "list"],
                Gio.SubprocessFlags.STDOUT_PIPE
                | Gio.SubprocessFlags.STDERR_MERGE)
        except GLib.Error as exc:
            self._toasts.add_toast(Adw.Toast(title=exc.message))
            return
        button.set_sensitive(False)

        def done(proc, result, _data):
            button.set_sensitive(True)
            try:
                _ok, out, _err = proc.communicate_utf8_finish(result)
            except GLib.Error as exc:
                self._toasts.add_toast(Adw.Toast(title=exc.message))
                return
            apps = []
            for line in (out or "").splitlines():
                parts = line.split()
                if len(parts) >= 4 and parts[0] == "FREEZE":
                    apps.append("%s  (%s MB)" % (paused_app_name(parts[3]),
                                                 parts[1]))
            dialog = AlertWindow(
                heading="These would pause",
                body="\n".join(sorted(set(apps))) or "Nothing right now")
            dialog.add_response("close", "Close")
            dialog.set_default_response("close")
            dialog.set_close_response("close")
            open_over(dialog, self)

        proc.communicate_utf8_async(None, None, done, None)

    # Joydesk's own gsettings keys, shown here as Joydesk's prefs window
    # shows them: (key, title, subtitle, (min, max, step) for a number or
    # None for a switch). They save at once, like that window, and are
    # Joydesk's own settings, not Aura Glass memos, so Apply never sends
    # them. The rest of its settings stay in its own window (All settings).
    JOYDESK_ROWS = (
        ("pointer-speed", "Pointer speed",
         "How fast the pointer moves with the stick pushed all the way",
         (200, 4000, 100)),
        ("scroll-speed", "Scroll speed",
         "How fast pages scroll with the stick pushed all the way",
         (2, 40, 1)),
        ("swap-sticks", "Swap the sticks",
         "Right stick moves the pointer, left stick scrolls", None),
        ("natural-scroll", "Natural scrolling",
         "Reverse the scroll direction of the stick", None),
        ("auto-keyboard", "Open the on-screen keyboard by itself",
         "When you click a text box with the controller", None),
        ("pause-fullscreen", "Pause while a game is full screen",
         "The game keeps every button press", None),
        ("guide-leaves-game", "Leave a game with the middle button",
         "Minimizes the game and shows the desktop. Steam uses this "
         "button too", None),
    )

    def _build_joydesk_group(self):
        """Joydesk, the controller extension: install it, turn it on or off,
        its main settings, and its own settings window. Its state comes from
        the shell (GetExtensionInfo) and follows ExtensionStateChanged, so
        the rows say what is true now. Installing and turning on or off go
        through the Extensions page's own paths (_on_ext_action,
        _run_ext_toggle)."""
        self._joy_settings = None
        self._joy_syncing = False
        try:
            self._shell_ext = Gio.DBusProxy.new_for_bus_sync(
                Gio.BusType.SESSION, Gio.DBusProxyFlags.DO_NOT_AUTO_START,
                None, "org.gnome.Shell", "/org/gnome/Shell",
                "org.gnome.Shell.Extensions", None)
            self._shell_ext.connect("g-signal", self._on_shell_ext_signal)
        except GLib.Error:
            self._shell_ext = None

        group = Adw.PreferencesGroup(
            title="Controller on the desktop",
            description="Changes here apply at once.")
        self._joy_group = group

        self._joy_install_row = Adw.ActionRow(
            title="Joydesk",
            subtitle="Not installed. Use a game controller as mouse, keys "
                     "and on-screen keyboard on the desktop")
        install = Gtk.Button(label="Install…", valign=Gtk.Align.CENTER)
        install.connect("clicked", self._on_ext_action, JOYDESK_UUID,
                        "install")
        self._joy_install_row.add_suffix(install)
        group.add(self._joy_install_row)

        self._joy_switch_row = Adw.SwitchRow(title="Use Joydesk")
        self._joy_switch_row.connect("notify::active", self._on_joy_switch)
        group.add(self._joy_switch_row)

        self._joy_rows = {}
        for key, title, subtitle, numbers in self.JOYDESK_ROWS:
            if numbers:
                row = Adw.SpinRow.new_with_range(*numbers)
                row.set_title(title)
                row.set_subtitle(subtitle)
            else:
                row = Adw.SwitchRow(title=title, subtitle=subtitle)
            self._joy_rows[key] = row
            group.add(row)

        self._joy_prefs_row = Adw.ActionRow(
            title="All Joydesk settings",
            subtitle="Buttons, the on-screen keyboard and more")
        prefs = Gtk.Button(label="Open…", valign=Gtk.Align.CENTER)
        prefs.connect("clicked", self._on_ext_prefs, JOYDESK_UUID)
        self._joy_prefs_row.add_suffix(prefs)
        group.add(self._joy_prefs_row)

        self._refresh_joydesk()
        return group

    def _joydesk_info(self):
        """The shell's GetExtensionInfo for Joydesk; {} when not installed
        or when the shell does not answer."""
        if self._shell_ext is None:
            return {}
        try:
            (info,) = self._shell_ext.call_sync(
                "GetExtensionInfo", GLib.Variant("(s)", (JOYDESK_UUID,)),
                Gio.DBusCallFlags.NONE, 2000, None).unpack()
        except GLib.Error:
            return {}
        return info

    def _shell_major(self):
        try:
            return int(self._shell_ext.get_cached_property(
                "ShellVersion").unpack().split(".")[0])
        except (AttributeError, ValueError):
            return 0

    def _on_shell_ext_signal(self, _proxy, _sender, signal, params):
        if (signal == "ExtensionStateChanged"
                and params.unpack()[0] == JOYDESK_UUID):
            self._refresh_joydesk()

    def _refresh_joydesk(self):
        info = self._joydesk_info()
        installed = bool(info)
        # Its metadata supports GNOME 51 only (install_joydesk), so where it
        # is missing on an older shell there is nothing to offer.
        self._joy_group.set_visible(installed or self._shell_major() >= 51)
        state = int(info.get("state", 0))
        enabled = bool(info.get("enabled", state == 1))
        self._joy_install_row.set_visible(not installed)
        for row in ([self._joy_switch_row, self._joy_prefs_row]
                    + list(self._joy_rows.values())):
            row.set_visible(installed)
        if not installed:
            return
        self._joy_syncing = True
        self._joy_switch_row.set_active(enabled)
        self._joy_syncing = False
        if state == 1:
            subtitle = ("Use a game controller as mouse, keys and on-screen "
                        "keyboard on the desktop")
        elif enabled:
            subtitle = ("On, but not running. Log out and back in, or see "
                        "the Extensions page")
        else:
            subtitle = "Off. Turn it on to use the settings below"
        self._joy_switch_row.set_subtitle(subtitle)
        for row in self._joy_rows.values():
            row.set_sensitive(enabled)
        if self._joy_settings is None:
            self._bind_joydesk_settings(info.get("path", ""))

    def _bind_joydesk_settings(self, path):
        """Joydesk keeps its compiled schema in its own folder, as every
        extension does; read from there, the way its prefs window does."""
        try:
            source = Gio.SettingsSchemaSource.new_from_directory(
                os.path.join(path, "schemas"),
                Gio.SettingsSchemaSource.get_default(), False)
        except GLib.Error:
            source = None
        schema = (source.lookup("org.gnome.shell.extensions.joydesk", False)
                  if source else None)
        if schema is None:
            for row in self._joy_rows.values():
                row.set_visible(False)
            return
        self._joy_settings = Gio.Settings.new_full(schema, None, None)
        for key, row in self._joy_rows.items():
            if not schema.has_key(key):
                row.set_visible(False)
                continue
            self._joy_settings.bind(
                key, row,
                "value" if isinstance(row, Adw.SpinRow) else "active",
                Gio.SettingsBindFlags.DEFAULT)

    def _on_joy_switch(self, row, _pspec):
        if self._joy_syncing:
            return
        wanted = row.get_active()
        self._run_ext_toggle(
            "enable" if wanted else "disable", JOYDESK_UUID,
            "Turning Joydesk on…" if wanted else "Turning Joydesk off…",
            "Joydesk is on" if wanted else "Joydesk is off",
            after=self._refresh_joydesk)

    def _build_your_look_group(self):
        """Save, Load and Undo, the whole look in one file.

        install.sh does the work (--save-look, --load-look, --undo-look); the
        rows are insensitive in the cases Apply is, see look_rows_state.
        """
        group = Adw.PreferencesGroup(
            title="Your look",
            description="Colours, glass, corners and sizes. Icons, cursors, "
                        "fonts and app lists are not included.")
        self._look_rows = {}
        for action, title, label, handler in (
                ("save", "Save look", "Save…", self._on_save_look),
                ("load", "Load look", "Load…", self._on_load_look),
                ("undo", "Undo last change", "Undo", self._on_undo_look)):
            row = Adw.ActionRow(title=title)
            button = Gtk.Button(label=label, valign=Gtk.Align.CENTER)
            button.connect("clicked", handler)
            row.add_suffix(button)
            row.set_activatable_widget(button)
            group.add(row)
            self._look_rows[action] = row
        # Nothing is pending in a window that has only just been built, and the
        # other pages' rows that _current reads are not built yet.
        self._sync_look_rows([])
        return group

    def _sync_look_rows(self, args=None):
        """Set the three rows to what look_rows_state says for right now.

        args is the pending flag list when the caller has it; without it the
        window works it out, the same way _mark_dirty does.
        """
        if args is None:
            args = self._current().flags_against(self._applied)
        preview = (self._preview_active or self._preview_proc is not None
                   or bool(self._preview_timer)
                   or self._preview_terminal_requested)
        usable, why, undo_usable = look_rows_state(
            bool(args), self._running or self._look_saving, preview,
            os.path.isfile(last_look_path()))
        rows = self._look_rows
        rows["save"].set_sensitive(usable)
        rows["load"].set_sensitive(usable)
        rows["undo"].set_sensitive(undo_usable)
        rows["save"].set_subtitle(why or "Write the applied look to a file")
        rows["load"].set_subtitle(why or "Replace the look with one from a file")
        rows["undo"].set_subtitle(
            why or ("Go back to the look before the last change" if undo_usable
                    else "Nothing to undo yet"))

    def _look_dialog(self, title, save, on_path):
        """A Gtk.FileDialog; on_path(path) runs for a local file only.

        Closing the dialog is not an error and says nothing. A file that is not
        on this computer (get_path() is None) cannot be handed to install.sh.
        """
        dialog = Gtk.FileDialog(title=title)
        if save:
            dialog.set_initial_name(LOOK_FILE_NAME)

        def chosen(_dialog, result):
            try:
                gfile = (dialog.save_finish if save
                         else dialog.open_finish)(result)
            except GLib.Error as exc:
                if any(exc.matches(Gtk.dialog_error_quark(), code)
                       for code in (Gtk.DialogError.DISMISSED,
                                    Gtk.DialogError.CANCELLED)):
                    return
                self._toasts.add_toast(Adw.Toast(
                    title="Could not open the file dialog: %s" % exc.message))
                return
            path = gfile.get_path()
            if path is None:
                self._toasts.add_toast(Adw.Toast(
                    title="Pick a file on this computer"))
                return
            on_path(path)

        (dialog.save if save else dialog.open)(self, None, chosen)

    def _on_save_look(self, _button):
        if self._repo is None:
            return
        self._look_dialog("Save look", True, self._save_look_to)

    def _save_look_to(self, path):
        """Run install.sh --save-look in the background and say how it went."""
        output = []
        self._look_saving = True
        self._sync_look_rows()

        def done(ok, message):
            self._look_saving = False
            self._sync_look_rows()
            if ok:
                self._toasts.add_toast(Adw.Toast(
                    title="Saved the look to %s" % os.path.basename(path)))
                return
            why = output[-1] if output else message
            self._toasts.add_toast(Adw.Toast(
                title="Could not save the look — %s" % why))

        stream_command(
            ["bash", os.path.join(self._repo, "install.sh"),
             look_flag("save", path)],
            lambda line: output.append(line.strip()) if line.strip() else None,
            done)

    def _on_load_look(self, _button):
        if self._repo is None:
            return
        self._look_dialog("Load look", False, self._load_look_from)

    def _load_look_from(self, path):
        self._run_look(look_flag("load", path))

    def _on_undo_look(self, _button):
        if self._repo is None:
            return
        self._run_look(look_flag("undo"))

    def _run_look(self, flag):
        """Load or Undo: the same queue, wrapper and progress bar as Apply.

        Not through _on_apply, which returns when no setting flag changed.
        """
        if self._running or self._preview_terminal_requested:
            self._toasts.add_toast(Adw.Toast(
                title="Another installer operation is already running"))
            return
        self._preview_terminal_requested = True
        self._sync_look_rows()
        self._preview_queue.request_terminal("apply", (flag,))

    def _sync_panel_height(self):
        scale = self._panel_height_scale
        scale._readout.set_label("%d px" % round(scale.get_value()))
        self._panel_height_reset.set_sensitive(
            round(scale.get_value()) != PANEL_HEIGHT_GNOME)

    def _on_panel_height_changed(self, _scale):
        self._sync_panel_height()
        if not self._loading:
            self._mark_dirty()

    def _build_radius_page(self):
        page = Adw.PreferencesPage()

        presets = Adw.PreferencesGroup(
            title="Corner rounding",
            description="Change a surface below to make your own.")

        # Seven little windows rather than seven buttons with words on them.
        # Each card is rounded by the window radius its preset sets, so the row
        # of them is the comparison — reading "38px" and picturing it is the
        # part nobody can do, and a card that is literally that shape does it
        # for them. The px is exaggerated against a real window, which is the
        # point: scaled down to a 150px card, 38px would land at 6 and every
        # preset would look the same.
        #
        # Four per line, so seven cards fall four and three rather than a
        # lopsided three-three-one. Six across a 600px page would be 88px
        # each, which is narrower than the word "Default", so four is the
        # ceiling this width has room for.
        cards = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE,
                            homogeneous=True, column_spacing=12, row_spacing=12,
                            min_children_per_line=2, max_children_per_line=4,
                            margin_top=6, margin_bottom=6)
        self._radius_preset_frames = {}
        for ident, title, subtitle in RADIUS_PRESETS:
            cards.append(self._radius_card(ident, title, subtitle))
        presets.add(cards)

        # Under the cards, because FlowBox is not a row and Adw.PreferencesGroup
        # puts every non-row child after its list box — so neither of these can
        # be an ActionRow without jumping above the cards they belong to.
        self._radius_state = Gtk.Label(xalign=0, wrap=True, hexpand=True,
                                       valign=Gtk.Align.CENTER)
        self._radius_state.add_css_class("caption")
        self._radius_state.add_css_class("dim-label")

        # Beside what it undoes, rather than beside the four cards: Default is
        # already one of those, and what this button is for is the way out of a
        # set of numbers that is no longer any of them.
        #
        # It started as the "Each surface" header suffix and had to move.
        # Adw.PreferencesGroup lays a header suffix out beside the description as
        # well as the title, and both descriptions on this page run to three
        # lines, which left the button squeezed against prose.
        self._radius_reset = Gtk.Button(
            label="Reset to default", valign=Gtk.Align.CENTER,
            tooltip_text="Reset all corners to the theme's")
        self._radius_reset.add_css_class("flat")
        self._radius_reset.connect("clicked", self._on_radius_preset, "default")

        footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12,
                         margin_top=2)
        footer.append(self._radius_state)
        footer.append(self._radius_reset)
        presets.add(footer)
        page.add(presets)

        # One control per surface rather than one for all eight. The presets
        # stay because these numbers are not proportional to each other and a
        # single multiplier over them produces combinations nobody looked at —
        # but "pick one of seven" was never the only alternative to that.
        #
        # Two groups for one section, so the preview lands between the heading
        # and the rows. Adw.PreferencesGroup appends every non-row child after
        # its list box, so a drawing added to the group that holds the eight
        # rows would sit under all of them — the same reason the transparency
        # bar on the Glass page ends its group where it does.
        heading = Adw.PreferencesGroup(
            title="Each surface",
            description="In pixels. Hover a row to preview it.")

        # Which surface the preview is drawing, or None while the pointer is
        # nowhere near a row. Kept here rather than in the drawing so that
        # everything the preview shows is read from the page it belongs to.
        self._radius_hover = None
        self._radius_preview = RadiusPreview(
            lambda: dict(zip((s[0] for s in RADIUS_SURFACES),
                             self._radius_values())),
            lambda: self._radius_hover)

        # 21:9, which is wide enough for a window shape to read as a window and
        # short enough not to push the seven rows off the page. The frame holds
        # the ratio whatever the window is resized to, so the shapes keep their
        # proportions rather than stretching with it.
        shape = Gtk.AspectFrame(ratio=21 / 9, obey_child=False,
                                child=self._radius_preview,
                                height_request=170, margin_top=6,
                                margin_bottom=6)
        heading.add(shape)
        page.add(heading)

        surfaces = Adw.PreferencesGroup()
        self._radius_rows = {}
        # What the button surface is worth in pixels, kept beside the spin row
        # rather than in it. The row's own ceiling is BUTTON_SPIN_MAX, but the
        # value install.sh accepts runs to 9999 — so the row cannot hold every
        # value the memo can, and reading the row back as the answer would turn
        # a pill into 32 and a hand-typed 50 into 32 as well. This holds what
        # was actually loaded; the row shows as much of it as it can.
        self._button_pixels = RADIUS_PRESET_VALUES["soft"][-1]
        # The slot with no row: whatever was loaded, written back as it was so
        # that applying never changes an older memo's value for it.
        self._radius_hidden = RADIUS_PRESET_VALUES["default"][
            [s[0] for s in RADIUS_SURFACES].index(RADIUS_HIDDEN)]
        for ident, title, low, high, subtitle in RADIUS_SURFACES:
            if ident == RADIUS_HIDDEN:
                continue
            if ident == "button":
                # A switch rather than folding 9999 into the spin row's own
                # range: a spin row that could be dragged from 32 to 9999
                # would spend nine thousand steps being a shape, not a size,
                # and 9999 is the sentinel install.sh reads as "pill" rather
                # than a pixel count worth turning a dial to. The spin row
                # underneath still holds a real number, so the choice made
                # with it is not lost the moment this switch is flipped back.
                self._radius_pill_row = Adw.SwitchRow(
                    title="Pill-shaped buttons",
                    subtitle="Buttons like Apply and Save")
                self._radius_pill_row.connect("notify::active",
                                              self._on_changed, "radius")
                self._watch_surface(self._radius_pill_row, ident)
                surfaces.add(self._radius_pill_row)
                spin = Adw.SpinRow.new_with_range(low, BUTTON_SPIN_MAX, 1)
            else:
                spin = Adw.SpinRow.new_with_range(low, high, 1)
            spin.set_title(title)
            spin.set_subtitle(subtitle)
            spin.connect("notify::value", self._on_changed, "radius")
            self._watch_surface(spin, ident)
            surfaces.add(spin)
            self._radius_rows[ident] = spin
        page.add(surfaces)

        self._load_radius(self._applied)
        return page

    def _watch_surface(self, row, ident):
        """Point the preview at one row's surface while that row is in use.

        Pointer and keyboard both, because a spin row is as likely to be
        reached by tab and arrow keys as by a mouse, and a preview that went
        blank the moment you stopped using the mouse would be showing the wrong
        surface exactly while you changed a value.
        """
        def enter(*_a):
            self._radius_hover = ident
            self._radius_preview.queue_draw()

        def leave(*_a):
            if self._radius_hover == ident:
                self._radius_hover = None
                self._radius_preview.queue_draw()

        motion = Gtk.EventControllerMotion()
        motion.connect("enter", enter)
        motion.connect("leave", leave)
        row.add_controller(motion)

        focus = Gtk.EventControllerFocus()
        focus.connect("enter", enter)
        focus.connect("leave", leave)
        row.add_controller(focus)

    def _radius_card(self, ident, title, subtitle):
        """One preset drawn as the window it makes, with its name inside it."""
        # 120 rather than anything rounder. Adw.PreferencesPage clamps its
        # content to 600px and its own margins take 30 of that, GtkFlowBoxChild
        # adds 3px of padding either side of whatever it holds, and three 12px
        # gaps sit between four cards — so the widest card that keeps all four
        # on one line is about 130. At 150 the fourth wrapped onto a line of its
        # own; at 128 it fitted by two pixels, which is not fitting.
        frame = Gtk.Box(orientation=Gtk.Orientation.VERTICAL,
                        height_request=112, width_request=120)
        frame.add_css_class("aura-preset-window")
        frame.add_css_class("aura-preset-%s" % ident)

        # Three dots and no titlebar strip. Enough for the shape to read as a
        # window, and no second rounded edge to keep in step with the first —
        # GTK CSS has no overflow, so a bar across the top would have to carry
        # its own copy of the two upper corners.
        dots = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=5,
                       halign=Gtk.Align.START, margin_start=14, margin_top=14)
        for _ in range(3):
            dot = Gtk.Box(width_request=8, height_request=8)
            dot.add_css_class("aura-preset-dot")
            dots.append(dot)
        frame.append(dots)

        inside = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1,
                         vexpand=True, valign=Gtk.Align.CENTER)
        name = Gtk.Label(label=title)
        name.add_css_class("heading")
        pixels = Gtk.Label(label="%dpx" % RADIUS_PRESET_VALUES[ident][0])
        pixels.add_css_class("caption")
        pixels.add_css_class("dim-label")
        inside.append(name)
        inside.append(pixels)
        frame.append(inside)

        button = Gtk.Button(child=frame, tooltip_text=subtitle)
        button.add_css_class("aura-preset")
        button.connect("clicked", self._on_radius_preset, ident)
        self._radius_preset_frames[ident] = frame
        return button

    def _load_radius(self, settings):
        """Put the seven rows (and the hidden slot) where a Settings says they are."""
        values = (settings.radius_custom if settings.radius == "custom"
                  else RADIUS_PRESET_VALUES[settings.radius])
        was, self._loading = self._loading, True
        for (ident, _t, _lo, _hi, _s), value in zip(RADIUS_SURFACES, values):
            if ident == "button":
                self._set_button_radius(value)
            elif ident == RADIUS_HIDDEN:
                self._radius_hidden = value
            else:
                self._radius_rows[ident].set_value(value)
        self._loading = was
        self._sync_radius_state()

    def _set_button_radius(self, value):
        """The pill switch and the spin row, from one loaded button value.

        The pixel figure is remembered whole even when the row cannot show it,
        so a pill preset does not stamp 32 over it on the way in — the switch's
        own subtitle promises the number underneath survives being switched
        off, and _load_radius used to break that promise on every reload.
        """
        self._radius_pill_row.set_active(value >= 9999)
        if value < 9999:
            self._button_pixels = value
        self._radius_rows["button"].set_value(
            min(self._button_pixels, BUTTON_SPIN_MAX))

    def _radius_values(self):
        values = []
        for ident, _t, _lo, _hi, _s in RADIUS_SURFACES:
            if ident == "button":
                values.append(9999 if self._radius_pill_row.get_active()
                              else self._button_radius())
            elif ident == RADIUS_HIDDEN:
                values.append(self._radius_hidden)
            else:
                values.append(int(self._radius_rows[ident].get_value()))
        return tuple(values)

    def _button_radius(self):
        """The button's pixel figure, from the row unless the row is capped.

        A value above BUTTON_SPIN_MAX can only arrive from a hand-typed
        --radius-custom, and the row shows BUTTON_SPIN_MAX for it. Reading the
        row back would then report 32 for an installed 50 and leave the window
        dirty the moment it opened, asking to apply a change nobody made — so
        an untouched capped row answers with what was loaded instead.
        """
        shown = int(self._radius_rows["button"].get_value())
        if (self._button_pixels > BUTTON_SPIN_MAX
                and shown == BUTTON_SPIN_MAX):
            return self._button_pixels
        return shown

    def _radius_preset_name(self):
        """Which preset the eight rows spell, or custom if they spell none."""
        values = self._radius_values()
        for ident, preset in RADIUS_PRESET_VALUES.items():
            if values == preset:
                return ident
        return "custom"

    def _sync_radius_state(self):
        name = self._radius_preset_name()
        titles = {p[0]: p[1] for p in RADIUS_PRESETS}
        self._radius_state.set_label(
            "Currently: " + (titles[name] if name in titles
                             else "your own — " + ", ".join(
                                 "%s %s" % (s[1].lower(),
                                           "pill" if v >= 9999 else v)
                                 for s, v in zip(RADIUS_SURFACES,
                                                 self._radius_values())
                                 if s[0] != RADIUS_HIDDEN)))
        for ident, frame in self._radius_preset_frames.items():
            # The active card takes an accent edge rather than going
            # insensitive: it is still the way back after moving a spin row.
            if ident == name:
                frame.add_css_class("on")
            else:
                frame.remove_css_class("on")
        # Nothing to reset to when the eight values already spell it.
        self._radius_reset.set_sensitive(name != "default")
        # The spin row holds a real number worth keeping even while the pill
        # switch is on top of it — see the switch's own comment — so it stays
        # visible and simply stops taking input rather than being hidden.
        self._radius_rows["button"].set_sensitive(
            not self._radius_pill_row.get_active())
        # Every path that moves a spin row comes through here — a preset click,
        # a reload, the rows themselves — so this is the one place the drawing
        # has to be told that what it reads has changed.
        self._radius_preview.queue_draw()

    def _on_radius_preset(self, _button, ident):
        was, self._loading = self._loading, True
        for (surface, _t, _lo, _hi, _s), value in zip(
                RADIUS_SURFACES, RADIUS_PRESET_VALUES[ident]):
            if surface == "button":
                self._set_button_radius(value)
            elif surface == RADIUS_HIDDEN:
                self._radius_hidden = value
            else:
                self._radius_rows[surface].set_value(value)
        self._loading = was
        self._sync_radius_state()
        self._mark_dirty()

    def _build_glass_page(self):
        """The two modes, one at a time.

        The page showing is the mode being asked for, and Apply is what commits
        it. Which is why it cannot be the only mark — a page says "you are
        reading this", not "you are running this", and those are two different
        answers until Apply. A banner at the top of a mode's page is the second
        one, and only speaks on a page that is not the one the desktop is
        actually wearing. The button in the header names the mode in force and
        the adaptive overlay over it, and switches: the panel menu flips the
        overlay from outside this window, and showing neither left "which one
        am I in?" without an answer anywhere.

        One scroller around the modes, rather than an Adw.PreferencesPage per
        mode: the modes' pages are GlassColumns, and the stack sizes to the mode
        showing rather than the taller one.

        Each mode owns its own controls rather than sharing dimmed ones. The
        page this replaces spent four rows and a sensitivity pass explaining
        which of its switches did not apply right now; a control that does not
        apply to the mode you are in is simply on another page.

        Both are built here and now, like every page in this window and for
        the same reason: _reload and _mark_dirty read every widget there is, and
        a mode built on first visit would be a mode whose rows do not exist when
        they run.
        """
        # Keyed by mode, filled in as each page is built below.
        self._mode_banners = {}
        self._build_top_bar_groups()

        self._mode_stack = Gtk.Stack(vhomogeneous=False)
        self._mode_stack.add_titled(
            self._build_frosted_page(), "frosted", "Frosted glass")
        self._mode_stack.add_titled(
            self._build_performance_page(), "performance", "Performance")
        self._mode_stack.set_visible_child_name(self._applied.glass_mode)
        self._place_top_bar_groups(self._applied.glass_mode)
        # After the child is set, so putting the window on the installed mode is
        # not itself a switch to react to.
        self._mode_stack.connect("notify::visible-child-name",
                                 self._on_mode_switched)
        self._sync_mode_banner()

        self._watch_mode_files()
        return Gtk.ScrolledWindow(child=self._mode_stack, vexpand=True,
                                  hscrollbar_policy=Gtk.PolicyType.NEVER)

    def _build_top_bar_groups(self):
        """The top bar's height and shade, one set between the two modes.

        They are not per-mode settings and a widget has one parent, so unlike
        each studio's own rows these move to whichever mode is showing
        (_place_top_bar_groups). Frosted and Performance alike have a bar.
        """
        # Pixels rather than a percentage: the bar's height is a length people
        # compare against the one GNOME draws, and the reset button is that
        # comparison made in one click.
        self._panel_height_group = Adw.PreferencesGroup()
        self._panel_height_scale = self._percent_scale(
            PANEL_HEIGHT_MIN, PANEL_HEIGHT_MAX, PANEL_HEIGHT_MARKS, 4, 0,
            self._applied.panel_height, step=1)
        self._panel_height_scale.connect("value-changed",
                                         self._on_panel_height_changed)
        reset = Gtk.Button(icon_name="edit-undo-symbolic",
                           valign=Gtk.Align.CENTER,
                           tooltip_text="GNOME's own height (%d px)"
                                        % PANEL_HEIGHT_GNOME)
        reset.add_css_class("flat")
        reset.connect("clicked", lambda _b: self._panel_height_scale.set_value(
            PANEL_HEIGHT_GNOME))
        self._panel_height_reset = reset
        self._panel_height_group.add(self._slider_row(
            "Height", "Theme %d px, GNOME %d px"
            % (PANEL_HEIGHT_THEME, PANEL_HEIGHT_GNOME),
            self._panel_height_scale, reset))
        self._sync_panel_height()

        # One bar, kept in a registry of one so it goes through the same
        # percent group as the brightness and ground bars.
        self._maximized_panel_scales = {}
        self._maximized_panel_group = self._build_percent_group(
            "panel", "Shade",
            "Darkens the bar while a window is maximized.",
            "Brightness over a maximized window",
            "0% is black, 100% is clear",
            MAXIMIZED_PANEL_BRIGHTNESS_MIN, MAXIMIZED_PANEL_BRIGHTNESS_MAX,
            MAXIMIZED_PANEL_BRIGHTNESS_MARKS, 10, 4,
            self._applied.maximized_panel_brightness,
            self._maximized_panel_scales)
        self._build_osd_group()

    def _build_osd_group(self):
        """The volume popup opacity and tint settings group."""
        self._osd_group = Adw.PreferencesGroup(title="Volume popup")
        frosted = self._applied.modes["frosted"]
        self._osd_opacity_scale = self._make_osd_opacity_scale(frosted["osd_opacity"])
        reset_opacity = Gtk.Button(icon_name="edit-undo-symbolic",
                                   valign=Gtk.Align.CENTER,
                                   tooltip_text="Default opacity (60%)")
        reset_opacity.add_css_class("flat")
        reset_opacity.connect("clicked", lambda _b: self._osd_opacity_scale.set_value(60))
        self._osd_opacity_reset = reset_opacity
        self._osd_opacity_row = self._slider_row(
            "Opacity", "Volume and brightness popup background opacity",
            self._osd_opacity_scale, reset_opacity)
        self._osd_group.add(self._osd_opacity_row)

        self._osd_tint = frosted["osd_tint"]
        self._osd_tint_row = Adw.ActionRow(
            title="Tint",
            # #000000 is "none picked" to apply_osd_background.
            subtitle="Background tint colour. Reset gives the top bar tab your "
                     "accent colour")
        self._osd_tint_swatch = Swatch(self._osd_tint, size=20, radius=5)
        self._osd_tint_label = Gtk.Label(label=self._osd_tint)
        self._osd_tint_label.add_css_class("monospace")
        self._osd_tint_label.add_css_class("dim-label")
        colour_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        colour_box.append(self._osd_tint_swatch)
        colour_box.append(self._osd_tint_label)
        colour_button = Gtk.Button(child=colour_box, valign=Gtk.Align.CENTER,
                                   tooltip_text="Choose a colour")
        colour_button.connect("clicked", self._on_osd_tint_button)
        self._osd_tint_button = colour_button
        self._osd_tint_row.add_suffix(colour_button)
        reset_tint = Gtk.Button(label="Reset", valign=Gtk.Align.CENTER)
        reset_tint.add_css_class("flat")
        reset_tint.connect("clicked", self._on_osd_tint_reset)
        self._osd_tint_reset = reset_tint
        self._osd_tint_row.add_suffix(reset_tint)
        self._osd_group.add(self._osd_tint_row)

    def _place_top_bar_groups(self, mode):
        for target, group in (("panel", self._panel_height_group),
                              ("maximized", self._maximized_panel_group),
                              ("shell", self._osd_group)):
            parent = group.get_parent()
            if parent is not None:
                parent.remove(group)
            self._studios[mode].add_settings(target, group)

    # adaptive-performance/reason, as tools/aura_glass_adaptive.py writes it.
    ADAPTIVE_REASONS = {"performance": "chosen in the profile",
                        "battery": "on battery",
                        "gpu": "the GPU is busy",
                        "game": "a fullscreen game is running"}

    # What the header's button and subtitle read.
    # glass-mode is the mode; the rest is the adaptive overlay the worker lays
    # over frosted. shell-80-solid.css is watched for the timing alone: it
    # lands with a transition, and the icon should move when it does.
    _MODE_FILES = ("glass-mode", "adaptive-profile", "shell-80-solid.css")

    def _watch_mode_files(self):
        """Keep the header on what the desktop is wearing, however it changed."""
        # Its own monitors rather than the System page's: that one filters to
        # stamp files, and this status is the only reader of these. The overlay
        # lives in a subdirectory, which a directory monitor does not descend
        # into, so it gets a second one.
        self._mode_watch_timer = 0
        self._mode_monitors = []
        for path in (CONF_DIR, os.path.join(CONF_DIR, "adaptive-performance")):
            monitor = Gio.File.new_for_path(path).monitor_directory(
                Gio.FileMonitorFlags.NONE, None)
            monitor.connect("changed", self._on_mode_file_changed)
            self._mode_monitors.append(monitor)

    def _adaptive_state(self):
        """(active, reason), read where the worker writes them and with the
        worker's own default (recorded_active)."""
        active = read_memo("adaptive-performance/active") == "1"
        reason = read_memo("adaptive-performance/reason") or "normal"
        return active, reason

    def _mode_summary(self):
        """One line for the header subtitle."""
        mode = self._mode_title(self._applied.glass_mode)
        active, _reason = self._adaptive_state()
        if self._applied.glass_mode == "frosted" and active:
            return "%s · Performance overlay" % mode
        return mode

    def _on_mode_button(self, _button):
        applied = self._applied.glass_mode
        self._switch_mode(next(m for m in GLASS_MODES if m != applied))

    def _sync_mode_icon(self):
        """The header's button: one icon per state, and the tooltip says which."""
        applied = self._applied.glass_mode
        active, reason = self._adaptive_state()
        if applied == "performance":
            icon = "power-profile-performance-symbolic"
            detail = "no blur, solid surfaces"
        elif active:
            icon = "power-profile-balanced-symbolic"
            detail = "blur paused, %s" % self.ADAPTIVE_REASONS.get(reason, reason)
        else:
            icon = "weather-fog-symbolic"
            detail = "blur behind the shell and apps"
        other = next(m for m in GLASS_MODES if m != applied)
        self._mode_button.set_icon_name(icon)
        self._mode_button.set_tooltip_text(
            "%s: %s. Click to switch to %s."
            % (self._mode_title(applied), detail, self._mode_title(other)))
        self._mode_button.set_sensitive(self._repo is not None)

    def _sync_mode_status(self):
        if hasattr(self, "_window_title"):
            self._window_title.set_subtitle(self._mode_summary())
            self._sync_mode_icon()

    def _switch_mode(self, mode):
        """Apply a mode in one click: show its page, then Apply.

        Through the ordinary Apply, so flags_against sends --glass-mode and
        install.sh is still the only thing that resolves it. Edits already
        pending elsewhere in the window ride along, as they would on Apply.
        """
        if self._running:
            self._toasts.add_toast(Adw.Toast(
                title="Already applying something — try again in a moment"))
            self._sync_mode_status()
            return
        if self._glass_mode() != mode:
            self._mode_stack.set_visible_child_name(mode)
        self._on_apply(None)

    def _on_mode_file_changed(self, _monitor, file, _other, _event):
        parent = file.get_parent()
        in_overlay = (parent is not None
                      and parent.get_basename() == "adaptive-performance")
        if not in_overlay and file.get_basename() not in self._MODE_FILES:
            return
        # Debounced like the System page's watch: a transition writes the
        # sheet, the memo and the overlay state one after another.
        if self._mode_watch_timer:
            GLib.source_remove(self._mode_watch_timer)
        self._mode_watch_timer = GLib.timeout_add(500, self._on_mode_settled)

    def _on_mode_settled(self):
        self._mode_watch_timer = 0
        self._sync_mode_status()
        self._sync_adaptive_profile_row()
        self._follow_outside_mode_change()
        return False

    def _follow_outside_mode_change(self):
        """Move the window onto a glass mode changed from outside it.

        An Apply of this window's own lands on _reload when it finishes, so a
        run in flight is left to that. A pending edit or a live preview is not
        thrown away for it, for _sync_app_blur_memos's reason: a toast instead.
        """
        mode = read_memo("glass-mode", "")
        if self._running or mode not in GLASS_MODES \
                or mode == self._applied.glass_mode:
            return
        if self._preview_active \
                or self._current().flags_against(self._applied):
            self._toasts.add_toast(Adw.Toast(
                title="The glass mode changed to %s outside this window — "
                      "apply or revert the pending edits to follow it"
                      % self._mode_title(mode)))
            return
        self._reload()
        self._mark_dirty()

    def _mode_tab(self, mode, page):
        """A mode's page, with the banner that speaks when this is not the
        mode the desktop is actually wearing.

        Not revealed by default: the common case is opening the page that is
        already applied, and a banner reading "In use" at every visit is the
        same noise the badge this replaces was — the alternative considered
        and rejected was Adw.ViewStackPage's needs-attention dot, which means
        "there is news here" everywhere else a GNOME app puts one, and an
        unlabelled mark is the wrong tool for the one thing on this page that
        is easy to get wrong.
        """
        banner = Adw.Banner(revealed=False, button_label="Switch now")
        banner.connect("button-clicked", lambda _b: self._switch_mode(mode))
        self._mode_banners[mode] = banner
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        box.append(banner)
        box.append(page)
        return box

    def _glass_mode(self):
        """The mode the page is showing, which is the mode being asked for."""
        return self._mode_stack.get_visible_child_name()

    def _mode_title(self, mode):
        """A mode's name, read back off the stack page that carries it.

        Off the page rather than out of a second list beside GLASS_MODES: a copy
        of these words here is a copy that can disagree with the page's own.
        """
        return self._mode_stack.get_page(
            self._mode_stack.get_child_by_name(mode)).get_title()

    def _sync_mode_banner(self):
        """Reveal the banner on every page that is not the mode installed.

        A property of each page against self._applied, not of which page is
        currently showing — so this sets both banners at once and does
        not need to run again on a plain switch. Called anyway from
        _on_mode_switched, harmlessly, for the same reason the opacity readout
        stays outside the loading guard: whatever moved the applied mode
        should not have to remember to call this too.
        """
        applied = self._applied.glass_mode
        for mode, banner in self._mode_banners.items():
            if mode == applied:
                banner.set_revealed(False)
                continue
            # The applied mode by name, rather than a bare "not this one": on
            # this page is exactly when "so which one am I in?" gets asked.
            banner.set_title("%s is in use — switch now, or Apply with "
                             "your other edits" % self._mode_title(applied))
            banner.set_revealed(True)

    def _on_mode_switched(self, _stack, _param):
        # Outside the loading guard for the reason the opacity readout is: the
        # banners have to follow the applied mode even when _reload was what
        # moved it.
        self._sync_mode_banner()
        # Its surface has just left the page, and picks would land out of sight.
        if self._tint_picker is not None:
            self._tint_picker.close_picker()
        if getattr(self, "_osd_tint_picker", None) is not None:
            self._osd_tint_picker.close()
        self._place_top_bar_groups(self._glass_mode())
        if self._loading:
            return
        # Which list the blur consults is a property of the mode, so the
        # badge and the banner on the Per-app blur page move with the tab.
        self._rebuild_app_list()
        self._mark_dirty()

    # ---- frosted ----------------------------------------------------------

    def _build_frosted_page(self):
        """Blur behind everything, which is the mode the theme is written for.

        Seeded from this mode's own drawer rather than from the live top-level
        memos. The tab exists whichever mode is installed, and a machine running
        Performance still has a frosted drawer on disk — seed_glass_mode wrote
        it — holding what Apply would install if this tab were chosen. Reading
        the top-level memos instead would show a machine in Performance its
        own forced zeroes under a Frosted heading.

        Everything here is about how a surface looks, so everything here is
        behind that surface's chip in the studio. Which apps the blur reaches
        is the Per-app blur page's, and smooth animations the Animations
        page's: they made this page a long scroll, and neither is what brings
        anyone here.
        """
        frosted = self._applied.modes["frosted"]
        page = GlassColumn()

        page.add(self._build_studio_group("frosted"))
        studio = self._studios["frosted"]

        # The three main sliders, one row each. Every surface follows them
        # unless its own chip gives it a value of its own.
        glass = Adw.PreferencesGroup(
            title="All surfaces",
            description="Sets windows, popups and notifications together.")

        strength = self._percent_scale(
            BLUR_STRENGTH_MIN, BLUR_STRENGTH_MAX, BLUR_STRENGTH_MARKS, 25,
            BLUR_STRENGTH_SNAP, frosted["blur_strength"])
        strength.connect("value-changed", self._on_main_changed)
        self._strength_scales["frosted"] = strength
        glass.add(self._slider_row(
            "Blur amount", "Higher is softer and uses more GPU", strength))

        brightness = self._percent_scale(
            BLUR_BRIGHTNESS_MIN, BLUR_BRIGHTNESS_MAX, BLUR_BRIGHTNESS_MARKS, 10,
            BLUR_BRIGHTNESS_SNAP, frosted["blur_brightness"])
        brightness.connect("value-changed", self._on_main_changed)
        self._glass_brightness_scale = brightness
        glass.add(self._slider_row(
            "Brightness", "Lower is darker", brightness))

        # Opaque windows are stored as a flat "0" and show as 100%: the bar's
        # top is what that looks like, and _current keeps the "0" until the
        # bar is moved. The switch that used to sit above this said the same
        # thing twice.
        self._transparency_scale = self._opacity_scale(
            100 if frosted["transparency"] == "0"
            else level_to_percent(frosted["transparency"]))
        self._transparency_scale.connect("value-changed", self._on_main_changed)
        glass.add(self._slider_row("Opacity", OPACITY_SUBTITLE,
                                   self._transparency_scale))
        studio.add_settings("all", glass)

        style = Adw.PreferencesGroup(
            title="Glass style")
        self._glass_style_row = self._combo(
            "Style", "", GLASS_STYLES, self._applied.glass_style,
            "glass_style")
        style.add(self._glass_style_row)
        studio.add_settings("all", style)

        self._build_surface_settings(frosted, studio)

        # Last on the page rather than first: the cost is worth knowing, but
        # not the reason anyone opened this tab.
        page.add(tip_card(
            "<b>Blur uses the most GPU and battery.</b> If things feel slow, "
            "set <b>Blur behind windows</b> to GTK apps only, or switch to "
            "Performance."))

        return self._mode_tab("frosted", page)

    def _build_surface_settings(self, frosted, studio):
        """Each surface's own settings, under its chip.

        A surface follows the main sliders until one of its own bars is moved;
        from then on it keeps that value whatever the main slider does, and a
        reset button hands it back. That is the whole of the model, and it is
        install.sh's: an override is a number, following is "main".
        """
        # (sid, kind) -> row, for _current, _reload and the main sliders.
        self._surface_rows = {}
        # The chip each surface's bars sit under. The top bar has none of its
        # own: it shares the lock screen's blur (BLUR_SURFACES says why).
        chips = {"window": ("app", "Blur"), "popup": ("shell", "Blur"),
                 "lockscreen": ("panel", "Blur"),
                 "maximized": ("app", "Maximized windows")}

        # What reaches a window, above its bars. One dropdown, not the two
        # switches this was: the three answers are the ones both wizards
        # already offer, and a second switch that only meant anything while the
        # first was on read as two settings when it was one.
        reach = Adw.PreferencesGroup(title="Behind windows")
        self._window_blur_row = self._combo(
            "Blur behind windows", "", WINDOW_BLUR_CHOICES,
            frosted.get("scope", "all"), "scope")
        reach.add(self._window_blur_row)
        self._liquid_windows_row = Adw.SwitchRow(
            title="Glass style behind app windows",
            subtitle="Windows blur only the wallpaper. Lighter on the GPU",
            active=self._applied.liquid_windows)
        self._liquid_windows_row.connect("notify::active", self._on_changed,
                                         "liquid_windows")
        reach.add(self._liquid_windows_row)
        self._fullscreen_blur_row = Adw.SwitchRow(
            title="Blur fullscreen windows",
            subtitle="Off makes fullscreen apps solid",
            active=self._applied.fullscreen_blur)
        self._fullscreen_blur_row.connect("notify::active", self._on_changed,
                                          "fullscreen_blur")
        reach.add(self._fullscreen_blur_row)
        self._maximized_blur_row = Adw.SwitchRow(
            title="Static blur on maximized windows",
            subtitle="Blurs only the wallpaper, with its own settings. "
                     "Lighter on the GPU. Off follows other windows",
            active=self._applied.maximized_blur == "static")
        self._maximized_blur_row.connect("notify::active", self._on_changed,
                                         "maximized_blur")
        reach.add(self._maximized_blur_row)
        studio.add_settings("app", reach)

        shell = Adw.PreferencesGroup()
        self._popup_row = Adw.SwitchRow(
            title="Blur behind menus, notifications and the top bar",
            subtitle=POPUP_BLUR_SUBTITLE,
            active=frosted["popup_blur"])
        self._popup_row.connect("notify::active", self._on_changed, "popup_blur")
        shell.add(self._popup_row)
        studio.add_settings("shell", shell)

        for sid, _title, _subtitle in BLUR_SURFACES:
            chip, title = chips[sid]
            section = SurfaceBlurGroup(sid, title)
            self._surface_rows[(sid, "strength")] = self._surface_row(
                section, sid, "strength", "Blur amount",
                BLUR_STRENGTH_MIN, BLUR_STRENGTH_MAX, BLUR_STRENGTH_MARKS, 25,
                BLUR_STRENGTH_SNAP, frosted["surface_strength"][sid])
            # 0 allows fully black static blur, 100 tuned look
            bmarks = [(0, "black"), (100, "tuned")] if sid == "maximized" else BLUR_BRIGHTNESS_MARKS
            self._surface_rows[(sid, "brightness")] = self._surface_row(
                section, sid, "brightness", "Brightness",
                surface_brightness_min(sid), BLUR_BRIGHTNESS_MAX,
                bmarks, 10, BLUR_BRIGHTNESS_SNAP,
                frosted["surface_brightness"][sid], step=5)
            # One opacity for popups and banners together; the windows' own is
            # the main Opacity bar, and the top bar and lock screen paint
            # their own grounds.
            if sid == "popup":
                self._surface_rows[(sid, "opacity")] = self._surface_row(
                    section, sid, "opacity", "Opacity",
                    POPUP_OPACITY_MIN, POPUP_OPACITY_MAX, TRANSPARENCY_MARKS, 5,
                    TRANSPARENCY_SNAP, frosted["popup_opacity"], step=1)
            if sid == "maximized":
                # 0 shows the desktop through, 100 the whole static blur. Fives like the bars above it.
                scale = self._percent_scale(
                    0, 100, [(0, "clear"), (100, "whole")], 10,
                    BLUR_BRIGHTNESS_SNAP, frosted["maximized_opacity"], step=5)
                self._maximized_opacity_scale = scale
                scale.connect("value-changed", self._on_percent_changed)
                row = self._slider_row(
                    "Opacity",
                    "How much of the static blur shows. Lower lets the desktop behind it through",
                    scale)
                section.add(row)
            studio.add_settings(chip, section)
            self._sync_surface_summary(section)
            if sid == "maximized":
                self._maximized_section = section

        # The dock's pipeline is not one of BLUR_SURFACES, so there is no bar to
        # put here. Said rather than left blank.
        studio.add_note("dock", "The dock's blur has no setting of its own. "
                                "Glass style, under Everything, changes it.")

    def _percent_scale(self, low, high, marks, page, snap, value, step=5):
        """A bar over whole percentages, with its readout kept on its side.

        Fives by default, not points: five percent is about the smallest step
        that shows up on a screen, and four either side of a mark is the widest
        snap radius that leaves the stop next to it reachable.
        """
        scale = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL,
                                         low, high, step)
        scale.set_hexpand(True)
        scale.set_draw_value(False)
        for at, label in marks:
            scale.add_mark(at, Gtk.PositionType.BOTTOM, label)
        tame_scale(scale, marks, step, page, snap)
        scale._readout = Gtk.Label(valign=Gtk.Align.CENTER)
        scale._readout.add_css_class("numeric")
        scale._readout.add_css_class("dim-label")
        scale.set_value(value)
        self._sync_percent_value(scale)
        return scale

    def _slider_row(self, title, subtitle, scale, reset=None):
        """A title, its readout and a bar, as one row.

        One row rather than a row and a bar in a group of their own: an
        Adw.PreferencesGroup puts every non-row child after its whole list
        box, so the three main bars could not share a group any other way, and
        an expander row only takes rows.
        """
        row = Adw.PreferencesRow(activatable=False, focusable=False)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4,
                      margin_top=8, margin_bottom=8, margin_start=12,
                      margin_end=12)
        head = Gtk.Box(spacing=8)
        words = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, hexpand=True,
                        valign=Gtk.Align.CENTER)
        words.append(Gtk.Label(label=title, xalign=0))
        row._subtitle = Gtk.Label(label=subtitle, xalign=0, wrap=True)
        row._subtitle.add_css_class("dim-label")
        row._subtitle.add_css_class("caption")
        words.append(row._subtitle)
        head.append(words)
        if reset is not None:
            head.append(reset)
        head.append(scale._readout)
        box.append(head)
        box.append(scale)
        row.set_child(box)
        row._scale = scale
        return row

    def _surface_row(self, expander, sid, kind, title, low, high, marks, page,
                     snap, value, step=5):
        """One surface's own bar, following its main slider or not."""
        reset = Gtk.Button(icon_name="edit-undo-symbolic",
                           valign=Gtk.Align.CENTER,
                           tooltip_text="Follow %s again"
                                        % self._followed_name(sid))
        reset.add_css_class("flat")
        scale = self._percent_scale(low, high, marks, page, snap,
                                    self._followed_value(sid, kind)
                                    if value == "main" else value, step)
        row = self._slider_row(title, "", scale, reset)
        row._follows = value == "main"
        row._expander = expander
        row._sid = sid
        row._kind = kind
        row._reset = reset
        scale.connect("value-changed", self._on_surface_changed, row)
        reset.connect("clicked", self._on_surface_reset, row)
        expander.add_row(row)
        self._sync_surface_row(row)
        return row

    def _main_value(self, kind):
        """What a following surface of this kind shows: its main bar's value."""
        scale = {"strength": self._strength_scales.get("frosted"),
                 "brightness": getattr(self, "_glass_brightness_scale", None),
                 "opacity": getattr(self, "_transparency_scale", None)}[kind]
        return round(scale.get_value())

    def _followed_name(self, sid):
        """What a following surface follows, in the bars' own words."""
        followed = SURFACE_FOLLOWS.get(sid)
        return (dict((s, t) for s, t, _sub in BLUR_SURFACES)[followed]
                if followed else "Everything")

    def _followed_value(self, sid, kind):
        """What a following surface shows: the bar it follows."""
        followed = SURFACE_FOLLOWS.get(sid)
        if followed:
            return round(self._surface_rows[(followed, kind)]._scale.get_value())
        return self._main_value(kind)

    def _sync_surface_row(self, row):
        name = self._followed_name(row._sid)
        row._reset.set_visible(not row._follows)
        row._subtitle.set_label("Follows %s" % name if row._follows
                                else "Set apart from %s" % name)

    def _sync_surface_summary(self, expander):
        custom = [row._scale for (sid, _k), row in self._surface_rows.items()
                  if sid == expander._sid and not row._follows]
        expander.set_subtitle(
            "Set apart from %s" % self._followed_name(expander._sid) if custom else
            dict((s, sub) for s, _t, sub in BLUR_SURFACES)[expander._sid])

    def _on_main_changed(self, scale):
        """A main bar moved: every surface still following it moves too.

        The opacity bar has _on_scale_changed beside this for its readout and
        the dirty mark, as it does on the Performance tab, so only the other
        two get theirs here.
        """
        kind = ("strength" if scale is self._strength_scales.get("frosted")
                else "brightness" if scale is
                getattr(self, "_glass_brightness_scale", None) else "opacity")
        loading, self._loading = self._loading, True
        for (sid, k), row in getattr(self, "_surface_rows", {}).items():
            if k == kind and row._follows and sid not in SURFACE_FOLLOWS:
                row._scale.set_value(round(scale.get_value()))
        self._loading = loading
        if kind == "opacity":
            return
        self._sync_percent_value(scale)
        if not self._loading:
            self._mark_dirty()

    def _on_surface_changed(self, scale, row):
        self._sync_percent_value(scale)
        # A surface following this one moves with it, under the same rule as
        # one following a main bar.
        loading, self._loading = self._loading, True
        for (sid, kind), other in self._surface_rows.items():
            if (SURFACE_FOLLOWS.get(sid) == row._sid and kind == row._kind
                    and other._follows):
                other._scale.set_value(round(scale.get_value()))
        self._loading = loading
        if self._loading:
            return
        if row._follows:
            row._follows = False
            self._sync_surface_row(row)
            self._sync_surface_summary(row._expander)
        self._mark_dirty()

    def _on_surface_reset(self, _button, row):
        row._follows = True
        self._loading = True
        row._scale.set_value(self._followed_value(row._sid, row._kind))
        self._loading = False
        self._sync_surface_row(row)
        self._sync_surface_summary(row._expander)
        self._mark_dirty()

    def _surface_value(self, sid, kind):
        """A surface's answer for _current: "main", or its own percentage."""
        row = self._surface_rows[(sid, kind)]
        return "main" if row._follows else int(round(row._scale.get_value()))

    def _load_surface_row(self, row, value):
        """Put a surface back to a value read off the disk (_reload)."""
        row._follows = value == "main"
        row._scale.set_value(self._followed_value(row._sid, row._kind)
                             if row._follows else value)
        self._sync_surface_row(row)
        self._sync_surface_summary(row._expander)

    # ---- animations -------------------------------------------------------

    def _build_animations_page(self):
        """How fast windows, banners and menus move, and how smoothly.

        Three bars rather than one: a window's open and close is the shell's
        longest animation and a menu's its shortest, so one speed for all is
        either a sluggish menu or a window that snaps. Each is a percentage of
        GNOME's own pace, read live by the helper extension, so Apply lands
        without a reload or a logout. Not previewable: aura-glass-preview
        never writes a memo, and a memo is all these are.
        """
        page = Adw.PreferencesPage()
        # Not a look, a trade: VRAM and a few ms of latency for animations
        # that start without a dropped frame. See apply_smooth_animations for
        # both halves and what each costs.
        motion = Adw.PreferencesGroup(title="Smoothness")
        self._smooth_animations_row = Adw.SwitchRow(
            title="Smooth animations",
            subtitle="No stutter on menus and notifications. Uses a lot of "
                     "video memory, so use Performance for games. Full effect "
                     "after next login",
            active=self._applied.smooth_animations)
        self._smooth_animations_row.connect("notify::active", self._on_changed,
                                            "smooth_animations")
        motion.add(self._smooth_animations_row)
        page.add(motion)
        for kind, title, description in (
                ("window", "Windows",
                 "Open, close, minimize and maximize."),
                ("notification", "Notifications",
                 "Banners sliding in and out."),
                ("menu", "Menus",
                 "Top bar menus, Quick Settings and right-click menus.")):
            page.add(self._build_percent_group(
                kind, title, description, "Speed",
                "GNOME's default is %d ms"
                % ANIMATION_BASE_MS[kind],
                ANIMATION_SPEED_MIN, ANIMATION_SPEED_MAX,
                ANIMATION_SPEED_MARKS, 25, 4,
                self._applied.animation_speed[kind], self._speed_scales,
                ANIMATION_BASE_MS[kind]))

        return page

    def _opacity_scale(self, percent):
        """One opacity bar, with the label that reports it kept on its side.

        Two tabs have one of these and neither can borrow the other's, so the
        readout travels with the bar rather than on an attribute of the window:
        the handler is handed the bar that moved, and that is the only way it
        knows which of the two labels to write.
        """
        scale = Gtk.Scale.new_with_range(
            Gtk.Orientation.HORIZONTAL, TRANSPARENCY_MIN, TRANSPARENCY_MAX, 1)
        scale.set_hexpand(True)
        scale.set_draw_value(False)
        for at, label in TRANSPARENCY_MARKS:
            scale.add_mark(at, Gtk.PositionType.BOTTOM, label)
        # A point either side of a mark, on a bar 30 points wide: wide enough
        # that a drag aimed at balanced lands on it, narrow enough that 92 and
        # 93 are still somewhere a drag can stop. Every whole point is a stop
        # here — 30 of them across the bar is already few enough to aim at.
        tame_scale(scale, TRANSPARENCY_MARKS, 1, 5, TRANSPARENCY_SNAP)

        # Percent, not the 0-255 actor opacity install.sh also understands: the
        # window is what the user is looking at, and 90% opaque is a thing you
        # can picture in a way that 230 is not.
        scale._readout = Gtk.Label(valign=Gtk.Align.CENTER)
        scale._readout.add_css_class("numeric")
        scale._readout.add_css_class("dim-label")

        scale.set_value(percent)
        self._sync_transparency_value(scale)
        scale.connect("value-changed", self._on_scale_changed)
        return scale

    def _make_osd_opacity_scale(self, percent):
        """One opacity bar for the volume popup."""
        scale = Gtk.Scale.new_with_range(
            Gtk.Orientation.HORIZONTAL, OSD_OPACITY_MIN, OSD_OPACITY_MAX, 1)
        scale.set_hexpand(True)
        scale.set_draw_value(False)
        for at, label in OSD_OPACITY_MARKS:
            scale.add_mark(at, Gtk.PositionType.BOTTOM, label)
        tame_scale(scale, OSD_OPACITY_MARKS, 1, 5, OSD_OPACITY_SNAP)

        scale._readout = Gtk.Label(valign=Gtk.Align.CENTER)
        scale._readout.add_css_class("numeric")
        scale._readout.add_css_class("dim-label")

        scale.set_value(percent)
        self._sync_transparency_value(scale)
        scale.connect("value-changed", self._on_scale_changed)
        return scale

    # ---- performance ------------------------------------------------------

    def _build_performance_page(self):
        """Blur shaders disabled for maximum responsiveness.

        Keeps full Aura Glass shape language, geometry, corner radii, and styling,
        with customizable tints and adjustable opacity for windows, popups and menus.
        """
        performance = self._applied.modes["performance"]
        page = GlassColumn()

        page.add(self._build_studio_group("performance"))
        studio = self._studios["performance"]

        group = Adw.PreferencesGroup(
            title="Transparency")

        self._p_transparency_scale = self._opacity_scale(
            level_to_percent(performance["transparency"]))

        row = Adw.ActionRow(
            title="Windows, popups and menus opacity")
        row.add_suffix(self._p_transparency_scale._readout)
        group.add(row)

        bar = Gtk.Box(margin_start=12, margin_end=12, margin_top=4,
                      margin_bottom=4)
        bar.append(self._p_transparency_scale)
        group.add(bar)
        studio.add_settings("all", group)
        for target in ("app", "shell", "dock"):
            studio.add_note(target, "No blur in Performance, so only its "
                                    "colour to set here.")

        page.add(tip_card(
            "<b>The fastest mode.</b> No blur, so no GPU cost. Corners, "
            "accent and tints stay."))

        return self._mode_tab("performance", page)

    # ---- the tint ---------------------------------------------------------

    def _build_studio_group(self, mode):
        """The studio: each part of the desktop, starting with its colour.

        Separate colours rather than one, because they are different mechanisms
        and pretending otherwise would be a lie the first time one of them
        could not do what the other did. A translucent app window has a single
        tint the whole sheet mixes toward; the shell has eight separately tuned
        grounds and gets the hue and saturation applied to each of them with
        their own lightness kept; the dock and the top bar wear exactly the
        colour picked. GlassStudio's Everything is for the common case, which is
        wanting one colour everywhere.

        One editor per mode, and one set of colours per mode with it. Sharing a
        single editor between two pages is not on offer — a widget has one
        parent — and sharing the colours would be wrong anyway: the two modes
        seed different blacks, the drawer on disk keeps them apart, and a tint
        picked for a blurred window is not the one picked for a bare wallpaper.
        """
        drawer = self._applied.modes[mode]
        tints = self._tints.setdefault(mode, {
            "app": drawer["app_tint"],
            "shell": drawer["shell_tint"],
            "dock": drawer["dock_tint"],
            "panel": drawer["panel_tint"],
            "maximized": drawer["maximized_panel_tint"],
        })
        group = Adw.PreferencesGroup(
            title="Surfaces",
            description="Click a part of the desktop to set its colour, blur "
                        "and more.")
        self._studios[mode] = GlassStudio(
            tints, mode == "performance", self._on_tint_changed,
            self._on_tint_picker_opened)
        self._studios[mode].set_look(
            self._window_opacity(drawer["transparency"]),
            self._applied.panel_height,
            self._applied.maximized_panel_brightness)
        group.add(self._studios[mode])
        return group

    @staticmethod
    def _window_opacity(transparency):
        """A level memo as an alpha: "0" is opaque windows, not clear ones."""
        return 1.0 if transparency == "0" else float(transparency)

    def _on_tint_changed(self):
        if not self._loading:
            # A colour is one deliberate click, with none of a slider's reason to
            # wait and see whether it is still moving.
            self._preview_now = True
            self._mark_dirty()

    def _on_tint_picker_opened(self, editor):
        """A colour button was pressed: close the other mode's palette."""
        # One palette at a time. Live preview repaints the real desktop as
        # this one moves, which is judgment enough without a second window.
        if self._tint_picker is not None and self._tint_picker is not editor:
            self._tint_picker.close_picker()
        self._tint_picker = editor
        if getattr(self, "_osd_tint_picker", None) is not None:
            self._osd_tint_picker.close()

    def _on_osd_tint_button(self, _button):
        if getattr(self, "_osd_tint_picker", None) is None:
            self._osd_tint_picker = open_over(
                TintPickerWindow("Volume popup colour",
                                 self._osd_tint,
                                 self._on_osd_tint_picked, "shell",
                                 self._studios["frosted"]._glass_look()),
                self.get_root(), modal=False)
            self._osd_tint_picker.connect("close-request",
                                          self._on_osd_tint_picker_closed)
        else:
            self._osd_tint_picker.present()
        if self._tint_picker is not None:
            self._tint_picker.close_picker()

    def _on_osd_tint_picker_closed(self, _window):
        self._osd_tint_picker = None
        return False

    def _on_osd_tint_picked(self, colour):
        self._set_osd_tint(colour)
        if not self._loading:
            self._mark_dirty()

    def _on_osd_tint_reset(self, _button):
        self._set_osd_tint("#000000")
        if not self._loading:
            self._mark_dirty()

    def _set_osd_tint(self, colour):
        self._osd_tint = colour
        if hasattr(self, "_osd_tint_swatch"):
            self._osd_tint_swatch.set_colour(colour)
        if hasattr(self, "_osd_tint_label"):
            self._osd_tint_label.set_label(colour)
        if getattr(self, "_osd_tint_picker", None) is not None:
            self._osd_tint_picker.palette.select(colour)

    # ---- how far the blur reaches -----------------------------------------

    # The two knobs beside the amount, each in a group of its own rather than
    # sharing one with it. Adw.PreferencesGroup puts every non-row child after
    # its whole list box, so three bars in one group would stack under all three
    # rows at once with nothing saying which belonged to which — the same
    # constraint the amount's own group is built around.
    def _build_percent_group(self, mode, title, description, row_title,
                             row_subtitle, low, high, marks, page, snap,
                             value, registry, base_ms=None):
        group = Adw.PreferencesGroup(title=title, description=description)

        readout = Gtk.Label(valign=Gtk.Align.CENTER)
        readout.add_css_class("numeric")
        readout.add_css_class("dim-label")

        row = Adw.ActionRow(title=row_title, subtitle=row_subtitle)
        row.add_suffix(readout)
        group.add(row)

        scale = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL,
                                         low, high, 5)
        scale.set_hexpand(True)
        scale.set_draw_value(False)
        for at, label in marks:
            scale.add_mark(at, Gtk.PositionType.BOTTOM, label)
        # Fives and a four-wide snap, for the reason the amount's bar gives at
        # length: five percent is about the smallest step that shows up on a
        # screen, and four either side of a mark is the widest radius that
        # leaves the stop next to it reachable.
        tame_scale(scale, marks, 5, page, snap)
        scale._readout = readout
        scale._base_ms = base_ms
        scale.set_value(value)
        self._sync_percent_value(scale)
        scale.connect("value-changed", self._on_percent_changed)
        registry[mode] = scale

        bar = Gtk.Box(margin_start=12, margin_end=12, margin_top=4,
                      margin_bottom=4)
        bar.append(scale)
        group.add(bar)
        return group

    def _sync_percent_value(self, scale):
        percent = round(scale.get_value())
        if getattr(scale, "_base_ms", None):
            scale._readout.set_label(
                "%d ms" % round(scale._base_ms * 100 / percent))
        else:
            scale._readout.set_label("%d%%" % percent)

    def _on_percent_changed(self, scale):
        self._sync_percent_value(scale)
        if self._loading:
            return
        self._mark_dirty()

    # ---- extensions ---------------------------------------------------------

    EXT_TIERS = [
        ("core", "Minimal",
         "Always installed. Can be turned off, not removed."),
        ("recommended", "Core",
         "Six extras on top of Minimal. The default."),
        ("full", "Complete Experience",
         "Every other extension, on top of Core."),
    ]

    def _ext_catalogue(self):
        """The catalogue, from bin/aura-glass-ext rather than a second copy.

        The arrays and their descriptions change more often than anything else
        in this project, and a hand-maintained Python copy would be wrong within
        a release. Unlike the radius numbers, which are small, stable and have a
        checker, this is a list of other people's UUIDs.
        """
        if self._repo is None:
            return []
        script = os.path.join(self._repo, "bin", "aura-glass-ext")
        try:
            res = subprocess.run(["bash", script, "list"],
                                 capture_output=True, text=True, timeout=30)
            if res.returncode != 0:
                return []
            return json.loads(res.stdout)
        except (OSError, subprocess.SubprocessError, ValueError):
            return []

    def _build_extensions_page(self):
        page = Adw.PreferencesPage()

        actions = Adw.PreferencesGroup(
            title="Extensions",
            description="Changes apply as you click.")
        row = Adw.ActionRow(
            title="Fit a package",
            subtitle="Installs and enables everything in it")
        box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6,
                      valign=Gtk.Align.CENTER)
        for pack, label in (("recommended", "Core"),
                            ("full", "Complete Experience")):
            button = Gtk.Button(label=label)
            button.connect("clicked", self._on_ext_pack, pack)
            box.append(button)
        refresh = Gtk.Button(icon_name="view-refresh-symbolic",
                             tooltip_text="Re-read what is installed")
        refresh.add_css_class("flat")
        refresh.connect("clicked", lambda _b: self._rebuild_extensions())
        box.append(refresh)
        row.add_suffix(box)
        actions.add(row)
        page.add(actions)

        self._ext_groups = {}
        for tier, title, description in self.EXT_TIERS:
            group = Adw.PreferencesGroup(title=title, description=description)
            self._ext_groups[tier] = group
            page.add(group)

        self._ext_rows = []
        self._rebuild_extensions()
        return page

    def _rebuild_extensions(self):
        for group, row in self._ext_rows:
            group.remove(row)
        self._ext_rows = []

        catalogue = self._ext_catalogue()
        if not catalogue:
            for tier, _t, _d in self.EXT_TIERS[:1]:
                row = Adw.ActionRow(
                    title="Could not read the extension list",
                    sensitive=False)
                self._ext_groups[tier].add(row)
                self._ext_rows.append((self._ext_groups[tier], row))
            return

        for entry in catalogue:
            # There is no popup to design or name a device on while Custom OSD
            # is off.
            if entry["uuid"] == "custom-osd@neuromorph":
                active = bool(entry["installed"] and entry["enabled"])
                self._osd_device_name_row.set_sensitive(active)
                self._osd_style_row.set_sensitive(active)
                if hasattr(self, "_osd_opacity_row"):
                    self._osd_opacity_row.set_sensitive(active)
                if hasattr(self, "_osd_tint_row"):
                    self._osd_tint_row.set_sensitive(active)

            group = self._ext_groups.get(entry["tier"])
            if group is None:
                continue

            row = plain_row(Adw.SwitchRow(active=entry["enabled"]),
                            entry["description"])
            # The UUID under the description: the description is what it does,
            # the UUID is what it is, and only one of them is searchable.
            row.set_subtitle(entry["uuid"] + (
                "" if entry["installed"] else " — not installed"))
            row.set_sensitive(entry["installed"])
            row._uuid = entry["uuid"]
            row._handler = row.connect("notify::active", self._on_ext_toggled)

            if not entry["installed"]:
                button = Gtk.Button(label="Install", valign=Gtk.Align.CENTER)
                button.connect("clicked", self._on_ext_action, entry["uuid"],
                               "install")
                row.add_prefix(button)
            elif entry["tier"] != "core" and not entry["system"]:
                # The foundation stays: removing what the theme is built out of
                # from a page listing optional extras is a footgun, and turning
                # it off is already the reversible way to get the same look.
                button = Gtk.Button(icon_name="user-trash-symbolic",
                                    valign=Gtk.Align.CENTER,
                                    tooltip_text="Remove this extension")
                button.add_css_class("flat")
                button.connect("clicked", self._on_ext_action, entry["uuid"],
                               "remove")
                row.add_prefix(button)

            if entry.get("prefs"):
                button = Gtk.Button(icon_name="emblem-system-symbolic",
                                    valign=Gtk.Align.CENTER,
                                    tooltip_text="Open this extension's settings")
                button.add_css_class("flat")
                button.connect("clicked", self._on_ext_prefs, entry["uuid"])
                row.add_suffix(button)

            group.add(row)
            self._ext_rows.append((group, row))

    def _on_ext_toggled(self, row, _param):
        enabling = row.get_active()
        self._run_ext_toggle(
            "enable" if enabling else "disable", row._uuid,
            "Enabling the extension…" if enabling else "Disabling the extension…",
            "Extension enabled" if enabling else "Extension disabled")

    def _run_ext_toggle(self, action, uuid, started_message, done_message,
                        after=None):
        """enable/disable through the bottom bar, not a modal.

        _run_ext below stays modal for install, remove and fitting a pack —
        those can genuinely take a while and are asked for far less often
        than a switch gets flipped, which is the one action on this page
        that used to open a window of its own for every single click.
        """
        if self._running:
            self._toasts.add_toast(Adw.Toast(
                title="Already applying something — try again in a moment"))
            if after is not None:
                after()
            return
        if self._repo is None:
            self._toasts.add_toast(Adw.Toast(
                title="The Aura Glass folder is missing"))
            if after is not None:
                after()
            return
        argv = ["bash", os.path.join(self._repo, "bin", "aura-glass-ext"),
                action, uuid]
        self._run_started(started_message)
        log_append(self._apply_log, "$ " + " ".join(argv[1:]))

        def done(ok, message):
            # Re-read rather than assume: an extension can decline to enable
            # until the next login, and the row should say which happened.
            self._rebuild_extensions()
            if ok:
                self._run_finished(True, done_message)
            else:
                failed = "Could not %s the extension" % action
                if message:
                    failed = "%s — %s" % (failed, message)
                self._run_finished(False, failed)
                self._toasts.add_toast(Adw.Toast(title=failed))
            # Whichever way it went: the choices made alongside this one are
            # still the user's, and must not be lost to a switch that failed.
            if after is not None:
                after()

        stream_command(argv, self._run_line, done)

    def _on_ext_prefs(self, _button, uuid):
        """The extension's own settings window, opened by the shell.

        Not waited on: it is a separate window the extension owns, and
        nothing it changes is this app's to re-read.
        """
        try:
            Gio.Subprocess.new(["gnome-extensions", "prefs", uuid],
                               Gio.SubprocessFlags.NONE)
        except GLib.Error as exc:
            self._toasts.add_toast(Adw.Toast(
                title="Could not open the settings — %s" % exc.message))

    def _on_ext_action(self, _button, uuid, action):
        self._run_ext(action, uuid,
                      title="Installing" if action == "install" else "Removing")

    def _on_ext_pack(self, _button, pack):
        label = {"recommended": "Core", "full": "Complete Experience"}[pack]
        self._run_ext(pack, None, title="Fitting %s" % label)

    def _run_ext(self, action, uuid, title):
        if self._repo is None:
            self._toasts.add_toast(Adw.Toast(
                title="The Aura Glass folder is missing"))
            return
        argv = ["bash", os.path.join(self._repo, "bin", "aura-glass-ext"),
                action]
        if uuid:
            argv.append(uuid)

        def done(_ok):
            # Re-read rather than assume: an extension can install and still
            # decline to enable until the next login, and the row should say
            # which of those happened.
            self._rebuild_extensions()

        open_over(ApplyDialog(self._repo, [], done, title=title,
                              description="No password needed.",
                              argv=argv), self)

    # ---- things that need root ---------------------------------------------

    def run_in_terminal(self, command, what):
        """Run a command in a real terminal window, and do not wait for it.

        For everything that needs a password. Apply runs install.sh in-window
        and reads its output down a pipe, which works precisely because
        --settings-only never asks for anything — sudo down that pipe would
        block forever on a prompt nobody can see. So these get a terminal with a
        keyboard attached, which is also what the project already tells people
        to do rather than running sudo on their behalf.

        Not waited on: the point is that the terminal is answering prompts this
        window cannot see, so there is nothing useful to wait for. Callers
        refresh their state from disk afterwards instead.
        """
        name, build = find_terminal()
        if name is None:
            self._no_terminal_dialog(command, what)
            return False
        try:
            Gio.Subprocess.new(build(keep_open(command)),
                               Gio.SubprocessFlags.NONE)
        except GLib.Error as exc:
            self._no_terminal_dialog(command, what, exc.message)
            return False
        self._toasts.add_toast(Adw.Toast(
            title="%s is running in %s" % (what, name)))
        return True

    def _no_terminal_dialog(self, command, what, why=None):
        """No terminal to be found — hand over the command rather than fail.

        A window that quietly did nothing here would be the worst outcome, and
        running the command itself is the one thing it must not do: it would
        need the password it has no way to ask for.
        """
        dialog = AlertWindow(
            heading="Run this in a terminal",
            body=("%s needs a terminal, but none was found%s. Copy the "
                  "command and run it yourself. It will ask for your password."
                  % (what, "" if why is None else " (%s)" % why)))

        entry = Gtk.Entry(text=command, editable=False, hexpand=True)
        entry.add_css_class("monospace")
        dialog.set_extra_child(entry)

        dialog.add_response("copy", "Copy")
        dialog.add_response("close", "Close")
        dialog.set_default_response("copy")
        dialog.set_close_response("close")

        def response(_d, answer):
            if answer == "copy":
                self.get_clipboard().set(command)
                self._toasts.add_toast(Adw.Toast(title="Command copied"))

        dialog.connect("response", response)
        open_over(dialog, self)

    def _install_cmd(self, args):
        """`bash <repo>/install.sh <args>`, quoted for a shell."""
        return "bash %s %s" % (
            GLib.shell_quote(os.path.join(self._repo, "install.sh")), args)

    def _build_system_page(self):
        page = Adw.PreferencesPage()

        self._gdm_group = Adw.PreferencesGroup(
            title="Login screen",
            description="These need your password, so they open in a terminal.")
        # Watched rather than left to a Re-read button: there was never a
        # signal that a spawned terminal finished, only a signal that the
        # stamp file it eventually writes changed — and Gio.FileMonitor is
        # exactly that signal, arriving whether the terminal that wrote it is
        # still this window's business or long since closed.
        self._system_monitor = Gio.File.new_for_path(CONF_DIR).monitor_directory(
            Gio.FileMonitorFlags.NONE, None)
        self._system_monitor.connect("changed", self._on_system_dir_changed)
        self._system_watch_timer = 0
        # Set by the same handler when one of _APP_BLUR_MEMOS is what changed,
        # read by _on_system_settled once the shared debounce fires.
        self._pending_app_blur_sync = False

        self._gdm_monitors_row = Adw.ActionRow(
            title="Sync the monitor layout to the login screen",
            subtitle="Login screen uses the same monitor as your desktop")
        self._gdm_monitors_button = Gtk.Button(valign=Gtk.Align.CENTER)
        self._gdm_monitors_button.connect("clicked", self._on_gdm_monitors)
        self._gdm_monitors_row.add_suffix(self._gdm_monitors_button)
        self._gdm_group.add(self._gdm_monitors_row)

        self._gdm_row = Adw.ActionRow(title="Theme the login screen")
        # Beside Remove, not instead of it: a theme a package update reverted
        # can still be wanted gone, along with the sync service it left behind.
        self._gdm_reinstall = Gtk.Button(label="Reinstall",
                                         valign=Gtk.Align.CENTER,
                                         visible=False)
        self._gdm_reinstall.add_css_class("suggested-action")
        self._gdm_reinstall.connect("clicked", self._on_gdm_reinstall)
        self._gdm_row.add_suffix(self._gdm_reinstall)
        self._gdm_button = Gtk.Button(valign=Gtk.Align.CENTER)
        self._gdm_button.connect("clicked", self._on_gdm)
        self._gdm_row.add_suffix(self._gdm_button)
        self._gdm_group.add(self._gdm_row)
        page.add(self._gdm_group)

        install = Adw.PreferencesGroup(title="Installation")
        verify_row = Adw.ActionRow(
            title="Check installation",
            subtitle="Looks for anything missing from what you chose, in a "
                     "terminal. Changes nothing")
        self._verify_button = Gtk.Button(label="Check",
                                         valign=Gtk.Align.CENTER,
                                         sensitive=self._repo is not None)
        self._verify_button.connect("clicked", self._on_verify)
        verify_row.add_suffix(self._verify_button)
        install.add(verify_row)
        page.add(install)

        # A monitor plugged in while this window is open changes whether the
        # sync row applies.
        display = Gdk.Display.get_default()
        if display is not None:
            display.get_monitors().connect(
                "items-changed", lambda *_a: self._sync_system())

        self._sync_system()
        return page

    # The stamp files _sync_system reads. Anything else changing under
    # $CONF_DIR — a CSS sheet mid-preview, a memo Apply just wrote — is not
    # this page's business, so the monitor filters to these rather than
    # re-syncing on every unrelated write.
    _SYSTEM_STAMPS = ("gdm-monitors-synced", "gdm-installed",
                      "gdm-gresource", "gdm-look")

    # Watched on the same debounce, for a different reason: a wm_class toggled
    # from the titlebar's "Blur This App" writes these two memos directly
    # (extension.js's _writeMemo), and nothing else tells an open settings
    # window that just happened.
    _APP_BLUR_MEMOS = ("app-blur-allow", "app-blur-block")

    def _on_system_dir_changed(self, _monitor, file, _other, _event):
        name = file.get_basename()
        if name in self._APP_BLUR_MEMOS:
            self._pending_app_blur_sync = True
        elif name not in self._SYSTEM_STAMPS:
            return
        # Debounced rather than synced on the first event: a terminal command
        # can touch a stamp file and then rewrite it moments later as it
        # finishes, and re-reading between the two would show a page that
        # briefly disagrees with itself. The same is true of the two memos —
        # extension.js writes dconf and then the memo, one call after the
        # other.
        if self._system_watch_timer:
            GLib.source_remove(self._system_watch_timer)
        self._system_watch_timer = GLib.timeout_add(500, self._on_system_settled)

    def _on_system_settled(self):
        self._system_watch_timer = 0
        self._sync_system()
        if self._pending_app_blur_sync:
            self._pending_app_blur_sync = False
            self._sync_app_blur_memos()
        return False

    def _sync_app_blur_memos(self):
        """Pick up a window-menu "Blur This App" toggle made while this
        window was open.

        bin/aura-glass-preview rewrites these same two memos on every tick
        (restore_memos, in cmd_set) to put back whatever was there before the
        preview began — that is not a user edit, and re-reading it here as
        one would fight the preview for the last word. Skipped while a
        preview is live; _preview_revert and _on_preview_set_done both leave
        the memos exactly where this would otherwise have found them anyway,
        so nothing is missed by waiting.
        """
        if self._preview_active:
            return
        allow = pin_self_allow(read_memo_lines("app-blur-allow"))
        block = pin_self_block(read_memo_lines("app-blur-block"))
        if allow == self._applied.allow and block == self._applied.block:
            return

        # A pending edit already sitting in this window is not silently
        # overwritten: flags_against diffs the working lists against
        # self._applied, so updating self._applied here without updating
        # self._allow / self._block first would read as a second pending
        # edit stacked on the first rather than as the toggle it actually
        # was — and updating both would throw the working edit away instead.
        # Left alone, an Apply from here still wins in the end; it is just
        # not merged automatically.
        if self._allow != self._applied.allow or self._block != self._applied.block:
            self._toasts.add_toast(Adw.Toast(
                title="Blur This App changed a list on disk — reopen this "
                     "window to see it, so the pending edit already here "
                     "isn't lost"))
            return

        self._applied.allow = allow
        self._applied.block = block
        self._allow[:] = allow
        self._block[:] = block
        self._rebuild_app_list()
        self._mark_dirty()

    def _on_gdm_monitors(self, _button):
        synced = os.path.exists(os.path.join(CONF_DIR, "gdm-monitors-synced"))
        if synced:
            self.run_in_terminal(
                "bash %s --gdm-monitors --yes"
                % GLib.shell_quote(os.path.join(self._repo, "uninstall.sh")),
                "Removing the login screen monitor layout")
            return
        self._confirm_root(
            "Sync the monitor layout to the login screen?",
            "This copies ~/.config/monitors.xml into /etc/xdg and into GDM's "
            "own home directory, so it needs your password. A terminal will "
            "open and ask for it.",
            "Sync",
            self._install_cmd("--gdm-monitors --yes --progress-window"),
            "Syncing the monitor layout")

    def _on_gdm(self, _button):
        installed = read_memo("gdm-installed")
        if installed:
            self._confirm_root(
                "Remove the login screen theme?",
                "This puts GNOME's own login screen back. It modifies files "
                "under /usr, so it needs your password — a terminal will open "
                "and ask for it.",
                "Remove",
                "bash %s --gdm --yes"
                % GLib.shell_quote(os.path.join(self._repo, "uninstall.sh")),
                "Removing the login screen theme")
            return
        self._confirm_root(
            "Theme the login screen?",
            "This modifies system files under /usr and needs your password — a "
            "terminal will open and ask for it. The first run also clones and "
            "patches a copy of the WhiteSur theme, which takes a minute.\n\n"
            "The login screen keeps GNOME's accent colour rather than this "
            "theme's: it is compiled separately and does not read the desktop's "
            "stylesheets.",
            "Theme it",
            self._install_cmd("--gdm --yes --progress-window"),
            "Theming the login screen")

    def _on_gdm_reinstall(self, _button):
        self._confirm_root(
            "Reinstall the login screen theme?",
            "This rebuilds the theme for the GNOME Shell now installed and "
            "copies your current cursor and icons to the login screen. It "
            "modifies files under /usr, so it needs your password — a terminal "
            "will open and ask for it.",
            "Reinstall",
            self._install_cmd("--gdm --yes --progress-window"),
            "Reinstalling the login screen theme")

    def _on_verify(self, _button):
        self.run_in_terminal(self._install_cmd("--verify"),
                             "Checking the installation")

    def _confirm_root(self, heading, body, verb, command, what):
        dialog = AlertWindow(heading=heading, body=body)
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("go", verb)
        dialog.set_default_response("cancel")
        dialog.set_close_response("cancel")

        def response(_d, answer):
            if answer == "go":
                self.run_in_terminal(command, what)

        dialog.connect("response", response)
        open_over(dialog, self)

    def _sync_system(self):
        """Read the stamp files these buttons act on.

        Every one of them is "last known" rather than live. A spawned terminal
        is not waited on — the whole point is that it is answering prompts this
        window cannot see — so nothing here can know the moment one finishes.
        The rows say so rather than implying otherwise.
        """
        synced = os.path.exists(os.path.join(CONF_DIR, "gdm-monitors-synced"))
        self._gdm_monitors_button.set_label("Remove" if synced else "Sync")
        self._gdm_monitors_row.set_subtitle(
            "Synced" if synced else
            "Copies ~/.config/monitors.xml where GDM will read it, so the login "
            "screen comes up on the same monitor your session does")
        # One monitor has nothing to sync, as the wizards recommend. A sync
        # already done stays listed, so its Remove can still be reached undocked.
        display = Gdk.Display.get_default()
        self._gdm_monitors_row.set_visible(
            synced or (display is not None
                       and display.get_monitors().get_n_items() > 1))

        gdm = read_memo("gdm-installed")
        stale = gdm_theme_stale() if gdm else None
        self._gdm_button.set_label("Remove" if gdm else "Theme it")
        self._gdm_reinstall.set_visible(stale is not None)
        self._gdm_row.set_subtitle(
            stale or ("Themed" if gdm else
            "Blurs and darkens your wallpaper behind the login screen. Needs "
            "your password, and keeps GNOME's accent rather than this theme's"))

        # Without a login manager to theme, the group has nothing to offer. What
        # this project already did stays listed, so it can still be removed.
        self._gdm_group.set_visible(gdm_present() or synced or bool(gdm))

        for widget in (self._gdm_monitors_button, self._gdm_button,
                       self._gdm_reinstall):
            widget.set_sensitive(self._repo is not None)

    def _on_window_active(self, *_args):
        """Coming back from a terminal, or after a system update.

        Neither says when it finished, and a package update replacing the login
        theme writes nothing under $CONF_DIR for the monitor to see.
        """
        if not self.is_active():
            return
        self._sync_system()
        if self._deps_row.get_visible():
            self._check_deps()

    def _check_deps(self):
        """Ask install.sh's own missing_cmds, which needs no root to answer.

        The row shows only while something is missing: a full install and an
        update both already install these, so nearly always there is nothing to
        say. Asked off the main loop, since this runs as the window opens.
        """
        if self._repo is None:
            return
        script = (". %s/lib/common.sh; . %s/lib/distro.sh; "
                  "detect_distro >/dev/null 2>&1; missing_cmds"
                  % (GLib.shell_quote(self._repo), GLib.shell_quote(self._repo)))
        try:
            proc = Gio.Subprocess.new(
                ["bash", "-c", script], Gio.SubprocessFlags.STDOUT_PIPE
                | Gio.SubprocessFlags.STDERR_SILENCE)
        except GLib.Error:
            return

        def done(proc, res):
            try:
                _ok, out, _err = proc.communicate_utf8_finish(res)
            except GLib.Error:
                return
            missing = [line.strip() for line in (out or "").splitlines()
                       if line.strip()]
            self._deps_row.set_subtitle("Missing: %s" % ", ".join(missing))
            self._deps_row.set_visible(bool(missing))

        proc.communicate_utf8_async(None, None, done)

    def _on_install_deps(self, _button):
        self.run_in_terminal(self._install_cmd("--deps-only"),
                             "Installing dependencies")

    # The three scopes uninstall.sh already has, in the order it offers them.
    # Each is its own row and its own confirmation rather than a dropdown with
    # one button: the difference between them is the difference between undoing
    # the styling and deleting the packs, and a control where that difference is
    # a selection you might mis-read is the wrong control.
    UNINSTALL_SCOPES = [
        ("", "Revert the styling", "Undo",
         "Puts the stylesheets, the gsettings and the extensions' settings "
         "back. Leaves the extensions and the icon packs installed.",
         "This strips the aura-glass block out of your GTK and shell "
         "stylesheets, restores the files it backed up, resets the accent, "
         "theme, icon and pointer keys, and removes the agents it installed.\n\n"
         "The extensions and the icon packs stay."),
        ("--extensions", "Revert, and remove the extensions", "Remove",
         "Everything above, and deletes the extensions this installed along "
         "with their settings.",
         "Everything the first scope does, and deletes the sixteen extensions "
         "this installed, with their settings.\n\n"
         "Extensions your distribution packaged are left alone."),
        ("--all", "Remove everything", "Remove everything",
         "Everything above, plus the theme, the icon and pointer packs, the "
         "source cache, the login screen theme and its monitor layout.",
         "Everything the other two do, and deletes the Tahoe theme, every "
         "Colloid, Reversal and MacTahoe pack under your home directory, and "
         "the download cache. It also puts GNOME's own login screen back and "
         "undoes the monitor layout sync.\n\n"
         "This is the whole of it. There is nothing left to undo afterwards."),
    ]

    def _build_uninstall_page(self):
        page = Adw.PreferencesPage()

        group = Adw.PreferencesGroup(
            title="Uninstall",
            description="Opens in a terminal and asks for your password.")

        for flags, title, verb, subtitle, body in self.UNINSTALL_SCOPES:
            row = Adw.ActionRow(title=title, subtitle=subtitle)
            button = Gtk.Button(label=verb, valign=Gtk.Align.CENTER)
            button.add_css_class("destructive-action")
            button.connect("clicked", self._on_uninstall, flags, title, verb,
                           body)
            button.set_sensitive(self._repo is not None)
            row.add_suffix(button)
            group.add(row)
        page.add(group)
        return page

    def _on_uninstall(self, _button, flags, title, verb, body):
        dialog = AlertWindow(heading=title + "?", body=body)
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("go", verb)
        # Destructive rather than suggested, and Cancel is what Escape and the
        # default land on. Nothing on this page should be one stray Return away.
        dialog.set_response_appearance("go",
                                       Adw.ResponseAppearance.DESTRUCTIVE)
        dialog.set_default_response("cancel")
        dialog.set_close_response("cancel")

        def response(_d, answer):
            if answer != "go":
                return
            command = "bash %s %s --yes" % (
                GLib.shell_quote(os.path.join(self._repo, "uninstall.sh")),
                flags)
            self.run_in_terminal(command.replace("  ", " "), title)

        dialog.connect("response", response)
        open_over(dialog, self)

    def _build_packages_page(self):
        page = Adw.PreferencesPage()

        self._packs_mine = Adw.PreferencesGroup(
            title="Installed for you",
            description="Icon and pointer packs you can remove.")
        page.add(self._packs_mine)

        # Listed rather than hidden. Colloid and MacTahoe often arrive from the
        # distribution rather than from install.sh, and a page that showed no
        # trace of the pack currently on screen would look broken.
        #
        # Remove here goes through the package manager, never through rmtree.
        # These files are a package's, and deleting them out from under it
        # would leave the database claiming files that are gone — which is the
        # same reason uninstall.sh will not delete gnome-rounded-blur for you.
        # pkg_owner and pkg_remove_cmd in lib/distro.sh answer which package
        # and which command; the command runs in a terminal, because it is
        # root's work and a password prompt needs a keyboard.
        self._packs_system = Adw.PreferencesGroup(
            title="Installed system-wide",
            description="Installed by your system. Remove opens a terminal.")
        page.add(self._packs_system)

        self._pack_rows = []
        self._rebuild_packs()
        return page

    def _live_theme_stems(self):
        """The stems of the icon and cursor themes actually in use right now."""
        try:
            iface = Gio.Settings.new("org.gnome.desktop.interface")
            return {theme_stem(iface.get_string("icon-theme")),
                    theme_stem(iface.get_string("cursor-theme"))}
        except GLib.Error:
            return set()

    @staticmethod
    def _stem_in_use(stem, live):
        """Whether a pack directory is the live theme, or is inherited by it.

        The second half is Hatter: it ships a base theme carrying all 4800 app
        icons and a colour variant carrying the folders, and the variant is what
        the gsettings key names — `Inherits=Hatter` supplies the rest. So the
        base is as in use as the variant is, and offering to remove it would
        offer to gut the theme in the screenshot while leaving it selected.
        """
        return stem in live or any(l.startswith(stem + "-") for l in live)

    def _rebuild_packs(self):
        for group, row in self._pack_rows:
            group.remove(row)
        self._pack_rows = []

        live = self._live_theme_stems()

        # Grouped, not one row per directory. A pack is its light/dark pair —
        # Colloid ships -Light and -Dark, Reversal the bare name plus -dark, and
        # the icon-sync agent swaps between them — so removing one half of one
        # is never the thing anyone meant. Yours group by that pair, since that
        # is what Remove acts on. The system's group by family instead: there is
        # no button on them, and Colloid alone arrives as 27 directories that
        # would bury everything else for no gain.
        mine_groups, system_groups = {}, {}
        for name, path, is_mine in installed_packs():
            family = pack_family(name)
            key = (family if not is_mine or family in SINGLE_ROW_FAMILIES
                   else theme_stem(name))
            bucket = mine_groups if is_mine else system_groups
            entry = bucket.setdefault(key, {"names": [], "paths": [],
                                            "in_use": False})
            entry["names"].append(name)
            entry["paths"].append(path)
            if self._stem_in_use(theme_stem(name), live):
                entry["in_use"] = True

        for bucket, group, empty in (
                (mine_groups, self._packs_mine,
                 "No packs under your home directory"),
                (system_groups, self._packs_system,
                 "No packs installed system-wide")):
            for key in sorted(bucket):
                entry = bucket[key]
                # The shortest name in the pair reads as the pack's own name:
                # Reversal-purple rather than Reversal-purple-dark.
                title = (key if key in SINGLE_ROW_FAMILIES
                         else min(entry["names"], key=len))
                row = plain_row(Adw.ActionRow(), title)
                row._paths = entry["paths"]
                row._in_use = entry["in_use"]
                row._sized = False
                row._size_text = None
                # Only the system rows have an owner to look for, and None here
                # is "not asked yet" while "" is "asked, and no package claims
                # it" — a directory someone unpacked into /usr by hand.
                row._owner = None if group is self._packs_system else ""
                self._sync_pack_subtitle(row)

                if group is self._packs_mine:
                    remove = Gtk.Button(icon_name="user-trash-symbolic",
                                        valign=Gtk.Align.CENTER,
                                        tooltip_text="Remove this pack")
                    remove.add_css_class("flat")
                    remove.add_css_class("destructive-action")
                    remove.connect("clicked", self._on_remove_pack, row, title)
                    row.add_suffix(remove)

                group.add(row)
                self._pack_rows.append((group, row))

            if not bucket:
                row = Adw.ActionRow(title=empty, sensitive=False)
                group.add(row)
                self._pack_rows.append((group, row))

        # Sizes and owners both come after the rows are up. Walking a full icon
        # theme is tens of thousands of stat calls and asking the package
        # manager who owns a path forks a process, and doing either before the
        # page exists would make opening the window wait on all of them.
        GLib.idle_add(self._size_next_pack)
        GLib.idle_add(self._own_next_pack)

    def _sync_pack_subtitle(self, row):
        """One subtitle from facts that arrive at different times.

        The size walk and the owner lookup are separate idle passes and finish
        in whichever order they finish, so neither writes the subtitle itself —
        they record what they learned and ask for it to be composed again.
        """
        line = "In use" if row._in_use else "Not in use"
        if row._size_text:
            line += " — " + row._size_text
        if row._owner:
            line += " — " + row._owner
        row.set_subtitle(line)

    def _size_next_pack(self):
        for _group, row in self._pack_rows:
            if getattr(row, "_sized", True):
                continue
            row._sized = True
            total = sum(dir_size(p) for p in row._paths)
            row._size_text = human_size(total)
            if len(row._paths) > 1:
                row._size_text += " (%d variants)" % len(row._paths)
            self._sync_pack_subtitle(row)
            return True     # one per idle turn, so the window stays responsive
        return False

    def _own_next_pack(self):
        """Name the package behind one system row, and give it a Remove."""
        for group, row in self._pack_rows:
            if group is not self._packs_system or getattr(row, "_owner", "") is not None:
                continue
            row._owner = pkg_owner(self._repo, row._paths[0]) or ""
            self._sync_pack_subtitle(row)

            command = pkg_remove_cmd(self._repo, row._owner)
            if command:
                remove = Gtk.Button(icon_name="user-trash-symbolic",
                                    valign=Gtk.Align.CENTER,
                                    tooltip_text="Remove %s with your package "
                                                 "manager" % row._owner)
                remove.add_css_class("flat")
                remove.add_css_class("destructive-action")
                remove.connect("clicked", self._on_remove_system_pack,
                               row.get_title(), row._owner, command,
                               row._in_use)
                row.add_suffix(remove)
            return True
        return False

    def _on_remove_system_pack(self, _button, title, package, command, in_use):
        body = ("%s belongs to the package %s, so removing it is your package "
                "manager's job rather than this window's.\n\nThis opens a "
                "terminal and runs:\n\n    %s\n\nIt will ask for your password, "
                "and it will list anything that depends on the package before "
                "it does anything — read that list. Nothing is removed until "
                "you answer it."
                % (title, package, command))
        if in_use:
            body += ("\n\n%s is the theme in use right now. Removing it leaves "
                     "the desktop showing fallback icons until you choose "
                     "another pack." % title)

        self._confirm_root("Remove %s?" % package, body, "Open a terminal",
                           command, "Removing %s" % package)

    def _on_remove_pack(self, _button, row, name):
        where = "\n".join(row._paths)
        if row._in_use:
            body = ("%s is the theme in use right now. Removing it leaves the "
                    "desktop showing fallback icons until you choose another "
                    "pack.\n\nThis deletes:\n%s\n\nIt cannot be undone."
                    % (name, where))
        else:
            body = ("This deletes:\n%s\n\nIt cannot be undone, though choosing "
                    "this pack again later would fetch it again." % where)

        dialog = AlertWindow(heading="Remove %s?" % name, body=body)
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("remove", "Remove")
        dialog.set_response_appearance("remove",
                                       Adw.ResponseAppearance.DESTRUCTIVE)
        dialog.set_default_response("cancel")
        dialog.set_close_response("cancel")
        dialog.connect("response", self._on_remove_pack_response, name,
                       list(row._paths))
        open_over(dialog, self)

    def _on_remove_pack_response(self, _dialog, response, name, paths):
        if response != "remove":
            return
        for path in paths:
            try:
                shutil.rmtree(path)
            except OSError as exc:
                self._toasts.add_toast(Adw.Toast(
                    title="Could not remove %s: %s" % (name, exc.strerror)))
                self._rebuild_packs()
                return
        self._toasts.add_toast(Adw.Toast(title="Removed %s" % name))
        self._rebuild_packs()

    def _build_apps_page(self):
        """Per-app blur: one question per app, answered live.

        Reworked from the two-list editor this used to be — allow toggled
        against block by a segmented switcher, with a badge and a banner
        saying which list actually counted right now — into a single on/off
        switch per app. Flipping one calls set_blur, which — like the
        window-menu toggle's own _toggleBlur in extension.js — writes both
        lists at once: present in allow and absent from block, or the
        reverse. That is what lets a choice made here survive a later flip of
        the default below, which the old two-list model could not do without
        a return visit to every app already touched.

        self._allow / self._block stay the same objects flags_against
        diffs — set_blur mutates them in place, and every row here reads
        blur_state off them fresh rather than caching an answer.
        """
        self._allow = list(self._applied.allow)
        self._block = list(self._applied.block)
        self._app_row_guard = False
        self._app_filter = "all"
        self._app_banner_action = None
        self._app_shipped_allow, self._app_shipped_block = \
            shipped_app_blur_defaults(self._repo)

        self._app_favorites = self._app_favorite_ids()
        # Enumerated once, at build: which app is installed does not depend
        # on anything this page does. SELF_WM_CLASS is dropped from it — it
        # always has its own row, pinned on and insensitive, rather than a
        # switch of its own.
        self._app_infos = [(wm, info) for wm, info in self._installed_apps()
                           if wm.lower() != SELF_WM_CLASS.lower()]

        self._app_icons = {wm.lower(): info.get_icon()
                           for wm, info in self._app_infos}

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)

        self._app_banner = Adw.Banner(revealed=False)
        self._app_banner.connect("button-clicked", self._on_app_banner_clicked)
        box.append(self._app_banner)

        # ---- the default: what an app gets until it is given its own choice
        popover_box = Gtk.Box(
            orientation=Gtk.Orientation.VERTICAL, spacing=4,
            margin_top=6, margin_bottom=6, margin_start=6, margin_end=6)

        self._app_more_popover = Gtk.Popover(child=popover_box)
        for label, handler in (
            ("Recommended", self._on_app_start_recommended),
            ("Everything but the heavy apps", self._on_app_start_all),
            ("Only what I pick", self._on_app_start_none),
        ):
            button = Gtk.Button(label=label)
            button.add_css_class("flat")
            button.connect("clicked",
                           lambda _b, h=handler: (
                               self._app_more_popover.popdown(), h(_b)))
            popover_box.append(button)

        self._app_more_button = Gtk.MenuButton(
            label="Start from",
            valign=Gtk.Align.CENTER,
            popover=self._app_more_popover)
        self._app_more_button.add_css_class("flat")

        default_group = Adw.PreferencesGroup(title="Apps you haven't chosen")
        default_group.set_header_suffix(self._app_more_button)
        cards = Gtk.Box(spacing=12, homogeneous=True)
        self._app_default_cards = {}
        leader = None
        for scope, title, subtitle in (
            ("gtk", "Leave unblurred", "Only apps switched on below get blur."),
            ("all", "Blur them",
             "Includes browsers. Heavy on the GPU. Turn apps off below."),
        ):
            card = self._app_default_card(scope, title, subtitle, leader)
            leader = leader or card
            cards.append(card)
            self._app_default_cards[scope] = card
        default_group.add(cards)

        # ---- search and filter, held above the Apps tab's scroller
        self._app_search = Gtk.SearchEntry(
            placeholder_text="Search apps", hexpand=True)
        self._app_search.connect("search-changed",
                                 lambda _e: self._sync_app_rows())

        self._app_filter_switcher = Adw.ToggleGroup()
        self._app_filter_switcher.add(Adw.Toggle(name="all", label="All"))
        self._app_filter_switcher.add(Adw.Toggle(name="on", label="Blurred"))
        self._app_filter_switcher.add(
            Adw.Toggle(name="off", label="Not blurred"))
        self._app_filter_switcher.set_active_name("all")
        self._app_filter_switcher.connect(
            "notify::active-name", self._on_app_filter_changed)

        bar = Gtk.Box(spacing=8)
        bar.append(self._app_search)
        bar.append(self._app_filter_switcher)
        # The same width and gutters as the groups scrolling under it.
        bar_clamp = Adw.Clamp(child=bar, maximum_size=600,
                              tightening_threshold=400, margin_start=12,
                              margin_end=12, margin_top=6, margin_bottom=6)

        # ---- patterns tab: entry, examples, patterns group
        self._app_add_group = Adw.PreferencesGroup(
            title="Add a window class or pattern")
        self._app_entry = Adw.EntryRow(title="Window class or pattern")
        self._app_entry.connect("entry-activated", self._on_app_pattern_add)
        self._app_entry.connect("changed", self._on_app_pattern_typed)
        entry_add = Gtk.Button(icon_name="list-add-symbolic",
                               valign=Gtk.Align.CENTER,
                               tooltip_text="Add this pattern")
        entry_add.add_css_class("flat")
        entry_add.connect("clicked", self._on_app_pattern_add)
        self._app_entry.add_suffix(entry_add)
        self._app_add_group.add(self._app_entry)

        examples = Adw.ExpanderRow(
            title="Examples",
            subtitle="Use the app's window class. * matches anything.")
        for pattern, what in PATTERN_EXAMPLES:
            row = plain_row(Adw.ActionRow(), pattern, what)
            use = Gtk.Button(label="Use", valign=Gtk.Align.CENTER)
            use.add_css_class("flat")
            use.connect("clicked",
                        lambda _b, p=pattern: self._app_entry.set_text(p))
            row.add_suffix(use)
            row.set_activatable_widget(use)
            examples.add_row(row)
        self._app_add_group.add(examples)

        self._app_patterns_group = Adw.PreferencesGroup(
            title="Patterns",
            description="For wildcards and unlisted apps")
        self._app_pattern_empty_row = Adw.ActionRow(
            title="No patterns yet", sensitive=False)
        self._app_patterns_group.add(self._app_pattern_empty_row)
        self._app_pattern_rows = {}

        # ---- open now: what the desktop can already point to
        self._app_open_group = Adw.PreferencesGroup(
            title="Open now")
        self._app_open_placeholder = Adw.ActionRow(
            title="No other windows open right now", sensitive=False)
        self._app_open_group.add(self._app_open_placeholder)
        self._app_open_flow = self._app_tile_flow()
        self._app_open_group.add(self._app_open_flow)
        self._app_open_wm_rows = {}

        self._app_installed_group = Adw.PreferencesGroup(title="All apps")
        self._app_empty_row = Adw.ActionRow(
            title="No apps match", sensitive=False)
        self._app_installed_group.add(self._app_empty_row)

        self._app_self_tile = AppRow(
            app_name(SELF_WM_CLASS), SELF_WM_CLASS, note="Always blurred")
        self._app_self_tile.set_active(True)
        self._app_self_tile.set_sensitive(False)
        self._app_installed_group.add(self._app_self_tile)

        self._app_rows = {}
        for wm, info in self._app_infos:
            name = info.get_display_name() or wm
            heavy = any(pattern_matches(d, wm)
                        for d in self._app_shipped_block)
            row = AppRow(name, wm, info.get_icon(), note=(
                "Heavy: redraws all the time, so its blur costs more."
                if heavy else None))
            self._app_row_guard = True
            row.set_active(self._app_is_on(wm))
            self._app_row_guard = False
            row.connect("notify::active", self._on_app_toggle, wm)
            self._app_installed_group.add(row)
            self._app_rows[wm] = row

        # ---- adaptive profile and fullscreen performance games ------------
        # Written the moment it changes, like the games list, and re-read when
        # the top bar menu or the command line moves it (_on_mode_settled).
        self._adaptive_profile_guard = False
        self._adaptive_profile_row = Adw.ComboRow(
            title="Profile",
            subtitle="Auto pauses blur on battery, under a busy GPU and "
                     "in fullscreen games")
        profile_model = Gtk.StringList()
        for _id, label in ADAPTIVE_PROFILES:
            profile_model.append(label)
        self._adaptive_profile_row.set_model(profile_model)
        self._adaptive_profile_row.connect(
            "notify::selected", self._on_adaptive_profile_selected)
        self._adaptive_profile_group = Adw.PreferencesGroup(
            title="Adaptive profile",
            description="Takes effect at once, without Apply.")
        self._adaptive_profile_group.add(self._adaptive_profile_row)
        self._sync_adaptive_profile_row()

        self._adaptive_games = self._load_adaptive_games()
        self._adaptive_game_rows = {}
        self._adaptive_open_rows = {}
        self._adaptive_games_group = Adw.PreferencesGroup(
            title="Fullscreen performance games",
            description="Auto turns blur off while a Steam, Wine or "
                        "gamescope game is open, by itself. Add other games "
                        "here; in Auto they turn blur off while fullscreen.")
        self._adaptive_games_empty_row = Adw.ActionRow(
            title="No games added yet",
            subtitle="Add from open windows below",
            sensitive=False)
        self._adaptive_games_group.add(self._adaptive_games_empty_row)

        self._adaptive_open_group = Adw.PreferencesGroup(
            title="Add from open windows")
        refresh_button = Gtk.Button(
            icon_name="view-refresh-symbolic",
            valign=Gtk.Align.CENTER,
            tooltip_text="Refresh open windows")
        refresh_button.add_css_class("flat")
        refresh_button.connect("clicked", lambda _b: self._refresh_adaptive_open_windows())
        self._adaptive_open_group.set_header_suffix(refresh_button)

        self._adaptive_open_placeholder = Adw.ActionRow(
            title="No other windows open right now", sensitive=False)
        self._adaptive_open_group.add(self._adaptive_open_placeholder)

        window_menu_group = Adw.PreferencesGroup()
        self._window_menu_row = Adw.SwitchRow(
            title="Blur This App in the window menu",
            subtitle="Right-click a titlebar to switch that app's blur",
            active=self._applied.window_menu)
        self._window_menu_row.connect("notify::active", self._on_changed,
                                      "window_menu")
        window_menu_group.add(self._window_menu_row)

        apps_page = Adw.PreferencesPage(vexpand=True)
        apps_page.add(default_group)
        apps_page.add(window_menu_group)
        apps_page.add(self._app_open_group)
        apps_page.add(self._app_installed_group)

        apps_tab = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        apps_tab.append(bar_clamp)
        apps_tab.append(apps_page)

        pat_tab = Adw.PreferencesPage(vexpand=True)
        pat_tab.add(self._app_add_group)
        pat_tab.add(self._app_patterns_group)

        # Its own tab because it is its own list: the blur lists wait for Apply,
        # and this one is written the moment it changes.
        games_tab = Adw.PreferencesPage(vexpand=True)
        games_tab.add(self._adaptive_profile_group)
        games_tab.add(self._adaptive_games_group)
        games_tab.add(self._adaptive_open_group)

        self._app_tabs = self._tab_stack("apps", (
            ("apps", "Apps", "view-list-symbolic", apps_tab),
            ("patterns", "Patterns", "edit-find-symbolic", pat_tab),
            ("games", "Games", "applications-games-symbolic", games_tab),
        ))
        box.append(self._app_tabs)

        self._rebuild_app_list()
        self._sync_adaptive_game_rows()
        self._refresh_app_open_group()
        self._refresh_adaptive_open_windows()
        return box

    def _app_tile_flow(self):
        return Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE,
                           homogeneous=True, column_spacing=6, row_spacing=6,
                           min_children_per_line=3, max_children_per_line=6,
                           valign=Gtk.Align.START)

    def _app_default_card(self, scope, title, subtitle, leader):
        """One answer for unchosen apps, as a card saying what it means."""
        frame = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        frame.add_css_class("aura-preset-window")
        frame.add_css_class("aura-app-default")
        heading = Gtk.Label(label=title, xalign=0, wrap=True)
        heading.add_css_class("heading")
        frame.append(heading)
        detail = Gtk.Label(label=subtitle, xalign=0, wrap=True)
        detail.add_css_class("dim-label")
        detail.add_css_class("caption")
        frame.append(detail)
        card = Gtk.ToggleButton(child=frame, group=leader)
        card.add_css_class("aura-preset")
        card.connect("toggled", self._on_app_default_switched, scope)
        return card

    # ---- installed apps ---------------------------------------------------

    def _app_favorite_ids(self):
        """Desktop file ids on the GNOME dash, or an empty set off GNOME."""
        try:
            source = Gio.SettingsSchemaSource.get_default()
            if source is None or source.lookup(
                    "org.gnome.shell", True) is None:
                return set()
            return set(
                Gio.Settings.new("org.gnome.shell").get_strv("favorite-apps"))
        except GLib.Error:
            return set()

    def _installed_apps(self):
        """Every app with a visible desktop entry, favourites first."""
        seen = {}
        for info in Gio.AppInfo.get_all():
            if not info.should_show():
                continue
            wm = wm_class_for(info)
            if not wm:
                continue
            seen.setdefault(wm, info)
        return sorted(
            seen.items(),
            key=lambda kv: (kv[1].get_id() not in self._app_favorites,
                            (kv[1].get_display_name() or "").lower()))

    # ---- reading the model -------------------------------------------------

    def _app_effective_scope(self):
        """The scope blur_state should read, given the mode the tabs show.

        Performance has no blur at all, and only frosted has a window-blur scope
        in the first place.
        """
        if self._glass_mode() != "frosted":
            return "none"
        return self._scope()

    def _app_is_on(self, wm_or_pattern):
        on, _reason, _pattern = blur_state(
            wm_or_pattern, self._allow, self._block,
            self._app_effective_scope())
        return on

    # ---- the default toggle ------------------------------------------------

    def _on_app_default_switched(self, card, scope):
        if self._loading or not card.get_active():
            return
        # This page keeps no state of its own for the default — only a
        # shortcut onto the frosted tab's own dropdown. See _scope() and
        # the "scope" branch of _on_changed, which is what actually notices
        # this and cascades into _rebuild_app_list.
        if self._scope() != scope:
            self._set_scope(scope)

    def _on_app_banner_clicked(self, _banner):
        self._mode_stack.set_visible_child_name("frosted")
        if self._app_banner_action == "window-blur" \
                and self._scope() == "none":
            self._set_scope("all")

    def _sync_app_controls(self):
        """The banner, the default toggle, and which parts of the page are
        live — all read off this window's own state, the same
        _app_effective_scope / _glass_mode the window-menu toggle already
        agrees with.
        """
        mode = self._glass_mode()
        perf = mode == "performance"
        scope = self._app_effective_scope()
        idle = (not perf) and scope == "none"
        live = not perf and not idle

        # One set_sensitive on the tabs reaches everything under them, since
        # GTK derives child sensitivity from ancestors across switcher and stack.
        self._app_tabs.set_sensitive(live)

        self._app_banner.set_revealed(perf or idle)
        if mode == "performance":
            self._app_banner.set_title(
                "Performance mode has no blur at all — turn on Frosted to choose "
                "apps.")
            self._app_banner.set_button_label("Switch to Frosted")
            self._app_banner_action = "frosted"
        elif idle:
            self._app_banner.set_title(
                "Blur behind app windows is off — turn it on to choose "
                "apps.")
            self._app_banner.set_button_label("Turn on window blur")
            self._app_banner_action = "window-blur"
        else:
            self._app_banner_action = None

        if not live:
            return

        if scope in ("gtk", "all"):
            self._app_default_cards[scope].set_active(True)

    # ---- keeping every row in step ------------------------------------------

    def _rebuild_app_list(self):
        """Put the whole page back in step with the two lists and the mode.

        Kept under the name every existing caller uses — a mode switch, a
        scope switch, a reload, and Blur This App writing new memos while
        this window is open — none of which need to know this page no
        longer rebuilds its rows from scratch to do it.
        """
        self._sync_app_controls()
        self._sync_app_rows()

    def _sync_app_rows(self):
        self._app_row_guard = True
        try:
            for wm, row in self._app_rows.items():
                row.set_active(self._app_is_on(wm))
                self._apply_app_pill(row, wm)
            for wm, row in self._app_open_wm_rows.items():
                row.set_active(self._app_is_on(wm))
                self._apply_app_pill(row, wm)
        finally:
            self._app_row_guard = False

        self._rebuild_app_patterns()

        # An open app is in the grid above, so the list is the rest of them.
        open_now = {wm.lower() for wm in self._app_open_wm_rows}
        rest = {wm: row for wm, row in self._app_rows.items()
                if wm.lower() not in open_now}
        for wm, row in self._app_rows.items():
            if wm not in rest:
                row.set_shown(False)

        any_visible = self._filter_app_tile(self._app_self_tile, SELF_WM_CLASS)
        for wm, row in rest.items():
            if self._filter_app_tile(row, wm):
                any_visible = True
        self._app_empty_row.set_visible(not any_visible)
        self._sync_app_open_filter()

        blurred = sum(row.get_active() for row in rest.values())
        self._app_installed_group.set_title(
            "Other apps" if open_now else "All apps")
        self._app_installed_group.set_description(
            "%d of %d blurred" % (blurred, len(rest)))

    def _sync_app_open_filter(self):
        """The one search bar is over both groups, so it answers for both.

        With no windows open at all there is nothing to filter, and the group
        stays for its placeholder.
        """
        any_visible = not self._app_open_wm_rows
        for wm, row in self._app_open_wm_rows.items():
            if self._filter_app_tile(row, wm):
                any_visible = True
        self._app_open_group.set_visible(
            self._shell_bridge.available and any_visible)

    def _apply_app_pill(self, row, wm):
        _on, reason, pattern = blur_state(
            wm, self._allow, self._block, self._app_effective_scope())
        if reason == "pattern" and pattern:
            row._pill.set_label("via %s" % pattern)
            row._pill.set_visible(True)
        else:
            row._pill.set_visible(False)

    def _filter_app_tile(self, tile, key):
        """Show or hide a tile or row for the search and filter; True if it shows."""
        needle = self._app_search.get_text().strip().lower()
        on = self._app_is_on(key)
        shown = (not needle or needle in tile._name.lower()
                 or needle in key.lower()) \
            and not (self._app_filter == "on" and not on) \
            and not (self._app_filter == "off" and on)
        tile.set_shown(shown)
        return shown

    def _on_app_filter_changed(self, _group, _param):
        self._app_filter = self._app_filter_switcher.get_active_name() or "all"
        self._sync_app_rows()

    # ---- patterns: wildcards and classes with no desktop entry ------------

    def _rebuild_app_patterns(self):
        """Every pattern on either list that isn't one installed app's own
        class, as the same on/off switch the installed rows use — a pattern
        added by hand behaves exactly like an app clicked from the list
        below, because underneath they are the same call to set_blur.
        """
        for row in list(self._app_pattern_rows.values()):
            self._app_patterns_group.remove(row)
        self._app_pattern_rows = {}

        installed_lower = {wm.lower() for wm, _info in self._app_infos}
        seen = set()
        patterns = []
        # Newest first within each list — the entry someone just added is the
        # one they came back to check. Block ahead of allow only because the
        # shipped defaults live there, so they read as "already provided"
        # rather than "just added" ahead of anything the user typed.
        for p in list(reversed(self._block)) + list(reversed(self._allow)):
            key = p.strip().lower()
            if not key or key == SELF_WM_CLASS.lower() or key in seen:
                continue
            seen.add(key)
            is_wildcard = any(c in p for c in "*?[")
            if not is_wildcard and key in installed_lower:
                continue
            patterns.append(p)

        self._app_pattern_empty_row.set_visible(not patterns)
        for pattern in patterns:
            name = app_name(pattern)
            row = Adw.SwitchRow()
            plain_row(row, name, pattern)
            row.set_tooltip_text(describe_pattern(pattern))
            self._app_row_guard = True
            row.set_active(self._app_is_on(pattern))
            self._app_row_guard = False
            row.connect("notify::active", self._on_app_toggle, pattern)
            remove = Gtk.Button(icon_name="user-trash-symbolic",
                                valign=Gtk.Align.CENTER,
                                tooltip_text="Remove from both lists")
            remove.add_css_class("flat")
            remove.connect("clicked", self._on_app_pattern_remove, pattern)
            row.add_suffix(remove)
            self._app_patterns_group.add(row)
            self._app_pattern_rows[pattern] = row

    # ---- flipping one app's switch -----------------------------------------

    def _on_app_toggle(self, row, _param, wm):
        if self._app_row_guard:
            return
        self._apply_app_choice(wm, row.get_active(), row)

    def _apply_app_choice(self, wm, wanted, row):
        """set_blur, tried on copies first: if honouring `wanted` would move
        a wildcard that covers more than `wm`, ask before it moves rather
        than after — see _confirm_app_choice.
        """
        trial_allow, trial_block = list(self._allow), list(self._block)
        widened = set_blur(wm, wanted, trial_allow, trial_block)
        if widened:
            self._confirm_app_choice(wm, wanted, widened, row)
            return
        self._allow[:] = trial_allow
        self._block[:] = trial_block
        self._app_changed()

    def _confirm_app_choice(self, wm, wanted, widened, row):
        others = ", ".join(sorted({app_name(p) for p in widened}))
        verb = "Blur" if wanted else "Stop blurring"
        dialog = AlertWindow(
            heading="Also changes %s" % others,
            body="%s shares a pattern with %s, so %s %s moves them too."
                % (app_name(wm), others, verb.lower(), app_name(wm)))
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("go", "%s all of them" % verb)
        dialog.set_default_response("cancel")
        dialog.set_close_response("cancel")

        def response(_d, answer):
            if answer != "go":
                if row is not None:
                    self._app_row_guard = True
                    row.set_active(not wanted)
                    self._app_row_guard = False
                return
            set_blur(wm, wanted, self._allow, self._block)
            self._app_changed()

        dialog.connect("response", response)
        open_over(dialog, self)

    def _app_changed(self):
        self._rebuild_app_list()
        self._mark_dirty()

    # ---- starting points ----------------------------------------------------

    def _on_app_start_recommended(self, _button):
        allow, block = self._app_shipped_allow, self._app_shipped_block
        if not allow and not block:
            self._toasts.add_toast(Adw.Toast(
                title="Couldn't read the shipped defaults — is the checkout "
                     "still there?"))
            return
        self._allow[:] = pin_self_allow(allow)
        self._block[:] = pin_self_block(block)
        if self._scope() == "all":
            self._set_scope("gtk")
        self._app_changed()

    def _on_app_start_all(self, _button):
        block = self._app_shipped_block
        if not block:
            self._toasts.add_toast(Adw.Toast(
                title="Couldn't read the shipped defaults — is the checkout "
                     "still there?"))
            return
        self._allow[:] = pin_self_allow([])
        self._block[:] = pin_self_block(block)
        if self._scope() == "gtk":
            self._set_scope("all")
        self._app_changed()

    def _on_app_start_none(self, _button):
        self._allow[:] = pin_self_allow([])
        self._block[:] = pin_self_block([])
        self._app_changed()

    # ---- open now: the shell bridge ------------------------------------------

    def _on_shell_windows_changed(self):
        # May arrive before __init__ has finished building this page — the
        # D-Bus proxy resolves asynchronously and could answer before the
        # rest of the window exists.
        if not hasattr(self, "_app_open_group"):
            return
        self._refresh_app_open_group()
        self._refresh_adaptive_open_windows()

    def _refresh_app_open_group(self):
        if not self._shell_bridge.available:
            self._app_open_group.set_visible(False)
            return
        self._app_open_group.set_visible(True)
        self._shell_bridge.list_windows(self._on_app_windows_listed)

    def _on_app_windows_listed(self, rows):
        self._app_open_flow.remove_all()
        self._app_open_wm_rows = {}

        rows = sorted(
            (r for r in rows if r[0].lower() != SELF_WM_CLASS.lower()),
            key=lambda r: (r[1] or r[0]).lower())
        for wm, name, count in rows:
            row = AppTile(name or wm, wm, self._app_icons.get(wm.lower()),
                          note="%d windows" % count if count > 1 else None)
            self._app_row_guard = True
            row.set_active(self._app_is_on(wm))
            self._apply_app_pill(row, wm)
            self._app_row_guard = False
            row.connect("notify::active", self._on_app_toggle, wm)
            self._app_open_flow.append(row)
            self._app_open_wm_rows[wm] = row

        self._app_open_placeholder.set_visible(not self._app_open_wm_rows)
        # All of the page rather than only this group: an app that opened or
        # closed also leaves or joins the list below.
        self._sync_app_rows()

    # ---- fullscreen performance games ----------------------------------------

    def _load_adaptive_games(self):
        path = os.path.join(CONF_DIR, "adaptive-fullscreen-apps")
        if not os.path.exists(path):
            return []
        try:
            with open(path, "r", encoding="utf-8") as stream:
                return sorted({
                    line.strip() for line in stream
                    if line.strip() and not line.strip().startswith("#")
                })
        except (OSError, UnicodeDecodeError):
            return []

    def _save_adaptive_games(self):
        os.makedirs(CONF_DIR, exist_ok=True)
        temporary = os.path.join(CONF_DIR, ".adaptive-fullscreen-apps.tmp")
        target = os.path.join(CONF_DIR, "adaptive-fullscreen-apps")
        try:
            with open(temporary, "w", encoding="utf-8") as stream:
                for app in sorted(set(self._adaptive_games)):
                    if app.strip():
                        stream.write(app.strip() + "\n")
            os.replace(temporary, target)
        except OSError:
            return
        # Same lookup as the profile combo, not PATH: a session started
        # without ~/.local/bin on PATH saved the list but never told the
        # worker (KI-17).
        argv = self._adaptive_argv("refresh")
        if argv is None:
            return
        try:
            subprocess.Popen(argv)
        except (OSError, subprocess.SubprocessError):
            pass

    def _adaptive_argv(self, *args):
        """The installed launcher, else the checkout's, else None."""
        local = os.path.join(os.path.expanduser("~/.local/bin"),
                             "aura-glass-adaptive")
        if os.access(local, os.X_OK):
            return [local, *args]
        if self._repo is not None:
            return ["bash", os.path.join(self._repo, "bin",
                                         "aura-glass-adaptive"), *args]
        return None

    def _sync_adaptive_profile_row(self):
        """Put the row on the memo, without sending it back to the worker."""
        self._adaptive_profile_row.set_sensitive(
            self._adaptive_argv("refresh") is not None)
        self._adaptive_profile_guard = True
        self._adaptive_profile_row.set_selected(
            [i for i, _l in ADAPTIVE_PROFILES].index(read_adaptive_profile()))
        self._adaptive_profile_guard = False

    def _on_adaptive_profile_selected(self, row, _param):
        if self._adaptive_profile_guard:
            return
        argv = self._adaptive_argv(
            "profile", ADAPTIVE_PROFILES[row.get_selected()][0])
        if argv is None:
            return

        # Re-read when it ends, not only when the memo moves: a command that
        # failed writes nothing, and the row would stay on a profile that is not
        # in force.
        def finished(process, result):
            try:
                process.wait_finish(result)
            except GLib.Error:
                pass
            self._sync_adaptive_profile_row()

        try:
            Gio.Subprocess.new(argv, Gio.SubprocessFlags.NONE).wait_async(
                None, finished)
        except GLib.Error:
            self._sync_adaptive_profile_row()

    def _sync_adaptive_game_rows(self):
        for row in list(self._adaptive_game_rows.values()):
            self._adaptive_games_group.remove(row)
        self._adaptive_game_rows = {}

        self._adaptive_games_empty_row.set_visible(not self._adaptive_games)
        for wm in self._adaptive_games:
            row = Adw.ActionRow()
            plain_row(row, app_name(wm), wm)
            self._add_app_icon(row, wm)
            remove = Gtk.Button(
                icon_name="user-trash-symbolic",
                valign=Gtk.Align.CENTER,
                tooltip_text="Remove from fullscreen games")
            remove.add_css_class("flat")
            remove.connect("clicked", self._on_adaptive_game_remove, wm)
            row.add_suffix(remove)
            self._adaptive_games_group.add(row)
            self._adaptive_game_rows[wm] = row

    def _add_app_icon(self, row, wm):
        icon = self._app_icons.get(wm.lower())
        if icon is not None:
            row.add_prefix(Gtk.Image.new_from_gicon(icon))

    def _refresh_adaptive_open_windows(self):
        if not hasattr(self, "_adaptive_open_group"):
            return
        if not self._shell_bridge.available:
            self._adaptive_open_group.set_visible(False)
            return
        self._adaptive_open_group.set_visible(True)
        self._shell_bridge.list_windows(self._on_adaptive_open_windows_listed)

    def _on_adaptive_open_windows_listed(self, rows):
        for row in list(self._adaptive_open_rows.values()):
            self._adaptive_open_group.remove(row)
        self._adaptive_open_rows = {}

        games_lower = {g.lower() for g in self._adaptive_games}
        open_candidates = [
            (wm, name, count) for wm, name, count in rows
            if wm.lower() != SELF_WM_CLASS.lower() and wm.lower() not in games_lower
        ]
        open_candidates.sort(key=lambda r: (r[1] or r[0]).lower())

        self._adaptive_open_placeholder.set_visible(not open_candidates)
        for wm, name, count in open_candidates:
            row = Adw.ActionRow()
            title = name or wm
            subtitle = wm if count <= 1 else "%s — %d windows" % (wm, count)
            plain_row(row, title, subtitle)
            self._add_app_icon(row, wm)
            add_btn = Gtk.Button(
                icon_name="list-add-symbolic",
                valign=Gtk.Align.CENTER,
                tooltip_text="Add to fullscreen games")
            add_btn.add_css_class("flat")
            add_btn.connect("clicked", self._on_adaptive_game_add, wm)
            row.add_suffix(add_btn)
            row.set_activatable_widget(add_btn)
            self._adaptive_open_group.add(row)
            self._adaptive_open_rows[wm] = row

    def _on_adaptive_game_add(self, _button, wm):
        clean_wm = wm.strip()
        if not clean_wm or clean_wm in self._adaptive_games:
            return
        self._adaptive_games.append(clean_wm)
        self._save_adaptive_games()
        self._sync_adaptive_game_rows()
        self._refresh_adaptive_open_windows()
        self._toasts.add_toast(Adw.Toast(title="Added %s" % app_name(clean_wm)))

    def _on_adaptive_game_remove(self, _button, wm):
        if wm not in self._adaptive_games:
            return
        self._adaptive_games.remove(wm)
        self._save_adaptive_games()
        self._sync_adaptive_game_rows()
        self._refresh_adaptive_open_windows()
        self._toasts.add_toast(Adw.Toast(title="Removed %s" % app_name(wm)))

    # ---- typing a pattern by hand -------------------------------------------

    def _on_app_pattern_typed(self, _entry):
        text = self._app_entry.get_text().strip().replace(",", "")
        if text and (text in self._allow or text in self._block):
            said = "Already on a list."
        else:
            said = describe_pattern(self._app_entry.get_text())
        # On the group rather than a label of its own: the group already has
        # a description slot, and one that appears under the entry as you
        # type is one line less of popover standing empty when you are not.
        self._app_add_group.set_description(said or None)

    def _on_app_pattern_add(self, *_a):
        text = self._app_entry.get_text().strip().replace(",", "")
        if not text or text in self._allow or text in self._block:
            return
        set_blur(text, True, self._allow, self._block)
        self._app_entry.set_text("")
        self._app_changed()
        self._toasts.add_toast(Adw.Toast(title="Added %s" % app_name(text)))

    # ---- removing a pattern row ---------------------------------------------

    def _on_app_pattern_remove(self, _button, pattern):
        """Off a switch always leaves a trace on one list or the other — see
        set_blur. This is the other action: gone from both, so the pattern
        goes back to meaning nothing rather than "explicitly excluded".
        """
        if pattern not in self._allow and pattern not in self._block:
            return
        idx_allow = self._allow.index(pattern) if pattern in self._allow \
            else None
        idx_block = self._block.index(pattern) if pattern in self._block \
            else None
        if idx_allow is not None:
            self._allow.remove(pattern)
        if idx_block is not None:
            self._block.remove(pattern)
        self._app_changed()

        toast = Adw.Toast(title="Removed %s" % app_name(pattern),
                          button_label="Undo")
        toast.connect("button-clicked", self._on_app_pattern_undo,
                      pattern, idx_allow, idx_block)
        self._toasts.add_toast(toast)

    def _on_app_pattern_undo(self, _toast, pattern, idx_allow, idx_block):
        if idx_allow is not None and pattern not in self._allow:
            self._allow.insert(min(idx_allow, len(self._allow)), pattern)
        if idx_block is not None and pattern not in self._block:
            self._block.insert(min(idx_block, len(self._block)), pattern)
        self._app_changed()

    def _build_maintenance_page(self):
        """The Updates page's Maintenance tab: notifications and repair.

        Updates is for choosing a version; these are set once and left, or
        reached for when something is broken. A tab of their own so the release
        list is the first thing on Updates rather than below a pile of switches.
        """
        page = Adw.PreferencesPage()

        settings = Adw.PreferencesGroup(title="Notifications")
        self._update_check_row = Adw.SwitchRow(
            title="Check daily",
            subtitle="One notification per release",
            active=self._applied.update_check)
        self._update_check_row.connect("notify::active", self._on_changed,
                                       "update_check")
        settings.add(self._update_check_row)
        # No channel row. Which line the check follows is now chosen by what is
        # installed from the Releases list — a release, or main's newest commit
        # — so a second switch for it would only be able to disagree. The memo
        # and --update-channel stay for the command line.
        page.add(settings)

        repair = Adw.PreferencesGroup(
            title="Repair installation",
            description="Reapply keeps your choices. Reset starts over.")

        self._deps_row = Adw.ActionRow(
            title="Command line dependencies",
            visible=False)
        deps_install = Gtk.Button(label="Install", valign=Gtk.Align.CENTER)
        deps_install.add_css_class("suggested-action")
        deps_install.connect("clicked", self._on_install_deps)
        self._deps_row.add_suffix(deps_install)
        repair.add(self._deps_row)
        self._check_deps()
        # Here because this is built after the System page, and both are read.
        self.connect("notify::is-active", self._on_window_active)

        reapply_row = Adw.ActionRow(
            title="Reapply settings",
            subtitle="Applies your saved settings again, in a terminal")
        self._repair_reapply = Gtk.Button(label="Reapply",
                                          valign=Gtk.Align.CENTER,
                                          sensitive=self._repo is not None)
        self._repair_reapply.connect("clicked", self._on_reapply_settings)
        reapply_row.add_suffix(self._repair_reapply)
        repair.add(reapply_row)

        reset_row = Adw.ActionRow(
            title="Reset theme to defaults",
            subtitle="Clears your choices, reinstalls and opens the setup "
                     "wizard. Old choices are backed up")
        self._repair_full = Gtk.Button(label="Reset",
                                       valign=Gtk.Align.CENTER,
                                       sensitive=self._repo is not None)
        self._repair_full.add_css_class("destructive-action")
        self._repair_full.connect("clicked", self._on_reset_defaults)
        reset_row.add_suffix(self._repair_full)
        repair.add(reset_row)

        page.add(repair)
        return page

    def _open_whats_new(self, auto=False):
        open_over(WhatsNewWindow(self, auto), self)

    def _build_updates_page(self):
        page = Adw.PreferencesPage()

        # Both the description and the version row's title are rewritten by
        # _sync_updates, which is the one place that knows which of the two lines
        # this checkout is on. These are what a released install reads.
        self._updates_group = Adw.PreferencesGroup(
            title="Updates",
            description="Checks for new releases. Never installs on its own.")
        updates = self._updates_group

        self._version_row = Adw.ActionRow(title="Version")
        self._version_row.add_prefix(Gtk.Image.new_from_icon_name(
            "emblem-default-symbolic"))
        self._check_button = Gtk.Button(label="Check now",
                                        valign=Gtk.Align.CENTER)
        self._check_button.connect("clicked", self._on_check_updates)
        self._version_row.add_suffix(self._check_button)
        updates.add(self._version_row)

        whats_new = Adw.ActionRow(title="What's new in %s" % WHATS_NEW_ID)
        show_new = Gtk.Button(label="Show", valign=Gtk.Align.CENTER)
        show_new.connect("clicked", lambda _b: self._open_whats_new())
        whats_new.add_suffix(show_new)
        updates.add(whats_new)

        # The one Install for the update on offer, on the row that already says
        # it is available. It used to have a row of its own, and the newest
        # release in the list below wore a second Install for the same thing;
        # that one now shows its Latest badge instead (_release_row).
        self._update_button = Gtk.Button(valign=Gtk.Align.CENTER,
                                         visible=False)
        self._update_button.add_css_class("suggested-action")
        self._update_button.connect("clicked", self._on_install_update)
        self._update_spinner = Adw.Spinner(width_request=16, height_request=16,
                                           visible=False)
        self._update_text = Gtk.Label(label="Install")
        pressed = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        pressed.append(self._update_spinner)
        pressed.append(self._update_text)
        self._update_button.set_child(pressed)
        self._version_row.add_suffix(self._update_button)
        page.add(updates)

        # ---- every release, and the history they were cut from
        #
        # One list a person can pick any version from — newer, older, the same
        # one again — rather than one button that only ever means "the next
        # one". Each release opens into its notes and its own Install, so what
        # changed is read where it is chosen. History is the same refs drawn as
        # git draws them, for anyone who wants to see where a release sits.
        self._releases_group = Adw.PreferencesGroup(title="Releases")
        self._browse_switcher = Adw.ToggleGroup()
        self._browse_switcher.add(Adw.Toggle(name="releases", label="Releases"))
        self._browse_switcher.add(Adw.Toggle(name="history", label="History"))
        self._browse_switcher.set_active_name("releases")
        self._browse_switcher.set_valign(Gtk.Align.CENTER)
        self._browse_switcher.connect("notify::active-name",
                                      self._on_browse_switched)
        refresh = Gtk.Button(icon_name="view-refresh-symbolic",
                             valign=Gtk.Align.CENTER,
                             tooltip_text="Check for releases")
        refresh.add_css_class("flat")
        refresh.connect("clicked", lambda _b: self._refresh_updates(True))
        self._browse_refresh = refresh
        suffix = Gtk.Box(spacing=6)
        suffix.append(refresh)
        suffix.append(self._browse_switcher)
        self._releases_group.set_header_suffix(suffix)

        self._browse_status = Gtk.Label(xalign=0, wrap=True, margin_bottom=6)
        self._browse_status.add_css_class("dim-label")
        self._browse_status.add_css_class("caption")
        self._releases_group.add(self._browse_status)

        self._browse_stack = Gtk.Stack(
            transition_type=Gtk.StackTransitionType.CROSSFADE,
            vhomogeneous=False)
        # Tags (every commit on main, v0.3.5+N) and releases in one list,
        # newest first by date.
        self._release_list = Gtk.ListBox(
            selection_mode=Gtk.SelectionMode.NONE)
        self._release_list.add_css_class("boxed-list")
        self._browse_stack.add_named(self._release_list, "releases")
        self._history_list = Gtk.ListBox(
            selection_mode=Gtk.SelectionMode.NONE)
        self._history_list.add_css_class("card")
        self._history_list.add_css_class("aura-history")
        self._history_list.connect("row-activated", self._on_history_row)
        self._browse_stack.add_named(self._history_list, "history")
        self._releases_group.add(self._browse_stack)
        page.add(self._releases_group)
        self._release_rows = {}
        self._updates_data = None
        self._updates_fetched = False
        self._updates_loading = False
        self._updates_fetch_queued = False

        # An update is the one thing this window starts that is not quick: it
        # is a fetch and checkout and then the full installer, which fetches the theme,
        # the extensions and whatever a release added. So its output is shown
        # on the page rather than folded away like Apply's — with nothing to
        # read, a minute of silence and a hang look the same.
        #
        # Hidden until there is a run to show. An empty log under a version
        # number is furniture.
        self._update_log_group = Adw.PreferencesGroup(
            title="Update log",
            description="Live output, kept after it ends.")
        self._update_log = log_view()
        self._update_log_group.add(
            Gtk.ScrolledWindow(child=self._update_log, min_content_height=280,
                               vexpand=True))
        self._update_log_group.set_visible(False)
        page.add(self._update_log_group)

        self._sync_updates()
        # What the checkout already knows, straight away and without the
        # network. Opening the page is what goes to the remote.
        self._refresh_updates(False)

        # Two tabs on one sidebar entry, the way Glass carries its two modes.
        self._updates_stack = Adw.ViewStack(vexpand=True)
        self._updates_stack.add_titled_with_icon(
            page, "versions", "Updates", "software-update-available-symbolic")
        self._updates_stack.add_titled_with_icon(
            self._build_maintenance_page(), "maintenance", "Maintenance",
            "applications-engineering-symbolic")
        switcher = Adw.ViewSwitcher(stack=self._updates_stack,
                                    policy=Adw.ViewSwitcherPolicy.WIDE,
                                    halign=Gtk.Align.CENTER, margin_top=12)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        box.append(switcher)
        box.append(self._updates_stack)
        return box

    # ---- state ------------------------------------------------------------

    # ---- the per-app list -------------------------------------------------

    def _scope(self):
        """The three-way install.sh value, off the frosted tab's dropdown.

        Only that tab has it, and only that mode has a scope: Performance does
        not blur behind a window at all, which _current spells "none" without
        asking here.
        """
        return self._window_blur_row._ids[self._window_blur_row.get_selected()]

    def _set_scope(self, scope):
        # Through the row, so _on_changed's "scope" branch runs as it does for
        # a hand on the dropdown.
        self._window_blur_row.set_selected(
            self._window_blur_row._ids.index(scope))

    def _list_is_consulted(self, which):
        """Whether the mode the tabs are showing reads this list."""
        # Frosted first, because a window blur is the only thing that consults
        # either list and frosted is the only mode that has one. Performance
        # keeps both lists — they are the same two memos, apply_app_blur still
        # writes them and flags_against still sends an edit — but nothing reads
        # them while it is in force.
        if self._glass_mode() != "frosted":
            return False
        scope = self._scope()
        if scope == "none":
            return False
        return (scope == "all") == (which == "block")

    # ---- state ------------------------------------------------------------

    def _current(self):
        """What the widgets are asking for."""
        s = Settings.__new__(Settings)
        s.accent = self._accent_row._ids[self._accent_row.get_selected()]
        s.radius = self._radius_preset_name()
        s.radius_custom = self._radius_values()
        # The tab that is showing is the mode being asked for, and every glass
        # field below is read off that tab's own controls — never off another
        # tab's, which hold that other mode's settings and are not what this
        # Apply is about.
        s.glass_mode = self._glass_mode()
        s.blur = s.glass_mode != "performance"
        if s.glass_mode == "performance":
            tints = self._tints["performance"]
            s.app_tint = tints["app"]
            s.shell_tint = tints["shell"]
            s.dock_tint = tints["dock"]
            s.panel_tint = tints["panel"]
            s.maximized_panel_tint = tints["maximized"]
            performance = self._applied.modes["performance"]
            s.grain = self._applied.grain
            s.blur_strength = performance["blur_strength"]
            s.blur_brightness = performance["blur_brightness"]
            s.surface_strength = dict(performance["surface_strength"])
            s.surface_brightness = dict(performance["surface_brightness"])
            s.popup_opacity = performance["popup_opacity"]
            s.maximized_opacity = performance["maximized_opacity"]
            s.scope = "none"
            s.transparency = percent_to_level(
                round(self._p_transparency_scale.get_value()))
            s.popup_blur = False
        else:
            tints = self._tints[s.glass_mode]
            s.app_tint = tints["app"]
            s.shell_tint = tints["shell"]
            s.dock_tint = tints["dock"]
            s.panel_tint = tints["panel"]
            s.maximized_panel_tint = tints["maximized"]
            s.blur_strength = int(round(
                self._strength_scales[s.glass_mode].get_value()))
            s.blur_brightness = int(round(
                self._glass_brightness_scale.get_value()))
            # No slider: the user asked for it out of the settings app. The
            # memo is still carried, so a saved look or an install.sh --grain
            # keeps working and nothing here sends a grain flag on its own.
            s.grain = self._applied.grain
            s.surface_strength = {
                sid: self._surface_value(sid, "strength")
                for sid, _t, _s in BLUR_SURFACES}
            s.surface_brightness = {
                sid: self._surface_value(sid, "brightness")
                for sid, _t, _s in BLUR_SURFACES}
            s.popup_opacity = self._surface_value("popup", "opacity")
            s.maximized_opacity = int(round(self._maximized_opacity_scale.get_value()))
            s.scope = self._scope()
            # Opaque windows are a flat "0", shown at the bar's 100%. Left at
            # 100 the "0" stands, so an untouched bar sends nothing — unless
            # the app tint moved, which the transparency sheet carries and a
            # "0" would drop (flags_against does not send a tint without a
            # level), so a tint asks for the sheet back at 100%.
            percent = round(self._transparency_scale.get_value())
            applied = self._applied.modes["frosted"]["transparency"]
            if applied == "0" and percent == 100:
                s.transparency = (
                    "1.00" if tints["app"] != self._applied.modes["frosted"]["app_tint"]
                    else "0")
            else:
                s.transparency = percent_to_level(percent)
            s.popup_blur = self._popup_row.get_active()
        s.allow = list(self._allow)
        s.block = list(self._block)
        s.icons = join_icons(
            self._icons_row._ids[self._icons_row.get_selected()],
            self._icon_color_row._ids[self._icon_color_row.get_selected()])
        s.cursors = self._cursors_row._ids[self._cursors_row.get_selected()]
        s.cursor_size = int(self._cursor_size_row.get_value())
        s.font = self._font_row._ids[self._font_row.get_selected()]
        s.update_channel = self._applied.update_channel
        s.window_buttons = self._window_buttons_row._ids[
            self._window_buttons_row.get_selected()]
        s.titlebutton_style = self._titlebutton_style_row._ids[
            self._titlebutton_style_row.get_selected()]
        s.quick_settings_size = self._quick_settings_size_row._ids[
            self._quick_settings_size_row.get_selected()]
        s.glass_style = self._glass_style_row._ids[
            self._glass_style_row.get_selected()]
        s.liquid_windows = self._liquid_windows_row.get_active()
        s.fullscreen_blur = self._fullscreen_blur_row.get_active()
        s.maximized_blur = ("static" if self._maximized_blur_row.get_active()
                            else "dynamic")
        s.osd_device_name = self._osd_device_name_row.get_active()
        s.osd_style = self._osd_style_row._ids[self._osd_style_row.get_selected()]
        if s.glass_mode == "performance":
            performance = self._applied.modes["performance"]
            s.osd_opacity = performance["osd_opacity"]
            s.osd_tint = performance["osd_tint"]
        else:
            s.osd_opacity = int(round(self._osd_opacity_scale.get_value()))
            s.osd_tint = self._osd_tint
        s.system_icons = self._system_icons_row._ids[self._system_icons_row.get_selected()]
        s.window_menu = self._window_menu_row.get_active()
        s.top_bar_icon = self._top_bar_icon_row.get_active()
        s.game_mode_button = self._game_mode_button_row.get_active()
        s.game_mode_keep_apps = self._game_mode_keep_apps_row.get_active()
        s.game_sound_on_gnome = self._game_sound_row.get_active()
        s.gnome_sound_in_game = self._desktop_sound_row.get_active()
        s.maximized_panel_brightness = int(round(
            self._maximized_panel_scales["panel"].get_value()))
        s.smooth_animations = self._smooth_animations_row.get_active()
        s.animation_speed = {
            kind: int(round(self._speed_scales[kind].get_value()))
            for kind in ANIMATION_SPEED_KINDS}
        s.panel_height = int(round(self._panel_height_scale.get_value()))
        s.update_check = self._update_check_row.get_active()
        # Not settings, so they never differ and never produce a flag. Carried so
        # flags_against sees a complete object either way.
        s.update_available = self._applied.update_available
        return s

    def _sync_sensitivity(self):
        """Only the rows that depend on another row in the same tab.

        Every glass row here is the frosted drawer's — on the frosted tab or
        the Blur page — and is named as that drawer's rather than looked up
        through whichever tab is showing.
        """
        # Nothing to keep behind a fullscreen window when no window is blurred.
        self._fullscreen_blur_row.set_sensitive(self._scope() != "none")

        # Only liquid and vibrant take app windows along (glass_style_takes_
        # windows in lib/steps-dconf.sh); tinted and smoked never make window
        # blur static.
        self._liquid_windows_row.set_sensitive(
            self._glass_style_row._ids[self._glass_style_row.get_selected()]
            in ("liquid", "vibrant"))

        # The glass style behind windows makes every window static on one
        # pipeline, and no window blur leaves nothing to choose between. The
        # bars only mean something while the blur is static.
        style = self._glass_style_row._ids[self._glass_style_row.get_selected()]
        maximized = (self._scope() != "none" and not (
            style in ("liquid", "vibrant")
            and self._liquid_windows_row.get_active()))
        self._maximized_blur_row.set_visible(maximized)
        self._maximized_section.set_visible(
            maximized and self._maximized_blur_row.get_active())

    def _mark_dirty(self):
        current = self._current()
        args = current.flags_against(self._applied)
        self._studios[current.glass_mode].set_look(
            self._window_opacity(current.transparency), current.panel_height,
            current.maximized_panel_brightness)
        self._apply.set_sensitive(bool(args) and self._repo is not None
                                  and not self._running)
        self._sync_pending(args)
        self._sync_look_rows(args)
        self._schedule_preview(args)

    def _sync_pending(self, args):
        """The Apply bar's "N changes" popover, and the sidebar's dirty dots.

        Both read off the same flag list flags_against just produced, through
        FLAG_LABELS — a flag it sent that FLAG_LABELS does not know about
        shows nowhere here, which is a label to add rather than a reason for
        this to guess at one.
        """
        pages, labels = set(), []
        for flag in args:
            hit = FLAG_LABELS.get(flag)
            if hit is None:
                continue
            page, label = hit
            pages.add(page)
            if label not in labels:
                labels.append(label)

        for ident, row in self._sidebar_rows.items():
            row._dot.set_visible(ident in pages)

        child = self._pending_list.get_row_at_index(0)
        while child is not None:
            self._pending_list.remove(child)
            child = self._pending_list.get_row_at_index(0)
        self._plan_generation += 1
        if self._plan_timer:
            GLib.source_remove(self._plan_timer)
            self._plan_timer = 0
        if not labels:
            self._pending_button.set_visible(False)
            return
        self._plan_row = Adw.ActionRow(title="Apply will…",
                                       subtitle="Asking the installer")
        self._plan_row.add_css_class("property")
        self._pending_list.append(self._plan_row)
        for label in labels:
            self._pending_list.append(Adw.ActionRow(title=label))
        self._plan_timer = GLib.timeout_add(300, self._ask_plan, list(args),
                                            self._plan_generation)
        self._pending_button.set_label(
            "%d change%s" % (len(labels), "" if len(labels) == 1 else "s"))
        self._pending_button.set_visible(True)

    def _ask_plan(self, args, generation):
        """Ask install.sh which steps this Apply will run (--plan-json).

        The same flags _on_apply will send, through the real classifier and
        fingerprint check, as a dry run that writes nothing. The answer only
        fills the popover's first row; Apply itself never waits for it.
        """
        self._plan_timer = 0
        if self._repo is None:
            return GLib.SOURCE_REMOVE
        argv = ["bash", os.path.join(self._repo, "install.sh"),
                "--settings-only", "--incremental", "--dry-run", "--plan-json",
                "--yes"] + args
        try:
            proc = Gio.Subprocess.new(
                argv, Gio.SubprocessFlags.STDOUT_PIPE
                | Gio.SubprocessFlags.STDERR_SILENCE)
        except GLib.Error:
            return GLib.SOURCE_REMOVE

        def done(proc, res):
            try:
                _ok, out, _err = proc.communicate_utf8_finish(res)
                # The last line: a one-time migration step may print first.
                plan = json.loads((out or "").strip().splitlines()[-1])
            except (GLib.Error, ValueError, IndexError):
                plan = None
            if generation != self._plan_generation or plan is None:
                return
            title, subtitle = plan_summary(plan)
            self._plan_row.set_title(title)
            self._plan_row.set_subtitle(subtitle)

        proc.communicate_utf8_async(None, None, done)
        return GLib.SOURCE_REMOVE

    def _sync_transparency_value(self, scale):
        scale._readout.set_label("%d%%" % round(scale.get_value()))

    def _sync_live_window_opacity(self, percent):
        opacity = int(round(percent / 100.0 * 255))
        try:
            Gio.DBus.session.call(
                "io.github.DevWebeloper.AuraGlass",
                "/io/github/DevWebeloper/AuraGlass",
                "io.github.DevWebeloper.AuraGlass",
                "SetWindowOpacity",
                GLib.Variant("(u)", (opacity,)),
                None,
                Gio.DBusCallFlags.NONE,
                500,
                None,
                None,
                None
            )
        except Exception:
            pass

    def _on_scale_changed(self, scale):
        # Outside the loading guard: the readout has to follow the bar even when
        # the bar was moved by _reload rather than by a hand. The bar that moved
        # rather than a bar this method names: two tabs have one each.
        self._sync_transparency_value(scale)
        if getattr(self, "_p_transparency_scale", None) is not None and scale == self._p_transparency_scale:
            self._sync_live_window_opacity(scale.get_value())
        if self._loading:
            return
        self._mark_dirty()

    def _on_changed(self, row, _param, key):
        if self._loading:
            return
        if isinstance(row, Adw.ComboRow):
            self._sync_subtitle(row)
        # Each pack names its own colours, so choosing one changes what the
        # colour row may offer. Guarded, because refilling moves that row's
        # selection and would otherwise re-enter here.
        if key == "icons":
            family = self._icons_row._ids[self._icons_row.get_selected()]
            color = self._icon_color_row._ids[
                self._icon_color_row.get_selected()]
            self._loading = True
            self._refill_contextual_choice(
                self._icon_color_row, ICON_COLORS.get(family, [ICON_COLOR_FOLLOW]), color,
                "icon_color")
            self._loading = False

        if key == "radius":
            # Any hand-driven change to this page is a chance to re-read the
            # button row, so the figure _button_radius falls back to is never
            # older than the row it stands in for. A preset click or a reload
            # never reaches here — both run under the loading guard above and
            # set it themselves through _set_button_radius.
            self._button_pixels = int(self._radius_rows["button"].get_value())
            self._sync_radius_state()

        if key in ("transparency", "scope", "icons", "glass_style",
                   "liquid_windows", "maximized_blur"):
            self._sync_sensitivity()
        # The scope decides which list is consulted, so it decides which badge
        # is lit. The mode does too, and _on_mode_switched says so there.
        if key == "scope":
            self._rebuild_app_list()
        self._mark_dirty()

    def _reload(self):
        """Re-read the disk and put the widgets back in step with it."""
        self._applied = Settings()
        self._loading = True
        self._accent_row.set_selected(
            self._accent_row._ids.index(self._applied.accent))
        self._load_radius(self._applied)

        # The tab first, then every tab's controls — not only the showing one's.
        # Each was seeded from its own mode's drawer when it was built, Apply
        # can have rewritten any of them, and Revert is a promise about the
        # whole window rather than about the page in front of it.
        self._mode_stack.set_visible_child_name(self._applied.glass_mode)
        # Again by hand, because the line above only emits when the name
        # actually changes and the common reload is the one that lands back on
        # the tab it started on.
        self._sync_mode_banner()
        self._sync_mode_status()

        frosted = self._applied.modes["frosted"]
        self._set_scope(frosted.get("scope", "all")
                        if frosted.get("scope", "all") in BLUR_SCOPES
                        else "all")
        self._transparency_scale.set_value(
            100 if frosted["transparency"] == "0"
            else level_to_percent(frosted["transparency"]))
        self._popup_row.set_active(frosted["popup_blur"])
        self._glass_brightness_scale.set_value(frosted["blur_brightness"])


        performance = self._applied.modes["performance"]
        if hasattr(self, "_p_transparency_scale"):
            self._p_transparency_scale.set_value(
                level_to_percent(performance["transparency"]))

        for mode, tints in self._tints.items():
            drawer = self._applied.modes[mode]
            tints["app"] = drawer["app_tint"]
            tints["shell"] = drawer["shell_tint"]
            tints["dock"] = drawer["dock_tint"]
            tints["panel"] = drawer["panel_tint"]
            tints["maximized"] = drawer["maximized_panel_tint"]
            self._studios[mode].reload()
            if mode in self._strength_scales:
                self._strength_scales[mode].set_value(drawer["blur_strength"])
        # After the main bars, which a following surface reads its value off.
        for (sid, kind), row in self._surface_rows.items():
            self._load_surface_row(row, {
                "strength": frosted["surface_strength"][sid],
                "brightness": frosted["surface_brightness"][sid],
                "opacity": frosted["popup_opacity"]}[kind])
        self._maximized_opacity_scale.set_value(frosted["maximized_opacity"])

        # In place rather than rebound: the per-app page's rows read
        # self._allow / self._block straight off this window on every rebuild,
        # and Settings.flags_against is handed the same two objects, so a
        # fresh list here would leave both looking at the old one.
        self._allow[:] = self._applied.allow
        self._block[:] = self._applied.block
        family, color = split_icons(self._applied.icons)
        self._refill_contextual_choice(
            self._icons_row, get_icon_packs(), family, "icons")
        self._refill_contextual_choice(
            self._icon_color_row, ICON_COLORS.get(family, [ICON_COLOR_FOLLOW]), color, "icon_color")
        self._refill_contextual_choice(
            self._cursors_row, get_cursor_packs(), self._applied.cursors, "cursors")
        self._cursor_size_row.set_value(self._applied.cursor_size)
        self._font_row.set_selected(
            self._font_row._ids.index(self._applied.font))
        self._refill_contextual_choice(
            self._window_buttons_row, WINDOW_BUTTON_LAYOUTS,
            self._applied.window_buttons, "window_buttons")
        self._refill_contextual_choice(
            self._titlebutton_style_row, TITLEBUTTON_STYLES,
            self._applied.titlebutton_style, "titlebutton_style")
        self._refill_contextual_choice(
            self._quick_settings_size_row, QUICK_SETTINGS_SIZES,
            self._applied.quick_settings_size, "quick_settings_size")
        self._refill_contextual_choice(
            self._glass_style_row, GLASS_STYLES,
            self._applied.glass_style, "glass_style")
        self._liquid_windows_row.set_active(self._applied.liquid_windows)
        self._fullscreen_blur_row.set_active(self._applied.fullscreen_blur)
        self._maximized_blur_row.set_active(self._applied.maximized_blur == "static")
        self._osd_device_name_row.set_active(self._applied.osd_device_name)
        self._osd_style_row.set_selected(
            self._osd_style_row._ids.index(self._applied.osd_style))
        self._osd_opacity_scale.set_value(
            self._applied.modes["frosted"]["osd_opacity"])
        self._set_osd_tint(self._applied.modes["frosted"]["osd_tint"])
        self._system_icons_row.set_selected(
            self._system_icons_row._ids.index(self._applied.system_icons))
        self._window_menu_row.set_active(self._applied.window_menu)
        self._top_bar_icon_row.set_active(self._applied.top_bar_icon)
        self._game_mode_button_row.set_active(self._applied.game_mode_button)
        self._game_mode_keep_apps_row.set_active(
            self._applied.game_mode_keep_apps)
        self._game_sound_row.set_active(self._applied.game_sound_on_gnome)
        self._desktop_sound_row.set_active(self._applied.gnome_sound_in_game)
        self._update_game_mode_tab()
        self._maximized_panel_scales["panel"].set_value(
            self._applied.maximized_panel_brightness)
        self._smooth_animations_row.set_active(self._applied.smooth_animations)
        for kind in ANIMATION_SPEED_KINDS:
            self._speed_scales[kind].set_value(
                self._applied.animation_speed[kind])
        self._panel_height_scale.set_value(self._applied.panel_height)
        self._update_check_row.set_active(self._applied.update_check)
        self._loading = False
        self._rebuild_app_list()
        self._sync_sensitivity()
        self._mark_dirty()

    # ---- updates ----------------------------------------------------------

    def _sync_updates(self):
        """Put the version row and the Install button in step with the disk."""
        version = installed_version(self._repo)
        pending = self._applied.update_available
        blockers = update_blockers(self._repo) if pending else []

        # Which line this is says what a version even means here, so it is said
        # plainly rather than left to be inferred from a version string that
        # happens to have an @ in it. Someone testing a branch should be able to
        # tell at a glance that they are not running a release, and how to stop.
        package = packaged(self._repo)
        if package:
            self._version_row.set_title("Package")
            self._updates_group.set_description(
                "Installed from the %s package. Update it with your package "
                "manager."
                % package[0])
        elif is_test_build(self._repo):
            self._version_row.set_title("Test build")
            self._updates_group.set_description(
                "On the branch %s, not a release. Install a release below to "
                "go back." % current_branch(self._repo))
        else:
            self._version_row.set_title("Version")
            self._updates_group.set_description(
                "Checks for new releases. Never installs on its own.")

        if version is None:
            self._version_row.set_subtitle(
                "Not on a release")
        elif pending:
            # On a test build both sides carry the same branch@ prefix, and the
            # branch is already named in the title and the description above. Two
            # more copies of it in one line is the same fact four times over, so
            # the one being offered is shown as the commit it is.
            offered = pending
            if version.rpartition("@")[0] and \
                    pending.startswith(version.rpartition("@")[0] + "@"):
                offered = pending.rpartition("@")[2]
            self._version_row.set_subtitle("%s — %s is available"
                                           % (version, offered))
        else:
            self._version_row.set_subtitle("%s — up to date" % version)

        self._check_button.set_sensitive(self._repo is not None)
        self._update_button.set_visible(bool(pending))

        if pending and blockers:
            # Shown rather than hidden. Someone whose install cannot be updated
            # from here should find out why the button is off, not wonder
            # whether the update notification was wrong.
            self._version_row.set_subtitle(
                "%s\n%s" % (self._version_row.get_subtitle(), blockers[0]))
            self._update_button.set_sensitive(False)
        elif pending:
            self._update_button.set_sensitive(not self._running)

    # ---- the release list -------------------------------------------------

    def _refresh_updates(self, fetch):
        """Re-read the release list, off the main thread, and redraw it.

        fetch goes to the network (origin's refs and GitHub's notes) first. A
        thread rather than the async subprocess calls used elsewhere because a
        listing is a dozen git calls and an HTTP request in a row, and none of
        them may stall the window while the network is slow.
        """
        repo = self._repo
        if not repo or packaged(repo):
            self._render_updates(None)
            return
        if self._updates_loading:
            # The local read the window opens with is often still running when
            # the page is first shown. Its fetch goes next rather than nowhere.
            self._updates_fetch_queued = self._updates_fetch_queued or fetch
            return
        self._updates_loading = True
        self._browse_refresh.set_sensitive(False)
        if fetch:
            self._browse_status.set_label("Checking for releases…")

        def work():
            try:
                data = updates_snapshot(repo, fetch)
            except Exception as exc:  # a listing must never take the window down
                data = {"error": str(exc)}
            GLib.idle_add(done, data)

        def done(data):
            self._updates_loading = False
            self._browse_refresh.set_sensitive(True)
            if fetch:
                self._updates_fetched = True
            # Notes are only read when fetching. A local re-read keeps the ones
            # the last fetch brought rather than dropping back to commits.
            if self._updates_data and data.get("notes") is None:
                data["notes"] = self._updates_data.get("notes")
            self._updates_data = data
            self._render_updates(data)
            if self._updates_fetch_queued:
                self._updates_fetch_queued = False
                self._refresh_updates(True)
            return GLib.SOURCE_REMOVE

        threading.Thread(target=work, daemon=True).start()

    def _render_updates(self, data):
        for listbox in (self._release_list, self._history_list):
            while (child := listbox.get_first_child()) is not None:
                listbox.remove(child)
        self._release_rows = {}

        if data is None or "error" in data:
            package = packaged(self._repo)
            if package:
                text = ("Installed from the %s package — releases come through "
                        "your package manager." % package[0])
            elif data and "error" in data:
                text = "Could not read the releases: %s" % data["error"]
            else:
                text = "No git checkout to list releases from."
            self._browse_status.set_label(text)
            self._browse_stack.set_visible(False)
            return
        self._browse_stack.set_visible(True)

        status = []
        if data["fetched"] is False:
            status.append("Could not reach the remote — showing what this "
                          "checkout already knows.")
        if data["dirty"]:
            status.append("The checkout has local edits. Installing stashes "
                          "them first (git stash list to get them back).")
        if not data["releases"]:
            status.append("No releases yet — press refresh to fetch them.")
        self._browse_status.set_label(" ".join(status))
        self._browse_status.set_visible(bool(status))

        notes = data.get("notes") or {}
        head = data["head"]

        if data["test"]:
            test = data["test"]
            installed = test["behind"] == 0
            row = self._release_row(
                title=test["branch"],
                subtitle=("Test build · %s" % test["short"]) + (
                    "" if installed else " · %d new commit%s"
                    % (test["behind"], "" if test["behind"] == 1 else "s")),
                pills=[("Installed", "installed")] if installed else [],
                body=changes_markup(test["changes"],
                                         "Nothing new on this branch."),
                target=test["branch"], installed=installed)
            self._release_list.append(row)

        # Only the newest version can be installed, and the newest is always
        # main's tip: a release when it is tagged, a tag (v0.3.5+N) when it is
        # not. Everything older is there to read, not to install.
        tip = data["main"]["tip"] if data["main"] else None
        # On a test branch the branch row is what is installed, even when the
        # branch sits on the same commit as one of main's: two Installed badges
        # would say the checkout is on both lines at once. Main's newest then
        # shows Install, which is how a tester goes back to the released line.
        if data["test"]:
            head = None

        # Of the tags (v0.3.5+N), only main's tip: its changelog holds every
        # commit since the newest release, so the older tags would only repeat
        # parts of it.
        tags = data["main"]["tags"] if data["main"] else []
        shown_tags = [t for t in tags[:1] if t["sha"] == tip]
        # One list, newest first by date, tags and releases side by side.
        entries = [(t["time"], self._tag_row(t, head, tip)) for t in shown_tags]

        # Five, newest first, and the installed one too when it is older — a
        # list of every version ever cut buries the two people look for.
        releases = data["releases"]
        shown = releases[:SHOWN_VERSIONS] + [
            r for r in releases[SHOWN_VERSIONS:] if head == r["sha"]]
        for rel in shown:
            tag = rel["tag"]
            installed = head == rel["sha"]
            # One badge at most: three side by side read as a puzzle. What is
            # installed is the answer people look for first; failing that, which
            # one is newest.
            pills = [("Installed", "installed")] if installed else \
                [("Latest", "latest")] if rel["sha"] == tip else []
            title, body = notes.get(tag, ("", ""))
            # Release titles open with their own tag, which is already the
            # row's title; "v0.3.5 — Hex & Sticky" under "v0.3.5" says it twice.
            own_tag = r"^%s\s*[—–:-]?\s*" % re.escape(tag)
            title = re.sub(own_tag, "", title)
            subject = re.sub(own_tag, "", rel["subject"])
            if body.strip():
                markup = markdown_markup(body)
            else:
                markup = changes_markup(rel["changes"])
            row = self._release_row(
                title=tag,
                subtitle=" · ".join(x for x in (
                    "Release", rel["date"], title or subject) if x),
                pills=pills, body=markup, target="main", installed=installed,
                link=("https://github.com/%s/releases/tag/%s"
                      % (data["slug"], tag)) if data["slug"] else None,
                can_install=rel["sha"] == tip)
            entries.append((rel["time"], row))
            self._release_rows[tag] = row

        for _time, row in sorted(entries, key=lambda e: e[0], reverse=True):
            self._release_list.append(row)

        for line in data["history"]:
            self._history_list.append(self._history_row(line, head))

    def _tag_row(self, tag, head, tip):
        """One tag (a commit on main): opens into what it changed. Only the
        newest has Install."""
        # A merge's own subject ("Merge branch ...") says nothing; the first
        # change it brought in says what it was.
        subjects = [tag["subject"]]
        if tag["subject"].startswith("Merge "):
            subjects = tag.get("changes", []) + subjects
        change = next((c for c in map(humanize_change, subjects) if c), None)
        installed = tag["sha"] == head
        return self._release_row(
            title=tag["name"],
            subtitle="Tag · %s · %s" % (tag["date"],
                                       change[1] if change else tag["subject"]),
            pills=[("Installed", "installed")] if installed else
                  [("Latest", "latest")] if tag["sha"] == tip else [],
            body=changes_markup(tag.get("changes", [tag["subject"]]),
                                "Housekeeping only — nothing you would see."),
            target="main", installed=installed, can_install=tag["sha"] == tip)

    def _release_row(self, title, subtitle, pills, body, target, installed,
                     link=None, can_install=True):
        """One version: its name and badge, and a click opens what changed.

        The newest, when it is not installed yet, wears Install on the row
        itself rather than a Latest badge — the button is the news. Not when
        it is the update on offer: the Version row above has that Install.
        """
        row = Adw.ExpanderRow(title_lines=1, subtitle_lines=1)
        plain_row(row, title, subtitle)
        # A test build's update is named branch@commit, its row only branch.
        pending = self._applied.update_available or ""
        offer = (can_install and not installed
                 and title not in (pending, pending.rpartition("@")[0]))
        if offer:
            pills = [p for p in pills if p[1] != "latest"]
            button = Gtk.Button(label="Install", valign=Gtk.Align.CENTER)
            button.add_css_class("suggested-action")
            button.connect("clicked", lambda _b: self._confirm_install(
                target, False, title))
            row.add_suffix(button)
        for text, kind in pills:
            pill = Gtk.Label(label=text, valign=Gtk.Align.CENTER)
            pill.add_css_class("aura-pill")
            pill.add_css_class(kind)
            row.add_suffix(pill)

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12,
                      margin_top=12, margin_bottom=12, margin_start=12,
                      margin_end=12)
        box.append(notes_view(body))

        actions = Gtk.Box(spacing=8, halign=Gtk.Align.END)
        if link:
            actions.append(Gtk.LinkButton(uri=link, label="View on GitHub"))
        if can_install and installed:
            button = Gtk.Button(label="Reinstall", valign=Gtk.Align.CENTER)
            button.connect("clicked", lambda _b: self._confirm_install(
                target, True, title))
            actions.append(button)
        if actions.get_first_child() is not None:
            box.append(actions)

        holder = Gtk.ListBoxRow(activatable=False, selectable=False,
                                child=box)
        row.add_row(holder)
        return row

    def _history_row(self, line, head):
        """One line of the graph: a commit to click, or a connector."""
        graph = Gtk.Label(label=line["graph"], xalign=0,
                          valign=Gtk.Align.START)
        graph.add_css_class("monospace")
        graph.add_css_class("aura-graph")
        box = Gtk.Box(spacing=10, margin_start=12, margin_end=12)
        box.append(graph)
        if "sha" not in line:
            return Gtk.ListBoxRow(activatable=False, selectable=False,
                                  child=box)

        text = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, hexpand=True,
                       margin_top=6, margin_bottom=6)
        subject = Gtk.Label(label=line["subject"], xalign=0,
                            ellipsize=Pango.EllipsizeMode.END)
        meta = Gtk.Label(label="%s · %s" % (line["short"], line["date"]),
                         xalign=0)
        meta.add_css_class("caption")
        meta.add_css_class("dim-label")
        text.append(subject)
        text.append(meta)
        box.append(text)
        if line["sha"] == head:
            pill = Gtk.Label(label="Installed", valign=Gtk.Align.CENTER)
            pill.add_css_class("aura-pill")
            pill.add_css_class("installed")
            box.append(pill)
        for tag in line["tags"]:
            pill = Gtk.Label(label=tag, valign=Gtk.Align.CENTER)
            pill.add_css_class("aura-pill")
            pill.add_css_class("latest")
            box.append(pill)
        row = Gtk.ListBoxRow(child=box)
        row._line = line
        return row

    def _on_browse_switched(self, switcher, _param):
        self._browse_stack.set_visible_child_name(switcher.get_active_name())

    def _on_history_row(self, _list, row):
        """A tagged commit opens its release; any other says which one has it."""
        line = getattr(row, "_line", None)
        if line is None:
            return
        tag = line["tags"][0] if line["tags"] else \
            first_release_with(self._repo, line["sha"])
        if line["tags"] and tag in self._release_rows:
            self._browse_switcher.set_active_name("releases")
            self._release_rows[tag].set_expanded(True)
            self._release_rows[tag].grab_focus()
            return
        body = git_out(self._repo, "log", "-1", "--format=%b",
                       line["sha"]) or ""
        where = ("First released in %s." % tag) if tag else \
            "Not in a release yet — install main to get it."
        dialog = AlertWindow(
            heading=line["subject"],
            body="%s · %s\n\n%s%s" % (line["short"], line["date"],
                                     body.strip() + "\n\n" if body.strip()
                                     else "", where))
        dialog.add_response("close", "Close")
        dialog.add_response("open", "Open %s" % tag if tag else "Open main")
        dialog.set_response_appearance("open", Adw.ResponseAppearance.SUGGESTED)
        dialog.set_default_response("open")
        dialog.set_close_response("close")

        def answered(_d, response):
            if response != "open":
                return
            self._browse_switcher.set_active_name("releases")
            target = self._release_rows.get(tag) if tag else \
                self._release_list.get_row_at_index(0)
            if target is not None:
                target.set_expanded(True)
                target.grab_focus()

        dialog.connect("response", answered)
        open_over(dialog, self)

    def _confirm_install(self, target, installed, name=None):
        """Say what Install is about to do to the checkout, then do it.

        name is what the version is called in the list (v0.3.6, v0.3.5+16)
        when target is main's tip, which is the only version offered.
        """
        blockers = update_blockers(self._repo)
        if blockers:
            self._toasts.add_toast(Adw.Toast(title=blockers[0]))
            return
        branch = target in RELEASE_BRANCHES or not RELEASE_TAG.match(target)
        what = name or (("the newest commit on %s" % target) if branch
                        else target)
        body = ("Switches the checkout to %s and runs the full installer in a "
                "terminal." % what)
        if git_out(self._repo, "status", "--porcelain"):
            body += (" Your local edits in the checkout are stashed first — "
                     "git stash pop brings them back.")
        if branch and name is None:
            body += (" Commits of your own on %s are kept on a backup branch."
                     % target)
        dialog = AlertWindow(
            heading=("Reinstall %s?" if installed else "Install %s?")
            % (name or target),
            body=body)
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("install", "Reinstall" if installed else "Install")
        dialog.set_response_appearance("install",
                                       Adw.ResponseAppearance.SUGGESTED)
        dialog.set_default_response("install")
        dialog.set_close_response("cancel")
        dialog.connect("response", lambda _d, r: r == "install"
                       and self._run_update(target))
        open_over(dialog, self)

    def _on_check_updates(self, _button):
        self._check_button.set_sensitive(False)
        self._check_button.set_label("Checking…")
        self._refresh_updates(True)

        checker = os.path.join(os.path.expanduser("~/.local/bin"),
                               "aura-glass-update-check")
        if not os.path.exists(checker):
            checker = os.path.join(self._repo or "", "bin",
                                   "aura-glass-update-check")

        def done(proc, res):
            try:
                proc.wait_finish(res)
                status = proc.get_exit_status() if proc.get_if_exited() else 1
            except GLib.Error:
                status = 1
            self._check_button.set_label("Check now")
            # Re-read rather than trust an exit code: the checker's whole output
            # for the window is the state file it leaves behind. Only the
            # update field: replacing self._applied whole would move the
            # applied mode under tabs and banners that did not move with it.
            before = self._applied.update_available
            self._applied.update_available = Settings().update_available
            self._sync_updates()
            # The list was fetched alongside the checker and usually lands
            # first, when no update was on offer yet, so its newest row wore an
            # Install of its own. Redrawn now it hands that to the Version row.
            if self._applied.update_available != before and \
                    self._updates_data and not self._updates_loading:
                self._render_updates(self._updates_data)
            self._check_button.set_sensitive(True)
            # 1 is the checker's "could not tell" (offline, no tag, no
            # checkout) — not an answer, so not "Up to date" either.
            if self._applied.update_available:
                title = "%s is available" % self._applied.update_available
            elif status == 1:
                title = "Could not check for updates — offline?"
            else:
                title = "Up to date"
            self._toasts.add_toast(Adw.Toast(title=title))

        try:
            proc = Gio.Subprocess.new(
                ["bash", checker],
                Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE)
        except GLib.Error as exc:
            self._check_button.set_label("Check now")
            self._check_button.set_sensitive(True)
            self._toasts.add_toast(Adw.Toast(title="Could not check: %s"
                                             % exc.message))
            return
        proc.wait_async(None, done)

    def _on_install_update(self, _button):
        if self._running:
            self._toasts.add_toast(Adw.Toast(
                title="Another installer operation is already running"))
            return
        if self._repo is None:
            self._banner_missing_repo()
            return
        if self._preview_active or self._preview_proc is not None or \
                self._preview_timer or self._preview_terminal_requested:
            self._toasts.add_toast(Adw.Toast(
                title="Apply or revert the live preview before updating"))
            return
        blockers = update_blockers(self._repo)
        if blockers:
            self._sync_updates()
            self._toasts.add_toast(Adw.Toast(title=blockers[0]))
            return
        # A test build's offer is branch@sha, and its branch is what to install.
        # On the released line the offer is a release or a tag (v0.3.6,
        # v0.3.5+16), and either one is main's tip.
        #
        # Straight to the update window, without _confirm_install's question:
        # pressing Install update is the answer. What that dialog explained
        # (local edits stashed, local commits kept on a backup branch) is
        # printed in the window's log as aura-glass-update does it. Picking a
        # version from the Releases list still asks, because it may go back.
        pending = self._applied.update_available or ""
        branch = pending.rpartition("@")[0]
        if branch:
            self._run_update(branch)
        else:
            self._run_update("main", pending or None)

    def _run_update(self, target, name=None):
        """Hand target to bin/aura-glass-update in a terminal.

        The installed copy when there is one: it is outside the checkout the
        update rewrites. The repository's own is the fallback, and is safe too —
        it runs from a main() it has read in full before the checkout moves.

        A terminal rather than this window's log for the reasons that always
        applied: git can ask for credentials, and an update that touches the
        login screen or a missing package for sudo.
        The update-available memo goes only once the install finished, so the
        window stops offering what it just did.
        """
        if self._running:
            self._toasts.add_toast(Adw.Toast(
                title="Another installer operation is already running"))
            return
        if self._preview_active or self._preview_proc is not None or \
                self._preview_timer or self._preview_terminal_requested:
            self._toasts.add_toast(Adw.Toast(
                title="Apply or revert the live preview before updating"))
            return
        updater = os.path.join(os.path.expanduser("~/.local/bin"),
                               "aura-glass-update")
        if not os.path.exists(updater):
            updater = os.path.join(self._repo, "bin", "aura-glass-update")

        # The update window's run directory: the changelog this window reads
        # now, and the events and log aura-glass-update and the installer
        # write into (lib/progress.sh). In the runtime dir, not $CONF_DIR: it
        # is this update's, and the session's end is the right time to lose it.
        run_dir = None
        try:
            run_dir = tempfile.mkdtemp(prefix="aura-glass-update-",
                                       dir=GLib.get_user_runtime_dir())
            for name_ in ("events", "log"):
                open(os.path.join(run_dir, name_), "w").close()
            notes = (self._updates_data or {}).get("notes") or {}
            with open(os.path.join(run_dir, "changelog.json"), "w") as handle:
                json.dump({"from": installed_version(self._repo) or "",
                           "to": name or target,
                           "sections": update_changelog(self._repo, target,
                                                        notes)}, handle)
        except OSError as exc:
            print("aura-glass: no update window: %s" % exc, file=sys.stderr)
            run_dir = None

        script = "bash %s %s\n" % (GLib.shell_quote(updater),
                                   GLib.shell_quote(target))
        # Opened by aura-glass-update, not here, so a release from before it
        # did that still gets the password prompt in front of its window.
        window = self._update_window_path()
        if run_dir and window:
            script = "AURA_GLASS_PROGRESS_DIR=%s AURA_GLASS_UPDATE_WINDOW=%s %s" % (
                GLib.shell_quote(run_dir), GLib.shell_quote(window), script)
        if self.run_in_terminal(script, "Theme update"):
            self._version_row.set_subtitle(
                "Updating — see the update window")
            self._apply_status.remove_css_class("error")
            self._apply_status.set_label(
                "Updating — see the update window")

    def _update_window_path(self):
        """gui/aura_glass_install_progress.py, for aura-glass-update to open.

        The copy beside this file first — the checkout's is about to be moved
        by the update.
        """
        here = os.path.dirname(os.path.abspath(__file__))
        for folder in (here, os.path.join(self._repo or "", "gui")):
            window = os.path.join(folder, "aura_glass_install_progress.py")
            if os.path.exists(window):
                return window
        return None

    def _on_reapply_settings(self, _button):
        if self._running:
            self._toasts.add_toast(Adw.Toast(
                title="Another installer operation is already running"))
            return
        if self._repo is None:
            self._banner_missing_repo()
            return
        if self._preview_active or self._preview_proc is not None or \
                self._preview_timer or self._preview_terminal_requested:
            self._toasts.add_toast(Adw.Toast(
                title="Apply or revert the live preview before repairing"))
            return

        cmd = self._install_cmd("--settings-only")
        if self.run_in_terminal(cmd, "Reapply settings"):
            self._apply_status.remove_css_class("error")
            self._apply_status.set_label(
                "Reapplying in a terminal")

    def _on_reset_defaults(self, _button):
        if self._running:
            self._toasts.add_toast(Adw.Toast(
                title="Another installer operation is already running"))
            return
        if self._repo is None:
            self._banner_missing_repo()
            return
        if self._preview_active or self._preview_proc is not None or \
                self._preview_timer or self._preview_terminal_requested:
            self._toasts.add_toast(Adw.Toast(
                title="Apply or revert the live preview before resetting"))
            return
        dialog = AlertWindow(
            heading="Reset the theme to its defaults?",
            body="All your choices are cleared, everything is reinstalled and "
                 "the setup wizard opens. Cancel the wizard to keep things as "
                 "they are. Old choices are saved in %s." % os.path.join(
                     CONF_DIR, "backups", "reset-<time>"))
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("reset", "Reset")
        dialog.set_response_appearance("reset",
                                       Adw.ResponseAppearance.DESTRUCTIVE)
        dialog.set_default_response("cancel")
        dialog.set_close_response("cancel")

        def answered(_d, response):
            if response != "reset":
                return
            # --reset moves the memos aside before anything reads them, --force
            # reinstalls what is already there (core.ini included), and
            # --interactive opens the wizard despite the other flags. In a
            # terminal, because the wizard's text fallback and sudo need one.
            if self.run_in_terminal(
                    self._install_cmd("--reset --force --gui --interactive"),
                    "Reset to defaults"):
                self._apply_status.remove_css_class("error")
                self._apply_status.set_label(
                    "Resetting in a terminal")

        dialog.connect("response", answered)
        open_over(dialog, self)

    # ---- actions ----------------------------------------------------------

    def _banner_missing_repo(self):
        self._toasts.add_toast(Adw.Toast(
            title="The aura-glass checkout is gone — nothing to apply with",
            timeout=0))

    def _open_gnome_appearance(self, _button):
        # The panel that actually owns the accent. If gnome-control-center is not
        # there the launch simply fails, which is the same outcome as any other
        # missing app and needs no special case.
        Gio.AppInfo.launch_default_for_uri("gnome-control-center://background",
                                           None)

    def _on_apply(self, _button):
        args = self._current().flags_against(self._applied)
        if not args or self._repo is None:
            return
        if self._preview_terminal_requested:
            self._toasts.add_toast(Adw.Toast(
                title="A preview operation is already finishing"))
            return
        if self._preview_timer:
            GLib.source_remove(self._preview_timer)
            self._preview_timer = 0
        self._preview_terminal_requested = True
        if self._preview_proc is not None:
            self._run_started("Waiting for the preview to finish…")
        self._preview_queue.request_terminal("apply", tuple(args))

    def _start_apply(self, args, generation):
        # The preview's CSS providers stay on the display until Apply finishes:
        # removing them here would drop the window back to the gtk.css GTK read at
        # startup, and the installer's GTK refresh is skipped when the preview
        # already wrote the same file. done() reloads them from the final file.
        installer = installer_argv(self._repo, args)
        if self._preview_session is None:
            argv = installer
        else:
            argv = ["bash", os.path.join(self._repo, "bin",
                                           "aura-glass-preview"),
                    "commit", "--session", self._preview_session, "--"] + installer
        self._run_started(
            "Undoing the last change…" if args[0] == "--undo-look"
            else "Loading the look…" if is_look_run(args)
            else "Applying what changed…")
        log_append(self._apply_log, "$ " + " ".join(argv[1:]))

        def done(ok, message):
            if self._preview_generation != generation:
                return
            self._preview_terminal_requested = False
            # Read once and cleared here regardless of outcome: a failed
            # Apply started from the close dialog leaves the window open on
            # the error rather than closing over it, and the flag must not
            # still be armed for whichever Apply comes next.
            close_after = self._close_after_apply
            self._close_after_apply = False
            # finish() in a finally, and _run_finished too: PreviewQueue holds
            # its slot until finish(), and _running is what greys Apply out.
            # An error in _reload or the toast used to skip both, and the
            # window stayed on "Applying…" with Apply dead until it was closed.
            try:
                if not ok:
                    failed = "install.sh failed"
                    if message:
                        failed = "%s — %s" % (failed, message)
                    # A failed Load or Undo can have moved memos before it put
                    # the old ones back, so the window reads the disk again
                    # instead of trusting what it showed before.
                    try:
                        if is_look_run(args):
                            self._reload()
                    finally:
                        self._run_finished(False, failed)
                    self._toasts.add_toast(Adw.Toast(
                        title="Could not apply — see the details"))
                    return
                # The disk first, then the verdict: _reload puts every row back
                # in step with what was actually installed, and _run_finished
                # ends by asking whether there is anything left to apply.
                said = self._applied_message()
                # commit removed the preview journal along with the marker, so
                # the window must stop describing a preview before _reload
                # reaches _mark_dirty.  Otherwise its no-pending-changes path
                # asks for a Revert while this Apply still owns PreviewQueue;
                # that request is intentionally dropped, but it leaves the
                # terminal-request flag raised and makes the next Apply look
                # permanently busy.
                self._preview_active = False
                self._preview_session = None
                self._sync_preview_bar()
                try:
                    self._reload()
                    # the final gtk.css, so this window wears what was installed
                    self._reload_preview_css()
                finally:
                    self._run_finished(True, said)
                self._toasts.add_toast(Adw.Toast(title=said))
                if close_after:
                    self.destroy()
            finally:
                self._preview_queue.finish(generation)

        stream_command(argv, self._run_line, done)


class Application(Adw.Application):
    """HANDLES_COMMAND_LINE rather than DEFAULT_FLAGS, so a second launch hands
    its argv to this running instance's do_command_line instead of starting a
    second process that GApplication would then just hand off anyway. --page is
    the one option this reads: the settings window raised on the page that
    launched it, rather than on whatever page a previous session left open.
    """

    def __init__(self):
        super().__init__(application_id=APP_ID,
                         flags=Gio.ApplicationFlags.HANDLES_COMMAND_LINE)
        self._requested_page = None
        self._whats_new_checked = False
        self.add_main_option(
            "page", 0, GLib.OptionFlags.NONE, GLib.OptionArg.STRING,
            "Open directly on this page (e.g. apps)", "IDENT")

    def do_command_line(self, command_line):
        options = command_line.get_options_dict().end().unpack()
        self._requested_page = options.get("page")
        self.activate()
        return 0

    def do_activate(self):
        # By type rather than get_active_window: every popup is a real window
        # of this application now, and the active one is whichever of them the
        # user is looking at. Presenting that would raise a modal sheet in
        # answer to someone asking for the settings.
        win = next((w for w in self.get_windows() if isinstance(w, Window)),
                   None)
        if win is None:
            # Before the first widget, not after: a provider added later would
            # restyle the preset cards in front of the user.
            install_css()
            win = Window(self, find_repo())
        page, self._requested_page = self._requested_page, None
        if page and page in win._sidebar_rows:
            win._sidebar.select_row(win._sidebar_rows[page])
        win.present()
        # Once per process, after the window is up, so it opens over a window
        # that is already there rather than ahead of it.
        if not self._whats_new_checked:
            self._whats_new_checked = True
            GLib.idle_add(self._show_whats_new_once, win)

    def _show_whats_new_once(self, win):
        if (os.path.isdir(CONF_DIR)
                and read_memo("whats-new-seen") != WHATS_NEW_ID
                and not win._running
                and not win._preview_terminal_requested):
            win._open_whats_new(auto=True)
        return GLib.SOURCE_REMOVE


def main():
    if not os.path.isdir(CONF_DIR):
        print("aura-glass is not installed — %s does not exist.\n"
              "Run ./install.sh first." % CONF_DIR, file=sys.stderr)
        return 1
    return Application().run(sys.argv)


if __name__ == "__main__":
    sys.exit(main())
