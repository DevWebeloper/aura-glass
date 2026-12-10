# shellcheck shell=bash
# aura-glass — the dconf preset, and the gsettings that go with it.
#
# dconf/core.ini holds the preset so it stays readable in one file. What cannot
# live there is anything whose right value depends on the machine or on a flag,
# because dconf load rewrites the whole section on every run — so a flagless
# re-install would quietly undo a deliberate choice. Those keys are written
# afterwards by the apply_* functions here, several of which remember the answer
# in $CONF_DIR for exactly that reason.
#
# Sourced by install.sh.

# The keys a glass mode owns are exactly the ones dconf/solid.ini sets: every
# Blur My Shell component's blur switch and the OSD alpha.
# A fresh install gets them from loading the preset, but an existing install
# skips the preset to keep the user's own extension settings — so on that path
# a mode switch used to move only the three components an apply_* below owns
# (popup, notification, applications) and leave the panel, overview, folders,
# lock screen, window list, screenshot and dock in the previous mode.
#
# Prints "section/key<TAB>value" for each owned key: solid.ini's value when
# blur is off, core.ini's value for the same key when it is on.
mode_owned_dconf_keys() {
    python3 - "$REPO_ROOT/dconf/solid.ini" "$REPO_ROOT/dconf/core.ini" "$1" <<'PY'
import configparser
import sys


def load(path):
    parser = configparser.ConfigParser(interpolation=None, strict=False)
    parser.optionxform = str
    parser.read(path, encoding="utf-8")
    return parser


solid, core, blur = load(sys.argv[1]), load(sys.argv[2]), sys.argv[3]
for section in solid.sections():
    for key, value in solid.items(section):
        if blur == "1":
            if not core.has_option(section, key):
                continue
            value = core.get(section, key)
        print("%s/%s\t%s" % (section, key, value))
PY
}

# Performance always gets its keys — they are the mode's whole promise of no
# blur cost, and a user's own blur settings have nothing to say while blur is
# off. Frosted gets core.ini's values back only on the way in from another
# mode, so a per-component choice made inside frosted (say, no lock screen
# blur) survives an ordinary retune.
sync_mode_owned_keys() {
    local want="${WANT_BLUR:-1}" previous target key value
    previous="$(cat "$CONF_DIR/glass-mode" 2>/dev/null || true)"
    target="$(glass_mode_from_state)"
    if [ "$want" = 1 ] && [ "${previous:-frosted}" = "$target" ]; then
        return 0
    fi
    while IFS="$(printf '\t')" read -r key value; do
        [ -n "$key" ] || continue
        run dconf write "/org/gnome/shell/extensions/$key" "$value"
    done < <(mode_owned_dconf_keys "$want")
    if [ "$want" = 1 ]; then
        ok "frosted mode's blur components restored from the preset"
    else
        ok "every blur component off for performance mode"
    fi
}

# merge_dconf_preset <ini> [skip-ini] — bring a preset's fixes to an install
# that already has its own settings, without loading the preset over them.
#
# An update skips `dconf load` so the user's own extension settings survive,
# which also meant a value this project fixed in a preset never reached anyone
# who had installed before the fix (only --force did, by resetting everything).
# Here a key is written only when the user cannot have chosen what it holds:
# it is missing, or it holds a value some release of this preset shipped for
# that key. A value no release ever shipped was set by the user and is kept.
#
# What has been shipped is kept in $CONF_DIR/dconf-shipped, every value each
# key has been loaded or merged at. An install from before that file existed
# has no record, so its first merge reads the preset's git history instead;
# without git, only missing keys are filled that once.
#
# Keys in skip-ini (solid.ini for core.ini) are left to sync_mode_owned_keys:
# a frosted user's per-component blur switch is a choice even when it matches
# what performance once shipped. Values are compared parsed, so the 0.6 a
# preset says and the 0.59999999999999998 dconf prints are the same value.
#
# Prints "section/key<TAB>value" for each key to write.
merge_dconf_preset() {
    local ini="$1" skip="${2:-}" record=0
    remembering && record=1
    python3 - "$REPO_ROOT" "$ini" "$skip" "$CONF_DIR/dconf-shipped" "$record" <<'PY'
import configparser, os, subprocess, sys

repo, ini, skip, shipped_path, record = sys.argv[1:6]
try:
    from gi.repository import GLib
except Exception:
    GLib = None


def parse(text):
    p = configparser.ConfigParser(interpolation=None, strict=False)
    p.optionxform = str
    try:
        p.read_string(text)
    except configparser.Error:
        return {}
    return {"%s/%s" % (s, k): v for s in p.sections() for k, v in p.items(s)}


def norm(value):
    value = value.strip()
    if GLib is not None:
        try:
            return repr(GLib.Variant.parse(None, value, None, None).unpack())
        except Exception:
            pass
    return value


def read(path):
    try:
        with open(path, encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        return ""


preset = parse(read(os.path.join(repo, ini)))
owned = set(parse(read(os.path.join(repo, skip)))) if skip else set()
prefix = ini + "\t"
shipped, raw = {}, {}


def remember(key, value):
    want = norm(value)
    if want in shipped.setdefault(key, set()):
        return False
    shipped[key].add(want)
    raw.setdefault(key, []).append(value)
    return True


for line in read(shipped_path).splitlines():
    if line.startswith(prefix):
        _, key, value = line.split("\t", 2)
        remember(key, value)
recorded = bool(shipped)

if not recorded and os.path.isdir(os.path.join(repo, ".git")):
    try:
        revs = subprocess.run(["git", "-C", repo, "log", "--format=%H", "--", ini],
                              capture_output=True, text=True, timeout=20).stdout.split()
        for rev in revs:
            old = subprocess.run(["git", "-C", repo, "show", "%s:%s" % (rev, ini)],
                                 capture_output=True, text=True, timeout=20).stdout
            for key, value in parse(old).items():
                remember(key, value)
    except (OSError, subprocess.SubprocessError):
        pass
if recorded:
    raw.clear()

dump = subprocess.run(["dconf", "dump", "/org/gnome/shell/extensions/"],
                      capture_output=True, text=True).stdout
current = parse(dump)

for key, value in preset.items():
    if key in owned:
        continue
    have = current.get(key)
    if have is None or (norm(have) != norm(value) and norm(have) in shipped.get(key, ())):
        print("%s\t%s" % (key, value))
    remember(key, value)

# Appended, so the record only grows: a value shipped once stays known as ours.
# The first merge writes the git history it read as well, so it is read once.
if record == "1" and raw:
    os.makedirs(os.path.dirname(shipped_path), exist_ok=True)
    with open(shipped_path, "a", encoding="utf-8") as handle:
        for key, values in raw.items():
            for value in values:
                handle.write("%s%s\t%s\n" % (prefix, key, value))
PY
}

# apply_dconf_merge <ini> [skip-ini] — write what merge_dconf_preset found.
apply_dconf_merge() {
    local key value n=0
    while IFS="$(printf '\t')" read -r key value; do
        [ -n "$key" ] || continue
        run dconf write "/org/gnome/shell/extensions/$key" "$value"
        n=$((n + 1))
    done < <(merge_dconf_preset "$@")
    [ "$n" = 0 ] || ok "$n preset value(s) from $1 brought up to date, your own settings kept"
}

# Blur My Shell v76 keeps every blur's radius and brightness in the pipelines
# blob, and migrates older settings into it once, on its first load, when
# settings-version is below its own (7). That migration turns each dynamic
# component's legacy sigma into a new "Migrated dynamic blur" pipeline and
# repoints the component at it, where apply_blur_pipelines and
# apply_glass_style cannot reach it. merge_dconf_preset cannot fix
# that either: it keeps any value the user's dconf holds that this repo never
# shipped, and both a v73 install's rewritten blob and v76's migrated pipelines
# are such values.
#
# So an install still below v76's version, or one v76 has already migrated,
# gets dconf/core.ini's pipelines blob, settings-version and every component's
# pipeline key written over it, once, and the legacy keys v76 reads only while
# migrating are reset. Every writer above then shapes core.ini's pipelines as
# on a fresh install. Custom pipelines a user built in Blur My Shell's own
# preferences on v73 are lost; no component of this preset pointed at one.
# v77's version 8 only adds stock pipelines, so 7 stays this function's line.
upgrade_bms_settings() {
    local base=/org/gnome/shell/extensions/blur-my-shell
    local version migrated=0 section
    version="$(dconf read "$base/settings-version" 2>/dev/null || true)"
    for section in appfolder applications dash-to-dock panel popup window-list; do
        case "$(dconf read "$base/$section/pipeline" 2>/dev/null || true)" in
            "'pipeline_migrated_dynamic_blur"*) migrated=1 ;;
        esac
    done
    if [ "${version:-0}" -ge 7 ] 2>/dev/null && [ "$migrated" = 0 ]; then
        return 0
    fi
    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: move the Blur My Shell settings to dconf/core.ini's v76 pipelines"
        return 0
    fi

    local key value
    while IFS="$(printf '\t')" read -r key value; do
        [ -n "$key" ] || continue
        run dconf write "/org/gnome/shell/extensions/$key" "$value"
    done < <(python3 - "$REPO_ROOT/dconf/core.ini" <<'UPGRADE_PY'
import configparser, sys
p = configparser.ConfigParser(interpolation=None, strict=False)
p.optionxform = str
p.read(sys.argv[1], encoding="utf-8")
for key in ("pipelines", "settings-version"):
    print("blur-my-shell/%s\t%s" % (key, p["blur-my-shell"][key]))
for section in p.sections():
    if section.startswith("blur-my-shell/") and p.has_option(section, "pipeline"):
        print("%s/pipeline\t%s" % (section, p[section]["pipeline"]))
UPGRADE_PY
)
    for section in "" appfolder applications dash-to-dock panel popup window-list; do
        for key in sigma brightness customize; do
            run dconf reset "$base/${section:+$section/}$key"
        done
    done
    ok "Blur My Shell settings moved to the v76 pipelines (each surface on its own)"
}

load_dconf() {
    step "Loading the dconf preset"

    local is_update=0
    if [ -f "$CONF_DIR/repo-path" ] || [ -f "$CONF_DIR/accent" ]; then
        if [ ! -f "$CONF_DIR/uninstalled" ]; then
            is_update=1
        fi
    fi

    # Even on update, if core dconf keys are completely missing (e.g. after a
    # minimal uninstall reset), reload the preset so Blur My Shell pipelines exist.
    local has_core_dconf=0
    if [ -n "$(dconf read /org/gnome/shell/extensions/blur-my-shell/pipelines 2>/dev/null || true)" ]; then
        has_core_dconf=1
    fi

    if [ "$is_update" = 1 ] && [ "$has_core_dconf" = 1 ] && [ "${FORCE:-0}" != 1 ]; then
        ok "existing extension settings preserved (theme update)"
        # Before the merge, which would move settings-version to 7 from the
        # 2 this repo shipped and so hide that the pipelines are still v73's.
        upgrade_bms_settings
        apply_dconf_merge dconf/core.ini dconf/solid.ini
        if [ "${WANT_EXTRAS:-0}" = 1 ]; then apply_dconf_merge dconf/extras.ini; fi
        sync_mode_owned_keys
    else
        if [ "${DRY_RUN:-0}" = 1 ]; then
            info "dry-run: dconf load /org/gnome/shell/extensions/ < dconf/core.ini"
        else
            dconf load /org/gnome/shell/extensions/ < "$REPO_ROOT/dconf/core.ini" \
                || die "dconf load failed"
        fi
        ok "core look loaded"
        # Nothing to write after a load; this records what was shipped, so the
        # next update can tell these values from ones the user picks later.
        merge_dconf_preset dconf/core.ini >/dev/null

        # Applied over the top rather than as a separate preset, so performance is
        # one overlay to read and to review rather than a second full copy of every
        # key that would then have to be kept in step with core.ini.
        if [ "${WANT_BLUR:-1}" != 1 ]; then
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: dconf load /org/gnome/shell/extensions/ < dconf/solid.ini"
            else
                dconf load /org/gnome/shell/extensions/ < "$REPO_ROOT/dconf/solid.ini" \
                    || die "dconf load of the solid preset failed"
            fi
            ok "performance preset loaded — no blur, opaque surfaces"
        fi

        # Merged, never loaded, even here: these are other people's extensions,
        # which the user may have set up before this theme or before a --force,
        # and none of their keys is one the look depends on.
        if [ "${WANT_EXTRAS:-0}" = 1 ]; then
            apply_dconf_merge dconf/extras.ini
            ok "optional extension settings merged"
        fi
    fi

    apply_grain
    apply_blur_pipelines
    apply_popup_blur
    apply_app_blur
    apply_app_opacity
    apply_fullscreen_blur
    apply_maximized_blur
    apply_smooth_animations
    apply_animation_speed
    apply_top_bar_icon
    apply_game_mode_button
    apply_game_mode_sound
    apply_radius_dconf
    apply_glass_style
    apply_osd_device_name
    apply_osd_style
    apply_osd_background
    sync_osd_profile
    refresh_bms_after_dconf
}

