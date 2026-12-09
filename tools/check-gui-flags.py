#!/usr/bin/env python3
"""Assert the settings window builds install.sh arguments install.sh accepts.

gui/aura_glass_settings.py sends only the flags that changed, which keeps it out
of the business of resolving precedence — but it puts it squarely in the business
of not emitting a combination install.sh refuses. There is at least one: passing
--no-blur alongside --window-blur is a hard error by design, because whichever
way it were silently resolved would be the opposite of what half the people
writing it meant.

So this checks two different things:

  composition — the exact argument list for a set of transitions, including the
      ones where a flag has to be restated because another flag moved it. Reading
      these cases is the fastest way to see what Apply will do.

  acceptance — every one of those lists is then fed to install.sh --settings-only
      --dry-run, which parses and resolves it against the real precedence rules
      and changes nothing. A list that composes as expected but dies in the
      parser is still broken, and only the second half can tell.

Run it after changing flags_against, and after changing any flag in install.sh
that the window sends.
"""
import json
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "gui"))

try:
    import gi  # noqa: F401
except ImportError:
    print("check-gui-flags: PyGObject is not installed — skipping (the settings "
          "window is optional, and install.sh skips it on this machine too)")
    sys.exit(0)

from aura_glass_settings import Settings, plan_summary  # noqa: E402


# Every surface following the main sliders, which is what a fresh drawer holds.
MAIN = {"window": "main", "popup": "main", "panel": "main",
        "lockscreen": "main", "maximized": "main"}


def state(**kw):
    """A Settings without touching the disk."""
    s = Settings.__new__(Settings)
    s.accent = kw.get("accent", "purple")
    s.radius = kw.get("radius", "default")
    s.radius_custom = kw.get("radius_custom", (30, 26, 33, 20, 20, 20, 12, 9999))
    s.blur = kw.get("blur", True)
    s.glass_mode = kw.get("glass_mode", "frosted")
    s.transparency = kw.get("transparency", "0.90")
    s.scope = kw.get("scope", "gtk")
    s.popup_blur = kw.get("popup_blur", True)
    s.app_tint = kw.get("app_tint", "#000000")
    s.shell_tint = kw.get("shell_tint", "#000000")
    s.dock_tint = kw.get("dock_tint", "main")
    s.panel_tint = kw.get("panel_tint", "main")
    s.maximized_panel_tint = kw.get("maximized_panel_tint", "main")
    s.blur_strength = kw.get("blur_strength", 100)
    s.blur_brightness = kw.get("blur_brightness", 100)
    s.grain = kw.get("grain", 0)
    s.surface_strength = dict(MAIN, **kw.get("surface_strength", {}))
    s.surface_brightness = dict(MAIN, **kw.get("surface_brightness", {}))
    s.popup_opacity = kw.get("popup_opacity", "main")
    s.allow = list(kw.get("allow", ["org.gnome.Nautilus", "org.gnome.Console"]))
    s.block = list(kw.get("block", ["*chrome*", "*electron*"]))
    s.icons = kw.get("icons", "colloid")
    s.cursors = kw.get("cursors", "adwaita")
    s.cursor_size = kw.get("cursor_size", 24)
    s.font = kw.get("font", "system")
    s.window_buttons = kw.get("window_buttons", "")
    s.titlebutton_style = kw.get("titlebutton_style", "minimal")
    s.quick_settings_size = kw.get("quick_settings_size", "normal")
    s.glass_style = kw.get("glass_style", "frosted")
    s.liquid_windows = kw.get("liquid_windows", False)
    s.fullscreen_blur = kw.get("fullscreen_blur", False)
    s.maximized_blur = kw.get("maximized_blur", "static")
    s.osd_device_name = kw.get("osd_device_name", False)
    s.osd_style = kw.get("osd_style", "capsule")
    s.osd_opacity = kw.get("osd_opacity", 60)
    s.osd_tint = kw.get("osd_tint", "#000000")
    s.system_icons = kw.get("system_icons", "lucide")
    s.window_menu = kw.get("window_menu", True)
    s.top_bar_icon = kw.get("top_bar_icon", True)
    s.game_mode_button = kw.get("game_mode_button", False)
    s.game_mode_keep_apps = kw.get("game_mode_keep_apps", False)
    s.game_sound_on_gnome = kw.get("game_sound_on_gnome", False)
    s.gnome_sound_in_game = kw.get("gnome_sound_in_game", False)
    s.maximized_panel_brightness = kw.get("maximized_panel_brightness", 40)
    # 100 is whole static blur (default)
    s.maximized_opacity = kw.get("maximized_opacity", 100)
    s.smooth_animations = kw.get("smooth_animations", False)
    s.animation_speed = kw.get(
        "animation_speed", {"window": 100, "notification": 100, "menu": 100})
    s.panel_height = kw.get("panel_height", 40)
    s.update_check = kw.get("update_check", True)
    s.update_channel = kw.get("update_channel", "release")
    s.update_available = kw.get("update_available", None)

    # Every mode's drawer, seeded exactly as seed_glass_mode seeds a fresh
    # one in lib/steps-modes.sh — the literal defaults, since a hand-built
    # state has no top-level memo on disk to inherit a customised value from
    # the way Settings.__init__ does. A case that needs to show a drawer that
    # already holds something else — an earlier session's tuning, or the
    # value flags_against should treat as "no edit" for the mode being
    # entered — passes e.g. modes={"frosted": {"transparency": "0.70"}} and
    # this merges it over the seed.
    s.modes = {
        "frosted": {"transparency": "0", "app_tint": "#000000",
                    "shell_tint": "#000000", "dock_tint": "main",
                    "panel_tint": "main", "maximized_panel_tint": "main",
                    "blur_strength": 100,
                    "blur_brightness": 100,
                    "surface_strength": dict(MAIN),
                    "surface_brightness": dict(MAIN),
                    "popup_opacity": "main",
                    "maximized_opacity": 100,  # 100 is whole static blur (default)
                    "popup_blur": True,
                    "scope": "gtk", "osd_opacity": 60, "osd_tint": "#000000"},
        "performance": {"transparency": "1.00", "app_tint": "#000000",
                        "shell_tint": "#000000", "dock_tint": "main",
                    "panel_tint": "main", "maximized_panel_tint": "main",
                    "blur_strength": 100,
                        "blur_brightness": 100,
                        "surface_strength": dict(MAIN),
                        "surface_brightness": dict(MAIN),
                        "popup_opacity": "main",
                        "maximized_opacity": 100,  # 100 is whole static blur (default)
                        "popup_blur": False,
                        "scope": "none", "osd_opacity": 100, "osd_tint": "#000000"},
    }
    for mode, overrides in kw.get("modes", {}).items():
        s.modes[mode].update(overrides)

    return s


FROSTED = state()
PERFORMANCE = state(glass_mode="performance", blur=False, transparency="1.00",
                    scope="none", popup_blur=False)

