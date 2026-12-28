import contextlib
import io
import os
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import combo
from combo import ComboTracker, pick_target, read_ids

SEL, STA = 314, 315
SETTLE = 0.06   # a bit more than the 50 ms debounce


def hold(t, t0, t1, rel=STA, second_at=None):
    """Press SEL at t0, STA at second_at (default t0); release `rel` at t1.
    Returns the decision once the debounce has passed (the release itself
    never decides)."""
    t.update(SEL, 1, t0)
    t.update(STA, 1, t0 if second_at is None else second_at)
    assert t.update(rel, 0, t1) is None
    return t.poll(t1 + SETTLE)


class Tracker(unittest.TestCase):
    def test_under_1s_nothing(self):
        self.assertIsNone(hold(ComboTracker(), 0, 0.99))

    def test_swap_at_1s(self):
        self.assertEqual(hold(ComboTracker(), 0, 1.0), "swap")

    def test_swap_just_under_5s(self):
        self.assertEqual(hold(ComboTracker(), 0, 4.99), "swap")

    def test_long_at_5s(self):
        self.assertEqual(hold(ComboTracker(), 0, 5.0), "long")
        self.assertEqual(hold(ComboTracker(), 0, 30), "long")

    def test_time_counts_from_second_button(self):
        # SEL at 0, STA at 2: both down only from t=2 -> released at 2.9 is 0.9 s
        self.assertIsNone(hold(ComboTracker(), 0, 2.9, second_at=2.0))
        self.assertEqual(hold(ComboTracker(), 0, 3.0, second_at=2.0), "swap")

    def test_no_action_before_release(self):
        t = ComboTracker()
        t.update(SEL, 1, 0)
        self.assertIsNone(t.update(STA, 1, 0.1))
        self.assertIsNone(t.poll(9))

    def test_one_action_per_hold(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)
        self.assertIsNone(t.update(STA, 0, 2))      # the release only starts the debounce
        self.assertEqual(t.poll(2 + SETTLE), "swap")
        self.assertIsNone(t.update(SEL, 0, 2.1))   # second release: nothing
        self.assertIsNone(t.poll(3))

    def test_rearms_after_release(self):
        t = ComboTracker()
        self.assertEqual(hold(t, 0, 1.5), "swap")
        t.update(SEL, 0, 1.6)
        self.assertEqual(hold(t, 10, 11.5), "swap")

    def test_release_resets(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)
        self.assertIsNone(t.update(STA, 0, 0.5))    # short: nothing
        t.update(STA, 1, 0.6)                       # new hold starts at 0.6
        self.assertIsNone(t.update(SEL, 0, 1.2))    # only 0.6 s
        t.update(SEL, 1, 2.0)                       # new hold at 2.0
        self.assertIsNone(t.update(SEL, 0, 3.05))
        self.assertEqual(t.poll(3.05 + SETTLE), "swap")

    def test_autorepeat_ignored(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)
        for i in range(1, 20):
            self.assertIsNone(t.update(SEL, 2, i * 0.1))
            self.assertIsNone(t.update(STA, 2, i * 0.1))
        self.assertIsNone(t.update(SEL, 0, 2.0))
        self.assertEqual(t.poll(2.0 + SETTLE), "swap")

    def test_other_buttons_ignored(self):
        t = ComboTracker()
        t.update(304, 1, 0); t.update(STA, 1, 0)
        self.assertIsNone(t.update(STA, 0, 5))
        self.assertIsNone(t.update(304, 0, 5))

    def test_release_without_press_ignored(self):
        self.assertIsNone(ComboTracker().update(SEL, 0, 5))

    def test_poll_none(self):
        self.assertIsNone(ComboTracker().poll(100))


class Debounce(unittest.TestCase):
    """A release waits 50 ms; both buttons down again inside that time is a
    contact bounce and the original hold goes on."""

    def both(self, t, t0=0.0):
        t.update(SEL, 1, t0)
        t.update(STA, 1, t0)

    def test_bounce_10ms_mid_hold_is_one_decision(self):
        t = ComboTracker()
        self.both(t)
        self.assertIsNone(t.update(STA, 0, 3.0))       # bounce: up ...
        self.assertIsNone(t.update(STA, 1, 3.010))     # ... and down again 10 ms later
        self.assertIsNone(t.poll(3.2))                 # nothing was decided in between
        self.assertIsNone(t.update(STA, 0, 4.5))       # the real release
        self.assertEqual(t.poll(4.5 + SETTLE), "swap")
        self.assertIsNone(t.poll(10))                  # and only one

    def test_bounce_keeps_the_original_start(self):
        # held 4.0 s at the bounce, 5.2 s from the first press: the whole hold is
        # LONG even though the part after the bounce is only 1.2 s
        t = ComboTracker()
        self.both(t)
        t.update(STA, 0, 4.0)
        t.update(STA, 1, 4.02)
        t.update(STA, 0, 5.2)
        self.assertEqual(t.poll(5.2 + SETTLE), "long")

    def test_bounce_under_swap_time_does_not_restart_the_timer(self):
        t = ComboTracker()
        self.both(t)
        t.update(SEL, 0, 0.98)
        t.update(SEL, 1, 0.99)
        t.update(SEL, 0, 1.2)
        self.assertEqual(t.poll(1.2 + SETTLE), "swap")   # 1.2 s from the first press

    def test_real_release_decides_after_50ms_via_poll(self):
        t = ComboTracker()
        self.both(t)
        self.assertIsNone(t.update(STA, 0, 2.0))
        self.assertIsNone(t.poll(2.0))
        self.assertIsNone(t.poll(2.049))
        self.assertEqual(t.poll(2.06), "swap")
        self.assertIsNone(t.poll(2.07))                  # handed out once

    def test_long_decision_also_waits(self):
        t = ComboTracker()
        self.both(t)
        self.assertIsNone(t.update(SEL, 0, 6.0))
        self.assertIsNone(t.poll(6.04))
        self.assertEqual(t.poll(6.06), "long")

    def test_new_hold_after_the_debounce_is_not_a_bounce(self):
        # the first hold's decision must come out when the next press arrives
        # before poll() ran, and the new hold must start at its own time
        t = ComboTracker()
        self.both(t)
        self.assertIsNone(t.update(STA, 0, 2.0))
        self.assertEqual(t.update(STA, 1, 2.2), "swap")  # 200 ms later: decided, new hold
        self.assertIsNone(t.update(STA, 0, 2.6))         # new hold is 0.4 s: nothing
        self.assertIsNone(t.poll(3))

    def test_clock_stepping_back_does_not_hold_a_decision_forever(self):
        t = ComboTracker()
        self.both(t, 100.0)
        t.update(STA, 0, 102.0)
        self.assertEqual(t.poll(50.0), "swap")


