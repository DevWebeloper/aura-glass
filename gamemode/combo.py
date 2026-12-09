#!/usr/bin/python3 -I
"""Game mode controller combo: hold View + Menu on the Xbox pad.

Decided on RELEASE (when either button comes up), by how long BOTH were down:
  under 1 s       nothing
  1 s up to 5 s   SWAP between GNOME and the game, if game mode runs
  5 s or more     LONG: "End GNOME": starts end-gnome.sh as the user unit
                  game-mode-end-gnome (only while game mode runs). It shows GNOME,
                  asks, and on "End GNOME" logs GNOME out to free its memory.
Game mode NOT running: both holds ask the Aura Glass Helper (D-Bus AskGameMode)
to open its game mode dialog, same as the Quick Settings button. Only when the
game unit is fully down (inactive, failed or unknown) and a GNOME session is on
the screen (not a tty login, not the login screen). Nothing else happens.
The decision waits DEBOUNCE_S after the release: a contact bounce (both buttons
down again within that time) continues the same hold instead of ending it, so one
long press can't turn into "swap to GNOME" and straight "swap back".
Runs as a systemd user service (game-mode-combo.service). Read-only: it never
grabs the pad (no EVIOCGRAB), so Joydesk and Steam keep working.
"""
import os
import select
import subprocess
import sys
import time
from pathlib import Path

BTN_SELECT = 314  # View
BTN_START = 315   # Menu
SWAP_S = 1.0
LONG_S = 5.0
RESCAN_S = 2.0
DEBOUNCE_S = 0.05
POLL_S = 0.02   # select() timeout while a decision is waiting out its debounce
# Two holds whose RELEASES are closer than this are one press seen twice (see Gap).
# Under SWAP_S: a real second hold is released 1 s or more after the first one.
GAP_S = 0.8
# Most read() calls used to empty a pad's queue after the kernel dropped events.
# Why a cap: the queue holds about 128 events and one read takes many, so a few
# calls empty it; the cap only stops a loop if a device never runs dry.
DRAIN_READS = 32


class ComboTracker:
    """One per device. update() and poll() return "swap", "long" or None.

    Times are the caller's wall clock (main() feeds ev.timestamp() to update()
    and time.time() to poll(): the same clock, CLOCK_REALTIME)."""

    def __init__(self, swap_s=SWAP_S, long_s=LONG_S, debounce_s=DEBOUNCE_S):
        self.swap_s = swap_s
        self.long_s = long_s
        self.debounce_s = debounce_s
        self.down = set()
        self.both_since = None   # when the second of the two buttons went down
        # (kind or None, when it was released, original both_since) while the
        # release waits out the debounce. kind None (a hold under swap_s) is kept
        # too: a bounce at 0.98 s must not restart the timer either.
        self.pending = None
        # How long the last too-short hold was (both down under swap_s), until the
        # caller reads and clears it. Only for the log: "why did my press do nothing".
        self.short = None
        # Release time of the last decision handed out (for Gap).
        self.decided_at = None

    def _expire(self, now):
        p = self.pending
        # now < p[1]: the wall clock stepped back; don't hold the decision forever.
        if p is not None and (now - p[1] >= self.debounce_s or now < p[1]):
            self.pending = None
            if p[0] is None:
                self.short = p[1] - p[2]
            else:
                self.decided_at = p[1]
            return p[0]
        return None

    def resync(self, down, now):
        """Take the pad's real button state (EVIOCGKEY). Called when the pad is
        opened and after the kernel dropped events (SYN_DROPPED): a press or a
        release may be missing from what update() saw. Never returns an action.
        Returns True if a hold was thrown away: both were down, one is up now, and
        its release event is lost, so how long it lasted is unknown. Why not
        guess: a stale hold would let ONE button held later fire a swap."""
        down = set(down) & {BTN_SELECT, BTN_START}
        lost = self.both_since is not None and len(down) < 2
        self.down = down
        if len(down) < 2:
            self.both_since = None
        elif self.both_since is None:
            # both down and the press was not seen: the hold counts from now (or
            # goes on, if it is a bounce inside the debounce), never from earlier
            self.both_since = self.pending[2] if self.pending else now
            self.pending = None
        return lost

    def update(self, code, value, now):
        if code not in (BTN_SELECT, BTN_START) or value == 2:  # 2 = autorepeat
            return None
        # A decision that is already old enough is handed out here too, so a new
        # press arriving before the next poll() can't be mistaken for a bounce.
        done = self._expire(now)
        if value == 1:
            self.down.add(code)
            if len(self.down) == 2 and self.both_since is None:
                # still pending = both down again inside the debounce: a bounce,
                # the original hold goes on (keep its start time)
                self.both_since = self.pending[2] if self.pending else now
                self.pending = None
            return done
        if value == 0:
            self.down.discard(code)
            since, self.both_since = self.both_since, None
            if since is None:
                return done
            held = now - since
            kind = "long" if held >= self.long_s else "swap" if held >= self.swap_s else None
            self.pending = (kind, now, since)
        return done

    def poll(self, now):
        return self._expire(now)