# The seven of the eight corner radii that Blur My Shell rounds its blur
# actors at — TOKEN_RADIUS_BUTTON has no blur actor behind it and is skipped
# here, only ever painted by apply_radius_css. dconf/core.ini
# ships them at the `default` row of radius_preset_values in tokens/tokens.sh,
# and dconf load has just written that row — so like every other apply_* here,
# this runs afterwards to put a flag's or a remembered choice's value back over
# the preset's.
#
# The project rule these exist to keep: a painted radius must equal the blur
# radius behind it. apply_radius_css moved the painted half in $CONF_DIR; this is
# the blur half, and the two read the same TOKEN_RADIUS_* variables from the same
# call to radius_preset_values so they cannot disagree.
#
# Two of these have no painted counterpart at all. `corner-radius` under popup
# is the generic fallback for surfaces the specific keys do not claim, and
# `workspace-corner-radius` is the corner Blur My Shell v77 clips overview
# workspaces at, which follows the window's token. `osd-corner-radius` and
# `resize-popup-corner-radius` take the dialog radius: since v76 the first
# rounds only the switchers, and both are painted by the dialog rule in
# css/shell-50-dialogs.css. The volume and brightness popup has a key of its
# own and no preset — see apply_osd_style.
#
# `candidate-corner-radius` and applications' `menu-corner-radius` are written
# as constants, not preset-scaled: nothing aura paints scales with them.
#
# That last key only works while the overview component is on: with its blur off
# (performance, an adaptive overlay, a user's own switch) Blur My Shell hands the
# workspace back to GNOME's hardcoded 30, and neither the key nor the theme's
# `.workspace-background` rule can move that clip. So the early return below loses
# nothing, and the next run in frosted writes the current preset's value.
apply_radius_dconf() {
    local base=/org/gnome/shell/extensions/blur-my-shell

    # Nothing here is Blur My Shell's to round when Blur My Shell is not
    # installed. The painted radii still moved: apply_radius_css runs
    # regardless, because in performance the corner is all there is.
    if [ "${WANT_BLUR:-1}" != 1 ]; then
        skip "blur corner radii left alone (--no-blur — no blur to round)"
        return 0
    fi

    run dconf write "$base/applications/corner-radius" "$TOKEN_RADIUS_WINDOW"
    run dconf write "$base/overview/workspace-corner-radius" "$TOKEN_RADIUS_WINDOW"
    run dconf write "$base/popup/menu-corner-radius" "$TOKEN_RADIUS_MENU"
    run dconf write "$base/popup/quick-settings-corner-radius" "$TOKEN_RADIUS_QUICK_SETTINGS"
    # Blur My Shell blurred the screenshot panel at the quick-settings radius
    # until #1236 gave it a key of its own, and its settings migration (version
    # 10) copies the quick-settings value over once. Written here so a preset
    # change keeps moving both, as it did before the split.
    run dconf write "$base/popup/screenshot-corner-radius" "$TOKEN_RADIUS_QUICK_SETTINGS"
    # Blur My Shell #1164 split the date menu and the quick-toggle menu out of
    # quick-settings-corner-radius too, with defaults of 30 and 24 and no
    # migration to carry the old value over. The css paints both at the Quick
    # Settings radius (css/shell-20-popup-menus.css), so the blur behind them
    # has to be written at it as well or it sticks out past the corners.
    run dconf write "$base/popup/calendar-corner-radius" "$TOKEN_RADIUS_QUICK_SETTINGS"
    run dconf write "$base/popup/submenu-corner-radius" "$TOKEN_RADIUS_QUICK_SETTINGS"
    run dconf write "$base/popup/notification-corner-radius" "$TOKEN_RADIUS_NOTIFICATION"
    run dconf write "$base/popup/dialog-corner-radius" "$TOKEN_RADIUS_DIALOG"
    run dconf write "$base/popup/corner-radius" "$TOKEN_RADIUS_POPUP"
    # Both surfaces are painted by the dialog rule in css/shell-50-dialogs.css:
    # .resize-popup alongside .modal-dialog, and the switchers (the only thing
    # osd-corner-radius rounds since BMS v76) as .switcher-list/.workspace-switcher.
    run dconf write "$base/popup/resize-popup-corner-radius" "$TOKEN_RADIUS_DIALOG"
    run dconf write "$base/popup/osd-corner-radius" "$TOKEN_RADIUS_DIALOG"
    # The input-method popup is not painted by aura's css: the adopted theme
    # paints .candidate-popup-content at 14px !important (its gnome-shell.css).
    run dconf write "$base/popup/candidate-corner-radius" 14
    # GTK app popup menus, which BMS blurs (components/applications/menus.js),
    # are painted by css/gtk4-70-surfaces.css `popover > contents` at 18px.
    run dconf write "$base/applications/menu-corner-radius" 18
    ok "blur corner radii follow the '${RADIUS_PRESET:-default}' preset"
}

# The material on the top bar, the overview and the dock, and optionally
# behind app windows:
# frosted (the blur alone), liquid (Blur My Shell's refraction effect after
# the blur: the edge band bends the blurred backdrop like a lens and catches a
# light rim), vibrant (Blur My Shell's luminosity effect after the blur: the
# colours behind the glass come through more saturated and a little brighter,
# as macOS vibrancy does), tinted (Blur My Shell's color effect: the glass
# takes on the accent's hue) or smoked (the luminosity effect again, darker
# and greyer, so white text on it reads more easily).
#
# Only on static blur. Blur My Shell v73 ran a pipeline's extra effects on
# static blur alone: a dynamic surface went through DummyPipeline, which built
# the native blur and nothing else from it, and a shader chained after a
# dynamic blur got the actor's own texture, which is empty, not the blurred
# backdrop. v76 sends dynamic blur through the whole pipeline instead
# (render/backdrop/), but the styles have not been tried on it, so they still
# keep to static surfaces. So liquid switches the dock to
# static blur, which blurs the wallpaper rather than the windows passing behind
# it. App windows follow only when --liquid-windows asks, for the same trade
# on a much bigger surface: every blurred window then shows the wallpaper
# behind it, not the window under it. Menus and notifications keep their
# dynamic frosted blur. Their pipeline is one for every popup surface, with
# radii from 12 to 33, and one refraction across all of them was not wanted.
#
# Static blur is computed once per wallpaper or layout change, so the shader
# costs nothing while the desktop repaints. Measured on the panel with
# tools/gpu-sample.py (amdgpu, 15 s idle): median 20% liquid and frosted alike.
#
# The top bar has no pipeline of its own: it draws through `lock screen`, the
# overview background's, so the bar is the overview's blur when the overview
# opens (dconf/core.ini, above [blur-my-shell/panel]). A style reaches the bar
# only by reaching `lock screen`, and so the overview and the lock screen with
# it. Liquid does not: its lens edge and rim would run round the whole screen
# there, so liquid is the dock (and app windows) alone and the bar stays
# frosted under it. Vibrant, tinted and smoked reach all three.
#
# Vibrant reaches pipeline `lock screen`: the blurred wallpaper behind the
# overview and the lock screen, and the top bar's blur. It is static
# blur already, and the luminosity effect draws no edge, so it has no corner
# radius to match and none of the popup pipeline's trouble. Unlike liquid it
# leaves the dock alone: the dock keeps its dynamic blur of the windows behind
# it, and so stays frosted, because a dynamic surface never runs the effect.
# A colour boost there was not worth the live blur. App windows follow when
# --liquid-windows asks, with the same trade as
# liquid's (the flag and its memo keep liquid's name, which came first). The
# switch is kept under frosted, so going back to either style brings the
# windows back the way they were.
#
# Tinted and smoked reach what vibrant reaches, pipeline `lock screen`, and
# leave the dock dynamic for the same reason. They never
# switch app windows to static: --liquid-windows is ignored under them, and
# a switch from liquid or vibrant with windows on puts the windows' dynamic
# blur back. Each already has a dynamic-safe counterpart on windows, owned by
# its own flag and memo and left alone here: smoked is what a lower
# --window-brightness does to the blur behind a window, and tinted is
# what --app-tint-color does to the window's own ground.
#
# Our effects are told apart by their id prefix and removed before anything is
# added, so a re-run, a switch back to frosted and apply_blur_pipelines's blob
# rewrites all land in the same state.
VALID_GLASS_STYLES="frosted liquid vibrant tinted smoked"

# The styles that may take app windows (--liquid-windows) along.
glass_style_takes_windows() {   # STYLE
    [ "$1" = liquid ] || [ "$1" = vibrant ]
}

# GNOME's nine accents as RGB, for tinted's color effect. GNOME exposes the
# accent only as a name (org.gnome.desktop.interface accent-color, a
# read-only keyword to St; see tokens/tokens.sh), and Blur My Shell's color
# effect wants numbers, so this is the one place a name becomes a colour for
# the shell. The values are libadwaita's accent backgrounds, the colour every
# GTK app paints that accent in, so the tinted bar matches the apps' buttons.
# gui/aura_glass_setup_wizard.py's ACCENTS swatches are the other copy;
# tools/check-wizard-flags.py asserts the two agree.
accent_hex() {   # NAME
    case "$1" in
        blue)   echo 3584e4 ;;
        teal)   echo 2190a4 ;;
        green)  echo 3a944a ;;
        yellow) echo c88800 ;;
        orange) echo ed5b00 ;;
        red)    echo e62d42 ;;
        pink)   echo d56199 ;;
        slate)  echo 6f8396 ;;
        *)      echo 9141ac ;;   # purple, and ACCENT_DEFAULT
    esac
}

# Puts one static-blur key back to what dconf/core.ini ships, or to Blur My
# Shell's own default where core.ini does not set it ([applications] does not).
restore_static_blur() {   # SECTION
    local value
    value="$(awk -F= -v sec="[blur-my-shell/$1]" '/^\[/{s=($0==sec)} s&&$1=="static-blur"{print $2; exit}' \
        "$REPO_ROOT/dconf/core.ini")"
    if [ -n "$value" ]; then
        run dconf write "/org/gnome/shell/extensions/blur-my-shell/$1/static-blur" "$value"
    else
        run dconf reset "/org/gnome/shell/extensions/blur-my-shell/$1/static-blur"
    fi
}

apply_glass_style() {
    local base=/org/gnome/shell/extensions/blur-my-shell
    local want="${GLASS_STYLE:-}" memo="$CONF_DIR/glass-style" previous
    local windows="${LIQUID_WINDOWS:-}" windows_memo="$CONF_DIR/liquid-windows" previous_windows
    previous="$(cat "$memo" 2>/dev/null || true)"
    previous_windows="$(cat "$windows_memo" 2>/dev/null || true)"
    if [ -z "${GLASS_STYLE_EXPLICIT:-}" ] || [ -z "$want" ]; then
        want="${previous:-frosted}"
    fi
    case " $VALID_GLASS_STYLES " in
        *" $want "*) ;;
        *) warn "unknown glass style '$want' — using frosted"; want=frosted ;;
    esac
    if [ -z "${LIQUID_WINDOWS_EXPLICIT:-}" ] || [ -z "$windows" ]; then
        windows="${previous_windows:-0}"
    fi
    [ "$windows" = 1 ] || windows=0

    # Performance has no blur for a style to shape. The choice is still
    # remembered, so it is there when frosted comes back.
    if [ "${WANT_BLUR:-1}" != 1 ]; then
        if remembering; then
            mkdir -p "$CONF_DIR"
            [ -n "${GLASS_STYLE_EXPLICIT:-}" ] && printf '%s\n' "$want" > "$memo"
            [ -n "${LIQUID_WINDOWS_EXPLICIT:-}" ] && printf '%s\n' "$windows" > "$windows_memo"
        fi
        skip "glass style left alone (no blur to shape)"
        return 0
    fi

    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: glass style $want (app windows: $windows)"
        return 0
    fi

    # An array: `lock screen` has a space in its name.
    local names=(dock)
    # The others drop the dock: on its dynamic blur the effect would never run.
    # `lock screen` is the top bar's pipeline too.
    [ "$want" = liquid ] || names=("lock screen")
    glass_style_takes_windows "$want" && [ "$windows" = 1 ] && names+=(windows)

    # Read where install.sh resolves it (flag, memo, default), so a run that
    # changes the accent tints with the new one. aura-glass-preview has no
    # ACCENT of its own and lands on the memo.
    local accent="${ACCENT:-$(cat "$CONF_DIR/accent" 2>/dev/null || true)}"
    ACCENT_HEX="$(accent_hex "${accent:-${ACCENT_DEFAULT:-purple}}")" \
    python3 - "$want" "${names[@]}" <<'STYLE_PY' || { warn "could not set the glass style"; return 0; }
import os
import re
import subprocess
import sys

want, names = sys.argv[1], sys.argv[2:]
KEY = "/org/gnome/shell/extensions/blur-my-shell/pipelines"
PREFIX = "effect_aura_glass_style_"
cur = subprocess.run(["dconf", "read", KEY],
                     capture_output=True, text=True).stdout.strip()
if not cur:
    sys.exit(0)

# Every effect's params are a flat dict, so [^{}]* cannot run past its end.
OURS = re.compile(r"(, )?<\{'type': <'[a-z_]+'>, 'id': <'%s[a-z_]+'>, "
                  r"'params': <\{[^{}]*\}>\}>(, )?" % PREFIX)


def strip(match):
    # Keep one separator when the effect sat between two others.
    return ", " if match.group(1) and match.group(2) else ""


new = OURS.sub(strip, cur)

# The refraction effect's look is Blur My Shell's own default (strength 0.42,
# bezel 22, falloff 2.4, rim 4.8, gloss 0.55, shadow 0.28). The three
# values that differ only remove cost or a second copy of something:
#   blur_radius 0     the Dual Kawase blur before it has already blurred. Its
#                     own blur would be a second one, run once per pass.
#   rgb_fringing 0    one backdrop read per pixel instead of three. The
#                     colour split also read as a defect on white text.
#   tint 0            the tint is css/'s job (--shell-tint-color). A second
#                     one here would ignore that choice.
# v76 dropped the effect's corner_radius: it rounds the refraction from the
# component's own corner, as it does the blur.
LIQUID = ("'strength': <0.42>, 'blur_radius': <0.0>, 'edge_size': <22.0>, "
          "'falloff': <2.4>, 'rim_width': <4.8>, "
          "'rgb_fringing': <0.0>, 'gloss': <0.55>, 'tint': <0.0>, "
          "'shadow': <0.28>")
BLUR = re.compile(r"<\{'type': <'dual_kawase_blur'>, 'id': <'[^']*'>, "
                  r"'params': <\{[^{}]*\}>\}>")


def effects_span(blob, name):
    """Start and end of the named pipeline's effect list, brackets excluded."""
    head = "'name': <'%s'>, 'effects': <[" % name
    start = blob.find(head)
    if start < 0:
        return None
    start += len(head)
    depth, i, quoted = 1, start, False
    while i < len(blob):
        c = blob[i]
        if c == "'":
            quoted = not quoted
        elif not quoted and c == "[":
            depth += 1
        elif not quoted and c == "]":
            depth -= 1
            if depth == 0:
                return start, i
        i += 1
    return None


if want == "liquid":
    for name in names:
        span = effects_span(new, name)
        if span is None:
            print("no `%s` pipeline in %s — it stays frosted" % (name, KEY),
                  file=sys.stderr)
            continue
        effects = new[span[0]:span[1]]
        blur = BLUR.search(effects)
        if blur is None:
            print("the `%s` pipeline has no static blur — it stays frosted"
                  % name, file=sys.stderr)
            continue
        effect = ("<{'type': <'refraction'>, 'id': <'%srefraction_%s'>, "
                  "'params': <{%s}>}>" % (PREFIX, name, LIQUID))
        at = span[0] + blur.end()
        new = new[:at] + ", " + effect + new[at:]

# The luminosity effect converts to HSV and back in its own pass, so it needs
# no rgb_to_hsl / hsl_to_rgb pair around it: one shader, one texture read per
# pixel, run once per static blur.
#   saturation_multiplicator 1.35   in tools/preview.sh on the default
#        wallpaper the frosted top bar averages HSV saturation 0.76, so 1.35
#        already reaches the clamp at 1. 1.6 rendered pixel for pixel the
#        same there, and would only push a muted wallpaper further: at 1.35
#        a greyish 0.3 becomes 0.4, a colour cast rather than a poster.
#   brightness_multiplicator 1.0   no lift. The lock screen pipeline's blur
#        is darkened to 0.8 on purpose so the clock reads, and vibrancy should
#        not undo that; the top bar draws through the same pipeline. The
#        windows pipeline's brightness is the user's own --window-brightness,
#        and a lift there would quietly move it. (A 1.06 lift on the bar's own
#        pipeline, before the bar shared the overview's, took its mean HSV value
#        from 0.33 to 0.38 in the preview.)
VIBRANT = ("'brightness_shift': <0.0>, 'brightness_multiplicator': <1.0>, "
           "'contrast': <1.0>, 'contrast_center': <0.5>, "
           "'saturation_multiplicator': <1.35>")

