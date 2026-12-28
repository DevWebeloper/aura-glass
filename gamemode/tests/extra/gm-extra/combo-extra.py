#!/usr/bin/python3 -B
"""Extra hermetic tests for combo.py (game mode controller combo).

  python3 -B combo-extra.py            prints PASS / FAIL / GAP per test, exit 1 on any FAIL

SAFETY: no real evdev, no uinput, no /dev/input. combo.main() runs against a fake
`evdev` module injected into sys.modules; select() and time are faked, so the
infinite loop is driven by a script of steps and ends with a Stop exception.
loginctl / systemd-run are bash stubs in a temp dir; PATH is that dir plus a
symlink dir of coreutils, so a real loginctl/systemd-run can never be reached.
The real $XDG_RUNTIME_DIR/game-mode-keep-apps/report.txt is never touched (every
test uses its own temp runtime dir).

A test named gap_* documents a known limitation: it prints GAP (not FAIL) when the
assertion fails, and "PASS (gap closed)" if the product was fixed.
"""
import contextlib
import errno
import io
import os
import shutil
import subprocess
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
# The add-on root is three directories up (tests/extra/gm-extra -> root), so the
# tests follow wherever the add-on is copied. GMKA_PROD overrides.
PROD = Path(os.environ.get("GMKA_PROD", HERE.parent.parent.parent)).resolve()
sys.path.insert(0, str(PROD))
import combo  # noqa: E402

SCRATCH = HERE / "combo-work"
ALLOW = HERE.parent / "gm-tests" / "allow"     # symlinks to coreutils only
SEL, STA, BTN_A = combo.BTN_SELECT, combo.BTN_START, 304
EV_KEY = 1
T0 = 5000.0
BUS_USB, BUS_BT, BUS_VIRTUAL = 3, 5, 6


class Stop(BaseException):
    """Ends the endless combo.main() loop."""


# ----------------------------------------------------------------- fake evdev
class FakeEvent:
    harness = None   # set by Harness: reading an event moves the fake wall clock up to it

    def __init__(self, code, value, ts, type_=EV_KEY):
        self.type, self.code, self.value, self._ts = type_, code, value, ts

    def timestamp(self):
        if FakeEvent.harness:
            FakeEvent.harness.saw_event(self._ts)
        return self._ts


class FakePad:
    def __init__(self, path, name="Xbox Wireless Controller", phys="a0:b1:c2:d3:e4:f5",
                 bustype=BUS_BT, keys=(SEL, STA, BTN_A)):
        self.path, self.name, self.phys = path, name, phys
        self.info = types.SimpleNamespace(bustype=bustype)
        self.keys = list(keys)
        self.cap_error = None
        self.queue = []                      # FakeEvent or an Exception to raise
        self.fd, self._w = os.pipe()         # a real fd so set_blocking/fstat work
        self.closed = False

    def fileno(self):
        return self.fd

    def capabilities(self):
        if self.cap_error:
            raise self.cap_error
        return {EV_KEY: self.keys}

    def active_keys(self):
        # EVIOCGKEY. combo.py asks it when it opens a pad and after SYN_DROPPED
        # (a real evdev device always has it). No script here opens a pad with a
        # button already held.
        return []

    def read(self):
        if not self.queue:
            raise BlockingIOError(errno.EAGAIN, "no data")
        while self.queue:
            item = self.queue.pop(0)
            if isinstance(item, Exception):
                raise item
            yield item

    def close(self):
        if self.closed:
            return
        self.closed = True
        for f in (self.fd, self._w):
            try:
                os.close(f)
            except OSError:
                pass

    # script helpers
    def press(self, code, t):
        self.queue.append(FakeEvent(code, 1, t))

    def release(self, code, t):
        self.queue.append(FakeEvent(code, 0, t))

    def repeat(self, code, t):
        self.queue.append(FakeEvent(code, 2, t))

    def hold(self, t0, t1):
        """Both buttons down at t0, both released at t1 (START first)."""
        self.press(SEL, t0)
        self.press(STA, t0)
        self.release(STA, t1)
        self.release(SEL, t1 + 0.001)


