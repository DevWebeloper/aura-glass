#!/bin/bash
# Extra hermetic edge cases for end-gnome.sh (see endgnome-test.sh for a..i).
#   bash endgnome-extra.sh          prints PASS/FAIL per scenario, exit 1 on any FAIL
# SAFETY: PATH is "$WORK/bin:<gm-tests/allow>" (stubs + a few coreutils symlinks), so no
# real loginctl, zenity, gnome-session-quit, systemctl or sleep can run. XDG_RUNTIME_DIR and
# GMKA_ROOT_STATE are temp dirs. The XDG-unset scenario runs a *patched copy* of the script
# whose /run/user/ paths point into the temp dir; the unpatched script is never run
# without XDG_RUNTIME_DIR (it would write the real /run/user/<uid>/game-mode-switch).
set -uo pipefail

# Paths follow this file: the add-on root is three directories up (END_GNOME_SH overrides).
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${END_GNOME_SH:-$HERE/../../../end-gnome.sh}"
ALLOW=$HERE/../gm-tests/allow
export REAL_SLEEP=/usr/bin/sleep
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STUBS="$WORK/bin"; mkdir -p "$STUBS"
GAME=8; GNOME=4; GREETER=99
# The fake user the stubs report (exported: the stubs are separate programs).
export GM_USER="${GM_USER:-gmuser}" GM_TUID="${GM_TUID:-2345}"
pass=0; fail=0

cat >"$STUBS/loginctl" <<'EOF'
#!/bin/bash
S="$STATE"
n_after() { cat "$S/ls_after_quit" 2>/dev/null || echo 0; }
alive() {
    [ -e "$S/never_gone" ] && return 0
    [ -e "$S/quit_called" ] || return 0
    [ "$(n_after)" -le "$(cat "$S/gone_after")" ]
}
case "$1" in
    list-sessions)
        [ -e "$S/quit_called" ] && echo $(($(n_after) + 1)) >"$S/ls_after_quit"
        if alive || [ -e "$S/list_stale" ]; then echo " $GNOME_ID $GM_TUID $GM_USER seat0 tty2 active no"; fi
        echo " $GAME_ID $GM_TUID $GM_USER seat0 tty3 online no" ;;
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
                User) echo "$GM_TUID" ;;
                State) if alive; then echo online; else echo closing; fi ;;
            esac
        }
        for ((j = ${#props[@]} - 1; j >= 0; j--)); do
            if [ "$vonly" = 1 ]; then val "${props[j]}"; else echo "${props[j]}=$(val "${props[j]}")"; fi
        done ;;
    show-user) cat "$S/display" 2>/dev/null ;;
    show-seat) cat "$S/active" ;;
    activate)
        echo "$2" >>"$S/activate.log"
        if [ -e "$S/activate_fail_$2" ]; then echo "Failed to activate session $2" >&2; exit 1; fi
        echo "$2" >"$S/active" ;;
esac
exit 0
EOF
cat >"$STUBS/zenity" <<'EOF'
#!/bin/bash
S="$STATE"
echo call >>"$S/zenity.calls"
{ echo "WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-}"; printf 'ARG %s\n' "$@"; } >"$S/zenity.log"
if [ -e "$S/zenity_block" ]; then while [ ! -e "$S/zenity_release" ]; do "$REAL_SLEEP" 0.05; done; fi
exit "$(cat "$S/zenity_rc")"
EOF
cat >"$STUBS/gnome-session-quit" <<'EOF'
#!/bin/bash
S="$STATE"
echo "$*" >>"$S/quit.log"
[ -e "${XDG_RUNTIME_DIR:-/nonexistent}/game-mode-switch" ] && echo yes >"$S/flag_at_quit"
[ -e "$S/game_vanishes" ] && touch "$S/activate_fail_$GAME_ID"
[ -e "$S/login_during_quit" ] && touch "${XDG_RUNTIME_DIR}/game-mode-keep-apps/login-requested"
touch "$S/quit_called"
exit "$(cat "$S/quit_rc" 2>/dev/null || echo 0)"
EOF
cat >"$STUBS/systemctl" <<'EOF'
#!/bin/bash
[ "$1 $2" = "--user show-environment" ] && [ -e "$STATE/env" ] && cat "$STATE/env"
if [ "$1 $2 $3" = "--user show gnome-session-restart-dbus.service" ]; then
    # the D-Bus keeper: loaded with the drop-in, unless the scenario writes $STATE/keeper
    if [ -e "$STATE/keeper" ]; then cat "$STATE/keeper"
    else printf 'DropInPaths=/home/u/.config/systemd/user/gnome-session-restart-dbus.service.d/keep-for-game-mode.conf\nLoadState=loaded\n'; fi