#   tinted: Blur My Shell's color effect, blend_mode 16 (Color). Color keeps
#        the backdrop's own brightness and takes only hue and saturation from
#        the accent, so a tinted bar is exactly as light or dark as the frosted
#        one and white text keeps the contrast the shell tint gave it. Soft
#        light (11) was the other candidate; on a dark blur it mostly darkens
#        two channels, which reads as a dimmer bar more than a coloured one.
#        Alpha 0.3 is the blend amount (color.glsl mixes by it): enough for
#        the accent to name the glass, while 70% of the wallpaper's own hue
#        still shows through, so it stays glass rather than paint.
TINTED = ("'color': <(%s, %s, %s, 0.3)>, 'blend_mode': <16>")
#   smoked: the luminosity effect turned the other way.
#        brightness_multiplicator 0.7   caps the brightest wallpaper patch
#            behind the bar at 70% value, so white text keeps at least the
#            contrast it has against a mid-grey; a bright cloud no longer
#            washes the clock out.
#        saturation_multiplicator 0.8   smoked glass is grey glass: a fifth
#            of the colour drained, the wallpaper still recognisable.
#        contrast 1.0   left alone on purpose. Raising it pivots on 0.5, so
#            it would push bright patches up again, the opposite of what
#            this style is for.
SMOKED = ("'brightness_shift': <0.0>, 'brightness_multiplicator': <0.7>, "
          "'contrast': <1.0>, 'contrast_center': <0.5>, "
          "'saturation_multiplicator': <0.8>")


def style_effect(name):
    """This style's effect for the named pipeline, or None for liquid/frosted."""
    if want == "vibrant":
        kind, params = "luminosity", VIBRANT
    elif want == "smoked":
        kind, params = "luminosity", SMOKED
    elif want == "tinted":
        hexa = os.environ.get("ACCENT_HEX", "9141ac")
        rgb = [round(int(hexa[i:i + 2], 16) / 255.0, 4) for i in (0, 2, 4)]
        kind, params = "color", TINTED % tuple(repr(c) for c in rgb)
    else:
        return None
    return ("<{'type': <'%s'>, 'id': <'%s%s_%s'>, 'params': <{%s}>}>"
            % (kind, PREFIX, want, name.replace(" ", "_"), params))


for name in names if want in ("vibrant", "tinted", "smoked") else []:
    span = effects_span(new, name)
    if span is None:
        print("no `%s` pipeline in %s — it stays frosted" % (name, KEY),
              file=sys.stderr)
        continue
    effects = new[span[0]:span[1]]
    blur = BLUR.search(effects)
    if blur is None:
        print("the `%s` pipeline has no static blur — it stays frosted"
              % name, file=sys.stderr)
        continue
    effect = style_effect(name)
    # Always ahead of the blur. The luminosity shader divides hue and
    # saturation, not only the value, by alpha, so on a rounded corner's
    # anti-aliased edge it turns the hue: a magenta rim round the whole top
    # bar in the preview, back when its pipeline cut a corner effect. v76 cuts
    # the corner in the blur's own output pass, so after the blur every
    # rounded surface has that edge. Ahead of it the texture is opaque
    # everywhere and the effect still reaches the blur. The color effect does
    # not divide, but goes in the same place so every style shapes the same
    # pixels.
    at = span[0] + blur.start()
    new = new[:at] + effect + ", " + new[at:]

# dconf prints a double back in full (0.7 as 0.69999999999999996), so the
# texts differ even when nothing moved. Compared as numbers, an unchanged
# blob is not written again — a pipelines write rebuilds every blur effect.
_num = re.compile(r"-?\d+\.\d+(?:e[-+]?\d+)?")
if (_num.sub(lambda m: repr(float(m.group())), new)
        != _num.sub(lambda m: repr(float(m.group())), cur)):
    subprocess.run(["dconf", "write", KEY, new], check=True)
STYLE_PY

    # The effects only run on static blur (see above). Leaving liquid puts
    # back the preset's value, but only for a surface liquid had switched: a
    # dock a user made static on their own stays static. Vibrant keeps the
    # dock dynamic, so it counts as leaving liquid here.
    if [ "$want" = liquid ]; then
        run dconf write "$base/dash-to-dock/static-blur" true
    elif [ "$previous" = liquid ]; then
        restore_static_blur dash-to-dock
    fi
    if glass_style_takes_windows "$want" && [ "$windows" = 1 ]; then
        run dconf write "$base/applications/static-blur" true
    elif glass_style_takes_windows "$previous" && [ "$previous_windows" = 1 ]; then
        restore_static_blur applications
    fi

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
        printf '%s\n' "$windows" > "$windows_memo"
    fi
    if [ "$want" = liquid ] && [ "$windows" = 1 ]; then
        ok "liquid glass on the dock and app windows (remembered for later runs)"
    elif [ "$want" = liquid ]; then
        ok "liquid glass on the dock (remembered for later runs)"
    elif [ "$want" = vibrant ] && [ "$windows" = 1 ]; then
        ok "vibrant glass on the top bar, the overview and app windows (remembered for later runs)"
    elif [ "$want" = vibrant ]; then
        ok "vibrant glass on the top bar and the overview (remembered for later runs)"
    elif [ "$want" = tinted ]; then
        ok "glass tinted toward the ${accent:-${ACCENT_DEFAULT:-purple}} accent on the top bar and the overview (remembered for later runs)"
    elif [ "$want" = smoked ]; then
        ok "smoked glass on the top bar and the overview (remembered for later runs)"
    else
        ok "frosted glass on the top bar, the overview and the dock"
    fi
}

# [applications] opacity controls the compositor-level window actor opacity for
# windows on top of the blur effect. For GTK4 apps, the stylesheet handles inner
# translucency; for Electron/IDE/browser apps, this actor opacity allows the blur
# to show through the window content.
apply_app_opacity() {
    local base=/org/gnome/shell/extensions/blur-my-shell
    local opacity="${APP_OPACITY:-255}" memo="$CONF_DIR/app-opacity"

    if [ "${WANT_BLUR:-1}" != 1 ] || [ "${WANT_WINDOW_BLUR:-1}" != 1 ]; then
        if [ "${GLASS_MODE:-}" = performance ] && [ -n "${APP_OPACITY:-}" ]; then
            if remembering; then
                mkdir -p "$CONF_DIR"
                printf '%s\n' "$opacity" > "$memo"
            fi
        fi
        run dconf write "$base/applications/opacity" 255
        return 0
    fi

    if [ -z "${APP_OPACITY_EXPLICIT:-}" ] && [ -r "$memo" ]; then
        opacity="$(cat "$memo" 2>/dev/null || true)"
        opacity="${opacity:-255}"
    fi

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$opacity" > "$memo"
    fi

    run dconf write "$base/applications/opacity" "$opacity"
    if [ "$opacity" != 255 ]; then
        local pct
        pct="$(python3 -c "print(round($opacity / 255.0 * 100))" 2>/dev/null || echo "$opacity")"
        ok "window actor opacity set to $opacity (${pct}% opacity, translucent blur for apps)"
    else
        ok "window actor opacity set to 255 (opaque actor)"
    fi
}

# Whether a fullscreen window keeps its blur. Off by default: see
# unblur-when-fullscreen in dconf/core.ini for why. Written on every run, not
# only by core.ini, because load_dconf skips core.ini on an existing install
# and a remembered --fullscreen-blur has to survive a flagless re-run.
apply_fullscreen_blur() {
    local base=/org/gnome/shell/extensions/blur-my-shell
    local want="${FULLSCREEN_BLUR:-}" memo="$CONF_DIR/fullscreen-blur"

    if [ -z "${FULLSCREEN_BLUR_EXPLICIT:-}" ] || [ -z "$want" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi
    [ "$want" = 1 ] || want=0

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
    fi

    if [ "$want" = 1 ]; then
        run dconf write "$base/applications/unblur-when-fullscreen" false
        ok "fullscreen windows keep their blur (remembered for later runs)"
    else
        run dconf write "$base/applications/unblur-when-fullscreen" true
        ok "fullscreen windows drop their blur and go opaque"
    fi
}

# --maximized-opacity: how much of a static maximized window's blur shows. It is
# the blur layer's own opacity (maximized-blur-opacity, a key
# patches/blur-my-shell-static-maximized.patch adds), so the unblurred desktop
# behind it shows through by the rest. 100, the blur whole, is the shipped value
# and changes nothing; 0 is no blur at all. The settings app keeps its own copy
# (MAXIMIZED_OPACITY_* in gui/aura_glass_settings.py).
MAXIMIZED_OPACITY_MIN=0
MAXIMIZED_OPACITY_MAX=100
MAXIMIZED_OPACITY_SHIPPED=100

# Whether a window covering its monitor keeps the cheaper static blur, through
# pipeline `maximized`, or is one more dynamic window on the windows' pipeline,
# and how much of that blur shows (maximized-blur-opacity).
# Static unless asked: maximized-static-blur in dconf/core.ini says why. Written
# on every run for the reason apply_fullscreen_blur is. An installed Blur My Shell
# without patches/blur-my-shell-static-maximized.patch's keys ignores them.
apply_maximized_blur() {
    local base=/org/gnome/shell/extensions/blur-my-shell
    local want="${MAXIMIZED_BLUR:-}" memo="$CONF_DIR/maximized-blur"

    if [ -z "${MAXIMIZED_BLUR_EXPLICIT:-}" ] || [ -z "$want" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi
    [ "$want" = dynamic ] || want=static

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
    fi

    if [ "$want" = dynamic ]; then
        run dconf write "$base/applications/maximized-static-blur" false
        ok "maximized windows follow the other windows' dynamic blur (remembered for later runs)"
    else
        run dconf write "$base/applications/maximized-static-blur" true
        ok "maximized windows keep a static blur of their own"
    fi

    want="${MAXIMIZED_OPACITY:-}"
    local op_memo="$CONF_DIR/maximized-opacity" shipped="$MAXIMIZED_OPACITY_SHIPPED"
    [ -n "$want" ] || want="$(cat "$op_memo" 2>/dev/null || true)"
    case "$want" in
        '') want="$shipped" ;;
        *[!0-9]*) warn "--maximized-opacity '$want' is not a whole percentage — using ${shipped}" >&2
                  want="$shipped" ;;
        *) if [ "$want" -lt "$MAXIMIZED_OPACITY_MIN" ] || [ "$want" -gt "$MAXIMIZED_OPACITY_MAX" ]; then
               warn "--maximized-opacity $want is outside ${MAXIMIZED_OPACITY_MIN}-${MAXIMIZED_OPACITY_MAX} — using ${shipped}" >&2
               want="$shipped"
           fi ;;
    esac

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$op_memo"
    fi

    run dconf write "$base/applications/maximized-blur-opacity" "$want"
    ok "static blur on maximized windows at ${want}% opacity (remembered for later runs)"
}

# --smooth-animations: VRAM and a little latency traded for animations that
# start without a dropped frame. Off by default, because the VRAM it takes
# grows with every blurred surface and window. Two halves:
#
# full-size-buffers is the key patches/blur-my-shell-full-size-buffers.patch
# adds. Stock v77 sizes each blur's textures to its actor and grows them 1.25x at
# a time, shrinking them after 2 s below half size and freeing them 5 s after
# opacity 0, so the first open of a menu scaling in, an app folder zooming from
# its icon or a banner fading in still reallocates the capture and the whole
# kawase chain in its first frames. With the key on they never shrink and are
# kept while their actor hides; they still start at the actor's size and grow
# 1.25x up to the largest monitor's, the capture sized for the actor at full
# scale. The first version allocated the monitor's size up front (about 60 MB
# per blurred surface at 3440x1600, the 32 px top bar too), some 700 MB over
# stock on 2026-11-12 for nothing an animation used. Blur My Shell reads it
# live.
#
# CLUTTER_PAINT=disable-dynamic-max-render-time stops Mutter from scheduling
# the next frame from the cost of the last few. While nothing moves those are
# cheap, so the first heavy blur frame of an animation missed its deadline;
# with it every frame gets the whole refresh interval, for a few ms more input
# latency. An environment.d file, so gnome-shell picks it up at next login.
# Checked present in libmutter-clutter-51.
apply_smooth_animations() {
    local base=/org/gnome/shell/extensions/blur-my-shell
    local want="${SMOOTH_ANIMATIONS:-}" memo="$CONF_DIR/smooth-animations"
    local env_file="$HOME/.config/environment.d/aura-glass.conf"
    local env_line="CLUTTER_PAINT=disable-dynamic-max-render-time"

    if [ -z "${SMOOTH_ANIMATIONS_EXPLICIT:-}" ] || [ -z "$want" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi
    [ "$want" = 1 ] || want=0

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
    fi

    if [ "$want" = 1 ]; then
        run dconf write "$base/full-size-buffers" true
        if [ "$(cat "$env_file" 2>/dev/null || true)" != "$env_line" ]; then
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: write $env_file"
            else
                mkdir -p "$(dirname "$env_file")"
                printf '%s\n' "$env_line" > "$env_file"
            fi
        fi
        ok "smooth animations on: full-size blur buffers, full frame budget from next login (remembered for later runs)"
    else
        run dconf write "$base/full-size-buffers" false
        [ ! -e "$env_file" ] || run rm -f "$env_file"
        ok "stock blur buffer sizing and frame timing"
    fi
}

# --window-, --notification- and --menu-animation-speed: how fast each of the
# three animates, as a percentage of GNOME's own pace, so 200 is twice as fast
# and 50 half. Memos only, no dconf: the Aura Glass Helper reads them live
# through its config monitor and scales the shell's own durations
# (_readAnimationSpeeds in its extension.js), so an Apply lands at once with no
# reload. Here rather than in install_aura_ext because that only runs on a full
# install, and a --settings-only retune has to remember these too. 50 is as
# slow as is still useful (a 400ms minimize at 800ms already drags), and 300
# leaves the shortest, a 100ms dialog, at a still-visible 33ms. The extension
# and the settings app keep their own copy of these three (ANIMATION_SPEED_*).
ANIMATION_SPEED_MIN=50
ANIMATION_SPEED_MAX=300
ANIMATION_SPEED_SHIPPED=100

# One speed: the flag, then the memo, then the shipped 100.
resolve_animation_speed() {
    local flag="$1" want="$2" memo="$3" shipped="$ANIMATION_SPEED_SHIPPED"
    [ -n "$want" ] || want="$(cat "$CONF_DIR/$memo" 2>/dev/null || true)"
    case "$want" in
        '') want="$shipped" ;;
        *[!0-9]*) warn "$flag '$want' is not a whole percentage — using ${shipped}" >&2
                  want="$shipped" ;;
        *) if [ "$want" -lt "$ANIMATION_SPEED_MIN" ] || [ "$want" -gt "$ANIMATION_SPEED_MAX" ]; then
               warn "$flag $want is outside ${ANIMATION_SPEED_MIN}-${ANIMATION_SPEED_MAX} — using ${shipped}" >&2
               want="$shipped"
           fi ;;
    esac
    printf '%s\n' "$want"
}

apply_animation_speed() {
    local window notification menu
    window="$(resolve_animation_speed --window-animation-speed "${WINDOW_ANIMATION_SPEED:-}" window-animation-speed)"
    notification="$(resolve_animation_speed --notification-animation-speed "${NOTIFICATION_ANIMATION_SPEED:-}" notification-animation-speed)"
    menu="$(resolve_animation_speed --menu-animation-speed "${MENU_ANIMATION_SPEED:-}" menu-animation-speed)"
    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$window" > "$CONF_DIR/window-animation-speed"
        printf '%s\n' "$notification" > "$CONF_DIR/notification-animation-speed"
        printf '%s\n' "$menu" > "$CONF_DIR/menu-animation-speed"
    fi
    ok "animation speed: windows ${window}%, notifications ${notification}%, menus ${menu}% of GNOME's pace (remembered for later runs)"
}

