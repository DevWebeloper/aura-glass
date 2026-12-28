# Known issues

A working list of the bugs and inconsistencies found in the 2026-10-15 audit
of the working tree, and of those found while fixing them. Each entry gives the symptom, how to reproduce it, the
root cause by file and function, a fix direction, and how to verify the fix.

**Status key.** *Reproduced*: shown on a fixture install with stubbed
`dconf`/`gsettings`, nothing on a live desktop. *Code-read*: follows directly
from the code, not run. *Verify*: plausible, needs a live check first.

The CLI reproductions below **change the live desktop**. Note your current
values first (`head ~/.config/aura-glass/*`) and set them back afterwards.

When you fix one, move it to the bottom section with the commit that fixed it.

| ID | Severity | Status | One line |
|---|---|---|---|
| [KI-01](#ki-01) | High | **Fixed** (2026-10-15 batch, verified live 2026-10-20) | Settings-app Apply is silently reverted by the next full apply. The window shows stale tint/level |
| [KI-02](#ki-02) | High | **Fixed** (2026-10-15 batch, verified live 2026-10-20) | Adaptive restore breaks Performance mode (removes the opaque sheet, re-enables app blur) |
| [KI-03](#ki-03) | High | **Fixed** (2026-10-15 batch, verified live 2026-10-20) | Switching modes on an existing install toggles only 3 of 10 blur components |
| [KI-04](#ki-04) | Medium | **Fixed** (2026-10-15 batch) | Settings app crashes without pycairo, which the toolkit probe doesn't check |
| [KI-05](#ki-05) | Medium | **Fixed** | Four different "recommended/default" pointer answers. Text wizard can't pick Moga |
| [KI-06](#ki-06) | Low | **Fixed** | Stale prose and labels (Magic Lamp, "14 extras", scope and transparency defaults, wizard "Solid" = Performance) |
| [KI-07](#ki-07) | Medium | **Fixed** (2026-10-15 batch) | Uninstall leaves `aura-glass-operation` and `aura-glass-preview` in `~/.local/bin` |
| [KI-08](#ki-08) | Low | **Fixed** | `--dry-run` / `--plan-json` aren't side-effect free |
| [KI-09](#ki-09) | Low | **Fixed** (`07689ba`) | Launchers disagree on checkout vs installed copy |
| [KI-10](#ki-10) | Low | **Fixed** (`07689ba`) | Packages page doesn't know Moga packs |
| [KI-11](#ki-11) | Low | **Fixed** (`07689ba`, `620b699`) | Misleading success messages (BMS refresh on 51, rounded-blur compile) and an unneeded sudo prompt |
| [KI-12](#ki-12) | Medium | **Fixed** (`620b699`) | The rootless `~/.local/lib` rounded-blur build never loads in the shell |
| [KI-13](#ki-13) | Low | **Fixed** (`07689ba`) | AUR packaging is inconsistent with the repo |
| [KI-14](#ki-14) | Low | **Fixed** (`07689ba`) | Test-suite gaps: a non-hermetic check, checks missing from the hook, a fabricated fixture |
| [KI-15](#ki-15) | Info | **Fixed** (`07689ba`) | Legacy `solid`/`transparent` machinery removed, replaced by a one-time migration |
| [KI-16](#ki-16) | Info | By design (decided 2026-10-15) | Every full apply forces `color-scheme=prefer-dark` |
| [KI-17](#ki-17) | Info | **Fixed** (`07689ba`, v0.3.3) | Housekeeping: stray tags, `.claude/` not ignored, `--plan-json` unwired, `refresh` via PATH |
| [KI-18](#ki-18) | High | **Fixed** (2026-10-15 batch) | A fresh `--glass-mode frosted` (and the text wizard's Customize path) gives opaque windows. The wizard's transparency answer is discarded |
| [KI-19](#ki-19) | Low | **Fixed** (2026-10-15 batch, verified live 2026-10-20) | "Blur This App" writes to the destroyed window menu (journal stack traces), and its post-toggle checkmark uses a different rule than the menu |
| [KI-20](#ki-20) | Medium | **Fixed** (`903bb45`, verified live 2026-10-20) | A mode switch left open GTK windows on the old alpha until each app was reopened |
| [KI-21](#ki-21) | Medium | **Fixed** (`903bb45`, verified live 2026-10-20) | Tray Performance profile never showed the opaque shell sheet (shell theme not reloaded) |
| [KI-22](#ki-22) | Medium | **Fixed** | Settings app never showed the mode in force or the adaptive overlay, and missed changes made outside it |
| [KI-23](#ki-23) | Medium | **Fixed** | Install/update/uninstall audit: silent failures, lost memos, leftovers |
| [KI-24](#ki-24) | Low | **Fixed** | Update and full reinstall forgot the extension pack, `--no-osd`, `--no-bms-git`, `--no-rounded-blur`. Text wizard drifted from the GTK wizard |
| [KI-25](#ki-25) | Medium | **Fixed** (`6a3adc1`, verified live 2026-10-20) | Tray Performance profile left a different desktop from the app's Performance mode (raw shell sheet, no app tint sheet, `hacks-level` and OSD alpha on Frosted's values, restore not exact) |
| [KI-26](#ki-26) | Medium | **Fixed** (`07689ba`, verified live 2026-10-20) | Notification banners sometimes arrive with no visible blur, or washed out until hovered |
| [KI-27](#ki-27) | Low | **Fixed** (`07689ba`) | History cards never get rounded blur corners without gnome-rounded-blur (undefined constant in the notification patch) |
| [KI-28](#ki-28) | Low | **Fixed** (`07689ba`) | The helper never sees adaptive `active` change, so its window opacity misses adaptive transitions |
| [KI-29](#ki-29) | Low | **Fixed** (`07689ba`) | No check applies the Blur My Shell patches to the pin or catches undefined names in them (how KI-27 shipped) |
| [KI-31](#ki-31) | Medium | **Fixed** | The overview sometimes keeps a stale blur after leaving a settings-app preview |
| [KI-32](#ki-32) | Medium | **Fixed** | Updating from the settings app greys out Install or stops at a git error (detached HEAD, local edits, diverged history, re-cut tag) |
| [KI-33](#ki-33) | Medium | **Fixed** (`feat/efficient-blur-qol`) | The helper threw `ReferenceError: mode is not defined` on every enable, so Performance never got its window opacity |
| [KI-34](#ki-34) | Medium | **Fixed** (`feat/efficient-blur-qol`) | Every retune rewrote ~37 dconf/gsettings keys to the values already there, waking Blur My Shell, User Themes and GTK |
| [KI-35](#ki-35) | Info | Superseded (Blur My Shell v76 has no `hacks-level`) | Frosted repaints the whole stage every frame (`hacks-level=2`). Lower levels left visible patches and saved nothing once windows redraw; window blur is the real cost |
| [KI-36](#ki-36) | Low | **Fixed** (needs a live check) | History cards in the date menu keep the old blur radius and corner after a blur-strength, adaptive or radius-preset change |
| [KI-37](#ki-37) | Low | **Fixed** (needs a live check) | A square dark band under the second card of a notification stack, around its rounded corners |
| [KI-38](#ki-38) | Medium | **Fixed** (needs a live check) | Updates removed retired extensions without asking, and either kept user extension settings and missed preset fixes, or reset them (`--force`, `extras.ini`) |
| [KI-39](#ki-39) | Medium | **Fixed** (needs a live check) | A failed gnome-rounded-blur build only warned, and the install carried on around it; the only fix was to re-run and watch the build |
| [KI-40](#ki-40) | Medium | **Fixed** (`fix/bms-v76`, resume needs a live check) | Blur My Shell's blur renders wrong after resume from suspend or hibernate until the extension is toggled |
| [KI-41](#ki-41) | Medium | **Fixed** (needs a live check) | A window dragged in the overview sometimes snaps back instead of dropping: the magnified pointer took the drop |
| [KI-42](#ki-42) | Medium | **Fixed** (needs a live check) | A window dragged to another workspace or screen in the overview landed only if let go in exactly the right strip |
| [KI-43](#ki-43) | Medium | **Fixed** | GNOME Shell's VRAM climbed with every overview open, and dropped Blur My Shell buffers stayed resident |
| [KI-44](#ki-44) | Low | **Fixed** (365a5b7) | Wiggly kept its settings handlers across lock and unlock |
| [KI-45](#ki-45) | Low | **Fixed** | First open of quick settings or the date menu after login stuttered |
| [KI-46](#ki-46) | Medium | **Fixed** | Pooled Blur My Shell effects kept their full-size buffers |
| [KI-47](#ki-47) | Low | **Fixed** | Blur behind the date menu and quick-toggle menu stuck out past their corners |
| [KI-48](#ki-48) | Low | **Fixed** | Blur corners did not match the painted corners on the switchers, resize popup, GTK app menus and input-method popup |
| [KI-49](#ki-49) | Medium | **Fixed** (`feature/save-look`, needs a live check) | `--reset` forgot only some choices, and three settings stayed live at their old value |
| [KI-50](#ki-50) | High | **Fixed** (`feature/save-look`) | A retune that changed icons, cursor or font made GNOME Shell restart every extension, and could take the session down |
| [KI-51](#ki-51) | High | **Fixed** (uncommitted, needs a live check) | Tiling Assistant 56 aborts GNOME Shell when a monitor is unplugged, switched off or re-laid-out during a drag, resize or tile |
| [KI-53](#ki-53) | Medium | **Fixed** | A maximized window picked in Tiling Assistant's Tiling Popup is raised but stays maximized instead of filling the free half |
| [KI-54](#ki-54) | High | **Fixed** (2026-12-28, needs a live check) | Game mode: after GNOME locks beside the game, the right password leaves it on the lock screen |
| [KI-55](#ki-55) | Low | **Fixed** (2026-12-28, needs a live check) | Game mode: View + Menu on GNOME goes straight back to the game instead of opening the popup |

---

## KI-01

**Settings-app Apply is reverted by the next full apply.**

**Symptom.** In Frosted (or Performance) you change the app tint, shell tint,
transparency, notification ground or window blur brightness and press Apply.
It works. Then:

- Reopening the settings window shows the **old** tint, or the old level in Performance.
- The next Apply that takes the full path (blur strength, popup brightness, corner rounding, a mode switch, any "Reapply settings") or an adaptive *restore* puts the **old** values back on the desktop.

**Reproduce (CLI).** The first incremental run after any source change falls
back to full, so run once to record the fingerprint:

```bash
./install.sh --settings-only --incremental -y --app-tint-color '#112233'   # records fingerprint
./install.sh --settings-only --incremental -y --app-tint-color '#445566'   # prints "Applying changed settings only"
cat ~/.config/aura-glass/app-tint-color                 # #445566
cat ~/.config/aura-glass/modes/frosted/app-tint-color   # #112233  ← stale drawer
./install.sh --settings-only --incremental -y --blur-strength 120          # unclassified → full
cat ~/.config/aura-glass/app-tint-color                 # #112233  ← reverted
```

**Root cause.** `install.sh`, the `--settings-only --incremental` branch, runs
the narrow actions and `exit 0` **before** `remember_glass_mode` →
`save_glass_mode_memos`. The `css` and `window-brightness` actions update the
top-level memos but never the drawer. The full path's `load_glass_mode_memos`
then prefers the drawer, and so do `Settings.__init__` (tints in both modes,
the level in Performance) and `apply_adaptive_blur restore`.

**Fix direction.** At the end of the narrow branch, when any action other than
`adaptive-blur` ran and `remembering` is true, save the drawer
(`save_glass_mode_memos`, or `remember_glass_mode`). The variables are already
resolved by then. Don't touch the drawer under `--adaptive-blur`.

**Verify.** The CLI sequence above keeps `#445566`. Add the
`check-incremental-drawer` fixture proposed in [CONSISTENCY.md](CONSISTENCY.md) §5.

---

## KI-02

**Adaptive restore breaks Performance mode.**

**Symptom.** In Performance mode, using the top-bar profile menu
(Performance → Full Glass or Auto), or any trigger clearing, leaves
Performance without its opaque shell sheet and with app-window blur switched
back on.

**Reproduce.**

```bash
./install.sh --settings-only -y --glass-mode performance
aura-glass-adaptive profile performance     # → install.sh --adaptive-blur active
aura-glass-adaptive profile full            # → install.sh --adaptive-blur restore
ls ~/.config/aura-glass/shell-80-solid.css  # gone
dconf read /org/gnome/shell/extensions/blur-my-shell/applications/blur   # true
```

**Root cause.** `apply_adaptive_blur` (`lib/steps-dconf.sh`) decides "the
baseline is already no-blur" only if the mode is `solid`, or
`$C/modes/<mode>/blur` or `$C/blur` holds 0. **No code writes either file**,
and `solid` is no longer a mode, so the guard never fires. `restore` then
re-applies the mode drawer with `WANT_BLUR=1 WANT_WINDOW_BLUR=1` and runs
`rm -f shell-80-solid.css`. The worker's own gate (`styling_enabled`) checks
only the legacy `styling-off` marker. The service is disabled in Performance,
but `aura-glass-adaptive profile` calls `sample(force=True)` directly.
`tools/check-adaptive-installer.sh` passes because it writes the
`modes/frosted/blur` file that production never writes.

**Fix direction.** Derive the baseline from `glass-mode` (`performance` means
no-blur) and drop the dead `blur` memo branches. Gate `sample()` in
`tools/aura_glass_adaptive.py` the same way, or hide or disable the menu in
Performance. Rewrite the check fixture to use a real Performance install.

**Verify.** The sequence above leaves `shell-80-solid.css` and every BMS key
unchanged.

---

## KI-03

**Mode switch on an existing install is partial.**

**Symptom.** You install in Frosted, then switch to Performance, and the panel,
overview, app folder, lock screen, window list, screenshot and dock are still
blurred. So Performance isn't zero-blur. The reverse: install in Performance
(or after `solid.ini` was loaded), switch to Frosted, and those surfaces stay
unblurred.

**Reproduce.**

```bash
./install.sh --settings-only -y --glass-mode performance
dconf read /org/gnome/shell/extensions/blur-my-shell/panel/blur      # still true
```

**Root cause.** `load_dconf` skips loading `core.ini` (and therefore
`solid.ini`) on an existing install ("existing extension settings preserved")
unless `--force` is given. The per-key `apply_*` that always run cover only
`popup/blur`, `popup/notification` and `applications/blur`. The other seven
components' `blur` keys are written only by a preset load or by the adaptive
path.

**Fix direction.** Make the mode own every component's `blur` key. When
`WANT_BLUR=0`, always apply `solid.ini`'s component keys. When it's 1, write
back the component keys `core.ini` enables, still preserving the user's other
extension settings. Mirror what `apply_adaptive_blur` already lists in
`bms_components`.

**Verify.** On a fixture where `blur-my-shell/pipelines` exists, frosted →
performance → frosted flips all ten components (CONSISTENCY §5,
`check-mode-switch`).

---

## KI-04

**Settings app needs pycairo, which nothing checks.**

**Symptom.** On Debian/Ubuntu with `python3-gi gir1.2-adw-1` (exactly what
`GUI_TOOLKIT_PKGS_DEBIAN` installs), the installer says the GUI is installed,
but `aura-glass-settings` dies with `ModuleNotFoundError: No module named 'cairo'`.
Reproduced in a clean Ubuntu container.

**Root cause.** `gui/aura_glass_settings.py` does `import cairo` at top level
(the radius preview drawing). `gui_toolkit_present` (`lib/distro.sh`) probes
only `gi`, `Gtk 4` and `Adw 1`, and the package lists omit pycairo. The setup
wizard doesn't import cairo, so it's unaffected.

**Fix direction.** Add `import cairo` to the probe and the cairo GI binding to
the package lists: Debian `python3-gi-cairo`, openSUSE `python3-gobject-cairo`,
Fedora `python3-gobject` (not `-base`), Arch `python-cairo` (pulled in by
`python-gobject`). Check each name per distro.

---

## KI-05

**Recommended/default pointer and icons disagree.**

See the table in [CONSISTENCY.md](CONSISTENCY.md) §3. The flagless default is
Adwaita, the text-wizard quick start uses AOSP, the GTK wizard and settings
app use Moga, and the text wizard's Customize step has no Moga option. Its
comment claims to match the GUI wizard's `Answers()`, but it doesn't.

**Fix direction.** Pick one recommended pair and state it once (for example as
a constant beside `VALID_*` in `install.sh`). Use it in both wizards and as
`Settings()`'s missing-memo default. Add Moga to the text wizard's pointer
step. Decide whether the flagless default should follow.

---

## KI-06

**Stale prose and labels in `install.sh` and the wizard.**

- The text wizard's Core list shows "Magic Lamp Effect". The pack now has Quick Settings Audio Panel instead.
- `--help`: `--full` says "all 14 extra extensions" (there are 8). `--window-blur` and `--gtk-apps-blur` call GTK-only "default", but the default is all apps. `--app-transparency` says "Off by default", but it resolves to 0.90.
- The comment in the quick-start branch says the defaults are `APP_BLUR_SCOPE=gtk`. The code says `all`.
- The GTK setup wizard's blur page reads "Frosted glass, or solid", and its "Solid" choice sends `--no-blur`, which now means **Performance** mode. The text wizard's summary also prints "Solid (No blur)".
- `css/shell-80-solid.css` says it's "installed only by --no-blur". It's Performance mode's sheet, and adaptive *active* installs it too.

Text-only fix. Keep the "why" comments accurate.

---

## KI-07

**Uninstall leaves commands behind.**

`install_css` installs `~/.local/bin/aura-glass-operation`, and `install_gui`
installs `~/.local/bin/aura-glass-preview`. `uninstall.sh` removes neither.
`~/.cache/aura-glass` (pinned checkouts, `operation.lock`) is removed only with
`--assets`. The extension list in `uninstall.sh` also carries the legacy UUID
`aura-glass-adaptive@aura-glass.local`. That one is harmless and intentional,
since `install_adaptive_performance` removes it too.

**Fix direction.** Add both commands to the "Removing aura-glass itself"
`rm -f`. Consider removing `operation.lock` in the base scope.

---

## KI-08

**Dry runs write.**

`--dry-run` is documented as changing nothing, but:

- `seed_glass_mode` (`lib/steps-modes.sh`) creates `$C/modes/<mode>/` and writes every field without a dry-run guard. `load_glass_mode_memos` can `rm -rf` and reseed a drawer. Both run for `--plan-json` too.
- `install_css` runs `ln -sf ~/.local/bin/aura-glass-apply ~/.local/bin/tahoe-glass-apply` unguarded.

`lib/steps-migrate.sh` (`conf_is_decoy`) already works around the first point.
Fix direction: guard with `remembering` / `DRY_RUN`, then simplify the
workaround.

---

## KI-09

**Launchers disagree on which copy to run.**

`bin/aura-glass-operation` prefers the checkout's `tools/aura_glass_operation.py`.
`bin/aura-glass-adaptive` and `bin/aura-glass-panel-blur` prefer the
**installed** copy in `~/.local/share/aura-glass/`. When fixing the adaptive or
panel worker, edits in `tools/` have no effect until a retune reinstalls them.
Restart the service after that. Either document this per launcher (done here)
or make all three behave the same.

---

## KI-10

**Packages page doesn't know Moga.**

`ICON_PACK_FAMILIES` in `gui/aura_glass_settings.py` lacks `Aura-Glass-Moga`,
so Moga variants under `~/.local/share/icons` are neither listed nor removable
there. `uninstall.sh --assets` does remove them.

---

## KI-11

**Misleading messages and an unneeded sudo prompt.**

- `refresh_bms_after_dconf` prints "refreshed after loading its pipelines" on GNOME ≥ 51, where it deliberately does nothing.
- `install_rounded_blur` prints "compiled … into ~/.local/lib" even when `gcc` failed (stderr is discarded and the result isn't checked).
- `install.sh` runs `sudo -v` whenever rounded blur is wanted, even though the default path (gcc + pkg-config) is rootless.

---

## KI-12

**Rootless rounded-blur, verify it loads.**

The rootless path builds `~/.local/lib/libblur-effect-1.0.so.1` and copies
`Blur-1.0.typelib` into `~/.local/share/girepository-1.0/` **only if a system
typelib already exists**. GNOME Shell doesn't search `~/.local` for typelibs or
libraries by default, and the "already installed" probe sets `LD_LIBRARY_PATH`
itself, so it may report success where the shell can't load it. Check on a
live session with `rounded-blur-found` in Blur My Shell, before relying on it.

**Reproduced** 2026-10-20 (GNOME 51.1). The rootless build was compiled with
`install_rounded_blur`'s own gcc line into a scratch prefix, then loaded with
`gjs` under `bwrap`, which hid the system package's typelib and library from
that one process and bound the build at the `~/.local` paths:

| Environment | Result |
|---|---|
| the shell's own (mutter's typelib and library dirs, nothing else) | `Typelib file for namespace 'Blur' … not found` |
| plus `GI_TYPELIB_PATH=~/.local/share/girepository-1.0` | typelib found, `libblur-effect-1.0.so.1` not found |
| plus `LD_LIBRARY_PATH=~/.local/lib` | loads |
| the installer's probe (`LD_LIBRARY_PATH` with `~/.local/lib`, no typelib path) | typelib not found |

The running shell's environment has neither variable. So on a machine without
the package the probe fails, the rootless path compiles, prints "compiled", and
Blur My Shell still falls back. Without the package there is also no system
typelib to copy, so `~/.local/share/girepository-1.0` stays empty.

**Fix** (decided 2026-10-20: root is fine). The rootless gcc path is gone.
`install_rounded_blur` uses the AUR helper or meson + sudo, which install where
the shell looks, and removes an old `~/.local` build. Both probes
(`install_rounded_blur` and `rounded_blur_needs_root`) dropped `~/.local/lib`,
so they ask what the shell can load, and `install.sh` asks for `sudo -v` up
front whenever the meson fallback will run.

---

## KI-13

**AUR packaging inconsistent with the repo.**

`packaging/aur/PKGBUILD` has these problems:

- `license=('GPL-3.0-or-later')`, but the repo is MIT.
- It installs `gui/aura-glass-settings.desktop` and `gui/assets/aura-glass.svg`, neither of which exists, so no desktop entry or icon is packaged.
- It installs to `/usr/share/aura-glass`, which `repo-path` then points at: a root-owned, non-git directory. The Updates page and `aura-glass-update-check` can't work there.
- `post_remove` points at `~/.config/aura-glass/uninstall.sh`, which is never installed.
- The `pkgver` example `2.4.0…` doesn't match the `v0.2.x` tags.

The README's `yay -S aura-glass-git` assumes the package is published, which
wasn't verifiable from here.

---

## KI-14

**Test-suite gaps.**

- `check-moga-cursors.sh` runs `install.sh --settings-only --dry-run` against the **real** `$HOME`. In a clean `HOME` it fails with "nothing installed yet". It isn't in the hook.
- `check-apply-lifecycle.py` and `check-overview-blur.sh` pass but aren't in `tools/hooks/pre-commit`.
- `check-adaptive-installer.sh` fabricates `modes/frosted/blur` (KI-02).
- No check covers KI-01, KI-03 or the defaults and parity drift.

Running the suite outside a GNOME session needs a `gnome-shell` on `PATH`
reporting a version, `XDG_CURRENT_DESKTOP=GNOME`, and PyGObject + Gtk4 + Adw +
pycairo (see [TESTING.md](TESTING.md)).

---

## KI-15

**Legacy `solid` / `transparent` machinery.**

No current flag reaches stand-down: `styling-off`, `stand_down_extensions`,
`modes/solid/disabled-extensions`, the stand-down branch of `aura-glass-apply`,
`restore_glass_from_solid` in the worker, and GUI comments about "three tabs".
A `glass-mode` memo of `solid` or `transparent` silently resolves to frosted.
The restore half is still useful for old installs. **Decide:** keep it as a
documented migration path (and its two checks), or remove it with a one-time
migration.

**Fix** (decided 2026-10-20: remove). `migrate_solid_era`
(`lib/steps-migrate.sh`) runs right after `migrate_legacy_names` on every real
run, so before the glass mode is resolved. It turns a `solid` memo into
`performance` and `transparent` into `frosted`, moves `backups/*.stood-down`
targets back (a target recreated since keeps the newer file), re-enables the
extensions in `modes/solid/disabled-extensions`, and deletes the marker and both
retired drawers. Gone: `WANT_STYLING`, `sync_styling_marker`,
`stand_down_extensions`/`glass_owned_extensions`, `aura-glass-apply`'s stand-down
and revive branches, the worker's `styling_enabled` and
`restore_glass_from_solid`, the panel worker's and the helper's `solid` checks,
and the dry-run line's `styling=` field. `check-solid-extensions.sh` and
`check-styling-off.sh` are replaced by `check-migration.sh` case 8.

---

## KI-16

**Full apply forces dark mode.**

`apply_gsettings` writes `color-scheme=prefer-dark` on every full run and full
retune, including GUI Applies that fall back to full. The theme is dark-only,
so this may be intended, but it overrides a later user choice of light, and
`aura-glass-icon-sync` exists precisely to follow light/dark. **Decide**
whether it belongs only to the first install.

---

## KI-17

**Housekeeping.**

- `origin` carries non-release tags `wip` and `zz-experiment`. The update check filters them, but RELEASING says not to push them. **Deleted** from `origin` and locally on 2026-10-20 (both on a stray commit `one`, not in `main`).
- `.claude/README.md` says `.claude/` is git-ignored. It isn't (it shows as untracked).
- `--plan-json` is implemented but no front end calls it yet. **Wired** 2026-10-20: the settings window's "N changes" popover opens on what Apply will run, from `--plan-json` for the pending flags.
- The settings app runs `aura-glass-adaptive refresh` via `PATH`. If `~/.local/bin` isn't on the session `PATH`, the games list is saved but the worker isn't told.

---

## KI-18

**A fresh frosted install from the text wizard or `--glass-mode frosted` comes out opaque.**

**Symptom.** On a machine with no `$C/app-transparency` memo:

- `./install.sh` (flagless) resolves the window level to **0.90**.
- `./install.sh --glass-mode frosted` resolves it to **0** (no transparency sheet, opaque windows).
- The text wizard's *Customize* path sets `--glass-mode frosted` internally and asks for 90/82/95 %, but **that answer is thrown away**. On an existing install the drawer's old value wins instead.

**Reproduce** (dry run, fresh `HOME`; note this also writes the drawer, see KI-08):

```bash
./install.sh --dry-run -y                       # glass-mode: frosted … transparency=0.90
./install.sh --dry-run -y --glass-mode frosted  # glass-mode: frosted … transparency=0
```

**Root cause.** `seed_glass_mode` seeds a new frosted drawer with
`app-transparency = ${disk_level:-0}`, which is 0 on a fresh machine.
`load_glass_mode_memos` then loads the drawer whenever
`APP_TRANSPARENCY_EXPLICIT` is unset. The text wizard assigns `APP_TRANSPARENCY`
and `APP_OPACITY` **without** setting `APP_TRANSPARENCY_EXPLICIT`, unlike the
GTK wizard, which sends `--app-transparency` as a real flag. Flagless runs
escape only because `GLASS_MODE` is still empty when `load_glass_mode_memos`
runs.

**Fix direction.** Seed the frosted level with the resolver's own default
(0.90, or 0.95 when window blur is off), not 0. Mark the text wizard's answers
explicit (`APP_TRANSPARENCY_EXPLICIT=1`, `APP_OPACITY_EXPLICIT=1`), the same as
the GTK wizard. Then add a `check-glass-modes.sh` case for a fresh
`--glass-mode frosted`.

---

## KI-19

**"Blur This App" touches a destroyed menu item, and re-checks it by a different rule.**

**Symptom.** After choosing *Blur This App* from a window's title-bar menu,
the journal gets pairs of GJS warnings, each with a stack trace into the
helper's `extension.js` (`_toggleBlur`'s callback):

```
Object St.Icon (0x…), has been already disposed — impossible to set any property on it.
Object Gjs_ui_popupMenu_PopupMenuItem (0x…), has been already disposed — impossible to access it.
```

32 such traces in one session on the audit machine. The toggle itself works.

**Reproduce** (live): open any app's window menu, click *Blur This App*, then
`journalctl --user -b | grep -A3 'already disposed'`.

**Root cause.** `_toggleBlur` (`extensions/aura-glass-blur@aura-glass.local/extension.js`)
runs `aura-glass-operation app-blur` asynchronously and, on success, calls
`item.setOrnament()` / `item.setSensitive()`. The window menu is destroyed as
soon as it closes, which is before the backend answers. Separately, that
callback recomputed the checkmark from the `enable-all` scope alone and the
root `wm_class`, while the menu builds it as
`whitelist || (enable-all && !blacklist)` over the whole class chain (the rule
the patched Blur My Shell `check_blur` uses).

**Fix.** Track the item's `destroy` signal and skip every write to it once it
fires; notifications still go out. Pass the class chain into `_toggleBlur` and
use the menu's rule for the post-success checkmark.

**Verify.** Toggle an app from its window menu after reloading the helper (next
login). No new `already disposed` lines; reopening the menu shows the same
checkmark the toggle left.

---

## Fixed

Fixed on 2026-10-15 and committed in that day's batch (`a1419f4` through `6a3adc1`). The entries above are kept for their reproductions.

**Live check, 2026-10-20** (GNOME 51.1, on the maintainer's desktop, through the
retune and the tray command): Frosted → Performance turned all ten Blur My
Shell components off, `hacks-level` 0, OSD alpha 100, `shell-80-solid.css` in,
and reloaded the shell and running GTK apps; Performance → Frosted left the
dconf dump byte-identical to the start (KI-03, KI-20). The tray Performance
profile on Frosted matched every mode-owned key of the Performance mode with
`glass-mode` still `frosted`, and Full restored a byte-identical dump (KI-21,
KI-25). Both tray profiles in Performance left dconf and both shell sheets
untouched (KI-02). An incremental `--app-tint-color` survived the next full
retune in the memo, the drawer and `gtk.css` (KI-01).

- **Apply left the settings window on its old tint** — Apply removed the window's candidate CSS providers; the installer's GTK refresh is skipped when the preview already wrote the same gtk.css; so the window showed the old tint until reopened. Fix: keep the providers through Apply and reload them from the final file in done().
- **KI-01** — `install.sh`: the narrow `--incremental` branch now calls `remember_glass_mode` (not under `--adaptive-blur`). Verified with the fixture reproductions and the hermetic suite; verified live 2026-10-20 (below).
- **KI-02** — `apply_adaptive_blur` takes the no-blur baseline from the mode (`performance`); the worker skips `sample()` in performance (the `solid` half of the baseline went with KI-15); `check-adaptive-installer.sh` uses a real `glass-mode=performance` fixture. Verified with the fixture reproductions and the hermetic suite; verified live 2026-10-20 (below).
- **KI-03** — new `sync_mode_owned_keys` / `mode_owned_dconf_keys` (`lib/steps-dconf.sh`), run on the preserved-preset path: performance always gets `solid.ini`'s keys; frosted gets `core.ini`'s values back when coming from another mode. Verified with the fixture reproductions and the hermetic suite; verified live 2026-10-20 (below).
- **Chrome lost its window blur** — Two causes. (1) A working-tree edit pinned `[blur-my-shell/applications] opacity` to 255 (`apply_app_opacity`, install.sh normalisation, adaptive restore). Chrome and Electron paint an opaque background, so the actor opacity is the only way their blur shows; reverted to level × 255. (2) Present at HEAD too: `select_apply_actions` classed `--app-transparency`/`--no-app-transparency` as `css` only, so the settings app's incremental Apply rewrote the stylesheet and left the actor opacity stale. They now also add `app-opacity` (runs `apply_app_opacity`), asserted in `check-incremental-apply.py`. Verified live on 2026-10-15.
- **KI-04** — `gui_toolkit_present` imports `cairo`; Debian/openSUSE package lists add the cairo binding. Verified with the fixture reproductions and the hermetic suite; needs a live check.
- **KI-05** — Both wizards recommend Reversal + Moga with the same options in the same order; the text wizard gained Moga and its Complete Experience path moved from AOSP to Moga. A flagless `install.sh` deliberately keeps Colloid + Adwaita (decided 2026-10-15). CONSISTENCY §3 updated. Hermetic suite passes.
- **KI-08** — A dry run seeds and reads a scratch copy of `modes/` (`modes_root` / `MODES_ROOT`), thrown away on exit, so it resolves like the real run and writes nothing; the `tahoe-glass-apply` symlink goes through `run`. `check-glass-modes.sh` points `AURA_GLASS_DRY_MODES` at its fixture to keep asserting on seeded drawers. Verified with a fixture `HOME` (no file created) and the suite.
- **KI-16** — Closed as by design (decided 2026-10-15): the theme is dark-only, so every full apply keeps writing `color-scheme=prefer-dark`. The reason is now in `apply_gsettings` and in CLAUDE.md's "looks like a bug" list.
- **`dconf/core.ini` block-list comment** — the working tree had dropped the reason browsers and Electron apps are on the blacklist; restored and updated for all-apps mode.
- **KI-06** — `--help` (`--full`/`--all-extras` say 8 extensions; `--window-blur`/`--all-apps-blur` name all apps as the default; no "Off by default" on `--app-transparency`), the quick-start comment (`APP_BLUR_SCOPE=all`), the text wizard's Core list (Quick Settings Audio Panel) and summary ("Performance (No blur)"), the GTK wizard's blur page ("Frosted glass, or performance") and the `shell-80-solid.css` header. Text only; hermetic suite passes.
- **Settings app window-blur switch** — a working-tree edit had removed "Blur behind app windows" and the Popup brightness and Notification ground groups from the frosted page, so `_scope()` could not return `none` and any Apply on a no-window-blur install sent `--all-apps-blur`. Restored; the all-apps switch still defaults on. Needs a live check.
- **KI-07** — `uninstall.sh` removes `aura-glass-operation` and `aura-glass-preview`. Verified with the fixture reproductions and the hermetic suite; needs a live check.
- **KI-18** — `seed_glass_mode` seeds frosted at 0.90 (0.95 without window blur); the text wizard marks its transparency answer explicit. Verified with the fixture reproductions and the hermetic suite; needs a live check.
- **KI-19** — `_toggleBlur` guards the menu item with its `destroy` signal and re-checks it with the menu's own whitelist/blacklist rule over the class chain. Verified live 2026-10-20: two toggles left no `already disposed` line from `extension.js`. Each click still logs one `PopupMenuItem … already disposed` from GNOME's own `popupMenu.js:130` (the press-state handler on the window menu, which GNOME destroys on activate); it has no extension frames and shows for other window-menu clicks too.
- **Gray sheet over the wallpaper with Desktop Icons NG** ([#13](https://github.com/DevWebeloper/aura-glass/issues/13)) — DING's desktop window is a plain GTK4 `window.desktopwindow` that depends on its own 0.005-alpha background. The theme's and `gtk4-transparency.css`'s `window` / `window.background` ground matched it at equal specificity and painted it solid; the Overview hid it and a corner-rounding reapply brought it back. `css/gtk4-70-surfaces.css` now gives `window.desktopwindow` (two classes) its alpha back. Code-read against DING's source; **not reproduced** (DING is not installed on the dev machine) and needs a live check from the reporter. GTK3 DING builds are not covered.

---

## KI-20

**Mode switch leaves open GTK windows on the old opacity.**

**Symptom.** Frosted to Performance rewrote `gtk.css` (windows 1.00, popups and
banners opaque) but already-running GTK apps kept Frosted's translucent fill,
so with no blur behind them the wallpaper showed through until they were closed
and reopened.

**Root cause.** GTK reads user CSS at startup; `aura-glass-apply` only printed
"restart GTK apps".

**Fix.** `aura-glass-apply --reload-gtk` toggles `gtk-theme` (Adwaita and back)
when a GTK target changed and the theme in force is ours, which makes running
GTK3/GTK4 apps re-read their CSS live. The installer's CSS step and both
adaptive transitions pass it. A bare `aura-glass-apply` stays quiet, as
`tools/check-apply-publication.py` requires.

---

## KI-21

**Tray Performance profile leaves the shell on Frosted's sheet.**

**Symptom.** Choosing Performance from the top-bar profile menu turned blur off
but panel, menus and Quick Settings stayed translucent; the app's Performance
mode looked right.

**Root cause.** The adaptive `active` and `restore` transitions installed
`shell-80-solid.css` (or removed it) and re-spliced with `aura-glass-apply
--no-shell-reload`, so the running shell never loaded the change.

**Fix.** `apply_adaptive_blur` calls `aura-glass-apply --reload-gtk`; the shell
theme reloads when the shell CSS changed. Verified live: tray Performance and
Full both show the right sheet. The original flag was added against
actor-destruction and blur-recompile thrash; none seen.

---

## KI-22

**The settings app didn't say which glass is on.**

**Symptom.** Picking Performance or Frost Glass from the top-bar menu changed
the desktop, but the settings window showed nothing. Switching mode from the
window meant "click the other tab, then Apply".

**Root cause.** The top-bar menu sets the **adaptive profile**
(`$C/adaptive-profile`, `$C/adaptive-performance/`), never `glass-mode`, and
the window read neither. Its only `Gio.FileMonitor` filtered to System-page
stamps, so a real `glass-mode` change from the CLI was missed too. The update
check also replaced `self._applied` whole, which could leave a phantom pending
"Glass mode" change.

**Fix.** `gui/aura_glass_settings.py`:
- A status group above the Glass tabs: the mode in force (with "· Performance overlay" and the reason when the worker has it on), a "Switch to X" button that runs the ordinary Apply, and an "Adaptive performance" combo that runs `aura-glass-adaptive profile` (the panel menu's command).
- The header subtitle carries the same summary on every page.
- The banners on the other tab gained "Switch now".
- Two monitors (`$C`, `$C/adaptive-performance`) refresh it live and follow an outside `glass-mode` change, with a toast instead when edits are pending.
- The update check copies only `update_available`.

Smoke-tested off-screen; needs a live check.

---

## KI-23

**Install, update and uninstall audit (2026-10-15).**

Fixed:
- **Update terminal closed on failure.** The update script ran under `set -e` inside `keep_open`, so a failed `git pull` or install exited before the status line. Now chained with `&&`. `update-available` is removed after a successful install, so the window stops offering the update it just installed.
- **Offline update check died with 128.** Under `pipefail`, a failed `git ls-remote` in `$(...)` exited before the "offline?" message. Each pipeline now ends in `|| true`. The window toasts "Could not check" on exit 1 instead of "Up to date".
- **`check-update-channel.py` read the real `CONF_DIR`.** It now points the window module at the fixture.
- **The GUI toolkit offer never ran.** `ensure_gui_toolkit` read `DISTRO_FAMILY` before `preflight` set it. It now runs `detect_distro` itself.
- **Wizard summary.** An unreadable catalogue read "Minimal"; the text summary called Hatter "Colloid".
- **`multi_monitor_detected` counted every layout ever saved in `monitors.xml`.** It now uses `monitor_count`.
- **A mode round trip lost `panel-blur-fix`.** The memo now records the choice, not Performance's forced 0.
- **Failed `daemon-reload` aborted the run.** With no user manager, it stopped an install or uninstall midway; it is now `|| true` everywhere.
- **Dry runs still wrote.** The Tiling Assistant / user-theme queue writes and `aura-glass-gdm-sync --once` ran under `--dry-run` (KI-08).
- **`install_rounded_blur` said "compiled" after a failed gcc** (KI-11, second point).
- **Uninstall leftovers.** It now removes Copyous and the rootless rounded-blur build in `~/.local`.

Left as is:
- Tiling Assistant re-enabled on every retune: deliberate, commit 19ae4fa.
- The Flatpak override and `disable-extension-version-validation`: not reverted, because both may predate the install.
- `--no-window-menu`: still parsed and unused.

---

## KI-24

**Re-runs that don't reproduce every choice.**

Fixed (memos): "Install update" (`install.sh --gui`) and Full reinstall
(`--force --gui --yes`) run no wizard, and these choices had no memo, so they
came back as defaults. Each is now remembered where it is applied, under
`remembering()`, and read in `install.sh`'s resolution block (typed flag, then
memo, then default):
- the extension pack: `extension-pack` holds the chosen UUIDs (empty = Minimal). Written by `install_extensions` only when a flag or a wizard picked the pack, so an unanswered default keeps following the release's Recommended pack,
- `--no-osd`: `osd`,
- `--no-bms-git`: `bms-source` (`ego`) was written but never read; it is now,
- `--no-rounded-blur`: `rounded-blur-choice`, written only for the typed flags, because `--no-blur` forces the variable to 0 for a run without that being a choice.

The three opt-outs only move a value down: a remembered `1` is never read over
`--no-blur`. Uninstall removes all three new memos. Verified with a fixture
`HOME`: a Minimal memo stayed Minimal across a flagless `--gui --dry-run`, a
custom list came back as two UUIDs, a typed `--all-extras` beat the memo, and
the hermetic suite passes.

**Wizard parity drift** (fixed against the GTK wizard as canonical, decided
2026-10-15). The text wizard in `install.sh` now:
- asks Frosted or Performance first in Customize. Performance runs `parse_flags --no-blur`, the lone flag the window sends, and skips the detail questions,
- offers Full Experience (default, all 8) or Minimal for the pack, like the window. Core and Custom Selection are gone from the wizard; `--recommended` and `--extensions` still reach them,
- states Complete Experience's answers (frosted, all apps, 90%, popup blur, 20px pointer) the way `Answers.best()` sends them.

Left as is: the window's Performance sends `--no-blur`, while the settings app
sends `--glass-mode performance`. Those are different front ends for different
moments (first install vs a retune) and install.sh resolves both.
Verified in a pty against a fixture `HOME`: Performance + Minimal prints
"Performance (No blur)" and 0 extensions; Frosted + Full prints 8; Complete
Experience prints 20px and all apps at 90%. The hermetic suite passes.

**Superseded 2026-11-02.** Neither wizard asks Frosted or Performance, popup blur
or "no window blur" any more: every wizard install is frosted, and Performance is
the settings app's mode switch. Adwaita left both wizards' pointer lists, the GDM
questions default to yes, and the 20px pointer became a size per display
(`recommended_cursor_size`).

---

## KI-25

**Tray Performance profile is a hand-kept subset of the Performance mode.**

**Symptom.** Choosing Performance from the top-bar menu looked worse than the
app's Glass mode switch, and Full did not always bring back exactly what
Frosted had.

**Root cause.** `apply_adaptive_blur` (`lib/steps-dconf.sh`) re-implemented a
slice of the switch instead of running it. Diffing a fixture `HOME` after
`--adaptive-blur active` against one after `--glass-mode performance` (both
from the same Frosted install) showed:
- `shell-80-solid.css` was the raw `css/` copy: not rescaled to the level, not tinted, not corner-matched to the radius preset (`apply_popup_transparency` and `apply_radius_css` never ran).
- `gtk4-transparency.css` was deleted at level 1.00, so GTK apps got plain libadwaita instead of the mode's opaque darkened ground.
- `blur-my-shell/hacks-level` stayed at 2 (a full-screen repaint every frame, the cost Performance exists to remove) and `custom-osd/alpha` stayed at Frosted's 60.
- `restore` copied the sheets back from `css/` without the rescale and radius steps, and re-read the drawer by hand.

**Fix.** The transient transition now resolves like the mode it stands in for
and runs the switch's own steps:
- `install.sh`: `--adaptive-blur active` sets `GLASS_MODE=performance` (not when styling stood down), and every transition resolves against a scratch copy of the drawers (`MODES_ROOT`, as a dry run does) so it reads the performance or remembered mode's drawer without creating or reseeding one.
- `apply_adaptive_blur`: `active` saves the keys a mode owns (`mode_owned_dconf_keys`, i.e. everything `dconf/solid.ini` sets, now including `hacks-level` and the OSD alpha) to `adaptive-performance/saved-mode-keys`, then runs `load_dconf` and `install_css`. `restore` writes them back, then runs the same two steps for the remembered mode. A `saved-bms-blur` left by an older release is still read once.
- `refresh_bms_after_dconf` returns early for an adaptive transition so a restore cannot cycle Blur My Shell on GNOME 48-50.
- `tools/check-adaptive-installer.sh` now builds a real Frosted install and asserts that `active` equals a Performance switch (sheets, `gtk.css`, every dconf row), that `restore` equals the Frosted install, that no memo or drawer moves, and that a per-component choice survives.

Not equal on purpose: the memos and drawer (an overlay is not a mode),
`adaptive-performance/*`, and the panel-blur-fix user service, which a real
Performance install disables and the overlay leaves to stand itself down.

---

## KI-26

**Notification banners sometimes arrive with no visible blur.**

**Symptom.** Some banners show their tinted ground with nothing frosted behind
it, or a faint blur that only sharpens when the pointer passes over the
banner. The next banner may be fine.

**Root cause** (code-read against GNOME 51 `messageTray.js`, not traced live).
`_showNotification()` puts the banner bin at `y = -height`, opacity 0, scale
0.9, and eases it in over 200ms. The blur surface
(`components/popup/blur_surface.js`, `update_live_surface()`) follows it from
`BEFORE_REDRAW` laters, which run before the stage relayout, so every pass
reads geometry and opacity a frame old. `notify::*` from the tween's last frame
is dropped while a transition later is armed. The patch's `was_transitioning`
re-run only fired if a pass had *succeeded* while the tween ran, and it ran
again from a later, still before layout. Which frame the tween ended on
decided whether the blur settled at the banner's final opacity and box. Two
further cases always lost it:
- `surface_fade.js` `get_banner_position_alpha()` measured the banner against
  the top bar even when the bar was hidden (fullscreen window on that monitor,
  autohiding bar): the tray then fills the monitor, the banner rests 10px from
  its top, and its blur came out at about a fifth of its opacity or zero.
- The same function compared a banner on another monitor with the bar's.

**Fix** (`patches/blur-my-shell-notifications.patch`).
- `'transitions-completed'` on the banner and each ancestor up to the overlay
  parent queues `queue_settle_update()`: one pass from an idle, after the final
  frame has been laid out and painted, not gated on the transition later.
  Replaces `was_transitioning`.
- `get_banner_position_alpha()` returns 1 when `Main.panel` is not mapped or
  the banner is on another monitor.
- With Blur My Shell's `debug` key on, the banner surface logs each change of
  outcome (hidden and why, waiting, shown with its final opacity and box) to
  the journal.

**Verify.** Rebuild Blur My Shell (the patch stamp changed, so a full
`./install.sh` rebuilds it; a retune does not), log out and in, then:

```
dconf write /org/gnome/shell/extensions/blur-my-shell/debug true
journalctl --user -f | grep 'popup blur'
for i in $(seq 10); do notify-send "test $i" "body"; sleep 7; done
```

Every banner should end on `shown: opacity 255`. A banner without blur now
leaves the reason in the journal. Turn `debug` off afterwards.

**Verified** 2026-10-20 on GNOME 51.1, two monitors: 8 of 8 banners logged a
settle pass after the tween and ended on `shown: opacity 255`, with no JS errors.
The fullscreen and hidden-bar case was not exercised.

---

## KI-27

**History cards never get rounded blur corners without gnome-rounded-blur.**

`attach_blur()` in the patched `message_stacks.js` used
`MESSAGE_CORNER_EFFECT_NAME`, which was never declared. Where the blur effect
can't round its own corners, the `ReferenceError` came straight after the blur
was added, the `catch` swallowed it, and the card kept a square blur under a
rounded card. `detach_blur()` threw the same way after removing the blur.
Latent on machines with gnome-rounded-blur (`rounded-blur-found=true`).

**Fix.** Declare it (`aura-glass-message-corner`).

---

## KI-28

**The helper never sees adaptive `active` change.**

`_initOpacityMonitor()` in the helper's `extension.js` watched
`~/.config/aura-glass` and filtered for `active`, but that file lives in
`adaptive-performance/`, and a directory monitor reports only its direct
children. Adaptive transitions therefore never refreshed the window opacity
the helper owns (scopes where Blur My Shell's application blur is off).

**Fix.** A second monitor on `adaptive-performance/`. Both watch moves, since
the worker and the installer replace files by rename. Needs a live check after
the helper reloads (next login).

---

## KI-29

**No check covers the Blur My Shell patches.**

The hook syntax-checks shell, Python and the preview driver, but nothing
applies the three `patches/blur-my-shell-*.patch` to `BMS_REF` or parses the
result, so a patch that no longer applies or references an undefined name
(KI-27) is only found on a user's desktop. **Direction:** a hermetic check that
applies the patches to a clean checkout of the pin and runs a parse plus an
undefined-name pass over the touched files.

**Fix.** `tools/check-bms-patches.sh`, in the hook. It clones from the
`$SRC_CACHE` copy (no network) and skips when there is none. Run against the
previous patch it reports KI-27's `MESSAGE_CORNER_EFFECT_NAME`.

---

## KI-30

**A gnome-shell update silently reverts the login-screen theme.**

`install_gdm` compiles the theme into the distribution's
`gnome-shell-theme.gresource` (`tweaks.sh -g`, with `#lockDialogGroup` pointing
at `/usr/share/backgrounds/aura-gdm.png`). That file belongs to the gnome-shell
package (or Yaru/Pop/Zorin's theme package), so any install or update of it puts
the stock file back. The login screen loses the theme and the wallpaper (stock
`#lockDialogGroup` is a flat `#222226`), and the sync service keeps writing
`aura-gdm.png` for a theme that no longer reads it. Seen 2026-10-21 after a
gnome-shell reinstall on CachyOS, and again 2026-12-03 after 51.1 -> 51.2: the
login screen had no wallpaper in either glass mode (the GDM path reads no mode).

**First fix (warn only).** `record_gdm_gresource` (`lib/steps-gdm.sh`) finds the
installed file by the wallpaper URL in its CSS among WhiteSur's candidate paths
and writes its checksum to the `gdm-gresource` memo, in `sha256sum` format.
`aura-glass-gdm-sync` checked it at login (and on `--once`, which every install
run calls) and, on a mismatch, warned and sent a notification asking for
`install.sh --gdm`. Uninstall removes the memo. That was not enough: the
notification was missed and the login screen stayed bare for two days.

**Fix (rebuild).** On a mismatch `aura-glass-gdm-sync` now runs
`rebuild_gdm_theme`, the same build `install_gdm` runs (`patch_gdm_theme_src`,
then `compile_gdm_theme_root` as root through `gdm_run_privileged`: `sudo -n`,
else one polkit prompt), and records the new checksum. It also watches the
gresource with `gio monitor`, so a package update during the session is rebuilt
before the next login screen, not after it. The old reason against an automatic
repair ("restoring a saved gresource after a major shell update would put CSS
built for the old shell on the new one") does not apply: nothing is restored,
the build runs against the shell installed now, and WhiteSur's pinned sources
pick the same CSS for every GNOME from 48 up. It stands down and leaves the
warning where `install.sh --gdm` should have a person: no `sassc` (WhiteSur would
install it with a full system upgrade), a shell outside the tested 48-51, no
picture, no repo, a preview run, a declined prompt or a failed build. A build that
runs but leaves no Aura Glass theme keeps the old memo, so the warning stays, and
`gdm-rebuild-tried` holds that file's checksum so neither the watcher nor the next
login retries it until the file changes. Two callers (an install run restarts the
service and runs `--once`) are serialized by `gdm-rebuild.lock`; the rebuild holds
no operation lock, like the look sync beside it, because it writes only system
files, its memo and its cache files. No pacman hook: it would be
Arch only and need a root-owned copy of the sources. `tools/check-gdm-perms.sh`
covers the rebuild and each stand-down with stubs. Limits: an update while no
session runs, or a reboot within seconds of one, gives one stock login screen
before the next login heals it; a declined polkit prompt leaves the warning until
the next login; only the `sudo -n` root path has run for real (the polkit path
has not). Not yet seen through a real package update.

---

## KI-31

**The overview sometimes keeps a stale blur after leaving a settings-app
preview.** Reported 2026-10-21: after changing a setting in the settings app,
the overview "sometimes" did not show it.

**Cause** (code-read against Blur My Shell v73). `aura-glass-preview revert`
restored the blur-my-shell subtree with `dconf reset -f` then `dconf load`.
Between the two, `pipelines` is Blur My Shell's own default, which has none of
the project's pipelines. `PipelinesManager.on_pipeline_update` emits
`pipeline-destroyed` for each, and every `Pipeline` on one of them
(`conveniences/pipeline.js`) moves itself to `pipeline_default`. The load
brings the pipelines back, but a returning id only gets `pipeline-created`,
which no `Pipeline` listens for. Whether the overview recovers then depends on
the order its own `overview/pipeline` key change and the `pipelines` change
arrive in, hence "sometimes". Blur My Shell's warnings do not reach this
machine's journal, so there is no log of it.

**Fix.** `cmd_revert` loads the snapshot in one `dconf load` (one change set,
no pipeline ever missing) and then resets only the keys the snapshot does not
have. Verified on a throwaway dconf path: changed, added and nested keys all
return to the snapshot byte for byte. `tools/check-preview.sh` passes against
the live install.

---

## KI-32

**Updating from the settings app greys out Install or stops at a git error.**
Reported 2026-10-22: users see Install disabled, or a git message about a
different HEAD or the worktree, and cannot get to the release.

**Cause.** The Updates page ran `git pull --ff-only` and, before it,
`update_blockers` refused any checkout that was not a clean branch tracking a
remote. Real checkouts are often a release tag checked out by hand (detached
HEAD), carry a hand-edited file (dirty tree), have a `main` someone committed on
(diverged), or hold a tag that was re-cut on the remote (fetch refuses to
clobber it). Each one either greyed Install out or stopped the pull.

**Fix.** `bin/aura-glass-update <tag|branch>` replaces the pull. It fetches with
`--force --tags`, stashes local edits under an `aura-glass update` message,
keeps local commits on `aura-glass-backup/<branch>-<timestamp>`, then checks
out the tag detached or resets the branch to `origin/<branch>` with tracking,
and runs `install.sh --gui`. `update_blockers` keeps only the cases with
nothing to switch: no checkout, a package, no `origin`. The Updates page now
lists every release (GitHub notes, or commit subjects as a fallback), `main`'s
unreleased commits and a history graph, each with its own Install, so any
version can be picked, including an older one. `tools/check-update-channel.py`
covers a dirty detached HEAD, a diverged `main` and a re-cut tag.

---

## KI-33

**The helper's opacity sync crashed.**

**Symptom.** The journal logs `ReferenceError: mode is not defined` from
`_updateOpacityFromConfig` (`extensions/aura-glass-blur@aura-glass.local/extension.js`)
at every enable and every Blur My Shell state change. In Performance, where
Blur My Shell's application blur is off, the window opacity that branch exists
to set was never applied.

**Root cause.** The branch compared a `mode` that nothing in the function
declared.

**Fix.** Read `glass-mode` with `readState` first. Verify: no ReferenceError in
`journalctl --user -b | grep aura-glass-blur` after the next login.

---

## KI-34

**Retunes rewrote what they did not change.**

**Symptom.** A flagless `./install.sh --settings-only -y` made 37 dconf and
gsettings writes (logged 2026-10-22 with wrapper scripts first on `PATH`), every
one to the value already there. dconf stores and announces a write whether or
not the value changed, so each one woke its listener: Blur My Shell rebuilt
pipelines and effects, User Themes reloaded the shell theme, GTK re-read icons,
cursor and fonts. That is a flicker and a GPU spike for a retune of nothing, and
the adaptive worker's transitions paid it twice.

**Root cause.** `run` executed every write, and the inline Python pipeline
writers compared the blob as text, while dconf prints a double back in full
(`0.7` as `0.69999999999999996`), so the window brightness writer rewrote the
whole `pipelines` key every run.

**Fix.** `run` skips a `dconf write` or `gsettings set` whose value is already
in place (`already_in_place`, `same_gvariant` in `lib/common.sh`: same text,
numbers equal by value, or structured values equal once GLib parses them). Dry
runs still print every write. The five pipeline writers compare doubles by
value, and `apply_wiggly_cursor` writes the cursor path only when it moved.
Verified live: a no-op retune makes 0 writes and leaves `dconf dump /`
byte-identical; a brightness change makes exactly its 2 writes.

---

## KI-35

**Frosted repaints the whole screen every frame. Kept on purpose.**

**Superseded (2026-10-27).** Blur My Shell v76 removed `hacks-level` and tracks
what is behind each blur itself, so nothing here is written any more. Kept
for the measurements.

**What it costs.** Blur My Shell's `hacks-level=2` turns clipped redraws off,
so any damage repaints the whole monitor and every blur actor on it.

**What was tried** (live, RX 7600, 3440×1440 at 180 Hz plus the laptop panel,
2026-10-22, shipped on main for a few hours as `--blur-refresh`):

- `hacks-level 0` with a stage repaint from the helper after activity. Faint
  patches showed in the blur wherever something kept moving, because Shell's
  background blur blits its whole box while only the redraw clip is fresh.
- `0` plus repainting the whole blur of each blurred window stacked over a
  damaged one, in that frame. Correct, and no cheaper than 2.

Back to back with a YouTube video and a streaming window on screen: 2 at
53–57%, 0 at 60–63%, 0 with the window repaint at 65%. Window blur itself is
the cost: off 11%, on 55%, about five points per blurred window. A blurred
window that redraws has its whole blur recomputed whatever the level.

**Decision.** Always 2 in Frosted. `pin_frosted_hacks_level` writes core.ini's
value on every frosted run, which also brings back an install that the
short-lived flag left at 0, and drops its `blur-refresh` memo. The flag is
gone; `uninstall.sh` still removes the memo.

---

## KI-36

**History cards keep the old blur after a retune.**

**Symptom.** After a blur-strength change (settings app or CLI), an adaptive
downshift or restore, or a radius preset, the notification cards already in
the date menu keep the blur they were created with: a different sigma from the
popover behind them, and a blur corner that no longer matches the painted
`border-radius`. Banners, the popover and cards that arrive later are right.
It lasts until something resets the popup component (the notification switch,
a popup pipeline change, a shell restart).

**Repro** (changes the live desktop). Have a few notifications in the list,
then `dconf write /org/gnome/shell/extensions/blur-my-shell/popup/sigma 10`,
open the date menu, and compare the cards with a fresh `notify-send`. Write
the old value back afterwards.

**Cause.** `attach_blur()` in the patched `message_stacks.js` copies
`popup.SIGMA` and `popup.NOTIFICATION_CORNER_RADIUS` into each card's effect
once. The surfaces follow those keys through `DummyPipeline` and
`surface_signals.js`; the cards had no listener, and `update_blur_all()` ran
only on a `pipeline` change.

**Fix** (`patches/blur-my-shell-notifications.patch`).
`PopupBlurMessageStacks.enable()` connects `changed::sigma` and
`changed::notification-corner-radius` on the popup settings to
`update_blur_all()`, through the shared connections the popup component
already drops on disable. Retunes write only changed keys (KI-34), so this
rebuilds the cards only when a value moved. `tools/check-bms-patches.sh` and
`tests/check-bms-patches.py` pass. Needs a live check after the rebuilt
extension loads (next login).

---

## KI-37

**A square band under the second card of a notification stack.**

**Symptom.** In the date menu, a stack of notifications from one app shows
the second card's sliver as a hard-edged dark rectangle around its rounded
bottom corners. The third sliver is clean.

**Cause.** `css/shell-30-notifications.css` gave `:second-in-stack` a
`0 2px 10px` shadow with `!important`, one class more specific than the
`box-shadow: none !important` in `shell-notification-blur.css`, so it
survived. Whenever Blur My Shell's popup component is on, `apply_stack_mask()`
in its `message_stacks.js` clips each lower card to its visible sliver, and the
clip cut the shadow at the card's box: shadow filled the space outside the
rounded corners and stopped in straight edges. `:lower-in-stack` already had
no shadow, which is why the third sliver looked right.

**Fix.** `box-shadow: none !important` on `:second-in-stack` in
`shell-30-notifications.css`, which also covers flat notifications with popup
blur on. `shell-80-solid.css` already had it. Needs a look at a live stack.

---

## KI-38

**Updates removed extensions without asking, and either lost the user's
extension settings or never got the preset's fixes.**

**Symptom.** Every install and retune disabled and uninstalled ten retired
extensions (Just Perfection, Clipboard Indicator, ddterm, Space Bar, …) with
no question, including ones the user had installed or kept using. An update
kept the user's Blur My Shell and Custom OSD settings but never received a
value fixed in `core.ini`; `--force` and "Reset theme to defaults" received it
by reloading everything. `extras.ini` was loaded over Vitals, AppIndicator,
Hot Edge and Wiggly settings the user had made before installing or before a
`--force`.

**Cause.** `disable_retired_extensions` acted on its list unconditionally.
`load_dconf` had two answers, load the whole preset or skip it, and could not
tell a value the user chose from one an old release shipped.

**Fix.** `disable_retired_extensions` asks per extension (`confirm_always`:
asked even under `--yes`, declined without a terminal, so the settings app's
Apply and the adaptive worker keep them). A "no" goes in `kept-extensions`
and is not asked again. `merge_dconf_preset` writes a preset key on an update
only when it is missing or still holds a value some release shipped, recorded
in `dconf-shipped` (seeded once from the preset's git history; without git,
only missing keys fill that first time). Mode-owned keys stay with
`sync_mode_owned_keys`. `extras.ini` is merged on every path, never loaded.
Verified with a file-backed `dconf` stub: a user-set sigma and panel switch
kept, an untouched brightness moved to the new default (`0.59999999999999998`
matched as `0.6`), a new key added, a second run wrote nothing, a dry run
wrote nothing; the hermetic suite passes. Needs a look at a real update.

---

## KI-39

**A failed gnome-rounded-blur build only warned, and the install went on.**

**Symptom.** When the library failed to build or install (missing build
dependencies declined, the patch not applying, `makepkg`/`meson` failing, or
the `sudo` install failing), the installer printed one warning in the middle of
a long run and installed the rest of the theme. The desktop came up without
the library and nothing said so again. Installs from before `7520f6d` also
wrote `popup/static-blur=true` on such a machine, so menus blurred the
wallpaper instead of what was behind them. The only way out was to re-run the
installer and make sure the build passed.

**Cause.** `install_rounded_blur` returned 0 on every failure path and ran
after the theme and extensions were already installed, so it could neither
stop the run nor stop it cleanly.

**Fix.** `install_rounded_blur` returns 1 on failure. `require_rounded_blur`
(`lib/steps-extensions.sh`) runs it first in a full install, before
`install_theme`, and on failure asks: retry (default), continue without it, or
abort, with nothing installed yet. Asked even under `--yes`. Without a terminal
it stops with a message naming `--no-rounded-blur`. The loop was exercised with
a stubbed build (no terminal stops; retry then success, continue and abort in a
pseudo-terminal); the hermetic suite passes. Needs a run on a machine where the
build fails.

---

## KI-40

**Blur renders wrong after resume from suspend or hibernate.** Reported by a
user on GNOME Shell 51.1 (CachyOS, Wayland).

**Symptom.** After a resume the blur looks wrong with unchanged settings.
`gnome-extensions disable` then `enable` on `blur-my-shell@aunetx` fixes it
until the next resume.

**Root cause.** Upstream aunetx/blur-my-shell#700 and #850: v73's native
Gaussian blur effects (`native_static_gaussian_blur`,
`native_dynamic_gaussian_blur`) kept two radius values and reused the wrong
one after resume. v76 (2026-10-18) replaced them with `dual_kawase_blur`.

**Fix.** `BMS_REF` moves to v76 (`19ce844b8ca3`). `dconf/core.ini` ships v76's
settings (`settings-version=7`, one Dual Kawase pipeline per surface, no
`corner` effects), `upgrade_bms_settings` moves existing installs onto it, and
the radius tokens became `TOKEN_BLUR_RADIUS_*` (`radius = 2 × sigma`,
upstream's own mapping). Of the five v73 patches only the subwindow one was
still needed; it was re-cut. gnome-rounded-blur and `hacks-level` were retired,
since v76 uses neither. A live toggle is not an option on GNOME ≥ 51 (it
crashes Mutter), so the reporter's resume-hook workaround was not adopted.

**Verify.** Suspend and resume twice, hibernate once where supported: the blur
stays right without touching the extension. Checked live on 2026-10-27 so far:
v76 loads, settings migrate, overview previews, notifications, the top bar on
two monitors and a blurred app's Save As dialog. The resume itself is pending.

---

## KI-41

**A window dragged in the overview sometimes snaps back instead of dropping.**
Reported on GNOME Shell 51.1: dragging to another workspace or to the other
screen "cancels the drag and won't drop it", some of the time.

**Symptom.** On release the preview flies back to where it came from and the
window stays put. There is nothing in the journal, since a drop that no target
takes isn't an error.

**Root cause.** Wiggly's magnified pointer. GNOME's `dnd.js` picks the drop
target with `get_actor_at_pos(Clutter.PickMode.ALL, x, y)` and walks up from it
looking for `_delegate.acceptDrop`. `ALL` finds actors that aren't reactive too,
which is why GNOME hides its own drag actor from pick. Wiggly's `Effect` is added
to `Main.uiGroup`, on top of everything and right under the pointer, and isn't
hidden, so a release while the pointer is magnified picks `Effect < uiGroup <
stage`. No `acceptDrop` on that chain means `_cancelDrag`. It is intermittent
because the pointer has to be magnified at that moment: a fast shake sets it off,
and it stays until the shrink ends. Upstream Wiggly has this too; our patch didn't
add it. Blur My Shell isn't involved: the bug reproduces without it loaded.

**Evidence.** A private headless shell with two virtual monitors (`dbus-run-session`,
isolated `HOME` and XDG directories), a virtual pointer and a real preview drag,
calling the `move()` and `magnify()` Wiggly's timer calls. Installed Wiggly: drops
with no magnify landed; 3 of 3 with it magnified cancelled, pick
`StIcon`/`ClutterActor < Effect < uiGroup < stage`, signals
`begin,cancelled,end`. With `Shell.util_set_hidden_from_pick` on the actor: 3 of 3
landed. Built from the changed patch, with Blur My Shell, the helper and Tiling
Assistant loaded: 8 of 8 landed, 4 of them magnified. Wiggly's own shake detection
also fired during a drag in that shell. That a hand's shake is what the reporter
hit has not been confirmed.

**Fix.** `patches/wiggly-follow-cursor.patch` hides the `Effect` from pick in its
constructor. Picks for drag hover and for app icons dropped in the overview take
the same path, so they stop finding it too. An install with the older patch takes
neither direction of the new one, so `patch_wiggly_extension` fetches Wiggly again
and patches it fresh on the next full run, not on a retune. Needs a re-login.

**Still cancels, by design.** GNOME's own rules: Esc, a drop on the workspace and
monitor the window is already on, and a drop on anything with no target, such as
the top bar. GNOME asks for the `no-drop` pointer over those. Near misses of a
workspace are [KI-42](#ki-42).

**Verify.** In the overview, drag a window to the other screen, shake until the
pointer grows and let go while it is still big: the window lands. Do the same onto
a workspace thumbnail.

---

## KI-42

**A window dragged to another workspace or screen landed only if let go in exactly
the right strip.** Reported on GNOME Shell 51.1, on the primary monitor: from
workspace 2 to workspace 1, without scrolling, the window drops only sometimes.

**Symptom.** The same gesture lands, snaps back, or makes a new workspace, depending
on a few pixels. Nothing in the journal.

**Root cause.** GNOME's hit areas, not a fault in the theme, which leaves the
thumbnails' sizes alone. Measured at 1920x1080 with the real theme, from workspace 2,
in a private headless shell with a virtual pointer and real preview drags:

| Let go at | Before | Why |
|---|---|---|
| Outer 10px each side of an 81x44 thumbnail | **New workspace** | `WORKSPACE_CUT_SIZE`: a quarter of the thumbnail means "insert here" |
| Just above, below or left of the thumbnail row | Cancelled | No target there |
| Gap between the neighbour's strip and the active workspace (x 155 to 222) | Cancelled | `WorkspacesView` has no target |
| Top and bottom margin of another screen's overview | Cancelled | `SecondaryMonitorDisplay` has no target |
| Middle of a thumbnail, the neighbour's strip | Landed, also with no pause before release | |

So timing is not the cause. Stale hover state (`_dropWorkspace` is set from an idle)
did not show up across 10 releases with no pause.

**Fix.** Aura Glass Helper, `_hookDropTargets`, because GNOME is the owner of these
areas and the helper already extends overview drags. `THUMBNAIL_NEW_WORKSPACE_PX`
narrows the cut from 10px to 4px, so 90% of a thumbnail means that workspace. A
window-only delegate on the overview's controls takes the near misses: the nearest
thumbnail within `THUMBNAIL_DROP_SLACK_PX`, else the neighbour on that side of the
active workspace. `_delegateOtherScreens` does the same for another screen's margin.
DND walks up to these only after every target below has refused, so a drop on the
workspace it is already on, the middle of the active workspace and the top bar still
cancel, as the sweep confirmed. App icons keep GNOME's answer.

**Limits.** It leans on GNOME's private names (`_getPlaceholderTarget`,
`_withinWorkspace`, `_thumbnailsBox`, `_workspacesDisplay`, `_workspacesViews`) and
was run on 51 only, not 48 to 50. For the other screen's margins the sweep saw no
cancel but did not log the window's monitor.

**Verify.** Needs the helper copied and a re-login. From workspace 2 on the primary,
drag a window to workspace 1 and let go on the thumbnail's edge, just under the
thumbnail row, and in the gap beside the left strip: each lands on workspace 1. The
small slot between two thumbnails still makes a new workspace.

---

## KI-43

**GNOME Shell's VRAM climbed with every overview open, and dropped Blur My Shell
buffers stayed resident.** Measured 2026-11-12 on GNOME Shell 51, a 3440x1440
monitor beside a 2560x1600 one at 1.67, all-apps blur, `--smooth-animations`.

**Symptom.** After 3.5 h GNOME Shell held 4.85 GB of the card's 8 GB
(`drm-resident-vram` in its `/proc/<pid>/fdinfo`). Opening and closing the
overview 8 times (`OverviewActive` over D-Bus, 1.5 s apart) ran it up 250-500 MB
a toggle, as high as 6.45 GB, falling back to 5.07 GB every third toggle or so,
and settling 220 MB above where it started.

**Root cause.** Two, both in Blur My Shell's buffers, none in the theme's CSS or
the helper (its signals, timers, covers and clones are all released). (1) A Cogl
texture frees its VRAM only when GJS finalizes the small JS object that wraps it,
and GJS collects on JS heap growth, which those wrappers barely cause, so every
dropped capture, kawase chain and shader target stayed resident until some
unrelated collection: the sawtooth. (2) Each overview preview keeps a clone
capture (kept at its largest size with full-size buffers, since a preview
outgrows its first size as it zooms), and upstream drops a stale one only when
a clone is painted again, so the last overview's captures stayed referenced
until the next one: the 220 MB.

**Fix.** `patches/blur-my-shell-full-size-buffers.patch` (applied whether the key
is on or not): every release adds its size to `released_textures`
(`texture_region.js`), which runs one `System.gc()` at low priority 3 s after the
last release once 64 MiB are waiting; the capture effect prunes stale clone
captures on a timer (`scheduleClonePrune`) instead of on the next clone paint.
Patch checks pass (`check-bms-patches.sh`, `tests/check-bms-patches.py`). An
install picks it up on the next full run (the patch stamp changed), not a retune.

**Verify.** Needs a re-login. Toggle the overview 8 times as above: VRAM should
come back to its idle level within about 4 s of each close instead of climbing.

---

## KI-44

**Wiggly kept its settings handlers across lock and unlock** (fixed, uncommitted)

**Symptom.** None visible day to day. Wiggly declares no `unlock-dialog` session
mode, so GNOME Shell disables it at every lock and enables it again on unlock.
Each cycle left 13 `changed::` handlers on the old GSettings, and a Wiggly key
changed while locked threw on the destroyed effect.

**Root cause.** Upstream `initSettings` in `extension.js` connects one handler
per key and drops the IDs; `disable()` only nulls `this._settings`.

**Fix.** `patches/wiggly-follow-cursor.patch`: `initSettings` returns the IDs,
`enable()` keeps them, `disable()` disconnects them. The rest of the audit found
no leak: timers, the tracker signal, the scanout hold and cursor inhibit are
balanced, `_named` is capped at 16 sprites, and the per-theme picture and loop
contents are dropped on a theme change. A full run reapplies the patch (it no
longer reverse-applies), not a retune.

**Verify.** Needs a re-login. Lock and unlock, then change a Wiggly key: no
`TypeError` from `wiggly@mojarch` in `journalctl --user -b`.

## KI-45

**First open of quick settings or the date menu after login stuttered** (fixed)

**Symptom.** The first open of either menu after a login dropped frames, and
every later open was smooth.

**Root cause.** The shell's own code ran cold, not painting: frames painted in
1-13 ms. Probed on GNOME 51 (2026-11-12, 144 Hz, two monitors), `menu.open()`
took about 60 ms the first time, 25-37 ms the second and 4-6 ms from the third
on. Nearly all of it was in showing the menu's actor, and a few frames of the
open animation stalled 40-87 ms.

**Fix.** Aura Glass Helper (`_scheduleWarmPopups`, `_warmPopups`, `_warmNext`):
1 s after `startup-complete`, once per shell, it opens each menu for real twice
and closes it a few frames later. The menu is held at opacity 1 so it is never
seen, its button's highlight is removed, and clicks and keys on it are muted.
It runs in the overview too, because the session starts there and the menus
open from it. It waits while another menu or a dialog is up. The date menu is
skipped while notifications are waiting, because mapping its message list marks
them read. Two things failed first:
- Showing the box alone left most of the cost in place.
- A start 4 s after login, which also waited for the overview to close, ran
  after the user's first opens.

**Verify.** Needs a re-login. Probed live (2026-11-12) at the first open after
login:

| Menu | Before | After |
|---|---|---|
| Date menu | 62 ms | 6.7 ms |
| Quick settings | 60 ms | 29 ms |

The user confirmed both opened smooth.

---

## KI-46

**Pooled Blur My Shell effects kept their full-size buffers** (fixed;
[issue 22](https://github.com/DevWebeloper/aura-glass/issues/22))

**Symptom.** With `full-size-buffers` on, GNOME Shell's VRAM climbed after KI-43.
Reported on GNOME 51.1 with three monitors (largest view 5120x3840), app blur
`all`: one lock and unlock kept about 1.3 GB, and a long session reached
9-10 GB of a 12 GB card. Only disabling and re-enabling Blur My Shell gave it
back (4.37 GB to 1.60 GB). A `System.gc()` freed nothing, so the buffers were
still referenced.

**Root cause.** Two, both in `patches/blur-my-shell-full-size-buffers.patch`.
(1) With the key on, the patch made `DualKawaseBlurEffect.vfunc_set_actor(null)`
only mark the chain stale (`dropTargets`), and `SurfaceShaderEffect` kept its
target, so the next actor could reuse them. But a detached effect goes into
`EffectsManager`'s pool, which never shrinks (only `destroy_all` empties it).
Every effect ever pooled kept its chain, so VRAM sat at the high-water mark of
blurred actors alive at once. A lock is a burst (the session's effects pooled,
the lock screen's created), and so is each window closed under app blur.
6667293 made each chain smaller, not fewer. (2) `disable()` cancelled the
pending `released_textures` collection, so what the teardown dropped stayed
resident until some unrelated collection.

**Fix.** Same patch. `vfunc_set_actor(null)` releases the kawase chain and the
shader target whether the key is on or not. The fade case (a hidden actor at
opacity 0, `updateRelease`) still keeps them, and the next actor starts from
its own size anyway. `disable()` calls `flush_released_textures()`, which
replaces the cancel with one `System.gc()` at low-priority idle, after teardown
has dropped its references. Patch checks pass (`check-bms-patches.sh`,
`tests/check-bms-patches.py`). An install picks it up on the next full run (the
patch stamp changed), not a retune.

**Verify.** Needs a full run and a re-login. Note GNOME Shell's VRAM
(`nvidia-smi` or `drm-resident-vram`), lock and unlock a few times, and open and
close some blurred windows: it should come back near idle instead of
climbing. Disabling Blur My Shell should drop it within a second, not only
after re-enabling.

---

## KI-47

**Blur behind the date menu and quick-toggle menu stuck out past their corners**
(fixed; found 2026-11-18)

**Symptom.** Over a bright wallpaper the calendar's top-right corner showed a
lighter rounded edge outside the painted menu. The quick-toggle menu (the
Wi-Fi/Bluetooth device list) did the same. It followed the preset: 17 on
"small", 24 on medium, 33 shipped.

**Root cause.** Blur My Shell #1164 (2026-10-28, in our pin since 2026-11-06
and in v78) split both surfaces out of `quick-settings-corner-radius` into
`calendar-corner-radius` (`datemenu-popover`, schema default 30) and
`submenu-corner-radius` (`quick-toggle-menu`, default 24), and its settings
migration does not copy the old value into them. Nothing here wrote either
key, so the blur stayed at 30 and 24 while `css/shell-20-popup-menus.css`
paints both at `TOKEN_RADIUS_QUICK_SETTINGS`.

**Fix.** `apply_radius_dconf` (`lib/steps-dconf.sh`) writes both keys at
`TOKEN_RADIUS_QUICK_SETTINGS`, `dconf/core.ini` ships them at 33, and
`tools/token_manifest.py` makes `check-tokens.sh` hold them equal to the token.
Setting both keys to the Quick Settings value in live dconf was the check.

Guarded by check-bms-patches.sh's radius-key step.

**Verify.** Needs a full run or a retune. Open the calendar and a quick-toggle
menu over a bright wallpaper on each radius preset: no blur outside the corners.

## KI-48

**Blur corners did not match the painted corners on the switchers, resize popup,
GTK app menus and input-method popup** (fixed; 2026-11-18)

**Symptom.** Over a bright wallpaper the blur behind each of these surfaces
showed a different corner from the one painted on top.

**Root cause.** Per surface: the window and workspace switchers are rounded by
`osd-corner-radius` since BMS v76, but it was written at `TOKEN_RADIUS_OSD`
(12) while `css/shell-50-dialogs.css` paints them with the dialog rule (20).
`.resize-popup` is painted by that same rule, and nothing wrote
`resize-popup-corner-radius`. GTK app popup menus, which BMS blurs, are painted
by `css/gtk4-70-surfaces.css` `popover > contents` at 18px, and
`applications/menu-corner-radius` was left at its default. The input-method
popup is painted by the adopted theme at 14px (`.candidate-popup-content`), and
`candidate-corner-radius` was left at its default.

**Fix.** `apply_radius_dconf` writes `osd-corner-radius` and
`resize-popup-corner-radius` from `TOKEN_RADIUS_DIALOG`, and the other two as
constants (14, 18); `dconf/core.ini` ships all four; `tools/token_manifest.py`
holds the first two to the dialog token. `check-bms-patches.sh` pins the
constants (PINNED) against `core.ini` and the GTK css rule. `TOKEN_RADIUS_OSD`
is now unconsumed. Found by check-bms-patches.sh's radius-key step.

**Verify.** Checked live on two machines. Open the window switcher, resize a
window, a GTK app's context menu and an input-method popup over a bright
wallpaper: no blur outside the corners.

## KI-49

**`--reset` forgot only some choices, and three settings stayed live at their
old value** (fixed; 2026-12-04)

**Symptom.** After `./install.sh --reset`, blur strengths and brightnesses, the
popup and maximized opacities, the top bar height and the OSD colours came back
as the user had set them, in the run and in the wizard's pre-filled answers.
Grain, the window button layout and the cursor size did not go back to their
defaults even when nothing remembered them any more.

**Root cause.** Two parts. (1) `RESET_MEMOS` (`lib/steps-migrate.sh`) listed only part
of the memos a run remembers. It missed
`blur-brightness`, `{window,popup,lockscreen,maximized}-blur-strength`,
`{window,popup,lockscreen,maximized}-blur-brightness`, `popup-opacity`,
`maximized-opacity`, `maximized-panel-brightness`, `panel-height`,
`osd-opacity`, `osd-tint`, `system-icons` and `window-menu`, so a reset left
them in `$C`. (2) `apply_grain`, `apply_window_buttons` and `apply_cursor_size`
return early when their memo is absent, because the key they set is shared
with GNOME's own settings and a run that never chose it must not touch it.
That is right for a never-chosen install and wrong right after a reset: the
memo was gone, so nothing said the old value was ours to put back.

**Fix.** The 17 memos are in `RESET_MEMOS`. `tray-icon-size` and
`accent-from-wallpaper` stay out on purpose (comment above the list): the
first is what the display's density last wrote, the second records an
extension switch a reset does not touch. `reset_remembered_choices` appends
each memo it moves to `CLEARED_MEMOS`, and `memo_cleared`
(`lib/steps-dconf.sh`) lets the three functions tell "never chosen" from
"just cleared": grain is set to `0`, `button-layout` and `cursor-size` are
reset (and the GTK `settings.ini` cursor size rewritten). Since 2026-12-04 the
first two go back to the value from before the choice instead, when there is a
record of it (`$C/backups/<name>.before`): the default wiped a hand-set button
layout and the 0.1 grain of Blur My Shell's liquid and vapor pipelines. `CLEARED_MEMOS` is
empty on every other run, so a flagless run on an install that never chose
them still touches nothing. `--load-look` removes memos the same way and
fills the same list (ARCHITECTURE §14).

**Verify.** On a fixture install that has chosen each of them, `--reset` leaves
none of the 17 in `$C` and lands grain, button layout and cursor size on their
defaults. A flagless run on an install that never chose them changes nothing.
Not yet checked on a live desktop.

---

## KI-50

**A retune that changed the login screen's look restarted every extension, and
could take the session down** (fixed; 2026-12-04)

**Symptom.** With the login screen set up, changing the accent, icons, cursor or
font reloaded every extension one or more times within seconds: panel blur
flashed, the clipboard extension started again. The maintainer's desktop froze
for good at 15:49:30 on 2026-12-04, 14 s after the third such reload. That
freeze left no core dump or kernel message, so it is not proven to be this bug.

**Root cause.** Two parts, both in `lib/steps-gdm.sh`. (1) `gdm_look_apply_root`
ran `dconf update` to rebuild `/etc/dconf/db/gdm`. That command rebuilds every
database in `/etc/dconf/db` and emits `WritabilityNotify "/"` for each one. Where
the user profile names a system database (`system-db:local`, as on CachyOS),
every running program then re-reads all its settings, and
`extensionSystem.js` answers `writable-changed` on `enabled-extensions` and on
`disabled-extensions` by disabling and enabling all extensions, once for each
key. (2) `sync_gdm_look_if_installed` restarted `aura-glass-gdm-sync.service` and
ran `--once` before it synced the look itself. Both compare the `gdm-look` memo
when they start, found the old one, and copied the same icon packs and font at
the same time: each removed the other's `.aura-glass-tmp` directory ("mv: cannot
stat"), and two `dconf update` runs landed in the same 2 ms.

**Reproduction.** A headless GNOME Shell 51.2 with its own `HOME`, session bus,
system bus and the maintainer's extensions, going through accent changes,
`--undo-look` and `--load-look`. 40 runs without the broadcast: no extension
restart, slowest ping 11 ms. The same runs with the broadcast `dconf update`
sends: every extension restarted each time, and the shell aborted during the
second run in `g_time_zone_ref` (a `GnomeWallClock` used after it was freed,
inside a settings-changed handler). That bug is upstream. This project only has
to stop causing the broadcast.

**Fix.** `compile_gdm_dconf` runs `dconf compile` on the login screen's database
alone. The file is byte-identical to what `dconf update` writes, and no signal is
sent. The greeter reads it when it starts. The look is now synced before the unit
restarts, so the other two find a matching memo. `tools/check-gdm-perms.sh`
checks both.

**Verify.** Change the accent on an install with `--gdm`. `journalctl -b
_COMM=sudo` shows `dconf compile` once and no `dconf update`, and no extension
logs a restart.
Checked on the maintainer's desktop on 2026-12-04 (GNOME Shell
51.2): an accent change, `--undo-look` twice and `--load-look` gave four `dconf
compile` runs, no `WritabilityNotify` and a slowest shell ping of 14 ms. Only the
Helper reloaded, once, because its installed copy differed from the repo's.

---

## KI-51

**Tiling Assistant aborts GNOME Shell when a monitor goes away** (fixed;
2026-12-07)

**Symptom.** Unplugging a monitor, turning one off (DPMS) or changing the
layout while a window is being dragged, resized or tiled killed gnome-shell with
SIGABRT, taking the whole session down. Tiling Assistant 56 is the newest
release; upstream has it open as issues #416 and #440 (ubuntu/Tiling-Assistant).

**Root cause.** Tiling Assistant keeps a monitor index (`this._monitorNr` in the
move handler, `window.get_monitor()` read after the grab) and passes it to
`Meta.Window.get_work_area_for_monitor()`. For an index Mutter no longer has,
that call is a fatal `g_assert`, not a warning. Five calls in v56 take a window:
`moveHandler.js:543` and `:798`, `resizeHandler.js:311`,
`tilingWindowManager.js:192` and `:1472`. The calls on a
`Meta.Workspace` (`activeWs.get_work_area_for_monitor`) are not covered.

**Fix.** `patches/tiling-assistant-monitor-guard.patch` adds `Util.safeWorkArea()`
to `utility.js` and routes four of the window calls through it. An index outside
`0..global.display.get_n_monitors()` falls back to the window's own monitor, and
returns null if that is gone too; each caller then returns without doing its
operation (the resize handler also clears its two maps). `tile()` checks the
index itself and drops the tile instead of falling back, because the same stale
index also reaches `move_to_monitor` and the gap maths. The count is Mutter's
own: `Main.layoutManager.monitors` can lag behind it. `patch_tiling_assistant_extension`
applies it to the EGO download in the way `patch_wiggly_extension` does, so an
upstream change skips it with a warning.

**Verify.** Drag, tile and resize a window while unplugging a monitor or
turning it off: `coredumpctl list gnome-shell` shows no new SIGABRT. Checked
off the desktop only: the patch applies to a fresh v56 download, reverses
cleanly, and every changed file passes `node --check`.

---

## KI-53

**A maximized window picked in the Tiling Popup stays maximized** (fixed;
2026-12-10)

**Symptom.** Tile window A to one half; Tiling Assistant's Tiling Popup asks
which window fills the other half. Picking a window B that is maximized raises
and focuses B but leaves it maximized (full width). A floating B works. Seen on
GNOME Shell 51.2, Wayland, Tiling Assistant 56. Tiling a maximized window to a
half with a Tiling Assistant keybinding goes through the same code.

**Root cause.** The popup calls `TilingWindowManager.tile()` like every other
path. `tile()` (`tilingWindowManager.js:165-170` in v56) unmaximizes B, then
`move_frame` + `move_resize_frame` to the half, then, because a half spans the
whole work-area height, `set_maximize_flags(VERTICAL)` (`:273-282`). The
client has not answered the unmaximize yet, so B's frame is still the
maximized one, and on Mutter 51 the one-way maximize puts the horizontal
geometry back to that frame: the half-width request is lost and B ends at
`0,y 1920x1048` with only the vertical flag. Bisected in a headless gnome-shell
51.2 with a GTK4 window, calling the same Mutter methods one by one: without
the flag call the half lands, and so it does when the unmaximize is given
300 ms to land first. A floating window (its resize just as unanswered, but no
unmaximize pending) and a quarter tile (no flag) were never affected;
animations on or off make no difference. Not the Aura Glass Helper (it only
reads maximize state). `unmaximize()` itself works: the flags clear at once,
the frame follows when the client answers.

**Fix.** `patches/tiling-assistant-unmaximize-tile.patch` re-sends the same
`move_resize_frame(true, x, y, width, height)` right after the vertical or
horizontal flag, only when the window was maximized. Headless, the maximized
window then lands at `960,32 960x1048` with the vertical flag, with and without
the tile animation; left half, top half (the horizontal branch) and a
right-to-left re-tile land too. `patch_tiling_assistant_extension` now checks and applies
each Tiling Assistant patch on its own (monitor-guard first), so an install
that already has monitor-guard gets just the new one.

**Verify.** Maximize B, tile A to a half, pick B in the Tiling Popup: B fills
the other half. Also with a keybinding (Super+Left/Right on a maximized
window). Checked headless (51.2, GTK4 client): the patch applies to a
fresh v56 tree and on top of monitor-guard, reverses cleanly, and the
patched file passes `node --check`. Confirmed live on the main PC
(2026-12-10): the picked maximized window fills the free half.

## KI-54

**The right password leaves GNOME on the lock screen while game mode runs**
([#30](https://github.com/DevWebeloper/aura-glass/issues/30)).

**Symptom.** Switch to game mode with **Keep GNOME Open**, let GNOME lock
beside the game, switch back and type the password: it is accepted, and the
lock screen stays.

**Root cause.** *Code-read, and GDM's choice of session shown on a fixture; not
reproduced on a live desktop.* `gamemode/files/lib/launcher` exported
`XDG_SESSION_TYPE=x11` for the apps inside gamescope, and gamescope got it too.
libseat's logind backend passes that value to logind (`SetType`), so the game's
tty login turned into a graphical session. GNOME Shell runs under the user
manager, where GDM cannot map its process to a session, so
`gdm_find_display_session` guesses among the user's graphical sessions. GDM 50.0,
51.0 and 51.2 take the newest, which is the game, and unlock that one. The
shell waits for `Unlock` on its own session. GDM 48.0 and 49.0 take the oldest,
which is normally GNOME.

**Fix.** gamescope is started without `XDG_SESSION_TYPE`, so the game session
keeps the type `tty` and GNOME is the only graphical one. gamescope sets `x11`
for Steam itself, and the launcher's other children still get it. The add-on's
root files have to be installed again for this to reach a machine.

**Verify.** With game mode running, `loginctl show-session <id> -p Type` for
the session in `$XDG_RUNTIME_DIR/game-mode-keep-apps/game-session` says `tty`
(it said `x11`). Go to GNOME, lock it, go to the game and back, type the
password: the desktop opens. `gm-extra/flow.sh` checks that gamescope gets no
`XDG_SESSION_TYPE`.

## KI-55

**View + Menu on GNOME never opened the popup while game mode ran**
([#30](https://github.com/DevWebeloper/aura-glass/issues/30)).

**Symptom.** On GNOME with the game still running, holding View + Menu for 1
second went straight to the game, so the controller could not reach **End Game
Mode**.

**Root cause.** `act()` in `gamemode/combo.py` swapped both ways while game mode
ran and asked the Helper only when it did not. That was the design; the popup's
"Game Mode Is Running" form was reachable from the Quick Settings button only.

**Fix.** A pad hold on GNOME asks the Helper (`AskGameMode`) first. When the
Helper can't open the popup (lock screen, full-screen window, Helper off) the
swap goes straight to the game as before, so the pad can always get back. From
the game to GNOME stays direct, and so does `combo.py --swap` (Steam's "Switch
to Desktop").

**Verify.** On GNOME with game mode running, hold View + Menu for 1 second:
"Game Mode Is Running" opens, and each of its buttons works. In the game the
same hold shows GNOME. `gamemode/tests/test_combo.py` covers every case.

---

## Phase 3 fixes (2026-10-20, `07689ba`)

- **KI-09** — `bin/aura-glass-adaptive` and `bin/aura-glass-panel-blur` now prefer the checkout's `tools/` worker when run from a checkout's `bin/`, like `aura-glass-operation`. The copies in `~/.local/bin` have no `tools/` beside them, so the services keep the installed worker. `AURA_GLASS_ADAPTIVE_WORKER` still wins.
- **KI-10** — `ICON_PACK_FAMILIES` knows `Aura-Glass-Moga`. Its nine accent variants are one row (`SINGLE_ROW_FAMILIES`), in use when any variant is, because the accent switch moves between them.
- **KI-11** — On GNOME ≥ 51, `refresh_bms_after_dconf` says it skipped the reload instead of "refreshed". `install.sh` asks for `sudo -v` for rounded blur only when `rounded_blur_needs_root` (library not already loadable, no AUR helper, meson present).
- **KI-13** — `PKGBUILD`: `license=('MIT')` plus the license file, `install=` now references `aura-glass.install` (its hooks never ran), the desktop entry is generated with the app id and the icon comes from `gui/icons/`, and `pkgver` matches the `v0.3.x` tags. The removal hint moved to `pre_remove`, while `/usr/share/aura-glass/uninstall.sh` still exists. `package()` was run against the checkout into a temp `pkgdir`. The package copy is root-owned and not a git checkout, so `package()` now writes `.packaged` (name, `pkgver`, URL): `aura-glass-update-check` compares the `.g<sha>` in `pkgver` with `main` on that URL, and the Updates page names the package and points at the package manager instead of offering a pull. Three cases in `check-update-check.sh`.
- **KI-14** — `check-apply-lifecycle.py`, `check-overview-blur.sh` and `check-moga-cursors.sh` are in the hook. The Moga check's dry run uses a fixture `HOME`, so it's hermetic now.
- **KI-17** — The settings app runs `aura-glass-adaptive refresh` through the same `~/.local/bin` then checkout lookup as the profile combo, not `PATH`. `.claude/` is ignored here (global excludes). The remote `wip` and `zz-experiment` tags are deleted, and `--plan-json` drives the Apply popover's first row.
- **KI-23 leftover** — `--no-window-menu` works: `install_aura_ext` remembers it as `window-menu`, `install.sh` reads the memo back, the helper reads it live through its config monitor and adds or drops "Blur This App" without a reload, and uninstall removes the memo.


## Contributor and issue fixes (2026-10-20)

- **Blur My Shell lifecycle (PR #17)** — list and scope edits recheck tracked windows instead of rebuilding every pipeline. Full rebuilds untrack first, sticky windows are tracked once, window-state and static X11 `child-added` handlers belong to tracking and go on disable, `disable` cancels a pending blur-type `enable`, and the focused window keeps dynamic opacity across a rebuild. The allow list applies at once in all-apps mode, and the popup switch retargets live surfaces while notifications hold the component. Regenerated the subwindows and notifications patches against `BMS_REF`. Offline tests in `tests/` (`BMS_TEST_SOURCE` for the patched-source ones). Verified live (2026-10-20, fresh login on GNOME 51.1): no Blur My Shell errors in the journal; 20 blacklist and 10 allow-list edits, four scope flips and popup and notification toggles logged nothing, left `gnome-shell` RSS flat across the list edits and cost no more CPU than the shell's idle load; `tools/preview.sh` rendered window, quick-settings and notification blur with the new build.
- **Packages page placeholder (PR #17)** — an empty system group's placeholder row has no `_owner`, and `_own_next_pack` raised on it. It now skips rows without one, as `_size_next_pack` already did for `_sized`.
- **Service workers (PR #15)** — `aura-glass-panel-blur` checks the operation lock without blocking before it rebuilds, so a theme operation in flight defers the rebuild instead of a 30 s wait, a `RuntimeError` and a systemd restart loop. The adaptive worker takes `~/.cache/aura-glass/adaptive-worker.lock` and logs a failed sample instead of exiting. `aura-glass-gdm-sync` kills its monitor subshells on exit and drains event bursts before one sync. Verified live (2026-10-20): with the operation lock held 40 s the panel worker rebuilt one second after release with no restart, a second adaptive worker exited at once, a transition under a held lock logged `sample error` and applied after release, and four wallpaper-key changes 0.2 s apart produced one GDM wallpaper write. The PR's skip of the installer's post-apply `refresh` while the service runs was left out, because it would delay the downshift after a full apply.
- **`--no-blur` (PR #16, not merged)** — the PR made bare `--no-blur` stay frosted. That reverses the recorded decision (`--no-blur` ⇒ performance, ARCHITECTURE §resolution) that `check-glass-modes.sh` on `main` asserts.
- **SassC deprecated (#9)** — `missing_cmds` accepts Dart Sass's `sass` for `sassc`, and `install_theme` gives the pinned theme installer a `sassc` shim forwarding to `sass --no-source-map`. The Tahoe targets compiled both ways differ only in whitespace and in three status colours written as `rgb()`, none of them an accent blue that `aura-glass-apply` rewrites by hex. Verified live (2026-10-20): the pinned theme installer built `gtk-4.0/gtk.css` in a fixture `HOME` with `sassc` off `PATH`. `sassc` is still the package offered, since every supported family ships it.
- **Copyous clipboard entries missing** — Copyous 2.1.2 (and upstream main) calls `entry.connectObject('notify::content', …)` in `TextItem` with no tracking object, so the shell logs `No object to track signals` and that entry is never built. `patch_copyous_extension` now passes `this`, the object its `destroy()` already disconnects. Checked apart from the old GLSLEffect marker, which 2.1.2 no longer has, so that older edit is now a no-op apart from `shell-version`. Verified live (2026-10-21, after a reboot): Copyous loaded its history with no `No object to track signals` errors in the journal.
- **No visible focus in modal dialogs, log out dialog focused on Cancel** — the upstream theme sets `box-shadow: none` on `.modal-dialog-button:focus` and fills `:last-child` with the accent whatever has focus, so Tab changed nothing on screen and the accent on Log Out read as selected while Enter pressed Cancel, the first button stock `Dialog.addButton` focuses when none is `default`. `css/shell-50-dialogs.css` now keeps dialog buttons on the white lift ladder in every state, with `:focus` and `:default` at 0.30 and no accent. The rules are `!important` because a first attempt, an inset ring, lost to upstream's equal-specificity `:focus` rule without it. Aura Glass Helper (`_hookEndSessionDialog`) starts focus on Log Out in the log out dialog only; power off and restart keep Cancel. The Helper change needs a re-login to load.
- **Copyous Super+V dialog opaque** — Blur My Shell already blurred behind it (its `.clipboard-dialog` box is a `.modal-dialog`), but Copyous paints that box an opaque `#36363a` from a stylesheet it loads itself, and St ranks every extension-loaded sheet above the shell theme whatever the specificity or `!important` (`get_origin` in `st-theme.c`), so no rule in `gnome-shell.css` could reach it. `.modal-dialog.clipboard-dialog` now sits in the dialog lists of `shell-50-dialogs`, `shell-popup-blur` and `shell-80-solid`; `aura-glass-apply` copies those rules, tinted and radius-rewritten, into `$CONF_DIR/extension-overrides.css`, and Aura Glass Helper loads that as an extension sheet, where the second class outranks Copyous's one. Copyous's own Custom theme was tried first and frosted it, but its template fixes the corner at 18px against the blur's `dialog-corner-radius`. The Helper change needs a re-login to load.
- **GDM login wallpaper spanned across monitors** — the greeter builds no per-monitor backgrounds (`layout.js` `_updateBackgrounds` returns early when `sessionMode.isGreeter`), so the GDM theme's `#lockDialogGroup` `background-image` with `background-size: cover` stretched one image over the whole stage. Both generators (`generate_gdm_wallpaper` in `lib/steps-gdm.sh` and `bin/aura-glass-gdm-sync`) now lay the image out like the stage: one zoomed copy per logical monitor from Mutter's `GetCurrentState`, on a canvas the size of the stage's bounding box (capped at 3840 px wide), so `cover` maps it back 1:1. One monitor keeps the old single image. The sync service also rebuilds it on `MonitorsChanged`. Relies on GDM getting the user's layout (`sync_monitors`). The unlock screen in the session was never affected: Blur My Shell's lockscreen pipeline draws per monitor. Generated image checked on the two-monitor dev machine (2026-10-21); needs a look at the login screen.
- **GDM login wallpaper cropped after booting on fewer monitors** — the spanned picture above is laid out for the layout the session last had, but the login screen comes up on whatever is plugged in at boot. Powered off on laptop + external monitor, booted with the external gone (or lid shut on the external-only layout), GDM `cover`-scaled the two-monitor canvas onto one screen: a cropped slice with the seam and the grey gap fill in it. `aura-glass-gdm-sync` now also writes one picture per configuration in `~/.config/monitors.xml` into `/usr/share/backgrounds/aura-gdm.d/` (owned by the desktop user), named by every connector the configuration names (`DP-1+eDP-1.png`), plus `single.png`. `aura-glass-gdm-layout`, run as `nobody` by the system unit `aura-glass-gdm-layout.service` before the display manager, reads the connected outputs from `/sys/class/drm` (kernel `HDMI-A-n` mapped to Mutter's `HDMI-n`, the built-in panel dropped when the lid is shut and another output remains) and copies the matching picture over the login wallpaper: one output always gets `single.png`, an unknown set leaves the session's last picture. It waits at most 5 s for outputs and never fails the boot. Installed by `install_gdm` (needs `./install.sh --gdm` once), removed by `uninstall_gdm`. Limits: layouts are told apart by connector only, so two saved layouts on the same ports (a different monitor on DP-1) share a file; a hotplug while the login screen is up is not followed. Checked with fixtures (real `monitors.xml`, fake sysfs: both outputs, eDP only, lid shut with DP) and a simulated `cover` crop on the 1536×960 eDP stage (2026-11-17); not yet seen at a real boot.
- **Login loading screen switched to the one-monitor wallpaper** — on laptop + external monitor, the login screen was right but the loading screen after the password (the login veil) changed mid-fade to one picture stretched over both monitors, and the next login screen of that boot showed it too. The first `aura-glass-gdm-sync` run comes at login, while the shell is still loading extensions; its `GetCurrentState` call had a 2 s timeout, timed out (the write landed 2.2 s after the layout pictures, 2026-12-05), and a failed call counted as one monitor, so the single picture replaced the two-monitor one. St reloads a CSS image whose file changes, so the veil showed the new one at once. Fix: the call waits up to 30 s (it returns as soon as the shell is free), a failed call keeps the current picture instead of guessing, no PyGObject still means the single picture, and an unchanged picture is not written again. The installer's twin in `generate_gdm_wallpaper` got the same timeout. `tools/check-gdm-perms.sh` runs the real sync with a fake `gi` (no answer, two monitors, one, no PyGObject, unchanged) and fails on the old script. Live: a restart of the sync on the idle session wrote the 3840×1111 two-monitor picture; needs a look at the next login.
- **Window blur offset in screenshots** — with dynamic app blur on a mixed-scale layout (eDP at 1.67 beside DP at 1.0), the blur behind a window sampled the wrong part of the stage in a screenshot (a blue wallpaper area showed a red-tinted blur). Blur My Shell's dynamic blur is `Blur.BlurEffect` from gnome-rounded-blur when that library loads, else `Shell.BlurEffect`; both carry the same `update_actor_box`, which in an off-stage paint (no stage view) assumes scale 1 at the stage origin. A screenshot paints through `clutter_stage_paint_to_framebuffer` with the viewport at `-(rect.x * scale), -(rect.y * scale)` and `stage width * scale` wide, so the blit landed elsewhere whenever the capture was scaled or started past 0,0 (a capture of the ultrawide starts at x=1536). Fix: read the scale and origin back from the framebuffer viewport in that branch. `patches/gnome-rounded-blur-offstage.patch`, applied by `install_rounded_blur` to the pin; on Arch it builds a `1.0.2-1.1` pacman package (one pkgrel above the AUR's, so a helper upgrade keeps it) instead of going through an AUR helper, which cannot take a patch. The `rounded-blur-patch` stamp makes an install without it rebuild once, so the next full install asks for sudo on machines that had the AUR package. Verified live 2026-10-21 with the same patch built by hand: the screenshot blur matched the screen on both monitors. The installer path was run in a fixture `HOME` with `sudo` stubbed: one build, one `pacman -U`, the same file list as the AUR package, and a skip on the second run. The AUR helper used to bring the build dependencies; `ensure_rounded_blur_build_deps` now offers them per family (package names checked against Fedora rawhide, openSUSE Tumbleweed and Debian's indexes; the commands checked with a stubbed `sudo`, not run on those distros). `rounded_blur_loadable` puts every `mutter-*` directory (`/usr/lib`, `/usr/lib64`, Debian's multiarch) on the library path, where it used to add only Arch's `/usr/lib/mutter-$GNOME_MAJOR` and `mutter-18`: on Fedora, openSUSE, Debian and GNOME 48/49 the probe failed on a working install and every full run rebuilt it. GNOME Shell's own `shell-blur-effect.c` has the same code, but Blur My Shell does not use it while gnome-rounded-blur loads, so it is left alone.
- **Blur My Shell never refreshed, extension errors missed, outside English** — `refresh_bms_after_dconf` (`lib/steps-extensions.sh`) and the install's extension verification (`lib/progress.sh`) matched `State:` in `gnome-extensions info`, whose label is translated (`Durum: ACTIVE` in Turkish, `Estado` in Spanish, `Status` in German; the value stays English). Under any other language the refresh after loading pipelines on GNOME 48-50 never ran, and an extension in `ERROR` passed verification. Both calls now run under `LC_ALL=C`. Found by reading the catalogs and confirmed with `LANGUAGE=tr`. The text wizard's accent prompt had a related Turkish-only bug: `${ans_accent,,}` follows `LC_CTYPE`, which under `tr_TR` lowercases `PINK` to `pınk`, so the name matched nothing; it now lowercases with `LC_ALL=C tr`. The yes/no prompts hold no `I` and were left alone. Reproduced with a scratch `tr_TR.UTF-8` locale.
- **Install and Apply abort under a decimal-comma locale** ([#20](https://github.com/DevWebeloper/aura-glass/issues/20), [#21](https://github.com/DevWebeloper/aura-glass/issues/21)) — the #18 fix below pinned only the awk calls it found. `apply_custom_osd` (v0.4.2, `lib/steps-dconf.sh`) formats the OSD opacity with bash `printf '%.1f'`, which follows `LC_NUMERIC` and printed `85,0`, so `dconf write` failed with `2:expected end of input` and `set -e` stopped the run halfway: no Helper, no settings app icon, a half-written GDM look. `apply_maximized_panel_brightness` (v0.4.0, `lib/steps-css.sh`) has an unpinned awk `printf "%g"`, which breaks under mawk only. Rather than chase every formatter, `lib/common.sh`, sourced first by every bash entry point, now exports `LC_NUMERIC=C` and demotes a set `LC_ALL` to `LANG`, since `LC_ALL` would override it. Reproduced with a scratch `fr_BE.UTF-8` locale (`printf '%.1f' 85` gives `85,0`, `85.0` with the fix); `check-glass-modes.sh` passes under that locale. Not re-run on Fedora.
- **Brightness write fails under a decimal-comma locale** ([#18](https://github.com/DevWebeloper/aura-glass/issues/18)) — `apply_popup_brightness` and `apply_window_brightness` formatted the level with `awk printf "%.2f"`. Debian's awk (mawk) follows `LC_NUMERIC`, so under `fr_BE.UTF-8` it printed `1,15` and `dconf write` failed with `1:expected end of input`, which aborted the settings app's Apply. Both calls, and the number comparison in `same_gvariant` (`lib/common.sh`, which would otherwise read `1.15` as `1` and skip a real change as already in place), now run awk under `LC_NUMERIC=C`. Reproduced with a scratch `fr_BE.UTF-8` locale and `gawk --posix` (prints `1,15`, `1.15` with the fix); the reporter confirmed `LC_NUMERIC=C` fixes it on Debian 13. The `same_gvariant` half is inferred from mawk using the locale for its output and not reproduced (gawk reads `-v` numbers with a dot even in POSIX mode, and mawk is not on the dev machine). The Python writers format with `%`, which ignores the locale.
- **Giant cog on the login screen's session button** — GNOME 50 replaced the session list with `js/gdm/authMenuButton.js`, so the bottom-right button that picks the session (GNOME, Gamescope, …) and the lock screen's Login Options button are `.login-dialog-button.login-dialog-auth-menu-button`. The pinned WhiteSur GDM theme and the Aura-Glass shell theme style only the old `.login-dialog-session-list-button`: no rule in the installed GDM gresource named the new class, so its `StIcon` used St's 48px default, about three times the accessibility button beside it, at any display scale. Stock GNOME 51's CSS lists the new class next to the old one. `css/shell-50-dialogs.css`, which `install_gdm` already appends to the GDM CSS, now sizes it like its neighbour in each theme (WhiteSur's `.a11y-button` on the login screen, the Aura-Glass `.switch-user-button` on the lock screen) and gives the popup and indicator icons stock GNOME 51's sizes. Reaches the login screen only on the next `install.sh --gdm`; the lock-screen copy arrives with `--settings-only`. Found by extracting the installed gresource and the `gnome-shell` 51.1 package's; needs a look at the login screen.
- **Laptops installed undocked never got the panel blur rebuild** — with no flag and no memo, `install.sh` turned `panel-blur-fix` on only when `monitor_count` saw more than one screen. A laptop installed with nothing plugged in counted one, got `0` remembered, and then lost its panel blur every time an external monitor was connected or removed, until Blur My Shell's panel switch was toggled by hand. The default now also turns it on when DRM has a built-in panel connector (`eDP`, `LVDS` or `DSI`; `has_builtin_panel` in `lib/common.sh`, mirrored in the settings app's missing-memo default). An existing install keeps the `0` it remembered, which looks the same as a deliberate `--no-panel-blur-fix`, so it needs one run with `--panel-blur-fix`.
- **Top bar blur strip after login, and a flash on every fix** — Blur My Shell's static panel blur is a copy of the monitor's wallpaper in an actor sized to that monitor when the blur is built; `update_size` only moves and clips it. On a monitor change upstream sets a dirty flag and calls `reset()` on the next `workareas-changed`. When no work-area change follows (a docked laptop's second monitor settling at login, at fractional scale), the copy keeps the old size and part of the bar shows blur that does not line up with the wallpaper. When it does follow, `reset()` is `disable()` then `enable()` a timeout later, and `disable()` takes the panel's style classes off, so the bare bar flashes; the `aura-glass-panel-blur` service's `false`/`true` toggle does the same. `patches/blur-my-shell-panel-refit.patch` replaces the dirty flag: after every `monitors-changed`, and once after `startup-complete`, it waits for the frame that allocates the new layout, then builds a new blur for any static panel whose monitor index or size changed, places it, and drops the old one in the same main-loop pass, leaving the style classes alone. Other panels are only re-clipped. The geometry handlers are tracked per blur so the swap drops only its own on the shared `uiGroup`. Verified live (2026-10-25, GNOME 51.1, eDP-1 at 1.67 beside DP-1 at 1.33): with the rebuild service switched off, a fresh login showed a clean bar with no strip and no flash. The service is retired: `remove_panel_blur_unit` takes out its unit (all three names it has had), command, worker and `panel-blur-fix` memo on every run, retune included; the settings app's switch and the `--panel-blur-fix` default are gone, and the two flags are accepted and ignored.
- **Login wallpaper misplaced after a display scale change** — `aura-glass-gdm-sync` copied `monitors.xml` to GDM and re-laid-out the GDM wallpaper on `MonitorsChanged`. Mutter emits that as soon as a new layout is applied but writes `monitors.xml` only when it is kept (`meta_monitor_manager_confirm_configuration` calls `meta_monitor_config_manager_save_current` on "Keep Changes", up to 20 s later), so the copy took the layout being replaced while the wallpaper was cut for the new one: the greeter came up at the old scale under per-monitor tiles placed for the new scale. The service now also runs `gio monitor` on `~/.config/monitors.xml` and syncs both when the file is written (mutter's atomic rename shows up as an event). The three watchers each render through `mktemp` instead of a shared `/tmp/aura-gdm-sync-$$.png`, since subshells share `$$`. Verified live (2026-10-25): an atomic rewrite of `monitors.xml` rebuilt `aura-gdm.png` two seconds later with no temp file left. That alone did not fix the login screen: the lock screen (Super+L) was right and a full logout still came up at the old scale. GDM runs the greeter as a dynamic user (`/var/lib/gdm/.migrated-dyn-users`) with its config home in `/var/lib/gdm/seat0/config`, a 0700 directory it owns, and `sync_gdm_monitors` had copied `monitors.xml` in there (and into `seat0/.config`) with sudo at install time. Mutter loads `/etc/xdg/monitors.xml` and then the config home's file over it, key by key (`meta_monitor_config_store_reset`), so that copy pinned the greeter to the install-day layout. The sync service runs as the desktop user and can reach only `/etc/xdg` and `/var/lib/gdm/.config`. `sync_gdm_monitors` now removes the two `seat0` copies (`drop_gdm_seat_monitors`) instead of writing them, so the greeter falls back to `/etc/xdg/monitors.xml`. Existing installs get that on the next full run with the `gdm-monitors-synced` memo; a retune has no sudo and does not. A side effect, reported on the dev machine (2026-10-25): the screen no longer blanks when it switches between the login screen and the session. With the greeter on the install-day configuration, each switch was a modeset; with both on the same layout there is nothing to reprogram. The rest of the scale audit: Blur My Shell's static dock blur has the same frozen-size pattern the panel had (rebuilt only on a monitor index change), covered in practice because Dash to Dock recreates its docks on a monitor change; `shell-90-density.css` is measured from the primary monitor's scale at install time only, so a later scale or primary change leaves it stale until the next retune.
- **Cursor packs on GNOME 51** — `ensure_scalable_cursors` turned every Xcursor in a pack into a PNG wrapped in an SVG under `cursors_scalable/`. That was meant as the Moga fix for GNOME 51. GNOME Shell 51 does draw that directory: St's `svg-cursor` (`src/st/st-cursor.c`, registered ahead of Mutter's Xcursor loader) takes `icons/<theme>/cursors_scalable/<name>/metadata.json` from the user data dir, then the system data dirs, then its own resource, which carries Adwaita. Only a theme it does not find goes to Mutter's Xcursor loader (`meta-cursor-xcursor.c`, libXcursor lookup with `index.theme` Inherits). GTK 4.24 hands the pointer to the shell through `wp_cursor_shape_v1`. But the wrapper was only the Xcursor bitmap again, with its blue channel taken from green, so removing it puts the true Xcursor picture back on screen. Removed. `refresh_moga_packs` deletes the old wrappers from the `Aura-Glass-Moga-*` packs. The `~/.icons/default`, `~/.icons` symlinks and GTK `settings.ini` sync that came with the GNOME 51 work stays, for XWayland and legacy clients. AOSP installed and applied live with `--settings-only` (2026-10-25); the pointer on screen needs a look from the user.
- **Wiggly: shrink snapped at the end, growth off the tip, wrong or default picture** — Wiggly 10 measured the pointer once, at enable, from the sprite texture, so on a scaled monitor (1.33 and 1.67 here) the shrink ended larger than the pointer and snapped down, and a theme or size change was never seen. Its ease also animated `pivot_point` in from the top-left corner, so the growth drifted off the tip (upstream issue Arch-Lover/wiggly#2). It draws only the SVG in `cursor-path`, so a theme without one, or set outside this project, showed its bundled black arrow (Arch-Lover/wiggly#3). AOSP hit that even here: its vector default is `arrow.svg`, not `default.svg`. No other GNOME 51 extension does shake-to-find (searched EGO; Jiggle was last pushed in 2023), and no Wiggly fork fixes these. `patches/wiggly-follow-cursor.patch`, applied by `patch_wiggly_extension` after the extensions install: before every shake it measures the pointer in logical pixels, sets the pivot on the hotspot before scaling, and grows from the pointer's own size. The logical size is `cursor-size` × the theme's Xcursor canvas/nominal ratio, which is how Mutter sizes it. On fractional scales the sprite is a texture loaded at ceil(scale) and `get_scale()` still returns 1: the first version of the patch trusted it and ended the shrink at twice the pointer, sticking out to the bottom right of the tip. A new `theme.js` resolves the active theme's pointer on every `cursor-theme` change (and `cursor-size` is followed too), in the order GNOME Shell draws it: St's `svg-cursor` lookup first (the user data dir, the system data dirs, then `resource:///org/gnome/shell/cursor-theme/`, no `~/.icons`, no Inherits), else the largest Xcursor `default`/`left_ptr` frame as a pixbuf (no file written), following Inherits like libXcursor. The canvas ratio comes from the picture actually drawn: an SVG's width over its `nominal_size`, an Xcursor frame's width over its size. Adwaita is the case that needs it. The shell draws its built-in SVG, a 32px canvas for size 24 with the tip at 8,7. Its Xcursor file is a 1:1 canvas with the tip at 12,4 of 96. A version that measured the Xcursor file shrank Adwaita to the wrong size and tip, while Moga, which has no SVG, was right. `apply_wiggly_cursor` clears `cursor-path` on every run (see the entry on keeping it empty below). Wiggly's `show()` also allowed unfocus again before making the pointer visible. Mutter then re-picked the pointer focus while the pointer was hidden, `meta_wayland_pointer_set_focus` refused it (its assertion was in the journal after each shake), and the cursor stayed gone until the next motion. The patch reverses the order. The resolver was checked in gjs against aosp-cursors, MacTahoe-dark (vector) and Adwaita, Aura-Glass-Moga-Red, steam and `default` (pixbuf); the patch applies to and reverses on the EGO v10 zip. The animation needs a look after re-login (GNOME Shell does not reload changed extension modules).
- **Wiggly: the magnified cursor was always the arrow** — the big copy was the theme's default pointer whatever was on screen, so a loading spinner, an I-beam or a hand turned into the arrow while shaken. Mutter 51 hands extensions the live sprite texture and hotspot (`MetaCursorTracker`), never the cursor's name, and while Wiggly hides the pointer it stops animating it (`meta_sprite_update_cursor` gives the renderer NULL, so `meta_cursor_renderer_native_update_animation` never ticks). `patches/wiggly-follow-cursor.patch` now picks the picture from the live hotspot, compared in pixels (within 1.5) at the sprite's own width when the theme has that Xcursor size, else as a fraction (within 0.025; Moga's wait drifts 0.02 between its sizes): the theme's busy loop (`wait`, `progress`, `watch`, `left_ptr_watch`, `half-busy`, found by `animatedForTheme` in `theme.js` the same way as the arrow), played from the largest frames with their own delays, when the sprite has that loop's hotspot and was seen animating, or that hotspot is no static shape's (`staticShapesForTheme`, read from Xcursor headers only); else the static shape the sprite is, named by its pixels and drawn from the theme's best picture. The live pixels come from `Shell.Screenshot.composite_to_stream`, the one way a script gets a Cogl texture's contents. They are held against every shape with that hotspot at the sprite's width (Xcursor frames read from the file, SVGs drawn by gdk-pixbuf on its worker threads), every other pixel, colour weighted by alpha, and the closest under a mean difference of 12/255 wins. The winner is drawn from its largest Xcursor frame (Moga: 96px, where the sprite is 64) or its SVG, sharp at any size. A sprite nothing matches (an app's own cursor) is drawn as it is, scaled up the way GNOME Shell's magnifier draws it, and so is a sprite while it is being named, a few milliseconds into the grow. Checked in gjs by feeding each theme shape in as the live sprite: all 145 Moga shapes at 64px came back as themselves or a pixel-identical twin (59 share the centre hotspot; worst 5ms), all 107 MacTahoe-dark SVG shapes at 48px likewise (the first naming per theme and width waits about 120ms on the renders, off the shell's thread). A sprite counts as animating after three same-shape `cursor-changed` signals on a steady beat (gaps within 12ms of each other), counted only while the pointer is drawn, so the shape Mutter re-sends on every window crossing during a shake is not taken for a loop. Xcursor frames go to `St.ImageContent` as they are (premultiplied BGRA); SVG frames are drawn at 192px on gdk-pixbuf's worker threads (aosp's 88-frame loop held the shell thread for half a second when drawn there) and decoded when the animation is first seen, not on the shake. The second rule is what keeps the loop playing when a wait cursor is met while already magnified: hidden, it never ticks. The first version had only the beat test, and the spinner froze on its live frame there. Moga's wait is 3px from every static shape at 64px, 2px at 48. MacTahoe, aosp and Adwaita centre their spinners on the same hotspot as other shapes, so there the loop still needs to be seen ticking before the shake. Known limit: Moga has no SVG (its release is Xcursor only, 96px at most), so on a 1.67 monitor the 96-logical copy is its 96px frame drawn 160px wide. A vector theme is sharp at any size. Effect is now an `St.Widget` holding the `St.Icon` and a picture actor. The resolver was checked in gjs against Aura-Glass-Moga-Red (one 45-frame loop, 33ms), MacTahoe-dark (wait and progress, 13 frames), aosp-cursors (88 frames) and Adwaita's Xcursor files; the patch applies to the EGO v10 tree. The look and the loop need a re-login.
- **Wiggly: the pointer grew in fullscreen games** — aiming in a game moves the pointer in large jumps (flicks, or warps back to the centre) while a cursor sprite is still set, so Wiggly's shake test passed and the magnified pointer appeared over the game. Wiggly 10 only stands down when the sprite is gone. The same patch adds a second condition to `_checkCursorHiddenByProgram`: `global.display.get_monitor_in_fullscreen()` for the monitor under the pointer. While it holds, Wiggly stops sampling, ends any magnify and drops its history, as for a hidden cursor. A fullscreen video on that monitor suppresses it too. An older patched install is refetched and patched fresh by `patch_wiggly_extension` (its `theme.js` branch). Needs a re-login to take effect.
- **Wiggly: the magnified pointer went back to the stock arrow, and a re-apply did not fix it** — GNOME Shell's own extension updater (the same one that swapped Blur My Shell, see above) replaced the patched Wiggly 10 with the stock Wiggly 12 at a login on 2026-12-09. `install_ext_ego` never fetches an extension that is already there, and `patch_wiggly_extension` ran only from `install_extensions`, which `--settings-only` and the settings app's Apply skip, so every re-apply left the stock copy. The patch still applies to 12 unchanged. `patch_wiggly_extension` now sets the patched copy's `metadata.json` version to 99999 as `pin_bms_version` does, so EGO offers no update; a new GNOME still gets a new Wiggly through its shell-version refetch. `apply_wiggly_cursor`, which every cursor apply runs, now calls `patch_wiggly_extension`, a no-op when the patch is in. Applied live with `--settings-only` and `ext-reload wiggly@mojarch` (2026-12-10). Copyous, Tiling Assistant and Status Tray are patched the same way and can be swapped by the same updater.
- **1px seam between the top bar and a maximized window** — the theme's top bar is `height: 40px` and mutter's work area starts at that logical 40, so a maximized window's top edge meets the bar's bottom edge there. At a thirds scale both land mid-pixel: on DP-1 at 1.33 that is 53.33 device px, and device row 53 was under neither the bar's 60% shade nor the window, so the blur behind them showed through as a light line (measured from a PrtSc, 2026-10-27: the row read (102,38,55) between a bar of (95,21,39) and the window). Not padding, margin or border: none of those is set on `#panel` or on a maximized GTK window, and Tiling Assistant's gaps are 0. `install_css` now appends a `#panel { height }` to the generated `shell-90-density.css` from the primary monitor's scale (`measure_primary_scale`, `panel_height_css`): the nearest height to 40 that is whole device pixels, ties to the shorter, so 39px (52 and 65 px) at 1.33 and 1.67, and no rule at 1, 1.25, 1.5, 1.75 or 2. Like the density rules it is measured once per run, so a later scale or primary change needs a retune. The same snapping applies to any height `--panel-height` (the settings app's Top bar slider) asks for: 32 becomes 33 at 1.33. Applied with `--settings-only` on the dev machine; needs a look on a maximized window.

- **Blur My Shell replaced by the stock extension at login** — GNOME Shell posts each user extension's metadata `version` to extensions.gnome.org (`checkForUpdates` in `extensionDownloader.js`, at login and on a timer) and installs whatever it answers `upgrade` for at the next login. The built v76 is older than EGO's v77, so a login swapped in the unpatched extension (no popup blur, no subwindow, buffer or fade patches) while `bms-ref` and the patch stamps still said current, so a plain re-run skipped the rebuild. EGO answers nothing for a version at or above its latest (probed 2026-11-01: 76 -> `upgrade`; 77, 78 and 99999 -> `{}`), so `pin_bms_version` in `lib/steps-extensions.sh` sets the installed `metadata.json` version to 99999 on every run, built or skipped. Applied to the live install; the shell reads it at the next login. An install already swapped needs the stamp cleared once (`rm ~/.config/aura-glass/bms-ref`, then `./install.sh -y`).
- **Redrawn Moga cursors never reached a "Default" pointer** — `install_moga_cursors` was the only step that ran `moga_cursor.py recolor` on an installed pack, and `sync_cursor_theme_files` the only one that removed the old `cursors_scalable/` PNG wrappers. Both ran only when the cursor step did. A user who had picked a Moga pack and later chose pointer "Default" (memo `keep`, `WANT_CURSORS=0`) still had `cursor-theme` on `Aura-Glass-Moga-*`. GNOME Shell 51 kept drawing the stale wrapper, and the Xcursor files were never redrawn through any update. `refresh_moga_packs`, called at the top of `apply_cursor_theme` on every path, now redraws every `Aura-Glass-Moga-*` pack on disk (the marker makes it a no-op once done) and drops the wrappers. `keep` still leaves `cursor-theme` alone. Found and applied live on a v0.4.0 update (all nine packs redrawn, wrappers removed, memo and key unchanged).
- **Wiggly: a cursor path in its preferences broke the magnified pointer** — a picture in `cursor-path` ("Cursor Icon Path(.svg)" in Wiggly's preferences) replaced the shape matched from the screen with one fixed file, drawn at its own size and tip. The installer's clean-up only ran behind a `cursorIconForTheme` marker the current patch no longer has, so it never ran, and it only ever cleared paths an earlier run wrote. `apply_wiggly_cursor` now resets `cursor-path` on every run. `patches/wiggly-follow-cursor.patch` makes the extension reset it as soon as anything writes it, so a path typed while the session runs is cleared at once. A patched install from before is refetched and patched again by `patch_wiggly_extension` (its `theme.js` branch). The extension half needs a re-login.
- **Top bar flashed when leaving the overview over a maximized window** — the helper lifted the shade on the overview's `showing` but put it back on `hidden`, after the close animation had ended, so the bar went clear while the windows flew back and then darkened again. The shade now returns on `hiding`, the edge GNOME's own panel uses for its `:overview` style, and every fade takes the duration of the motion it rides on, set inline so it out-ranks the stylesheet's `!important` 250ms: `WINDOW_ANIMATION_TIME` × the window animation scale for maximize and unmaximize, the overview's 250ms for opening and closing. The panel is restyled only when its look changes, because St cancels a running fade on any new style. The shade also takes the covering window's titlebar colour now (a median of one screen row 3px inside the focused window's frame, read 300ms after it settles and kept per window) at the stylesheet's alpha, read from a hidden stand-in that matches the same selectors, so the brightness slider and its preview still set it. Needs a re-login.
- **sudo asked mid-install, behind the progress window** — a full install asked for the password only when the login screen was on, after the session checks and once the progress window was already up. Every other root step (missing packages, the rounded-blur build) asked when it got there, in a terminal the window covered. An update was worse: the settings window opened the update window the moment Install was pressed. A full install now asks once, before `progress_begin`, and a keep-alive holds sudo to the end. `bin/aura-glass-update` asks first too, then opens the update window itself (`AURA_GLASS_UPDATE_WINDOW`, set by the settings window instead of opening it), so the install below it is answered from sudo's cache.
- **Copyous kept no clipboard history on a fresh system** — Copyous stores its history in SQLite through libgda (`gi://Gda`, 6 or 5) and the installer never installed it, so the extension ran with an empty history and a dependencies page in its preferences. `install_copyous_deps` (lib/distro.sh), run from `install_extensions` when Copyous is selected and no Gda typelib is found, installs the packages Copyous's own dialog names per family: `libgda6` on Arch, `libgda libgda-sqlite` on Fedora (dnf5 when present), `gir1.2-gda-5.0` on Debian and Ubuntu, `libgda-6_0-sqlite typelib-1_0-Gda-6_0` on openSUSE. A failure is a warning. An extension turned on later from the settings window's Extensions page (no password there) does not get it.
- **Copyous's top bar icon big and heavy** — Copyous drew its panel icon from its own bundled SVG, a full-height Adwaita clipboard, and its stylesheet zeroed the 4px padding every other status icon has, so it stood out larger and darker than its neighbours, which come from the icon pack. `patch_copyous_extension` now has the indicator ask the icon theme for `edit-paste-symbolic` (every pack and Adwaita carry it). Incognito keeps Copyous's crossed-out clipboard, which has no standard name. `css/shell-00-flat.css` puts the padding back and draws it at 14px with 5px padding (the pack's clipboard fills its box, so 16px still read a size up; the button stays 24px), through `extension-overrides.css` (`.copyous-indicator-box` joins the copied selectors). The padding applies at once; the glyph needs a re-login.
- **Top bar blur flashed when the overview opened** — the top bar had its own static pipeline (`panel`, radius 12, brightness 1.0) and `unblur-in-overview`, so opening the overview swapped it for the overview background's blur of the same wallpaper (pipeline `lock screen`, radius 30, brightness 0.8 with a 1.01 lightness): a sharper, brighter strip that changed under the bar. The glass styles widened it (liquid's refraction and vibrant's 1.06 lift were on the bar alone), and so could the settings app's Top bar blur amount and brightness. `[blur-my-shell/panel]` now names `pipeline_91827364550123`, the overview's own, and the `panel` pipeline and `TOKEN_BLUR_RADIUS_PANEL` are gone, so every writer moves both together. The top bar has no blur settings of its own: `panel` left `BLUR_SURFACES` and the settings app's Advanced expanders, `--panel-blur-strength` and `--panel-brightness` are accepted and ignored, the Lock screen expander now names the top bar, liquid reaches the dock alone, and vibrant, tinted and smoked reach the bar through `lock screen` (vibrant without the bar's old lift). An existing install picks up the new pipeline key through `merge_dconf_preset` on a retune, unless the panel's pipeline was changed by hand. Applied with `--settings-only` on the dev machine; needs a look at the overview opening.
- **Tiling Assistant's maximize left the titlebar button on maximize** — with `maximize-with-gap` on, drag-to-top and `tile-maximize` resize the window to the work area instead of maximizing it, so GTK never sees it maximized. No release shipped the key, and upstream defaults it off, so `merge_dconf_preset` would have kept it as the user's. `apply_tiling_maximize` now resets it on every full run or full retune when `single-screen-gap` and the `screen-*-gap` keys are all 0, the only case where it buys nothing. Any of those above 0 keeps it, along with the old behaviour.
- **Update check said up to date on a fork checkout** — `aura-glass-update-check`, `aura-glass-update` and the Updates page hardcoded `origin`. A checkout cloned from someone's own fork with the project added as `upstream` and `main` tracking it (seen 2026-11-01: v0.3.8 installed, the fork's newest release v0.2.9, v0.4.1 out) got v0.2.9 and the fork's old `main` as the answer, so it read as up to date, and the Updates page could not reach the release either. All three now ask `update_remote`: what the branch tracks, then what `main` or `master` tracks, then `origin`. Fork cases in `check-update-check.sh` and `check-update-channel.py`.
- **Battery icon upright on a laptop with a charge limit** — with `ChargeThresholdEnabled` and the battery in `pending-charge`, the shell asks for `battery-level-N-plugged-in-symbolic`. Reversal ships none, so the top bar and quick settings fell through to Adwaita's upright battery with a plug. `patch_reversal_symbolics` now copies each plain level to the `-plugged-in` name, the icon a laptop without a limit shows in that state. Verified on a fixture `HOME` and live on a charge-limited laptop 2026-11-01.
- **Top bar icons changed drawing and size with the display** — Reversal ships most symbolics twice, in `<context>/symbolic` and as a KDE panel set in the fixed size directories, so the density block's 21px at scale 1 drew different icons from 16px at scale 2. `fold_reversal_fixed_symbolics` leaves each name only in `symbolic`: lookups at 21@1 and 16@2 went from 208 differing names to 0 on a copy of the theme. Copyous (14px) and Status Tray (16px, an inline size from its own key) also ignored the block; `density_css` now restates Copyous and `sync_tray_icon_size` moves the key, leaving a size set by hand. Reaches an install on a run with `--icons`; a flagless `--settings-only` does not patch icons. Verified live on a density-scaled laptop 2026-11-01.
- **Top bar icons too big after docking** — `shell-90-density.css` was measured once, at install, from the primary's density and scale. A laptop retuned alone (142 logical PPI, 21px icons) kept that size docked at scale 1.25 (114, no scaling needed), and undocking after a docked retune did the reverse. The top bar's pixel snap has the same dependence. `write_display_sheet` now also runs from `--settings-only --refresh-display`, which Aura Glass Helper starts through `aura-glass-display-sync` on `monitors-changed` and when it enables. Needs a `repo-path`, so a `--no-gui` install stays as measured. Verified with stubbed layouts; needs a live check across a dock and undock.
- **Solaar's tray icon blank** — Solaar publishes a bare theme name (`battery-030`), and Status Tray searches `<size>/<category>` where Reversal files `<category>/<size>`. Its St.IconTheme fallback found the file and then called `get_file()`, which `St.IconInfo` does not have, so the item ended on a bare `set_icon_name` that drew nothing: an empty slot between its neighbours. `patch_status_tray_icon_lookup` asks for `get_filename()`. Any app naming an icon only the theme has hit the same miss. Reaches an install on a run that installs extensions, not a `--settings-only` retune, and the shell loads it at the next login. Reproduced and verified in a headless shell on a private bus, with a test tray item publishing that name: blank before, drawn after.
- **Settings app stuck on "A preview operation is already finishing", Apply dead** — `PreviewQueue` holds its one slot until `finish()`, and the three completion callbacks (`_on_preview_set_done`, `_on_preview_reverted`, Apply's `done` in `_start_apply`) called it as their last line. Anything raising earlier in them (the preview-CSS reload, `_sync_preview_bar`, `_reload`, a toast) skipped it, so the slot never freed, `_preview_terminal_requested` stayed up for every later Apply and, after an Apply, `_running` kept the button greyed. `finish()` now runs in a `finally`, `_run_finished` follows a failed `_reload`, and a launch that raises drops the flags the window raised for it (`_launch_preview_operation`). `tools/check-preview-queue.py`, `check-apply-lifecycle.py`, `check-apply-feedback.py` and `check-gui-flags.py` pass; needs a live check. A preview subprocess that hangs outright is still bounded only by `aura-glass-operation`'s 30 s lock wait.
- **Maximized blurred window flickers to solid gray** — a terminal maximized over the laptop panel (no top bar there) flipped between blur and solid gray on focus changes, with the pointer at the top edge, and while a cursor magnifier (Wiggly) was hiding the pointer; the magnified cursor vanished too. Mutter gave the window direct scanout on every frame where nothing else painted on that monitor (`MUTTER_DEBUG=render`: "Assigning scanout to stage view"), skipping the compositor and the Blur My Shell actor under it, so the translucent buffer showed over black. The static-maximized patch now calls `global.compositor.disable_unredirect()` once while any blurred window covers its monitor (`sync_scanout`) and releases it when the last one stops. The inhibit is global, as Mutter has no per-view switch, so a fullscreen game on another monitor loses scanout meanwhile; fullscreen windows that are unblurred hold nothing. Diagnosed live (2026-11-06) with the render debug topic, covered in `tests/bms-patches.cjs`.
- **Login screen showed the fallback cursor** — the login screen's copy of the cursor pack (`/usr/share/icons/<pack>`) could be left incomplete while `/etc/dconf/db/gdm.d/90-aura-glass` named the right pack. One from 2026-10-31 had 88 of 187 cursors, no `default`, `left_ptr` or `pointer`, and 28 dangling links, with the full pack nested a level down. That shape comes from a `cp -a` into an existing folder from before `copy_gdm_theme` went through a temp folder. Nothing replaced it, because `gdm_look_matches_memo` and `aura-glass-gdm-sync`'s `check_look` compared only the names in the `gdm-look` memo, which still matched. Both now also check that every cursor in the desktop's pack is in the login screen's copy (`gdm_cursor_copy_complete` and its twin `cursor_copy_complete`; `-e` follows links, so a dangling one counts as missing; a package's unmarked copy always passes). A mismatch re-copies on the next retune or login.
- **Fullscreen stuttered or did not animate** — double-clicking a video into fullscreen (and back) ran GNOME's own size-change animation, the one a maximize uses: a still of the old frame scaled and faded out over the window growing in. For a video that still was a frozen frame, or the browser's UI, cross-fading over the playing picture, which read as a stutter; from a maximized window the growth was only the top bar's height, so there was almost no motion; and the layout hid or showed the top bar at once. A browser also draws fullscreen in two steps: its first buffer at the new size still holds the old page layout, and the page re-lays out for the new size later (175-210 ms later for YouTube in Chrome, measured from a screencast), so GNOME's 250 ms zoom read as a zoom and then a jump. No extension on EGO changes this (searched 2026-11-06; the nearest only removes the resize animation). Aura Glass Helper now connects after GNOME's handlers on `size-change` and `size-changed` (`_hookFullscreenTransition`): on a fullscreen change only it puts a copy of that still on the same content just above the window, zooms it with GNOME's (same rect, duration and curve), keeps it opaque for 170 ms after the new size (`FULLSCREEN_SETTLE_MS`, just under the page's re-layout) and then dissolves it into the live window with an in-out ease; holding it through the whole zoom read as the desktop hanging, since from maximized the zoom is only the top bar's height (`_coverFullscreenChange`; direct scanout is held off while it lives). The cover is taken at `size-change` from the stage over the window's old frame (`global.stage.paint_to_content`, so it has the real blur behind a translucent window) and goes over the window at once (`_holdFullscreenCover`): Mutter flips the fullscreen flag right after GNOME's still and the client's new size comes 100-313 ms later, and Blur My Shell's `unblur-when-fullscreen` drops (or brings back) the blur and the see-through at the flag, so a blurred Chrome flickered between the two looks through that wait; GNOME's own still, painted offscreen, had no blur behind it either. The held cover goes with the window or after `FULLSCREEN_WAIT_MS` (1 s) if the new size never comes. It also slides a `Clutter.Clone` of `panelBox` up and out, or down and in, on the zoom's duration and curve, so its bottom edge rides the window's top edge; the clone does not fade, because a fading bar showed a strip of wallpaper between it and the window (`_slidePanel`). A clone is used both ways because the layout's fullscreen check can land before or after the window's new size, and `ease()` on an unmapped actor jumps to its end; `panelBox` stays transparent under the clone, and direct scanout is held off for the slide. Tried and dropped: a live clone of the window zooming over a still top bar, faster, so the video kept playing; it showed the page's re-layout, which the cover hides. Nothing of GNOME's is replaced, so its size-change accounting is untouched. Maximize is unchanged, and reduced motion keeps GNOME's cross-fade. Needs a re-login to take effect.
- **Pointer vanished on a shake over a maximized unblurred window on the second screen** — Discord (native Wayland) maximized on the laptop panel, which has no top bar, covers its whole monitor, so Mutter can give it direct scanout. Wiggly hides the real pointer while it magnifies and draws its copy on the stage, which scanout skips there, so a shake left no pointer until the window was made smaller (composited again). The blur patch's `sync_scanout` (above) holds scanout off only for blurred windows, so an unblurred one still lost the pointer; the primary monitor's top bar keeps a maximized window short of its edges, so it never happened there. `patches/wiggly-follow-cursor.patch` now calls `global.compositor.disable_unredirect()` while the copy is on the stage (`magnify`) and releases it when the shrink ends or the effect is destroyed (`_releaseScanout`). An install with the older patch takes neither direction of the new one, so `patch_wiggly_extension` fetches Wiggly again and patches it fresh on the next full run, not on a retune. Needs a re-login. Verified live 2026-11-11.
- **Login screen install failed without Pillow (#23)** — `generate_gdm_wallpaper` imported PIL at the top of its script, so without Pillow it died before its ImageMagick fallback. `install_gdm` then `touch`ed an empty `aura-gdm.png`, reported the background as configured, and WhiteSur refused the empty file (`'-b' ERROR: Invalid image file.`), which ended the install. A wallpaper nothing could decode, or none set, ended the same way. `install_pillow` (lib/distro.sh) now installs Pillow from `install_gdm`, as a warning on failure: `python-pillow` on Arch, `python3-pillow` on Fedora, `python3-pil` on Debian and Ubuntu, `python3-Pillow` on openSUSE. Without Pillow both renderers still try ImageMagick, and when no picture can be made the login screen gets a plain dark one (`GDM_PLAIN_PNG`) and a warning. WhiteSur is also called with `-nd`: it darkened a copy of the picture the greeter never reads, and where ImageMagick was missing it installed it by itself, on Arch through `pacman -Syyu`. Checked in a fixture with Pillow and ImageMagick hidden and `sudo` and WhiteSur stubbed, not on a real login screen.
- **Own icon theme replaced at every login (#23)** — `aura-glass-icon-sync` runs once when the session starts and pointed `icon-theme` at the remembered pack whatever the key held, so a theme picked in GNOME Tweaks lasted until the next login or light/dark switch. It now acts only when the key holds the pack or one of its halves, with or without the `Aura-Lucide--` overlay (`from_pack`). `AURA_GLASS_ICONS` still overrides. The same login also undid an accent change for a pack that follows the accent: the retune moved the key but only `install_icons` wrote the `icons` memo, so the old colour came back. `apply_icon_theme` writes it now. A full run or retune still sets the remembered pack; `--no-icons` is the answer that stops that too. Checked with a fixture `HOME` and a stubbed `gsettings`.
- **Super+V froze the desktop** — Copyous handed every copied image to St whole (it only shrank those over 4096px) as a CSS `background-image`. St decodes that on the main thread the first time it is painted, and opening the dialog paints every card, visible or not. Measured in a headless shell with a real history of 203 entries, 53 of them images: the first open stalled 2.7 s and took 640 MB. `patches/copyous-lazy-previews.patch` (`patch_copyous_extension`) has a separate `gjs` process make 640px copies and sets one only when its card comes within half a page of the visible part. The first open then stalled 0.3 s and took 30 MB, a scroll through the whole list 0.1 s at worst. It was still slow to appear, because every open styles, lays out and paints all visible cards, on screen or not. The list now opens with 15 cards and adds 15 whenever its end comes near (scroll, arrow keys; End shows them all), so `open()` and the first paint take 95 ms instead of 450 ms the first time and 17 ms instead of 115 ms later. A card's search result is kept in `matches`, apart from `visible`. GdkPixbuf's async loader was tried first and still blocked the shell for up to 235 ms an image. Deleting an image, file or link entry deletes the small copy of its image. Without a `gjs` command the cards still load lazily, but whole, and images over 4096px show no preview. An edited extension is only read at login.
- **Newest release row offered Install on the installed version** — when the checkout was a merge commit on main, `installed_commit` (`gui/aura_glass_settings.py`) read the whole history, where a merge does not count (it touches nothing its branch did not), so it returned the branch commit inside the merge. The Releases list is built on the first-parent line, where the merge is the row, so no row matched HEAD and `_tag_row` showed Install. `installed_commit` now walks `--first-parent`, like the list. `aura-glass-update-check` has no copy of this lookup (it compares `HEAD..tip` counts) and needed no change. `check-update-channel.py` and `check-update-check.sh` pass; `updates_snapshot` on the real checkout (v0.4.6+10, a merge) gives head equal to main's tip. Needs a live look at the Updates page.
- **An update could stamp the game mode add-on as installed when it was not, and never load a new controller** — `apply_game_mode_keep_apps` turned every refusal (game mode running, root declined or unreachable, copy failed) into a warning and a return of 0, so `run_update_part` stamped the `gamemode` part as current and the next update reported nothing stale: the new files never arrived, although the warning promised another try. The install, remove and apply functions now return 2 for "deferred, nothing done" and `run_update_part` skips the stamp on a 2 without failing the run (no full-install fallback). Separately, `enable --now` does not restart an active unit, so a new `combo.py` or `game-mode-combo.service` never reached a running controller until the next login; the install now compares both with the installed copies before overwriting them and `try-restart`s the unit when either changed. A run deferred after the copy leaves a `combo-restart-owed` note in `~/.local/state/game-mode-keep-apps/`, so the run that finishes still restarts; an undo that failed after taking the launcher out (swapfile still on) leaves `undo-owed` there, so the next removal runs undo again instead of deleting the user copy that holds it. Turning the add-on off (`--no-game-mode-keep-apps`, the settings app, `uninstall.sh`) stopped `game-mode-keep-apps.service` and so the running game; it now refuses while game mode runs, as the install side does, and clears the add-on's logs (`~/.local/state/game-mode-keep-apps/`) when it does remove it; the sound choice in `~/.config/game-mode-keep-apps/` stays, as before. `uninstall.sh` deleted the add-on's memo and stamp even when its removal was declined or failed, so a re-run called it a hand install and never removed the controller unit or user copy; they now stay until the removal succeeds. Joydesk: a user copy Aura Glass put in from the Extensions page on a pack that does not list Joydesk (it has the `joydesk-ref` memo) now receives pin bumps; a hand-made copy without the memo is left alone. A system-wide copy beside it is not a reason to skip: the user copy at the pin is how an update reaches the session. A failed Joydesk fetch no longer fails the post-install check (which sent the next `--update` to a full install), the dry run says "would install" instead of "installed", and the GTK wizard asks the Joydesk question in the text wizard's words. Checked with a fixture `HOME` and stubbed `sudo` and `systemctl` (deferred, running, restart and uninstall-retry cases); not run live.

## KI-52

**Steam games drop to about 10 FPS with Blur My Shell on**
([#29](https://github.com/DevWebeloper/aura-glass/issues/29)) (open; mitigated
2026-12-09)

**Symptom.** On the reporter's laptop (GNOME on an NVIDIA card, adaptive profile
`full`, all-apps window blur) Steam games run at about 10 FPS; turning Blur My
Shell off restores them.

**What is known.** In all-apps mode every window not on the block list is
blurred and made see-through by actor opacity, and one that covers its monitor
without the fullscreen flag holds unredirect off (`sync_scanout` in
`patches/blur-my-shell-static-maximized.patch`). Proton usually classes a game
`steam_app_<id>`, which `*steam*` covers, but the reporter's game came up as
`generalsonlinezh.exe`, which nothing matched; they had blocked it and two other
`.exe` classes by hand. The `full` profile never hands the game to the adaptive
worker, so nothing else turned its blur off.

**What is not known.** The logs do not show the cause. Steam recorded no game
during the minute Blur My Shell was off (2026-12-07 22:54–22:55), and the game
sessions after the reporter's hand block were as short as before it. Whether
the scanout hold, the blur, or something else costs the frames was not
measured.

**Mitigation.** `*.exe` is on the shipped block list (`APP_BLUR_BLOCK_DEFAULT`,
`core.ini`), so no Wine/Proton window is blurred by default.
`app_blur_offer_block` puts it on an existing machine's list once, on a real
run only, and records it in `app-blur-block-offered` so taking it off sticks;
an explicit `--app-blur-block` list is left as given. Checked with
`check-app-blur-lists.sh` and a fixture run of `apply_app_blur` (adaptive,
real, repeat, explicit empty). Not checked live.

Since 2026-12-10 (on main after v0.4.7), the `auto` profile (the Auto tile)
also turns blur off by itself while any window whose class is
`steam_app_<id>`, `steam_app_default`, `gamescope` or ends in `.exe` is open,
in front or not, and brings it back when that window closes (`GAME_CLASS` and
`open_window_classes` in `tools/aura_glass_adaptive.py`). The `full` profile
(Glass), the one the reporter used, does not do this. Checked with
`check-adaptive-worker.py`. Not checked live.

**Next.** A live run of the game with `--window-blur` off, then on with the game
blocked, then with `sync_scanout` disabled, would separate the three.