# (description, state on disk, state the widgets are asking for, expected argv)
CASES = [
    ("nothing touched", FROSTED, state(), []),

    ("radius only", FROSTED, state(radius="rounded"),
     ["--radius-preset", "rounded"]),

    # `pill` was retired when the table grew to six rows. The window can no
    # longer produce it — Settings maps it through RADIUS_PRESET_ALIASES on the
    # way in — but a machine that installed it has the name in its memo, so
    # install.sh still has to accept it. This is the case that says so.
    ("a retired preset name still parses", FROSTED, state(radius="pill"),
     ["--radius-preset", "pill"]),

    # --radius-custom implies the custom preset, so it stands in for
    # --radius-preset rather than joining it.
    ("eight radii of your own", FROSTED,
     state(radius="custom", radius_custom=(20, 18, 22, 14, 14, 14, 8, 6)),
     ["--radius-custom", "20,18,22,14,14,14,8,6"]),

    # "custom" says nothing about which custom, so moving one surface has to go
    # out even though the preset name did not change.
    ("one surface moved inside custom",
     state(radius="custom", radius_custom=(20, 18, 22, 14, 14, 14, 8, 6)),
     state(radius="custom", radius_custom=(20, 18, 22, 14, 14, 14, 12, 6)),
     ["--radius-custom", "20,18,22,14,14,14,12,6"]),

    ("custom back to a named preset",
     state(radius="custom", radius_custom=(20, 18, 22, 14, 14, 14, 8, 6)),
     state(radius="rounded"), ["--radius-preset", "rounded"]),

    ("the same eight values twice is not a change",
     state(radius="custom", radius_custom=(20, 18, 22, 14, 14, 14, 8, 6)),
     state(radius="custom", radius_custom=(20, 18, 22, 14, 14, 14, 8, 6)), []),

    ("accent only", FROSTED, state(accent="teal"),
     ["--accent", "teal"]),

    ("accent and radius together", FROSTED, state(accent="red", radius="sharp"),
     ["--accent", "red", "--radius-preset", "sharp"]),

    ("frosted -> performance", FROSTED,
     state(glass_mode="performance", blur=False, transparency="1.00",
           scope="none", popup_blur=False),
     ["--glass-mode", "performance"]),

    ("performance -> frosted",
     state(glass_mode="performance", blur=False, transparency="1.00",
           scope="none", popup_blur=False,
           modes={"frosted": {"transparency": "0.90"}}),
     state(), ["--glass-mode", "frosted"]),

    ("leaving performance with an edit sends the level",
     state(glass_mode="performance", blur=False, transparency="1.00",
           popup_blur=False, scope="none", modes={"frosted": {"transparency": "0.60"}}),
     state(transparency="0.75"),
     ["--glass-mode", "frosted", "--app-transparency", "0.75"]),

    ("leaving performance with an edit sends the tint",
     state(glass_mode="performance", blur=False, transparency="1.00",
           popup_blur=False, scope="none",
           modes={"frosted": {"transparency": "0.90",
                              "app_tint": "#101820"}}),
     state(app_tint="#202020"),
     ["--glass-mode", "frosted", "--app-tint-color", "#202020"]),

    ("opacity edited inside performance",
     state(glass_mode="performance", blur=False, transparency="1.00",
           scope="none", popup_blur=False),
     state(glass_mode="performance", blur=False, transparency="0.95",
           scope="none", popup_blur=False),
     ["--app-transparency", "0.95"]),

    ("frosted -> performance with a radius change", FROSTED,
     state(glass_mode="performance", blur=False, transparency="1.00",
           popup_blur=False, scope="none", radius="sharp"),
     ["--radius-preset", "sharp", "--glass-mode", "performance"]),

    ("shell tint edited inside performance",
     state(glass_mode="performance", blur=False, transparency="1.00",
           scope="none", popup_blur=False),
     state(glass_mode="performance", blur=False, transparency="1.00",
           scope="none", popup_blur=False,
           shell_tint="#101820"),
     ["--shell-tint-color", "#101820"]),

    ("scope to all apps restates the level", FROSTED, state(scope="all"),
     ["--all-apps-blur", "--app-transparency", "0.90"]),

    # --no-window-blur moves the level to 0.95 on its own unless the level is
    # given, so the level always follows it.
    ("scope to none restates the level", FROSTED, state(scope="none"),
     ["--no-window-blur", "--app-transparency", "0.90"]),

    ("level only", FROSTED, state(transparency="0.82"),
     ["--app-transparency", "0.82"]),

    ("level off", FROSTED, state(transparency="0"),
     ["--no-app-transparency"]),

    ("popup blur off", FROSTED, state(popup_blur=False), ["--no-popup-blur"]),


    # The two tints and the blur strength. Values rather than on/off: black and
    # 100 are the state the sheets ship in, so asking for them again is how one
    # is undone.
    ("app tint picked", FROSTED, state(app_tint="#101820"),
     ["--app-tint-color", "#101820"]),

    ("shell tint picked", FROSTED, state(shell_tint="#101820"),
     ["--shell-tint-color", "#101820"]),

    ("both tints at once", FROSTED,
     state(app_tint="#101820", shell_tint="#101820"),
     ["--app-tint-color", "#101820", "--shell-tint-color", "#101820"]),

    ("a tint back to black is a real change",
     state(app_tint="#101820"), state(), ["--app-tint-color", "#000000"]),

    # The app tint rides inside the transparency sheet, which is removed rather
    # than rewritten when the windows are opaque — so with the level off there
    # is nothing for a colour to reach, and sending it would write a memo
    # install_transparency_css returns before reading.
    ("app tint with the windows opaque is not sent", FROSTED,
     state(app_tint="#101820", transparency="0"), ["--no-app-transparency"]),

    ("the shell tint is sent with the windows opaque", FROSTED,
     state(shell_tint="#101820", transparency="0"),
     ["--no-app-transparency", "--shell-tint-color", "#101820"]),

    # The surfaces with a colour of their own. main is a value too: it is how
    # one is undone.
    ("dock tint picked", FROSTED, state(dock_tint="#101820"),
     ["--dock-tint-color", "#101820"]),

    ("dock tint undone", state(dock_tint="#101820"), state(),
     ["--dock-tint-color", "main"]),

    ("top bar tint picked", FROSTED, state(panel_tint="#101820"),
     ["--panel-tint-color", "#101820"]),

    ("maximized top bar tint picked", FROSTED,
     state(maximized_panel_tint="#101820"),
     ["--maximized-panel-tint-color", "#101820"]),

    ("blur strength moved", FROSTED, state(blur_strength=60),
     ["--blur-strength", "60"]),

    ("blur strength back to the tuned radii",
     state(blur_strength=60), state(), ["--blur-strength", "100"]),

    ("main brightness moved", FROSTED, state(blur_brightness=80),
     ["--blur-brightness", "80"]),

    ("main brightness back to the tuned 100",
     state(blur_brightness=80), state(), ["--blur-brightness", "100"]),

    ("popup blur brightness set apart", FROSTED,
     state(surface_brightness={"popup": 90}),
     ["--popup-brightness", "90"]),

    # Reset hands a surface back to the main slider, which install.sh is told
    # as "main" rather than as the main slider's current number.
    ("popup blur brightness handed back to the main slider",
     state(surface_brightness={"popup": 90}), state(),
     ["--popup-brightness", "main"]),

    ("lock screen blur amount set apart", FROSTED,
     state(surface_strength={"lockscreen": 150}),
     ["--lockscreen-blur-strength", "150"]),

    ("lock screen brightness set apart", FROSTED,
     state(surface_brightness={"lockscreen": 70}),
     ["--lockscreen-brightness", "70"]),

    # A surface that keeps its own value is not restated when the main
    # slider moves: that it keeps it is install.sh's memo, not a flag.
    ("main brightness moved past a surface set apart",
     state(surface_brightness={"window": 90}),
     state(blur_brightness=70, surface_brightness={"window": 90}),
     ["--blur-brightness", "70"]),

    ("top bar back to GNOME's own height", FROSTED, state(panel_height=32),
     ["--panel-height", "32"]),

    ("top bar height in Performance too", PERFORMANCE,
     state(glass_mode="performance", blur=False, transparency="1.00",
           scope="none", popup_blur=False, panel_height=44),
     ["--panel-height", "44"]),

    ("popups and notifications opacity set apart", FROSTED,
     state(popup_opacity=80), ["--popup-opacity", "80"]),

    ("popups and notifications opacity handed back",
     state(popup_opacity=80), state(), ["--popup-opacity", "main"]),

    ("window blur brightness set apart", FROSTED,
     state(surface_brightness={"window": 90}),
     ["--window-brightness", "90"]),

    ("window blur brightness handed back",
     state(surface_brightness={"window": 90}), state(),
     ["--window-brightness", "main"]),

    # The per-app lists. Whichever one changed goes out, whether or not the mode
    # in force consults it. The window edits both at all times — they are two
    # memos that survive every mode switch — and apply_app_blur writes both keys
    # every run, so an edit to the list that is idle right now has a real place
    # to be stored. Dropping it here would lose it at the next reload instead.
    ("allow list edited, in gtk mode", FROSTED,
     state(allow=["org.gnome.Nautilus"]),
     ["--app-blur-allow", "org.gnome.Nautilus"]),

    ("block list edited in gtk mode is still sent", FROSTED,
     state(block=["*chrome*"]), ["--app-blur-block", "*chrome*"]),

    ("block list edited, in all mode", FROSTED,
     state(scope="all", block=["*chrome*", "*firefox*"]),
     ["--all-apps-blur", "--app-transparency", "0.90",
      "--app-blur-block", "*chrome*,*firefox*"]),

    ("allow list edited in all mode is still sent", FROSTED,
     state(scope="all", allow=["org.gnome.Nautilus"]),
     ["--all-apps-blur", "--app-transparency", "0.90",
      "--app-blur-allow", "org.gnome.Nautilus"]),

    ("both lists edited at once", FROSTED,
     state(allow=["org.gnome.Nautilus"], block=["*chrome*"]),
     ["--app-blur-allow", "org.gnome.Nautilus",
      "--app-blur-block", "*chrome*"]),

    ("emptying the allow list is a real change", FROSTED,
     state(allow=[]), ["--app-blur-allow", ""]),

    # The titlebar buttons. Empty is the default and means the key is not ours
    # to write, so it is the one value that never produces a flag — there is no
    # way back to "no opinion" once one has been applied, and inventing GNOME's
    # own default as the way back would assert a layout over whatever the user
    # had before.
    ("window buttons to close only", FROSTED, state(window_buttons="close"),
     ["--window-buttons", "close"]),

    ("window buttons to all three", FROSTED, state(window_buttons="all"),
     ["--window-buttons", "all"]),

    ("window buttons back to leaving it alone sends nothing",
     state(window_buttons="close"), state(window_buttons=""), []),

    ("window buttons alongside an accent", FROSTED,
     state(window_buttons="all", accent="teal"),
     ["--accent", "teal", "--window-buttons", "all"]),

    # Unlike window_buttons above, this always has a value — "minimal" is a
    # real default rather than an unopinionated empty string — so, unlike the
    # "back to leaving it alone sends nothing" case above, going back to
    # minimal still sends a flag.
    ("titlebar button style to material", FROSTED,
     state(titlebutton_style="material"),
     ["--titlebar-button-style", "material"]),

    ("titlebar button style back to minimal",
     state(titlebutton_style="material"), FROSTED,
     ["--titlebar-button-style", "minimal"]),

    # Same shape as the style above: always has a value, so going back to
    # normal still sends a flag.
    ("quick settings size to compact", FROSTED,
     state(quick_settings_size="compact"),
     ["--quick-settings-size", "compact"]),

    ("quick settings size back to normal",
     state(quick_settings_size="compact"), FROSTED,
     ["--quick-settings-size", "normal"]),

    ("quick settings size in Performance, a top-level memo", PERFORMANCE,
     state(glass_mode="performance", blur=False, transparency="1.00",
           scope="none", popup_blur=False, quick_settings_size="compact"),
     ["--quick-settings-size", "compact"]),

    ("glass style to liquid", FROSTED, state(glass_style="liquid"),
     ["--glass-style", "liquid"]),

    ("glass style back to frosted", state(glass_style="liquid"), FROSTED,
     ["--glass-style", "frosted"]),

    ("glass style to vibrant", FROSTED, state(glass_style="vibrant"),
     ["--glass-style", "vibrant"]),

    ("glass style from liquid to vibrant", state(glass_style="liquid"),
     state(glass_style="vibrant"), ["--glass-style", "vibrant"]),

    ("liquid behind app windows", state(glass_style="liquid"),
     state(glass_style="liquid", liquid_windows=True), ["--liquid-windows"]),

    ("glass style to tinted", FROSTED, state(glass_style="tinted"),
     ["--glass-style", "tinted"]),

    ("glass style from vibrant to smoked", state(glass_style="vibrant"),
     state(glass_style="smoked"), ["--glass-style", "smoked"]),

    ("vibrant behind app windows", state(glass_style="vibrant"),
     state(glass_style="vibrant", liquid_windows=True), ["--liquid-windows"]),

    ("app windows back to frosted",
     state(glass_style="liquid", liquid_windows=True),
     state(glass_style="liquid"), ["--no-liquid-windows"]),

    ("top bar solid black over a maximized window", FROSTED,
     state(maximized_panel_brightness=0),
     ["--maximized-panel-brightness", "0"]),

    ("menus twice as fast, windows and banners left alone", FROSTED,
     state(animation_speed={"window": 100, "notification": 100, "menu": 200}),
     ["--menu-animation-speed", "200"]),

    ("film grain up", FROSTED, state(grain=12), ["--grain", "0.12"]),

    ("film grain untouched", state(grain=12), state(grain=12), []),

    ("film grain back to none", state(grain=12), FROSTED, ["--no-grain"]),

    ("film grain is not sent in Performance", PERFORMANCE,
     state(glass_mode="performance", blur=False, transparency="1.00",
           scope="none", popup_blur=False, grain=40), []),

    ("maximized windows follow the others", FROSTED,
     state(maximized_blur="dynamic"), ["--maximized-blur", "dynamic"]),

    ("maximized windows back on static", state(maximized_blur="dynamic"),
     FROSTED, ["--maximized-blur", "static"]),

    ("maximized blur amount set apart", FROSTED,
     state(surface_strength={"maximized": 150}),
     ["--maximized-blur-strength", "150"]),

    ("maximized brightness set apart", FROSTED,
     state(surface_brightness={"maximized": 70}),
     ["--maximized-brightness", "70"]),

    ("maximized static blur clear", FROSTED,
     state(maximized_opacity=0),  # 0 is clear
     ["--maximized-opacity", "0"]),

    ("maximized static blur partly clear", FROSTED,
     state(maximized_opacity=45),  # 45 is 45% opacity
     ["--maximized-opacity", "45"]),

    ("blur kept on fullscreen windows", FROSTED,
     state(fullscreen_blur=True), ["--fullscreen-blur"]),

    ("fullscreen windows drop the blur again", state(fullscreen_blur=True),
     FROSTED, ["--no-fullscreen-blur"]),

    ("the OSD pill names its device", FROSTED,
     state(osd_device_name=True), ["--osd-device-name"]),

    ("the OSD pill goes back to the bare level", state(osd_device_name=True),
     FROSTED, ["--no-osd-device-name"]),
    ("the OSD popup becomes the tab", FROSTED,
     state(osd_style="tab"), ["--osd-style", "tab"]),
    ("the system icons go back to the pack's",
     state(), state(system_icons="pack"), ["--system-icons", "pack"]),
    ("the OSD popup goes back to the capsule", state(osd_style="tab"),
     FROSTED, ["--osd-style", "capsule"]),
    ("the OSD popup gets clearer", FROSTED,
     state(osd_opacity=40), ["--osd-opacity", "40"]),
    ("the OSD popup gets a tint", FROSTED,
     state(osd_tint="#112233"), ["--osd-tint", "#112233"]),

    ("Blur This App leaves the window menu", FROSTED,
     state(window_menu=False), ["--no-window-menu"]),

    ("Blur This App returns to the window menu", state(window_menu=False),
     FROSTED, ["--window-menu"]),

    ("the Aura Glass icon leaves the top bar", FROSTED,
     state(top_bar_icon=False), ["--no-top-bar-icon"]),

    ("the Aura Glass icon returns to the top bar", state(top_bar_icon=False),
     FROSTED, ["--top-bar-icon"]),

    ("the game mode button turns on", FROSTED,
     state(game_mode_button=True), ["--game-mode-button"]),

    ("the game mode button turns off again", state(game_mode_button=True),
     FROSTED, ["--no-game-mode-button"]),

    ("keeping apps open in game mode turns on", FROSTED,
     state(game_mode_keep_apps=True), ["--game-mode-keep-apps"]),

    ("keeping apps open in game mode turns off again",
     state(game_mode_keep_apps=True), FROSTED, ["--no-game-mode-keep-apps"]),

    ("the game sound on GNOME turns on", FROSTED,
     state(game_sound_on_gnome=True), ["--game-mode-game-sound"]),

    ("the game sound on GNOME turns off again",
     state(game_sound_on_gnome=True), FROSTED, ["--no-game-mode-game-sound"]),

    ("the GNOME sound in game mode turns on", FROSTED,
     state(gnome_sound_in_game=True), ["--game-mode-desktop-sound"]),

    ("the GNOME sound in game mode turns off again",
     state(gnome_sound_in_game=True), FROSTED,
     ["--no-game-mode-desktop-sound"]),

    ("one sound choice moves and the other stays", state(gnome_sound_in_game=True),
     state(game_sound_on_gnome=True, gnome_sound_in_game=True),
     ["--game-mode-game-sound"]),

    ("smooth animations on", FROSTED,
     state(smooth_animations=True), ["--smooth-animations"]),

    ("smooth animations off again", state(smooth_animations=True),
     FROSTED, ["--no-smooth-animations"]),

    # The family goes out bare, so install.sh maps it to a colour Reversal
    # ships. Naming the colour here would need a second copy of that mapping —
    # and would reintroduce reversal-teal, which does not exist.
    ("reversal icons", FROSTED, state(icons="reversal"),
     ["--icons", "reversal"]),

    ("reversal icons and a new accent together", FROSTED,
     state(icons="reversal", accent="teal"),
     ["--accent", "teal", "--icons", "reversal"]),

    # Family and colour are one value, because --icons is one flag. A colour
    # named here is one the user picked; a bare family still means "follow the
    # accent" and leaves that mapping to lib/steps-assets.sh.
    ("colloid in a colour of its own", FROSTED, state(icons="colloid-teal"),
     ["--icons", "colloid-teal"]),

    ("a colour Reversal has and the accents do not", FROSTED,
     state(icons="reversal-brown"), ["--icons", "reversal-brown"]),

    ("icon colour back to following the accent",
     state(icons="colloid-teal"), state(icons="colloid"),
     ["--icons", "colloid"]),

    ("an icon colour that is not the accent", FROSTED,
     state(icons="colloid-teal", accent="pink"),
     ["--accent", "pink", "--icons", "colloid-teal"]),

    # "Keep current" and "Original" are different answers: keep is --no-icons,
    # a choice not to touch whatever is set now, and original goes back to the
    # snapshot preflight took before aura-glass first ran.
    ("icons back to the ones from before aura-glass", FROSTED,
     state(icons="original"), ["--icons", "original"]),

    ("pointer back to the one from before aura-glass", FROSTED,
     state(cursors="original"), ["--cursors", "original"]),

    ("original is not the same as keeping the current one",
     state(icons="original"), state(icons="keep"), ["--no-icons"]),

    ("keep the icons as they are", FROSTED, state(icons="keep"), ["--no-icons"]),

    ("mactahoe pointer", FROSTED, state(cursors="mactahoe"),
     ["--cursors", "mactahoe"]),
    ("moga pointer", FROSTED, state(cursors="moga"),
     ["--cursors", "moga"]),
    ("moga follows accent", state(cursors="moga", accent="purple"),
     state(cursors="moga", accent="teal"), ["--accent", "teal"]),

    ("keep the pointer", FROSTED, state(cursors="keep"), ["--no-cursors"]),

    # Independent of the theme above — a different gsettings key, changeable
    # with the pointer theme kept exactly as it is.
    ("pointer size changed", FROSTED, state(cursor_size=20),
     ["--cursor-size", "20"]),

    ("pointer size untouched emits nothing",
     state(cursor_size=20), state(cursor_size=20), []),

    # The interface font. One value and no "keep" beside it: going back is
    # --font system, which is one of the four rather than the absence of a flag.
    ("a font", FROSTED, state(font="misans"), ["--font", "misans"]),

    ("back to the system font", state(font="inter"), state(font="system"),
     ["--font", "system"]),

    ("turn the daily update check off", FROSTED, state(update_check=False),
     ["--no-update-check"]),
    ("follow main commits for updates", FROSTED, state(update_channel="latest"),
     ["--update-channel", "latest"]),

    # A pending update is a fact about the remote, not a setting — it must never
    # turn into a flag, or opening the window during a release would start
    # sending arguments nobody chose.
    ("a pending update is not a setting", FROSTED,
     state(update_available="v9.9.9"), []),

    ("everything at once", FROSTED,
     state(accent="slate", radius="rounded", transparency="0.82", scope="all",
           popup_blur=False),
     ["--accent", "slate", "--radius-preset", "rounded", "--all-apps-blur",
      "--app-transparency", "0.82", "--no-popup-blur"]),
]