# --top-bar-icon / --no-top-bar-icon: whether the Aura Glass Helper shows its
# icon in the top bar. A memo and nothing else: the Helper reads it live through
# its config monitor and hides the button (_syncTopBarIcon in its extension.js),
# so Apply needs no reload. Written only when a flag chose it, because a missing
# memo already means shown. Here rather than in install_aura_ext because that
# does not run on an incremental Apply.
apply_top_bar_icon() {
    [ -n "${TOP_BAR_ICON:-}" ] || return 0
    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$TOP_BAR_ICON" > "$CONF_DIR/top-bar-icon"
    fi
    if [ "$TOP_BAR_ICON" = 1 ]; then
        ok "the Aura Glass icon shows in the top bar (remembered for later runs)"
    else
        ok "the Aura Glass icon is hidden from the top bar (remembered for later runs): switch the adaptive profile with aura-glass-adaptive profile"
    fi
}

# --game-mode-button / --no-game-mode-button: whether the Aura Glass Helper puts
# a gamepad button in Quick Settings that switches to the gamescope session. A
# memo and nothing else: the Helper reads it live through its config monitor
# (_syncGameModeButton in its extension.js), so Apply needs no reload. Written
# only when a flag chose it, because a missing memo already means on. The
# warning is only a hint: the Helper re-checks for gamescope every time, so the
# button shows up by itself once the session is installed.
apply_game_mode_button() {
    [ -n "${GAME_MODE_BUTTON:-}" ] || return 0
    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$GAME_MODE_BUTTON" > "$CONF_DIR/game-mode-button"
    fi
    if [ "$GAME_MODE_BUTTON" = 1 ]; then
        ok "the game mode button is on (remembered for later runs)"
        local session=""
        compgen -G '/usr/local/share/wayland-sessions/gamescope*.desktop' >/dev/null && session=1
        compgen -G '/usr/share/wayland-sessions/gamescope*.desktop' >/dev/null && session=1
        if [ -z "$session" ] || ! command -v gamescope >/dev/null 2>&1; then
            warn "no gamescope session found: the button appears once gamescope and a gamescope session are installed"
        fi
    else
        ok "the game mode button is off (remembered for later runs)"
    fi
}

# --game-mode-game-sound / --game-mode-desktop-sound (and their --no- forms):
# the two sound choices of the separate "game mode keeps my apps" add-on, one
# line each in its sound file: game-sound-on-gnome (hear the game while GNOME is
# on screen) and gnome-sound-in-game (hear GNOME apps in game mode). This file
# IS the stored choice, so there is no memo in $CONF_DIR: the add-on reads it
# from its own config directory and its own window writes the same file, and
# writing it here, not a copy of it, is what keeps the two in agreement.
# Missing file or line means off, as the add-on reads it. The other key is kept
# and the file is replaced atomically (temp + mv in the same directory) because
# the add-on may read it at any moment. Nothing is written when the add-on is
# not installed, and the file is not uninstall.sh's to remove: it belongs to
# the add-on. Skipped by remembering() like every other stored choice.
GAME_MODE_ADDON_LAUNCHER="/usr/local/lib/game-mode-keep-apps/launcher"
apply_game_mode_sound() {
    [ -n "${GAME_MODE_GAME_SOUND:-}${GAME_MODE_DESKTOP_SOUND:-}" ] || return 0
    if [ ! -e "$GAME_MODE_ADDON_LAUNCHER" ]; then
        skip "game mode sound: the game mode add-on is not installed, so there is nothing to set"
        return 0
    fi
    remembering || return 0
    local dir="${XDG_CONFIG_HOME:-$HOME/.config}/game-mode-keep-apps"
    local file="$dir/sound" game=off desktop=off tmp
    if [ -r "$file" ]; then
        grep -qx 'game-sound-on-gnome=on' "$file" && game=on
        grep -qx 'gnome-sound-in-game=on' "$file" && desktop=on
    fi
    [ -z "${GAME_MODE_GAME_SOUND:-}" ] || game="$GAME_MODE_GAME_SOUND"
    [ -z "${GAME_MODE_DESKTOP_SOUND:-}" ] || desktop="$GAME_MODE_DESKTOP_SOUND"
    run mkdir -p "$dir"
    tmp="$(mktemp "$dir/.sound.XXXXXX")"
    printf 'game-sound-on-gnome=%s\ngnome-sound-in-game=%s\n' "$game" "$desktop" > "$tmp"
    run mv -f "$tmp" "$file"
    ok "game mode sound: hear the game on GNOME $game, hear GNOME apps in game mode $desktop"
}

# The popup keys themselves ship in dconf/core.ini so the whole preset stays
# readable in one file. Two things cannot live there:
#
# The on/off choice, because dconf load rewrites the section on every run — a
# flagless re-install would quietly turn popup blur back on over a deliberate
# --no-popup-blur. Same reason --grain and --icons are remembered.
#
# static-blur is kept false: popup and Quick Settings blur is dynamic,
# sampling whatever is behind the menu in real time. v76 rounds the corners in
# the blur's own output pass.
# Which windows the applications component treats, as wm_class patterns.
#
# Blur My Shell compiles these and matches a window's wm_class against them
# (components/applications.js, matchesAnyPattern), so `*chrome*` covers every
# spelling Chrome uses. Which list is consulted depends on enable-all: with it
# off only the allow list is blurred, with it on everything except the block
# list is. That is the same choice --app-blur-scope makes, which is why gtk mode
# reads one list and all mode reads the other.
#
# The same test decides the actor opacity in apply_app_opacity — Blur My Shell
# applies both to whatever passes it — so these lists govern which windows go
# translucent as much as which ones get a blur. There is no way to separate the
# two, and no per-app control over the stylesheet's own alpha at all: GTK CSS
# has no selector for "this application".
#
# Shipped as defaults rather than written into dconf/core.ini, because a user's
# edited list has to survive the next install and dconf load rewrites whole
# sections. $CONF_DIR/app-blur-allow and app-blur-block hold the edited copies,
# one pattern per line, and are what the settings window writes.
APP_BLUR_ALLOW_DEFAULT=(
    org.gnome.Nautilus org.gnome.Settings gnome-control-center
    org.gnome.TextEditor org.gnome.SystemMonitor org.gnome.Calculator
    org.gnome.Extensions org.gnome.Tweaks org.gnome.Ptyxis org.gnome.Console
    gnome-terminal org.gnome.DiskUtility org.gnome.Logs org.gnome.Calendar
    org.gnome.Weather org.gnome.Clocks org.gnome.Characters
    org.gnome.FontViewer org.gnome.Loupe org.gnome.Snapshot
    io.bassi.Amberol com.raggesilver.BlackBox
)

# Only consulted in `all` mode. The wildcards are the expensive-to-blur or
# self-compositing apps: browsers and Electron redraw constantly, so a blur
# behind them is rebuilt constantly, and Plank and ding draw their own desktop
# surfaces that a blur actor sits wrongly against.
#
# `*.exe` is Wine and Proton (issue #29). Proton usually classes a Steam game
# steam_app_<id>, which `*steam*` already covers, but not every Wine window gets
# that class: the reporter's Proton game came up under its executable name
# (generalsonlinezh.exe), and nothing here matched it. Under
# enable-all such a window is blurred like any app: actor opacity makes the whole
# frame see-through, a blur stays live behind it, and one covering its monitor
# without the fullscreen flag also holds unredirect off (sync_scanout in
# patches/blur-my-shell-static-maximized.patch). A Wine window draws opaque and
# ignores the GTK stylesheet, so the blur buys it nothing to look at. The
# reporter had already blocked three .exe classes by hand; this blocks them all.
# Not measured: whether it is the whole of the reported frame-rate drop.
APP_BLUR_BLOCK_DEFAULT=(
    '*chrome*' '*google-chrome*' '*chromium*' '*discord*' '*vesktop*'
    '*brave*' '*firefox*' '*code*' '*antigravity*' '*steam*' '*spotify*'
    '*electron*' Plank com.desktop.ding Conky '*.exe'
)

# Patterns added to APP_BLUR_BLOCK_DEFAULT after machines already had a memo.
#
# A default is only read when there is no memo, and every machine that has run
# an earlier release has one, so a new default on its own reaches new installs
# only. Each pattern here is put on an existing block list once, and the
# pattern is written to app-blur-block-offered as it is, so a user who takes it
# off again (the settings window, or "Blur This App", which drops a covering
# wildcard) keeps it off. Unlike the settings-window pin below, this is a one-off
# hand-over, not a rule the list is held to.
APP_BLUR_BLOCK_ADDED=('*.exe')

# Lines on stdin -> the same lines plus any APP_BLUR_BLOCK_ADDED pattern this
# machine has not been given yet. $1 is the --app-blur-block "given" marker.
#
# Real runs only. A preview or an adaptive restore writes dconf but not the memo,
# so adding here would put a pattern in dconf that the memo, and the settings
# window reading it, does not have. The next real run makes the addition.
#
# An explicit list is taken as it is and only recorded as offered: it is the
# user's whole list, and --app-blur-block "" must still come out empty (the
# promise in app_blur_lines above).
app_blur_offer_block() {
    local given="$1" offered="$CONF_DIR/app-blur-block-offered" lines pattern
    lines="$(cat)"
    if remembering; then
        for pattern in "${APP_BLUR_BLOCK_ADDED[@]}"; do
            grep -qxF -- "$pattern" "$offered" 2>/dev/null && continue
            if [ -z "$given" ] && ! grep -qixF -- "$pattern" <<< "$lines"; then
                lines="$(printf '%s\n%s' "$lines" "$pattern")"
            fi
            mkdir -p "$CONF_DIR"
            printf '%s\n' "$pattern" >> "$offered"
        done
    fi
    printf '%s\n' "$lines"
}

# The settings window's own wm_class, which is blurred whenever anything is.
#
# Written out here rather than read from $GUI_APP_ID in lib/steps-gui.sh: that
# file is sourced after this one and the two are separate concerns, so the string
# is duplicated and tools/check-app-blur-lists.sh asserts the two copies agree.
# gui/aura_glass_settings.py holds a third, for the same reason and with the same
# check behind it.
APP_BLUR_SELF="io.github.DevWebeloper.AuraGlassSettings"

# Does one pattern cover the settings window?
#
# wildcardToRegex in the extension's components/applications.js anchors a pattern
# at both ends, turns * into .* and ? into ., and compiles case-insensitively —
# which is what a bash glob under nocasematch does. The one difference is [abc]:
# the extension escapes the brackets and matches them literally. No wm_class has
# brackets in it, and this one certainly does not. A title: entry never covers it
# (the literal prefix does not match the class), which is right: it tests the
# window title, so it says nothing about this class.
app_blur_covers_self() {
    local pattern="$1" matched=0 restore
    restore="$(shopt -p nocasematch)"
    shopt -s nocasematch
    case "$APP_BLUR_SELF" in
        $pattern) matched=1 ;;
    esac
    eval "$restore"
    [ "$matched" = 1 ]
}

# Lines on stdin -> the same lines with the settings window on them.
#
# The window is the one place the glass is explained, so it is the one window
# that must never be the exception to it: unblurred, it shows an opaque grey
# panel while describing the blur, and the per-app lists it opens are drawn in
# a window that proves the setting does not work. Nothing else here is pinned,
# and this is not a general mechanism — it is one class, named once.
#
# Pinned rather than added to APP_BLUR_ALLOW_DEFAULT, because a default is only
# consulted when there is no memo, and every machine that has run an earlier
# release has one. Skipped when a pattern already covers it, so a user who wrote
# their own wildcard for it does not get a duplicate underneath.
app_blur_pin_allow() {
    local lines pattern
    lines="$(cat)"
    while IFS= read -r pattern; do
        [ -n "${pattern// /}" ] || continue
        if app_blur_covers_self "$pattern"; then
            printf '%s\n' "$lines"
            return 0
        fi
    done <<< "$lines"
    printf '%s\n%s\n' "$APP_BLUR_SELF" "$lines"
}

# Lines on stdin -> the same lines, minus anything that would block the window.
#
# The other half of the pin. In `all` mode the allow list is not read at all, so
# keeping the window blurred there means dropping whatever excludes it — and the
# shipped block list does not name it, but `*aura*` from a user who wanted their
# own theme's windows left alone would.
app_blur_pin_block() {
    local pattern
    while IFS= read -r pattern; do
        [ -n "${pattern// /}" ] || continue
        app_blur_covers_self "$pattern" && continue
        printf '%s\n' "$pattern"
    done
}

# The list to use, one pattern per line: an explicit flag wins, else the user's
# memo, else the shipped default. Same precedence as every other remembered
# choice here, so a flag is a one-run override that then becomes the memory.
app_blur_lines() {
    local given="$1" override="$2" memo="$3"; shift 3
    # `given` rather than a non-empty override, because clearing a list is a
    # thing a user does: --app-blur-allow "" and the settings window removing the
    # last row both mean an empty list, and testing the value alone read that as
    # "no flag" and quietly reinstated the previous one.
    if [ -n "$given" ]; then
        printf '%s\n' "$override" | tr ',' '\n'
    elif [ -r "$memo" ]; then
        cat "$memo"
    else
        printf '%s\n' "$@"
    fi
}

# Lines on stdin -> a GVariant array literal for dconf write.
#
# By the time the settings window has been near it a pattern is arbitrary text,
# and it is about to be spliced into a literal that dconf parses. Two characters
# matter: an apostrophe ends the string early, which dconf rejects outright, and
# a backslash escapes whatever follows it, which dconf accepts as a different
# string than the one meant — 'weird\name' arrives carrying a newline. The first
# is a failed install with a message about GVariant syntax; the second is an
# entry that silently never matches.
#
# Escaped explicitly rather than by leaning on python's repr. repr does in fact
# produce valid GVariant for every pattern anyone would type — it quotes and
# escapes compatibly — but it is a function whose contract is "readable python",
# and relying on the two staying in agreement is a bet with no upside.
# tools/check-app-blur-lists.sh parses the result back with GLib's own parser.
app_blur_literal() {
    python3 -c '
import sys


def gvariant(s):
    return "\x27" + s.replace("\\", "\\\\").replace("\x27", "\\\x27") + "\x27"


lines = [l.strip() for l in sys.stdin]
print("[%s]" % ", ".join(gvariant(l) for l in lines if l))'
}