class Ids(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.rt = Path(self.tmp.name, "rt"); self.rt.mkdir()
        self.root = Path(self.tmp.name, "root"); self.root.mkdir()
        self.addCleanup(self.tmp.cleanup)

    def test_none_when_not_running(self):
        no_find = lambda recorded, game: ""
        (self.root / "gnome-session").write_text("4\n")
        (self.rt / "game-session").write_text("8\n")
        (self.rt / "state").write_text("ended\n")
        self.assertIsNone(read_ids(self.rt, self.root, no_find))
        (self.rt / "state").unlink()
        self.assertIsNone(read_ids(self.rt, self.root, no_find))
        (self.rt / "state").write_text("running\n")
        (self.rt / "game-session").unlink()
        self.assertIsNone(read_ids(self.rt, self.root, no_find))

    def test_ok(self):
        (self.rt / "state").write_text("running\n")
        (self.rt / "game-session").write_text("8\n")
        (self.root / "gnome-session").write_text("4\n")
        seen = []
        keep = lambda recorded, game: seen.append((recorded, game)) or recorded
        self.assertEqual(read_ids(self.rt, self.root, keep), ("8", "4"))
        self.assertEqual(seen, [("4", "8")])   # the resolver gets the recorded id and the game id

    def test_resolver_answer_is_used_when_file_missing_and_empty_means_none(self):
        (self.rt / "state").write_text("running\n")
        (self.rt / "game-session").write_text("8\n")
        self.assertEqual(read_ids(self.rt, self.root, lambda recorded, game: "4"), ("8", "4"))
        # no GNOME session: still (game, ""), so a swap toward the game keeps working
        self.assertEqual(read_ids(self.rt, self.root, lambda recorded, game: ""), ("8", ""))


class FakeLoginctl:
    """A loginctl for subprocess.run. sessions: id -> dict of properties. Output
    of show-session is key=value lines in REVERSED -p order (logind does not
    keep it), only for the properties that were asked."""
    UID = os.getuid()

    def __init__(self, sessions=None, display="", active="8", activate_rc=0):
        self.sessions = sessions or {}
        self.display, self.active, self.activate_rc = display, active, activate_rc
        self.calls = []

    @classmethod
    def gnome(cls, **over):
        d = {"Type": "wayland", "Class": "user", "Remote": "no", "State": "active", "User": str(cls.UID)}
        d.update(over)
        return d

    def __call__(self, cmd, **kw):
        self.calls.append(cmd)
        out, err, rc = "", "", 0
        if cmd[:2] == ["loginctl", "show-session"]:
            props = [cmd[i + 1] for i, a in enumerate(cmd) if a == "-p"]
            if cmd[2] in self.sessions and "--value" in cmd:
                out = self.sessions[cmd[2]].get(props[0], "") + "\n"
            elif cmd[2] in self.sessions:
                out = "".join("%s=%s\n" % (p, self.sessions[cmd[2]].get(p, "")) for p in reversed(props))
            else:
                rc, err = 1, "Failed to get session properties: No session '%s' known\n" % cmd[2]
        elif cmd[:2] == ["loginctl", "show-user"]:
            assert cmd[2] == str(self.UID) and cmd[3:] == ["-p", "Display", "--value"], cmd
            out = self.display + "\n"
        elif cmd[:2] == ["loginctl", "show-seat"]:
            out = self.active + "\n"
        elif cmd[:2] == ["loginctl", "list-sessions"]:
            out = "".join("%s 1000 u seat0 -\n" % sid for sid in self.sessions)
        elif cmd[:2] == ["loginctl", "activate"]:
            rc, err = self.activate_rc, "Failed to activate session %s: boom\n" % cmd[2] if self.activate_rc else ""
        return type("R", (), {"returncode": rc, "stdout": out, "stderr": err})()

    def activated(self):
        return [c[2] for c in self.calls if c[:2] == ["loginctl", "activate"]]


class FakeOffer(FakeLoginctl):
    """FakeLoginctl plus systemctl is-active and gdbus, for the not-running path."""

    def __init__(self, *a, unit="inactive", gdbus_out="(true,)\n", gdbus_rc=0, gdbus_err="",
                 gamescope="inactive", busctl_rc=0, gdbus_moves=None, **kw):
        super().__init__(*a, **kw)
        self.unit, self.gdbus_out, self.gdbus_rc, self.gdbus_err = unit, gdbus_out, gdbus_rc, gdbus_err
        self.gamescope, self.busctl_rc = gamescope, busctl_rc
        self.gdbus_moves = gdbus_moves   # session that takes the screen when gdbus succeeds
        self.envs = []

    def __call__(self, cmd, **kw):
        if cmd[:3] == ["systemctl", "--user", "is-active"]:
            assert cmd[3] == "gamescope-session.target", cmd
            self.calls.append(cmd)
            return type("R", (), {"returncode": 0 if self.gamescope == "active" else 3,
                                  "stdout": self.gamescope + "\n", "stderr": ""})()
        if cmd[0] in ("busctl", "steam") or cmd[:3] == ["systemctl", "--user", "stop"]:
            self.calls.append(cmd)
            rc = self.busctl_rc if cmd[0] == "busctl" else 0
            return type("R", (), {"returncode": rc, "stdout": "", "stderr": "denied\n" if rc else ""})()
        if cmd[0] == "systemctl":
            assert cmd == ["systemctl", "is-active", "game-mode-keep-apps.service"], cmd
            self.calls.append(cmd)
            return type("R", (), {"returncode": 0 if self.unit == "active" else 3,
                                  "stdout": self.unit + "\n", "stderr": ""})()
        if cmd[0] == "gdbus":
            self.calls.append(cmd)
            self.envs.append(kw.get("env"))
            self.timeouts = getattr(self, "timeouts", []) + [kw.get("timeout")]
            if self.gdbus_rc == 0 and self.gdbus_moves:
                self.active = self.gdbus_moves
            return type("R", (), {"returncode": self.gdbus_rc, "stdout": self.gdbus_out,
                                  "stderr": self.gdbus_err})()
        return super().__call__(cmd, **kw)

    def asked(self):
        return [c for c in self.calls if c[0] == "gdbus"]

    def leaving(self):
        """The old-style Game Mode switch steps, in the order they were run."""
        return [c for c in self.calls if c[0] in ("busctl", "steam") or c[:3] == ["systemctl", "--user", "stop"]]


class Resolve(unittest.TestCase):
    """The shared GNOME-session rule: recorded id if it passes, else the user's
    Display session if it passes, else "". Never the game session, never a tty guess."""

    def resolve(self, fake, recorded="4", game="8"):
        with mock.patch.object(combo.subprocess, "run", side_effect=fake):
            return combo.resolve_gnome_session(recorded, game)

    def test_recorded_id_used_while_it_passes(self):
        fake = FakeLoginctl({"4": FakeLoginctl.gnome()}, display="6")
        self.assertEqual(self.resolve(fake), "4")
        self.assertFalse(any(c[1] == "show-user" for c in fake.calls))

    def test_online_state_passes_too(self):
        self.assertEqual(self.resolve(FakeLoginctl({"4": FakeLoginctl.gnome(State="online")})), "4")

    def test_stale_recorded_id_falls_back_to_display(self):
        # End GNOME + a new login: session 4 is gone, the new GNOME is 6
        fake = FakeLoginctl({"6": FakeLoginctl.gnome()}, display="6")
        self.assertEqual(self.resolve(fake), "6")

    def test_closing_recorded_id_falls_back_to_display(self):
        fake = FakeLoginctl({"4": FakeLoginctl.gnome(State="closing"), "6": FakeLoginctl.gnome()}, display="6")
        self.assertEqual(self.resolve(fake), "6")

    def test_display_equal_to_game_session_rejected(self):
        # after End GNOME the user's Display can be the game session itself
        fake = FakeLoginctl({"8": FakeLoginctl.gnome()}, display="8")
        self.assertEqual(self.resolve(fake), "")

    def test_recorded_equal_to_game_session_rejected(self):
        fake = FakeLoginctl({"8": FakeLoginctl.gnome()}, display="")
        self.assertEqual(self.resolve(fake, recorded="8"), "")

    def test_closing_state_rejected(self):
        fake = FakeLoginctl({"4": FakeLoginctl.gnome(State="closing")}, display="4")
        self.assertEqual(self.resolve(fake), "")

    def test_remote_session_rejected(self):
        fake = FakeLoginctl({"4": FakeLoginctl.gnome(Remote="yes")}, display="4")
        self.assertEqual(self.resolve(fake), "")

    def test_other_rejections(self):
        for bad in ({"Type": "x11"}, {"Type": "tty"}, {"Class": "greeter"}, {"User": "1"}, {"State": "lingering"}):
            fake = FakeLoginctl({"4": FakeLoginctl.gnome(**bad)}, display="")
            self.assertEqual(self.resolve(fake), "", bad)

    def test_nothing_recorded_no_display(self):
        self.assertEqual(self.resolve(FakeLoginctl(), recorded=""), "")

    def test_never_guesses_tty2(self):
        fake = FakeLoginctl({"2": dict(FakeLoginctl.gnome(), TTY="tty2")}, display="")
        self.assertEqual(self.resolve(fake), "")

    def test_loginctl_missing_means_none(self):
        with mock.patch.object(combo.subprocess, "run", side_effect=FileNotFoundError("loginctl")):
            self.assertEqual(combo.resolve_gnome_session("4", "8"), "")


class Target(unittest.TestCase):
    def test_pick_target(self):
        self.assertEqual(pick_target("8", "8", "4"), "4")
        self.assertEqual(pick_target("4", "8", "4"), "8")
        self.assertEqual(pick_target("7", "8", "4"), "8")


class LongHold(unittest.TestCase):
    """act("long", ...): start end-gnome.sh as a user unit, only while game mode runs."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.rt = Path(self.tmp.name, "rt"); self.rt.mkdir()
        self.root = Path(self.tmp.name, "root"); self.root.mkdir()
        self.addCleanup(self.tmp.cleanup)

    def running(self):
        (self.rt / "state").write_text("running\n")
        (self.rt / "game-session").write_text("8\n")
        (self.root / "gnome-session").write_text("4\n")

    def report(self):
        p = self.rt / "report.txt"
        return p.read_text() if p.exists() else ""

    def result(self, rc=0, err=""):
        return type("R", (), {"returncode": rc, "stdout": "", "stderr": err})()

    def test_starts_unit(self):
        self.running()
        with mock.patch.object(combo.subprocess, "run", return_value=self.result()) as run:
            combo.act("long", self.rt, self.root)
        run.assert_called_once()
        cmd = run.call_args[0][0]
        script = str(Path(combo.__file__).resolve().parent / "end-gnome.sh")
        self.assertEqual(cmd, ["systemd-run", "--user", "--quiet", "--collect",
                               "--unit=game-mode-end-gnome", "bash", script])
        self.assertIn("combo: long hold: asking to end GNOME", self.report())
        self.assertNotIn("not built yet", self.report())

    def test_not_running_never_starts_end_gnome(self):
        (self.rt / "state").write_text("ended\n")
        fake = FakeOffer({"4": FakeLoginctl.gnome()}, active="4", unit="active")
        with mock.patch.object(combo.subprocess, "run", side_effect=fake):
            combo.act("long", self.rt, self.root)
        self.assertEqual(fake.calls, [["systemctl", "is-active", "game-mode-keep-apps.service"]])
        self.assertEqual(self.report(), "")

    def test_systemd_run_failure_is_logged_not_raised(self):
        self.running()
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run",
                               return_value=self.result(1, "Unit game-mode-end-gnome.service already exists.")), \
                contextlib.redirect_stderr(err):
            combo.act("long", self.rt, self.root)
        self.assertIn("already exists", err.getvalue())
        self.assertNotIn("asking to end GNOME", self.report())

    def test_oserror_is_logged_not_raised(self):
        self.running()
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=FileNotFoundError("systemd-run")), \
                contextlib.redirect_stderr(err):
            combo.act("long", self.rt, self.root)
        self.assertIn("systemd-run end-gnome failed", err.getvalue())
        self.assertNotIn("asking to end GNOME", self.report())

    def test_swap_still_uses_loginctl(self):
        self.running()
        fake = FakeLoginctl({"4": FakeLoginctl.gnome()}, active="8")
        with mock.patch.object(combo.subprocess, "run", side_effect=fake):
            combo.act("swap", self.rt, self.root)
        self.assertEqual(fake.calls[-1], ["loginctl", "activate", "4"])
        self.assertTrue(all(c[0] != "systemd-run" for c in fake.calls))
        self.assertIn("combo: switched to session 4", self.report())

    def test_long_hold_does_not_ask_loginctl(self):
        self.running()
        with mock.patch.object(combo.subprocess, "run", return_value=self.result()) as run:
            combo.act("long", self.rt, self.root)
        self.assertEqual([c[0][0][0] for c in run.call_args_list], ["systemd-run"])

    def test_swap_with_stale_recorded_id_uses_display(self):
        self.running()
        fake = FakeLoginctl({"6": FakeLoginctl.gnome()}, display="6", active="8")
        with mock.patch.object(combo.subprocess, "run", side_effect=fake):
            combo.act("swap", self.rt, self.root)
        self.assertEqual(fake.activated(), ["6"])

    def test_swap_with_no_gnome_session_opens_the_login_screen(self):
        self.running()
        fake = FakeOffer({}, display="8", active="8", gdbus_moves="c1")   # GNOME ended; Display is the game session
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=fake), contextlib.redirect_stderr(err):
            combo.act("swap", self.rt, self.root)
        self.assertEqual(fake.asked(), [[
            "gdbus", "call", "--system", "--dest", "org.gnome.DisplayManager",
            "--object-path", "/org/gnome/DisplayManager/LocalDisplayFactory",
            "--method", "org.gnome.DisplayManager.LocalDisplayFactory.CreateTransientDisplay"]])
        self.assertEqual(fake.activated(), [])
        self.assertIn("combo: no GNOME session; showing the login screen", self.report())
        self.assertEqual(len(self.report().splitlines()), 1)
        self.assertIn("GDM showed the login screen", err.getvalue())
        self.assertTrue((self.rt / "login-requested").exists())   # end-gnome.sh stops pulling back

    def test_gdm_yes_but_screen_stays_falls_back_to_a_greeter(self):
        self.running()
        fake = FakeOffer({"c3": {"Class": "greeter", "Seat": "seat0", "State": "online"}}, display="8", active="8")
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=fake), mock.patch.object(combo.time, "sleep") as nap, \
                contextlib.redirect_stderr(err):
            combo.act("swap", self.rt, self.root)
        self.assertEqual(nap.call_count, combo.LOGIN_POLL)
        self.assertEqual(fake.activated(), ["c3"])
        self.assertIn("the screen stayed on the game", err.getvalue())
        self.assertIn("activated the greeter session c3", err.getvalue())

    def test_login_screen_falls_back_to_an_existing_greeter(self):
        self.running()
        greeter = {"Class": "greeter", "Seat": "seat0", "Type": "wayland", "State": "online", "User": "gdm"}
        sessions = {"c1": dict(greeter, Seat="seat1"), "c2": dict(greeter, Class="user"), "c3": greeter}
        fake = FakeOffer(sessions, display="8", active="8", gdbus_rc=1, gdbus_err="Error: not allowed")
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=fake), contextlib.redirect_stderr(err):
            combo.act("swap", self.rt, self.root)
        self.assertEqual(fake.activated(), ["c3"])
        self.assertIn("CreateTransientDisplay failed: Error: not allowed", err.getvalue())
        self.assertIn("combo: no GNOME session; showing the login screen", self.report())

    def test_login_screen_failure_is_logged_not_raised(self):
        self.running()
        for fake in (FakeOffer({}, display="8", active="8", gdbus_rc=1, gdbus_err="nope"),
                     FakeOffer({"c3": {"Class": "greeter", "Seat": "seat0", "State": "online"}},
                               display="8", active="8", gdbus_rc=1, gdbus_err="nope", activate_rc=1)):
            err = io.StringIO()
            with mock.patch.object(combo.subprocess, "run", side_effect=fake), contextlib.redirect_stderr(err):
                combo.run_action("swap", self.rt, self.root)
            self.assertIn("could not show the login screen", err.getvalue())
        self.assertEqual(self.report().count("could not show the login screen"), 2)
        self.assertNotIn("showing the login screen\n", self.report())

    def test_login_screen_survives_missing_tools(self):
        self.running()
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=OSError("no gdbus")), \
                contextlib.redirect_stderr(err):
            combo.open_login_screen(self.rt, "8")
        self.assertIn("could not show the login screen", err.getvalue())

    def test_swap_toward_game_still_works_with_no_gnome_session(self):
        self.running()
        fake = FakeLoginctl({}, display="", active="99")   # greeter on screen, no GNOME
        with mock.patch.object(combo.subprocess, "run", side_effect=fake):
            combo.act("swap", self.rt, self.root)
        self.assertEqual(fake.activated(), ["8"])
        self.assertIn("switched to session 8", self.report())

    def test_failing_activate_is_reported_not_only_logged(self):
        self.running()
        fake = FakeLoginctl({"4": FakeLoginctl.gnome()}, active="8", activate_rc=1)
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=fake), contextlib.redirect_stderr(err):
            combo.act("swap", self.rt, self.root)
        self.assertIn("loginctl activate 4 failed", err.getvalue())
        self.assertIn("combo: could not switch to session 4: Failed to activate session 4", self.report())
        self.assertNotIn("switched to session", self.report())


class OfferGameMode(unittest.TestCase):
    """act() while game mode is NOT running: ask the Helper for its dialog
    (D-Bus AskGameMode) if the unit is fully down and GNOME is on the screen.
    And while it runs: a pad swap away from GNOME asks too (run_action, KI-55)."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.rt = Path(self.tmp.name, "rt"); self.rt.mkdir()
        self.root = Path(self.tmp.name, "root"); self.root.mkdir()
        self.addCleanup(self.tmp.cleanup)

    def act(self, kind, fake, state=None):
        if state is not None:
            (self.rt / "state").write_text(state + "\n")
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=fake), contextlib.redirect_stderr(err):
            combo.act(kind, self.rt, self.root)
        return err.getvalue()

    def gnome(self, **kw):
        return FakeOffer({"4": FakeLoginctl.gnome()}, active="4", **kw)

    def test_asks_the_helper_for_both_kinds(self):
        for kind in ("swap", "long"):
            for state in (None, "ended", "starting", "failed"):
                fake = self.gnome()
                err = self.act(kind, fake, state)
                self.assertEqual(fake.asked(), [[
                    "gdbus", "call", "--session", "--dest", "io.github.DevWebeloper.AuraGlass",
                    "--object-path", "/io/github/DevWebeloper/AuraGlass",
                    "--method", "io.github.DevWebeloper.AuraGlass.AskGameMode"]], (kind, state))
                self.assertEqual(fake.timeouts, [5])
                self.assertEqual(err, "")
                self.assertEqual(fake.activated(), [])
                self.assertFalse((self.rt / "report.txt").exists())

    def test_unit_down_states_all_ask(self):
        for unit in ("inactive", "failed", "unknown"):
            fake = self.gnome(unit=unit)
            self.act("swap", fake)
            self.assertEqual(len(fake.asked()), 1, unit)

    def test_unit_busy_or_unreadable_does_not_ask(self):
        for unit in ("active", "activating", "deactivating", "reloading", ""):
            fake = self.gnome(unit=unit)
            self.act("swap", fake)
            self.act("long", fake)
            self.assertEqual(fake.asked(), [], unit)

    def test_unit_is_checked_before_the_session(self):
        fake = self.gnome(unit="activating")
        self.act("long", fake)
        self.assertEqual([c[0] for c in fake.calls], ["systemctl"])

    def test_active_session_must_be_gnome(self):
        other = str(os.getuid() + 1)
        cases = {
            "tty login": FakeOffer({"5": FakeLoginctl.gnome(Type="tty")}, active="5"),
            "greeter (no session)": FakeOffer({}, active="c1"),
            "empty seat": FakeOffer({}, active=""),
            "other user": FakeOffer({"5": FakeLoginctl.gnome(User=other)}, active="5"),
            "remote": FakeOffer({"5": FakeLoginctl.gnome(Remote="yes")}, active="5"),
            "closing": FakeOffer({"5": FakeLoginctl.gnome(State="closing")}, active="5"),
            "greeter class": FakeOffer({"5": FakeLoginctl.gnome(Class="greeter")}, active="5"),
        }
        for name, fake in cases.items():
            for kind in ("swap", "long"):
                self.act(kind, fake)
            self.assertEqual(fake.asked(), [], name)

    def test_helper_false_is_logged(self):
        fake = self.gnome(gdbus_out="(false,)\n")
        err = self.act("swap", fake)
        self.assertIn("did not open the dialog", err)
        self.assertIn("(false,)", err)

    def test_gdbus_failure_is_logged_not_raised(self):
        fake = self.gnome(gdbus_rc=1, gdbus_err="Error: The name is not owned")
        err = self.act("long", fake)
        self.assertIn("AskGameMode failed: Error: The name is not owned", err)

    def test_gdbus_missing_or_hanging_is_logged_not_raised(self):
        for exc in (FileNotFoundError("gdbus"), combo.subprocess.TimeoutExpired("gdbus", 5)):
            def fake(cmd, **kw):
                if cmd[0] == "gdbus":
                    raise exc
                return self.gnome()(cmd, **kw)
            err = self.act("swap", fake)
            self.assertIn("AskGameMode failed", err)

    def test_systemctl_missing_means_no_ask(self):
        def fake(cmd, **kw):
            raise FileNotFoundError(cmd[0])
        err = self.act("swap", fake)
        self.assertIn("systemctl is-active", err)

    def test_session_bus_is_filled_in_when_missing(self):
        fake = self.gnome()
        with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": "/run/user/4242"}):
            os.environ.pop("DBUS_SESSION_BUS_ADDRESS", None)
            self.act("swap", fake)
        self.assertEqual(fake.envs[0]["DBUS_SESSION_BUS_ADDRESS"], "unix:path=/run/user/4242/bus")

    def test_session_bus_is_kept_when_set(self):
        fake = self.gnome()
        with mock.patch.dict(os.environ, {"DBUS_SESSION_BUS_ADDRESS": "unix:path=/x/bus"}):
            self.act("swap", fake)
        self.assertEqual(fake.envs[0]["DBUS_SESSION_BUS_ADDRESS"], "unix:path=/x/bus")

    def press_running(self, kind, fake, how=None):
        """One pad press (or `how`) while game mode runs: game 8, GNOME 4."""
        (self.rt / "state").write_text("running\n")
        (self.rt / "game-session").write_text("8\n")
        (self.root / "gnome-session").write_text("4\n")
        r = type("R", (), {"returncode": 0, "stdout": "", "stderr": ""})()
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=lambda c, **k: fake(c, **k) if c[0] != "systemd-run" else r), \
                contextlib.redirect_stderr(err):
            (how or combo.run_action)(kind, self.rt, self.root)
        self.assertFalse(any(c[0] == "systemctl" for c in fake.calls), kind)
        return err.getvalue()

    def test_running_on_gnome_asks_instead_of_switching(self):
        fake = self.gnome()
        self.assertEqual(self.press_running("swap", fake), "")
        self.assertEqual(len(fake.asked()), 1)
        self.assertEqual(fake.activated(), [])

    def test_running_on_gnome_switches_when_the_helper_cannot_ask(self):
        cases = {
            "full-screen window": self.gnome(gdbus_out="(false,)\n"),
            "lock screen": self.gnome(gdbus_rc=1, gdbus_err="Error: org.freedesktop.DBus.Error.ServiceUnknown"),
        }
        for name, fake in cases.items():
            err = self.press_running("swap", fake)
            self.assertEqual(len(fake.asked()), 1, name)
            self.assertEqual(fake.activated(), ["8"], name)
            self.assertNotIn("press ignored", err, name)

    def test_running_in_the_game_or_at_the_login_screen_never_asks(self):
        for active, target in (("8", "4"), ("99", "8")):
            fake = FakeOffer({"4": FakeLoginctl.gnome()}, active=active)
            self.press_running("swap", fake)
            self.assertEqual(fake.asked(), [], active)
            self.assertEqual(fake.activated(), [target], active)

    def test_running_long_hold_never_asks_the_helper(self):
        fake = self.gnome()
        self.press_running("long", fake)
        self.assertEqual(fake.asked(), [])

    def test_running_swap_without_the_pad_never_asks(self):
        # --swap (steamos-session-select) calls act() without ask
        fake = self.gnome()
        self.press_running("swap", fake, how=combo.act)
        self.assertEqual(fake.asked(), [])
        self.assertEqual(fake.activated(), ["8"])