class Harness:
    def __init__(self):
        SCRATCH.mkdir(exist_ok=True)
        self.tmp = Path(tempfile.mkdtemp(prefix="t-", dir=SCRATCH))
        self.xdg = self.tmp / "xdg"
        self.rt = self.xdg / "game-mode-keep-apps"
        self.root = self.tmp / "root"
        self.rt.mkdir(parents=True)
        self.root.mkdir()
        self.pads = {}            # path -> FakePad that InputDevice(path) returns
        self.listed = []          # what list_devices() returns
        self.steps = []
        self.now = 1000.0
        self.sleeps = 0
        self.opened = []
        self.acts = []
        self.err = io.StringIO()
        self.list_error = None
        self.closed_by_main = {}
        self.timeouts = []        # the select() timeout of every loop round
        # Fake WALL clock (time.time()): the real one is what main() compares with
        # ev.timestamp(). It is the newest event timestamp seen plus the fake time that
        # has passed since, so a release read now is "just now", and it advances with
        # the steps' adv.
        self.wall_ts, self.wall_at = T0, self.now
        FakeEvent.harness = self

    def wall(self):
        return self.wall_ts + (self.now - self.wall_at)

    def saw_event(self, ts):
        if ts > self.wall():
            self.wall_ts, self.wall_at = ts, self.now

    # ---- world
    def plug(self, pad, listed=True):
        self.pads[pad.path] = pad
        if listed:
            self.listed.append(pad.path)
        return pad

    def unplug(self, path):
        self.listed.remove(path)

    def game_mode(self, state="running", game="7", gnome="2"):
        if state is not None:
            (self.rt / "state").write_text(state + "\n")
        if game:
            (self.rt / "game-session").write_text(game + "\n")
        if gnome:
            (self.root / "gnome-session").write_text(gnome + "\n")

    # ---- script
    def step(self, ready=(), fn=None, adv=0.1, exc=None):
        self.steps.append(dict(ready=tuple(ready), fn=fn, adv=adv, exc=exc))

    def _next(self):
        if not self.steps:
            raise Stop()
        st = self.steps.pop(0)
        self.now += st["adv"]
        if st["fn"]:
            st["fn"]()
        return st

    def _select(self, r, w, x, timeout=None):
        self.timeouts.append(timeout)
        st = self._next()
        if st["exc"]:
            raise st["exc"]
        return [d for d in r if d.path in st["ready"]], [], []

    def _sleep(self, s):
        self.sleeps += 1
        self._next()

    # ---- fake evdev module
    def evdev_module(self):
        h = self
        mod = types.ModuleType("evdev")
        mod.ecodes = types.SimpleNamespace(EV_KEY=EV_KEY, EV_SYN=0, SYN_DROPPED=3)

        def list_devices():
            if h.list_error:
                raise h.list_error
            return list(h.listed)

        def InputDevice(path):
            h.opened.append(path)
            if path not in h.pads or h.pads[path].closed:
                raise OSError(errno.ENOENT, "no such device", path)
            return h.pads[path]

        mod.list_devices, mod.InputDevice = list_devices, InputDevice
        return mod

    def run(self, act="record", read_ids_root=True, settle=True):
        h = self
        if settle:
            # A release is decided 50 ms later, by poll() in a later loop round. One
            # more round at the end lets that happen; Stop comes after it.
            self.step(adv=0.1)

        def rec(kind, rt, root_state, ask=False):
            h.acts.append(kind)

        patches = [
            mock.patch.dict(sys.modules, {"evdev": self.evdev_module()}),
            mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": str(self.xdg)}),
            mock.patch.object(combo, "time", types.SimpleNamespace(
                monotonic=lambda: h.now, time=h.wall, sleep=h._sleep, strftime=__import__("time").strftime)),
            mock.patch.object(combo, "select", types.SimpleNamespace(select=self._select)),
        ]
        if act == "record":
            patches.append(mock.patch.object(combo, "act", rec))
        elif read_ids_root:
            real = combo.read_ids
            patches.append(mock.patch.object(
                combo, "read_ids", lambda rt, root, resolve=combo.resolve_gnome_session: real(rt, h.root, resolve)))
        with contextlib.ExitStack() as es:
            for p in patches:
                es.enter_context(p)
            es.enter_context(contextlib.redirect_stderr(self.err))
            try:
                combo.main()
            except Stop:
                pass
        self.closed_by_main = {path: p.closed for path, p in self.pads.items()}
        for p in self.pads.values():
            p.close()

    def cleanup(self):
        FakeEvent.harness = None
        for p in self.pads.values():
            p.close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    @property
    def log(self):
        return self.err.getvalue()


# --------------------------------------------------------------- bash stubs
def make_bin(tmp, active="7", fail_activate=None, sysrun_rc=0, with_loginctl=True, with_sysrun=True,
             gnome="2", display="", unit=None, gdbus=None):
    """Stub dir. Returns (PATH string, state dir). `gnome` is the id of the one valid GNOME
    session the loginctl stub knows (None: there is none, show-session fails for every id);
    `display` is what show-user prints. `unit` adds a systemctl stub that prints that
    is-active answer for the game unit (None: no systemctl at all, fail-closed). `gdbus`
    adds a gdbus stub, (rc, stdout) of the AskGameMode call (None: no gdbus)."""
    b, s = Path(tmp) / "bin", Path(tmp) / "stubstate"
    b.mkdir(exist_ok=True)
    s.mkdir(exist_ok=True)
    (s / "active").write_text(active + "\n")
    if fail_activate:
        (s / "fail_id").write_text(fail_activate + "\n")
    (s / "sysrun_rc").write_text("%d\n" % sysrun_rc)
    (s / "display").write_text(display + "\n")
    if gnome:
        (s / ("sess-" + gnome)).write_text("Type=wayland\nClass=user\nRemote=no\nState=active\nUser=%d\n" % os.getuid())
    if with_loginctl:
        f = b / "loginctl"
        f.write_text(f"""#!/bin/bash
S="{s}"
echo "loginctl $*" >>"$S/calls.log"
case "$1" in
  show-seat) cat "$S/active" ;;
  activate)
    if [ -e "$S/fail_id" ] && [ "$2" = "$(cat "$S/fail_id")" ]; then echo "Failed to activate session $2: No session '$2' known" >&2; exit 1; fi
    echo "$2" >"$S/active" ;;
  list-sessions) cat "$S/sessions" 2>/dev/null ;;
  show-user) cat "$S/display" ;;
  show-session)
    sid="$2"; shift 2; props=()
    while [ $# -gt 0 ]; do [ "$1" = -p ] && {{ props+=("$2"); shift; }}; shift; done
    [ -e "$S/sess-$sid" ] || {{ echo "Failed to get session properties: No session '$sid' known" >&2; exit 1; }}
    # logind does not keep the order of the -p options: print them reversed
    for ((j=${{#props[@]}}-1; j>=0; j--)); do grep "^${{props[j]}}=" "$S/sess-$sid"; done ;;
esac
exit 0
""")
        f.chmod(0o755)
    if with_sysrun:
        f = b / "systemd-run"
        f.write_text(f"""#!/bin/bash
S="{s}"
echo "systemd-run $*" >>"$S/calls.log"
rc="$(cat "$S/sysrun_rc")"
[ "$rc" != 0 ] && echo "Failed to start transient service unit: Unit game-mode-end-gnome.service already exists." >&2
exit "$rc"
""")
        f.chmod(0o755)
    if unit is not None:
        f = b / "systemctl"
        f.write_text(f"""#!/bin/bash
S="{s}"
echo "systemctl $*" >>"$S/calls.log"
[ "$1 $2" = "is-active game-mode-keep-apps.service" ] && {{ echo "{unit}"; [ "{unit}" = active ]; exit; }}
echo "unexpected systemctl $*" >>"$S/calls.log"; exit 99
""")
        f.chmod(0o755)
    if gdbus is not None:
        f = b / "gdbus"
        f.write_text(f"""#!/bin/bash
S="{s}"
echo "gdbus $*" >>"$S/calls.log"
echo "bus=$DBUS_SESSION_BUS_ADDRESS" >>"$S/gdbus-env.log"
echo '{gdbus[1]}'
[ {gdbus[0]} != 0 ] && echo "Error: GDBus.Error:org.freedesktop.DBus.Error.ServiceUnknown" >&2
exit {gdbus[0]}
""")
        f.chmod(0o755)
    return "%s:%s" % (b, ALLOW), s


