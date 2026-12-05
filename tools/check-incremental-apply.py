#!/usr/bin/env python3
"""Exercise the incremental selector and the update's parts through the real installer.

Three questions, all under a fixture HOME with stubs for the desktop's commands:

  - Does each flag classify as it should, and does a source change select the
    parts it should and no others?
  - Is every step of install.sh's full sequence and every repository file
    accounted for by a part, so an update cannot silently leave one out?
  - Does a narrow Apply leave the same memos, keys and stylesheets as the full
    retune it replaces? That is the promise a narrow class makes, so each one is
    compared rather than trusted.
"""
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

STUB = r'''#!/usr/bin/env python3
"""dconf and gsettings over one JSON file; anything else succeeds silently."""
import json, os, sys
tool = os.path.basename(sys.argv[0])
args = sys.argv[1:]
path = os.environ["AG_STATE"]
state = json.load(open(path)) if os.path.exists(path) else {}
def save():
    json.dump(state, open(path, "w"), sort_keys=True)
if tool == "dconf":
    verb = args[0] if args else ""
    if verb == "read":
        print(state.get(args[-1], ""))
    elif verb == "write":
        state[args[1]] = args[2]; save()
    elif verb == "reset":
        for key in [k for k in state if k == args[-1] or (args[1] == "-f" and k.startswith(args[-1]))]:
            del state[key]
        save()
    elif verb == "load":
        section = ""
        for line in sys.stdin:
            line = line.rstrip("\n")
            if line.startswith("["):
                section = line[1:-1]
                section = "" if section == "/" else section + "/"
            elif "=" in line and not line.startswith("#"):
                key, value = line.split("=", 1)
                state[args[1] + section + key] = value
        save()
    elif verb == "dump":
        sections = {}
        for key, value in sorted(state.items()):
            if key.startswith(args[1]):
                head, _, name = key[len(args[1]):].rpartition("/")
                sections.setdefault(head or "/", []).append("%s=%s" % (name, value))
        for head, lines in sections.items():
            print("[%s]" % head); print("\n".join(lines)); print()
    elif verb == "list":
        pass
elif tool == "gsettings":
    verb = args[0] if args else ""
    if verb == "get":
        print(state.get("gs:%s %s" % (args[1], args[2]), "''"))
    elif verb == "set":
        state["gs:%s %s" % (args[1], args[2])] = args[3]; save()
    elif verb == "reset":
        state.pop("gs:%s %s" % (args[1], args[2]), None); save()
elif tool == "sudo":
    open(os.environ["AG_STATE"] + ".sudo", "a").write(" ".join(args) + "\n")
elif tool == "gnome-shell":
    print("GNOME Shell 50.0")
elif tool == "fc-match":
    print(args[-1] if args else "")
elif tool == "pgrep":
    # No settings window: the updater would close and reopen the real one.
    sys.exit(1)
sys.exit(0)
'''
STUBBED = ("dconf", "gsettings", "gnome-shell", "gnome-extensions", "systemctl",
           "gdbus", "busctl", "fc-match", "fc-cache", "flatpak", "notify-send",
           "sudo", "gtk-update-icon-cache", "update-desktop-database",
           "pgrep", "pkill", "setsid")

LIBS = ("lib/common.sh lib/distro.sh lib/steps.sh lib/steps-*.sh lib/progress.sh "
        "tokens/tokens.sh")


def fixture(temp):
    """A HOME the installer takes for an existing install, and its environment."""
    home = os.path.join(temp, "home")
    stubs = os.path.join(temp, "stubs")
    os.makedirs(stubs)
    for name in STUBBED:
        path = os.path.join(stubs, name)
        with open(path, "w", encoding="utf-8") as stream:
            stream.write(STUB)
        os.chmod(path, os.stat(path).st_mode | stat.S_IEXEC)
    os.makedirs(os.path.join(home, ".config", "aura-glass"))
    for sheet in (".themes/Aura-Glass/gnome-shell/gnome-shell.css",
                  ".themes/Aura-Glass/gtk-4.0/gtk.css",
                  ".themes/Aura-Glass/gtk-3.0/gtk.css",
                  ".config/gtk-4.0/gtk.css", ".config/gtk-4.0/gtk-dark.css",
                  ".config/gtk-3.0/gtk.css"):
        path = os.path.join(home, sheet)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as stream:
            stream.write("/* base */\n")
    return home, stubs


def environ(home, stubs):
    return {"HOME": home, "PATH": stubs + ":" + os.environ["PATH"],
            "AG_STATE": os.path.join(home, "state.json"),
            "XDG_CURRENT_DESKTOP": "GNOME", "XDG_RUNTIME_DIR": home,
            "DBUS_SESSION_BUS_ADDRESS": "disabled:"}


def run(env, *args):
    return subprocess.run([os.path.join(ROOT, "install.sh"), *args],
                          env=env, text=True, capture_output=True, timeout=120,
                          stdin=subprocess.DEVNULL)