class Gap:
    """One press, one action. If two devices report the same press (one pad seen
    twice, or a second pad held at the same moment), the second swap would switch
    straight back and the press would look like it did nothing.
    Fed with the RELEASE time of each hold (the event's own clock), not with the
    time the loop got to it: the same press on two devices is milliseconds apart
    there, and two real holds are over SWAP_S apart however late they are read."""

    def __init__(self, gap_s=GAP_S):
        self.gap_s = gap_s
        self.last = None    # release time of the last hold that was acted on

    def since(self, when):
        """How far `when` is from the last acted-on release if inside the gap, else None."""
        if self.last is not None and abs(when - self.last) < self.gap_s:
            return abs(when - self.last)
        return None

    def mark(self, when):
        self.last = when


def _read(path):
    try:
        return Path(path).read_text().strip()
    except OSError:
        return ""


def _show_session(sid):
    """loginctl show-session as a dict. It is parsed as key=value lines because
    loginctl does not keep the order of the -p options. {} if the session is
    unknown (loginctl then fails and prints nothing)."""
    try:
        out = subprocess.run(["loginctl", "show-session", sid, "-p", "Type", "-p", "Class",
                              "-p", "Remote", "-p", "State", "-p", "User"],
                             capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return {}
    info = {}
    for line in out.splitlines():
        key, sep, val = line.partition("=")
        if sep:
            info[key.strip()] = val.strip()
    return info


def is_gnome_session(sid, game):
    """A GNOME session: a wayland user session of this uid, not remote, active or
    online (not closing), and not the game session (after End GNOME the user's
    Display can point at the game session). The same rule is in end-gnome.sh and
    in the launcher; change them together."""
    if not sid or sid == game:
        return False
    info = _show_session(sid)
    return (info.get("Type") == "wayland" and info.get("Class") == "user"
            and info.get("Remote") == "no" and info.get("State") in ("active", "online")
            and info.get("User") == str(os.getuid()))


def resolve_gnome_session(recorded, game):
    """The GNOME session id, or "" if there is none. The id the root-hook recorded
    (/run/game-mode-keep-apps/gnome-session, never rewritten) goes stale after
    "End GNOME" and a new login, so it is only used while it still passes; then
    the user's current Display session, if that passes. Never guesses a tty."""
    if is_gnome_session(recorded, game):
        return recorded
    try:
        display = subprocess.run(["loginctl", "show-user", str(os.getuid()), "-p", "Display", "--value"],
                                 capture_output=True, text=True, timeout=5).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""
    if display != recorded and is_gnome_session(display, game):
        return display
    return ""


def read_ids(rt, root_state, resolve=resolve_gnome_session):
    """(game_id, gnome_id) while game mode runs, else None. gnome_id is "" when
    no GNOME session exists (it was ended)."""
    rt, root_state = Path(rt), Path(root_state)
    if _read(rt / "state") != "running":
        return None
    game = _read(rt / "game-session")
    if not game:
        return None
    return game, resolve(_read(root_state / "gnome-session"), game)


def pick_target(active, game, gnome):
    return gnome if active == game else game


def is_physical_pad(dev):
    """True for a real pad, False for the virtual copies Steam makes with uinput
    (they repeat the same buttons and would double every event).
    Real pads have a non-empty phys: usb-0000:08:00.0-2/input0 for USB; for
    Bluetooth (uhid) it is the adapter address. uinput devices have an empty
    phys (or python-evdev's "py-evdev-uinput"), often a "Virtual"/"Steam
    Virtual Gamepad" name, or bustype BUS_VIRTUAL (6). The sysfs path is NOT
    used: Bluetooth pads sit under /devices/virtual/misc/uhid too."""
    phys = dev.phys or ""
    name = dev.name or ""
    if not phys or "uinput" in phys.lower():
        return False
    if "virtual" in name.lower() or dev.info.bustype == 6:
        return False
    return True


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def report(rt, text):
    try:
        with open(Path(rt) / "report.txt", "a") as f:
            f.write("%s %s\n" % (time.strftime("%H:%M:%S"), text))
    except OSError as e:
        log("report.txt: %s" % e)


def active_session():
    return subprocess.run(["loginctl", "show-seat", "seat0", "-p", "ActiveSession", "--value"],
                          capture_output=True, text=True, timeout=5).stdout.strip()


GAME_UNIT = "game-mode-keep-apps.service"   # the unit the launcher starts
# is-active answers that mean "fully down". Not active, activating, deactivating
# or reloading: a start or stop is in progress and must not be asked about.
UNIT_DOWN = ("inactive", "failed", "unknown")
HELPER = "io.github.DevWebeloper.AuraGlass"
HELPER_PATH = "/io/github/DevWebeloper/AuraGlass"


def game_unit_state():
    """systemctl is-active of the game unit ("" if it can't be asked)."""
    try:
        return subprocess.run(["systemctl", "is-active", GAME_UNIT],
                              capture_output=True, text=True, timeout=5).stdout.strip()
    except (OSError, subprocess.SubprocessError) as e:
        log("systemctl is-active %s failed: %r" % (GAME_UNIT, e))
        return ""


def ask_game_mode():
    """Ask the Helper to open its game mode dialog. True if it did. The Helper
    answers false when it refuses (a full-screen window is focused, game mode is
    not available). Logs and returns False on any failure, never raises."""
    env = dict(os.environ)
    if not env.get("DBUS_SESSION_BUS_ADDRESS"):
        # a systemd user service normally has it; if not, the user bus is here
        env["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=%s/bus" % env.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid())
    try:
        r = subprocess.run(["gdbus", "call", "--session", "--dest", HELPER, "--object-path", HELPER_PATH,
                            "--method", HELPER + ".AskGameMode"],
                           capture_output=True, text=True, timeout=5, env=env)
    except (OSError, subprocess.SubprocessError) as e:
        log("AskGameMode failed: %r" % e)
        return False
    if r.returncode != 0:
        err = r.stderr.strip()
        log("AskGameMode failed: %s" % (err or "rc %d" % r.returncode))
        if "ServiceUnknown" in err or "NameHasNoOwner" in err:
            # Why the extra line: this is what a press in the old logout-style Game
            # Mode gives (a wayland session without the Helper), and the raw D-Bus
            # error did not say that there is simply nothing to switch to.
            log("press ignored: game mode (keep apps) is not running and the Aura Glass Helper "
                "is not on the session bus (old-style Game Mode, or the Helper is off)")
        return False
    if r.stdout.strip() != "(true,)":
        log("AskGameMode: the Helper did not open the dialog (%s)" % (r.stdout.strip() or "no answer"))
        return False
    return True


def offer_game_mode():
    """Game mode is not running: open the Helper's dialog, if the game unit is
    fully down and the screen shows a GNOME session. The state file is no help
    here (it can be missing while the unit starts), so ask systemd. Nothing is
    written to report.txt: it lives in the game mode runtime dir."""
    state = game_unit_state()
    if state not in UNIT_DOWN:
        log("press ignored: game mode is starting or stopping (unit is %s); try again in a moment"
            % (state or "not answering"))
        return
    active = active_session()
    if not is_gnome_session(active, ""):
        # a tty login or the login screen: not ours to ask on
        log("press ignored: game mode is not running and the screen is not on a GNOME session (session %s)"
            % (active or "none"))
        return
    ask_game_mode()    # silent when the dialog opened: the user sees it


def end_gnome(rt):
    """Start end-gnome.sh without waiting for it (it can run for a minute). A
    transient user unit keeps it out of this service's cgroup, so restarting the
    combo service can't kill it half way. A second long hold while one runs fails
    on the unit name (and end-gnome.sh has its own lock): log it, nothing else."""
    script = Path(__file__).resolve().parent / "end-gnome.sh"
    try:
        r = subprocess.run(["systemd-run", "--user", "--quiet", "--collect",
                            "--unit=game-mode-end-gnome", "bash", str(script)],
                           capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError) as e:
        log("systemd-run end-gnome failed: %r" % e)
        return
    if r.returncode == 0:
        log("long hold: started the End GNOME prompt")
        report(rt, "combo: long hold: asking to end GNOME")
    else:
        log("systemd-run end-gnome failed: %s" % r.stderr.strip())


def act(kind, rt, root_state):
    # "long" doesn't need the GNOME id: end-gnome.sh resolves it itself and logs
    # when there is none, so skip the loginctl calls here.
    ids = read_ids(rt, root_state, resolve=(lambda recorded, game: "") if kind == "long" else resolve_gnome_session)
    if ids is None:
        offer_game_mode()   # game mode is not running: offer to start it, no error
        return
    game, gnome = ids
    if kind == "long":
        end_gnome(rt)
        return
    active = active_session()
    target = pick_target(active, game, gnome)
    if not target:
        # GNOME was ended and nobody logged in again: the screen is on the game
        log("swap ignored: no GNOME session to show (it was ended)")
        report(rt, "combo: no GNOME session (it was ended); log in again when you leave game mode")
        return
    r = subprocess.run(["loginctl", "activate", target], capture_output=True, text=True, timeout=10)
    if r.returncode == 0:
        # Why also the journal: report.txt lives in the runtime dir and is started
        # fresh by each game mode start, so a double switch left no trace.
        log("swap: session %s -> %s (%s)" % (active or "?", target, "GNOME" if target == gnome else "game"))
        report(rt, "combo: switched to session %s" % target)
    else:
        log("loginctl activate %s failed: %s" % (target, r.stderr.strip()))
        report(rt, "combo: could not switch to session %s: %s" % (target, r.stderr.strip() or "rc %d" % r.returncode))


def run_action(kind, rt, root_state):
    try:
        act(kind, rt, root_state)
    except Exception as e:   # never die on one action
        log("action %s failed: %r" % (kind, e))


def main():
    import evdev
    from evdev import ecodes
    rt = Path(os.environ.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid())) / "game-mode-keep-apps"
    root_state = Path("/run/game-mode-keep-apps")
    devs = {}   # path -> (InputDevice, ComboTracker)
    not_pads = {}   # path -> node identity: opened once, found not to be a pad
    gap = Gap()
    pad_keys = (BTN_SELECT, BTN_START)

    def fire(kind, tracker, path):
        apart = gap.since(tracker.decided_at)
        if apart is not None:
            log("%s from %s ignored: same press already acted on (released %.3f s apart on another device)"
                % (kind, path, apart))
            return
        gap.mark(tracker.decided_at)
        run_action(kind, rt, root_state)

    def note_short(tracker, path):
        if tracker.short is not None:
            log("%s: both buttons held %.2f s, under %.0f s: nothing done" % (path, tracker.short, SWAP_S))
            tracker.short = None

    last_scan = 0.0
    while True:
        mono = time.monotonic()
        if mono - last_scan >= RESCAN_S:
            last_scan = mono
            try:
                paths = evdev.list_devices()
            except OSError as e:
                paths = []
                log("list_devices: %s" % e)
            for gone in [p for p in devs if p not in paths]:
                devs.pop(gone)[0].close()
            # Why not_pads: opening every keyboard, mouse and sensor node again on
            # each scan took about 60 ms here (23 nodes) with the pad unread. The
            # pad sends 500 reports/s; with the sticks moving that can overflow the
            # kernel's event queue and lose a press or a release. A node is
            # remembered by path AND identity (inode, ctime): eventN is reused by
            # another device after a replug (event22 was Steam's virtual pad, then
            # a real pad).
            still = {}
            for p in paths:
                if p in devs:
                    continue
                try:
                    st = os.stat(p)
                    ident = (st.st_ino, st.st_ctime_ns)
                except OSError:
                    ident = None    # can't tell it apart: open it, never remember it
                if ident is not None and not_pads.get(p) == ident:
                    still[p] = ident
                    continue
                try:
                    d = evdev.InputDevice(p)
                    keys = d.capabilities().get(ecodes.EV_KEY, [])
                    if BTN_SELECT in keys and BTN_START in keys and is_physical_pad(d):
                        os.set_blocking(d.fd, False)
                        tracker = ComboTracker()
                        # Why: buttons already down when the pad (re)connects send
                        # no event; without this the first press after a reconnect
                        # could be missed for up to RESCAN_S.
                        tracker.resync([k for k in d.active_keys() if k in pad_keys], time.time())
                        devs[p] = (d, tracker)
                        log("watching %s (%s)" % (p, d.name))
                    else:
                        d.close()
                        if ident is not None:
                            still[p] = ident
                except OSError:
                    pass    # not readable yet (udev is still setting it up): next scan
            not_pads = still
        if not devs:
            time.sleep(0.5)
            continue
        try:
            waiting = any(t.pending for _, t in devs.values())
            ready, _, _ = select.select([d for d, _ in devs.values()], [], [], POLL_S if waiting else 0.1)
        except (OSError, ValueError):
            ready = []
            for p in list(devs):    # a dead fd: find and drop it
                try:
                    os.fstat(devs[p][0].fd)
                except OSError:
                    devs.pop(p)[0].close()
        for dev in ready:
            path, tracker = dev.path, devs[dev.path][1]
            try:
                dropped = False
                for ev in dev.read():
                    if ev.type == ecodes.EV_SYN and ev.code == ecodes.SYN_DROPPED:
                        dropped = True
                        break
                    if ev.type == ecodes.EV_KEY:
                        kind = tracker.update(ev.code, ev.value, ev.timestamp())
                        if kind:
                            fire(kind, tracker, path)
                if dropped:
                    # Why: the kernel's queue overflowed and events are gone,
                    # maybe a View/Menu press or release. A lost release left
                    # the hold "running", and one button held later fired a
                    # swap. One read() takes only part of the queue, so empty
                    # it first (it ends with BlockingIOError; DRAIN_READS caps
                    # it): what is still queued is older than the state asked
                    # for next and must not be replayed on top of it.
                    try:
                        for _ in range(DRAIN_READS):
                            for _ev in dev.read():
                                pass
                    except BlockingIOError:
                        pass
                    if tracker.resync([k for k in dev.active_keys() if k in pad_keys], time.time()):
                        log("%s: the kernel dropped events during a hold; that hold is ignored, press again" % path)
                    else:
                        log("%s: the kernel dropped events; button state read again" % path)
                note_short(tracker, path)
            except BlockingIOError:
                pass
            except OSError as e:      # unplugged / Bluetooth dropped
                log("dropping %s: %s" % (path, e))
                devs.pop(path)[0].close()
        # Decisions that waited out their debounce. update() got ev.timestamp()
        # (CLOCK_REALTIME), so this must be time.time(), not monotonic.
        now = time.time()
        for d, tracker in list(devs.values()):
            kind = tracker.poll(now)
            if kind:
                fire(kind, tracker, d.path)
            note_short(tracker, d.path)


if __name__ == "__main__":
    main()