def write_session(s, sid, **over):
    """Add (or change) a session the loginctl stub knows: a valid GNOME one unless overridden."""
    d = {"Type": "wayland", "Class": "user", "Remote": "no", "State": "active", "User": str(os.getuid())}
    d.update(over)
    (Path(s) / ("sess-" + sid)).write_text("".join("%s=%s\n" % kv for kv in d.items()))


def calls(s, pat=""):
    p = Path(s) / "calls.log"
    lines = p.read_text().splitlines() if p.exists() else []
    return [l for l in lines if pat in l]


# ------------------------------------------------------------------ tests
class Base(unittest.TestCase):
    def setUp(self):
        self.h = Harness()
        self.addCleanup(self.h.cleanup)

    def watching(self):
        return [l for l in self.h.log.splitlines() if l.startswith("watching ")]


class DeviceFilter(Base):
    def scan_once(self, *pads):
        for p in pads:
            self.h.plug(p)
        self.h.step()
        self.h.run()

    def test_steam_virtual_empty_phys_ignored(self):
        self.scan_once(FakePad("/dev/input/event20", name="Microsoft X-Box 360 pad", phys="", bustype=BUS_VIRTUAL))
        self.assertEqual(self.watching(), [])

    def test_phys_none_ignored(self):
        self.scan_once(FakePad("/dev/input/event20", phys=None))
        self.assertEqual(self.watching(), [])

    def test_name_steam_virtual_gamepad_ignored(self):
        self.scan_once(FakePad("/dev/input/event20", name="Steam Virtual Gamepad", phys="steam/0", bustype=BUS_USB))
        self.assertEqual(self.watching(), [])

    def test_bustype_virtual_ignored(self):
        self.scan_once(FakePad("/dev/input/event20", name="Some Pad", phys="usb-1/input0", bustype=BUS_VIRTUAL))
        self.assertEqual(self.watching(), [])

    def test_py_evdev_uinput_phys_ignored(self):
        self.scan_once(FakePad("/dev/input/event20", phys="py-evdev-uinput", bustype=BUS_USB))
        self.assertEqual(self.watching(), [])

    def test_bluetooth_uhid_pad_watched(self):
        self.scan_once(FakePad("/dev/input/event21", name="Xbox Wireless Controller", phys="a0:b1:c2:d3:e4:f5", bustype=BUS_BT))
        self.assertEqual(len(self.watching()), 1)

    def test_usb_pad_watched(self):
        self.scan_once(FakePad("/dev/input/event22", name="Xbox 360 Controller", phys="usb-0000:08:00.0-2/input0", bustype=BUS_USB))
        self.assertEqual(len(self.watching()), 1)

    def test_name_none_does_not_crash(self):
        self.scan_once(FakePad("/dev/input/event22", name=None))
        self.assertEqual(len(self.watching()), 1)

    def test_device_without_both_buttons_ignored(self):
        self.scan_once(FakePad("/dev/input/event3", name="AT Keyboard", phys="isa0060/serio0/input0", keys=(STA, 30)))
        self.assertEqual(self.watching(), [])

    def test_capabilities_oserror_then_retry(self):
        p = FakePad("/dev/input/event21")
        p.cap_error = OSError(errno.ENODEV, "gone")
        self.h.plug(p)
        self.h.step()
        self.h.step(fn=lambda: setattr(p, "cap_error", None), adv=2.5)
        self.h.run()
        self.assertEqual(len(self.watching()), 1, "must be picked up on the next rescan")

    def test_open_oserror_not_fatal(self):
        self.h.listed.append("/dev/input/event99")        # listed but cannot be opened
        self.h.plug(FakePad("/dev/input/event21"))
        self.h.step()
        self.h.run()
        self.assertEqual(len(self.watching()), 1)

    def test_list_devices_oserror_not_fatal(self):
        self.h.list_error = OSError(errno.EIO, "boom")
        self.h.step()
        self.h.step(adv=2.5)
        self.h.run()
        self.assertIn("list_devices", self.h.log)