# The window blur is its own opt-in, not a consequence of anything else.
#
# It is the most expensive thing this preset can switch on — a blur behind every
# window, rebuilt as the window moves, which measured the overview at p90 99%
# GPU against 32% without it on an RX 7600 — and it only becomes visible at all
# once --app-transparency has made the surfaces translucent. Paired with
# --app-transparency it is a real effect for a real cost; on its own it is a
# cost for almost nothing, since the window sits at 94% opacity.
#
# The cheaper way to the same readable, see-through window is the tint: darken
# the ground under the alpha instead of blurring what is behind it. That costs
# no GPU at all. See TOKEN_APP_TINT in tokens/tokens.sh.
#
# Deliberately not remembered, like the popup-blur memo it sits beside: a flag
# that persists past the run that set it is how --no-blur left menus unblurred
# after a return to glass.
apply_app_blur() {
    local base=/org/gnome/shell/extensions/blur-my-shell
    local want="${WANT_WINDOW_BLUR:-1}" memo="$CONF_DIR/window-blur"
    local scope="${APP_BLUR_SCOPE:-all}" scope_memo="$CONF_DIR/app-blur-scope"
    local allow_memo="$CONF_DIR/app-blur-allow" block_memo="$CONF_DIR/app-blur-block"

    if [ "${WANT_BLUR:-1}" != 1 ]; then
        run dconf write "$base/applications/blur" false
        skip "window blur off with the rest of it (--no-blur)"
        return 0
    fi

    if [ -z "${WINDOW_BLUR_EXPLICIT:-}" ] && [ -r "$memo" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
        want="${want:-1}"
    fi

    if [ -z "${APP_BLUR_SCOPE_EXPLICIT:-}" ] && [ -r "$scope_memo" ]; then
        scope="$(cat "$scope_memo" 2>/dev/null || true)"
        scope="${scope:-all}"
    fi

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
        printf '%s\n' "$scope" > "$scope_memo"
    fi

    if [ "$want" != 1 ]; then
        run dconf write "$base/applications/blur" false
        skip "window blur off — pass --window-blur if you want it"
        return 0
    fi

    # Both lists are written in both modes. Only one is consulted — enable-all
    # decides which — but leaving the other at whatever a previous run or a
    # previous version put there means switching modes later picks up a stale
    # list, which reads as the mode switch having done something else as well.
    local allow_lines block_lines allow block
    allow_lines="$(app_blur_lines "${APP_BLUR_ALLOW_EXPLICIT:-}" "${APP_BLUR_ALLOW:-}" "$allow_memo" "${APP_BLUR_ALLOW_DEFAULT[@]}")"
    block_lines="$(app_blur_lines "${APP_BLUR_BLOCK_EXPLICIT:-}" "${APP_BLUR_BLOCK:-}" "$block_memo" "${APP_BLUR_BLOCK_DEFAULT[@]}")"

    # After the flag/memo/default choice and before anything is written, so the
    # memo the settings window reads back is the list that reached dconf. An
    # empty allow list is still emptied by --app-blur-allow "" — it comes out of
    # this holding the settings window and nothing else, which is a list with
    # nothing of the user's on it rather than a list that ignored them.
    allow_lines="$(printf '%s\n' "$allow_lines" | app_blur_pin_allow)"
    block_lines="$(printf '%s\n' "$block_lines" | app_blur_offer_block "${APP_BLUR_BLOCK_EXPLICIT:-}" | app_blur_pin_block)"

    allow="$(printf '%s\n' "$allow_lines" | app_blur_literal)"
    block="$(printf '%s\n' "$block_lines" | app_blur_literal)"

    # Written back every real run, not only when a flag supplied them, so the
    # memo is always what is installed. The settings window reads these files to
    # show the lists, and a missing memo would have it show an empty list for a
    # dconf key that is not empty at all. A preview is not a real run and writes
    # neither — see remembering() in lib/common.sh.
    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$allow_lines" > "$allow_memo"
        printf '%s\n' "$block_lines" > "$block_memo"
    fi

    run dconf write "$base/applications/whitelist" "$allow"
    run dconf write "$base/applications/blacklist" "$block"

    if [ "$scope" = "all" ]; then
        run dconf write "$base/applications/enable-all" true
        run dconf write "$base/applications/blur" true
        ok "window blur on for ALL applications except the block list (enable-all: true)"
    else
        run dconf write "$base/applications/enable-all" false
        run dconf write "$base/applications/blur" true
        ok "window blur on behind the allowed applications only (Nautilus, Settings, Terminal, etc.)"
    fi
    if [ -z "${APP_TRANSPARENCY:-}" ] || [ "${APP_TRANSPARENCY:-0}" = 0 ]; then
        warn "without --app-transparency the windows stay 94% opaque, so very"
        warn "little of that blur will be visible for what it costs"
    fi
}

apply_popup_blur() {
    local base=/org/gnome/shell/extensions/blur-my-shell
    local want="${WANT_POPUP_BLUR:-1}" memo="$CONF_DIR/popup-blur"

    # --no-blur turns this off as a consequence of turning everything off, not
    # because the user asked for flat popups. Remembering it would outlive the
    # mode: installing --no-blur and later going back to glass came up with
    # blurred windows and unblurred menus, because the memo said 0 and nothing
    # on the second run contradicted it. So performance neither reads nor writes
    # the memo — it leaves whatever the last real choice was intact, ready for
    # the next glass install.
    if [ "${WANT_BLUR:-1}" != 1 ]; then
        run dconf write "$base/popup/blur" false
        skip "popup blur off with the rest of it (--no-blur)"
        return 0
    fi

    if [ -z "${POPUP_BLUR_EXPLICIT:-}" ] && [ -r "$memo" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
        want="${want:-1}"
    fi

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
    fi

    if [ "$want" != 1 ]; then
        run dconf write "$base/popup/blur" false
        skip "popup blur off — menus keep the flat translucent look"
        return 0
    fi

    run dconf write "$base/popup/blur" true
    run dconf write "$base/popup/static-blur" false
    ok "popup blur on, dynamic — sampling live surface behind popups"
}

# Whether the volume and brightness pill names the speaker or screen it changes.
# Off by default, because the popup reads best as an icon and a bar. Custom OSD shows
# that label only for a popup that has both a label and a level (osd-all), so
# label-nolevel is left alone. Only label-all moves: the other three entries may
# be the user's from Custom OSD's own window. Written on every run for the reason
# apply_fullscreen_blur is, and before sync_osd_profile, because osd-all is in the
# profile that window loads back.
apply_osd_device_name() {
    local key=/org/gnome/shell/extensions/custom-osd/osd-all
    local want="${OSD_DEVICE_NAME:-}" memo="$CONF_DIR/osd-device-name"

    if [ -z "${OSD_DEVICE_NAME_EXPLICIT:-}" ] || [ -z "$want" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi
    [ "$want" = 1 ] || want=0

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
    fi

    local current label=false
    [ "$want" = 1 ] && label=true
    current="$(dconf read "$key" 2>/dev/null || true)"
    # The core.ini value, for a key that was reset since it was loaded.
    [ -n "$current" ] || current="{'icon-all': false, 'label-all': false, 'level-all': true, 'numeric-all': false}"
    run dconf write "$key" "$(printf '%s' "$current" | sed -E "s/('label-all': )(true|false)/\1$label/")"

    if [ "$want" = 1 ]; then
        ok "the volume and brightness popup shows the device name (remembered for later runs)"
    else
        ok "the volume and brightness popup shows no device name"
    fi
}

# Which design the volume and brightness popup wears, --osd-style capsule|tab.
# The capsule is the default, for a missing memo and for one this does not know.
# Top-level rather than in a mode drawer: it is a shape, and both modes have the
# same one. Written on every run for the reason apply_fullscreen_blur is, and
# before sync_osd_profile, because osd-style is in the profile it saves.
#
# The radius and which corners take it are Blur My Shell's half of a shape the
# theme paints, so they have to move with it (CLAUDE.md rule 3). They are written
# with no blur on as well, unlike apply_radius_dconf's, because the keys cost
# nothing without Blur My Shell and this way a switch to frosted finds them right.
#
# Safe to run ahead of the extensions it talks to, which is what a retune does
# before the rebuilt ones are loaded: Custom OSD without the patch ignores
# osd-style and keeps its pill, and Blur My Shell without its patch ignores the
# corners key. The radius does reach it, and 20 suits that pill better than the
# default 48 this key had until now.
apply_osd_style() {
    local osd=/org/gnome/shell/extensions/custom-osd
    local popup=/org/gnome/shell/extensions/blur-my-shell/popup
    local want="${OSD_STYLE:-}" memo="$CONF_DIR/osd-style"

    if [ -z "${OSD_STYLE_EXPLICIT:-}" ] || [ -z "$want" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi
    [ "$want" = tab ] || want=capsule

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
    fi

    run dconf write "$osd/osd-style" "'$want'"
    if [ "$want" = tab ]; then
        run dconf write "$popup/osd-window-corner-radius" "$TOKEN_RADIUS_OSD_TAB"
        run dconf write "$popup/osd-window-rounded-corners" 2
    else
        run dconf write "$popup/osd-window-corner-radius" "$TOKEN_RADIUS_OSD_CAPSULE"
        run dconf write "$popup/osd-window-rounded-corners" 0
    fi

    ok "the volume and brightness popup is the $want (remembered for later runs)"
}

# Opacity and background tint for the volume and brightness popup.
# Solid/performance mode forces alpha=100.0, matching dconf/solid.ini.
#
# #000000 is "no tint picked", not black. The capsule then keeps the preset's dark
# grey, and the tab takes the accent colour (tab-accent), because it hangs from the
# bar and reads as a piece of the theme. The accent is not resolved here: the
# patched Custom OSD hands St the keyword, so a change made in GNOME Settings shows
# without a retune. Written whatever the design, because only the tab reads it and
# --osd-style then has nothing to keep in step.
apply_osd_background() {
    local osd=/org/gnome/shell/extensions/custom-osd
    local opacity="${OSD_OPACITY:-}" memo_opacity="$CONF_DIR/osd-opacity"
    local tint="${OSD_TINT:-}" memo_tint="$CONF_DIR/osd-tint"

    if [ -z "${OSD_OPACITY_EXPLICIT:-}" ] || [ -z "$opacity" ]; then
        opacity="$(cat "$memo_opacity" 2>/dev/null || true)"
    fi
    case "$opacity" in
        ''|*[!0-9]*) opacity=60 ;;
        *) [ "$opacity" -ge 10 ] && [ "$opacity" -le 100 ] || opacity=60 ;;
    esac

    if [ -z "${OSD_TINT_EXPLICIT:-}" ] || [ -z "$tint" ]; then
        tint="$(cat "$memo_tint" 2>/dev/null || true)"
    fi
    case "$tint" in
        \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
        *) tint="#000000" ;;
    esac

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$opacity" > "$memo_opacity"
        printf '%s\n' "$tint" > "$memo_tint"
    fi

    local alpha
    if [ "${GLASS_MODE:-}" = performance ]; then
        alpha="100.0"
    else
        alpha="$(printf '%.1f' "$opacity")"
    fi

    local bgcolor tab_accent=false
    if [ "$tint" = "#000000" ]; then
        tab_accent=true
        bgcolor="['0.11', '0.11', '0.12', '1.0']"
    else
        bgcolor="$(python3 -c "
t = '$tint'
r, g, b = int(t[1:3], 16) / 255.0, int(t[3:5], 16) / 255.0, int(t[5:7], 16) / 255.0
print(f\"['{r:.2f}', '{g:.2f}', '{b:.2f}', '1.0']\")
")"
    fi

    run dconf write "$osd/alpha" "$alpha"
    run dconf write "$osd/bgcolor" "$bgcolor"
    run dconf write "$osd/tab-accent" "$tab_accent"

    ok "volume and brightness popup background updated (remembered for later runs)"
}

# Custom OSD keeps a set of named profiles beside the live settings, and its
# preferences window overwrites the live settings with the active profile the
# moment one is picked from the list. The preset above only writes the live
# settings, so without this the popup would quietly go back to stock the first
# time anyone opened that page. Copying the loaded values into the Default
# profile makes the preset what "Default" actually means.
sync_osd_profile() {
    [ "${WANT_OSD:-1}" = 1 ] || return 0
    local schemas="$EXT_DIR/custom-osd@neuromorph/schemas"
    [ -d "$schemas" ] || return 0

    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: save the OSD preset into Custom OSD's Default profile"
        return 0
    fi

    python3 - "$schemas" <<'PY' || { warn "could not sync the OSD profile"; return 0; }
import sys
import gi
from gi.repository import Gio, GLib

source = Gio.SettingsSchemaSource.new_from_directory(
    sys.argv[1], Gio.SettingsSchemaSource.get_default(), False)
schema = source.lookup("org.gnome.shell.extensions.custom-osd", False)
if schema is None:
    sys.exit(1)
settings = Gio.Settings.new_full(schema, None, None)

# The same exclusions the extension's own "save profile" uses: these are
# either global or set per popup type rather than per profile.
skip = {"default-font", "profiles", "active-profile",
        "icon", "label", "level", "numeric", "showosd", "clock-osd"}
profile = {k: settings.get_value(k) for k in schema.list_keys() if k not in skip}

existing = settings.get_value("profiles")
merged = {}
for i in range(existing.n_children()):
    entry = existing.get_child_value(i)
    merged[entry.get_child_value(0).get_string()] = entry.get_child_value(1).get_variant()
merged["Default"] = GLib.Variant("a{sv}", profile)

settings.set_value("profiles", GLib.Variant("a{sv}", merged))
settings.set_string("active-profile", "Default")
Gio.Settings.sync()
PY
    ok "OSD preset saved as Custom OSD's Default profile"
}

# Whether this run just cleared NAME's memo (--reset moving it aside, or a look
# that does not have it). The apply_* functions that do nothing when no memo
# exists, because the value they set is shared with GNOME's own settings, use
# it to tell "never chosen, leave it" from "chosen and now forgotten, put back
# what was there". Empty on every other run, so a flagless run on an install that
# never chose them still touches nothing.
memo_cleared() {
    case "${CLEARED_MEMOS:-}" in
        *" $1 "*) return 0 ;;
    esac
    return 1
}

# Whether this run is the one that chooses NAME after it was unset: the value
# live now is then somebody else's, and apply_grain and apply_window_buttons keep
# it in $BACKUP_DIR/NAME.before for memo_cleared to put back. A look load writes
# the memos before anything is applied, so the file alone cannot answer;
# look_replace_memos names the ones it added. Not gsettings_backup_once, which
# keeps the first value forever: here the user may have set it by hand again
# since the choice was last undone, and the newest one is theirs.
memo_first_chosen() {
    [ -e "$CONF_DIR/$1" ] || return 0
    case "${ADDED_MEMOS:-}" in
        *" $1 "*) return 0 ;;
    esac
    return 1
}