class Pad(unittest.TestCase):
    class Dev:
        class info:
            bustype = 3
        def __init__(self, name, phys, bustype=3):
            self.name, self.phys = name, phys
            self.info = type("I", (), {"bustype": bustype})

    def test_filter(self):
        D = self.Dev
        self.assertTrue(combo.is_physical_pad(D("Microsoft Xbox Series S|X Controller", "usb-0000:08:00.0-2/input0")))
        self.assertTrue(combo.is_physical_pad(D("Xbox Wireless Controller", "a0:b1:c2:d3:e4:f5", 5)))
        self.assertFalse(combo.is_physical_pad(D("Microsoft X-Box 360 pad 0", "")))
        self.assertFalse(combo.is_physical_pad(D("Steam Virtual Gamepad", "")))
        self.assertFalse(combo.is_physical_pad(D("Some Virtual Pad", "usb-x/input0")))
        self.assertFalse(combo.is_physical_pad(D("pad", "py-evdev-uinput")))
        self.assertFalse(combo.is_physical_pad(D("pad", "usb-x/input0", 6)))


class Resync(unittest.TestCase):
    """SYN_DROPPED and pad open: the tracker takes the pad's real button state."""

    def test_lost_release_without_resync_lets_one_button_swap(self):
        # the bug this guards: release lost, later ONE button held 1.2 s fires
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)      # both down, then both
        t.down.clear()                                # ... releases are lost; SEL
        t.update(SEL, 1, 60)                          # alone is pressed a minute later
        self.assertIsNone(t.update(SEL, 0, 61.2))
        self.assertEqual(t.poll(61.2 + SETTLE), "long")

    def test_lost_release_is_dropped_by_resync(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)
        self.assertTrue(t.resync([], 0.5))            # both up now: hold thrown away
        t.update(SEL, 1, 60)
        self.assertIsNone(t.update(SEL, 0, 61.2))
        self.assertIsNone(t.poll(61.2 + SETTLE))

    def test_one_still_down_also_drops_the_hold(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)
        self.assertTrue(t.resync([SEL], 0.5))
        self.assertIsNone(t.update(SEL, 0, 3))
        self.assertIsNone(t.poll(3 + SETTLE))

    def test_hold_goes_on_when_both_are_still_down(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)
        self.assertFalse(t.resync([SEL, STA], 0.9))   # keeps the 0 s start
        self.assertIsNone(t.update(STA, 0, 1.2))
        self.assertEqual(t.poll(1.2 + SETTLE), "swap")

    def test_lost_press_counts_from_the_resync_never_earlier(self):
        t = ComboTracker()
        self.assertFalse(t.resync([SEL, STA], 10))    # e.g. pad opened with both held
        self.assertIsNone(t.update(SEL, 0, 10.9))
        self.assertIsNone(t.poll(10.9 + SETTLE))      # 0.9 s seen: under 1 s
        t = ComboTracker()
        t.resync([SEL, STA], 10)
        t.update(SEL, 0, 11.1)
        self.assertEqual(t.poll(11.1 + SETTLE), "swap")

    def test_resync_never_returns_an_action_and_ignores_other_keys(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)
        self.assertIs(t.resync([304, 305], 9), True)  # A and B down, ours are up
        self.assertEqual(t.down, set())
        self.assertIsNone(t.poll(99))

    def test_nothing_held_is_a_no_op(self):
        t = ComboTracker()
        self.assertFalse(t.resync([], 1))
        self.assertEqual(hold(t, 2, 3.5), "swap")

    def test_bounce_inside_the_debounce_keeps_the_start(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(STA, 1, 0)
        t.update(STA, 0, 0.98)                        # pending (too short so far)
        self.assertFalse(t.resync([SEL, STA], 1.0))   # down again within 50 ms
        t.update(STA, 0, 1.3)
        self.assertEqual(t.poll(1.3 + SETTLE), "swap")


class ShortHold(unittest.TestCase):
    def test_short_hold_is_noted_for_the_log(self):
        t = ComboTracker()
        self.assertIsNone(hold(t, 0, 0.6))
        self.assertAlmostEqual(t.short, 0.6)

    def test_a_real_swap_leaves_no_note(self):
        t = ComboTracker()
        self.assertEqual(hold(t, 0, 1.5), "swap")
        self.assertIsNone(t.short)

    def test_one_button_alone_leaves_no_note(self):
        t = ComboTracker()
        t.update(SEL, 1, 0); t.update(SEL, 0, 3)
        self.assertIsNone(t.poll(3 + SETTLE))
        self.assertIsNone(t.short)


class GapTest(unittest.TestCase):
    """Fed with release times: the same press on two devices is one action."""

    def test_first_action_is_free(self):
        self.assertIsNone(combo.Gap().since(123.0))

    def test_inside_and_outside_the_gap(self):
        g = combo.Gap()
        g.mark(100.0)
        self.assertAlmostEqual(g.since(100.003), 0.003)
        self.assertAlmostEqual(g.since(99.9), 0.1)       # the other device's event came first
        self.assertIsNone(g.since(100.0 + combo.GAP_S + 0.01))
        self.assertIsNone(g.since(105.0))

    def test_gap_is_shorter_than_the_shortest_real_second_hold(self):
        self.assertLess(combo.GAP_S, combo.SWAP_S)

    def test_tracker_hands_out_the_release_time(self):
        t = ComboTracker()
        self.assertEqual(hold(t, 10, 11.5), "swap")
        self.assertEqual(t.decided_at, 11.5)
        self.assertIsNone(hold(t, 20, 20.5))             # a short hold does not move it
        self.assertEqual(t.decided_at, 11.5)


class OldStyleGameMode(unittest.TestCase):
    """act() with keep-apps game mode not running while the CachyOS Steam session
    (gamescope) is on screen: "swap" does Steam's "Switch to Desktop" for GNOME."""
    def act(self, kind, fake, state=None):
        # the switch runs in a daemon thread: wait for it inside the patch
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=fake), contextlib.redirect_stderr(err):
            combo.act(kind, self.rt, self.root)
            if combo._leave_thread is not None:
                combo._leave_thread.join(5)
        return err.getvalue()

    def setUp(self):
        OfferGameMode.setUp(self)
        combo._leave_thread = None
        gnome_file = Path(self.tmp.name, "gnome.desktop")
        gnome_file.write_text("[Desktop Entry]\n")
        self.gnome_file = gnome_file
        p = mock.patch.object(combo, "GNOME_SESSION_FILE", gnome_file)
        p.start()
        self.addCleanup(p.stop)

    def steam(self, **kw):
        return FakeOffer({"2": FakeLoginctl.gnome(Desktop="gamescope")}, active="2", gamescope="active", **kw)

    def scope(self, cmdlines, sid="2", **kw):
        """An empty-Desktop session (as GNOME reports here) whose scope holds
        processes with these command lines, in fake cgroup and proc trees."""
        root = Path(self.tmp.name, "fs")
        cg = root / "cg" / "user.slice" / ("user-%d.slice" % os.getuid()) / ("session-%s.scope" % sid)
        cg.mkdir(parents=True, exist_ok=True)
        (cg / "cgroup.procs").write_text("".join("%d\n" % (100 + i) for i in range(len(cmdlines))))
        for i, c in enumerate(cmdlines):
            (root / "proc" / str(100 + i)).mkdir(parents=True, exist_ok=True)
            (root / "proc" / str(100 + i) / "cmdline").write_bytes(c.replace(" ", "\0").encode())
        for name, path in (("CGROUP_ROOT", root / "cg"), ("PROC_ROOT", root / "proc")):
            p = mock.patch.object(combo, name, path)
            p.start()
            self.addCleanup(p.stop)
        return FakeOffer({sid: FakeLoginctl.gnome(Scope="session-%s.scope" % sid)}, active=sid,
                         gamescope="active", **kw)

    def test_swap_switches_to_gnome_in_order_and_never_asks_the_helper(self):
        fake = self.steam()
        err = self.act("swap", fake)
        self.assertEqual(fake.leaving(), [
            ["busctl", "--system", "call", "org.freedesktop.Accounts",
             "/org/freedesktop/Accounts/User%d" % os.getuid(), "org.freedesktop.Accounts.User",
             "SetSession", "s", "gnome"],
            ["steam", "-shutdown"],
            ["systemctl", "--user", "stop", "gamescope-session.target"]])
        self.assertEqual(fake.asked(), [])
        self.assertEqual(err.count("old-style Game Mode: "), 3)

    def test_empty_desktop_with_the_gamescope_wrapper_in_the_scope_counts(self):
        fake = self.scope(["/usr/lib/gdm-wayland-session start-gamescope-session", "/usr/bin/gamescope"])
        self.act("swap", fake)
        self.assertEqual(len(fake.leaving()), 3)
        self.assertEqual(fake.asked(), [])

    def test_empty_desktop_with_a_gnome_scope_never_counts(self):
        fake = self.scope(["/usr/lib/gdm-wayland-session gnome-session --session=gnome", "/usr/bin/gnome-shell"])
        self.act("swap", fake)
        self.assertEqual(fake.leaving(), [])
        self.assertEqual(len(fake.asked()), 1)

    def test_unreadable_cgroup_does_nothing_new(self):
        fake = self.scope(["start-gamescope-session"])
        (Path(self.tmp.name, "fs/proc/100/cmdline")).unlink()
        self.act("swap", fake)
        self.assertEqual(fake.leaving(), [])
        fake = FakeOffer({"2": FakeLoginctl.gnome(Scope="session-9.scope")}, active="2", gamescope="active")
        self.act("swap", fake)     # the scope's cgroup.procs does not exist
        self.assertEqual(fake.leaving(), [])

    def test_only_the_wrapper_name_matches_not_a_substring(self):
        fake = self.scope(["bash /home/u/my-gamescope-session-notes.sh", "/usr/bin/gnome-shell",
                           "/usr/bin/vim /home/u/start-gamescope-session.txt"])
        self.act("swap", fake)
        self.assertEqual(fake.leaving(), [])
        self.assertEqual(len(fake.asked()), 1)

    def test_wrapper_as_argv0_or_argv1_with_a_path_matches(self):
        for cmd in ("/usr/bin/start-gamescope-session", "/usr/bin/bash /usr/bin/gamescope-session"):
            fake = self.scope([cmd])
            self.act("swap", fake)
            self.assertEqual(len(fake.leaving()), 3, cmd)

    def test_an_unreadable_process_is_skipped_not_fatal(self):
        fake = self.scope(["/usr/bin/gnome-shell", "/usr/lib/gdm-wayland-session start-gamescope-session"])
        (Path(self.tmp.name, "fs/proc/100/cmdline")).unlink()    # exited between the two reads
        self.act("swap", fake)
        self.assertEqual(len(fake.leaving()), 3)

    def test_a_second_request_while_one_runs_is_ignored(self):
        fake = self.steam()
        gate, started = threading.Event(), threading.Event()

        def slow(cmd, **kw):
            if cmd[0] == "busctl":
                started.set()
                gate.wait(5)
            return fake(cmd, **kw)
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=slow), contextlib.redirect_stderr(err):
            combo.act("swap", self.rt, self.root)            # returns while busctl is still waiting
            self.assertTrue(started.wait(5))
            combo.act("swap", self.rt, self.root)
            gate.set()
            combo._leave_thread.join(5)
        self.assertEqual(err.getvalue().count("already running"), 1)
        self.assertEqual(len([c for c in fake.leaving() if c[0] == "busctl"]), 1)

    def test_busy_game_unit_never_leaves_old_style(self):
        for unit in ("active", "activating", "deactivating"):
            fake = self.steam(unit=unit)
            self.act("swap", fake)
            self.assertEqual(fake.leaving(), [])
            self.assertNotIn(["systemctl", "--user", "is-active", "gamescope-session.target"], fake.calls)

    def test_gnome_on_screen_with_the_target_inactive_asks_the_helper(self):
        fake = FakeOffer({"4": FakeLoginctl.gnome(Desktop="gnome")}, active="4")
        self.act("swap", fake)
        self.assertEqual(fake.leaving(), [])
        self.assertEqual(len(fake.asked()), 1)

    def test_gnome_on_screen_with_the_shared_target_active_asks_the_helper(self):
        fake = FakeOffer({"4": FakeLoginctl.gnome(Desktop="gnome")}, active="4", gamescope="active")
        self.act("swap", fake)
        self.assertEqual(fake.leaving(), [])
        self.assertEqual(len(fake.asked()), 1)

    def test_long_hold_does_nothing_new(self):
        fake = self.steam(gdbus_rc=1, gdbus_err="ServiceUnknown")
        self.act("long", fake)
        self.assertEqual(fake.leaving(), [])
        self.assertNotIn(["systemctl", "--user", "is-active", "gamescope-session.target"], fake.calls)

    def test_no_gnome_session_file_does_nothing(self):
        self.gnome_file.unlink()
        fake = self.steam()
        err = self.act("swap", fake)
        self.assertEqual(fake.leaving(), [])
        self.assertIn("gnome.desktop is missing", err)

    def test_failed_save_leaves_the_steam_session_alone(self):
        fake = self.steam(busctl_rc=1)
        err = self.act("swap", fake)
        self.assertEqual([c[0] for c in fake.leaving()], ["busctl"])
        self.assertIn("left the Steam session as it is", err)

    def test_missing_tools_are_logged_not_raised(self):
        fake = self.steam()

        def run(cmd, **kw):
            if cmd[0] == "steam":
                raise OSError("no steam")
            return fake(cmd, **kw)
        err = io.StringIO()
        with mock.patch.object(combo.subprocess, "run", side_effect=run), contextlib.redirect_stderr(err):
            combo.act("swap", self.rt, self.root)
            combo._leave_thread.join(5)
        self.assertIn("could not close Steam", err.getvalue())
        self.assertEqual(fake.leaving()[-1], ["systemctl", "--user", "stop", "gamescope-session.target"])