class Pads(Base):
    A, B = "/dev/input/event21", "/dev/input/event22"

    def two(self):
        a = self.h.plug(FakePad(self.A, phys="a0:b1:c2:d3:e4:f5"))
        b = self.h.plug(FakePad(self.B, phys="usb-0000:08:00.0-2/input0", bustype=BUS_USB))
        return a, b

    def test_two_pads_both_watched_and_independent(self):
        a, b = self.two()
        a.hold(T0, T0 + 2.0)
        self.h.step()                       # scan
        self.h.step(ready=[self.A])
        self.h.run()
        self.assertEqual(len(self.watching()), 2)
        self.assertEqual(self.h.acts, ["swap"])

    def test_buttons_split_across_pads_make_no_combo(self):
        a, b = self.two()
        a.press(SEL, T0)
        b.press(STA, T0)
        a.release(SEL, T0 + 2)
        b.release(STA, T0 + 2)
        self.h.step()
        self.h.step(ready=[self.A, self.B])
        self.h.run()
        self.assertEqual(self.h.acts, [])

    def test_each_pad_can_trigger(self):
        a, b = self.two()
        a.hold(T0, T0 + 1.5)
        b.hold(T0 + 10, T0 + 16)
        self.h.step()
        self.h.step(ready=[self.A, self.B])
        self.h.run()
        self.assertEqual(sorted(self.h.acts), ["long", "swap"])

    def test_unplug_midhold_oserror_drops_pad_no_crash(self):
        a, b = self.two()
        a.press(SEL, T0)
        a.press(STA, T0)
        self.h.step()
        self.h.step(ready=[self.A])
        self.h.step(ready=[self.A], fn=lambda: a.queue.append(OSError(errno.ENODEV, "No such device")))
        # B keeps working afterwards
        self.h.step(ready=[self.B], fn=lambda: b.hold(T0 + 20, T0 + 22))
        self.h.run()
        self.assertIn("dropping %s" % self.A, self.h.log)
        self.assertTrue(self.h.closed_by_main[a.path])
        self.assertFalse(self.h.closed_by_main[b.path])
        self.assertEqual(self.h.acts, ["swap"])

    def test_unplug_then_replug_gets_fresh_tracker(self):
        a, _ = self.two()
        a.press(SEL, T0)
        a.press(STA, T0)
        self.h.step()
        self.h.step(ready=[self.A])
        self.h.step(ready=[self.A], fn=lambda: a.queue.append(OSError(errno.ENODEV, "gone")))
        new = {}

        def replug():
            self.h.unplug(self.A)          # hmm: path left the list for one rescan ...
        self.h.step(fn=replug, adv=2.5)

        def back():
            new["p"] = self.h.plug(FakePad(self.A))
            new["p"].release(STA, T0 + 10)  # a stale "release" from the old hold must not fire
            new["p"].release(SEL, T0 + 10)
        self.h.step(fn=back, adv=2.5)
        self.h.step(ready=[self.A])
        self.h.run()
        self.assertEqual(self.h.acts, [], "a hold started before the unplug must not carry over")

    def test_dead_fd_in_select_drops_only_that_pad(self):
        a, b = self.two()
        self.h.step()
        self.h.step(fn=a.close, exc=ValueError("file descriptor cannot be a negative integer (-1)"))
        self.h.step(ready=[self.B], fn=lambda: b.hold(T0, T0 + 2))
        self.h.run()
        self.assertTrue(self.h.closed_by_main[a.path])
        self.assertFalse(self.h.closed_by_main[b.path])
        self.assertEqual(self.h.acts, ["swap"], "pad B must keep working after A's fd died")

    def test_pad_missing_from_rescan_is_closed(self):
        a, b = self.two()
        self.h.step()
        self.h.step(fn=lambda: self.h.unplug(self.A), adv=2.5)
        self.h.step()
        self.h.run()
        self.assertTrue(self.h.closed_by_main[a.path])
        self.assertFalse(self.h.closed_by_main[b.path])

    def test_blockingioerror_is_not_a_drop(self):
        a, _ = self.two()
        self.h.step()
        self.h.step(ready=[self.A])         # queue empty -> BlockingIOError
        self.h.step()
        self.h.run()
        self.assertFalse(self.h.closed_by_main[a.path])
        self.assertNotIn("dropping", self.h.log)

    def test_no_pad_then_plug_later(self):
        late = FakePad(self.A)
        self.h.step()                        # sleep branch, nothing listed
        self.h.step()
        self.h.step(fn=lambda: self.h.plug(late), adv=2.5)
        self.h.step(ready=[self.A], fn=lambda: late.hold(T0, T0 + 6))
        self.h.run()
        self.assertGreaterEqual(self.h.sleeps, 1)
        self.assertEqual(self.h.acts, ["long"])


