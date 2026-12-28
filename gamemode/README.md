# Game mode that keeps your apps

**Experimental.** Off unless you choose it: Aura Glass installs it only with
`./install.sh --game-mode-keep-apps` or the **Keep apps open in game mode
(experimental)** switch on the settings app's Game mode page.

The Game Mode button no longer logs you out. GNOME stays logged in on tty2.
Steam's gamepad UI starts in a second session on tty3. Your desktop apps are
paused (frozen), and their memory is moved to a disk swapfile. "Switch to
Desktop" in Steam brings GNOME back, with every app where you left it.

**CachyOS only.** `install.sh` stops before it changes anything unless the
system says `ID=cachyos` in `/etc/os-release` (a distro that is only "like" Arch
does not count), the package `gamescope-session-cachyos` is installed, and
`/usr/lib/steamos/gamescope-session` exists. The launcher's environment is
copied from that session script.

If the new way can't start, the button asks whether to use the old logout
switch instead. **That logs you out and closes your apps**, exactly like before,
so Cancel is the default and nothing happens unless you choose "Log out".
Choosing "Log out" is the only question: the old script doesn't ask again.

While you play, paused means fully stopped: terminals, downloads, builds,
music and chat in paused apps do not run until you come back.

## Commands

| What | Command |
|---|---|
| Install (normal way) | `./install.sh --game-mode-keep-apps` in the Aura Glass folder; it asks for your password once |
| Install by hand | `sudo bash gamemode/install.sh [--user NAME]` in the Aura Glass folder. The user is `--user`, else the one who ran `sudo`. This gives the root part only: no controller combo and no copy in `~/.local/share/game-mode-keep-apps` (Aura Glass's `./install.sh --game-mode-keep-apps` makes those). Steam's "Switch to Desktop" then closes Steam, as before. |
| Can this machine take it? (no sudo, changes nothing) | `bash gamemode/install.sh --check-only` prints `ok`, or why not (exit 0 or 3) |
| Check (no sudo, changes nothing) | `bash ~/.local/share/game-mode-keep-apps/check.sh` (after a hand install: `bash gamemode/check.sh` in the Aura Glass folder) |
| Undo everything | `sudo bash ~/.local/share/game-mode-keep-apps/undo.sh` (after a hand install: `sudo bash gamemode/undo.sh`) |
| Emergency stop (from any text console, no sudo) | `systemctl stop game-mode-keep-apps` |

## Files and where they go

Everything here is staged in `files/`. `install.sh` copies the files into place.
Three of them name the desktop user (`root-hook`, the unit and the polkit rule):
they carry `@USER@`, `@UID@` and `@HOME@`, which `install.sh`
fills in for the user it installs for, and writes that user's name to
`/var/lib/game-mode-keep-apps/user` for `undo.sh`.
It backs up anything it replaces to
`/var/lib/game-mode-keep-apps/backup-<time>/`, and `undo.sh` puts those
backups back.

| File | Installed to | What it does |
|---|---|---|
| `switch-to-gamescope` | `~/.local/bin/switch-to-gamescope` | The Game Mode button's script. It checks that the new way can work, closes the desktop Steam, starts the unit and waits for the screen to switch. If any of that fails, it asks before running the old logout script. A second click while it runs is ignored. |
| (your old script) | `~/.local/bin/switch-to-gamescope.logout` | The old logout switch, unchanged. Used only as the fallback. |
| `game-mode-keep-apps.service` | `/etc/systemd/system/` | Starts a real login session for you on tty3 and runs the launcher in it. Stops when gamescope exits. |
| `50-game-mode-keep-apps.rules` | `/etc/polkit-1/rules.d/` | Lets you start and stop only this one unit, without a password. |
| `lib/root-hook` | `/usr/local/lib/game-mode-keep-apps/` | Runs as root before start and after stop. **Start:** finds your GNOME session and turns the disk swap on. **Stop:** thaws your apps, switches the screen back to GNOME, ends the tty3 session, restores the desktop power profile, then turns the disk swap off in a background unit (`game-mode-keep-apps-swapoff`, one retry after 2 minutes). On reboot or power off it skips the waits and the swapoff. |
| `lib/launcher` | same | Runs in the tty3 session. It switches the screen to tty3 and starts gamescope + Steam (gamepad UI) + mangoapp. It pauses the apps once tty3 is showing. If anything un-pauses them, it pauses them again. If you switch to GNOME by hand, it un-pauses them. |
| `lib/freezer` | same | Pauses (`freeze`) and un-pauses (`thaw`) the apps. Moves their memory to swap. Logs a report with RAM and VRAM numbers before and after. `freezer list` shows what it would pause, without pausing anything. |
| `lib/steam-guard` | same | While game mode runs, the launcher puts a marked `steam.desktop` in `~/.local/share/applications` that starts this instead of Steam (app grid, search, dash, `steam://` links). With GNOME on screen, game mode's Steam is paused and a second Steam would kill it, leaving the TV with no signal on the way back; so it shows "Steam is open in game mode" instead. Any other time it starts Steam as usual. The file is removed when game mode ends; one left by a crash does no harm. |
| `lib/bin/steamos-session-select` | same | Steam calls this for "Switch to Desktop". It does the same as the controller View+Menu hold: GNOME comes to the screen and Steam keeps running (it asks `combo.py --swap`; if that is missing or fails it closes Steam, which ends game mode). The stock version asks for a password and hangs. |
| `game-mode-sound` | `~/.local/bin/game-mode-sound` | The "Game mode sound" window: two choices (sound of the game on GNOME, sound of GNOME in game mode), saved in a user file the launcher and freezer read at every switch. |
| `game-mode-sound.desktop` | `~/.local/share/applications/` | Its app-grid entry. |
| `combo.py` | `~/.local/share/game-mode-keep-apps/` | The View + Menu controller combo (needs `python-evdev`); `combo.py --swap` is the same swap once, which `steamos-session-select` runs. Copied by Aura Glass, not by `install.sh`. |
| `end-gnome.sh` | same | The long hold's "End GNOME?" prompt, started by `combo.py` as the user unit `game-mode-end-gnome`. |
| `game-mode-combo.service` | `~/.config/systemd/user/` | Runs `combo.py` as a user service. |
| (created) | `/swap/game-mode.swapfile` | 32 GB swapfile with priority 200 (zram stays at 100). It's on only during game mode and isn't in fstab. It lives in its own btrfs subvolume, so snapper snapshots skip it. |

### What gets paused

- Normal apps: `app-gnome-*`, Flatpak apps, Discord, the Claude desktop app.
- Evolution's background services, the calendar server, warp-taskbar and tailscale-systray.

**Not paused**, because other parts of the desktop wait on them:

- GNOME Shell, gnome-session and the settings daemons.
- Notifications, the screensaver, portals, keyring, gvfs, accessibility, dconf, D-Bus and audio (PipeWire, EasyEffects).
- Your own services: llama-server, opencode, aliencontrol, aura-glass and the like.
- Steam itself.

GNOME Shell, gnome-session and localsearch only get their memory pushed to
swap. That's a best effort, and they keep running.

## First test

1. Install it once: `./install.sh --game-mode-keep-apps` in the Aura Glass folder
   (or `sudo bash gamemode/install.sh` for the root part only; then use
   `bash gamemode/check.sh` in step 3).
   Before this, `check.sh` shows many FAIL lines; that is expected.
2. **Save your work in every app first.** This is a first test.
3. Run `bash ~/.local/share/game-mode-keep-apps/check.sh`. It should end with
   "All checks passed". Any FAIL line tells you what's missing.
4. Press the Game Mode button. In 5 to 15 seconds the screen should show Steam.
5. In Steam, use **Power → Switch to Desktop**. GNOME should come to the screen
   within a few seconds, with your apps where they were, and Steam keeps
   running. To end game mode, use the game mode button in GNOME's Quick
   Settings. Apps can be slow for a few seconds while they load back from swap.
6. Wait about a minute, then run `check.sh` again. The swapfile should be off
   (or "turning off in the background"), and nothing should be frozen.
7. When you are done testing, close the tty4 test login (the text login from
   "If the screen goes black" below, `exit` or Ctrl+D). `check.sh` warns "a text
   login is open on ttyN" while one is still open.
8. To see what happened:
   `cat $XDG_RUNTIME_DIR/game-mode-keep-apps/report.txt` and
   `journalctl -b -t game-mode-keep-apps -u game-mode-keep-apps | tail -80`.
   The last 5 reports are kept in
   `~/.local/state/game-mode-keep-apps/reports/report-<time>.txt` (the launcher
   copies the old one there before each start).

What `check.sh` reports (all read-only, no sudo). `PASS`/`FAIL` lines count;
`WARN` and `INFO` lines never fail the check:

- The three CachyOS checks, and a `WARN` "CachyOS changed gamescope-session;
  re-check the launcher env" when the package version or the session script's
  hash differ from what `install.sh` saved (`/usr/local/lib/game-mode-keep-apps/gamescope-session.facts`).
- Every installed file against its staged copy in `files/` (`WARN` when they differ).
- `gnome-session-restart-dbus.service` loaded with `keep-for-game-mode.conf`, and
  `game-mode-combo.service` active (`WARN` when not).
- `python-evdev` importable (`WARN` when not: the controller combo cannot run without it).
- `WARN` "a text login is open on ttyN" for another text login of yours.
- `WARN` for a leftover `game-mode-switch` flag while game mode is not running,
  and for the `game-mode-watch` test helper still running.

### If the screen goes black or gets stuck

Try these in order:

1. **Ctrl+Alt+F2** goes back to GNOME. GNOME Shell is never paused, and the
   launcher un-pauses your apps as soon as GNOME is on screen. Steam keeps
   running on tty3. Press the Game Mode button again to go back to it, or end
   game mode from a GNOME terminal (no sudo needed):
   `systemctl stop game-mode-keep-apps`
2. **Ctrl+Alt+F4** opens a text login. Log in, then run
   `systemctl stop game-mode-keep-apps` (no sudo needed: the polkit rule lets
   you stop this one unit). This un-pauses everything, ends
   game mode and switches to GNOME. Turning the swap off can take a minute.
3. If the apps are still paused on GNOME, run
   `/usr/local/lib/game-mode-keep-apps/freezer thaw`
   in a terminal, or from the text login above.
4. SSH from another machine and run the command from step 2.
5. Last resort: hold the power button. Unsaved work in paused apps is lost
   (see limits). The Magic SysRq key is off on this machine, so it won't help.

If the new way keeps failing, `sudo bash ~/.local/share/game-mode-keep-apps/undo.sh`
puts the old logout switch back exactly as it was.

## Known limits

- **The game session is never locked.** Ctrl+Alt+F3, or the pad combo from a
  locked GNOME, shows Steam without a password. Steam's own PIN lock (Settings,
  Security) closes that.
