#!/usr/bin/env bash
# Moving a pre-rename install onto the current names, checked against fixture
# HOMEs. Nothing here touches the real HOME and nothing reaches the network.
#
# The case that matters most is 2. A user who installed under the old name and
# has already run post-rename code has a *wrong* backups/gtk4-gtk.css.orig — it
# was captured from a gtk.css that already carried our block. Their old config
# dir holds the correct .absent. If the merge lets both survive, restore() reads
# .orig first and a "clean" uninstall leaves every GTK4 app themed forever.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0
pass() { printf '  ok   %s\n' "$1"; }
bad()  { printf '  FAIL %s\n' "$1"; fail=1; }

check() {  # check LABEL ACTUAL EXPECTED
    if [ "$2" = "$3" ]; then pass "$1"; else bad "$1 — got '$2', want '$3'"; fi
}

# A legacy install: old config dir, old theme name, nothing under the new names.
make_legacy() {
    local h="$1"
    mkdir -p "$h/.config/tahoe-glass/backups" "$h/.cache/tahoe-glass/src" \
             "$h/.themes/Tahoe-Dark/gnome-shell"
    printf 'teal\n'   > "$h/.config/tahoe-glass/accent"
    printf 'frosted\n'> "$h/.config/tahoe-glass/glass-mode"
    : > "$h/.config/tahoe-glass/backups/gtk4-gtk.css.absent"
    printf 'pristine\n' > "$h/.config/tahoe-glass/backups/gnome-shell.css.orig"
    cat > "$h/.themes/Tahoe-Dark/index.theme" <<'EOF'
[X-GNOME-Metatheme]
Name=Tahoe-Dark
Type=X-GNOME-Metatheme
Encoding=UTF-8
GtkTheme=Tahoe-Dark
EOF
    : > "$h/.themes/Tahoe-Dark/gnome-shell/gnome-shell.css"
}

# Run just the migration against a fixture HOME, with the real dconf/gsettings
# kept out of it — retheme_if_named is exercised on the real machine instead.
migrate_in() {
    local h="$1"; shift
    HOME="$h" DRY_RUN="${1:-0}" bash -c '
        set -euo pipefail
        REPO_ROOT="'"$REPO_ROOT"'"
        . "$REPO_ROOT/lib/common.sh"
        . "$REPO_ROOT/lib/steps.sh"
        . "$REPO_ROOT/lib/steps-migrate.sh"
        retheme_if_named() { :; }   # no dconf in a fixture
        migrate_legacy_names
    ' >/dev/null 2>&1
}

printf '\n1. legacy only\n'
h="$(mktemp -d)"; trap 'rm -rf "$h"' EXIT
make_legacy "$h"
migrate_in "$h"
check "old config dir gone"    "$([ -e "$h/.config/tahoe-glass" ] && echo yes || echo no)" "no"
check "new config dir present" "$([ -d "$h/.config/aura-glass" ] && echo yes || echo no)"  "yes"
check "accent carried over"    "$(cat "$h/.config/aura-glass/accent" 2>/dev/null)"         "teal"
check "backups carried over"   "$([ -e "$h/.config/aura-glass/backups/gtk4-gtk.css.absent" ] && echo yes || echo no)" "yes"
check "cache moved"            "$([ -d "$h/.cache/aura-glass/src" ] && echo yes || echo no)" "yes"
check "theme renamed"          "$([ -d "$h/.themes/Aura-Glass" ] && echo yes || echo no)"   "yes"
check "old theme gone"         "$([ -e "$h/.themes/Tahoe-Dark" ] && echo yes || echo no)"   "no"
check "index.theme Name"       "$(grep -c '^Name=Aura-Glass$' "$h/.themes/Aura-Glass/index.theme")"     "1"
check "index.theme GtkTheme"   "$(grep -c '^GtkTheme=Aura-Glass$' "$h/.themes/Aura-Glass/index.theme")" "1"

printf '\n2. both dirs — a polluted .orig must lose to the legacy .absent\n'
h2="$(mktemp -d)"; trap 'rm -rf "$h" "$h2"' EXIT
make_legacy "$h2"
mkdir -p "$h2/.config/aura-glass/backups"
# What a post-rename run recorded: the already-spliced override, as if pristine.
printf '/* >>> aura-glass BEGIN <<< */\n' > "$h2/.config/aura-glass/backups/gtk4-gtk.css.orig"
printf 'pristine\n' > "$h2/.config/aura-glass/backups/gnome-shell.css.orig"
printf 'purple\n'   > "$h2/.config/aura-glass/accent"
migrate_in "$h2"
check "polluted .orig removed"  "$([ -e "$h2/.config/aura-glass/backups/gtk4-gtk.css.orig" ] && echo yes || echo no)"   "no"
check "legacy .absent survives" "$([ -e "$h2/.config/aura-glass/backups/gtk4-gtk.css.absent" ] && echo yes || echo no)" "yes"
check "newer memo wins"         "$(cat "$h2/.config/aura-glass/accent" 2>/dev/null)" "purple"
check "old config dir gone"     "$([ -e "$h2/.config/tahoe-glass" ] && echo yes || echo no)" "no"