failures = []

# Every case above builds a Settings with __new__ and fills it in by hand, which
# is what makes them fast and independent of the machine — and is exactly why
# they cannot see a field that Settings.__init__ forgets to set. Two shipped
# crashes came through that gap: the window read self._applied.update_check on a
# Settings whose __init__ never assigned it, and py_compile cannot see an
# attribute that is only ever set at runtime.
#
# So build one for real, against a $CONF_DIR that holds nothing, and require it
# to carry every field the hand-built ones do. An empty directory is the strict
# case: every value has to come from a default rather than from a memo.
def check_real_settings():
    import tempfile

    import aura_glass_settings as mod

    expected = set(vars(state()))
    original = mod.CONF_DIR
    try:
        with tempfile.TemporaryDirectory() as empty:
            mod.CONF_DIR = empty
            try:
                real = mod.Settings()
            except Exception as exc:                     # noqa: BLE001
                failures.append("real Settings: __init__ raised on an empty "
                                "config directory: %r" % exc)
                return
            missing = expected - set(vars(real))
            if missing:
                failures.append(
                    "real Settings: __init__ never sets %s — the window reads "
                    "these, so opening it would raise AttributeError"
                    % ", ".join(sorted(missing)))
            # flags_against touches every field; against itself it must be empty
            # rather than raising.
            try:
                if real.flags_against(real):
                    failures.append("real Settings: differs from itself")
            except AttributeError as exc:
                failures.append("real Settings: flags_against raised %r" % exc)
    finally:
        mod.CONF_DIR = original


