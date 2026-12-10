# <img src="gui/icons/io.github.DevWebeloper.AuraGlassSettings.svg" width="32" height="32" alt="Aura Glass logo" valign="middle"> Aura Glass

[![Release](https://img.shields.io/github/v/release/DevWebeloper/aura-glass?style=flat-square&color=blue)](https://github.com/DevWebeloper/aura-glass/releases/latest)
[![Total Downloads](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FDevWebeloper%2Faura-glass%2Fstats%2Fbadges%2Finstalls.json&query=%24.message&label=total%20downloads&color=blue&style=flat-square)](https://github.com/DevWebeloper/aura-glass/graphs/traffic)
[![Stars](https://img.shields.io/github/stars/DevWebeloper/aura-glass?style=flat-square&color=gold)](https://github.com/DevWebeloper/aura-glass/stargazers)
[![License](https://img.shields.io/github/license/DevWebeloper/aura-glass?style=flat-square)](LICENSE)

> **A frosted-glass desktop for GNOME Shell 48–51.**
> Aura Glass is a free, open-source GNOME theme with a macOS-style glass look
> (glassmorphism): real background blur behind the panel, menus, Quick Settings, notifications,
> dialogs and app windows, one consistent shape language across the shell, GTK4
> and GTK3, and a settings app to retune it all. Everything installs under your
> home directory and comes back out with `./uninstall.sh`.
>
> **Website:** [devwebeloper.github.io/aura-glass](https://devwebeloper.github.io/aura-glass/)

<p align="center">
  <img src="screenshots/showcase.gif" width="100%" alt="Aura Glass on GNOME Shell: overview, desktop, settings app, Quick Settings, notification and app windows">
</p>

<p align="center">
  <a href="screenshots/overview.webp"><img src="screenshots/overview.webp" height="110" alt="Overview with the dock and workspace thumbnails"></a>
  <a href="screenshots/notifications-calendar.webp"><img src="screenshots/notifications-calendar.webp" height="110" alt="Notifications and calendar on the blur above the dock"></a>
  <a href="screenshots/app-window.webp"><img src="screenshots/app-window.webp" height="120" alt="A translucent app window"></a>
  <br>
  <a href="screenshots/quick-settings.webp"><img src="screenshots/quick-settings.webp" height="120" alt="Quick Settings"></a>
  <a href="screenshots/settings-appearance.webp"><img src="screenshots/settings-appearance.webp" height="110" alt="The settings app over GNOME Settings"></a>
  <a href="screenshots/youtube-music.webp"><img src="screenshots/youtube-music.webp" height="110" alt="YouTube Music on the frosted glass"></a>
  <br>
  <a href="screenshots/welcome-settings.webp"><img src="screenshots/welcome-settings.webp" height="110" alt="The Aura Glass welcome wizard next to the settings app"></a>
  <a href="screenshots/notification.webp"><img src="screenshots/notification.webp" height="120" alt="A notification banner"></a>
  <br>
  <a href="screenshots/desktop.webp"><img src="screenshots/desktop.webp" height="110" alt="Files, a terminal and the settings app on the blur"></a>
  <a href="screenshots/settings-app.webp"><img src="screenshots/settings-app.webp" height="110" alt="Aura Glass Settings"></a>
</p>

<p align="center"><sub>Click any screenshot for full size.</sub></p>

---

## What it is

Aura Glass is not a single theme file. It assembles a desktop from pinned
upstream pieces and then ties them together so they agree with each other:

| Piece | Where it comes from | What Aura Glass does to it |
|---|---|---|
| Shell + GTK theme | [GNOME-macOS-Tahoe](https://github.com/kayozxo/GNOME-macOS-Tahoe), pinned | installs it as `Aura-Glass`, flattens its shadows/gradients, swaps its hard-coded blues for your GNOME accent, splices in its own stylesheets |
| Blur | [Blur My Shell](https://github.com/aunetx/blur-my-shell) v78, built from the pinned tag commit `66c7e7a282f6` | one patch (a blurred app's dialogs and tool palettes blur too) plus a tuned preset |
| Volume / brightness OSD | [Custom OSD](https://github.com/neuromorph/custom-osd), pinned and patched for GNOME 50/51 | a compact pill that sits on the blur |
| Aura Glass Helper | first-party extension in `extensions/` | "Blur This App" in the window menu, the adaptive-performance menu in the top bar, a D-Bus bridge for the settings app |
| Icons, pointers, fonts | Colloid / Reversal / Hatter icons; Aura Moga Neon / AOSP / MacTahoe pointers (Adwaita from the settings app or `--cursors`); Inter / MiSans / SF Pro | optional, picked in the wizard, accent-matched where the pack supports it |
| Settings app | `gui/` (GTK4 + libadwaita) | retunes everything without re-running the installer by hand |

## Quick start

```bash
git clone https://github.com/DevWebeloper/aura-glass.git
cd aura-glass
./install.sh
```

With no options in a terminal, `install.sh` opens a setup wizard (a GTK window
when one can be shown, the same questions in the terminal otherwise). It asks
for:

- **Accent colour.** One of GNOME's nine accents. The shell and GTK apps follow it live.
- **Blur behind app windows.** Every app window (the default) or GTK and GNOME apps only. The install is always frosted; Performance is a switch in the settings app.
- **Window opacity.** Anywhere from 70 % to 100 %: 90 % balanced (default), 82 % deep, 95 % subtle.
- **Icons, pointer, pointer size, interface font.** The pointer size follows your display: 24 px at 1080p, 32 px at 1440p, 48 px at 4K, or 64 px for extra large.
- **Extensions.** The wizard offers Full (all 8) or Minimal. `--recommended` (7 curated) and `--extensions LIST` pick a smaller set from the command line.
- **Login screen (GDM).** On by default, and can be turned off. Themed and blurred, with live wallpaper sync. This needs `sudo`.

Non-interactive: `./install.sh --full -y`.

Every install also adds the wallpapers in [wallpapers/](wallpapers/) to GNOME's
own picker: **Settings › Appearance › Background**. They are offered, never
set. The files live in `~/.local/share/backgrounds/aura-glass/`.

**Then log out and back in.** Extensions can't be loaded into a running Wayland
session. The settings app opens itself once on your next login.

## Glass modes

| Mode | What you get |
|---|---|
| **Frosted** (default) | Blur behind the panel, menus, Quick Settings, notifications, dialogs and app windows, plus translucent surfaces tuned for it. |
| **Performance** | No blur shaders at all, so no blur GPU cost. Keeps the shapes, radii, accent and tints, with opaque or adjustable-opacity surfaces. |

Each mode remembers its own tint and transparency. Switch between them in
**Aura Glass Settings → Glass**, or run `./install.sh --settings-only --glass-mode performance -y`.

Frosted has a **Liquid** style for the dock: its edges bend what's behind it
like a lens and catch a light rim. The top bar stays frosted. The dock is then
static blur, computed once per wallpaper, so it costs no GPU while you work, and
it blurs the wallpaper instead of the windows passing behind it. Pick it
in **Glass → Glass style**, or run `./install.sh --settings-only --glass-style liquid -y`.
The **Vibrant** style lets the colours behind the top bar and the overview come
through richer and a little brighter, as macOS vibrancy does. The dock keeps its
live frosted blur
(`./install.sh --settings-only --glass-style vibrant -y`).
**Tinted** colours the same glass toward your accent, and **Smoked** makes it
darker and greyer so white text reads more easily (`--glass-style tinted`,
`--glass-style smoked`). Behind app windows the matching settings are the
window tint colour and window blur brightness, which keep the live blur.

**Adaptive performance** sits on top of Frosted. A top-bar menu offers
**Auto / Full Glass / Performance**. In *Auto*, blur is dropped temporarily
while you're on battery, while the GPU is busy (≥ 80 % for ~6 s), or while a game
you picked is focused and fullscreen. It comes back when the trigger clears.
Your saved settings are never changed by this. Under the modes, two round
buttons open Joydesk's settings (when Joydesk is installed) and the Aura Glass
settings app.

## Game mode and Joydesk

For a couch or living-room PC, Aura Glass ties GNOME to your game controller:

- **Game mode button** in Quick Settings: it asks once in a confirm dialog,
  then takes you to your gamescope (Steam) session. It shows where gamescope
  and its session are installed. The settings app's **Game mode** page checks
  for gamescope, a Steam game session and a way back to GNOME, and has a
  **Switch now** button.
- **Keep apps open while you game** (experimental, off unless you turn it on, CachyOS only): your open apps are paused
  and come back where you left them. It asks for your password once. Turn it on
  with `./install.sh --game-mode-keep-apps` or in the **Game mode** page. Hold
  − and + on a controller (View + Menu) to switch.
- **[Joydesk](https://github.com/DevWebeloper/joydesk)**, a recommended GNOME
  Shell extension: a game controller moves the pointer, clicks, scrolls and
  types with GNOME's on-screen keyboard, on the desktop and the lock screen.
  It is installed but off until you say yes (`--joydesk` or the settings app).
  Tested on GNOME 51 only; it needs libmanette.

## Aura Glass Settings

Open **Aura Glass** from the app grid, or run `aura-glass-settings`.

- **Glass.** Mode, tints, and three main sliders (blur amount, brightness, opacity) that move windows, popups and notifications together, with an Advanced group to set windows, popups & notifications, the top bar or the lock screen apart.
- **Animations.** How fast windows, notifications and menus open and close, each its own slider in milliseconds, and smooth animations.
- **Appearance.** Three tabs: accent, font and **Show device name** (`--osd-device-name`), which names the speaker or screen on the volume and brightness pill; icons, pointer and its size; titlebar buttons, their style and the top bar (height, and its brightness over a maximized window).
- **Corner rounding.** Seven presets or eight per-surface values. The blur behind always matches the corner painted on top.
- **Per-app blur.** A switch per app, the windows open right now, wildcard patterns, and the games that trigger Performance.
- **Extensions, Packages, System, Updates, Uninstall.**

**Blur fullscreen windows** (`--fullscreen-blur`) is off by default, so a
fullscreen video or game drops the blur behind it and turns opaque.

**Static blur on maximized windows** (`--maximized-blur`) is on by default. A
maximized window blurs only the wallpaper, with a blur amount and brightness of
its own (`--maximized-blur-strength`, `--maximized-brightness`). Off, it blurs
what is behind it and follows the other windows, at some GPU cost.

A window that fills the screen blurs the wallpaper rather than the windows
stacked under it, which is cheaper while it redraws. Smaller and half-tiled
windows keep the live blur.

**Smooth animations** (`--smooth-animations`) is off by default. On, menus,
folders and notifications open faster, with no stutter. It adds no CPU or GPU
load and no extra power draw, only video memory, and a lot of it: switch to
Performance mode before playing games. Fully applies at the next login.

**Glass style behind app windows** (`--liquid-windows`) puts liquid or vibrant
behind Files and every other blurred window too. Those then blur the wallpaper, not the window under them.
Changes can be previewed live and are applied with one button.

**Save, share and undo your look.** `./install.sh --save-look my.aura-look` writes
your colours, glass, corners, sizes and animation pace to a small text file.
(In the settings app: Appearance, **Your look**.) `--load-look my.aura-look` puts that look on this install, and `--undo-look`
goes back to the look before the last change (run it again to redo). The file is
checked whole before anything moves, and a look that cannot be applied leaves
yours as it was. Icons, cursors, fonts and the app blur lists are not part of a
look. Each of the three flags runs alone, with no other setting flag.

## Handy commands

```bash
aura-glass-apply                     # re-splice the CSS after a theme/upstream update (offline, instant)
./install.sh --settings-only -y      # re-apply settings without re-downloading anything
./install.sh --dry-run               # show what a run would do, change nothing
./install.sh --save-look FILE        # save your look; --load-look FILE and --undo-look use it
./install.sh --help                  # every option
aura-glass-ext list                  # the extension catalogue
aura-glass-update-check              # is there a newer release?
./uninstall.sh                       # put everything back (see --help for scopes)
```

`~/.local/bin` must be on your `PATH`. For fish: `fish_add_path ~/.local/bin`.

## Requirements and support

- GNOME Shell **48, 49, 50 or 51**. Wayland is strongly preferred, since Blur My Shell is far less reliable on X11.
- `bash`, `python3`, `git`, `curl`, plus whatever the installer offers to install for your distro.
- The settings app and setup window also need PyGObject, libadwaita and pycairo (on Debian/Ubuntu that's `python3-gi python3-gi-cairo gir1.2-adw-1`).
- The login screen also needs Pillow for Python, which the installer adds when you choose it.

| Family | Status |
|---|---|
| Arch / CachyOS / EndeavourOS | the tested path. `./install.sh`. An AUR recipe lives in [packaging/aur](packaging/aur/) |
| Fedora, Debian / Ubuntu, openSUSE | dependency mappings exist and the installer runs, but preflight reports them as untested |

Nothing outside `$HOME` is touched except two opt-in steps: the dependency
install and the GDM login screen.

## Troubleshooting

- **Looks half-applied after an update?** Run `aura-glass-apply`, then log out and back in.
- **GTK apps didn't change?** Restart them. The shell reloads itself.
- **Reporting a bug?** Include `gnome-shell --version`, your session type, your distro, the output of `./install.sh --dry-run`, and `ls ~/.config/aura-glass`.

## FAQ

**What is Aura Glass?**
A free, MIT-licensed GNOME theme that turns GNOME Shell 48–51 into a
frosted-glass desktop. It themes the shell, GTK4/libadwaita apps and GTK3 apps,
adds real blur through a pinned and patched Blur My Shell, and comes with a
settings app to retune it.

**How do I make GNOME look like macOS?**
Install Aura Glass with `./install.sh`. Its theme is built on GNOME-macOS-Tahoe,
with frosted blur, macOS-style traffic-light window buttons, and matching icon
and pointer packs and fonts (Inter, MiSans or SF Pro), all chosen in the setup
wizard.

**How do I get blur in GNOME Shell?**
Aura Glass installs Blur My Shell and tunes it so the top bar, overview, dock,
menus, Quick Settings, notifications, dialogs and app windows all blur what's
behind them, with corners that match the theme. You can also blur a single app
from its window menu ("Blur This App").

**Which GNOME theme has real blur?**
A GNOME Shell theme alone can't blur: the shell's stylesheet has no backdrop
blur. Blur comes from the Blur My Shell extension. Aura Glass installs a pinned,
patched Blur My Shell and tunes the theme's transparency and corners to it, so
the glass looks the same on the shell and in apps.

**How is Aura Glass different from WhiteSur?**
WhiteSur is a popular macOS-like theme for GTK and GNOME Shell. Aura Glass ships
more than a theme: the theme (built on GNOME-macOS-Tahoe), a tuned Blur My Shell
for real blur, matching icons, pointers and fonts, a settings app, a performance
mode, and an uninstaller that puts everything back.

**Does Aura Glass have a liquid glass style?**
Yes. **Glass → Glass style → Liquid** gives the dock a lens edge and a light
rim. The top bar stays frosted. **Vibrant**, **Tinted** and **Smoked** are the
other styles.

**Which GNOME versions and distros does it support?**
GNOME Shell 48, 49, 50 and 51, on Wayland. Arch, CachyOS and EndeavourOS are
the tested path. Fedora, Debian, Ubuntu and openSUSE have dependency mappings
and the installer runs there.

**Does the blur slow my computer down or drain the battery?**
Blur costs GPU time mainly while something behind it keeps redrawing. If that
matters, the **Performance** mode keeps the look without any blur shaders, and
**Adaptive performance → Auto** drops blur by itself on battery, under heavy GPU
load or while a fullscreen game is focused.

**Is it safe to try, and how do I remove it?**
Everything installs under your home folder except two opt-in steps (system
packages and the GDM login screen). `./uninstall.sh` takes it back out.

**Can I use a game controller on the GNOME desktop?**
Yes, with Joydesk, which Aura Glass installs as a recommended extension. The
left stick moves the pointer, the face buttons click, press Enter and Escape,
and GNOME's on-screen keyboard opens when you click a text box. It works on the
lock screen too, and on the login screen if you opt in. Tested on GNOME 51.

**Does Aura Glass have a game mode for Steam?**
Yes. Where gamescope and a Steam game session are installed, a Game mode button
in Quick Settings switches to that session after a confirm dialog, and the
settings app's Game mode page checks your setup first.

**Does it change the login screen?**
Only if you ask for it: the GDM step themes the login screen and keeps its
wallpaper in step with your desktop's.

## Documentation

- [docs/README.md](docs/README.md) is the contributor documentation index: architecture, maps, configuration, testing.
- [CONTRIBUTING.md](CONTRIBUTING.md) covers the ground rules for a pull request.

## License

MIT for the scripts, stylesheets, patches and tooling in this repository (see
[LICENSE](LICENSE)). Upstream themes, extensions, icon/pointer packs and fonts
keep their own licences, including the samples of them in `gui/samples/` (see
its `NOTICE.md`). SF Pro is Apple's and is fetched from a third-party mirror only
if you choose it.