printf '\n3. a legacy styling-off must not be copied onto a frosted desktop\n'
h3="$(mktemp -d)"; trap 'rm -rf "$h" "$h2" "$h3"' EXIT
make_legacy "$h3"
: > "$h3/.config/tahoe-glass/styling-off"
mkdir -p "$h3/.config/aura-glass/backups"
printf 'pristine\n' > "$h3/.config/aura-glass/backups/gnome-shell.css.orig"
migrate_in "$h3"
check "styling-off not copied" "$([ -e "$h3/.config/aura-glass/styling-off" ] && echo yes || echo no)" "no"

printf '\n4. dry run changes nothing\n'
h4="$(mktemp -d)"; trap 'rm -rf "$h" "$h2" "$h3" "$h4"' EXIT
make_legacy "$h4"
migrate_in "$h4" 1
check "old config dir kept"  "$([ -d "$h4/.config/tahoe-glass" ] && echo yes || echo no)" "yes"
check "old theme kept"       "$([ -d "$h4/.themes/Tahoe-Dark" ] && echo yes || echo no)"  "yes"
check "no new theme dir"     "$([ -e "$h4/.themes/Aura-Glass" ] && echo yes || echo no)"  "no"

printf '\n5. second install — upstream recreates Tahoe-Dark beside our Aura-Glass\n'
h5="$(mktemp -d)"; trap 'rm -rf "$h" "$h2" "$h3" "$h4" "$h5"' EXIT
make_legacy "$h5"
rm -rf "$h5/.config/tahoe-glass" "$h5/.cache/tahoe-glass"
mkdir -p "$h5/.config/aura-glass/backups"
# Last run's theme, still being worn, plus the fresh one upstream just wrote.
mkdir -p "$h5/.themes/Aura-Glass/gnome-shell"
printf 'stale\n' > "$h5/.themes/Aura-Glass/gnome-shell/gnome-shell.css"
printf 'fresh\n' > "$h5/.themes/Tahoe-Dark/gnome-shell/gnome-shell.css"
migrate_in "$h5"
check "upstream copy adopted"  "$(cat "$h5/.themes/Aura-Glass/gnome-shell/gnome-shell.css" 2>/dev/null)" "fresh"
check "old theme gone"         "$([ -e "$h5/.themes/Tahoe-Dark" ] && echo yes || echo no)" "no"
check "no .replacing left"     "$(find "$h5/.themes" -maxdepth 1 -name '*.replacing.*' | wc -l | tr -d ' ')" "0"
check "index.theme rewritten"  "$(grep -c '^Name=Aura-Glass$' "$h5/.themes/Aura-Glass/index.theme")" "1"

printf '\n6. the preset must not write the shell theme name\n'
check "no user-theme in core.ini" \
    "$(grep -c '^\[user-theme\]' "$REPO_ROOT/dconf/core.ini" || true)" "0"

printf '\n7. no new hardcoded theme literals\n'
# The legacy name is allowed only where it names something on a user's disk:
# the upstream constant, the migration itself, and the resolve-either fallbacks.
allowed=$(grep -rn 'Tahoe-Dark' "$REPO_ROOT/lib" "$REPO_ROOT/bin" \
    "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" 2>/dev/null \
    | grep -vc 'UPSTREAM_THEME_NAME=\|steps-migrate.sh\|^\S*:[0-9]*: *#\|THEME="Tahoe-Dark"\|\.themes/Tahoe-Dark" \]\|Tahoe-Dark".backup\|"\$HOME/.themes/Tahoe-Dark"' || true)
check "no stray Tahoe-Dark literals" "$allowed" "0"

printf '\n8. out of the retired solid mode (KI-15)\n'
# What a solid-era stand-down left behind: the marker, the memo, the drawer
# with its record, and a target moved aside. gnome-extensions is a stub that
# logs each enable; enqueue_extension stands in for the Wayland fallback.
h8="$(mktemp -d)"; trap 'rm -rf "$h" "$h2" "$h3" "$h4" "$h5" "$h8"' EXIT
c8="$h8/.config/aura-glass"
mkdir -p "$c8/backups" "$c8/modes/solid" "$c8/modes/transparent" "$h8/bin" \
         "$h8/.local/share/gnome-shell/extensions/blur-my-shell@aunetx" \
         "$h8/.config/gtk-3.0"