class Chatter(Base):
    A = "/dev/input/event21"

    def drive(self, fill):
        a = self.h.plug(FakePad(self.A))
        fill(a)
        self.h.step()
        self.h.step(ready=[self.A])
        self.h.run()
        return self.h.acts

    def test_autorepeat_value2_ignored_during_hold(self):
        def fill(a):
            a.press(SEL, T0)
            a.press(STA, T0)
            for i in range(1, 15):
                a.repeat(SEL, T0 + i * 0.1)
                a.repeat(STA, T0 + i * 0.1)
            a.release(STA, T0 + 1.5)
            a.release(SEL, T0 + 1.5)
        self.assertEqual(self.drive(fill), ["swap"])

    def test_autorepeat_as_first_event_is_not_a_press(self):
        def fill(a):
            a.repeat(SEL, T0)
            a.repeat(STA, T0)
            a.release(STA, T0 + 3)
            a.release(SEL, T0 + 3)
        self.assertEqual(self.drive(fill), [])

    def test_autorepeat_does_not_release_or_restart_timer(self):
        def fill(a):
            a.press(SEL, T0)
            a.press(STA, T0 + 0.2)
            a.repeat(STA, T0 + 1.0)          # must not move both_since
            a.release(STA, T0 + 1.25)         # 1.05 s since both down -> swap
            a.release(SEL, T0 + 1.26)
        self.assertEqual(self.drive(fill), ["swap"])

    def test_duplicate_press_does_not_reset_timer(self):
        def fill(a):
            a.press(SEL, T0)
            a.press(STA, T0)
            a.press(STA, T0 + 0.9)           # duplicate down, no release in between
            a.release(STA, T0 + 1.1)
            a.release(SEL, T0 + 1.11)
        self.assertEqual(self.drive(fill), ["swap"])

    def test_chatter_at_press_then_real_hold_is_one_swap(self):
        def fill(a):
            a.press(SEL, T0)
            a.press(STA, T0)
            a.release(STA, T0 + 0.010)        # contact bounce
            a.press(STA, T0 + 0.020)
            a.release(STA, T0 + 1.6)
            a.release(SEL, T0 + 1.601)
        self.assertEqual(self.drive(fill), ["swap"])

    def test_chatter_storm_under_1s_is_nothing(self):
        def fill(a):
            a.press(SEL, T0)
            for i in range(20):
                a.press(STA, T0 + i * 0.04)
                a.release(STA, T0 + i * 0.04 + 0.02)
            a.release(SEL, T0 + 1.0)
        self.assertEqual(self.drive(fill), [])

    def test_bounce_mid_hold_makes_one_action(self):
        # A 10 ms contact bounce on START 3 s into a 4.5 s hold (was a known gap: the
        # bounce ended hold #1 -> swap, the real release ended hold #2 -> swap again,
        # and the screen went to GNOME and straight back). The decision now waits 50 ms
        # and a bounce inside that continues the same hold.
        def fill(a):
            a.press(SEL, T0)
            a.press(STA, T0)
            a.release(STA, T0 + 3.0)
            a.press(STA, T0 + 3.010)
            a.release(STA, T0 + 4.5)
            a.release(SEL, T0 + 4.501)
        self.assertEqual(self.drive(fill), ["swap"], "bounce mid-hold produced a swap + swap-back")

    def test_bounce_in_a_long_hold_is_one_long(self):
        def fill(a):
            a.press(SEL, T0)
            a.press(STA, T0)
            a.release(SEL, T0 + 4.0)
            a.press(SEL, T0 + 4.02)
            a.release(SEL, T0 + 5.5)
            a.release(STA, T0 + 5.501)
        self.assertEqual(self.drive(fill), ["long"])

    def test_two_real_holds_50ms_apart_are_two_decisions(self):
        # a release followed by a press MORE than 50 ms later is a new hold
        def fill(a):
            a.press(SEL, T0)
            a.press(STA, T0)
            a.release(STA, T0 + 1.5)
            a.release(SEL, T0 + 1.501)
        a = self.h.plug(FakePad(self.A))
        fill(a)
        self.h.step()
        self.h.step(ready=[self.A])
        self.h.step(adv=0.1)                       # decided here
        self.h.step(ready=[self.A], fn=lambda: a.hold(T0 + 3, T0 + 4.5))
        self.h.run()
        self.assertEqual(self.h.acts, ["swap", "swap"])

    def test_decision_comes_50ms_after_the_release_not_at_it(self):
        a = self.h.plug(FakePad(self.A))
        a.press(SEL, T0)
        a.press(STA, T0)
        a.release(STA, T0 + 2.0)
        a.release(SEL, T0 + 2.001)
        seen = []
        rec = lambda: seen.append(list(self.h.acts))   # runs at the start of a round, before its poll
        self.h.step()                                  # scan
        self.h.step(ready=[self.A])                    # events read; polled at once: too early
        self.h.step(adv=0.02, fn=rec)                  # sees the poll made right after the events
        self.h.step(adv=0.02, fn=rec)                  # sees the poll at about +20 ms
        self.h.step(adv=0.04, fn=rec)                  # sees the poll at about +40 ms
        self.h.step(adv=0.02, fn=rec)                  # sees the poll at about +80 ms
        self.h.run(settle=False)
        self.assertEqual(seen, [[], [], [], ["swap"]])
        self.assertEqual(self.h.acts, ["swap"])

    def test_select_wakes_quickly_only_while_a_decision_waits(self):
        a = self.h.plug(FakePad(self.A))
        a.hold(T0, T0 + 2.0)
        self.h.step()
        self.h.step(ready=[self.A])
        self.h.step(adv=0.1)
        self.h.step(adv=0.1)
        self.h.run()
        # rounds: scan, events, (pending) 0.02 ... decided ..., idle 0.1
        self.assertEqual(self.h.timeouts[0], 0.1)
        self.assertEqual(self.h.timeouts[1], 0.1)
        self.assertEqual(self.h.timeouts[2], 0.02)
        self.assertEqual(self.h.timeouts[-1], 0.1)