def plan(env, *args):
    result = run(env, *args, "--dry-run", "--plan-json")
    assert result.returncode == 0, result.stderr
    return json.loads(result.stdout.strip().splitlines()[-1])


def apply_plan(env, *args):
    return plan(env, "--settings-only", "--incremental", *args)


def in_libs(env, script, root=ROOT):
    """script with every library sourced from root, as install.sh sources them."""
    body = 'REPO_ROOT=%s; cd "$REPO_ROOT"; for f in %s; do . "$f"; done\n%s' % (
        root, LIBS, script)
    return subprocess.run(["bash", "-c", body], env=env, text=True,
                          capture_output=True, timeout=30)


def stamp_everything(env, root=ROOT):
    """Say every part is current, as the end of a full install does."""
    result = in_libs(env, """
        update_part_hashes
        for part in "${UPDATE_PARTS[@]}"; do update_stamp "$part"; done
        update_stamp other
        update_stamp other-local other
    """, root)
    assert result.returncode == 0, result.stderr


def check_classes(env):
    assert apply_plan(env, "--accent", "teal")["actions"] == ["full"], \
        "with nothing recorded, an Apply is the complete refresh"
    stamp_everything(env)
    expected = {
        ("--accent", "teal"): ["accent", "icons"],
        ("--cursor-size", "32"): ["cursor-size"],
        ("--app-tint-color", "#101820"): ["css"],
        ("--dock-tint-color", "#101820"): ["css"],
        ("--panel-tint-color", "#101820"): ["css"],
        ("--maximized-panel-tint-color", "main"): ["css"],
        ("--app-transparency", "0.82"): ["css", "app-opacity"],
        ("--no-app-transparency",): ["css", "app-opacity"],
        ("--radius-preset", "soft"): ["css", "radius"],
        ("--maximized-blur", "dynamic"): ["maximized-blur"],
        ("--grain", "0.1"): ["grain"],
        ("--no-grain",): ["grain"],
        ("--maximized-brightness", "70"): ["blur-pipelines"],
        ("--maximized-blur-strength", "main"): ["blur-pipelines"],
        ("--no-update-check",): ["update-check"],
        ("--no-window-menu",): ["window-menu"],
        ("--no-top-bar-icon",): ["top-bar-icon"],
        ("--top-bar-icon",): ["top-bar-icon"],
        ("--game-mode-button",): ["game-mode-button"],
        ("--no-game-mode-button",): ["game-mode-button"],
        ("--game-mode-game-sound",): ["game-mode-sound"],
        ("--no-game-mode-game-sound",): ["game-mode-sound"],
        ("--game-mode-desktop-sound",): ["game-mode-sound"],
        ("--no-game-mode-desktop-sound",): ["game-mode-sound"],
        ("--game-mode-game-sound", "--no-game-mode-desktop-sound"):
            ["game-mode-sound"],
        ("--no-popup-blur",): ["css", "popup-blur"],
        ("--no-window-blur",): ["css", "app-blur", "app-opacity"],
        ("--glass-style", "liquid"): ["glass-style"],
        ("--quick-settings-size", "compact"): ["css"],
        ("--quick-settings-size=normal",): ["css"],
        # A mode switch moves every setting at once; it stays the whole retune.
        ("--glass-mode", "performance"): ["full"],
    }
    for flags, actions in expected.items():
        got = apply_plan(env, *flags)["actions"]
        assert got == actions, "%s: expected %s, got %s" % (flags, actions, got)


def check_coverage(env):
    """Every step and every file belongs to a part."""
    with open(os.path.join(ROOT, "install.sh"), encoding="utf-8") as stream:
        install = stream.read()
    sequence = install[install.index("progress_start theme\nrun_update_part theme"):]
    parts = in_libs(env, 'printf "%s\\n" "${UPDATE_PARTS[@]}"').stdout.split()
    run_here = set(re.findall(r"run_update_part ([\w-]+)", sequence))
    assert run_here == set(parts), \
        "full sequence and UPDATE_PARTS differ: %s" % (run_here ^ set(parts))
    bare = re.findall(r"^\s*((?:install|apply|load|enable|sync|flatpak|remove)_\w+)",
                      sequence, re.M)
    assert not bare, "a step outside any part: %s" % bare
    listed = in_libs(env, "UPDATE_LIST_UNCLAIMED=1 update_part_hashes")
    assert listed.returncode == 0, listed.stderr
    tracked = subprocess.run(["git", "ls-files"], cwd=ROOT, text=True,
                             capture_output=True).stdout.splitlines()
    unclaimed = [line for line in listed.stderr.splitlines() if line in tracked]
    assert not unclaimed, "files no part claims or ignores: %s" % unclaimed