check_real_settings()


# blur_state and set_blur are what the Per-app blur page uses instead of the
# old two-list toggle: one on/off per app, read and written the same way the
# window-menu toggle's own _toggleBlur (extension.js) does. Both are pure
# functions over the two lists apply_app_blur (lib/steps-dconf.sh) writes, so
# this needs no disk and no repo — just the two functions agreeing with what
# "on" means, and set_blur reporting the wildcards it had to move so the page
# can ask before it moves them rather than after.
def check_blur_state_model():
    from aura_glass_settings import blur_state, set_blur

    got = blur_state("org.gnome.Nautilus", ["org.gnome.Nautilus"], [], "gtk")
    if got != (True, "exact", "org.gnome.Nautilus"):
        failures.append("blur_state: exact allow match in gtk scope got %r"
                        % (got,))

    on, reason, _pattern = blur_state("org.gnome.Console", [], [], "gtk")
    if (on, reason) != (False, "default"):
        failures.append("blur_state: absent from allow in gtk scope got %r"
                        % ((on, reason),))

    got = blur_state("google-chrome", [], ["*chrome*"], "all")
    if got != (False, "pattern", "*chrome*"):
        failures.append("blur_state: block wildcard in all scope got %r"
                        % (got,))

    got = blur_state("google-chrome", ["google-chrome"], ["*chrome*"], "all")
    if got != (True, "exact", "google-chrome"):
        failures.append("blur_state: allow match overrides block in all scope got %r"
                        % (got,))

    on, reason, _pattern = blur_state("org.gnome.Console", [], [], "all")
    if (on, reason) != (True, "default"):
        failures.append("blur_state: absent from block in all scope got %r"
                        % ((on, reason),))

    on, _reason, _pattern = blur_state(
        "org.gnome.Nautilus", ["org.gnome.Nautilus"], [], "none")
    if on is not False:
        failures.append("blur_state: scope 'none' must always be off, even "
                        "for a class the allow list names outright")

    # A bare class, turned on from nothing: appended to allow, block
    # untouched, nothing widened — there was nothing to warn about.
    allow, block = [], []
    widened = set_blur("org.gnome.Nautilus", True, allow, block)
    if (allow, block, widened) != (["org.gnome.Nautilus"], [], []):
        failures.append("set_blur: turning on a bare class got allow=%s "
                        "block=%s widened=%s" % (allow, block, widened))

    # Turning it on again does not duplicate it.
    widened = set_blur("org.gnome.Nautilus", True, allow, block)
    if (allow, block, widened) != (["org.gnome.Nautilus"], [], []):
        failures.append("set_blur: turning on an already-on class duplicated "
                        "it: allow=%s" % allow)

    # Turning it off moves it to block rather than only clearing allow — the
    # choice has to survive a later flip of the default (gtk<->all), which a
    # bare removal could not do.
    widened = set_blur("org.gnome.Nautilus", False, allow, block)
    if (allow, block, widened) != ([], ["org.gnome.Nautilus"], []):
        failures.append("set_blur: turning off a bare class got allow=%s "
                        "block=%s widened=%s" % (allow, block, widened))

    # An app on only through a wildcard: turning it off removes the wildcard
    # (the class itself was never in the list) and reports it — the wildcard
    # covered other apps too, and they just lost their blur along with it.
    allow, block = ["*nautilus*", "gedit"], []
    widened = set_blur("org.gnome.Nautilus", False, allow, block)
    if (allow, block, widened) != (["gedit"], ["org.gnome.Nautilus"],
                                   ["*nautilus*"]):
        failures.append(
            "set_blur: turning off a class covered by a wildcard got "
            "allow=%s block=%s widened=%s (want allow=['gedit'] "
            "block=['org.gnome.Nautilus'] widened=['*nautilus*'])"
            % (allow, block, widened))

    # The same app, already on via that wildcard: turning it on again is a
    # no-op — allow already covers it, block never did — so nothing widens.
    allow, block = ["*nautilus*"], []
    widened = set_blur("org.gnome.Nautilus", True, allow, block)
    if (allow, block, widened) != (["*nautilus*"], [], []):
        failures.append(
            "set_blur: turning on a class already covered by a wildcard "
            "got allow=%s block=%s widened=%s" % (allow, block, widened))


    # A title: entry is its own row: no class wildcard covers it, and it covers
    # no class, so toggling it never widens to a wildcard on the other list.
    on, _reason, _pattern = blur_state("title:Code", [], ["*code*"], "all")
    if not on:
        failures.append("blur_state: a class wildcard covered a title: entry")
    on, _reason, _pattern = blur_state("code", ["title:*"], [], "gtk")
    if on:
        failures.append("blur_state: a title: entry covered a class")
    allow, block = [], ["*code*"]
    widened = set_blur("title:Code", True, allow, block)
    if allow != ["title:Code"] or block != ["*code*"] or widened:
        failures.append("set_blur: turning on a title: entry got allow=%s "
                        "block=%s widened=%s" % (allow, block, widened))