class Act(unittest.TestCase):
    """combo.act() against bash stubs on a fail-closed PATH."""

    def setUp(self):
        self.h = Harness()
        self.addCleanup(self.h.cleanup)

    def run_act(self, kind, **mk):
        path, s = make_bin(self.h.tmp, **mk)
        err = io.StringIO()
        with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(err):
            exc = None
            try:
                combo.act(kind, self.h.rt, self.h.root)
            except Exception as e:  # noqa: BLE001 - we want to see it
                exc = e
        return s, err.getvalue(), exc

    def report(self):
        p = self.h.rt / "report.txt"
        return p.read_text() if p.exists() else ""

    ASK = "gdbus call --session --dest io.github.DevWebeloper.AuraGlass --object-path /io/github/DevWebeloper/AuraGlass --method io.github.DevWebeloper.AuraGlass.AskGameMode"

    def test_not_running_unit_busy_calls_nothing_else(self):
        # the unit is not fully down (a start or stop is going on): never ask, never act
        for unit in ("active", "activating", "deactivating"):
            for state in (None, "ended", "starting", "failed"):
                h = Harness()
                self.addCleanup(h.cleanup)
                h.game_mode(state=state)
                path, s = make_bin(h.tmp, unit=unit, gdbus=(0, "(true,)"))
                with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()):
                    combo.act("long", h.rt, h.root)
                    combo.act("swap", h.rt, h.root)
                self.assertEqual(calls(s, "gdbus"), [], (unit, state))
                self.assertEqual(calls(s, "systemd-run"), [], (unit, state))
                self.assertEqual(calls(s, "loginctl activate"), [], (unit, state))

    def test_not_running_without_systemctl_asks_nothing(self):
        # fail-closed: if systemd can't be asked, the Helper is not asked either
        for state in (None, "ended", "starting", "failed"):
            h = Harness()
            self.addCleanup(h.cleanup)
            h.game_mode(state=state)
            path, s = make_bin(h.tmp, gdbus=(0, "(true,)"))
            with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()) as err:
                combo.act("long", h.rt, h.root)
                combo.act("swap", h.rt, h.root)
            self.assertEqual(calls(s), [], "state=%r must not call anything" % state)
            self.assertIn("systemctl is-active", err.getvalue())

    def test_not_running_unit_down_gnome_active_asks_the_helper(self):
        for kind in ("swap", "long"):
            for unit in ("inactive", "failed", "unknown"):
                for state in (None, "ended", "starting", "failed"):
                    h = Harness()
                    self.addCleanup(h.cleanup)
                    h.game_mode(state=state)
                    path, s = make_bin(h.tmp, active="2", unit=unit, gdbus=(0, "(true,)"))
                    with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()) as err:
                        combo.act(kind, h.rt, h.root)
                    self.assertEqual(calls(s, "gdbus"), [self.ASK], (kind, unit, state))
                    self.assertEqual(calls(s, "systemd-run"), [])
                    self.assertEqual(calls(s, "loginctl activate"), [])
                    self.assertEqual(err.getvalue(), "")
                    self.assertFalse((h.rt / "report.txt").exists())

    def test_not_running_active_session_not_gnome_asks_nothing(self):
        # tty4 text login (Type tty), the login screen (no session), an empty seat, another user
        other = str(os.getuid() + 1)
        for what, active, over in (("tty", "5", {"Type": "tty"}), ("greeter", "c1", None),
                                   ("empty", "", None), ("other user", "5", {"User": other})):
            h = Harness()
            self.addCleanup(h.cleanup)
            path, s = make_bin(h.tmp, active=active, gnome=None, unit="inactive", gdbus=(0, "(true,)"))
            if over is not None:
                write_session(s, active, **over)
            with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()):
                combo.act("swap", h.rt, h.root)
                combo.act("long", h.rt, h.root)
            self.assertEqual(calls(s, "gdbus"), [], what)

    def test_helper_refusal_and_failure_are_logged_not_raised(self):
        for gdbus, want in (((0, "(false,)"), "did not open the dialog"),
                            ((1, ""), "AskGameMode failed")):
            h = Harness()
            self.addCleanup(h.cleanup)
            path, s = make_bin(h.tmp, active="2", unit="inactive", gdbus=gdbus)
            with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()) as err:
                combo.act("long", h.rt, h.root)
            self.assertIn(want, err.getvalue(), gdbus)
            self.assertFalse((h.rt / "report.txt").exists())

    def test_gdbus_missing_is_logged_not_raised(self):
        path, s = make_bin(self.h.tmp, active="2", unit="inactive")
        with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()) as err:
            combo.act("swap", self.h.rt, self.h.root)
        self.assertIn("AskGameMode failed", err.getvalue())

    def test_session_bus_address_reaches_gdbus(self):
        path, s = make_bin(self.h.tmp, active="2", unit="inactive", gdbus=(0, "(true,)"))
        env = {"PATH": path, "XDG_RUNTIME_DIR": "/run/user/4242"}
        with mock.patch.dict(os.environ, env), contextlib.redirect_stderr(io.StringIO()):
            os.environ.pop("DBUS_SESSION_BUS_ADDRESS", None)
            combo.act("swap", self.h.rt, self.h.root)
            os.environ["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=/custom/bus"
            combo.act("swap", self.h.rt, self.h.root)
        self.assertEqual((s / "gdbus-env.log").read_text().splitlines(),
                         ["bus=unix:path=/run/user/4242/bus", "bus=unix:path=/custom/bus"])

    def test_running_never_asks_the_helper_or_systemd(self):
        for kind in ("swap", "long"):
            h = Harness()
            self.addCleanup(h.cleanup)
            h.game_mode()
            path, s = make_bin(h.tmp, active="2", unit="inactive", gdbus=(0, "(true,)"))
            with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()):
                combo.act(kind, h.rt, h.root)
            self.assertEqual(calls(s, "gdbus"), [], kind)
            self.assertEqual(calls(s, "systemctl"), [], kind)

    def test_long_hold_running_starts_unit_once(self):
        self.h.game_mode()
        s, err, exc = self.run_act("long")
        self.assertIsNone(exc)
        sr = calls(s, "systemd-run")
        self.assertEqual(len(sr), 1)
        self.assertIn("--user", sr[0])
        self.assertIn("--unit=game-mode-end-gnome", sr[0])
        self.assertTrue(sr[0].rstrip().endswith("end-gnome.sh"))
        self.assertTrue((PROD / "end-gnome.sh").exists())
        self.assertIn("combo: long hold", self.report())

    def test_long_hold_while_end_gnome_running_systemd_run_fails_no_exception(self):
        self.h.game_mode()
        s, err, exc = self.run_act("long", sysrun_rc=1)
        self.assertIsNone(exc)
        self.assertIn("systemd-run end-gnome failed", err)
        self.assertNotIn("combo: long hold", self.report())

    def test_swap_while_end_gnome_is_running_still_swaps(self):
        self.h.game_mode()
        s, err, exc = self.run_act("swap", active="7", sysrun_rc=1)   # unit exists; irrelevant to swap
        self.assertIsNone(exc)
        self.assertEqual(calls(s, "loginctl activate"), ["loginctl activate 2"])
        self.assertIn("switched to session 2", self.report())

    def test_swap_from_gnome_goes_to_game(self):
        self.h.game_mode()
        s, err, exc = self.run_act("swap", active="2")
        self.assertEqual(calls(s, "loginctl activate"), ["loginctl activate 7"])

    def test_swap_after_gnome_ended_stale_id_logged_not_raised(self):
        self.h.game_mode()                    # state still "running", gnome id 2 is stale
        s, err, exc = self.run_act("swap", active="7", fail_activate="2")
        self.assertIsNone(exc)
        self.assertIn("loginctl activate 2 failed", err)
        self.assertNotIn("switched to session", self.report())

    # ---- the shared GNOME-session rule (same as end-gnome.sh and the launcher)
    def test_stale_recorded_id_uses_the_display_session(self):
        self.h.game_mode()                                   # recorded 2 is gone; the new login is 6
        s, err, exc = self.run_act("swap", active="7", gnome="6", display="6")
        self.assertIsNone(exc)
        self.assertEqual(calls(s, "loginctl activate"), ["loginctl activate 6"])
        self.assertIn("switched to session 6", self.report())

    def test_display_equal_to_game_session_is_rejected_and_reported(self):
        self.h.game_mode()
        path, s = make_bin(self.h.tmp, active="7", gnome=None, display="7")
        write_session(s, "7")                                # the game session looks like GNOME
        with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()):
            combo.act("swap", self.h.rt, self.h.root)
        self.assertEqual(calls(s, "loginctl activate"), [])
        # gdbus and loginctl list-sessions are not on the stub PATH: the login screen
        # fails closed, is reported, and nothing else is touched
        self.assertIn("combo: no GNOME session and could not show the login screen", self.report())

    def test_closing_and_remote_sessions_are_rejected(self):
        for over in ({"State": "closing"}, {"Remote": "yes"}):
            h = Harness()
            self.addCleanup(h.cleanup)
            h.game_mode()
            path, s = make_bin(h.tmp, active="7", gnome=None, display="2")
            write_session(s, "2", **over)                    # both the recorded id and Display
            with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()):
                combo.act("swap", h.rt, h.root)
            self.assertEqual(calls(s, "loginctl activate"), [], over)
            self.assertIn("no GNOME session", (h.rt / "report.txt").read_text(), over)

    def test_no_gnome_session_report_is_one_line_per_press(self):
        self.h.game_mode()
        s, err, exc = self.run_act("swap", active="7", gnome=None)
        self.assertIsNone(exc)
        self.assertEqual(calls(s, "loginctl activate"), [])
        self.assertEqual(len(self.report().splitlines()), 1)

    def test_no_gnome_session_swap_toward_the_game_still_works(self):
        self.h.game_mode()
        s, err, exc = self.run_act("swap", active="99", gnome=None)   # greeter on screen
        self.assertEqual(calls(s, "loginctl activate"), ["loginctl activate 7"])

    def test_session_properties_parsed_by_key_not_by_position(self):
        self.h.game_mode()
        path, s = make_bin(self.h.tmp, active="7", gnome=None)
        (s / "sess-2").write_text("User=%d\nState=online\nJunk=x=y\nRemote=no\nClass=user\nType=wayland\n" % os.getuid())
        with mock.patch.dict(os.environ, {"PATH": path}), contextlib.redirect_stderr(io.StringIO()):
            combo.act("swap", self.h.rt, self.h.root)
        self.assertEqual(calls(s, "loginctl activate"), ["loginctl activate 2"])

    def test_failing_activate_is_also_in_report_txt(self):
        self.h.game_mode()
        s, err, exc = self.run_act("swap", active="7", fail_activate="2")
        self.assertIn("combo: could not switch to session 2:", self.report())

    def test_swap_when_greeter_is_active_goes_to_game(self):
        self.h.game_mode()
        s, err, exc = self.run_act("swap", active="99")
        self.assertEqual(calls(s, "loginctl activate"), ["loginctl activate 7"])

    def test_systemd_run_missing_is_logged_not_raised(self):
        self.h.game_mode()
        s, err, exc = self.run_act("long", with_sysrun=False)
        self.assertIsNone(exc)
        self.assertIn("systemd-run end-gnome failed", err)

    def test_systemd_run_timeout_is_logged_not_raised(self):
        self.h.game_mode()
        with mock.patch.object(combo.subprocess, "run", side_effect=subprocess.TimeoutExpired("systemd-run", 10)), \
                contextlib.redirect_stderr(io.StringIO()) as err:
            combo.act("long", self.h.rt, self.h.root)
        self.assertIn("systemd-run end-gnome failed", err.getvalue())