# Blur My Shell's noise effect lays film grain over every blurred surface. It
# is generated per physical pixel and its strength is not scaled by anything,
# so how it reads depends on the panel and the GPU: the value that gives a
# frosted texture on one machine can look like television static on another.
#
# The preset ships the tuned strength. This makes it adjustable without hand
# editing a nested dconf blob, and — because dconf load rewrites the whole
# pipelines key — remembers the choice so the next install does not silently
# put the grain back.
apply_grain() {
    local want="${GRAIN:-}" memo="$CONF_DIR/grain" keep="" back=""
    if [ -z "$want" ] && [ -f "$memo" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi
    # No memo is "leave it", except right after one was cleared (--reset, or a
    # look without grain): then each noise effect gets back the strength it had
    # before the choice, or the old one would stay live with nothing left to say
    # it was chosen. Per effect, because they differ: Blur My Shell's liquid and
    # vapor pipelines carry 0.1 where the shipped ones carry 0.0. An effect with
    # no record (chosen before records were kept) gets the shipped 0.0.
    if [ -z "$want" ] && memo_cleared grain; then
        want=0
        back="$BACKUP_DIR/grain.before"
    elif [ -n "$want" ] && memo_first_chosen grain; then
        keep="$BACKUP_DIR/grain.before"
    fi
    [ -n "$want" ] || return 0

    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: set blur grain to $want"
        return 0
    fi

    python3 - "$want" "$keep" "$back" <<'PY' || { warn "could not set grain"; return 0; }
import os, re, subprocess, sys
want, keep, back = float(sys.argv[1]), sys.argv[2], sys.argv[3]
KEY = "/org/gnome/shell/extensions/blur-my-shell/pipelines"
cur = subprocess.run(["dconf", "read", KEY], capture_output=True, text=True).stdout.strip()
if not cur:
    sys.exit(0)
NOISE = re.compile(r"('id': <'([^']*)'>, 'params': <\{[^}]*?'noise': <)([0-9.]+)(>)")
if keep:
    live = [(m.group(2), m.group(3)) for m in NOISE.finditer(cur)]
    # All of them on the new strength already, with a record: an earlier try that
    # stopped before its memo. What is live then is ours, not the user's.
    if not (os.path.exists(keep) and all(float(v) == want for _, v in live)):
        os.makedirs(os.path.dirname(keep), exist_ok=True)
        with open(keep, "w") as out:
            out.writelines("%s %s\n" % pair for pair in live)
before = {}
if back and os.path.exists(back):
    with open(back) as kept:
        before = dict(line.split() for line in kept if len(line.split()) == 2)
new = NOISE.sub(lambda m: m.group(1) + repr(float(before.get(m.group(2), want))) + m.group(4), cur)
# Compared as numbers: see the note in apply_glass_style.
_num = re.compile(r"-?\d+\.\d+(?:e[-+]?\d+)?")
if (_num.sub(lambda m: repr(float(m.group())), new)
        != _num.sub(lambda m: repr(float(m.group())), cur)):
    subprocess.run(["dconf", "write", KEY, new], check=True)
PY
    # Nothing is chosen after a clear, so nothing is remembered: a memo of 0 here
    # would make the next full run write 0 over what was just put back.
    if memo_cleared grain && [ -z "${GRAIN:-}" ]; then
        ok "blur grain is back to what it was before it was chosen"
        return 0
    fi
    run mkdir -p "$CONF_DIR"
    printf '%s\n' "$want" > "$memo"
    ok "blur grain set to $want (remembered for future installs)"
}

# How far each blur reaches and how bright it comes out, as percentages of the
# tuned values in dconf/core.ini.
#
# Two main numbers, one for each, cover every blurred surface at once:
# --blur-strength scales every pipeline's radius and --blur-brightness every
# pipeline's brightness. Those tuned values are already in proportion to each
# other, chosen against what each surface sits in front of, so scaling keeps the
# proportions: the top bar stays heavier than the dock at every strength, and the
# lock screen stays dimmer than the rest at every brightness.
#
# Three surfaces can step out of the main numbers: windows, popups (menus, Quick
# Settings and the notification banners Blur My Shell v76 blurs through the same
# pipeline) and the lock screen (whose pipeline the overview background and the
# top bar share). The top bar has no override of its own: it has to stay the
# overview's blur, or opening the overview flashes it (dconf/core.ini, above
# [blur-my-shell/panel]). --panel-blur-strength and --panel-brightness are
# accepted and ignored.
# Each override is in the same unit as its main number and replaces it for that
# surface alone, and `main` hands the surface back. A surface that was tuned
# keeps its own value when the main number moves; that is the point of tuning it.
# The dock, app folders and window list follow the main numbers only.
#
# v76 keeps a blur's radius and brightness only inside the `pipelines` blob, so
# this writes nothing else. Values are computed from dconf/core.ini's own blob
# rather than from what is live, so nothing compounds over repeated runs, and
# the surface a pipeline belongs to is read off the component that points at it
# rather than off a hard-coded id, so repointing one in core.ini moves this with
# it. Text rewriting rather than GVariant parsing: the blob round-trips through
# `dconf read`/`dconf write` as the text dconf prints, and a regex over existing
# params cannot invent keys that were not already there. Only the
# dual_kawase_blur effect's two params move, so the grain, the corner and the
# glass-style effects other writers keep in the same blob are left as they are.
#
# Remembered, like the grain beside it: dconf load puts the shipped blob back
# on every run, so an unremembered choice would last until the next install.
BLUR_STRENGTH_MIN=25
BLUR_STRENGTH_MAX=200
# 100 is the top because v76 clamps a blur's brightness to 0-1, so anything
# past a pipeline already tuned at 1.0 did nothing; 50 is the floor the old
# --popup-brightness had, below which the glass reads as a grey film.
BLUR_BRIGHTNESS_MIN=50
BLUR_BRIGHTNESS_MAX=100
# The user asked for a maximized static blur that can go fully black; the floor
# exists for the other surfaces only (0 allows fully black).
MAXIMIZED_BRIGHTNESS_MIN=0

# surface:memo-prefix:dconf component. The memo prefix names the flags too
# (--window-blur-strength, --window-brightness). maximized has no component key
# (apply_blur_pipelines names its pipeline) and its `main` follows window, not the
# main numbers, so a maximized window matches the others until it is set apart. It
# stays after window: apply_blur_pipelines and the settings window both read
# window's answer first.
BLUR_SURFACES="window:applications popup:popup lockscreen:lockscreen maximized:maximized"

# A per-surface memo, from its own file or — for the two brightness memos an
# earlier release wrote under another name — from that one. A legacy value at
# what that release wrote by default (100, and 115 for the popups) is `main`:
# every install has one, and reading it as an override would pin the surface
# at the main slider's old position. Anything else was chosen and stays.
# DIR KEY [LEGACY_KEY LEGACY_DEFAULT...]
surface_memo_read() {
    local dir="$1" key="$2" legacy="${3:-}" value d
    if [ -r "$dir/$key" ]; then
        value="$(cat "$dir/$key" 2>/dev/null || true)"
        printf '%s\n' "${value:-main}"
        return 0
    fi
    if [ -n "$legacy" ] && [ -r "$dir/$legacy" ]; then
        shift 3
        value="$(cat "$dir/$legacy" 2>/dev/null || true)"
        for d in "$@"; do [ "$value" = "$d" ] && { printf 'main\n'; return 0; }; done
        case "$value" in
            ''|*[!0-9]*) printf 'main\n' ;;
            *) [ "$value" -gt "$BLUR_BRIGHTNESS_MAX" ] && value="$BLUR_BRIGHTNESS_MAX"
               printf '%s\n' "$value" ;;
        esac
        return 0
    fi
    printf 'main\n'
}

# The legacy name and defaults surface_memo_read takes for a brightness memo.
surface_brightness_legacy() {
    case "$1" in
        window) printf '%s\n' "window-brightness 100" ;;
        popup)  printf '%s\n' "popup-brightness 100 115" ;;
        *)      printf '\n' ;;
    esac
}

# A value as this run will use it: a whole percentage inside LOW-HIGH, or
# `main`. A typed flag outside that dies in install.sh before anything is
# written; this is for a memo, which is warned about and handed back to main.
# NAME VALUE LOW HIGH
surface_value_checked() {
    local name="$1" value="$2" low="$3" high="$4"
    case "$value" in
        main) printf 'main\n'; return 0 ;;
        ''|*[!0-9]*) ;;
        *) if [ "$value" -ge "$low" ] && [ "$value" -le "$high" ]; then
               printf '%s\n' "$value"; return 0
           fi ;;
    esac
    warn "$name '$value' is not main or ${low}-${high} — following the main slider" >&2
    printf 'main\n'
}

# Fills the main and per-surface variables this run has not been given, from
# the top-level memos. The mode drawer has already filled them on a run with a
# mode (load_glass_mode_memos), so this only reaches the memos for a run
# without one.
resolve_blur_pipelines() {
    local entry surface var bvar legacy memo bmin
    [ -n "${BLUR_STRENGTH:-}" ] || BLUR_STRENGTH="$(cat "$CONF_DIR/blur-strength" 2>/dev/null || true)"
    BLUR_STRENGTH="${BLUR_STRENGTH:-100}"
    [ -n "${BLUR_BRIGHTNESS:-}" ] || BLUR_BRIGHTNESS="$(cat "$CONF_DIR/blur-brightness" 2>/dev/null || true)"
    BLUR_BRIGHTNESS="${BLUR_BRIGHTNESS:-100}"
    for entry in $BLUR_SURFACES; do
        surface="${entry%%:*}"
        var="$(printf '%s' "$surface" | tr '[:lower:]' '[:upper:]')_BLUR_STRENGTH"
        bvar="$(printf '%s' "$surface" | tr '[:lower:]' '[:upper:]')_BRIGHTNESS"
        if [ -z "${!var:-}" ]; then
            printf -v "$var" '%s' "$(surface_memo_read "$CONF_DIR" "$surface-blur-strength")"
        fi
        if [ -z "${!bvar:-}" ]; then
            legacy="$(surface_brightness_legacy "$surface")"
            # shellcheck disable=SC2086 # the legacy name and its defaults, split
            printf -v "$bvar" '%s' "$(surface_memo_read "$CONF_DIR" "$surface-blur-brightness" $legacy)"
        fi
        printf -v "$var" '%s' "$(surface_value_checked "--$surface-blur-strength" "${!var}" "$BLUR_STRENGTH_MIN" "$BLUR_STRENGTH_MAX")"
        bmin="$BLUR_BRIGHTNESS_MIN"
        [ "$surface" = maximized ] && bmin="$MAXIMIZED_BRIGHTNESS_MIN"
        printf -v "$bvar" '%s' "$(surface_value_checked "--$surface-brightness" "${!bvar}" "$bmin" "$BLUR_BRIGHTNESS_MAX")"
    done
    # The two main numbers have no `main` to fall back to, so a bad memo goes
    # back to the tuned 100.
    [ "$(surface_value_checked --blur-strength "$BLUR_STRENGTH" \
            "$BLUR_STRENGTH_MIN" "$BLUR_STRENGTH_MAX" 2>/dev/null)" = main ] \
        && { warn "--blur-strength '$BLUR_STRENGTH' is outside ${BLUR_STRENGTH_MIN}-${BLUR_STRENGTH_MAX} — using 100"; BLUR_STRENGTH=100; }
    [ "$(surface_value_checked --blur-brightness "$BLUR_BRIGHTNESS" \
            "$BLUR_BRIGHTNESS_MIN" "$BLUR_BRIGHTNESS_MAX" 2>/dev/null)" = main ] \
        && { warn "--blur-brightness '$BLUR_BRIGHTNESS' is outside ${BLUR_BRIGHTNESS_MIN}-${BLUR_BRIGHTNESS_MAX} — using 100"; BLUR_BRIGHTNESS=100; }
    return 0
}

apply_blur_pipelines() {
    local entry surface component var bvar spec=""
    # --no-blur leaves the rest of the theme intact but deliberately omits
    # Blur My Shell.  A normal call keeps its established behaviour; only the
    # private transient path has to stand down here, before it can recreate or
    # write any of that extension's dconf keys.
    if [ -n "${ADAPTIVE_BLUR:-}" ] && [ "${WANT_BLUR:-1}" != 1 ]; then
        skip "no blur — no transient Blur My Shell strength to apply"
        return 0
    fi
    resolve_blur_pipelines

    for entry in $BLUR_SURFACES; do
        surface="${entry%%:*}"; component="${entry#*:}"
        var="$(printf '%s' "$surface" | tr '[:lower:]' '[:upper:]')_BLUR_STRENGTH"
        bvar="$(printf '%s' "$surface" | tr '[:lower:]' '[:upper:]')_BRIGHTNESS"
        spec="$spec $component=${!var}/${!bvar}"
    done

    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: blur at ${BLUR_STRENGTH}%, brightness at ${BLUR_BRIGHTNESS}% (surfaces:$spec)"
        return 0
    fi

    # shellcheck disable=SC2086 # one argument per surface
    python3 - "$REPO_ROOT" "$BLUR_STRENGTH" "$BLUR_BRIGHTNESS" $spec <<'PY' || { warn "could not write the blur pipelines"; return 0; }
import os
import re
import subprocess
import sys

root, strength, brightness = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
BASE = "/org/gnome/shell/extensions/blur-my-shell"


def read(key):
    return subprocess.run(["dconf", "read", BASE + key],
                          capture_output=True, text=True).stdout.strip()


base_blob = ""
core_ini = os.path.join(root, "dconf", "core.ini")
if os.path.isfile(core_ini):
    with open(core_ini, "r", encoding="utf-8") as stream:
        for line in stream:
            if line.startswith("pipelines="):
                base_blob = line[len("pipelines="):].strip()
                break

EFFECT = re.compile(r"(\{'type': <'dual_kawase_blur'>, 'id': <'([^']+)'>, "
                    r"'params': <\{)([^}]*)(\}>)")
RADIUS = re.compile(r"('unscaled_radius': <)([0-9.e+-]+)(>)")
BRIGHT = re.compile(r"('brightness': <)([0-9.e+-]+)(>)")

baseline = {}
for match in EFFECT.finditer(base_blob):
    params = match.group(3)
    radius, bright = RADIUS.search(params), BRIGHT.search(params)
    baseline[match.group(2)] = (float(radius.group(2)) if radius else None,
                                float(bright.group(2)) if bright else None)

# Pipeline id -> (strength, brightness) for the surfaces that have their own;
# every other pipeline takes the main pair.
MAXIMIZED = "pipeline_aura_glass_maximized"
own = {}
window = (strength, brightness)
for arg in sys.argv[4:]:
    component, values = arg.split("=", 1)
    s, b = values.split("/", 1)
    main_s, main_b = window if component == "maximized" else (strength, brightness)
    pair = (main_s if s == "main" else int(s), main_b if b == "main" else int(b))
    if component == "applications":
        window = pair
    pipeline = MAXIMIZED if component == "maximized" else read("/%s/pipeline" % component).strip("'")
    if pipeline:
        own[pipeline] = pair

cur = read("/pipelines") or base_blob
if not cur:
    sys.exit(0)

# load_dconf skips core.ini on an existing install, and upgrade_bms_settings only
# moves one still below v76, so this is what brings the maximized pipeline to a
# blob written before it shipped. Its entry is the last in core.ini's dict.
if "'%s':" % MAXIMIZED not in cur:
    start = base_blob.find("'%s':" % MAXIMIZED)
    if start >= 0:
        cur = cur.rstrip()[:-1] + ", " + base_blob[start:].rstrip()

# The blob is a dict keyed by pipeline id, so each pipeline's effects sit
# between its own key and the next one.
KEY = re.compile(r"'(pipeline_[^']+)': \{")
marks = [(m.start(), m.group(1)) for m in KEY.finditer(cur)]


def owner(pos):
    name = None
    for start, pipeline in marks:
        if start > pos:
            break
        name = pipeline
    return name


def rewrite(match):
    s, b = own.get(owner(match.start()), (strength, brightness))
    base_radius, base_bright = baseline.get(match.group(2), (None, None))
    params = match.group(3)
    if base_radius is not None:
        # Floored at 1: a radius of 0 is not a fainter blur, it is the effect
        # switched off, and the switches on the Glass page are where that
        # answer lives. Capped at 100, the most v76 accepts.
        radius = min(100.0, max(1.0, round(base_radius * s / 100.0, 1)))
        params = RADIUS.sub(lambda m: "%s%r%s" % (m.group(1), radius, m.group(3)), params)
    if base_bright is not None:
        # Capped at 1.0, the most v76 accepts.
        bright = min(1.0, round(base_bright * b / 100.0, 2))
        params = BRIGHT.sub(lambda m: "%s%r%s" % (m.group(1), bright, m.group(3)), params)
    return match.group(1) + params + match.group(4)


new = EFFECT.sub(rewrite, cur)
# Compared as numbers: see the note in apply_glass_style.
_num = re.compile(r"-?\d+\.\d+(?:e[-+]?\d+)?")
if (_num.sub(lambda m: repr(float(m.group())), new)
        != _num.sub(lambda m: repr(float(m.group())), cur)):
    subprocess.run(["dconf", "write", BASE + "/pipelines", new], check=True)
PY

    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$BLUR_STRENGTH" > "$CONF_DIR/blur-strength"
        printf '%s\n' "$BLUR_BRIGHTNESS" > "$CONF_DIR/blur-brightness"
        for entry in $BLUR_SURFACES; do
            surface="${entry%%:*}"
            var="$(printf '%s' "$surface" | tr '[:lower:]' '[:upper:]')_BLUR_STRENGTH"
            bvar="$(printf '%s' "$surface" | tr '[:lower:]' '[:upper:]')_BRIGHTNESS"
            printf '%s\n' "${!var}" > "$CONF_DIR/$surface-blur-strength"
            printf '%s\n' "${!bvar}" > "$CONF_DIR/$surface-blur-brightness"
        done
    fi
    if [ -n "${ADAPTIVE_BLUR:-}" ]; then
        ok "blur at ${BLUR_STRENGTH}%, brightness at ${BLUR_BRIGHTNESS}% (transient adaptive value)"
    else
        ok "blur at ${BLUR_STRENGTH}%, brightness at ${BLUR_BRIGHTNESS}% of the tuned values (remembered for later runs)"
    fi
}

