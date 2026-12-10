# Architecture

How Aura Glass turns a command line into a themed desktop, and why it's built
this way. File-by-file detail is in [STRUCTURE.md](STRUCTURE.md). Every flag
and memo is in [CONFIG-REFERENCE.md](CONFIG-REFERENCE.md).

---

## 1. The shape of the system

```
 front ends                      the one resolver                         what it writes
 ──────────                      ────────────────                         ──────────────
 ./install.sh FLAGS ─┐
 setup wizard (GTK)  ├─ flags ─▶ install.sh ─ parse_flags ─ resolve ─┬─▶ ~/.config/aura-glass/   memos, mode drawers,
 text wizard         │           (+ lib/*.sh, tokens/tokens.sh)      │                          installed CSS copies, backups/
 settings app ───────┤                                               ├─▶ dconf  /org/gnome/shell/extensions/…
 adaptive worker ────┤  (--settings-only [--incremental] …)          ├─▶ gsettings (accent, themes, icons, cursor, font…)
 aura-glass-preview ─┘  (calls the same apply_* with PREVIEW_MODE=1) └─▶ bin/aura-glass-apply ─▶ 4 generated CSS targets
                                                                          (~/.themes/Aura-Glass/gnome-shell/gnome-shell.css,
 window menu "Blur This App" ─▶ aura-glass-operation app-blur ─▶           ~/.config/gtk-4.0/gtk.css + gtk-dark.css,
     aura-glass-preview app-blur ─▶ apply_app_blur                         ~/.config/gtk-3.0/gtk.css)
```

All project-owned writers run under one lock (`aura-glass-operation`, §10).
Nothing but `install.sh` and the `apply_*` functions in `lib/` decides what a
flag means. Every other program composes flags or calls those functions.

### Two kinds of run

| Run | Command | What it does | Needs |
|---|---|---|---|
| **Full install** | `./install.sh [flags]` | (progress window, after the GTK wizard or with `--progress-window`) → deps → base theme → extensions → icons → cursors → fonts → dconf preset → CSS → gsettings → extensions on/off → integrations (icon sync, GUI, update timer, Flatpak override, retired panel-blur unit removed, adaptive worker) → enable extensions → GDM (opt-in) → `verify_install` (the checklist) → `finish` (log out, from the window when it is open) | network; root only for deps, rounded-blur fallback, GDM |
| **Update** | `./install.sh --update` (what `bin/aura-glass-update` runs) | Only the parts out of date, in the full install's order, then `verify_install`. A failed check, a file no part claims, nothing recorded, or any other flag runs the full install instead. Asks for sudo only if a package is missing or the login screen is out of date, and for a logout only if an extension's files moved | network only for a part that fetches |
| **Retune** | `./install.sh --settings-only [flags]` | optional pack/font install if those flags were given → dconf preset → CSS → gsettings → icon sync → extensions on/off → remember mode → GUI, update timer, retired panel-blur unit removed, adaptive worker → GDM sync (if installed) | nothing. Offline, unprivileged, a few seconds |

`--settings-only` refuses to run unless `$CONF_DIR` and the theme directory
exist.

Three modifiers narrow a retune further. All three are internal protocols used
by the GUI and the adaptive worker:

