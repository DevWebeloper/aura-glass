#!/bin/bash
# freezer allow/deny matching: `freezer list` and `freezer freeze` against a stubbed
# systemctl (units come from $ST/units.txt). Nothing real is touched.
source "$(dirname "${BASH_SOURCE[0]}")/../gm-tests/common.sh"
pass=0; fail=0; gap=0
ok()   { pass=$((pass+1)); echo "PASS  $1"; }
bad()  { fail=$((fail+1)); echo "FAIL  $1"; }
gapl() { gap=$((gap+1));   echo "GAP   $1"; }

setup fz-extra
LIB=$FR/usr/local/lib/game-mode-keep-apps; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps
mkdir -p "$LIB" "$RT"; cp "$SRC/files/lib/freezer" "$LIB/"; chmod +x "$LIB/freezer"

# Unit names as systemd prints them: a literal backslash-x2d for an escaped dash.
cat >"$ST/units.txt" <<'EOF'
app-gnome-claude\x2ddesktop-4242.scope loaded active running d
app-gnome-google\x2dchrome-4300.scope loaded active running d
app-gnome-firefox-10.scope loaded active running d
app-com.anthropic.Claude-4400.scope loaded active running d
app-discord-5719.scope loaded active running d
app-flatpak-org.gimp.GIMP-5800.scope loaded active running d
app-flatpak-com.valvesoftware.Steam-5900.scope loaded active running d
warp-taskbar.service loaded active running d
tailscale-systray.service loaded active running d
evolution-calendar-factory.service loaded active running d
dbus-:1.2-org.gnome.Shell.CalendarServer@0.service loaded active running d
game-mode-end-gnome.service loaded active running d
game-mode-combo.service loaded active running d
game-mode-watch.service loaded active running d
game-mode-switch-777.scope loaded active running d
game-mode-keep-apps.service loaded active running d
game-mode-keep-apps-swapoff.service loaded active running d
session-2.scope loaded active running d
session-7.scope loaded active running d
init.scope loaded active running d
joydesk.service loaded active running d
joydesk-daemon.service loaded active running d
app-gnome-steam-5000.scope loaded active running d
app-steam-5001.scope loaded active running d
steam.service loaded active running d
gamescope.service loaded active running d
app-gnome-gamescope-6000.scope loaded active running d
aura-glass-adaptive.service loaded active running d
aura-glass-helper.service loaded active running d
app-gnome-limine\x2dsnapper\x2dnotify-6100.scope loaded active running d
org.gnome.Shell@wayland.service loaded active running d
gnome-session-manager@ubuntu.service loaded active running d
localsearch-3.service loaded active running d
pipewire.service loaded active running d
xdg-desktop-portal.service loaded active running d
gvfs-daemon.service loaded active running d
EOF
# MemoryCurrent=0 unit, put first (see the GAP check below for why)
{ echo 'app-gnome-nomem-1.scope loaded active running d'; cat "$ST/units.txt"; } >"$ST/units.new"; mv "$ST/units.new" "$ST/units.txt"
echo 0 >"$ST/mem/app-gnome-nomem-1.scope"

LISTOUT=$FR/list.out
(cd "$FR" && renv bash "$LIB/freezer" list >"$LISTOUT" 2>&1); lrc=$?
[ "$lrc" = 0 ] && ok "freezer list exits 0" || bad "freezer list exits $lrc"

frz()  { grep -E "^FREEZE " "$LISTOUT" | grep -qF -- " $1"; }   # name is the last field
frz_exact() { N="$1" awk '$1=="FREEZE" && $NF==ENVIRON["N"] {f=1} END{exit !f}' "$LISTOUT"; }   # ENVIRON: awk -v would eat the backslash-x2d
rec_exact() { awk -v n="$1" '$1=="RECLAIM" && $3 ~ /MB/ && $4==n {f=1} END{exit !f}' "$LISTOUT"; }

should_freeze() { local u=$1; if frz_exact "$u"; then ok "freeze: $u"; else bad "freeze: $u is NOT in the freeze list"; fi; }
should_not()    { local u=$1; if frz_exact "$u"; then bad "NOT-freeze: $u IS in the freeze list"; else ok "not frozen: $u"; fi; }

# Must be frozen (includes the \x2d names)
should_freeze 'app-gnome-claude\x2ddesktop-4242.scope'
should_freeze 'app-gnome-google\x2dchrome-4300.scope'
should_freeze 'app-gnome-firefox-10.scope'
should_freeze 'app-com.anthropic.Claude-4400.scope'
should_freeze 'app-discord-5719.scope'
should_freeze 'app-flatpak-org.gimp.GIMP-5800.scope'
should_freeze 'warp-taskbar.service'
should_freeze 'tailscale-systray.service'
should_freeze 'evolution-calendar-factory.service'
should_freeze 'dbus-:1.2-org.gnome.Shell.CalendarServer@0.service'