- **Not a hibernate.** Paused apps live in RAM and in the swapfile. A power
  cut, a crash or a forced power-off while in game mode loses their unsaved
  work, the same as a crash on the desktop. Save before you play.
- **VRAM is not promised to be freed.** In testing, pausing the apps and
  moving their memory to swap freed RAM, but VRAM/GTT use stayed the same
  (1545 MiB). The report logs VRAM before and after each run, so you can see
  the real number. Don't count on extra VRAM for games.
- **Coming back is not instant.** Apps load back from disk swap when you touch
  them. Turning the swapfile off at the end moves whatever is left back into
  RAM, or into zram. That runs in the background, but takes a while.
- **Restart or Shut Down from Steam's power menu** (tested only with fakes,
  not a real reboot yet). Game mode should stop and un-pause the apps first,
  without waiting for the swap, so the reboot is held up by seconds, not
  minutes (hard limit: 3 minutes). Apps close like on any reboot: save first.
- **Paused apps don't answer.** Anything that asks a paused app something over
  D-Bus waits up to 25 seconds, then gives up. That's why the shell, session,
  notifications and portals are never paused. Chat apps (Discord) don't get
  messages until you return.
- **Snapper rollback.** After a rollback of `@`, `/swap` comes back empty. Game
  mode still works without a swapfile, but apps stay in RAM. Re-run
  `install.sh` to make the swapfile again.