class SwapCli(unittest.TestCase):
    """combo.py --swap (swap_once), what steamos-session-select runs for Steam's
    "Switch to Desktop": exit 0 swapped, 3 game mode not running, 1 failed."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.rt = Path(self.tmp.name, "rt"); self.rt.mkdir()
        self.root = Path(self.tmp.name, "root"); self.root.mkdir()
        self.addCleanup(self.tmp.cleanup)
        p = mock.patch.object(combo, "state_dirs", return_value=(self.rt, self.root))
        p.start()
        self.addCleanup(p.stop)

    def swap(self, fake):
        with mock.patch.object(combo.subprocess, "run", side_effect=fake), \
                mock.patch.object(combo, "offer_game_mode") as offer, contextlib.redirect_stderr(io.StringIO()):
            return combo.swap_once(), offer

    def test_running_swaps_to_gnome_and_exits_0(self):
        (self.rt / "state").write_text("running\n")
        (self.rt / "game-session").write_text("8\n")
        (self.root / "gnome-session").write_text("4\n")
        fake = FakeLoginctl({"4": FakeLoginctl.gnome()}, active="8")
        rc, offer = self.swap(fake)
        self.assertEqual(rc, 0)
        self.assertEqual(fake.activated(), ["4"])
        offer.assert_not_called()

    def test_not_running_exits_3_and_offers_nothing(self):
        (self.rt / "state").write_text("ended\n")
        fake = FakeLoginctl({"4": FakeLoginctl.gnome()}, active="4")
        rc, offer = self.swap(fake)
        self.assertEqual(rc, 3)
        self.assertEqual(fake.calls, [])
        offer.assert_not_called()

    def running(self):
        (self.rt / "state").write_text("running\n")
        (self.rt / "game-session").write_text("8\n")

    def test_refused_activate_exits_1(self):
        # act() only logs a refused "loginctl activate"; the caller must still see a failure
        self.running()
        (self.root / "gnome-session").write_text("4\n")
        fake = FakeLoginctl({"4": FakeLoginctl.gnome()}, active="8", activate_rc=1)
        rc, _ = self.swap(fake)
        self.assertEqual(rc, 1)

    def test_login_screen_shown_exits_0(self):
        self.running()
        fake = FakeOffer({}, display="8", active="8", gdbus_moves="c1")
        rc, _ = self.swap(fake)
        self.assertEqual(rc, 0)

    def test_no_login_screen_possible_exits_1(self):
        self.running()
        fake = FakeOffer({}, display="8", active="8", gdbus_rc=1, gdbus_err="nope")
        rc, _ = self.swap(fake)
        self.assertEqual(rc, 1)

    def test_exception_exits_1(self):
        (self.rt / "state").write_text("running\n")
        (self.rt / "game-session").write_text("8\n")
        (self.root / "gnome-session").write_text("4\n")
        rc, _ = self.swap(mock.Mock(side_effect=OSError("no loginctl")))
        self.assertEqual(rc, 1)


class MissingEvdev(unittest.TestCase):
    def test_main_logs_one_line_and_returns(self):
        # the unit has Restart=on-failure: a raise here would be a crash loop
        err = io.StringIO()
        with mock.patch.dict(sys.modules, {"evdev": None}), contextlib.redirect_stderr(err):
            self.assertIsNone(combo.main())
        self.assertIn("python-evdev is missing", err.getvalue())
        self.assertEqual(len(err.getvalue().splitlines()), 1)


class WhyNothing(unittest.TestCase):
    """A press that does nothing says why in the journal (stderr)."""
    setUp, act, gnome = OfferGameMode.setUp, OfferGameMode.act, OfferGameMode.gnome

    def test_unit_busy_is_explained(self):
        for unit in ("active", "activating", "deactivating"):
            err = self.act("swap", self.gnome(unit=unit))
            self.assertIn("press ignored: game mode is starting or stopping (unit is %s)" % unit, err)

    def test_screen_not_on_gnome_is_explained(self):
        err = self.act("swap", FakeOffer({"5": FakeLoginctl.gnome(Type="tty")}, active="5"))
        self.assertIn("the screen is not on a GNOME session (session 5)", err)

    def test_helper_missing_is_explained_in_plain_words(self):
        fake = self.gnome(gdbus_rc=1, gdbus_err="Error: GDBus.Error:org.freedesktop.DBus.Error."
                          "ServiceUnknown: The name is not activatable")
        err = self.act("swap", fake)
        self.assertIn("press ignored", err)
        self.assertIn("Helper is not on the session bus", err)
        self.assertIn("AskGameMode failed", err)     # the raw line is kept


if __name__ == "__main__":
    unittest.main()