class ActThroughMain(Base):
    """Whole path: fake pad -> tracker -> real act() -> stubs."""
    A = "/dev/input/event21"

    def go(self, *, path_kw=None, hold=(0, 2.0), steps_after=None):
        h = self.h
        path, s = make_bin(h.tmp, **(path_kw or {}))
        a = h.plug(FakePad(self.A))
        a.hold(T0 + hold[0], T0 + hold[1])
        h.step()
        h.step(ready=[self.A])
        if steps_after:
            steps_after(h, a, s)
        with mock.patch.dict(os.environ, {"PATH": path}):
            h.run(act="real")
        return s

    def test_long_hold_game_mode_not_running_does_nothing_without_systemctl(self):
        s = self.go(hold=(0, 6.0))
        self.assertEqual(calls(s), [])

    def test_hold_game_mode_not_running_asks_the_helper_via_main(self):
        for hold in ((0, 1.5), (0, 6.0)):
            self.h.game_mode(state="ended")
            s = self.go(hold=hold, path_kw=dict(active="2", unit="inactive", gdbus=(0, "(true,)")))
            self.assertEqual(len(calls(s, "gdbus")), 1, hold)
            self.assertEqual(calls(s, "systemd-run"), [])
            self.assertEqual(calls(s, "loginctl activate"), [])
            self.h.cleanup()
            self.h = Harness()
            self.addCleanup(self.h.cleanup)

    def test_long_hold_running_via_main(self):
        self.h.game_mode()
        s = self.go(hold=(0, 6.0))
        self.assertEqual(len(calls(s, "systemd-run")), 1)

    def test_swap_via_main(self):
        self.h.game_mode()
        s = self.go(hold=(0, 1.5))
        self.assertEqual(calls(s, "loginctl activate"), ["loginctl activate 2"])

    def test_swap_on_gnome_while_running_asks_via_main(self):
        self.h.game_mode()
        s = self.go(hold=(0, 1.5), path_kw=dict(active="2", gdbus=(0, "(true,)")))
        self.assertEqual(len(calls(s, "gdbus")), 1)
        self.assertEqual(calls(s, "loginctl activate"), [])

    def test_loginctl_missing_loop_survives_and_next_combo_works(self):
        self.h.game_mode()
        path, s = make_bin(self.h.tmp, with_loginctl=False)
        a = self.h.plug(FakePad(self.A))
        a.hold(T0, T0 + 1.5)                         # swap #1: loginctl missing -> FileNotFoundError
        self.h.step()
        self.h.step(ready=[self.A])
        self.h.step(adv=0.1)                         # the release is decided 50 ms later: swap #1 runs here

        def fix_and_press():
            make_bin(self.h.tmp)                     # loginctl appears
            a.hold(T0 + 20, T0 + 21.5)
        self.h.step(ready=[self.A], fn=fix_and_press)
        with mock.patch.dict(os.environ, {"PATH": path}):
            self.h.run(act="real")
        self.assertIn("action swap failed", self.h.log)
        self.assertEqual(calls(s, "loginctl activate"), ["loginctl activate 2"], "second combo must still work")

    def test_loginctl_hang_timeout_survives(self):
        self.h.game_mode()
        a = self.h.plug(FakePad(self.A))
        a.hold(T0, T0 + 1.5)
        self.h.step()
        self.h.step(ready=[self.A])
        with mock.patch.object(combo.subprocess, "run", side_effect=subprocess.TimeoutExpired("loginctl", 5)):
            self.h.run(act="real")
        self.assertIn("action swap failed", self.h.log)