| Modifier | Contract |
|---|---|
| `--incremental` | Classify the typed flags (`lib/steps-apply-plan.sh`) and run **only** the matching steps (`lib/steps-apply.sh`), plus any local part that is out of date (§ Parts, below). `--glass-mode`, any flag no class names, no narrow flag at all, or no record of what is installed falls back to the full retune. |
| `--plan-json` | With `--settings-only --incremental --dry-run`, print `{"schema_version":1,"actions":[…],"fallback_reason":…}` on stdout and exit. The settings window asks it for the pending flags (debounced, as a dry run) and shows the answer as the first row of the "N changes" popover: a quick apply and its steps, or a full reapply and why (`plan_summary`). `tools/check-incremental-apply.py` and `check-gui-flags.py` cover it. |
| `--adaptive-blur active\|restore` | Private to the adaptive worker. Requires `--settings-only --incremental`. Applies or removes a **transient** no-blur state without writing any memo (`remembering()` is false while it's set). |

`--deps-only` installs missing dependencies and exits. The settings window
hands it to a terminal because it needs `sudo`.

The game mode add-on (`gamemode/`) is an opt-in root step, `apply_game_mode_keep_apps`
in `lib/steps-gamemode.sh`. It runs only when `--game-mode-keep-apps` or
`--no-game-mode-keep-apps` was typed or a memo holds the answer, and the
resolver is typed flag, then memo, then nothing. Root is asked for in this
order: `sudo -n`, `sudo` where a terminal can ask for a password, `pkexec`, else
the command is printed for the user to run. `gamemode/install.sh --check-only`
needs no root and says first whether the machine can take it. The stamp
`game-mode-keep-apps-ref` (a hash of `gamemode/` minus `tests/`) decides
whether a rerun installs again. If nothing is typed at the prompt, the machine
is left as found and no stamp or "done" memo is written. When the step could not
do its work (game mode is running, root was declined or out of reach, a copy
failed) it returns 2: `run_update_part` then neither stamps the `gamemode` part
nor fails, so the next update tries again. Turning the add-on off is refused the
same way while game mode runs, because undo stops the game.

The add-on is experimental, and turning it off must leave the machine as it was
before. `gamemode/install.sh` backs up every file it replaces and records each
file and directory it adds in a manifest. `undo.sh` puts each backup back
atomically (copy beside, then `mv`), so a target is never missing. If any restore
fails, it removes nothing, keeps the manifest and exits 1, so the caller keeps
the user copy and the retry command still works. The user copy in
`~/.local/share/game-mode-keep-apps` loses only the files `gamemode/` ships;
anything else there stays. The combo unit is enabled only after the root part
succeeded. `uninstall.sh` removes the add-on only when Aura Glass installed it
(memo `1` or the stamp); a hand-installed add-on is left alone, with the undo
command printed.


### Parts: what an update and an Apply run

`lib/steps-apply-plan.sh` lists everything the full install does as parts
(`UPDATE_PARTS`) and `$C/installed-parts` holds a hash for each one, written only
after it succeeds. A part is out of date when its hash differs or
`update_part_present` finds what it installed gone.

A hash covers the part's entry functions and everything they reach (from
`declare -f`, so a comment changes nothing and a helper three calls down does),
the library variables those name, the files in `UPDATE_PART_FILES`, and for the
theme and extensions the GNOME version. Nothing can fall between parts unnoticed:

- A file no part claims and `UPDATE_IGNORED` does not name lands in `other`, and a
  change there runs the full install.
- A part that failed has no new stamp, so the next run tries it again.
- `verify_install` runs after every update, and a failed check runs the full install.
- `check-incremental-apply.py` fails if a step of the full sequence is outside a part
  or a tracked file is unaccounted for.

Installing the theme also selects the look and the login screen, because it puts
upstream's sheets back. Installing extensions also selects `enable`.

An Apply runs only `UPDATE_LOCAL_PARTS`, the steps a retune has always run, so it
stays offline and rootless. Anything else out of date goes in the plan's
`pending_update`, the popover names it, and the next update installs it.

Bump `UPDATE_PLAN_SCHEMA` to make every part out of date for a release that needs it.

---

## 2. Resolution: how a setting gets its value

This is the mechanism everything else defends.

```
  a flag typed on the command line                 highest
    ↓
  --glass-mode, for the sub-flags a mode owns      (apply_glass_mode)
    ↓
  the mode's drawer   $CONF_DIR/modes/<mode>/<key> (load_glass_mode_memos)
    ↓
  the top-level memo  $CONF_DIR/<key>              (resolution block in install.sh, or read inside apply_*)
    ↓
  the shipped default                              lowest
```

- **Parsing.** `parse_flags` in `install.sh` is a function, not a loop, because
  it runs twice: once over argv and once over whatever the setup wizard printed.
  Every flag sets its variable and usually an `*_EXPLICIT` twin. `_EXPLICIT`
  means "the user typed this, nothing may overrule it". `TYPED_FLAGS` records
  the raw argv for the incremental classifier.
- **Validation happens before anything is written.** The resolution block
  (`install.sh`, after `parse_flags`) reads memos, normalises
  (transparency → two-decimal fraction, clamped to 0.70–1.00), and `die`s on a
  bad accent, preset, pack, font, cursor size, button style or radius list.
- **Memos are written by the consumer.** Each `apply_*` / `install_*` writes its
  memo as its last step, guarded by `remembering()` (`lib/common.sh`).
  `remembering()` is false under `--dry-run`, under `PREVIEW_MODE=1` (live
  preview) and while `ADAPTIVE_BLUR` is set (transient adaptive state). That's
  what lets the preview and the adaptive worker call the real functions without
  changing what the next run resolves to.
- **Some keys resolve at the point of use** rather than in the block:
  `--window-buttons`, `--cursor-size`, `--titlebar-button-style`,
  `--quick-settings-size` and `--glass-style` read their
  memo inside their `apply_*`, so a run that dies early never records a value it
  didn't apply.