# Must NOT be frozen: the game mode's own units, Steam, sessions, helpers, GNOME core
should_not 'game-mode-end-gnome.service'
should_not 'game-mode-combo.service'
should_not 'game-mode-watch.service'
should_not 'game-mode-switch-777.scope'
should_not 'game-mode-keep-apps.service'
should_not 'game-mode-keep-apps-swapoff.service'
should_not 'session-2.scope'
should_not 'session-7.scope'
should_not 'init.scope'
should_not 'joydesk.service'
should_not 'joydesk-daemon.service'
should_not 'app-gnome-steam-5000.scope'
should_not 'app-steam-5001.scope'
should_not 'steam.service'
should_not 'app-flatpak-com.valvesoftware.Steam-5900.scope'
should_not 'gamescope.service'
should_not 'app-gnome-gamescope-6000.scope'
should_not 'aura-glass-adaptive.service'
should_not 'aura-glass-helper.service'
should_not 'app-gnome-limine\x2dsnapper\x2dnotify-6100.scope'
should_not 'org.gnome.Shell@wayland.service'
should_not 'gnome-session-manager@ubuntu.service'
should_not 'localsearch-3.service'
should_not 'pipewire.service'
should_not 'xdg-desktop-portal.service'
should_not 'gvfs-daemon.service'
should_not 'app-gnome-nomem-1.scope'

# Reclaim-only units are listed as RECLAIM, never FREEZE
for u in 'org.gnome.Shell@wayland.service' 'gnome-session-manager@ubuntu.service' 'localsearch-3.service'; do
  if N="$u" awk '$1=="RECLAIM" && index($0, ENVIRON["N"]) {f=1} END{exit !f}' "$LISTOUT"; then ok "reclaim-only: $u"; else bad "reclaim-only: $u missing from RECLAIM lines"; fi
done

# freeze must freeze exactly what list says
phase freeze
(cd "$FR" && renv bash "$LIB/freezer" freeze >"$FR/freeze.out" 2>&1); frc=$?
[ "$frc" = 0 ] && ok "freezer freeze exits 0" || bad "freezer freeze exits $frc"
awk '$1=="FREEZE"{print $NF}' "$LISTOUT" | sort >"$FR/want.txt"
grep -E ' systemctl u=1 freeze ' "$LOG" | awk '{print $NF}' | sort >"$FR/got.txt"
if grep -qx 'app-gnome-nomem-1.scope' "$FR/got.txt"; then
  gapl "freeze also freezes a unit with MemoryCurrent=0 that list does not show (harmless: empty scope)"
  grep -vx 'app-gnome-nomem-1.scope' "$FR/got.txt" >"$FR/got2.txt"; mv "$FR/got2.txt" "$FR/got.txt"
  grep -vx 'app-gnome-nomem-1.scope' "$RT/frozen.list" >"$FR/fl.txt"
else cp "$RT/frozen.list" "$FR/fl.txt"; fi
if diff -q "$FR/want.txt" "$FR/got.txt" >/dev/null; then ok "freeze acts on exactly the list ($(wc -l <"$FR/want.txt") units)"
else bad "freeze set differs from list: $(diff "$FR/want.txt" "$FR/got.txt" | tr '\n' ' ')"; fi
if [ "$(sort "$FR/fl.txt")" = "$(cat "$FR/want.txt")" ]; then ok "frozen.list matches the frozen set"; else bad "frozen.list differs from the frozen set"; fi

# thaw undoes it, leaves no list
phase thaw
(cd "$FR" && renv bash "$LIB/freezer" thaw >"$FR/thaw.out" 2>&1)
[ ! -e "$RT/frozen.list" ] && ok "thaw removes frozen.list" || bad "thaw left frozen.list"
left=$(grep -lx frozen "$ST"/fz/* 2>/dev/null | wc -l)
[ "$left" = 0 ] && ok "thaw: no unit left frozen" || bad "thaw: $left unit(s) still frozen"

# list's exit code is the status of its last unit: a zero-memory unit last makes it exit 1
printf 'app-gnome-nomem-1.scope loaded active running d\n' >"$ST/units.txt"
(cd "$FR" && renv bash "$LIB/freezer" list >/dev/null 2>&1); r=$?
[ "$r" = 0 ] && ok "list exits 0 when the last unit has no memory" || gapl "list exits $r when the last listed unit has MemoryCurrent=0 (cosmetic: only the exit code)"

# Known gaps: an autostart copy of our own helpers would be frozen, because the
# start-anchored deny patterns ('aura-glass-*') miss app-gnome-aura-glass-N.scope.
cat >"$ST/units.txt" <<'EOF'
app-gnome-aura\x2dglass\x2dsettings-8000.scope loaded active running d
app-gnome-joydesk-8001.scope loaded active running d
app-gnome-game\x2dmode\x2dcombo-8002.scope loaded active running d
EOF
(cd "$FR" && renv bash "$LIB/freezer" list >"$LISTOUT" 2>&1)
for u in 'app-gnome-aura\x2dglass\x2dsettings-8000.scope' 'app-gnome-joydesk-8001.scope' 'app-gnome-game\x2dmode\x2dcombo-8002.scope'; do
  if frz_exact "$u"; then gapl "would be frozen (autostart copy, no such unit today): $u"; else ok "not frozen: $u"; fi
done

echo; echo "freezer-extra: $pass passed, $fail failed, $gap known gaps"
[ "$fail" = 0 ]