: > "$c8/styling-off"
printf 'solid\n' > "$c8/glass-mode"
printf 'blur-my-shell@aunetx\ngone@example\n' > "$c8/modes/solid/disabled-extensions"
printf 'theirs\n' > "$c8/backups/gtk4-gtk.css.stood-down"
printf 'older\n'  > "$c8/backups/gtk3-gtk.css.stood-down"
printf 'newer\n'  > "$h8/.config/gtk-3.0/gtk.css"
cat > "$h8/bin/gnome-extensions" <<'EOF'
#!/bin/sh
echo "$*" >> "$HOME/enabled.log"
EOF
chmod +x "$h8/bin/gnome-extensions"
solid_in() {   # solid_in HOME [DRY_RUN]
    HOME="$1" PATH="$1/bin:$PATH" DRY_RUN="${2:-0}" bash -c '
        set -euo pipefail
        REPO_ROOT="'"$REPO_ROOT"'"
        . "$REPO_ROOT/lib/common.sh"
        . "$REPO_ROOT/lib/steps.sh"
        . "$REPO_ROOT/lib/steps-migrate.sh"
        enqueue_extension() { return 1; }
        migrate_solid_era
    ' >/dev/null 2>&1
}
solid_in "$h8" 1
check "dry run keeps the marker"   "$([ -e "$c8/styling-off" ] && echo yes || echo no)" "yes"
check "dry run keeps the memo"     "$(cat "$c8/glass-mode")" "solid"
solid_in "$h8"
check "solid memo is performance"  "$(cat "$c8/glass-mode")" "performance"
check "marker gone"                "$([ -e "$c8/styling-off" ] && echo yes || echo no)" "no"
check "solid drawer gone"          "$([ -e "$c8/modes/solid" ] && echo yes || echo no)" "no"
check "transparent drawer gone"    "$([ -e "$c8/modes/transparent" ] && echo yes || echo no)" "no"
check "moved-aside target back"    "$(cat "$h8/.config/gtk-4.0/gtk.css" 2>/dev/null)" "theirs"
check "newer target kept"          "$(cat "$h8/.config/gtk-3.0/gtk.css")" "newer"
check "no .stood-down left"        "$(ls "$c8/backups" | grep -c 'stood-down' || true)" "0"
check "recorded extension enabled" "$(cat "$h8/enabled.log" 2>/dev/null)" "enable blur-my-shell@aunetx"
printf 'transparent\n' > "$c8/glass-mode"
solid_in "$h8"
check "transparent memo is frosted" "$(cat "$c8/glass-mode")" "frosted"
printf 'frosted\n' > "$c8/glass-mode"; rm -f "$h8/enabled.log"
solid_in "$h8"
check "clean install untouched"    "$([ -e "$h8/enabled.log" ] && echo yes || echo no)" "no"

printf '\n9. --reset: every memo goes, and what no memo can undo lands on its default\n'
# A look that holds a memo --reset leaves behind would not be forgotten by it.
# modes.<mode>.<key> is the drawer, which --reset moves aside whole as `modes`.
missing="$(HOME="$h" bash -c '
    set -euo pipefail
    REPO_ROOT="'"$REPO_ROOT"'"
    eval "$(grep -E "^(VALID_ACCENTS|VALID_GLASS_MODES)=" "$REPO_ROOT/install.sh")"
    . "$REPO_ROOT/lib/common.sh"
    . "$REPO_ROOT/tokens/tokens.sh"
    . "$REPO_ROOT/lib/steps.sh"
    for f in "$REPO_ROOT"/lib/steps-*.sh; do . "$f"; done
    look_tables_init
    for key in "${!LOOK_KEYS[@]}" modes; do
        case " ${RESET_MEMOS[*]} " in *" $key "*) ;; *) echo "$key" ;; esac
    done | LC_ALL=C sort | tr "\n" " "
' 2>&1)"
check "every look memo is in RESET_MEMOS" "$missing" ""