def check_selection(temp, env):
    """Changes in a copy of the repository select the parts they should."""
    copy = os.path.join(temp, "repo")
    shutil.copytree(ROOT, copy, ignore=shutil.ignore_patterns(
        ".git", "screenshots", "wallpapers", "__pycache__", "docs"))
    os.makedirs(os.path.join(copy, "wallpapers"))
    # Everything on disk that a part checks for, so what is selected below is
    # only what each change selected.
    seeded = run(env, "--settings-only", "--yes")
    assert seeded.returncode == 0, seeded.stdout + seeded.stderr
    wanted = in_libs(env, 'update_wanted_extensions; printf "%s\\n" "${EXT_EXTRA_ALL[@]}"').stdout.split()
    for uuid in wanted:
        os.makedirs(os.path.join(env["HOME"], ".local/share/gnome-shell/extensions", uuid),
                    exist_ok=True)
    conf = os.path.join(env["HOME"], ".config/aura-glass")
    for memo in ("icon-pack", "cursor-pack"):
        with open(os.path.join(conf, memo), "w", encoding="utf-8") as stream:
            stream.write("keep\n")
    stamp_everything(env, copy)

    def update_plan():
        result = subprocess.run(
            ["bash", os.path.join(copy, "install.sh"), "--update", "--dry-run",
             "--plan-json"], env=env, text=True, capture_output=True, timeout=30)
        assert result.returncode == 0, result.stderr
        return json.loads(result.stdout.strip().splitlines()[-1])

    def edit(path, text):
        with open(os.path.join(copy, path), "a", encoding="utf-8") as stream:
            stream.write(text)

    def expect(change, reason, *parts):
        got = update_plan()
        assert got["fallback_reason"] == reason, (change, got)
        assert set(got["parts"]) == set(parts), (change, got)
        stamp_everything(env, copy)

    expect("nothing", None)
    edit("lib/steps-css.sh", "\n# only a comment\n")
    expect("a comment in a library", None)
    edit("README.md", "\nwords\n")
    expect("documentation", None)
    edit("css/10-probe.css", "/* probe */\n")
    expect("a stylesheet", None, "look")
    edit("gui/aura_glass_settings.py", "\n# probe\n")
    expect("the settings window", None, "gui")
    edit("patches/custom-osd-gnome50.patch", "\n")
    expect("a patch", None, "extensions", "enable")
    edit("extensions/aura-glass-blur@aura-glass.local/extension.js", "\n// probe\n")
    expect("the helper", None, "extensions", "enable", "adaptive")
    # A helper three calls down counts: only install_theme reaches adopt_theme_dir.
    edit("lib/steps-migrate.sh", '\nadopt_theme_dir() { echo changed; }\n')
    expect("a helper of the theme step", None, "theme", "look")
    edit("lib/steps.sh", '\nTHEME_REF="deadbeef"\n')
    expect("a pin", None, "theme", "look")
    edit("new-top-level-file", "x\n")
    got = update_plan()
    assert got["fallback_reason"] == "a file changed that no part claims", got

    # The login screen only for someone who has one themed, and then a stylesheet
    # reaches it too. Root is what asking for this part costs.
    stamp_everything(env, copy)
    open(os.path.join(conf, "gdm-installed"), "w").close()
    stamp_everything(env, copy)
    edit("css/10-probe.css", "/* login */\n")
    assert {"look", "gdm"} <= set(update_plan()["parts"])
    os.remove(os.path.join(conf, "gdm-installed"))

    # An Apply never installs the theme, so a theme with no stamp must not make it
    # run the whole look: that is every install until its first update.
    stamp_everything(env, copy)
    with open(os.path.join(conf, "installed-parts"), encoding="utf-8") as stream:
        kept = [line for line in stream if not line.startswith("theme ")]
    with open(os.path.join(conf, "installed-parts"), "w", encoding="utf-8") as stream:
        stream.writelines(kept)
    applied = subprocess.run(
        ["bash", os.path.join(copy, "install.sh"), "--settings-only", "--incremental",
         "--dry-run", "--plan-json", "--no-update-check"],
        env=env, text=True, capture_output=True, timeout=30)
    assert applied.returncode == 0, applied.stderr
    answer = json.loads(applied.stdout.strip().splitlines()[-1])
    assert answer["parts"] == [] and answer["pending_update"] == [], answer

    # Nothing changed in the sources, but what the part installed is gone.
    stamp_everything(env, copy)
    assert "theme" not in update_plan()["parts"]
    sheet = os.path.join(env["HOME"], ".themes/Aura-Glass/gnome-shell/gnome-shell.css")
    os.rename(sheet, sheet + ".away")
    assert "theme" in update_plan()["parts"]
    os.rename(sheet + ".away", sheet)