- **The GNOME session keeps running unseen.** Its idle and lock timers still
  count while you play. You may need to unlock when you come back.
- **Power button / lid.** These go to whichever session logind treats as
  active, which is the game session. Suspend from Steam works the normal way.
  On resume, the launcher pauses the apps again if suspend woke them.
- **Steam can run in only one place.** The desktop Steam is closed before game
  mode starts. If it won't close in 20 seconds, game mode doesn't start.

## Controller combo
While game mode runs, hold View + Menu on the Xbox pad for 1 to 5 seconds and let go. In the game, the screen goes to GNOME. On GNOME, the Game Mode popup opens: **Back to the Game**, **End Game Mode** or **Cancel**. Where the popup can't open (the lock screen, a full-screen window, the Aura Glass Helper off), the screen goes straight to the game. Holding 5 s or more asks to end GNOME (next section). It decides on release. Service: `game-mode-combo.service` (user), code: `combo.py` (+ `end-gnome.sh`), tests: `python3 -m unittest discover -s tests`. It only reads the physical pad (never grabs it). A press that changed nothing says why in the journal, and every switch is logged: `journalctl --user -u game-mode-combo -n 30`.

- **No GNOME session (after End GNOME).** The 1 to 5 s hold on the game shows GDM's login screen, like "Switch User", so you can log in to a new GNOME while the game keeps running. If GDM refuses, the combo switches to an existing login screen session. The result is a line in `report.txt` (`combo: no GNOME session; ...`). With the login screen on screen, the same hold goes back to the game. When game mode ends, it returns to the GNOME you logged in to (the user's current session, not the one from the start).
- **Old-style Game Mode.** Game mode (keep apps) is not running, the CachyOS Steam session (gamescope) is on screen, and you do the 1 to 5 s hold: it does what Steam's "Switch to Desktop" does, for GNOME. It saves GNOME as your session, closes Steam and stops the Steam session, then the login manager starts GNOME. If GNOME is not installed as a session, or saving it fails, nothing is stopped. The 5 s hold does nothing there.

## Keep or close GNOME
Starting game mode asks "Keep GNOME open?": Keep (default) pauses your apps, Close GNOME logs out the old way, Esc does nothing.

## End GNOME (long hold)
While game mode runs, hold View + Menu for 5 seconds or more and let go. GNOME comes on screen and asks "End GNOME?". The default is **Keep GNOME open** (also on Esc or after 30 s): you stay on GNOME and nothing closes.

Choose **End GNOME** and GNOME logs out. Its apps close (an app that wants to save can stop the logout; then you stay on GNOME) and GNOME's memory is freed for the game. The game keeps running and the screen goes back to it. When you leave game mode you see the login screen: log in with your face or password. For about 15 seconds after End GNOME the script keeps the game on screen, A View + Menu hold that opens the login screen in that time stops it putting the game back.

Code: `end-gnome.sh`, started by `combo.py` as the user unit `game-mode-end-gnome`. Progress and the VRAM before/after are in `$XDG_RUNTIME_DIR/game-mode-keep-apps/report.txt` (lines start with `end-gnome:`).