### Why front ends never resolve

The settings window sends **only the flags that changed**
(`Settings.flags_against`) and lets `install.sh` resolve the rest from memos.
The setup wizard sends a full flag list, but it only runs before an install.
Neither contains a copy of the precedence chain. Where a front end *must* know a
value before `install.sh` runs (radius bounds, preset rows), the duplicate has a
checker. See [CONSISTENCY.md](CONSISTENCY.md).

---

## 3. Glass modes

A mode is **not a new kind of setting**. It names a combination of flags
`install.sh` already has, and it owns a drawer that keeps that combination's own
tuning. `lib/steps-modes.sh` resolves a mode into flags and steps aside.

| Mode | `WANT_BLUR` | window / popup (and notification) blur | transparency seed | sheets |
|---|---|---|---|---|
| `frosted` (default) | 1 | on / on (each overridable) | the top-level memo, else **0**, so windows come out opaque (KI-18). The flagless resolver default is 0.90 | `shell-popup-blur`, `shell-notification-blur`, `gtk4-transparency` |
| `performance` | 0 | off / off | `1.00` (opaque) | `shell-80-solid` (opaque ladder); `gtk4-transparency` only if the level is below 1.00 |

- `VALID_GLASS_MODES="frosted performance"`. `resolve_glass_mode` takes
  `--glass-mode`, then infers it from typed flags (`--blur`/`--window-blur` →
  frosted, `--no-blur` → performance), then reads `$CONF_DIR/glass-mode`.
  Anything else, including the legacy names `solid` and `transparent`, leaves
  `GLASS_MODE` empty, and `remember_glass_mode` then records `frosted`.
- **Drawers** (`$CONF_DIR/modes/<mode>/`) hold `app-transparency`,
  `app-tint-color`, `shell-tint-color`, `app-blur-scope` and `popup-blur`, and
  under frosted `blur-strength`, `blur-brightness`, `popup-opacity` and each
  surface's `<surface>-blur-strength` and `<surface>-blur-brightness`
  (`surface_memo_read`, which also reads an older drawer's
  `window-brightness`/`popup-brightness`).
  - `seed_glass_mode` creates a drawer on first entry. Frosted seeds from the
    top-level memos; performance seeds opaque black.
  - `load_glass_mode_memos` copies the drawer into this run's variables where no
    flag was given.
  - `save_glass_mode_memos` writes this run's answers back. It's called from
    `remember_glass_mode`, which runs at the end of full runs and full retunes
    **but not on the narrow `--incremental` path** (see
    [KNOWN-ISSUES.md](KNOWN-ISSUES.md) KI-01).
- `--no-blur` **is** performance mode now. It also loads `dconf/solid.ini` on
  top of `core.ini`, but only when the preset itself is (re)loaded (§7).

### Legacy: `solid` and `transparent`

Older versions had more modes. `solid` stood the whole theme down: it wrote
`$CONF_DIR/styling-off`, reset gtk-theme and the shell theme, moved the four
targets aside, and disabled the project's extensions (recorded in
`modes/solid/disabled-extensions`). `transparent` was folded into frosted.
Both were removed (KI-15). What's left is a one-time migration,
`migrate_solid_era` (`lib/steps-migrate.sh`), run right after
`migrate_legacy_names` on every real run: a `solid` memo becomes `performance`
and `transparent` becomes `frosted`, `backups/*.stood-down` targets come back,
the recorded extensions are re-enabled, and the marker and both drawers go.
`check-migration.sh` case 8 covers it.

---

## 4. Adaptive performance (an overlay, not a mode)

```
top-bar menu (Aura Glass Helper)          aura-glass-adaptive.service (user)
  Auto / Glass / Lite                         loop every 2 s (AURA_GLASS_ADAPTIVE_INTERVAL)
        │ aura-glass-adaptive profile X           │ battery? GPU ≥80% ×3 (clears <65%; amdgpu busy file or Intel idle residency)? listed game fullscreen+focused?
        ▼                                         ▼
  $CONF_DIR/adaptive-profile  ◀── tools/aura_glass_adaptive.py (AdaptiveReducer: hysteresis, debounce)
                                          │ on a state change only
                                          ▼
   aura-glass-operation run -- install.sh --settings-only --incremental --adaptive-blur active|restore --yes
                                          ▼
                    apply_adaptive_blur (lib/steps-dconf.sh)
```