check_blur_state_model()

for label, base, target, want in CASES:
    got = target.flags_against(base)
    if got != want:
        failures.append("composition: %s\n      want: %s\n      got:  %s"
                        % (label, want, got))



# Acceptance. --dry-run resolves and prints without writing anything, so this
# runs against the real installer on a real machine and still changes nothing.
if any(os.path.isdir(os.path.join(os.path.expanduser("~"), ".themes", n))
       for n in ("Aura-Glass", "Tahoe-Dark")):
    for label, base, target, _want in CASES:
        args = target.flags_against(base)
        argv = ["bash", os.path.join(ROOT, "install.sh"),
                "--settings-only", "--dry-run", "--yes"] + args
        res = subprocess.run(argv, capture_output=True, text=True)
        if res.returncode != 0:
            tail = (res.stderr or res.stdout).strip().splitlines()
            failures.append("acceptance: install.sh rejected the list for %s\n"
                            "      args: %s\n      %s"
                            % (label, args, tail[-1] if tail else "(no output)"))
else:
    print("check-gui-flags: no ~/.themes/Tahoe-Dark — composition only, "
          "skipping the install.sh acceptance half")

# The transparency bar can land on any whole percent, and each one has to reach
# both halves of the same setting: the alpha inside a GTK4 window, and the
# compositor opacity that is all an Electron or browser window has. They drifted
# apart for every value outside the three buckets until the memo read in
# install.sh was guarded — the stylesheet moved and the actor stayed where it was
# last remembered. Nothing in the window could show that; only a window that is
# half one level and half another, on a machine with both kinds of app open.
if any(os.path.isdir(os.path.join(os.path.expanduser("~"), ".themes", n))
       for n in ("Aura-Glass", "Tahoe-Dark")):
    LEVEL = re.compile(r"rewrite the transparency sheet to ([0-9.]+)")
    ACTOR = re.compile(r"actor opacity set to (\d+)")
    for percent in (70, 75, 82, 88, 90, 93, 95, 100):
        level = "%.2f" % (percent / 100.0)
        res = subprocess.run(
            ["bash", os.path.join(ROOT, "install.sh"), "--settings-only",
             "--dry-run", "--yes", "--glass-mode", "frosted",
             "--app-transparency", level],
            capture_output=True, text=True)
        out = res.stdout + res.stderr
        got_level, got_actor = LEVEL.search(out), ACTOR.search(out)
        if not (got_level and got_actor):
            failures.append("ladder: install.sh reported no level or no actor "
                            "opacity for %s%%" % percent)
            continue
        # install.sh snaps a value that rounds onto a bucket's actor opacity, so
        # allow the bucket's own number as well as the exact arithmetic one.
        want = round(float(got_level.group(1)) * 255)
        if abs(int(got_actor.group(1)) - want) > 1:
            failures.append(
                "ladder: at %s%% the stylesheet is %s but the actor opacity is "
                "%s, which is %s rather than the %s that level means"
                % (percent, got_level.group(1), got_actor.group(1),
                   round(int(got_actor.group(1)) / 255 * 100), percent))