# One file per RESET_MEMOS name (a drawer for `modes`), then the real function.
h9="$(mktemp -d)"; trap 'rm -rf "$h" "$h2" "$h3" "$h4" "$h5" "$h8" "$h9"' EXIT
left="$(HOME="$h9" RESET=1 DRY_RUN=0 bash -c '
    set -euo pipefail
    REPO_ROOT="'"$REPO_ROOT"'"
    . "$REPO_ROOT/lib/common.sh"
    . "$REPO_ROOT/lib/steps.sh"
    . "$REPO_ROOT/lib/steps-migrate.sh"
    mkdir -p "$CONF_DIR/modes/frosted"
    printf 90 > "$CONF_DIR/modes/frosted/blur-strength"
    for name in "${RESET_MEMOS[@]}"; do
        [ "$name" = modes ] || printf x > "$CONF_DIR/$name"
    done
    reset_remembered_choices >/dev/null
    for name in "${RESET_MEMOS[@]}"; do
        [ ! -e "$CONF_DIR/$name" ] || echo "left:$name"
        case " ${CLEARED_MEMOS:-} " in *" $name "*) ;; *) echo "not-noted:$name" ;; esac
    done
    [ -f "$RESET_DIR/modes/frosted/blur-strength" ] || echo "modes-not-kept"
' 2>&1 | tr "\n" " ")"
check "reset moves every memo aside and notes it" "$left" ""

# The real installer on fixture installs, with dconf and gsettings over a JSON
# file as in check-incremental-apply.py (a stand-alone copy of that stub).
mkdir -p "$h9/stubs"
cat > "$h9/stubs/stub" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
tool = os.path.basename(sys.argv[0])
args = sys.argv[1:]
path = os.environ["AG_STATE"]
state = json.load(open(path)) if os.path.exists(path) else {}
def save():
    json.dump(state, open(path, "w"), sort_keys=True)
verb = args[0] if args else ""
if tool == "dconf":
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
elif tool == "gsettings":
    if verb == "get":
        print(state.get("gs:%s %s" % (args[1], args[2]), "''"))
    elif verb == "set":
        state["gs:%s %s" % (args[1], args[2])] = args[3]; save()
    elif verb == "reset":
        state.pop("gs:%s %s" % (args[1], args[2]), None); save()
elif tool == "gnome-shell":
    print("GNOME Shell 50.0")
elif tool == "pgrep":
    sys.exit(1)
STUB
chmod +x "$h9/stubs/stub"
for name in dconf gsettings gnome-shell gnome-extensions systemctl gdbus busctl fc-match \
            fc-cache flatpak notify-send sudo gtk-update-icon-cache update-desktop-database \
            pgrep pkill setsid; do
    ln -s stub "$h9/stubs/$name"
done
make_install() {   # make_install NAME: an install the installer takes for existing
    local home="$h9/$1" sheet
    mkdir -p "$home/.config/aura-glass"
    for sheet in .themes/Aura-Glass/gnome-shell/gnome-shell.css .themes/Aura-Glass/gtk-4.0/gtk.css \
                 .themes/Aura-Glass/gtk-3.0/gtk.css .config/gtk-4.0/gtk.css \
                 .config/gtk-4.0/gtk-dark.css .config/gtk-3.0/gtk.css; do
        mkdir -p "$home/$(dirname "$sheet")"
        printf '/* base */\n' > "$home/$sheet"
    done
}
retune() {   # retune NAME FLAG...: the real installer, as the settings app's full Apply runs it
    local name="$1"; shift
    if ! HOME="$h9/$name" PATH="$h9/stubs:$PATH" AG_STATE="$h9/$name/state.json" \
            XDG_CURRENT_DESKTOP=GNOME XDG_RUNTIME_DIR="$h9/$name" DBUS_SESSION_BUS_ADDRESS=disabled: \
            timeout 120 "$REPO_ROOT/install.sh" --settings-only --yes "$@" \
            </dev/null >"$h9/$name.log" 2>&1; then
        bad "install.sh --settings-only $* failed (log: $h9/$name.log)"
    fi
}
live() {   # live NAME KEY: what the stubbed desktop holds
    python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], "unset"))' \
        "$h9/$1/state.json" "$2"
}
grain_live() {   # grain_live NAME: the noise strength in the blur pipelines
    live "$1" /org/gnome/shell/extensions/blur-my-shell/pipelines \
        | sed -n "s/.*'noise': <\([0-9.]*\)>.*/\1/p" | head -n 1
}
buttons_key="gs:org.gnome.desktop.wm.preferences button-layout"
cursor_key="gs:org.gnome.desktop.interface cursor-size"