# ----------------------------------------------------------------- runner
def main():
    loader = unittest.TestLoader()
    loader.testMethodPrefix = ""
    suite = unittest.TestSuite()
    for cls in (DeviceFilter, Pads, Chatter, Act, ActThroughMain):
        for name in loader.getTestCaseNames(cls):
            if name.startswith(("test_", "gap_")):
                suite.addTest(cls(name))
    npass = nfail = ngap = 0
    for t in suite:
        r = unittest.TestResult()
        t.run(r)
        label = "%s.%s" % (type(t).__name__, t._testMethodName)
        bad = r.failures + r.errors
        if t._testMethodName.startswith("gap_"):
            if bad:
                ngap += 1
                print("GAP   %s: %s" % (label, bad[0][1].strip().splitlines()[-1]))
            else:
                npass += 1
                print("PASS  %s (gap closed)" % label)
        elif bad:
            nfail += 1
            print("FAIL  %s" % label)
            print("      " + bad[0][1].strip().splitlines()[-1])
        else:
            npass += 1
            print("PASS  %s" % label)
    shutil.rmtree(SCRATCH, ignore_errors=True)
    print("combo-extra: %d passed, %d failed, %d known gaps" % (npass, nfail, ngap))
    return 1 if nfail else 0


if __name__ == "__main__":
    sys.exit(main())