# The Apply popover's first row says what install.sh --plan-json answered for
# the pending flags. Each action and each fallback shape has to come out in
# words: a quick apply names its steps, a full one names its reason.
PLAN_CASES = [
    ({"actions": ["accent", "cursor-theme"], "fallback_reason": None},
     ("Quick apply", "Updates only the accent and the pointer, in a second or two")),
    ({"actions": ["css", "app-opacity"], "fallback_reason": None},
     ("Quick apply", "Updates only the stylesheets and the window opacity, in a second or two")),
    ({"actions": ["grain"], "fallback_reason": None},
     ("Quick apply", "Updates only the film grain, in a second or two")),
    ({"actions": ["full"], "fallback_reason": "unclassified flag: --blur-strength"},
     ("Full reapply", "Reapplies the preset, the CSS and the gsettings: Blur amount needs one")),
    ({"actions": ["full"], "fallback_reason": "installed source fingerprint is absent or changed"},
     ("Full reapply", "Reapplies the preset, the CSS and the gsettings: Aura Glass changed since the last one")),
    ({"actions": ["full"], "fallback_reason": "no narrow setting was typed"},
     ("Full reapply", "Reapplies the preset, the CSS and the gsettings: nothing here has a quicker path")),
]
for plan, want in PLAN_CASES:
    got = plan_summary(plan)
    if got != want:
        failures.append("plan summary %r: got %r, want %r" % (plan, got, want))

# And the protocol itself, through the real parser, for one flag of each kind.
for flags, first in ((["--accent", "teal"], "accent"),
                     (["--blur-strength", "120"], "blur-pipelines")):
    res = subprocess.run(
        ["bash", os.path.join(ROOT, "install.sh"), "--settings-only",
         "--incremental", "--dry-run", "--plan-json", "--yes"] + flags,
        capture_output=True, text=True)
    try:
        doc = json.loads(res.stdout.strip().splitlines()[-1])
        if doc.get("actions", [None])[0] != first and doc.get("actions") != ["full"]:
            failures.append("plan-json %s: actions %r" % (flags, doc.get("actions")))
        plan_summary(doc)
    except (ValueError, IndexError):
        failures.append("plan-json %s: not one JSON document: %r"
                        % (flags, res.stdout[-200:]))

# The bars' bounds and the surface list are written twice, once in the window
# so a bar can be drawn before install.sh has run and once beside the resolver
# that enforces them (CLAUDE.md rule 1). A bar that went past a bound would
# compose a flag install.sh dies on, so they are held together here.
import aura_glass_settings as gui  # noqa: E402

shell = ""
for name in ("steps-dconf.sh", "steps-css.sh"):
    with open(os.path.join(ROOT, "lib", name), encoding="utf-8") as fh:
        shell += fh.read()
for const in ("BLUR_STRENGTH_MIN", "BLUR_STRENGTH_MAX", "BLUR_BRIGHTNESS_MIN",
              "BLUR_BRIGHTNESS_MAX", "MAXIMIZED_BRIGHTNESS_MIN",
              "MAXIMIZED_OPACITY_MIN", "MAXIMIZED_OPACITY_MAX",
              "MAXIMIZED_OPACITY_SHIPPED",
              "POPUP_OPACITY_MIN", "POPUP_OPACITY_MAX",
              "PANEL_HEIGHT_MIN", "PANEL_HEIGHT_MAX", "PANEL_HEIGHT_THEME",
              "PANEL_HEIGHT_GNOME"):
    m = re.search(r"^%s=(\d+)$" % const, shell, re.M)
    if not m:
        failures.append("bounds: %s is not in lib/steps-{dconf,css}.sh" % const)
    elif int(m.group(1)) != getattr(gui, const):
        failures.append("bounds: %s is %s in lib/ but %s in the window"
                        % (const, m.group(1), getattr(gui, const)))