- **active.** `install.sh` resolves the run as a retune to Performance (same
  `WANT_*`, the performance drawer's tints and level), so it leaves the same
  sheets and keys as the Glass mode switch: it saves the keys a mode owns
  (`dconf/solid.ini`'s set: every component's blur switch and the OSD alpha) to
  `adaptive-performance/saved-mode-keys`, then runs `load_dconf` and
  `install_css`. It turns pipelines off *without* disabling the extension,
  because disabling BMS on GNOME 51 segfaults Mutter. `install_css` re-splices
  with `aura-glass-apply --reload-gtk`, which also reloads the shell theme so
  the sheet takes effect.
- **restore.** Writes the saved keys back, then runs the same two steps for the
  remembered mode (resolved from its drawer, so tints, level, popup and
  notification sheets and the radius preset come back as an ordinary Frosted
  install leaves them).
- It's transient: `remembering()` is false, so no top-level memo or drawer
  changes. State lives in `adaptive-performance/{active,reason}`.
- The service is enabled only while `WANT_BLUR=1`, i.e. in Frosted. In
  Performance it's disabled and `reason` is set to `no-blur`. The top-bar menu
  still works in Performance and calls the worker directly (KI-02).

---

## 5. The CSS pipeline

### Cascade by filename

`css/` holds numbered sheets. **The numeric prefix is the cascade order.** Later
sheets are meant to win at equal specificity.

```
shell:  00-flat → 10-quick-settings → 20-popup-menus → 30-notifications → 40-quick-toggles
        → 50-dialogs → 80-solid* → 90-density (generated) → popup-blur* → notification-blur*
gtk4:   00-flat → 10-fields → 20-buttons → 30-dropdowns → 40-containers → 50-window-controls
        → 60-controls → 70-surfaces → transparency* → window-controls-{adwaita|material|flat}*
gtk3:   gtk3-tweaks → gtk3-window-controls-{adwaita|material|flat}*
                                                         (* optional: installed or deleted by a flag)
```

Three places decide a sheet's fate, and only one is a glob. That's why
`tools/check-cascade.sh` exists:

| Place | Role |
|---|---|
| `install_css` (`lib/steps-css.sh`) | Copies `css/` into `$CONF_DIR` (glob for numbered sheets, explicit branches for optional ones). |
| `SHELL_SNIPPETS` / `GTK4_SNIPPETS` (`bin/aura-glass-apply`) | The ordered concatenation list. |
| `tools/preview-session.sh` | The headless preview harness's copy. |

An optional sheet is **installed or deleted**, never switched on at read time.
`aura-glass-apply` concatenates whatever it finds and can't know your flags.
`shell-quick-settings-compact.css` is one: `install_quick_settings_size`
installs it for `--quick-settings-size compact` and deletes it for `normal`,
and `SHELL_SNIPPETS` lists it last so it wins over the numbered shell sheets.

### Rewriting installed copies (never `css/`)

`install_css` copies fresh sheets every run, then rewrites the copies. `css/`
stays at the shipped `default` state so `check-tokens.sh` has one baseline.

| Step (`lib/steps-css.sh` unless noted) | Runtime helper | Owns |
|---|---|---|
| `install_transparency_css` | `tools/rescale-transparency.py` | every alpha in `gtk4-transparency.css`, rescaled from `TOKEN_APP_TRANSPARENCY_SHIPPED` (0.92) |
| `apply_app_tint_color` | `tools/apply-tint-color.py` | the colour translucent GTK grounds mix toward |
| `apply_shell_tint_color` | `tools/apply-shell-tint.py` | the hue of shell surfaces (lightness kept) |
| `apply_popup_transparency` | inline Python | popup alphas scaled by `--popup-opacity` (else the window level), solid-sheet alphas by the window level |
| `apply_notification_opacity` | `tools/apply-notification-opacity.py` | the alpha of the notification ground ladder, following the popup opacity |
| `apply_radius_css` | `tools/apply-radius-preset.py` (+ `tools/token_manifest.py`) | the eight radii across every installed sheet |
| `apply_blur_pipelines` (`lib/steps-dconf.sh`) | inline Python | every pipeline's blur radius and brightness, from `core.ini`'s values, per surface |

The tint rewriters own a literal's colour channels and the opacity rewriters own
its alpha, so they're order-independent. `shell-90-density.css` is generated per
display by `measure_logical_ppi` and `density_css`, plus the top bar height (`--panel-height`, default the theme's 40) snapped to
whole device pixels at the primary scale (`measure_primary_scale`, `panel_height_css`). Both depend on the
layout, so Aura Glass Helper re-runs them on `monitors-changed` and at start, through
`aura-glass-display-sync` and `--settings-only --refresh-display`; an unchanged result
splices to the same files and does not reload the shell.

### Splicing: `bin/aura-glass-apply`

- Four targets: the theme's `gnome-shell.css` and GTK4 `gtk.css`/`gtk-dark.css`
  are *flattened*; GTK3's `gtk.css` (the user's own file) is not. Each gets
  exactly one `/* >>> aura-glass BEGIN <<< */ … END` block. Legacy
  `tahoe-glass`/`tahoe-tweaks` blocks are stripped.
- **Flattening** rewrites the theme's own `box-shadow`, gradient and
  `text-shadow` values to `none` *where they're declared*, rather than fighting
  `!important` rules from outside.
- **Accent substitution** rewrites the theme's hard-coded blues to
  `-st-accent-color` in the shell and `@accent_bg_color` in GTK4, so GNOME's
  accent recolours everything live.
- **Publishing** goes through a temp file and `os.replace`, and identical output
  isn't rewritten (quiet apply). The shell reload happens only when the shell CSS
  changed: Aura Glass Helper's D-Bus `ReloadTheme` first, which has no trip through
  the default theme, then toggling User Themes for a Helper that doesn't have it yet. `--force-reload` forces it,
  `--no-shell-reload` suppresses it, and `--json` prints a machine-readable
  result.

---

## 6. Tokens and radius presets

`tokens/tokens.sh` is **sourced, not templated**. GTK4 `var()` fails at
computed-value time, St has no custom properties, and GTK3 predates them, so a
shared number has to be written literally in each file. The duplication is made
**checked** instead:

- each token's comment names every consumer,
- `tools/token_manifest.py` is that list in machine-readable form (and the
  radius writer uses it too),
- `tools/check-tokens.sh` fails, naming the exact file and line.

The tokens are eight radii (`TOKEN_RADIUS_{WINDOW,MENU,QUICK_SETTINGS,NOTIFICATION,DIALOG,POPUP,OSD,BUTTON}`),
six Blur My Shell sigmas and two transparency values. Radius presets are
`flat sharp adwaita soft medium default rounded` plus `custom` (eight values,
bounded per surface by `radius_bounds`). `pill` is a retired name that
`radius_preset_canonical` maps to `rounded`.

**Project rule:** a painted radius must equal the blur radius behind it, so
`apply_radius_css` (paint) and `apply_radius_dconf` (blur) always move
together. Since Blur My Shell v76 a blur's corner comes only from its
component's corner-radius key; no pipeline carries a `corner` effect. Overview
workspaces have no painted half: `apply_radius_dconf` sets their
`workspace-corner-radius` key from the window's token.

---

## 7. dconf and gsettings

`load_dconf` (`lib/steps-dconf.sh`):

1. Loads `dconf/core.ini` into `/org/gnome/shell/extensions/`. Then
   `dconf/solid.ini` on top when `WANT_BLUR=0`. `dconf/extras.ini` (other
   people's extensions) is never loaded, only merged (below), so settings the
   user made in them survive a fresh install and `--force`.
   **On an existing install the preset is not reloaded.** If a `repo-path` or
   `accent` memo exists and Blur My Shell already has `pipelines`, it skips the
   load to preserve the user's extension settings, unless `--force` is given.
   That's why a mode switch on an existing install never reloads `solid.ini`
   (KI-03). Instead `merge_dconf_preset` brings the preset's fixes over:
   a key is written when it is missing or still holds a value some release
   shipped (recorded in the `dconf-shipped` memo, seeded from git history),
   and kept when it holds anything else, since only the user can have put it
   there. `solid.ini`'s keys are left to `sync_mode_owned_keys`. Before the
   merge, `upgrade_bms_settings` moves an install still below Blur My Shell
   v76's `settings-version` (7), or one v76 has migrated itself, onto
   `core.ini`'s pipelines, version and component `pipeline` keys, and resets
   the legacy `sigma`/`brightness`/`customize` keys. Otherwise v76's own
   migration would turn each legacy sigma into a "Migrated dynamic blur"
   pipeline the writers below cannot reach.
2. Then always overlays the resolved flags: `apply_grain`, `apply_blur_pipelines`,
   `apply_popup_blur`, `apply_app_blur`, `apply_app_opacity`,
   `apply_radius_dconf`, `apply_glass_style`, `sync_osd_profile` and
   `refresh_bms_after_dconf`. The last one is skipped on GNOME ≥ 51, where
   toggling BMS crashes Mutter.

`apply_gsettings` writes `color-scheme=prefer-dark`, the accent,
gtk-theme/shell theme, icon theme, cursor theme/size, window buttons and font.
It also sets `org.gnome.shell disable-extension-version-validation=true`, and
resets Tiling Assistant's `maximize-with-gap` when no screen gap needs it
(`apply_tiling_maximize`).

`app_blur_literal` is the one place arbitrary user text (per-app wm_class
patterns) reaches dconf. `check-app-blur-lists.sh` round-trips it through
GLib's parser.

---

## 8. Extensions

Catalogued in `lib/steps.sh`:

| Tier | Contents |
|---|---|
| core | `user-theme@…` (from EGO), plus `blur-my-shell@aunetx` and `custom-osd@neuromorph` built from pinned commits, plus the first-party `aura-glass-blur@aura-glass.local` |
| `EXT_EXTRA_RECOMMENDED` (7) | Status Tray, Tiling Assistant, Hot Edge, Kiwi Menu, Copyous, Wiggly, Joydesk (built from a pinned commit by `install_joydesk`, GNOME 51 only, enabled only on a yes: `--joydesk`) |
| `EXT_EXTRA_ALL` (8) | the seven plus Restart To |
| `EXT_EXTRA_ADDED_LATER` | recommended extensions a remembered pack never offered; added to it on an update (`extension-catalog`) |
| `EXT_NO_AUTO_ENABLE` | empty right now. Joydesk is not in it: that array is the accent-from-wallpaper opt-in, and Joydesk has its own `joydesk` memo (`joydesk_choice`, `switch_off_joydesk`) |

`replace_appindicator` (`install_extensions`) removes AppIndicator Support, unasked,
once Status Tray is on disk and the pack has it. A retune installs nothing, so it
changes neither.

- Upstreams are **pinned by commit** (table in §12). A theme that changes under
  the CSS gives a half-applied look with no error.
- Blur My Shell is built from the pinned v78 tag, `66c7e7a282f6` (which has #1208, #1211,
  #1217 and #1218, once backported here, and builds its preferences UI into a
  GResource, #1220) and gets five patches: `blur-my-shell-subwindows.patch` (a blurred app's dialogs and tool palettes
  match through their transient-for app, its GTK application id and its title;
  ATTACHED and UTILITY frame types), then
  `blur-my-shell-full-size-buffers.patch` (the `full-size-buffers` key
  `--smooth-animations` sets), then `blur-my-shell-overview-fade.patch`
  (opening the overview fades the window blur out and leaving it fades the
  blur back in, each with the window content easing between opaque and its
  translucent opacity, over 200 ms; both used to switch in one frame; a
  touchpad swipe makes both follow how far open the overview is instead, so
  a held or reversed swipe keeps the blur in step with the fingers), then
  `blur-my-shell-static-maximized.patch` (a window covering its monitor is static
  and smaller ones dynamic, a crossing rebuilding the blur as the other type once
  an interactive resize or the overview's motion is over; `--maximized-blur dynamic`
  turns this off through its `maximized-static-blur` key; either type inhibits
  direct scanout while it covers its monitor, which would skip the blur). Each has its own stamp in `$C`. v73's overview,
  notification and panel-refit patches were dropped with v76, which was checked
  live without them, and its static-maximized patch with them until it came back
  re-cut. Custom OSD gets
  `custom-osd-gnome50.patch`. Copyous gets two small in-place fixes and
  `copyous-lazy-previews.patch` (`patch_copyous_extension`). Wiggly gets
  `wiggly-follow-cursor.patch` on its EGO download (`patch_wiggly_extension`).
  Tiling Assistant gets `tiling-assistant-monitor-guard.patch` and
  `tiling-assistant-unmaximize-tile.patch` on its EGO download, each checked
  and applied on its own (`patch_tiling_assistant_extension`).
  Status Tray gets its default icon effect and its theme lookup edited in place
  (`patch_status_tray_extension`, `patch_status_tray_icon_lookup`).
- `bin/aura-glass-ext` exposes the catalogue one UUID at a time
  (`list | install | remove | enable | disable | recommended | full`). The
  settings window's Extensions page is built from `aura-glass-ext list`.

### The first-party extension: `extensions/aura-glass-blur@aura-glass.local`

"Aura Glass Helper" for shell versions 48–51:

1. **Blur This App** in the window menu. It runs
   `aura-glass-operation app-blur --wm-class X --enabled 0|1`, which goes
   through the writer lock to `aura-glass-preview app-blur` and
   `apply_app_blur`, so the memo and dconf change together.
2. A **D-Bus bridge**, `io.github.DevWebeloper.AuraGlass` at
   `/io/github/DevWebeloper/AuraGlass`. Methods are `ListWindows`,
   `GetFocusState`, `GetFullscreen`, `SetWindowOpacity`, `RefreshOpacity`, `ReloadTheme`,
   `InspectOverviewState` and `AskGameMode` (opens the game mode question for a
   controller shortcut; false over a full-screen window or without a command
   that takes the answer); signals are `WindowsChanged` and `FocusChanged`.
   Unprivileged GTK apps on Wayland have no other way to see the window list
   and the fullscreen state. Both the settings app and the adaptive worker use
   it.
3. The **adaptive profile menu** (Auto / Glass / Lite), which calls
   `aura-glass-adaptive profile <p>`.

---

## 9. User services (`systemd/`, installed to `~/.config/systemd/user/`)

| Unit | Runs | Why |
|---|---|---|
| `aura-glass-icon-sync.service` | `aura-glass-icon-sync` | Icon packs ship `-Light`/`-Dark` variants and GNOME's key holds one name. This follows the light/dark preference, and leaves a theme that isn't the pack alone. |
| `aura-glass-gdm-sync.service` | `aura-glass-gdm-sync` | Pushes the wallpaper and primary monitor to GDM, updates the login screen's cursor and icons when they change (prompting via polkit if needed, or notifying if that fails), and warns at login when a package update has replaced the themed gresource (KI-30). Present only if GDM was themed or synced. |
| `org.gnome.Shell@.service` drop-in (`aura-glass-login-veil.conf`) | `aura-glass-login-veil` | Rebuilds a patched `layout.js` at each login — the greeter's picture over the first frame, dissolved in `_startupAnimationComplete` — and hands it to the shell through `G_RESOURCE_OVERLAYS`. The fade clears the `pending` flag; any mismatch or failed start falls back to the stock shell for a login. |
| `aura-glass-update-check.{service,timer}` | `aura-glass-update-check --notify` | Runs `git ls-remote` daily. Notifies once per release and never installs. |
| `aura-glass-adaptive.service` | `aura-glass-adaptive` → `aura_glass_adaptive.py` | Adaptive performance (§4). Enabled in Frosted only. |

`install_if_changed` makes these quiet: an unchanged unit or binary isn't
rewritten, and services aren't restarted.

---

## 10. Concurrency: one writer at a time

`bin/aura-glass-operation` → `tools/aura_glass_operation.py` takes an exclusive
`flock` on `~/.cache/aura-glass/operation.lock`. It waits up to 30 s
(`AURA_GLASS_OPERATION_TIMEOUT`), then runs the command with the descriptor
inherited (`AURA_GLASS_OPERATION_FD`), so nested writers see `held` and don't
deadlock.

- `install.sh` and `uninstall.sh` re-exec themselves under it, except for
  `--help` and `--dry-run`.
- `aura-glass-apply` re-execs under it.
- The adaptive worker and the window menu go through it.
- The live preview runs its operations under it, and `aura-glass-preview commit
  --session S -- install.sh …` makes Apply the step that ends a preview, or
  reverts on failure.

A full install holds the lock for minutes. A GUI Apply started during it fails
after 30 s instead of interleaving.

---

## 11. The GUI layer (summary; detail in [GUI.md](GUI.md))

- `gui/aura_glass_setup_wizard.py` runs **before** install. Its stdout is the
  flag list, one token per line. Exit 0 means answered, 2 means cancelled, and
  anything else falls back to the text wizard in `install.sh`.
- `gui/aura_glass_settings.py` runs **after** install and finds the checkout via
  `$CONF_DIR/repo-path`. Apply is
  `install.sh --settings-only --incremental --yes <changed flags>`, wrapped in
  `aura-glass-preview commit` when a preview is active.
- **Live preview** is `bin/aura-glass-preview` (`begin`/`set`/`apps`/`revert`/`status`/`commit`).
  It snapshots sheets, the BMS dconf subtree and memos, then calls the same
  `apply_*` with `PREVIEW_MODE=1`. Its hard rule is that **a preview never
  leaves a memo different from what it found.**

---

## 12. Pinned upstreams (`lib/steps.sh`)

| What | Repo | Pin |
|---|---|---|
| Base theme | kayozxo/GNOME-macOS-Tahoe | `6dfcd9d941e5` (installed as `Tahoe-Dark`, adopted as `Aura-Glass`) |
| Blur My Shell | aunetx/blur-my-shell | `66c7e7a282f6` (tag v78) + 5 patches |
| Custom OSD | neuromorph/custom-osd | `334ac17e9348` + GNOME 50/51 patch |
| Joydesk | DevWebeloper/joydesk | `JOYDESK_REF` in `lib/steps.sh`; its own `install.sh` runs per user |
| Colloid / Reversal / MacTahoe icons | vinceliuice, yeyushengfan258, vinceliuice | `c9e702beb96f` / `2c8122287e3b` / `b85923bb87f5` |
| Hatter icons | Mibea/Hatter | full SHA, shallow sparse fetch |
| AOSP cursors | Tech-Tac/aosp-cursors | release 1.3.1 + sha256 |
| Moga cursors | gnome-look.org/p/2302110 | release metadata resolved by `tools/moga_cursor.py` |
| Fonts | Inter 4.1 (sha256), MiSans (sha256 as notice; URLs unversioned), SF Pro mirror `8bfea09aa6f1` | |

Blur My Shell v76 is built the way its Makefile does: the component
stylesheets bundled into one `stylesheet.css` in its order, and every `src/`
directory but `styles/` packed. gnome-rounded-blur is no longer installed
(v76 rounds its blur in the Dual Kawase output pass); `--rounded-blur` and
`--no-rounded-blur` are accepted and ignored, and `uninstall.sh` still says
how to remove a library an older release put in `/usr`.

---

## 13. Naming and migration

The project was renamed from `tahoe-glass`. `lib/steps-migrate.sh` moves an old
`$CONF_DIR` (merging `backups/` carefully, since a wrong merge turns a clean
uninstall into a themed one) and adopts the theme directory. `aura-glass-apply`
and `uninstall.sh` still read both names. The theme is resolved **from disk**,
not from dconf, so fixtures with an overridden `HOME` never touch the real
user's database. The upstream installer writes `~/.themes/Tahoe-Dark` from a
string literal, so the theme is adopted after it runs (`adopt_theme_dir`).

---

## 14. Looks: save, load, undo

`lib/steps-look.sh`. A look is the memos that decide how the desktop is
dressed (colours, glass, corners, sizes, pace) as a text file. The format, the
flag rules and the included and excluded memos are in
[CONFIG-REFERENCE §1.5](CONFIG-REFERENCE.md).

Where it sits in a run, all under the lock `install.sh` already holds:

1. `look_flag` (in `parse_flags`) records the action. A load or undo sets
   `SETTINGS_ONLY`, `WANT_DEPS=0` and `ASSUME_YES`. `look_check_flags` dies on
   any other setting flag.
2. `look_snapshot_begin` registers the exit trap and, when `remembering()` is
   true and a `glass-mode` memo exists, collects the look as it stands.
3. `reset_remembered_choices` runs (never together with a look flag).
4. `look_handle`. Save writes the file and exits 0. A load or undo parses the
   file whole, keeps a raw copy of the look memos, replaces them, sets
   `GLASS_MODE` from the file with `GLASS_MODE_EXPLICIT=1`, and returns.
5. The run is now the ordinary `--settings-only` retune. The resolution block
   and every `apply_*` read the new memos as on any run, so a mode switch,
   the CSS and dconf work, and the live result are the ones a real switch
   gives. A load is the one place memos are written outside an `apply_*`; it
   does so before anything reads them, not instead of the resolver (rule 1).
6. `look_exit` (an exit trap, the first one, which hands the status on to the
   ones after it): after a load that did not reach `look_done` it puts the raw
   copy back and says so. Then, whether the run finished or not, it compares the
   look now with the look at the start, and only if they differ writes the start
   copy to `$C/backups/last-look`: an Apply cut off half way has changed the
   look too. It goes by `look_done`, not `$?`, because bash gives an EXIT trap
   `$?` 0 after SIGTERM.

Two consequences. A run that changes nothing keeps the older undo, so Undo
undoes the last real change. Undo and a load are themselves runs that change
the look, so undo twice is redo.

The apply functions that return early when no memo exists (`apply_grain`,
`apply_window_buttons`, `apply_cursor_size`) would leave the old value live
after a load removed its memo. `look_replace_memos` and `--reset` name each
memo they removed in `CLEARED_MEMOS`, and those functions ask `memo_cleared`
(`lib/steps-dconf.sh`) and put back what was there before. For the window
buttons and the grain that is a record, `$C/backups/<name>.before`, written by
the run that first chose them (`memo_first_chosen`, with `ADDED_MEMOS` for the
memos a load added), because the value may be one the user set by hand or one
Blur My Shell ships. Without a record, and for the cursor size, it is the
default. See KI-49.

The file is outside input. `look_parse` is the security boundary: every key
must be in `LOOK_KEYS` and every value must match its regex and range before
the first memo moves.