# Chosen, then reset.
make_install chosen
retune chosen --grain 0.4 --window-buttons all --cursor-size 48 --panel-height 30
check "chosen: grain is live"           "$(grain_live chosen)" "0.4"
check "chosen: window buttons are live" "$(live chosen "$buttons_key")" "appmenu:minimize,maximize,close"
check "chosen: cursor size is live"     "$(live chosen "$cursor_key")" "48"
check "chosen: panel height remembered" "$(cat "$h9/chosen/.config/aura-glass/panel-height")" "30"
retune chosen --reset
check "reset: grain back to 0.0"               "$(grain_live chosen)" "0.0"
check "reset: window buttons back to GNOME's"  "$(live chosen "$buttons_key")" "unset"
check "reset: cursor size back to GNOME's"     "$(live chosen "$cursor_key")" "unset"
check "reset: window-buttons memo gone" "$([ -e "$h9/chosen/.config/aura-glass/window-buttons" ] && echo yes || echo no)" "no"
check "reset: cursor-size memo gone"    "$([ -e "$h9/chosen/.config/aura-glass/cursor-size" ] && echo yes || echo no)" "no"
check "reset: panel height at the theme's 40" "$(cat "$h9/chosen/.config/aura-glass/panel-height")" "40"
check "reset: the 30 is kept in backups/reset-*" \
    "$(cat "$h9"/chosen/.config/aura-glass/backups/reset-*/panel-height 2>/dev/null)" "30"

# Never chosen: the same three values are the user's own or GNOME's, so a
# flagless run must leave them where they are.
make_install never
retune never
sed -i "s/'noise': <0.0>/'noise': <0.7>/g" "$h9/never/state.json"
python3 - "$h9/never/state.json" "$buttons_key" "$cursor_key" <<'PY'
import json, sys
path, buttons, cursor = sys.argv[1:]
state = json.load(open(path))
state[buttons] = "'close:'"
state[cursor] = "40"
json.dump(state, open(path, "w"), sort_keys=True)
PY
retune never
check "never chosen: grain untouched"          "$(grain_live never)" "0.7"
check "never chosen: window buttons untouched" "$(live never "$buttons_key")" "'close:'"
check "never chosen: cursor size untouched"    "$(live never "$cursor_key")" "40"
check "never chosen: no memo for any of them" \
    "$(cd "$h9/never/.config/aura-glass" && ls grain window-buttons cursor-size 2>/dev/null | wc -l | tr -d ' ')" "0"

# Set by hand, then chosen, then forgotten: what comes back is the user's value,
# not the default, through a reset, an undo, and an undo after a redo. One noise
# effect is moved apart from the others, because each has to get its own back.
python3 - "$h9/never/state.json" <<'PY'
import json, sys
path = sys.argv[1]
state = json.load(open(path))
key = "/org/gnome/shell/extensions/blur-my-shell/pipelines"
state[key] = state[key].replace("'noise': <0.7>", "'noise': <0.2>", 1)
json.dump(state, open(path, "w"), sort_keys=True)
PY
grains() { live "$1" /org/gnome/shell/extensions/blur-my-shell/pipelines | grep -o "'noise': <[0-9.]*>" | tr -d "\n'"; }
by_hand="$(grains never)"
case "$by_hand" in *0.2*0.7*) ;; *) bad "by hand: the fixture needs two different grains, has $by_hand" ;; esac
hand_back() {   # hand_back LABEL: the two hand-set values are live, with no memo
    check "$1: window buttons are the hand-set ones" "$(live never "$buttons_key")" "'close:'"
    check "$1: every grain is the hand-set one" "$(grains never)" "$by_hand"
    check "$1: no memo for either" \
        "$(cd "$h9/never/.config/aura-glass" && ls grain window-buttons 2>/dev/null | wc -l | tr -d ' ')" "0"
}
retune never --grain 0.4 --window-buttons all
check "by hand: the choice is live" "$(live never "$buttons_key") $(grain_live never)" "appmenu:minimize,maximize,close 0.4"
retune never --grain 0.5 --window-buttons close
retune never --reset
hand_back "by hand, reset"
retune never --grain 0.4 --window-buttons all
for label in undo redo "second undo"; do
    HOME="$h9/never" PATH="$h9/stubs:$PATH" AG_STATE="$h9/never/state.json" XDG_CURRENT_DESKTOP=GNOME \
        XDG_RUNTIME_DIR="$h9/never" DBUS_SESSION_BUS_ADDRESS=disabled: timeout 120 \
        "$REPO_ROOT/install.sh" --undo-look --yes </dev/null >"$h9/never.log" 2>&1 \
        || bad "install.sh --undo-look failed ($label, log: $h9/never.log)"
    if [ "$label" = redo ]; then
        check "by hand, redo: the choice is live" "$(live never "$buttons_key") $(grain_live never)" "appmenu:minimize,maximize,close 0.4"
    else
        hand_back "by hand, $label"
    fi
done

printf '\n'
[ "$fail" = 0 ] && { printf '  all migration checks passed\n\n'; exit 0; }
printf '  migration checks FAILED\n\n'; exit 1