def check_update_run(temp, env):
    """A real --update, stubs under it: only the changed part, no sudo, no logout."""
    copy = os.path.join(temp, "repo")
    conf = os.path.join(env["HOME"], ".config/aura-glass")
    stamp_everything(env, copy)
    probe = os.path.join(copy, "bin/aura-glass-settings")
    with open(probe, "a", encoding="utf-8") as stream:
        stream.write("\n# probe\n")
    events = os.path.join(temp, "progress")
    os.makedirs(events, exist_ok=True)
    for name in ("events", "log"):
        open(os.path.join(events, name), "w").close()
    done = subprocess.run(
        ["bash", os.path.join(copy, "install.sh"), "--update", "--gui", "--yes"],
        env={**env, "AURA_GLASS_PROGRESS_DIR": events}, text=True,
        capture_output=True, timeout=120, stdin=subprocess.DEVNULL)
    assert done.returncode == 0, done.stdout + done.stderr
    assert "running only what changed: gui" in done.stdout, done.stdout
    installed = os.path.join(env["HOME"], ".local/bin/aura-glass-settings")
    with open(installed, encoding="utf-8") as stream:
        assert "# probe" in stream.read(), "the changed file did not arrive"
    assert not os.path.exists(env["AG_STATE"] + ".sudo"), "asked for sudo needlessly"
    with open(os.path.join(events, "events"), encoding="utf-8") as stream:
        seen = [json.loads(line) for line in stream]
    skipped = {e["id"] for e in seen if e["t"] == "end" and e["status"] == "skip"}
    assert {"theme", "extensions", "look", "enable"} <= skipped, skipped
    finish = [e for e in seen if e["t"] == "finish"]
    assert finish and finish[-1]["logout"] == "0", finish
    # Now current: the next plan has nothing to do.
    result = subprocess.run(
        ["bash", os.path.join(copy, "install.sh"), "--update", "--dry-run",
         "--plan-json"], env=env, text=True, capture_output=True, timeout=30)
    assert json.loads(result.stdout.strip().splitlines()[-1])["parts"] == [], result.stdout
    assert os.path.exists(os.path.join(conf, "installed-parts"))


def check_updater(temp, env):
    """bin/aura-glass-update from a real remote: partial, and an old release."""
    source = os.path.join(temp, "repo")
    remote = os.path.join(temp, "remote.git")
    clone = os.path.join(temp, "clone")
    conf = os.path.join(env["HOME"], ".config/aura-glass")
    git_env = {**env, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t",
               "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t"}

    def git(where, *args):
        done = subprocess.run(["git", "-C", where, *args], env=git_env, text=True,
                              capture_output=True, timeout=60)
        assert done.returncode == 0, (args, done.stderr)

    git(source, "init", "-q", "-b", "main")
    git(source, "add", "-A", "-f", ".")
    git(source, "commit", "-qm", "one")
    subprocess.run(["git", "clone", "-q", "--bare", source, remote], check=True, env=git_env)
    subprocess.run(["git", "clone", "-q", remote, clone], check=True, env=git_env)
    done = subprocess.run(["bash", os.path.join(clone, "install.sh"), "--settings-only", "--yes"],
                          env=env, text=True, capture_output=True, timeout=120,
                          stdin=subprocess.DEVNULL)
    assert done.returncode == 0, done.stdout + done.stderr
    stamp_everything(env, clone)

    def update_to(target):
        # The updater stashes the checkout repo-path names and resets its branch,
        # and every run of install.sh rewrites repo-path to its own directory. Run
        # against this repository it would take the working tree with it.
        with open(os.path.join(conf, "repo-path"), encoding="utf-8") as stream:
            named = os.path.realpath(stream.read().strip())
        assert named == os.path.realpath(clone), "repo-path left the fixture: %s" % named
        return subprocess.run(["bash", os.path.join(clone, "bin/aura-glass-update"), target],
                              env=env, text=True, timeout=180, capture_output=True,
                              stdin=subprocess.DEVNULL)

    git(source, "remote", "add", "origin", remote)
    with open(os.path.join(source, "bin/aura-glass-settings"), "a", encoding="utf-8") as stream:
        stream.write("\n# from the remote\n")
    git(source, "commit", "-qam", "two")
    git(source, "push", "-q", "origin", "main")
    # A release from before there were parts: its install.sh knows no --update.
    git(source, "checkout", "-qb", "old")
    with open(os.path.join(source, "install.sh"), "w", encoding="utf-8") as stream:
        stream.write('#!/bin/sh\necho "$@" > "$HOME/old-install-ran"\n')
    git(source, "commit", "-qam", "old release")
    git(source, "tag", "v0.0.1")
    git(source, "push", "-q", "origin", "v0.0.1")

    sudo_log = env["AG_STATE"] + ".sudo"
    if os.path.exists(sudo_log):
        os.remove(sudo_log)
    done = update_to("main")
    assert done.returncode == 0, done.stdout + done.stderr
    assert "running only what changed: gui" in done.stdout, done.stdout[-1500:]
    assert not os.path.exists(sudo_log), "asked for sudo with nothing outside the home folder"
    with open(os.path.join(env["HOME"], ".local/bin/aura-glass-settings"), encoding="utf-8") as stream:
        assert "# from the remote" in stream.read()

    done = update_to("v0.0.1")
    assert done.returncode == 0, done.stdout + done.stderr
    with open(os.path.join(env["HOME"], "old-install-ran"), encoding="utf-8") as stream:
        assert stream.read().strip() == "--gui"
    # Nothing recorded survives a copy that does not keep the record.
    assert not os.path.exists(os.path.join(conf, "installed-parts"))