# The adaptive worker's transient overlay: "active" puts the desktop in
# Performance's state, "restore" puts it back to the remembered mode's.
#
# install.sh has already resolved this run as a retune to that mode (see the
# --adaptive-blur block there), so the WANT_*/APP_* values here are exactly the
# ones the app's Glass mode switch would resolve. This function therefore runs
# the same two steps the switch runs, load_dconf and install_css, instead of a
# hand-kept subset of them. The subset is what used to differ from the switch
# (KI-25): the tray sheet was the raw css/ copy rather than the rescaled,
# tinted, radius-matched one, the app tint sheet was dropped instead of
# rewritten, and hacks-level and the OSD alpha stayed on Frosted's values.
#
# What stays specific to a transient is the way back. The switch's own way
# back is the other mode's drawer, but an overlay changes no mode, so
# sync_mode_owned_keys sees "previous == target" on restore and writes nothing.
# The keys a mode owns are therefore saved on the way in and put back on the
# way out, which also keeps a per-component choice made inside Frosted (say,
# no lock screen blur) that a plain core.ini write-back would undo.
apply_adaptive_blur() {
    local action="$1"
    local base=/org/gnome/shell/extensions
    local state_dir="$CONF_DIR/adaptive-performance"
    local state_file="$state_dir/saved-mode-keys"
    # Written by an earlier release: blur-my-shell-relative "component/blur"
    # lines, no hacks-level and no OSD alpha. Read once on restore so an
    # overlay that was active across the update still ends cleanly.
    local legacy_file="$state_dir/saved-bms-blur"

    # The baseline is the remembered mode, not GLASS_MODE: for "active"
    # install.sh has just set that to performance so the run resolves like it.
    # Performance is the no-blur mode. Nothing records
    # a separate "blur" memo — reading one here meant the guard never fired, and
    # a restore in performance mode removed shell-80-solid.css and switched app
    # blur back on.
    local normal_mode=""
    if [ -r "$CONF_DIR/glass-mode" ]; then
        normal_mode="$(cat "$CONF_DIR/glass-mode" 2>/dev/null || true)"
    fi
    normal_mode="${normal_mode:-frosted}"
    case "$normal_mode" in
        performance)
            skip "baseline is already no-blur — skipping adaptive transition"
            return 0
            ;;
    esac

    local key value
    case "$action" in
        active)
            step "Applying adaptive performance no-blur state"
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: put the desktop in Performance's state, transiently"
                return 0
            fi
            # Turning individual blur pipelines off stands every blur shader and
            # background down without unloading the extension, which on GNOME
            # Shell 51 is a fatal Mutter/Clutter actor-metadata segfault. Nothing
            # here, nor in load_dconf's sync_mode_owned_keys, disables it.
            mkdir -p "$state_dir"
            if [ ! -f "$state_file" ]; then
                # What is there now, else core.ini's value for it: a key the
                # user never moved has nothing to read back, and restore still
                # needs an answer for it.
                local core_values; core_values="$(mode_owned_dconf_keys 1)"
                local pending="$state_file.tmp"
                : > "$pending"
                while IFS=$'\t' read -r key _; do
                    [ -n "$key" ] || continue
                    value="$(dconf read "$base/$key" 2>/dev/null || true)"
                    if [ -z "$value" ]; then
                        value="$(printf '%s\n' "$core_values" | awk -F'\t' -v k="$key" '$1 == k { print $2; exit }')"
                    fi
                    [ -n "$value" ] && printf '%s\t%s\n' "$key" "$value" >> "$pending"
                done < <(mode_owned_dconf_keys 0)
                mv -f "$pending" "$state_file"
            fi
            load_dconf
            install_css
            ok "adaptive no-blur state active (transient)"
            ;;
        restore)
            step "Restoring normal blur configuration"
            if [ "${DRY_RUN:-0}" = 1 ]; then
                info "dry-run: put the desktop back in the remembered mode's state"
                return 0
            fi
            local bms_uuid="${BMS_UUID:-blur-my-shell@aunetx}"
            if [ -d "$EXT_DIR/$bms_uuid" ] || [ -d "/usr/share/gnome-shell/extensions/$bms_uuid" ]; then
                if ! (gnome-extensions list --enabled 2>/dev/null | grep -qxF "$bms_uuid"); then
                    dequeue_from_disabled_extensions "$bms_uuid" || true
                    if ! run gnome-extensions enable "$bms_uuid" 2>/dev/null; then
                        enqueue_extension "$bms_uuid" || true
                    fi
                fi
            fi
            if [ -f "$state_file" ]; then
                while IFS=$'\t' read -r key value || [ -n "$key" ]; do
                    [ -n "$key" ] || continue
                    run dconf write "$base/$key" "$value"
                done < "$state_file"
                run rm -f "$state_file"
            else
                # Never saved, or a restore that already ran: the preset's own
                # values for the keys a mode owns.
                while IFS=$'\t' read -r key value; do
                    [ -n "$key" ] || continue
                    run dconf write "$base/$key" "$value"
                done < <(mode_owned_dconf_keys 1)
            fi
            if [ -f "$legacy_file" ]; then
                while IFS='=' read -r key value || [ -n "$key" ]; do
                    [ -n "$key" ] || continue
                    run dconf write "$base/blur-my-shell/$key" "${value:-true}"
                done < "$legacy_file"
                run rm -f "$legacy_file"
            fi
            load_dconf
            install_css
            ok "normal blur configuration restored"
            ;;
        *)
            die "unknown adaptive-blur action '$action' — pick active or restore"
            ;;
    esac
}

# Which of the titlebar buttons a window gets. Two answers rather than the free
# string the key takes: close alone, or all three. The rest of what
# button-layout can express — reordering, moving them to the left, the spacer —
# is not a thing this theme has an opinion about, and a text field that let
# someone type a layout Mutter silently ignores would be worse than no control.
#
# Does nothing at all unless asked, like apply_grain and unlike the theme keys
# in apply_gsettings. This one is shared with GNOME Tweaks and with anyone who
# set it by hand years ago, so a flagless install has no business asserting a
# value over theirs.
apply_window_buttons() {
    local want="${WINDOW_BUTTONS:-}" memo="$CONF_DIR/window-buttons" layout live
    local schema=org.gnome.desktop.wm.preferences before="$BACKUP_DIR/window-buttons.before"
    if [ -z "$want" ] && [ -f "$memo" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi
    if [ -z "$want" ] && memo_cleared window-buttons; then
        # The layout from before the choice, which may be one this theme has no
        # name for (an icon on the left). Reset first and set only if that is not
        # it, so a key that was never set goes back to unset.
        run gsettings reset "$schema" button-layout
        live="$(cat "$before" 2>/dev/null || true)"
        if [ -n "$live" ] && [ "$live" != "$(gsettings get "$schema" button-layout 2>/dev/null || true)" ]; then
            run gsettings set "$schema" button-layout "$live"
        fi
        return 0
    fi
    [ -n "$want" ] || return 0

    # appmenu is a dead token — the shell dropped the app menu in 3.32 — but it
    # is what the shipped default still says, so keeping it means the "all"
    # answer restores byte-for-byte what GNOME had before anyone touched this.
    case "$want" in
        close) layout="appmenu:close" ;;
        all)   layout="appmenu:minimize,maximize,close" ;;
        *)     warn "unknown window button layout '$want' — leaving it alone"
               return 0 ;;
    esac

    if [ "${DRY_RUN:-0}" != 1 ] && memo_first_chosen window-buttons; then
        live="$(gsettings get "$schema" button-layout 2>/dev/null || true)"
        # Already the new layout, with a record: an earlier try that stopped
        # before its memo, as in apply_grain.
        if [ ! -e "$before" ] || [ "$live" != "'$layout'" ]; then
            mkdir -p "$BACKUP_DIR"
            printf '%s\n' "$live" > "$before"
        fi
    fi
    run gsettings set "$schema" button-layout "$layout"
    if [ "${DRY_RUN:-0}" != 1 ]; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
    fi
}

# Tiling Assistant's maximize-with-gap, on with no screen gap for it to keep.
#
# Off, which is upstream's default, drag-to-top and tile-maximize really
# maximize the window. On, they resize it to the work area instead (tile() in
# its tilingWindowManager.js), so it fills the screen while Mutter and GTK never
# see it as maximized: the titlebar button stays maximize and the corners stay
# rounded. A gap is the one thing that is worth that for. A rect on all four
# work-area edges takes only the screen gaps (addGaps in its utility.js;
# window-gap goes between windows), so with those at 0 the key does nothing else.
#
# A screen gap above 0 was set on purpose, and the key stays. No preset can do
# this: no release shipped the key, so merge_dconf_preset would keep a true as
# the user's own, and a load would take the key from someone with a gap.
#
# Reset rather than written false, so nothing is left behind for uninstall, and
# read first: an unset key, which is also Tiling Assistant not being installed
# (dconf wants no schema for this), returns here. In apply_gsettings rather than
# load_dconf because the adaptive worker goes through load_dconf (C10).
apply_tiling_maximize() {
    local base=/org/gnome/shell/extensions/tiling-assistant gap
    [ "$(dconf read "$base/maximize-with-gap" 2>/dev/null || true)" = true ] || return 0
    for gap in single-screen-gap screen-top-gap screen-left-gap screen-right-gap screen-bottom-gap; do
        case "$(dconf read "$base/$gap" 2>/dev/null || true)" in
            ''|0) ;;
            *) return 0 ;;
        esac
    done
    run dconf reset "$base/maximize-with-gap"
    ok "Tiling Assistant maximizes for real (maximize-with-gap had no gap to keep)"
}

# Same shape as apply_window_buttons and for the same reason: cursor-size is
# a GNOME preference shared with Tweaks, not this project's styling, so a
# flagless install leaves it exactly where it found it.
# Sets one key in a GTK settings.ini. --follow-symlinks keeps a settings.ini
# that is a link into a dotfiles repo a link, where plain sed -i would swap it
# for a regular file. A file with no [Settings] header gets one first, because
# the append below anchors on it and would otherwise drop the key on every run.
set_gtk_ini_key() {
    local file="$1" key="$2" value="$3"
    if ! grep -q '^\[Settings\]' "$file"; then
        # A file whose last line has no newline would glue the header onto it.
        [ ! -s "$file" ] || [ -z "$(tail -c1 "$file")" ] || printf '\n' >> "$file"
        printf '[Settings]\n' >> "$file"
    fi
    sed -i --follow-symlinks "/^$key=/d" "$file"
    sed -i --follow-symlinks "/^\[Settings\]/a $key=$value" "$file"
}

apply_cursor_size() {
    local want="${CURSOR_SIZE:-}" memo="$CONF_DIR/cursor-size"
    if [ -z "$want" ] && [ -f "$memo" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi
    if [ -z "$want" ] && memo_cleared cursor-size; then
        run gsettings reset org.gnome.desktop.interface cursor-size
        want="$(gsettings get org.gnome.desktop.interface cursor-size 2>/dev/null || true)"
        if [ "${DRY_RUN:-0}" != 1 ] && [ -n "$want" ]; then
            [ ! -f "$HOME/.config/gtk-3.0/settings.ini" ] \
                || set_gtk_ini_key "$HOME/.config/gtk-3.0/settings.ini" gtk-cursor-theme-size "$want"
            [ ! -f "$HOME/.config/gtk-4.0/settings.ini" ] \
                || set_gtk_ini_key "$HOME/.config/gtk-4.0/settings.ini" gtk-cursor-theme-size "$want"
        fi
        return 0
    fi
    [ -n "$want" ] || return 0

    case "$want" in
        ''|*[!0-9]*) warn "unknown cursor size '$want' — leaving it alone"
                     return 0 ;;
    esac

    run gsettings set org.gnome.desktop.interface cursor-size "$want"
    if [ "${DRY_RUN:-0}" != 1 ]; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$want" > "$memo"
        if [ -f "$HOME/.config/gtk-3.0/settings.ini" ]; then
            set_gtk_ini_key "$HOME/.config/gtk-3.0/settings.ini" gtk-cursor-theme-size "$want"
        fi
        if [ -f "$HOME/.config/gtk-4.0/settings.ini" ]; then
            set_gtk_ini_key "$HOME/.config/gtk-4.0/settings.ini" gtk-cursor-theme-size "$want"
        fi
    fi
}

apply_accent() {
    # Accent is intentionally separable from the full interface-theme write:
    # it is GNOME's preference and a narrow GUI edit must not reset appearance.
    run gsettings set org.gnome.desktop.interface accent-color "$ACCENT"
    disable_accent_overriders
    if remembering; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "$ACCENT" > "$CONF_DIR/accent"
    fi
}

moga_variant_for_accent() {
    case "${1:-blue}" in
        blue)   printf 'Blue\n' ;;
        teal)   printf 'Cyan\n' ;;
        green)  printf 'Green\n' ;;
        yellow) printf 'Yellow\n' ;;
        orange) printf 'Orange\n' ;;
        red)    printf 'Red\n' ;;
        pink)   printf 'Rose\n' ;;
        purple) printf 'Purple\n' ;;
        slate)  printf 'Sky\n' ;;
        *)      printf 'Blue\n' ;;
    esac
}

