# Structure and maps

Four maps of the same project:

1. [Repository map](#1-repository-map): every file, and what it is.
2. [Installed map](#2-installed-map): where each repo file lands on a user's machine.
3. [Call map](#3-call-map): which program runs which.
4. [Ownership map](#4-ownership-map): which function writes which piece of state.

For "which file draws this button / owns this setting", use
[FEATURE-MAP.md](FEATURE-MAP.md).

---

## 1. Repository map

### Top level

| Path | What it is |
|---|---|
| `install.sh` | Entry point. Lock re-exec, sources `lib/` and `tokens/`, flag parsing (`parse_flags`), the GUI/text setup wizard, the resolution block, and orchestration of a full install or a `--settings-only` retune. |
| `uninstall.sh` | Reverses an install in scopes: base, `--extensions`, `--assets`, `--gdm`, `--gdm-monitors`, `--all`. Interactive by default. |
| `README.md` | The user document. |
| `CLAUDE.md` / `AGENTS.md` / `llms.txt` | Instructions and an index for AI agents. |
| `CONTRIBUTING.md` | The short contributor guide. |
| `LICENSE` | MIT. |
| `wallpapers/` | Bundled wallpapers (JPEG). `install_wallpapers` copies them and lists them in Settings > Appearance; it never sets one. |
| `gamemode/` | The experimental CachyOS game mode add-on ("keep apps open"): root `install.sh` and `undo.sh` (the user comes from `--user`, `$SUDO_USER` or `$PKEXEC_UID`; `install.sh --check-only` needs no root), the controller combo (`combo.py`, View + Menu) and its user unit `game-mode-combo.service`, `end-gnome.sh`, `check.sh`, `watch.sh`, `files/`, its own `README.md` and its own `tests/`. Installed only by an opt-in step, `apply_game_mode_keep_apps`; Aura Glass never runs it without a yes. |
| `symbols/lucide/` | System icons under GNOME's names, from Lucide (ISC, `LICENSE` beside them) with strokes turned into filled outlines, because symbolic recolouring works on fills. `write_system_icons` copies them into the overlay themes. |
| `.gitignore` | Ignores preview screenshots, `__pycache__`, IDE files, `.agents/` and `*.code-workspace`. |

### `lib/`: the steps (sourced by `install.sh`; definitions only)

| File | Owns |
|---|---|
| `common.sh` | Output helpers (`step info ok warn skip die`, which call the progress hooks), `add_exit_trap`, `run` (dry-run aware), `install_if_changed`, `remembering`, `confirm`/`confirm_always`, `backup_once`, `gsettings_backup_once`/`gsettings_original`, pinned fetchers (`clone_pinned`, `clone_pinned_sparse`, `fetch_tarball_pinned`, `fetch_zip_pinned`), `gnome_major`, `monitor_count`, `multi_monitor_detected`, `prompt_logout`, patch stamps. |
| `distro.sh` | `detect_distro` (arch/fedora/debian/suse), `missing_cmds`, `install_deps`, the GUI toolkit probe and hints, `pkg_owner`/`pkg_remove_cmd`, `ensure_aur_helper`. |
| `steps.sh` | Upstream pins, paths (`CONF_DIR`, `EXT_DIR`, `SRC_CACHE`, `BACKUP_DIR`), extension arrays and `ext_description`, `preflight`, `install_theme`, `finish`. **Sourced first**, because flag parsing reads `CONF_DIR`. |
| `steps-migrate.sh` | Moving from `tahoe-glass` to `aura-glass`: `migrate_legacy_names`, `merge_backups`, `adopt_theme_dir`, `sweep_theme_orphans`. The one-time solid-era migration, `migrate_solid_era`. |
| `steps-look.sh` | Saving, loading and undoing a look: `LOOK_KEYS` (every key with its value regex), `look_parse` (checks a file whole), `look_collect`/`look_render`, `look_save`, `look_handle` (called by `install.sh` after `reset_remembered_choices`), `look_replace_memos`, the raw stash and its restore, `look_snapshot_begin`/`look_exit` (the undo snapshot `$C/backups/last-look`). Sourced after `steps-migrate.sh`. |
| `steps-extensions.sh` | EGO installs, the pinned BMS and Custom OSD builds plus patches, `install_joydesk` (pinned Joydesk, GNOME 51 only) with `joydesk_choice`, `switch_off_joydesk` and `ext_unsupported_here`, the first-party extension (`install_aura_ext`), enable/queue helpers, `refresh_bms_after_dconf`, `disable_retired_extensions`. |
| `steps-assets.sh` | Icon packs (Colloid, Reversal, Hatter, MacTahoe) and accent mapping (`icon_base`, `accent_to_*`); pointers (Adwaita, AOSP, MacTahoe, Moga, original); `install_wallpapers`. |
| `steps-fonts.sh` | `--font` installs: Inter, MiSans (Latin + Arabic), SF Pro. |
| `steps-modes.sh` | Glass modes: `resolve_glass_mode`, `apply_glass_mode`, the drawers (`seed_glass_mode`, `load_glass_mode_memos`, `save_glass_mode_memos`), `remember_glass_mode`. |
| `steps-css.sh` | `install_css` and the rewriter wrappers (transparency, tints, popup transparency, notification opacity, radius), `install_window_control_style`, `install_quick_settings_size`, display density (`measure_logical_ppi`, `density_css`), top bar height for the scale (`measure_primary_scale`, `panel_height_css`). |
| `steps-dconf.sh` | `load_dconf` and every `apply_*` that writes a dconf/gsettings key: radii, pipelines, app blur and lists, popup blur, grain, `apply_blur_pipelines` (every blur amount and brightness), `apply_adaptive_blur`, window buttons, cursor theme/size, accent, Moga variants, `apply_gsettings`, `apply_font`. |
| `steps-integration.sh` | `install_icon_sync`, `flatpak_override`, `remove_panel_blur_unit` (retired service), `install_adaptive_performance`. |
| `steps-gdm.sh` | Login screen theme, cursor and icons, wallpaper generation, monitor sync, and the GDM sync unit (all opt-in, root). |
| `steps-gamemode.sh` | `apply_game_mode_keep_apps`: the opt-in root step that installs or undoes `gamemode/`. The stamp `game-mode-keep-apps-ref` decides whether a rerun does anything. |
| `steps-gui.sh` | `install_gui` (settings window, launcher, preview, desktop entry, icon, the `repo-path` memo), `install_first_open_autostart`, `install_update_check`. |
| `steps-wizard.sh` | `run_setup_wizard`, which runs the GTK wizard and reads its flags back. |
| `progress.sh` | The progress window's side of a full install: `progress_begin` (tee to the log, launch the window), `progress_plan`/`progress_choices`/`progress_start`/`progress_end`/`progress_skip`, `progress_finish`, the `progress_note`/`progress_wait`/`progress_resume` hooks `common.sh` calls as no-ops otherwise, and `verify_install` (the checklist, also `--verify`). Sourced last. |
| `steps-apply-plan.sh` | The incremental classifier (`select_apply_actions`), the parts table and what is out of date (`select_update_parts`), and the update's runner (`run_selective_update`). |
| `steps-apply.sh` | The settings app's Apply (`run_incremental_apply`): runs the classified actions only, and the login-screen look sync (`sync_gdm_look_only`) once at the end. |

### `tokens/`

| File | Owns |
|---|---|
| `tokens.sh` | Every number written in more than one place: 8 radii, 6 BMS sigmas, `TOKEN_APP_TRANSPARENCY_SHIPPED` (0.92), `TOKEN_APP_TINT` (45). Also the radius presets (`radius_preset_values`, `radius_preset_canonical`, `radius_bounds`, `radius_preset_matches_shipped`). Each token's comment lists its consumers. |

### `css/`: stylesheets (the `NN-` prefix is the cascade order)

| Shell (St) | GTK4 | GTK3 |
|---|---|---|
| `shell-00-flat` panel, translucency ladder, flattening | `gtk4-00-flat` shared ladder | `gtk3-tweaks` everything GTK3 |
| `shell-10-quick-settings` QS sliders | `gtk4-10-fields` entries, spin buttons | `gtk3-window-controls-{adwaita,material,flat}` one, by style |
| `shell-20-popup-menus` menus, date menu | `gtk4-20-buttons` labelled buttons, suggested/destructive | |
| `shell-30-notifications` banners, history cards | `gtk4-30-dropdowns` dropdowns, combo rows | |
| `shell-40-quick-toggles` toggles, switches | `gtk4-40-containers` boxed lists, cards, rows | |
| `shell-50-dialogs` modal, auth, end-session dialogs | `gtk4-50-window-controls` base titlebar buttons ("minimal") | |
| `shell-80-solid` opaque ladder (Performance / `--no-blur`) | `gtk4-60-controls` switches, checks, radios, sliders | |
| `shell-popup-blur` popup alphas over real blur | `gtk4-70-surfaces` surfaces, Nautilus status, sidebars | |
| `shell-notification-blur` notification alphas over real blur | `gtk4-transparency` translucent windows (rescaled, tinted) | |
| *(generated)* `shell-90-density` panel icon scale and top bar height for this display | `gtk4-window-controls-{adwaita,material,flat}` one, by style | |
| `shell-quick-settings-compact` tighter Quick Settings (optional, only for `--quick-settings-size compact`, spliced last) | | |
| `gdm-auth-menu` login screen session menu (login theme only, appended by `install_gdm`) | | |

### `dconf/`

| File | Loaded |
|---|---|
| `core.ini` | Blur My Shell (pipelines, every component, sigmas, radii, app lists) and Custom OSD. Loaded on a fresh install or with `--force`, and skipped on an existing install (see ARCHITECTURE §7). |
| `solid.ini` | On top of core when `WANT_BLUR=0`: every BMS component's `blur=false`, plus OSD alpha. |
| `extras.ini` | Vitals, Hot Edge, Status Tray, Wiggly settings, when extras are wanted. |

### `patches/`

| Patch | Target |
|---|---|
| `blur-my-shell-subwindows.patch` | BMS: applied first. Blur a blurred app's dialogs and tool palettes too by matching both class and `title:` entries up the transient-for chain (ATTACHED and UTILITY frame types are upstream since v77 and v78) |
| `blur-my-shell-full-size-buffers.patch` | BMS: a `full-size-buffers` key that keeps blur textures at their largest size, never shrunk or freed while the actor hides, instead of reallocating them as an animation starts (`--smooth-animations`) |
| `blur-my-shell-overview-fade.patch` | BMS: opening the overview fades the window blur out and leaving it fades it back in, the window content easing with it (200 ms each way); both used to switch in one frame. During a touchpad swipe both follow how far open the overview is instead, so a held or reversed swipe keeps them in step with the fingers. Clone captures are kept per 1.25x size step, so the zooming previews reuse textures instead of allocating one per frame |
| `blur-my-shell-static-maximized.patch` | BMS: a window covering its monitor (maximized both ways, fullscreen, or sized over the work area) gets static blur and smaller ones dynamic, instead of one type for all; `static-blur=true` still makes every window static. Its `maximized-static-blur` key turns that off (the window stays dynamic), and while on the static window uses pipeline `maximized`. A crossing rebuilds the blur as the other type, after an interactive resize or the overview's motion if one is under way. While a blurred window covers its monitor, Mutter's direct scanout is inhibited, since a scanned-out window skips its blur and shows solid gray |
| `blur-my-shell-osd-corners.patch` | BMS: applied last. A `popup/osd-window-rounded-corners` key of its own for the volume and brightness popup, so `--osd-style tab` blurs flat top corners under its painted ones while every other popup stays round; `apply_osd_style` writes it |
| `custom-osd-gnome50.patch` | Custom OSD on GNOME 50/51 |
| `copyous-lazy-previews.patch` | Copyous: image cards show a 640px copy made by a separate `gjs` process (cached in `~/.cache/copyous@boerdereinar.dev/previews`, deleted with the entry), and load it only when the card comes near the visible part of the list. The list opens with 15 cards and adds more as its end comes near |
| `wiggly-follow-cursor.patch` | Wiggly: measure the pointer in logical pixels before every shake, grow and shrink about its hotspot, follow the cursor theme itself (`theme.js`), and magnify the shape on screen: the theme's busy loop played, else the static shape named by its pixels and drawn from its largest frame or SVG. The magnified copy is hidden from pick, so a drop in the overview finds what is under it (KI-41) |
| `tiling-assistant-monitor-guard.patch` | Tiling Assistant 56: `Util.safeWorkArea()` checks a monitor index against Mutter's own monitor count before `Meta.Window.get_work_area_for_monitor()`, which is a fatal assert in Mutter for a monitor that is gone. Five window calls use it; a gone monitor skips the operation instead of aborting GNOME Shell (KI-51) |
| `tiling-assistant-unmaximize-tile.patch` | Tiling Assistant 56: `tile()` re-sends `move_resize_frame` after the one-way maximize flag of a half tile when the window was maximized, because on GNOME 51 that flag snaps a just-unmaximized window back to its stale full-size frame. A maximized window picked in the Tiling Popup (or tiled by keybinding) now lands in the half (KI-53). Applied after monitor-guard, each checked on its own |

### `bin/`: commands (most installed into `~/.local/bin`)

| Command | Purpose | Installed by |
|---|---|---|
| `aura-glass-apply` | Splice installed sheets into the 4 targets (flatten, accent swap, atomic publish, shell reload). `--json`, `--force-reload`, `--no-shell-reload`. | `install_css` |
| `aura-glass-operation` | The writer lock: `run -- CMD…`, `held`, `app-blur --wm-class X --enabled 0\|1`. | `install_css` |
| `aura-glass-display-sync` | Run by Aura Glass Helper on a layout change: `install.sh --settings-only --refresh-display` from the recorded checkout. | `install_css` |
| `aura-glass-preview` | Live preview: `begin`, `set`, `apps`, `revert`, `status`, `commit --session S -- CMD`, and `app-blur` (window-menu writer). | `install_gui` |
| `aura-glass-settings` | Launches the settings window (`AURA_GLASS_GUI` overrides it with a checkout). | `install_gui` |
| `aura-glass-open-once` | First-login autostart: removes its own `.desktop` file, then opens the settings window. | `install_first_open_autostart` |
| `aura-glass-ext` | Extension catalogue: `list`, `install`/`remove`/`enable`/`disable UUID`, `recommended`, `full`. | not installed; run from the checkout |
| `aura-glass-update-check` | Compare the checkout with the remote's tags or branch. `--notify` is used by the timer. | `install_update_check` |
| `aura-glass-update` | Put the checkout on a release tag or a branch tip (stash edits, back up diverged commits), then run `install.sh --gui`. `--no-install` switches only. What the Updates page's Install runs. | `install_update_check` |
| `aura-glass-icon-sync` | Follow light/dark with the icon variant (service). | `install_icon_sync` |
| `aura-glass-gdm-sync` | Push wallpaper and monitors to GDM (service, `--once`), plus one wallpaper per saved layout in `/usr/share/backgrounds/aura-gdm.d`. | `install_gdm_sync_unit` |
| `aura-glass-gdm-layout` | At boot, as `nobody`, copy the `aura-gdm.d` wallpaper for the connected outputs over the login wallpaper. Installed to `/usr/local/libexec`, run by the system unit `/etc/systemd/system/aura-glass-gdm-layout.service`. | `install_gdm_layout_unit` |
| `aura-glass-login-veil` | At login, overlay a patched layout.js that shows the login picture on the first frame and dissolves it into the desktop (drop-in). | `install_gdm_sync_unit` |
| `aura-glass-adaptive` | Launcher for `aura_glass_adaptive.py`: no args runs the loop; also `profile auto\|full\|performance` and `refresh`. | `install_adaptive_performance` |

### `gui/`

| File | What |
|---|---|
| `aura_glass_setup_wizard.py` | First-run GTK wizard. Prints flags on stdout. |
| `aura_glass_install_progress.py` | A full install's progress window: the setup a wizard run resolved, bar, steps, checks, "Why?" per step and check, "Check again" (`install.sh --verify`), log out. Reads `$CONF_DIR/last-install/`. |
| `aura_glass_settings.py` | The settings app (~7,000 lines): `Settings` (state read from memos), `flags_against`, the `Window` pages, `ShellBridge` (D-Bus client), terminal spawning, update logic. |
| `preview_queue.py` | `PreviewQueue`: one active preview operation plus one replaceable pending one. Apply, Revert and Close take priority. |
| `wallpaper_palette.py` | The tint picker's colour work, stdlib only: OKLCH, a model of what each surface does to a tint, wallpaper clustering, XML slideshows, and the three rows of suggestions. |
| `icons/io.github.DevWebeloper.AuraGlassSettings.svg` | App icon (also the README logo). |
| `samples/` | What the setup wizard shows of fonts and packs it hasn't installed yet: outlines of text, each pointer pack's arrow file, each icon pack's drawings, `render_samples.py` to rebuild them, and `NOTICE.md` for whose they are. Read from the checkout, not installed. |

### `extensions/aura-glass-blur@aura-glass.local/`

`extension.js`, `metadata.json` and `game-mode-pad.svg` (the game mode
dialog's picture of a pad, recoloured to the shell's accent when shown). This is "Aura Glass Helper": Blur This App,
the D-Bus bridge, the adaptive profile menu, the game mode button, the window,
notification and menu animation speeds, and the fullscreen transition. Shell versions 48–51.

### `systemd/`

`aura-glass-icon-sync.service`,
`aura-glass-gdm-sync.service`, `aura-glass-update-check.service` + `.timer`,
`aura-glass-adaptive.service`,
`org.gnome.Shell@.service.d/aura-glass-login-veil.conf` (drop-in).

### `tools/`: three different kinds of file

**A. Runtime helpers.** Part of the theme. `lib/` and `bin/` call them on every
install or retune. Don't move or rename one without updating its callers.

| Helper | Called from |
|---|---|
| `rescale-transparency.py` | `install_transparency_css` |
| `apply-tint-color.py` | `apply_app_tint_color` |
| `apply-shell-tint.py` | `apply_shell_tint_color` |
| `apply-notification-opacity.py` | `apply_notification_opacity` |
| `apply-radius-preset.py` | `apply_radius_css` (imports `token_manifest.py`) |
| `token_manifest.py` | `apply-radius-preset.py`, `check-tokens.sh` |
| `moga_cursor.py` | `install_moga_cursors` (resolves official release metadata, rebuilds the busy cursors (a small Material-style spinner) and the copy, link, menu, help and no-drop cursors (a flat glyph badge) as the full pointer with that mark off its top-right edge, and the round X, what's-this and not-allowed cursors as flat discs in the pointer's material, all in the pointer's border colour) |
| `aura_glass_operation.py` | `bin/aura-glass-operation` (copied to `~/.local/share/aura-glass/`) |
| `aura_glass_adaptive.py` | `bin/aura-glass-adaptive` (copied to `~/.local/share/aura-glass/`) |

The rewriters run **from the checkout** (`$REPO_ROOT/tools/…`), so every retune
needs the checkout recorded in `$CONF_DIR/repo-path` to still exist. Only the
two workers and the apply command work without it.

**B. Hermetic checks.** These use fixture `HOME`s, temp dirs, stubs and
`--dry-run`, and are safe to run anywhere: `check-tokens.sh`, `check-cascade.sh`,
`check-radius-preset.sh`, `check-glass-modes.sh`, `check-migration.sh`, `check-ext-catalogue.sh`,
`check-app-blur-lists.sh`, `check-update-check.sh`, `check-adaptive-installer.sh`,
`check-overview-blur.sh`, `check-gui-flags.py`, `check-wizard-flags.py`,
`check-gui-radius.py`, `check-terminal-spawn.py`, `check-update-channel.py`,
`check-preview-queue.py`, `check-operation-recovery.py`,
`check-apply-publication.py`, `check-integration-reconcile.py`,
`check-incremental-apply.py`,
`check-apply-feedback.py`, `check-adaptive-worker.py`,
`check-apply-lifecycle.py`. Plus the hook: `hooks/pre-commit` and
`install-hooks.sh`.

**C. Live-session tools.** These touch the real desktop, the real `HOME` or
the GPU. **Agents never run these.** Humans only: `preview.sh`,
`preview-session.sh` (never directly), `preview-shot.py`,
`preview-extensions.py`, `preview-driver/`, `gpu-live.sh`, `gpu-sample.py`,
`check-preview.sh` and `check-shots.py`.

### Not part of the product

| Path | What |
|---|---|
| `docs/` | This documentation, plus historical `superpowers/` design records and upstream PR drafts in `pull-requests/`. |
| `packaging/aur/` | `PKGBUILD`, `.SRCINFO`, `aura-glass.install` and a submission guide (with known issues, KI-13). |
| `.github/` | `release-assets.yml` (tarball and zip on release), `traffic-tracker.yml` plus `scripts/update_traffic.py` (badge JSON in `badges/` and `traffic/` on the `stats` branch, not main). |
| `screenshots/*.webp`, `screenshots/showcase.gif` | README screenshots (click-through thumbnails) and the looping slideshow built from them. |
| `screenshots/preview/` | Preview harness output (git-ignored). |
| `.claude/` | Local `scene.py` GTK render helper and its README. Untracked, but not git-ignored. |
| `.agents/`, `.superpowers/`, `.idea/`, `*.code-workspace` | Local agent and IDE state (ignored). |

---

## 2. Installed map

```
~/.themes/Aura-Glass/                         base theme (adopted from Tahoe-Dark); gnome-shell.css spliced
~/.config/gtk-4.0/gtk.css, gtk-dark.css       libadwaita override from the base theme; spliced + flattened
~/.config/gtk-3.0/gtk.css                     user CSS; spliced (not flattened)
~/.config/aura-glass/                         $CONF_DIR
  ├─ <memos>                                  one value per file (CONFIG-REFERENCE.md)
  ├─ modes/{frosted,performance}/             per-mode drawers
  ├─ adaptive-performance/                    active, reason, saved-mode-keys
  ├─ backups/                                 <name>.orig | <name>.absent | reset-<time>/ | last-look
  ├─ shell-*.css gtk4-*.css gtk3-*.css        installed, rewritten copies of css/
  ├─ extension-overrides.css                  aura-glass-apply's copy of the rules that style other
  │                                           extensions' surfaces; the Helper loads it as an extension sheet
  └─ preview-active, preview-backup/          only while a live preview is open
~/.local/bin/                                 aura-glass-{apply,operation,preview,settings,open-once,update-check,
                                              icon-sync,gdm-sync,adaptive}  (+ tahoe-glass-apply symlink)
~/.local/share/aura-glass/                    gui/ (settings window, preview_queue.py, wallpaper_palette.py),
                                              aura_glass_{operation,adaptive}.py
~/.local/share/applications/io.github.DevWebeloper.AuraGlassSettings.desktop
~/.local/share/icons/hicolor/scalable/apps/io.github.DevWebeloper.AuraGlassSettings.svg
~/.local/share/gnome-shell/extensions/        user-theme, blur-my-shell, custom-osd, aura-glass-blur, joydesk, extras
~/.local/share/icons/, ~/.icons/              icon and pointer packs
~/.local/share/icons/Aura-Lucide--<pack>/     system icon overlays from --system-icons
~/.local/share/fonts/aura-glass/              fonts from --font
~/.local/share/backgrounds/aura-glass/        wallpapers/ copies
~/.local/share/gnome-background-properties/aura-glass.xml   lists them in Settings > Appearance
~/.config/systemd/user/aura-glass-*.service|timer
~/.local/share/game-mode-keep-apps/           gamemode/ minus tests/ (combo.py, end-gnome.sh, check.sh, watch.sh, files/)   only with --game-mode-keep-apps
~/.config/systemd/user/game-mode-combo.service   the combo's user unit (same)
~/.local/bin/switch-to-gamescope, game-mode-sound   the Helper's switch command and the add-on's sound command (same)
/usr/local/lib/game-mode-keep-apps/           launcher, root-hook, freezer, bin/   (same, root)
/etc/systemd/system/game-mode-keep-apps.service, /etc/polkit-1/rules.d/50-game-mode-keep-apps.rules, /swap/game-mode.swapfile   (same, root)
~/.config/autostart/aura-glass-open-once.desktop   (until the first login spends it)
~/.config/environment.d/aura-glass.conf       only with --smooth-animations
~/.cache/aura-glass/src/                      pinned upstream checkouts ($SRC_CACHE)
~/.cache/aura-glass/operation.lock            the writer lock
~/.cache/aura-glass/gdm-rebuild.lock          one login theme rebuild at a time (+ gdm-rebuild-tried)
/usr/share/gdm/…, /etc/…                      only with --gdm / --gdm-monitors (root)
```

---

## 3. Call map

```
install.sh ──(not --help/--dry-run)──▶ aura-glass-operation run -- install.sh …
  ├─ run_setup_wizard ─▶ python3 gui/aura_glass_setup_wizard.py --repo R [--gdm-present]  (stdout = flags)
  ├─ progress_begin ─▶ setsid python3 gui/aura_glass_install_progress.py --dir $CONF_DIR/last-install  (reads events + log)
  ├─ look_snapshot_begin, reset_remembered_choices, look_handle ─▶ (--save-look ends here; a load or undo moves the memos and carries on as the retune)
  ├─ install_css ─▶ tools/{rescale-transparency,apply-tint-color,apply-shell-tint,
  │                       apply-notification-opacity,apply-radius-preset}.py
  │              └▶ ~/.local/bin/aura-glass-apply ─▶ (lock already held) splice 4 targets
  ├─ load_dconf ─▶ dconf load; apply_* (inline Python)
  ├─ install_cursors ─▶ tools/moga_cursor.py (Moga only)
  ├─ apply_game_mode_keep_apps ─▶ gamemode/install.sh --user $USER | gamemode/undo.sh  (root; opt-in, stamped)
  └─ install_{gui,update_check,icon_sync,adaptive_performance} ─▶ systemctl --user …

aura_glass_settings.py
  ├─ Apply ─▶ PreviewQueue ─▶ [aura-glass-preview commit --session S --] install.sh --settings-only --incremental --yes FLAGS
  ├─ sliders ─▶ aura-glass-preview begin|set|apps|revert
  ├─ Extensions page ─▶ bin/aura-glass-ext list|install|remove|enable|disable
  ├─ root steps, repair, reinstall, update ─▶ a real terminal running install.sh / uninstall.sh
  └─ ShellBridge ─▶ D-Bus io.github.DevWebeloper.AuraGlass (ListWindows, GetFocusState, SetWindowOpacity …)

Aura Glass Helper (extension.js)
  ├─ window menu ─▶ aura-glass-operation app-blur ─▶ aura-glass-preview app-blur ─▶ apply_app_blur
  └─ profile menu ─▶ aura-glass-adaptive profile P ─▶ sample(force) ─▶ install.sh --adaptive-blur …

aura-glass-adaptive.service ─▶ aura_glass_adaptive.py loop ─▶ (D-Bus focus/fullscreen, /sys battery, DRM busy)
                              └▶ aura-glass-operation run -- $CONF_DIR/adaptive-install --settings-only --incremental --adaptive-blur …
```

---

## 4. Ownership map

Who writes what. When two writers own the same thing, they must agree. That's
the subject of [CONSISTENCY.md](CONSISTENCY.md).

| State | Written by | Read by |
|---|---|---|
| Top-level memos | the `apply_*`/`install_*` that consumes the setting (guarded by `remembering`) | `install.sh` resolution, `Settings()` in the GUI, `aura-glass-preview`, adaptive restore (fallback) |
| Mode drawers `modes/<mode>/*` | `seed_glass_mode`, `save_glass_mode_memos` (full runs only) | `load_glass_mode_memos`, `Settings()` (tints, levels), `apply_adaptive_blur restore` |
| `glass-mode` | `remember_glass_mode` | `resolve_glass_mode`, `Settings()`, `apply_adaptive_blur` |
| `app-blur-allow` / `-block` | `apply_app_blur` (installer, preview `app-blur`, window menu) | the same, plus `Settings()` |
| `app-blur-block-offered` | `apply_app_blur` (real runs only, via `app_blur_offer_block`) | the same |
| `adaptive-profile` | `aura-glass-adaptive profile`, `install_adaptive_performance` (seed `auto`) | worker, extension menu |
| `adaptive-fullscreen-apps` | settings app (Per-app blur → games) | worker |
| `adaptive-performance/*` | worker (`active`, `reason`), `apply_adaptive_blur` (`saved-mode-keys`) | worker, extension, `install_adaptive_performance` |
| `repo-path` | `install_gui` (only when the GUI is installed) | settings app, preview, update check, adaptive worker (fallback) |
| `adaptive-install` | `install_adaptive_performance` | adaptive worker |
| `game-mode-keep-apps` memo, `game-mode-keep-apps-ref` stamp | `apply_game_mode_keep_apps` (the memo only when the flag was typed; the stamp after a successful root install) | `install.sh` resolution, `Settings()` (memo, else the installed launcher), the next run (stamp against the repo's `gamemode/` hash) |
| The add-on's root files (`/usr/local/lib/game-mode-keep-apps`, `/etc/…`, swap file) | `gamemode/install.sh` and `gamemode/undo.sh`, run by `apply_game_mode_keep_apps` | the add-on, the Helper (through `switch-to-gamescope`) |
| `installed-parts` | `update_stamp`, after each part | `--update` and `--incremental` (`select_update_parts`) |
| BMS dconf subtree | `load_dconf` + `apply_*`, `apply_adaptive_blur`, preview `revert` | Blur My Shell |
| The 4 CSS targets | `aura-glass-apply` only | GNOME Shell (User Themes), GTK |
| `$CONF_DIR/extension-overrides.css` | `aura-glass-apply` only | Aura Glass Helper (loads it as an extension sheet, reloads on rename) |
| `$XDG_RUNTIME_DIR/aura-glass/game-mode-pad-*.svg` | Aura Glass Helper (`gameModePadFile`, each time the game mode question opens: the pad picture in the shell's accent) | the same dialog. tmpfs, gone at logout, so uninstall has nothing to remove |
| `{window,notification,menu}-animation-speed` | `apply_animation_speed` (full and `--incremental` runs) | `install.sh` resolution, `Settings()`, Aura Glass Helper (live, through its config monitor) |
