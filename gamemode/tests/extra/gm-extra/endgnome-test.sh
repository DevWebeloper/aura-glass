#!/bin/bash
# Hermetic tests for end-gnome.sh (the one three directories up from this file,
# or END_GNOME_SH=/path/to/end-gnome.sh).
# Everything external is a stub on PATH, driven by files in a temp state dir.
# Nothing touches the real session, the real runtime dir or /run.
#   bash endgnome-test.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${END_GNOME_SH:-$HERE/../../../end-gnome.sh}"
REAL_SLEEP="$(command -v sleep)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STUBS="$WORK/bin"
mkdir -p "$STUBS"

GAME=8
GNOME=4
GREETER=99
# The fake user the stubs report (exported: the stubs are separate programs).
export GM_USER="${GM_USER:-gmuser}" GM_TUID="${GM_TUID:-2345}"
pass=0
fail=0

# ---- stubs --------------------------------------------------------------------
# $STATE is exported by the runner (the per-scenario state dir).

cat > "$STUBS/loginctl" <<'EOF'
#!/bin/bash
S="$STATE"
n_after() { cat "$S/ls_after_quit" 2>/dev/null || echo 0; }
# The GNOME session is alive until gone_after list-sessions calls have happened
# after gnome-session-quit (1 call = one 0.5 s poll, so 4 calls = "2 s").
alive() {
    [ -e "$S/never_gone" ] && return 0
    [ -e "$S/quit_called" ] || return 0
    [ "$(n_after)" -le "$(cat "$S/gone_after")" ]
}
case "$1" in
    list-sessions)
        if [ -e "$S/quit_called" ]; then echo $(($(n_after) + 1)) > "$S/ls_after_quit"; fi
        if alive; then echo " $GNOME_ID $GM_TUID $GM_USER seat0 tty2 active no"; fi
        echo " $GAME_ID $GM_TUID $GM_USER seat0 tty3 online no"
        ;;
    show-session)
        # key=value lines for the asked -p properties, in REVERSED order (logind does
        # not keep it); bare values with --value. The GNOME session is $GNOME_ID, any
        # other id answers only if $S/sess-<id> exists; ov-<Prop> overrides a value.
        shift; sid="$1"; shift; props=(); vonly=0
        while [ $# -gt 0 ]; do case "$1" in -p) props+=("$2"); shift ;; --value) vonly=1 ;; esac; shift; done
        [ "$sid" = "$GNOME_ID" ] && [ ! -e "$S/type" ] && exit 1
        [ "$sid" != "$GNOME_ID" ] && [ ! -e "$S/sess-$sid" ] && exit 1
        val() {
            if [ -e "$S/ov-$1" ]; then cat "$S/ov-$1"; return; fi
            case "$1" in
                Type) cat "$S/type" ;;
                Class) echo user ;;
                Remote) echo no ;;
                User) id -u ;;
                State) if alive; then echo online; else echo closing; fi ;;
            esac
        }
        for ((j = ${#props[@]} - 1; j >= 0; j--)); do
            if [ "$vonly" = 1 ]; then val "${props[j]}"; else echo "${props[j]}=$(val "${props[j]}")"; fi
        done
        ;;
    show-user) cat "$S/display" 2>/dev/null ;;
    show-seat)
        if [ -e "$S/quit_called" ] && ! alive && [ "$(cat "$S/greeter_left")" -gt 0 ]; then
            echo $(($(cat "$S/greeter_left") - 1)) > "$S/greeter_left"
            echo "$GREETER_ID"
        else
            cat "$S/active"
        fi
        ;;
    activate)
        echo "$2" >> "$S/activate.log"
        echo "$2" > "$S/active"
        ;;
esac
exit 0
EOF

cat > "$STUBS/zenity" <<'EOF'
#!/bin/bash
S="$STATE"
{ echo "WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-}"; echo "DISPLAY=${DISPLAY:-}"; printf 'ARG %s\n' "$@"; } > "$S/zenity.log"
exit "$(cat "$S/zenity_rc")"
EOF