moga_cursor_theme() {
    local variant
    variant="$(moga_variant_for_accent "${ACCENT:-blue}")"
    printf 'Aura-Glass-Moga-%s\n' "$variant"
}

# The Aura-Glass-Moga-* packs on disk are this project's files whatever the
# cursor memo says, so they are brought up to the current design on every run.
# "keep" (--no-cursors) only promises not to set cursor-theme, and a pointer
# picked from one of these packs before "Default" was chosen is still drawn
# from them: tying this to the cursor step left that pointer on the old
# picture through every update.
#
# Earlier runs wrapped every Xcursor in these packs as a PNG inside an SVG
# under cursors_scalable/. GNOME Shell 51 does draw that directory (St's
# svg-cursor comes ahead of Mutter's Xcursor loader), but the wrapper was
# only the same bitmap, with its blue channel taken from green, so the
# Xcursor files underneath are the better copy. Only our own wrappers go:
# an upstream vector set has no embedded PNG.
#
# recolor returns at once on a pack already redrawn (its marker), so this is
# about a second per pack once after an update and nothing after that.
refresh_moga_packs() {
    [ "${DRY_RUN:-0}" = 1 ] && return 0
    local c
    for c in "$HOME/.local/share/icons"/Aura-Glass-Moga-*; do
        [ -d "$c/cursors" ] || continue
        python3 "$REPO_ROOT/tools/moga_cursor.py" recolor "$c" >/dev/null \
            || warn "could not redraw the $(basename "$c") cursors"
        if grep -qs 'data:image/png;base64' "$c/cursors_scalable/default/default.svg"; then
            run rm -rf "$c/cursors_scalable"
        fi
    done
}

sync_cursor_theme_files() {
    local cursor="$1"
    [ -n "$cursor" ] || return 0
    [ "${DRY_RUN:-0}" = 1 ] && return 0

    mkdir -p "$HOME/.icons/default" "$HOME/.local/share/icons/default"
    printf '[Icon Theme]\nName=Default\nComment=Default Cursor Theme\nInherits=%s\n' "$cursor" > "$HOME/.icons/default/index.theme"
    printf '[Icon Theme]\nName=Default\nComment=Default Cursor Theme\nInherits=%s\n' "$cursor" > "$HOME/.local/share/icons/default/index.theme"

    # Expose custom cursor theme directories directly under ~/.icons for XWayland and legacy apps
    for c in "$HOME/.local/share/icons"/Aura-Glass-Moga-* "$HOME/.local/share/icons"/MacTahoe* "$HOME/.local/share/icons"/aosp*; do
        [ -d "$c" ] || continue
        ln -sfn "$c" "$HOME/.icons/$(basename "$c")"
    done

    if [ -f "$HOME/.config/gtk-3.0/settings.ini" ]; then
        set_gtk_ini_key "$HOME/.config/gtk-3.0/settings.ini" gtk-cursor-theme-name "$cursor"
    fi
    if [ -f "$HOME/.config/gtk-4.0/settings.ini" ]; then
        set_gtk_ini_key "$HOME/.config/gtk-4.0/settings.ini" gtk-cursor-theme-name "$cursor"
    fi
}

apply_cursor_theme() {
    local want="${CURSORS:-adwaita}" memo="$CONF_DIR/cursor-pack" cursor=""
    if [ -z "${CURSORS:-}" ] && [ -r "$memo" ]; then
        want="$(cat "$memo" 2>/dev/null || true)"
    fi

    refresh_moga_packs

    if [ "${WANT_CURSORS:-1}" != 1 ] || [ "$want" = keep ]; then
        cursor=""
    elif [ "$want" = mactahoe ] \
       && { [ -d "$HOME/.local/share/icons/MacTahoe-dark" ] \
            || [ -d "/usr/share/icons/MacTahoe-dark" ]; }; then
        cursor='MacTahoe-dark'
    elif [ "$want" = aosp ] \
       && { [ -d "$HOME/.local/share/icons/aosp-cursors" ] \
            || [ -d "/usr/share/icons/aosp-cursors" ]; }; then
        cursor='aosp-cursors'
    elif [ "$want" = moga ]; then
        cursor="$(moga_cursor_theme)"
        if [ ! -d "$HOME/.local/share/icons/$cursor/cursors" ]; then
            install_moga_cursors
        fi
    elif [ "$want" = original ]; then
        local o; o="$(gsettings_original cursor-theme)"
        cursor="${o:-Adwaita}"
    elif [ -d "$HOME/.local/share/icons/$want" ] \
         || [ -d "/usr/share/icons/$want" ] \
         || [ -d "$HOME/.icons/$want" ]; then
        cursor="$want"
    else
        cursor='Adwaita'
    fi

    if [ -n "$cursor" ]; then
        run gsettings set org.gnome.desktop.interface cursor-theme "$cursor"
        sync_cursor_theme_files "$cursor"
        APPLIED_CURSOR="$cursor"
    else
        APPLIED_CURSOR=""
    fi
    apply_wiggly_cursor

    if [ "${DRY_RUN:-0}" != 1 ]; then
        mkdir -p "$CONF_DIR"
        if [ "${WANT_CURSORS:-1}" = 1 ] && [ "$want" != keep ]; then
            printf '%s\n' "$want" > "$memo"
        else
            printf '%s\n' keep > "$memo"
        fi
    fi
}

# Wiggly's tuning keys come from extras.ini on a fresh install; an update
# leaves dconf alone, so a key never set is filled here with the same value.
#
# The magnified pointer is no longer chosen here. Patched by
# patch_wiggly_extension, Wiggly finds the active theme's pointer itself on
# every cursor-theme change, which also covers a theme set from GNOME Settings,
# Tweaks or gsettings, where this code never runs. cursor-path is reset on
# every run, whoever wrote it: a fixed picture there (an earlier run's copy
# under $CONF_DIR/wiggly-cursor, a theme's cursors_scalable/default, or one
# typed in Wiggly's preferences) replaces the shape matched from the screen and
# is drawn at its own size and tip. The patched extension also clears it as it
# is written, for a value typed while the session runs.
apply_wiggly_cursor() {
    [ "${DRY_RUN:-0}" = 1 ] && return 0
    case " ${EXT_EXTRA[*]:-} " in *" wiggly@mojarch "*) ;; *) return 0 ;; esac
    local base=/org/gnome/shell/extensions/wiggly
    local key val
    while IFS='=' read -r key val; do
        case "$key" in ''|'['*) continue ;; esac
        [ -n "$(dconf read "$base/$key" 2>/dev/null || true)" ] \
            || dconf write "$base/$key" "$val" 2>/dev/null || true
    done < <(sed -n '/^\[wiggly\]/,/^\[/p' "$REPO_ROOT/dconf/extras.ini")

    dconf reset "$base/cursor-path" 2>/dev/null || true
    [ -d "$CONF_DIR/wiggly-cursor" ] && run rm -rf "$CONF_DIR/wiggly-cursor"
    # A retune or the settings app's Apply never runs install_extensions, so a
    # Wiggly that GNOME's updater swapped for the stock one stayed stock
    # whatever was re-applied. A no-op when the patch is already in.
    patch_wiggly_extension
    return 0
}

apply_moga_cursor_theme() {
    CURSORS=moga apply_cursor_theme
}

# The icon-theme key and the memo behind it, which an icon-pack Apply also runs.
apply_icon_theme() {
    # apply_gsettings sets prefer-dark, so pick the dark half of the pair here
    # and save the agent a visible swap a moment later.
    #
    # Nothing is resolved at all when the icons are being kept. --no-icons is a
    # promise not to touch the key, and the promise has to hold in this step
    # too: it used to write icon-theme whatever the flag said, so "Default"
    # installed no pack and then pointed the key at one anyway — and every
    # later run, flagless or from the window, put this theme's pack back over
    # whatever GNOME Tweaks or anything else had set since.
    local base icons="" system
    if [ "${WANT_ICONS:-1}" = 1 ]; then
        base="$(icon_base)"
        icons="$(icon_variant "$base" Dark || true)"
        [ -n "$icons" ] \
            || { warn "icon theme $base is not installed — falling back to Adwaita"; icons="Adwaita"; base="Adwaita"; }
        system="$(system_icons_choice)"
        if remembering; then
            mkdir -p "$CONF_DIR"
            printf '%s\n' "$system" > "$CONF_DIR/system-icons"
            # What icon-sync swaps the halves of. A pack that follows the accent
            # changes name here without install_icons running, and the old name
            # put the old colour back at the next login.
            printf '%s\n' "$base" > "$CONF_DIR/icons"
        fi
        if [ "$system" = lucide ]; then
            write_system_icons "$base"
            icons="$SYSTEM_ICONS_PREFIX$icons"
        fi
    fi

    APPLIED_ICONS="$icons"
    if [ -n "$icons" ]; then
        run gsettings set org.gnome.desktop.interface icon-theme   "$icons"
        prune_system_icons "$system" "$base"
    fi

    # Remembered so the next flagless run comes back to this accent rather than
    # to the default. install.sh reads it back before validating. Written here
    # rather than at parse time so that a run which died before this point
    # leaves the previous answer standing.
    if [ "${DRY_RUN:-0}" != 1 ]; then
        mkdir -p "$CONF_DIR"
        # "keep" is the memo for --no-icons, and the reason it has to exist:
        # without it the next flagless run reads the last pack out of icon-pack
        # and installs it again, which is the same override by a slower route.
        # remember_icon_pack writes the other answers, from install_icons.
        if [ "${WANT_ICONS:-1}" != 1 ]; then
            printf '%s\n' keep > "$CONF_DIR/icon-pack"
        fi
    fi
}

apply_gsettings() {
    step "Setting themes and accent"

    # prefer-dark and the accent are GNOME's own keys and a preference of the
    # user's, not this theme's styling, so they stand in every mode, as do the
    # GTK and shell themes: Performance is the theme with the blur removed.
    #
    # Written on every full run and full retune, not only the first install,
    # and on purpose (KI-16, decided 2026-10-15): the theme is dark-only — every
    # sheet, tint and the frosted ladder are tuned against a dark ground — so a
    # light color-scheme under it is a broken look, not a preference the theme
    # can honour. A retune is the way back to the look as designed.
    run gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
    apply_accent
    run gsettings set org.gnome.desktop.interface gtk-theme "$THEME_NAME"
    run dconf write /org/gnome/shell/extensions/user-theme/name "'$THEME_NAME'"
    apply_icon_theme

    apply_cursor_theme

    # Here rather than in load_dconf: it is a gsettings key like the four above,
    # and this is the step that runs in the --settings-only path with them.
    apply_window_buttons
    apply_cursor_size
    apply_font
    apply_tiling_maximize
    run gsettings set org.gnome.shell disable-extension-version-validation true

    # "left alone" rather than a name, because there is no name to give: the
    # key was not read and not written, and printing what it happens to hold
    # would read like this run had set it.
    local icon_say="${APPLIED_ICONS:-left alone}" cursor_say="${APPLIED_CURSOR:-left alone}"
    local font_say; font_say="$(font_family)"; font_say="${font_say:-system}"
    ok "gtk-theme=$THEME_NAME  icons=$icon_say  cursor=$cursor_say  accent=$ACCENT  font=$font_say"
}

# The three keys that carry the interface font, and the memo behind them.
#
# Three rather than one because GNOME splits the job: font-name is every label,
# menu and button; document-font-name is what text views and the document
# viewers read; and titlebar-font is Mutter's, under a different schema. Setting
# one and not the others is how a desktop ends up in two typefaces at once, so
# they move together.
#
# monospace-font-name is not here on purpose. None of the three fonts offered
# has a monospaced face, and writing one of them into that key would put a
# proportional font behind every terminal and code view on the machine.
#
# Font size is not this project's to have an opinion about: someone who set
# theirs to 10 or 12 did so about their screen, not about this theme. The size
# already in the key is kept and only the family is replaced, which is also
# what makes --font system able to be a true undo — it puts back exactly what
# gsettings_backup_once recorded, size and all.
apply_font() {
    local family; family="$(font_family)"

    # Recorded before the first write, so that --font system has something to
    # go back to that is the user's rather than GNOME's. Three separate names
    # because gsettings_backup_once keys its file by the name it is given.
    gsettings_backup_once org.gnome.desktop.interface font-name font-name
    gsettings_backup_once org.gnome.desktop.interface document-font-name document-font-name
    gsettings_backup_once org.gnome.desktop.wm.preferences titlebar-font titlebar-font

    if [ -z "$family" ]; then
        # Not `gsettings reset`: what is being restored is the font from before
        # this project first ran, and on a machine where that was already a
        # choice of the user's, reset would throw it away in favour of GNOME's
        # default. Reset is the fallback for a machine with nothing recorded,
        # which is the only case where GNOME's default is the honest answer.
        local key orig
        for key in font-name document-font-name; do
            orig="$(gsettings_original "$key")"
            if [ -n "$orig" ]; then
                run gsettings set org.gnome.desktop.interface "$key" "$orig"
            else
                run gsettings reset org.gnome.desktop.interface "$key"
            fi
        done
        orig="$(gsettings_original titlebar-font)"
        if [ -n "$orig" ]; then
            run gsettings set org.gnome.desktop.wm.preferences titlebar-font "$orig"
        else
            run gsettings reset org.gnome.desktop.wm.preferences titlebar-font
        fi
    else
        run gsettings set org.gnome.desktop.interface font-name \
            "$family $(font_size_now org.gnome.desktop.interface font-name)"
        run gsettings set org.gnome.desktop.interface document-font-name \
            "$family $(font_size_now org.gnome.desktop.interface document-font-name)"
        # Bold, because that is what GNOME's own default titlebar-font is
        # (Cantarell Bold 11) and a window title is the one place the desktop
        # asks for weight.
        run gsettings set org.gnome.desktop.wm.preferences titlebar-font \
            "$family Bold $(font_size_now org.gnome.desktop.wm.preferences titlebar-font)"
    fi

    # Remembered like the accent and the packs: a later flagless run has no
    # other way to know which font was chosen, and would come back to leaving
    # the keys alone over a deliberate --font.
    if [ "${DRY_RUN:-0}" != 1 ]; then
        mkdir -p "$CONF_DIR"
        printf '%s\n' "${FONT:-system}" > "$CONF_DIR/font"
    fi
}

# The size currently in one of the three font keys, or 11 where there is not
# one to read. Read live rather than out of the backup: someone who moved their
# interface font to 10 or 12 after installing did so about their screen, and a
# later run that put the recorded size back would undo it every time.
#
# "Cantarell 11" is a family and a size in one string, and only the trailing
# bare number is the size — "Cantarell Bold" has none, and neither has an empty
# key. gsettings prints strings quoted, so the quotes come off first.
font_size_now() {
    local desc last
    desc="$(gsettings get "$1" "$2" 2>/dev/null || true)"
    desc="${desc#\'}"; desc="${desc%\'}"
    last="${desc##* }"
    case "$last" in
        ''|*[!0-9]*)      printf '11\n' ;;
        "$desc")          printf '11\n' ;;   # no space in it: a family alone
        *)                printf '%s\n' "$last" ;;
    esac
}