m = re.search(r'^BLUR_SURFACES="([^"]*)"$', shell, re.M)
lib_surfaces = [e.split(":")[0] for e in m.group(1).split()] if m else []
if lib_surfaces != [sid for sid, _t, _s in gui.BLUR_SURFACES]:
    failures.append("surfaces: lib/steps-dconf.sh has %r, the window %r"
                    % (lib_surfaces, [sid for sid, _t, _s in gui.BLUR_SURFACES]))

# The film grain memo is 0-1 in install.sh and a whole percentage here. A value
# the bar wrote must read back as the same bar, so an Apply that changed nothing
# sends nothing; a memo that is not a number, or not a finite one, is none.
GRAIN_MEMOS = (("0.12", 12), ("0.125", 12), ("0.5", 50), ("1", 100), ("0", 0),
               ("", 0), ("0.004", 0), ("1.7", 100), ("-0.3", 0), ("abc", 0),
               ("nan", 0), ("inf", 0))
saved_conf = gui.CONF_DIR
with tempfile.TemporaryDirectory() as conf:
    gui.CONF_DIR = conf
    if gui.read_grain_memo() != 0:
        failures.append("grain memo: a missing memo should read 0")
    for text, want in GRAIN_MEMOS:
        with open(os.path.join(conf, "grain"), "w", encoding="utf-8") as fh:
            fh.write(text + "\n")
        got = gui.read_grain_memo()
        if got != want:
            failures.append("grain memo %r: read %r, want %r" % (text, got, want))
    # What a flag the window sends writes back, read as the same bar.
    for percent in (1, 12, 50, 100):
        flag = state(grain=percent).flags_against(FROSTED)[1]
        with open(os.path.join(conf, "grain"), "w", encoding="utf-8") as fh:
            fh.write(flag + "\n")
        if gui.read_grain_memo() != percent:
            failures.append("grain round trip: %d%% sent as %s read back as %d%%"
                            % (percent, flag, gui.read_grain_memo()))
gui.CONF_DIR = saved_conf

# A top-level memo with the installer's own default: missing, empty or a value
# install_quick_settings_size would call normal all read as normal, and what
# the window sends reads back as the same choice.
with tempfile.TemporaryDirectory() as conf:
    gui.CONF_DIR = conf
    for text, want in (("compact", "compact"), ("normal", "normal"),
                       ("", "normal"), ("huge", "normal")):
        with open(os.path.join(conf, "quick-settings-size"), "w",
                  encoding="utf-8") as fh:
            fh.write(text + "\n")
        got = gui.Settings().quick_settings_size
        if got != want:
            failures.append("quick settings size memo %r: read %r, want %r"
                            % (text, got, want))
    os.remove(os.path.join(conf, "quick-settings-size"))
    if gui.Settings().quick_settings_size != "normal":
        failures.append("quick settings size: a missing memo should read normal")
gui.CONF_DIR = saved_conf

# On unless turned off, and the Helper leaves the button out only for a 0. A
# choice wins on any machine; without one the window follows game_mode_state.
saved_state = gui.game_mode_state
with tempfile.TemporaryDirectory() as conf:
    gui.CONF_DIR = conf
    for text in (None, "", "1", "0"):
        if text is not None:
            with open(os.path.join(conf, "game-mode-button"), "w",
                      encoding="utf-8") as fh:
                fh.write(text + "\n")
        for machine in ("ready", "missing", "autologin"):
            gui.game_mode_state = lambda: machine
            want = text == "1" or (not text and machine == "ready")
            got = gui.Settings().game_mode_button
            if got != want:
                failures.append("game mode button memo %r on a %s machine: "
                                "read %r, want %r" % (text, machine, got, want))
gui.game_mode_state = saved_state
gui.CONF_DIR = saved_conf

# Keep apps open: a memo of 1 or 0 is the choice; without one the add-on's
# installed launcher is, as the root step leaves it.
saved_launcher = gui.GAME_MODE_ADDON_LAUNCHER
with tempfile.TemporaryDirectory() as conf:
    gui.CONF_DIR = conf
    launcher = os.path.join(conf, "launcher")
    for text in (None, "", "1", "0"):
        if text is not None:
            with open(os.path.join(conf, "game-mode-keep-apps"), "w",
                      encoding="utf-8") as fh:
                fh.write(text + "\n")
        for installed in (True, False):
            gui.GAME_MODE_ADDON_LAUNCHER = (
                launcher if installed else launcher + ".missing")
            if installed:
                open(launcher, "w", encoding="utf-8").close()
            want = text == "1" or (not text and installed)
            got = gui.Settings().game_mode_keep_apps
            if got != want:
                failures.append("keep apps memo %r with the add-on %s: read "
                                "%r, want %r" % (text, "installed" if installed
                                                 else "missing", got, want))
gui.GAME_MODE_ADDON_LAUNCHER = saved_launcher
gui.CONF_DIR = saved_conf

# The add-on's sound file is the stored choice (no memo): a missing file or line
# reads off, and only an exact key=on reads on. GLib caches the config
# directory, so the fixture replaces the path function rather than XDG.
saved_sound_file = gui.game_mode_sound_file
with tempfile.TemporaryDirectory() as addon:
    sound = os.path.join(addon, "sound")
    gui.game_mode_sound_file = lambda: sound
    for text, want in ((None, (False, False)),
                       ("", (False, False)),
                       ("game-sound-on-gnome=on\n", (True, False)),
                       ("gnome-sound-in-game=on\n", (False, True)),
                       ("game-sound-on-gnome=on\ngnome-sound-in-game=off\n",
                        (True, False)),
                       ("game-sound-on-gnome=off\ngnome-sound-in-game=on\n",
                        (False, True)),
                       ("game-sound-on-gnome=yes\n", (False, False))):
        if text is not None:
            with open(sound, "w", encoding="utf-8") as fh:
                fh.write(text)
        got_state = gui.Settings()
        got = (got_state.game_sound_on_gnome, got_state.gnome_sound_in_game)
        if got != want:
            failures.append("game mode sound file %r: read %r, want %r"
                            % (text, got, want))
gui.game_mode_sound_file = saved_sound_file

# game_mode_state against fixtures: its inputs are module constants and PATH,
# so each answer can be reached without touching the machine.
saved_dirs = (gui.WAYLAND_SESSION_DIRS, gui.GDM_CONF_FILES,
              gui.GAME_MODE_COMMAND)