cat > "$STUBS/gnome-session-quit" <<'EOF'
#!/bin/bash
S="$STATE"
echo "$*" >> "$S/quit.log"
[ -e "$XDG_RUNTIME_DIR/game-mode-switch" ] && echo yes > "$S/flag_at_quit"
touch "$S/quit_called"
exit 0
EOF

cat > "$STUBS/systemctl" <<'EOF'
#!/bin/bash
if [ "$1 $2" = "--user show-environment" ] && [ -e "$STATE/env" ]; then cat "$STATE/env"; fi
if [ "$1 $2 $3" = "--user show gnome-session-restart-dbus.service" ]; then
    # the D-Bus keeper: loaded with the drop-in, unless the scenario writes $STATE/keeper
    if [ -e "$STATE/keeper" ]; then cat "$STATE/keeper"
    else printf 'DropInPaths=/home/u/.config/systemd/user/gnome-session-restart-dbus.service.d/keep-for-game-mode.conf\nLoadState=loaded\n'; fi
fi
exit 0
EOF

cat > "$STUBS/logger" <<'EOF'
#!/bin/bash
echo "$*" >> "$STATE/logger.log"
EOF

cat > "$STUBS/pgrep" <<'EOF'
#!/bin/bash
exit 1
EOF

# sleep runs 100x faster, so the 0.5 s polls, the 15 s watch and the 10 s wait
# take milliseconds. The scenarios count stub calls, not seconds.
cat > "$STUBS/sleep" <<EOF
#!/bin/bash
exec "$REAL_SLEEP" "\$(awk "BEGIN { print \$1 / 100 }")"
EOF
chmod +x "$STUBS"/*

# ---- helpers ------------------------------------------------------------------

# setup NAME: fresh fake runtime dir, root state dir and stub state dir.
setup() {
    D="$WORK/$1"
    export STATE="$D/state" XDG_RUNTIME_DIR="$D/rt" GMKA_ROOT_STATE="$D/root"
    export GAME_ID=$GAME GNOME_ID=$GNOME GREETER_ID=$GREETER
    RT="$XDG_RUNTIME_DIR/game-mode-keep-apps"
    mkdir -p "$STATE" "$RT" "$GMKA_ROOT_STATE"
    echo running > "$RT/state"
    echo $GAME > "$RT/game-session"
    echo $GNOME > "$GMKA_ROOT_STATE/gnome-session"
    echo wayland > "$STATE/type"
    echo $GAME > "$STATE/active"          # game mode on screen
    echo 1 > "$STATE/zenity_rc"
    echo 4 > "$STATE/gone_after"
    echo 0 > "$STATE/greeter_left"
    printf 'WAYLAND_DISPLAY=wayland-7\nDISPLAY=:9\nDBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/fake-bus\n' > "$STATE/env"
    REPORT="$RT/report.txt"
}

# run_it [ENV=VAL ...]: run the script on the stubs; sets RC.
run_it() {
    env PATH="$STUBS:$PATH" "$@" timeout 60 bash "$SCRIPT" > "$D/out.txt" 2>&1
    RC=$?
}

# check LABEL CONDITION...: PASS/FAIL by the exit code of the condition.
check() {
    local label="$1"; shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "    FAIL: $label"; return 1; fi
}

lines() { [ -f "$1" ] && grep -c . "$1" || echo 0; }
has() { grep -q -- "$2" "$1" 2>/dev/null; }          # has FILE PATTERN
absent() { [ ! -e "$1" ]; }
count_is() { [ "$(lines "$1")" -eq "$2" ]; }          # count_is FILE N
report_has() { has "$REPORT" "$1"; }

# scenario NAME: prints PASS/FAIL for the checks since the last call.
scenario_start() { SC="$1"; SC_FAIL0=$fail; }
scenario_end() {
    if [ "$fail" -eq "$SC_FAIL0" ]; then echo "PASS  $SC"; else echo "FAIL  $SC"; fi
}

# ---- scenarios ------------------------------------------------------------------

scenario_start "a not running: nothing, no activate"
setup a
echo ended > "$RT/state"
run_it
check "exit 0" [ "$RC" -eq 0 ]
check "no activate" absent "$STATE/activate.log"
check "no dialog" absent "$STATE/zenity.log"
check "no quit" absent "$STATE/quit.log"
check "no flag" absent "$XDG_RUNTIME_DIR/game-mode-switch"
check "reason logged" report_has "end-gnome: game mode is not running"
scenario_end

scenario_start "b lock busy: exits, nothing"
setup b
flock "$RT/end-gnome.lock" "$REAL_SLEEP" 30 &
holder=$!
for _ in $(seq 50); do flock -n "$RT/end-gnome.lock" true 2>/dev/null || break; "$REAL_SLEEP" 0.1; done
run_it
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
check "exit 0" [ "$RC" -eq 0 ]
check "no activate" absent "$STATE/activate.log"
check "no dialog" absent "$STATE/zenity.log"
check "no quit" absent "$STATE/quit.log"
check "nothing logged" absent "$REPORT"
scenario_end

scenario_start "c keep (zenity rc 1): activated GNOME, no flag, no quit"
setup c
echo 1 > "$STATE/zenity_rc"
run_it
check "exit 0" [ "$RC" -eq 0 ]
check "only GNOME activated" bash -c "[ \"\$(cat '$STATE/activate.log')\" = $GNOME ]"
check "no flag" absent "$XDG_RUNTIME_DIR/game-mode-switch"
check "no quit" absent "$STATE/quit.log"
check "kept logged" report_has "end-gnome: kept GNOME open"
check "dialog default cancel" has "$STATE/zenity.log" "ARG --default-cancel"
check "dialog 30 s timeout" has "$STATE/zenity.log" "ARG --timeout=30"
check "dialog ok label" has "$STATE/zenity.log" "ARG --ok-label=End GNOME"
check "dialog cancel label" has "$STATE/zenity.log" "ARG --cancel-label=Keep GNOME open"
check "dialog title" has "$STATE/zenity.log" "ARG --title=End GNOME?"
check "GUI env from user manager" has "$STATE/zenity.log" "WAYLAND_DISPLAY=wayland-7"
scenario_end

scenario_start "d timeout (zenity rc 5): same as keep"
setup d
echo 5 > "$STATE/zenity_rc"
run_it
check "exit 0" [ "$RC" -eq 0 ]
check "only GNOME activated" bash -c "[ \"\$(cat '$STATE/activate.log')\" = $GNOME ]"
check "no flag" absent "$XDG_RUNTIME_DIR/game-mode-switch"
check "no quit" absent "$STATE/quit.log"
check "kept logged" report_has "end-gnome: kept GNOME open"
scenario_end

scenario_start "e end, session gone after 2 s: flag, one quit w/o --force, game activated"
setup e
echo 0 > "$STATE/zenity_rc"
run_it
check "exit 0" [ "$RC" -eq 0 ]
check "flag exists" [ -e "$XDG_RUNTIME_DIR/game-mode-switch" ]
check "flag existed before quit" [ "$(cat "$STATE/flag_at_quit" 2>/dev/null)" = yes ]
check "quit called once" count_is "$STATE/quit.log" 1
check "quit has --logout --no-prompt" has "$STATE/quit.log" "^--logout --no-prompt$"
check "quit has no --force" bash -c "! grep -q -- --force '$STATE/quit.log'"
check "GNOME then game activated" bash -c "[ \"\$(tr '\n' ' ' < '$STATE/activate.log')\" = '$GNOME $GAME ' ]"
check "back to the game logged" report_has "end-gnome: GNOME ended; back to the game"
check "also in the journal" has "$STATE/logger.log" "end-gnome: GNOME ended; back to the game"
check "journal tag" has "$STATE/logger.log" "^-t game-mode-end-gnome"
check "VRAM before logged" report_has "end-gnome: ending GNOME session $GNOME; VRAM before:"
check "VRAM after logged" report_has "end-gnome: VRAM after:"
check "report lines have a time prefix" bash -c "grep -Eq '^[0-9]{2}:[0-9]{2}:[0-9]{2} end-gnome: ' '$REPORT'"
scenario_end

scenario_start "f end, session never goes: flag kept, game not activated, 'did not end'"
setup f
echo 0 > "$STATE/zenity_rc"
touch "$STATE/never_gone"
run_it END_GNOME_WAIT_S=3
check "exit 0" [ "$RC" -eq 0 ]
check "flag kept" [ -e "$XDG_RUNTIME_DIR/game-mode-switch" ]
check "quit called once" count_is "$STATE/quit.log" 1
check "no game activate" bash -c "[ \"\$(cat '$STATE/activate.log')\" = $GNOME ]"
check "did not end logged" report_has "end-gnome: GNOME did not end in 3 s"
check "stays on GNOME" report_has "staying on GNOME"
scenario_end

scenario_start "g gnome session Type x11 / missing: nothing"
setup g1
echo x11 > "$STATE/type"
run_it
check "x11: exit 0" [ "$RC" -eq 0 ]
check "x11: no activate" absent "$STATE/activate.log"
check "x11: no dialog" absent "$STATE/zenity.log"
check "x11: no quit" absent "$STATE/quit.log"
check "x11: no flag" absent "$XDG_RUNTIME_DIR/game-mode-switch"
check "x11: reason logged" report_has "end-gnome: no GNOME session to end"
setup g2
rm -f "$STATE/type"
run_it
check "missing: exit 0" [ "$RC" -eq 0 ]
check "missing: no activate" absent "$STATE/activate.log"
check "missing: no dialog" absent "$STATE/zenity.log"
check "missing: no quit" absent "$STATE/quit.log"
setup g3
rm -f "$GMKA_ROOT_STATE/gnome-session"
run_it
check "no gnome id: exit 0" [ "$RC" -eq 0 ]
check "no gnome id: no activate" absent "$STATE/activate.log"
check "no gnome id: no dialog" absent "$STATE/zenity.log"
scenario_end

scenario_start "h greeter steals the screen twice: game activated again"
setup h
echo 0 > "$STATE/zenity_rc"
echo 2 > "$STATE/greeter_left"
run_it
check "exit 0" [ "$RC" -eq 0 ]
check "GNOME, then game twice (first + 1 more after the second steal)" bash -c "[ \"\$(tr '\n' ' ' < '$STATE/activate.log')\" = '$GNOME $GAME $GAME ' ]"
check "back to the game logged" report_has "end-gnome: GNOME ended; back to the game"
scenario_end

scenario_start "i no WAYLAND_DISPLAY from the user manager: falls back to wayland-0"
setup i
: > "$STATE/env"
run_it
check "exit 0" [ "$RC" -eq 0 ]
check "fallback" has "$STATE/zenity.log" "WAYLAND_DISPLAY=wayland-0"
scenario_end

scenario_start "j stale recorded id, Display names the new GNOME session: that one is asked about"
setup j
echo 3 > "$GMKA_ROOT_STATE/gnome-session"        # session 3 is gone
echo $GNOME > "$STATE/display"
run_it
check "exit 0" [ "$RC" -eq 0 ]
check "new GNOME session activated, not 3" bash -c "[ \"\$(cat '$STATE/activate.log')\" = $GNOME ]"
check "question asked" [ -e "$STATE/zenity.log" ]
scenario_end

scenario_start "k D-Bus keeper drop-in missing: no dialog, no logout, reason logged"
setup k
echo 0 > "$STATE/zenity_rc"
printf 'DropInPaths=\nLoadState=loaded\n' > "$STATE/keeper"
run_it
check "exit 0" [ "$RC" -eq 0 ]
check "no dialog" absent "$STATE/zenity.log"
check "no activate" absent "$STATE/activate.log"
check "no quit" absent "$STATE/quit.log"
check "no flag" absent "$XDG_RUNTIME_DIR/game-mode-switch"
check "reason logged" report_has "end-gnome: the D-Bus keeper drop-in is not loaded; not ending GNOME (Steam would lose its bus)"
scenario_end

echo
echo "checks: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