fi
exit 0
EOF
printf '#!/bin/bash\necho "$*" >>"$STATE/logger.log"\n' >"$STUBS/logger"
printf '#!/bin/bash\nexit 1\n' >"$STUBS/pgrep"
printf '#!/bin/bash\necho %s\n' "$GM_TUID" >"$STUBS/id"
cat >"$STUBS/sleep" <<'EOF'
#!/bin/bash
exec "$REAL_SLEEP" "$(awk "BEGIN { print $1 / 100 }")"
EOF
chmod +x "$STUBS"/*

# PATH variant without one stub: path_without NAME -> prints a PATH
path_without() {
    local d="$WORK/bin-no-$1"
    mkdir -p "$d"
    local f
    for f in "$STUBS"/*; do [ "$(basename "$f")" = "$1" ] || ln -sf "$f" "$d/"; done
    echo "$d:$ALLOW"
}

setup() {
    D="$WORK/$1"
    export STATE="$D/state" XDG_RUNTIME_DIR="$D/rt" GMKA_ROOT_STATE="$D/root"
    export GAME_ID=$GAME GNOME_ID=$GNOME
    RT="$XDG_RUNTIME_DIR/game-mode-keep-apps"
    mkdir -p "$STATE" "$RT" "$GMKA_ROOT_STATE"
    echo running >"$RT/state"; echo $GAME >"$RT/game-session"; echo $GNOME >"$GMKA_ROOT_STATE/gnome-session"
    echo wayland >"$STATE/type"; echo $GAME >"$STATE/active"
    echo 1 >"$STATE/zenity_rc"; echo 4 >"$STATE/gone_after"
    printf 'WAYLAND_DISPLAY=wayland-7\nDISPLAY=:9\nDBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/fake-bus\n' >"$STATE/env"
    REPORT="$RT/report.txt"
}
# run_it [ENV=VAL ...] : fail-closed PATH unless PATH=... is given
run_it() { env PATH="$STUBS:$ALLOW" END_GNOME_WAIT_S=3 "$@" timeout 60 bash "${RUN_SCRIPT:-$SCRIPT}" >"$D/out.txt" 2>&1; RC=$?; }

check() { local label="$1"; shift; if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "    FAIL: $label"; return 1; fi; }
has() { grep -q -- "$2" "$1" 2>/dev/null; }
absent() { [ ! -e "$1" ]; }
present() { [ -e "$1" ]; }
nlines() { [ -f "$1" ] && grep -c . "$1" || echo 0; }
count_is() { [ "$(nlines "$1")" -eq "$2" ]; }
report_has() { has "$REPORT" "$1"; }
start() { SC="$1"; F0=$fail; }
end() { [ "$fail" -eq "$F0" ] && echo "PASS  $SC" || echo "FAIL  $SC"; }

# ---------------------------------------------------------------------------
start "j0 harness sanity: End GNOME answer -> flag first, quit w/o --force, game back"
setup j0; echo 0 >"$STATE/zenity_rc"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "flag exists" present "$XDG_RUNTIME_DIR/game-mode-switch"
check "flag existed when quit ran" present "$STATE/flag_at_quit"
check "one quit, no --force" bash -c "[ \"\$(cat '$STATE/quit.log')\" = '--logout --no-prompt' ]"
check "game activated last" bash -c "[ \"\$(tail -1 '$STATE/activate.log')\" = $GAME ]"
check "ended logged" report_has "GNOME ended; back to the game"
end

start "j1 double run: second run exits while the first's question is open"
setup j1; touch "$STATE/zenity_block"; echo 1 >"$STATE/zenity_rc"
env PATH="$STUBS:$ALLOW" END_GNOME_WAIT_S=3 timeout 60 bash "$SCRIPT" >"$D/out1.txt" 2>&1 & P1=$!
for _ in $(seq 100); do [ -e "$STATE/zenity.calls" ] && break; "$REAL_SLEEP" 0.05; done
t0=$(date +%s)
run_it; RC2=$RC
t1=$(date +%s)
check "second rc 0" [ "$RC2" -eq 0 ]
check "second returned at once" [ $((t1 - t0)) -le 3 ]
check "second asked nothing (1 dialog total)" count_is "$STATE/zenity.calls" 1
check "GNOME activated once only" count_is "$STATE/activate.log" 1
check "no quit" absent "$STATE/quit.log"
check "no flag" absent "$XDG_RUNTIME_DIR/game-mode-switch"
touch "$STATE/zenity_release"; wait $P1; RC1=$?
check "first rc 0" [ "$RC1" -eq 0 ]
check "first logged keep" report_has "kept GNOME open"
rm -f "$STATE/zenity_block" "$STATE/zenity_release"
run_it
check "lock free again: third run asks" count_is "$STATE/zenity.calls" 2
end

start "j2 zenity missing (rc 127) counts as Keep"
setup j2; echo 0 >"$STATE/zenity_rc"          # would be End GNOME if the stub were reached
run_it PATH="$(path_without zenity)"
check "rc 0" [ "$RC" -eq 0 ]
check "no quit" absent "$STATE/quit.log"
check "no flag" absent "$XDG_RUNTIME_DIR/game-mode-switch"
check "keep logged with rc 127" report_has "kept GNOME open (dialog rc=127)"
check "game not touched after GNOME shown" bash -c "[ \"\$(cat '$STATE/activate.log')\" = $GNOME ]"
end

start "j3 gnome-session-quit missing (rc 127): stays on GNOME, flag stays (by design)"
setup j3; echo 0 >"$STATE/zenity_rc"
run_it PATH="$(path_without gnome-session-quit)" END_GNOME_WAIT_S=2
check "rc 0" [ "$RC" -eq 0 ]
check "quit failure logged" report_has "gnome-session-quit returned 127"
check "did-not-end logged" report_has "did not end"
check "game not re-activated" bash -c "[ \"\$(cat '$STATE/activate.log')\" = $GNOME ]"
check "flag stays (documented)" present "$XDG_RUNTIME_DIR/game-mode-switch"
end

start "j3b gnome-session-quit fails (rc 1) and session stays: flag stays (the root side removes it at game-mode stop)"
setup j3b; echo 0 >"$STATE/zenity_rc"; echo 1 >"$STATE/quit_rc"; touch "$STATE/never_gone"
run_it END_GNOME_WAIT_S=2
check "rc 0" [ "$RC" -eq 0 ]
check "quit rc logged" report_has "gnome-session-quit returned 1"
check "flag stays after a failed quit (a logout may still be pending; root side cleans it)" present "$XDG_RUNTIME_DIR/game-mode-switch"
end

start "j4 session listed but State=closing counts as gone"
setup j4; echo 0 >"$STATE/zenity_rc"; touch "$STATE/list_stale"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "game put back" report_has "GNOME ended; back to the game"
check "not reported as stuck" bash -c "! grep -q 'did not end' '$REPORT'"
end

start "j4b login-requested older than the End GNOME start is ignored"
setup j4b; echo 0 >"$STATE/zenity_rc"; touch -d '-1 hour' "$RT/login-requested"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "game put back" report_has "GNOME ended; back to the game"
check "start mark cleaned up" absent "$RT/.endgnome-start"
end

start "j4c login-requested newer than the End GNOME start stops the pull-back"
setup j4c; echo 0 >"$STATE/zenity_rc"; echo 99 >"$STATE/active"; touch -d '+1 hour' "$RT/login-requested"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "logged, game not put back" report_has "the login screen was asked for, not putting the game back (activated 0x)"
check "game never activated" bash -c "! grep -q '^$GAME\$' '$STATE/activate.log'"
check "start mark cleaned up" absent "$RT/.endgnome-start"
end

start "j4d login-requested touched during the logout wait (older than the loop, newer than End GNOME) stops the pull-back"
setup j4d; echo 0 >"$STATE/zenity_rc"; echo 99 >"$STATE/active"; touch "$STATE/login_during_quit"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "logged, game not put back" report_has "the login screen was asked for, not putting the game back (activated 0x)"
check "game never activated" bash -c "! grep -q '^$GAME\$' '$STATE/activate.log'"
check "start mark cleaned up" absent "$RT/.endgnome-start"
end

start "j5 game session id vanished while waiting (activate fails)"
setup j5; echo 0 >"$STATE/zenity_rc"; touch "$STATE/game_vanishes"
run_it
check "no crash, rc 0" [ "$RC" -eq 0 ]
check "failure reported, not 'back to the game'" report_has "game screen did not come back"
check "tried repeatedly (not once)" bash -c "[ \"\$(grep -c '^$GAME\$' '$STATE/activate.log')\" -gt 5 ]"
check "flag kept (logout happened)" present "$XDG_RUNTIME_DIR/game-mode-switch"
end

start "j6 XDG_RUNTIME_DIR unset: flag and report land in /run/user/<uid> (patched copy, fake root)"
setup j6
U="$D/fakeroot"; mkdir -p "$U/run/user/$GM_TUID/game-mode-keep-apps"
echo running >"$U/run/user/$GM_TUID/game-mode-keep-apps/state"; echo $GAME >"$U/run/user/$GM_TUID/game-mode-keep-apps/game-session"
echo 0 >"$STATE/zenity_rc"
sed "s|/run/user/|$U/run/user/|g" "$SCRIPT" >"$D/end-gnome.patched.sh"
check "every /run/user/ in the copy is the fake one" bash -c "! grep '/run/user/' '$D/end-gnome.patched.sh' | grep -v '$U/run/user/' | grep -q ."
real_before=$([ -e /run/user/$(id -u)/game-mode-switch ] && echo yes || echo no)
env -i PATH="$STUBS:$ALLOW" HOME="$D" STATE="$STATE" GAME_ID=$GAME GNOME_ID=$GNOME GMKA_ROOT_STATE="$GMKA_ROOT_STATE" REAL_SLEEP=$REAL_SLEEP GM_USER="$GM_USER" GM_TUID="$GM_TUID" \
    END_GNOME_WAIT_S=3 timeout 60 bash "$D/end-gnome.patched.sh" >"$D/out.txt" 2>&1; RC=$?
real_after=$([ -e /run/user/$(id -u)/game-mode-switch ] && echo yes || echo no)
check "rc 0" [ "$RC" -eq 0 ]
check "flag created under the uid-based runtime dir" present "$U/run/user/$GM_TUID/game-mode-switch"
check "report written there too" has "$U/run/user/$GM_TUID/game-mode-keep-apps/report.txt" "ending GNOME session"
check "real /run/user flag untouched by this test" [ "$real_before" = "$real_after" ]
check "bus fallback points at the uid dir" has "$STATE/zenity.log" "WAYLAND_DISPLAY=wayland-7"
end

start "j7 game mode never ran: runtime dir missing -> silent exit 0"
setup j7; rm -rf "$RT"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "nothing activated" absent "$STATE/activate.log"
check "no dialog" absent "$STATE/zenity.calls"
check "no crash text" bash -c "! grep -qi 'syntax\|unbound' '$D/out.txt'"
end

start "j8 gnome id file missing and no Display session: nothing happens"
setup j8; rm -f "$GMKA_ROOT_STATE/gnome-session"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "nothing activated" absent "$STATE/activate.log"
check "reason logged" report_has "end-gnome: no GNOME session to end"
end

start "j9 game session id missing: nothing happens"
setup j9; rm -f "$RT/game-session"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "nothing activated" absent "$STATE/activate.log"
check "reason logged" report_has "end-gnome: game session id not readable"
end

# ---- the shared GNOME-session rule (same as combo.py and the launcher) -----------
# The stub's session $GNOME_ID is a valid GNOME session; a scenario breaks one property
# with a file ov-<Prop> in $STATE, or makes an id unknown (no such session) by pointing
# the recorded id at one the stub does not know. Other ids answer only if sess-<id> exists.
ends_ok() { # after a run that should have reached the question
    check "asked once" count_is "$STATE/zenity.calls" 1
    check "GNOME $1 shown" bash -c "[ \"\$(head -1 '$STATE/activate.log')\" = $1 ]"
}
refused() { # a run that must stop before showing or asking anything
    check "rc 0" [ "$RC" -eq 0 ]
    check "no activate" absent "$STATE/activate.log"
    check "no dialog" absent "$STATE/zenity.calls"
    check "no quit" absent "$STATE/quit.log"
    check "no flag" absent "$XDG_RUNTIME_DIR/game-mode-switch"
}

start "k1 stale recorded id, Display names the new GNOME session: that one is used"
setup k1; echo 3 >"$GMKA_ROOT_STATE/gnome-session"     # session 3 is gone (stub: unknown id)
echo $GNOME >"$STATE/display"                           # the new login is $GNOME_ID
run_it
check "rc 0" [ "$RC" -eq 0 ]
ends_ok $GNOME
check "asked about the new session, not 3" bash -c "! grep -qx 3 '$STATE/activate.log'"
end

start "k2 recorded id valid: used as it is (Display not needed)"
setup k2; echo 77 >"$STATE/display"
run_it
ends_ok $GNOME
end

start "k3 stale recorded id and Display = the game session: rejected, nothing"
setup k3; echo 3 >"$GMKA_ROOT_STATE/gnome-session"; echo $GAME >"$STATE/display"
touch "$STATE/sess-$GAME"                               # even if the game session looks like a GNOME one
run_it
refused
check "none logged" report_has "end-gnome: no GNOME session to end"
end

start "k4 recorded id in State=closing and Display the same: rejected, nothing"
setup k4; echo closing >"$STATE/ov-State"; echo $GNOME >"$STATE/display"
run_it
refused
check "none logged" report_has "end-gnome: no GNOME session to end"
end

start "k5 Remote=yes: rejected, nothing"
setup k5; echo yes >"$STATE/ov-Remote"
run_it
refused
check "none logged" report_has "end-gnome: no GNOME session to end"
end

start "k6 other rejections: Class=greeter, User=other uid, Type=x11, State=lingering"
for kv in Class=greeter User=1 Type=x11 State=lingering; do
    setup "k6-${kv%%=*}"; echo "${kv#*=}" >"$STATE/ov-${kv%%=*}"
    run_it
    refused
    check "${kv}: none logged" report_has "end-gnome: no GNOME session to end"
done
end

start "k7 State=active counts like online"
setup k7; echo active >"$STATE/ov-State"
run_it
ends_ok $GNOME
end

start "k8 never guesses a tty: no id anywhere, a session on tty2 is ignored"
setup k8; rm -f "$GMKA_ROOT_STATE/gnome-session"      # the stub lists $GNOME_ID on tty2
run_it
refused
check "none logged" report_has "end-gnome: no GNOME session to end"
end

# ---- the D-Bus keeper -------------------------------------------------------------
start "k9 keeper drop-in not loaded: refuses before anything is shown or asked"
for kp in "LoadState=loaded|DropInPaths=" "LoadState=not-found|DropInPaths=" \
          "LoadState=loaded|DropInPaths=/x/other.conf" "LoadState=masked|DropInPaths=/x/keep-for-game-mode.conf"; do
    setup "k9-${kp//[^a-z]/}"; echo 0 >"$STATE/zenity_rc"
    printf '%s\n' "${kp%%|*}" "${kp##*|}" >"$STATE/keeper"
    run_it
    refused
    check "[$kp] reason logged" report_has "end-gnome: the D-Bus keeper drop-in is not loaded; not ending GNOME (Steam would lose its bus)"
done
setup k9-silent; : >"$STATE/keeper"                     # systemctl prints nothing at all
run_it
refused
end

start "k10 keeper loaded, drop-in among several, any key order: proceeds"
setup k10; echo 0 >"$STATE/zenity_rc"
printf 'DropInPaths=/a/10-x.conf /home/u/.config/systemd/user/gnome-session-restart-dbus.service.d/keep-for-game-mode.conf\nLoadState=loaded\n' >"$STATE/keeper"
run_it
check "rc 0" [ "$RC" -eq 0 ]
check "logout asked and done" present "$STATE/quit.log"
end

echo
echo "endgnome-extra: $pass checks passed, $fail failed"
[ "$fail" -eq 0 ]