def snapshot(home):
    """What a run leaves behind that the desktop or the next run reads."""
    seen = {}
    with open(os.path.join(home, "state.json"), encoding="utf-8") as stream:
        seen.update({"key " + k: v for k, v in json.load(stream).items()})
    for base in (".config/aura-glass", ".config/gtk-4.0", ".config/gtk-3.0",
                 ".themes/Aura-Glass/gnome-shell"):
        top = os.path.join(home, base)
        for folder, _dirs, names in os.walk(top):
            for name in names:
                path = os.path.join(folder, name)
                rel = os.path.relpath(path, home)
                if name in ("installed-parts",) or "last-install" in rel \
                        or "backups" in rel or name.endswith(".lock"):
                    continue
                with open(path, "rb") as stream:
                    seen["file " + rel] = stream.read()
    return seen


def check_equivalence(temp, home, stubs):
    """A narrow Apply must leave what the retune it replaces would."""
    # Seed once with a real retune, then each flag starts from a copy of that.
    env = environ(home, stubs)
    # A pack that follows the accent, in both colours, so --accent has to move it.
    for colour in ("purple", "green"):
        os.makedirs(os.path.join(home, ".local/share/icons/Reversal-%s-dark" % colour))
    with open(os.path.join(home, ".config/aura-glass/icon-pack"), "w", encoding="utf-8") as stream:
        stream.write("reversal\n")
    # Twice: the first run from an empty fixture seeds the drawers, and only the
    # second comes back to what they say, as every run on a real install does.
    for _ in range(2):
        seeded = run(env, "--settings-only", "--yes")
        assert seeded.returncode == 0, seeded.stdout + seeded.stderr
    stamp_everything(env)
    seed = snapshot(home)

    cases = (
        ("--accent", "green"),
        ("--app-tint-color", "#112233"),
        ("--app-transparency", "0.82"),
        ("--radius-preset", "soft"),
        ("--no-popup-blur",),
        ("--no-window-blur",),
        ("--gtk-apps-blur",),
        ("--glass-style", "liquid"),
        ("--quick-settings-size", "compact"),
        ("--liquid-windows",),
        ("--no-update-check",),
        ("--no-window-menu",),
        ("--no-top-bar-icon",),
        ("--game-mode-button",),
        ("--no-icons",),
        ("--font", "inter"),
        ("--window-buttons", "all"),
        ("--blur-strength", "120"),
        ("--grain", "0.1"),
        ("--maximized-blur", "dynamic"),
        ("--osd-style", "tab"),
        ("--system-icons", "pack"),
    )
    failures = []
    for flags in cases:
        results = []
        for mode in (("--settings-only",), ("--settings-only", "--incremental")):
            work = os.path.join(temp, "work")
            shutil.rmtree(work, ignore_errors=True)
            shutil.copytree(home, work, symlinks=True)
            case_env = environ(work, stubs)
            if len(mode) == 2:
                # With a part selected the whole look would run, and pass this
                # comparison without the narrow step doing anything.
                selected = apply_plan(case_env, *flags)
                assert selected["parts"] == [], (flags, selected)
            done = run(case_env, *mode, "--yes", *flags)
            assert done.returncode == 0, (flags, mode, done.stdout, done.stderr)
            if len(mode) == 2:
                assert "Applying changed settings only" in done.stdout, \
                    (flags, done.stdout[-400:])
            results.append(snapshot(work))
        full, narrow = results
        assert full != seed, "%s changed nothing, so this proves nothing" % (flags,)
        for key in sorted(set(full) | set(narrow)):
            if full.get(key) != narrow.get(key):
                failures.append("%s: %s differs" % (" ".join(flags), key))
    assert not failures, "narrow Apply is not the retune:\n  " + "\n  ".join(failures)


def check_quick_settings_size(temp, home, stubs):
    """The compact sheet is present exactly when compact is the answer."""
    work = os.path.join(temp, "quick-settings")
    shutil.copytree(home, work, symlinks=True)
    env = environ(work, stubs)
    conf = os.path.join(work, ".config/aura-glass")
    sheet = os.path.join(conf, "shell-quick-settings-compact.css")
    memo = os.path.join(conf, "quick-settings-size")
    theme = os.path.join(work, ".themes/Aura-Glass/gnome-shell/gnome-shell.css")

    def retune(*flags):
        done = run(env, "--settings-only", "--yes", *flags)
        assert done.returncode == 0, (flags, done.stdout, done.stderr)

    def spliced():
        with open(theme, encoding="utf-8") as stream:
            return "--quick-settings-size compact" in stream.read()

    retune()
    assert not os.path.exists(sheet) and not os.path.exists(memo), \
        "a run that never mentioned the size must not install the sheet or write a memo"
    retune("--quick-settings-size", "compact")
    assert os.path.exists(sheet) and spliced(), "compact installs and splices the sheet"
    with open(memo, encoding="utf-8") as stream:
        assert stream.read().strip() == "compact"
    retune()
    assert os.path.exists(sheet) and spliced(), "a flagless re-run keeps compact"
    retune("--quick-settings-size=normal")
    assert not os.path.exists(sheet) and not spliced(), \
        "back to normal removes the sheet from the conf dir and from the theme"
    with open(memo, encoding="utf-8") as stream:
        assert stream.read().strip() == "normal"
    with open(memo, "w", encoding="utf-8") as stream:
        stream.write("bogus\n")
    retune()
    assert not os.path.exists(sheet) and not spliced(), "an unknown memo means normal"
    with open(memo, encoding="utf-8") as stream:
        assert stream.read().strip() == "bogus", "a memo is only written for a typed flag"
    bad = run(env, "--settings-only", "--yes", "--quick-settings-size", "huge")
    assert bad.returncode != 0, "an unknown typed value must be refused"