saved_path = os.environ.get("PATH", "")
with tempfile.TemporaryDirectory() as fixture:
    bins = os.path.join(fixture, "bin")
    sessions = os.path.join(fixture, "sessions")
    other_sessions = os.path.join(fixture, "other-sessions")
    gdm = os.path.join(fixture, "custom.conf")
    command = os.path.join(fixture, "switch-to-gamescope")
    for path in (bins, sessions, other_sessions):
        os.makedirs(path)
    gui.WAYLAND_SESSION_DIRS = (os.path.join(fixture, "absent"), sessions,
                                other_sessions)
    gui.GDM_CONF_FILES = (os.path.join(fixture, "absent.conf"), gdm)
    gui.GAME_MODE_COMMAND = command

    def game_mode(label, want):
        got = gui.game_mode_state()
        if got != want:
            failures.append("game_mode_state %s: %r, want %r" % (label, got, want))

    def write(path, text, mode=0o644):
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text)
        os.chmod(path, mode)

    os.environ["PATH"] = bins
    game_mode("without gamescope", "missing")
    write(os.path.join(bins, "gamescope"), "#!/bin/sh\n", 0o755)
    game_mode("with gamescope and no session", "missing")
    write(os.path.join(sessions, "gnome.desktop"), "")
    game_mode("with only another session", "missing")
    write(os.path.join(other_sessions, "gamescope-session.desktop"), "")
    game_mode("with gamescope and a session", "ready")
    write(gdm, "[daemon]\nAutomaticLoginEnable=False\n")
    game_mode("with automatic login off", "ready")
    write(gdm, "[daemon]\n  AutomaticLoginEnable = True\n")
    game_mode("with automatic login on", "autologin")
    write(command, "#!/bin/sh\n", 0o644)
    game_mode("with a command that is not executable", "autologin")
    write(command, "#!/bin/sh\n", 0o755)
    game_mode("with its own command and automatic login on", "ready")
    os.remove(os.path.join(other_sessions, "gamescope-session.desktop"))
    game_mode("with its own command and no session", "missing")
gui.WAYLAND_SESSION_DIRS, gui.GDM_CONF_FILES, gui.GAME_MODE_COMMAND = saved_dirs
os.environ["PATH"] = saved_path

# The Helper decides from the same two lists, so a path added to one and not
# the other would show a button the window calls unavailable, or the reverse.
with open(os.path.join(ROOT, "extensions", "aura-glass-blur@aura-glass.local",
                       "extension.js"), encoding="utf-8") as fh:
    helper = fh.read()
for name, ours in (("WAYLAND_SESSION_DIRS", gui.WAYLAND_SESSION_DIRS),
                   ("GDM_CONF_FILES", gui.GDM_CONF_FILES)):
    found = re.search(r"^const %s = \[(.*?)\];" % name, helper, re.M)
    if not found:
        failures.append("the Helper has no %s list" % name)
    elif tuple(re.findall(r"'([^']*)'", found.group(1))) != tuple(ours):
        failures.append("%s differs: the Helper has %s, the window has %s"
                        % (name, found.group(1), ", ".join(ours)))

# Save look, Load look and Undo: the argv each one runs, and when the rows may
# be pressed. Load and Undo are their own installer runs (they already mean
# --settings-only --yes and install.sh refuses them next to --incremental or a
# setting flag), so they must not get Apply's prefix; the file name is one argv
# item behind an =, so a path that begins with a dash is not read as a flag and
# nothing in it reaches a shell.
REPO = "/repo"
INSTALL = os.path.join(REPO, "install.sh")
WEIRD = ("-x", "my look; rm -rf ~", "it's \"a\" $(look)", "a b\nc", "--undo-look")
for name in WEIRD:
    for action, flag in (("load", "--load-look=" + name),
                         ("save", "--save-look=" + name)):
        if gui.look_flag(action, name) != flag:
            failures.append("look flag %s %r: got %r, want %r"
                            % (action, name, gui.look_flag(action, name), flag))
    want = ["bash", INSTALL, "--load-look=" + name]
    if gui.installer_argv(REPO, [gui.look_flag("load", name)]) != want:
        failures.append("load argv for %r: got %r, want %r" % (
            name, gui.installer_argv(REPO, [gui.look_flag("load", name)]), want))
if gui.look_flag("undo") != "--undo-look":
    failures.append("undo flag: got %r" % gui.look_flag("undo"))
if gui.installer_argv(REPO, ["--undo-look"]) != ["bash", INSTALL, "--undo-look"]:
    failures.append("undo argv: got %r" % gui.installer_argv(REPO, ["--undo-look"]))
apply_argv = gui.installer_argv(REPO, ["--accent", "blue"])
if apply_argv != ["bash", INSTALL, "--settings-only", "--incremental", "--yes",
                  "--accent", "blue"]:
    failures.append("apply argv: got %r" % apply_argv)
if not gui.is_look_run(["--load-look=x"]) or not gui.is_look_run(["--undo-look"]) \
        or gui.is_look_run(["--save-look=x"]) or gui.is_look_run(["--accent", "x"]):
    failures.append("is_look_run: Load and Undo are installer runs, Save and "
                    "Apply's flags are not")

# Where Undo looks is where install.sh writes: BACKUP_DIR in lib/steps.sh, and
# the file name the installer's snapshot is given.
with open(os.path.join(ROOT, "lib", "steps.sh"), encoding="utf-8") as fh:
    steps = fh.read()
if not re.search(r'^BACKUP_DIR="\$CONF_DIR/backups"$', steps, re.M):
    failures.append("undo snapshot: BACKUP_DIR is no longer $CONF_DIR/backups, "
                    "so the window's last_look_path is looking in the wrong place")
gui.CONF_DIR = "/home/x/.config/aura-glass"
if gui.last_look_path() != "/home/x/.config/aura-glass/backups/last-look":
    failures.append("last_look_path: got %r" % gui.last_look_path())
gui.CONF_DIR = saved_conf

# The rows follow the Apply button: a pending change, a run and a live preview
# each switch them off, and Undo also needs a snapshot to go back to.
PENDING = state(grain=5).flags_against(FROSTED)
if not PENDING or state().flags_against(FROSTED):
    failures.append("look rows: the pending fixture is not pending, or the "
                    "clean one is")
for pending, running, preview, undo, want in (
        (False, False, False, True, (True, None, True)),
        (False, False, False, False, (True, None, False)),
        (bool(PENDING), False, False, True, "blocked"),
        (False, True, False, True, "blocked"),
        (False, False, True, True, "blocked")):
    got = gui.look_rows_state(pending, running, preview, undo)
    if want == "blocked":
        if got[0] or got[2] or not got[1]:
            failures.append("look rows pending=%s running=%s preview=%s: "
                            "got %r, want everything off with a reason"
                            % (pending, running, preview, got))
    elif got != want:
        failures.append("look rows pending=%s running=%s preview=%s undo=%s: "
                        "got %r, want %r" % (pending, running, preview, undo,
                                             got, want))
if gui.look_rows_state(True, False, False, True)[1] != \
        "Apply or undo your pending changes first":
    failures.append("look rows: the pending reason is not the one in the brief")

if failures:
    print("gui flag check FAILED\n")
    for f in failures:
        print("  " + f)
    print("\n%d problem%s" % (len(failures), "" if len(failures) == 1 else "s"))
    sys.exit(1)

print("gui flag check passed — %d transition%s compose and parse"
      % (len(CASES), "" if len(CASES) == 1 else "s"))