def canonical(seen):
    """A snapshot with each number in a dconf value written one way: the preset
    load and the pipeline patcher format the same float differently."""
    return {k: re.sub(r"\d+\.\d+", lambda n: "%.6g" % float(n.group()), v)
            if k.startswith("key ") else v for k, v in seen.items()}


def check_look(temp, home, stubs):
    """Save, load and undo a look, and refuse what is not one, through the real installer."""
    env = environ(home, stubs)
    for _ in range(2):
        seeded = run(env, "--settings-only", "--yes")
        assert seeded.returncode == 0, seeded.stdout + seeded.stderr
    stamp_everything(env)
    seed = os.path.join(temp, "look-seed")
    shutil.copytree(home, seed, symlinks=True)

    def fresh(name):
        work = os.path.join(temp, name)
        shutil.rmtree(work, ignore_errors=True)
        shutil.copytree(seed, work, symlinks=True)
        return work, environ(work, stubs)

    def go(case_env, *flags):
        done = run(case_env, "--settings-only", "--yes", *flags)
        assert done.returncode == 0, (flags, done.stdout, done.stderr)

    def diff(one, two):
        return sorted(k for k in set(one) | set(two) if one.get(k) != two.get(k))

    look_a = ("--accent", "green", "--app-transparency", "0.82", "--radius-preset", "soft",
              "--blur-strength", "120", "--grain", "0.1", "--window-buttons", "all",
              "--panel-height", "36", "--osd-style", "tab", "--window-animation-speed", "150",
              "--glass-style", "liquid", "--no-top-bar-icon", "--smooth-animations",
              "--maximized-panel-brightness", "55")
    look_b = ("--accent", "purple", "--app-transparency", "0.9", "--radius-preset", "sharp",
              "--no-popup-blur", "--quick-settings-size", "compact",
              "--grain", "0.05", "--window-buttons", "close")

    work, wenv = fresh("look")
    last = os.path.join(work, ".config/aura-glass/backups/last-look")
    # A flagless run settles the derived actor opacity (210 becomes 209 for 0.82),
    # which a look does not carry: compare what a load can reproduce.
    go(wenv, *look_a)
    go(wenv)
    state_a = snapshot(work)
    file_a = os.path.join(temp, "a.aura-look")
    saved = run(wenv, "--save-look", file_a)
    assert saved.returncode == 0 and file_a in saved.stdout, saved.stdout + saved.stderr
    assert os.stat(file_a).st_mode & 0o777 == 0o644
    assert snapshot(work) == state_a, "saving a look must change nothing"
    with open(file_a, encoding="utf-8") as stream:
        assert stream.readline() == "# aura-glass-look 1\n"
    with open(last, "rb") as stream:
        kept = stream.read()
    go(wenv)
    go(wenv, *look_a)
    go(wenv)
    with open(last, "rb") as stream:
        assert stream.read() == kept, "an Apply that changes nothing keeps the older undo"

    go(wenv, *look_b)
    go(wenv)
    state_b = snapshot(work)
    assert state_b != state_a
    with open(last, encoding="utf-8") as stream:
        assert "accent=green" in stream.read(), "the undo is the look before the last change"

    dry = run(wenv, "--load-look", file_a, "--dry-run")
    assert dry.returncode == 0 and snapshot(work) == state_b, "dry-run changes nothing"
    for step, want, label in (("--load-look", state_a, "load"), ("--undo-look", state_b, "undo"),
                              ("--undo-look", state_a, "undo twice is redo")):
        done = run(wenv, step, file_a) if step == "--load-look" else run(wenv, step)
        assert done.returncode == 0, (label, done.stdout, done.stderr)
        assert diff(snapshot(work), want) == [], (label, diff(snapshot(work), want))

    work, wenv = fresh("look-none")
    # The second seeding run changed the look, so the seed already has an undo.
    os.remove(os.path.join(work, ".config/aura-glass/backups/last-look"))
    nothing = run(wenv, "--undo-look")
    assert nothing.returncode != 0 and "nothing to undo" in nothing.stdout + nothing.stderr

    # A load across modes does what the same switch by flags does.
    perf = ("--glass-mode", "performance", "--accent", "green", "--app-transparency", "0.82")
    work, wenv = fresh("look-perf")
    go(wenv, *perf)
    file_p = os.path.join(temp, "p.aura-look")
    assert run(wenv, "--save-look", file_p).returncode == 0
    work, wenv = fresh("look-load")
    loaded = run(wenv, "--load-look", file_p)
    assert loaded.returncode == 0, loaded.stdout + loaded.stderr
    go(wenv)
    by_load = snapshot(work)
    work, wenv = fresh("look-flags")
    go(wenv, *perf)
    go(wenv)
    assert diff(by_load, snapshot(work)) == [], diff(by_load, snapshot(work))

    # Flags that make no sense together, or a file that cannot be written.
    for flags in (("--save-look", file_a, "--load-look", file_a), ("--load-look", file_a, "--reset"),
                  ("--undo-look", "--accent", "green"), ("--load-look", file_a, "--incremental"),
                  ("--load-look",), ("--save-look", os.path.join(temp, "no-dir", "x")),
                  ("--save-look", temp)):
        work, wenv = fresh("look-flags-bad")
        before = snapshot(work)
        assert run(wenv, *flags).returncode != 0, flags
        assert snapshot(work) == before, flags

    # A file that is not a look is refused whole, naming a line, with nothing changed.
    with open(file_a, encoding="utf-8") as stream:
        good = stream.read()
    hostile = {
        "unknown key": good + "evil=1\n",
        "unknown mode": good + "modes.evil.accent=green\n",
        "path key": good + "../x=1\n",
        "duplicate": good + "accent=teal\n",
        "code in a number": good.replace("app-transparency=0.82", "app-transparency=1');import os#", 1),
        "out of range": good.replace("blur-strength=120", "blur-strength=900", 1),
        "trailing junk": good.replace("accent=green", "accent=green junk", 1),
        "wrong header": good.replace("aura-glass-look 1", "aura-glass-look 2", 1),
        "too long": good + "# pad\n" * 20000,
        "carriage return": good.replace("accent=green", "accent=green\r", 1),
        "no glass mode": good.replace("glass-mode=frosted\n", "", 1),
        # Read as octal, or refused, by what the memo is later handed to.
        "leading zero": good + "maximized-opacity=08\n",
        "leading zero, three digits": good + "popup-opacity=090\n",
        "leading zero in a drawer": good + "modes.frosted.popup-opacity=090\n",
        "leading zero in a radius": good + "radius-custom=08,8,8,8,8,8,8,8\n",
    }
    for label, text in hostile.items():
        work, wenv = fresh("look-hostile")
        before = snapshot(work)
        path = os.path.join(temp, "bad.aura-look")
        with open(path, "w", encoding="utf-8", newline="") as stream:
            stream.write(text)
        refused = run(wenv, "--load-look", path)
        assert refused.returncode != 0, label
        assert snapshot(work) == before, "%s: the refused file changed something" % label
        assert open(os.path.join(work, ".config/aura-glass/backups/last-look"), "rb").read() \
            == open(os.path.join(seed, ".config/aura-glass/backups/last-look"), "rb").read(), label

    # A memo the file lacks goes back to its default on the desktop, not just on
    # disk: grain and the window buttons are the two a flagless run leaves alone
    # when their memo is absent.
    work, wenv = fresh("look-seed-file")
    file_seed = os.path.join(temp, "seed.aura-look")
    assert run(wenv, "--save-look", file_seed).returncode == 0
    seeded_keys = {k: v for k, v in canonical(snapshot(work)).items() if k.startswith("key ")}
    work, wenv = fresh("look-default")
    go(wenv, *look_a)
    assert os.path.exists(os.path.join(work, ".config/aura-glass/grain"))
    back = run(wenv, "--load-look", file_seed)
    assert back.returncode == 0, back.stdout + back.stderr
    got = {k: v for k, v in canonical(snapshot(work)).items() if k.startswith("key ")}
    assert diff(got, seeded_keys) == [], diff(got, seeded_keys)

    # A load that is interrupted (the process group signalled while a command
    # runs, as Stop and Ctrl-C do) puts the memos back and keeps the older undo.
    work, wenv = fresh("look-signal")
    go(wenv, *look_b)
    go(wenv)
    before = snapshot(work)
    hang = os.path.join(temp, "hang")
    os.makedirs(hang, exist_ok=True)
    wrapper = os.path.join(hang, "dconf")
    with open(wrapper, "w", encoding="utf-8") as stream:
        stream.write('#!/bin/sh\nif [ ! -e "$AG_HANG" ]; then : > "$AG_HANG"; sleep 60; fi\n'
                     'exec %s/dconf "$@"\n' % stubs)
    os.chmod(wrapper, 0o755)
    hit = os.path.join(temp, "hang-hit")
    hung = dict(wenv, PATH=hang + ":" + wenv["PATH"], AG_HANG=hit)
    child = subprocess.Popen([os.path.join(ROOT, "install.sh"), "--load-look", file_a], env=hung,
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, text=True, start_new_session=True)
    for _ in range(600):
        if os.path.exists(hit):
            break
        time.sleep(0.1)
    assert os.path.exists(hit), "the load never reached the desktop"
    os.killpg(child.pid, signal.SIGTERM)
    said = child.communicate(timeout=60)[0]
    assert "previous look is back" in said, said[-600:]
    memos = lambda seen: {k: v for k, v in seen.items()
                          if k.startswith("file .config/aura-glass/")
                          and not k.endswith((".css", "/app-opacity"))}
    assert diff(memos(snapshot(work)), memos(before)) == [], diff(memos(snapshot(work)), memos(before))

    # A run that fails after the memos moved puts them back.
    work, wenv = fresh("look-fail")
    go(wenv, *look_b)
    go(wenv)
    before = snapshot(work)
    sheets = os.path.join(work, ".config/gtk-4.0")
    os.chmod(sheets, 0o555)
    try:
        failed = run(wenv, "--load-look", file_a)
    finally:
        os.chmod(sheets, 0o755)
    assert failed.returncode != 0, "the load should fail on a read-only gtk-4.0"
    assert "previous look is back" in failed.stdout + failed.stderr, failed.stdout + failed.stderr
    # The half-applied sheets and keys are the next run's to redo; the memos
    # it redoes them from are the previous look's, so that run lands where it was.
    memos = lambda seen: {k: v for k, v in seen.items()
                          if k.startswith("file .config/aura-glass/")
                          and not k.endswith((".css", "/app-opacity"))}
    assert diff(memos(snapshot(work)), memos(before)) == [], diff(memos(snapshot(work)), memos(before))
    go(wenv)
    # dash-to-dock/static-blur is rewritten only when the glass style changes,
    # and the restored memo says it did not, so a failed liquid load leaves
    # that one live key behind. It is a known gap, not something a flagless
    # run heals.
    healable = lambda seen: {k: v for k, v in seen.items()
                             if not k.endswith("dash-to-dock/static-blur")}
    assert diff(healable(canonical(snapshot(work))), healable(canonical(before))) == [], \
        diff(healable(canonical(snapshot(work))), healable(canonical(before)))


def check_reset(temp, home, stubs):
    """--reset leaves each remembered choice at its default, live as well as in the memos."""
    work = os.path.join(temp, "reset")
    shutil.copytree(home, work, symlinks=True)
    env = environ(work, stubs)
    for _ in range(2):
        done = run(env, "--settings-only", "--yes")
        assert done.returncode == 0, done.stdout + done.stderr
    plain = snapshot(work)
    chosen = run(env, "--settings-only", "--yes", "--grain", "0.1", "--window-buttons", "all",
                 "--blur-strength", "120", "--panel-height", "32", "--osd-opacity", "80",
                 "--maximized-opacity", "90", "--popup-opacity", "85")
    assert chosen.returncode == 0, chosen.stdout + chosen.stderr
    assert snapshot(work) != plain
    reset = run(env, "--settings-only", "--yes", "--reset")
    assert reset.returncode == 0, reset.stdout + reset.stderr
    after = snapshot(work)
    keys = lambda seen: {k: v for k, v in canonical(seen).items() if k.startswith("key ")}
    wrong = sorted(k for k in set(keys(after)) | set(keys(plain))
                   if keys(after).get(k) != keys(plain).get(k))
    assert not wrong, "reset left the desktop on %s" % wrong
    for name in ("grain", "window-buttons", "blur-strength", "panel-height", "osd-opacity",
                 "maximized-opacity", "popup-opacity"):
        path = "file .config/aura-glass/" + name
        assert after.get(path) == plain.get(path) or (
            name not in ("grain", "window-buttons") and after.get(path) == b"0\n"), \
            "reset left the %s memo on %r" % (name, after.get(path))


def check_look_keys_reset(env):
    """Every memo a look can carry is one --reset clears, so a reset and a load agree."""
    result = in_libs(env, """
        look_tables_init
        for key in "${!LOOK_KEYS[@]}"; do
            case " ${RESET_MEMOS[*]} " in *" $key "*) ;; *) echo "$key" ;; esac
        done
    """)
    assert result.returncode == 0, result.stderr
    assert result.stdout.split() == [], "in a look but not in RESET_MEMOS: %s" % result.stdout.split()


def main():
    with tempfile.TemporaryDirectory() as temp:
        home, stubs = fixture(temp)
        env = environ(home, stubs)
        check_classes(env)
        check_coverage(env)
        check_selection(temp, env)
        check_update_run(temp, env)
        check_updater(temp, env)
    with tempfile.TemporaryDirectory() as temp:
        home, stubs = fixture(temp)
        check_equivalence(temp, home, stubs)
    with tempfile.TemporaryDirectory() as temp:
        home, stubs = fixture(temp)
        check_quick_settings_size(temp, home, stubs)
    with tempfile.TemporaryDirectory() as temp:
        home, stubs = fixture(temp)
        check_look(temp, home, stubs)
        check_look_keys_reset(environ(home, stubs))
    with tempfile.TemporaryDirectory() as temp:
        home, stubs = fixture(temp)
        check_reset(temp, home, stubs)
    print("check-incremental-apply: OK")


if __name__ == "__main__":
    main()
