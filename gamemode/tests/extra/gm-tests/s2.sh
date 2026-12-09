#!/bin/bash
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
setup s2
FZ=$SRC/files/lib/freezer; RT=$FR/run/user/$GM_TUID/game-mode-keep-apps
u() { printf '%s loaded active running desc\n' "$1" >>"$ST/units.txt"; }
: >"$ST/units.txt"
# deny-list units
for x in org.gnome.Shell@wayland.service gnome-session-manager@gnome.service org.gnome.SettingsDaemon.Power.service \
  'dbus-:1.1-org.gnome.Shell.Notifications@0.service' xdg-desktop-portal.service pipewire.service \
  app-gnome-com.github.wwmm.easyeffects-1.scope app-gnome-gnome-keyring-ssh-2.scope steam.service app-steam-3.scope \
  session-5.scope gta6-dashboard.service llama-server.service 'app-gnome-limine\x2dsnapper\x2dnotify-5724.scope' \
  'app-gnome-org.gnome.SettingsDaemon.DiskUtilityNotify-5752.scope' game-mode-switch-1234.scope dbus-broker.service; do u "$x"; done
# allow-list units
ALLOWU=(app-gnome-firefox-10.scope app-discord-5719.scope app-gnome-com.discordapp.Discord-5719.scope app-flatpak-org.foo-1.scope
  app-com.anthropic.Claude-5743.scope warp-taskbar.service 'dbus-:1.1-org.gnome.Shell.CalendarServer@0.service'
  'app-gnome-claude\x2ddesktop-5743.scope')
for x in "${ALLOWU[@]}"; do u "$x"; done
# edge units: allowed by pattern but no accounting ([not set]); already frozen by someone else; reclaim-only
u app-gnome-nomem-1.scope; echo '[not set]' >"$ST/mem/app-gnome-nomem-1.scope"
u app-gnome-ext-frozen-9.scope; echo frozen >"$ST/fz/app-gnome-ext-frozen-9.scope"
u localsearch-3.service
echo "== expected frozen set (${#ALLOWU[@]}):"; printf '   %s\n' "${ALLOWU[@]}"
phase freeze; (cd $FR && renv bash $FZ freeze); echo "freeze exit=$?"
echo "== freeze calls:"; calls 'systemctl u=1 freeze' | sed 's/.*freeze -- //' | sort >$FR/got.frozen; cat $FR/got.frozen
printf '%s\n' "${ALLOWU[@]}" | sort >$FR/exp.frozen
diff $FR/exp.frozen $FR/got.frozen && echo "FROZEN SET == ALLOW LIST EXACTLY"
echo "== frozen.list:"; sort $RT/frozen.list | diff - $FR/exp.frozen && echo "frozen.list == frozen set"
echo "== reclaim writes (fake cgroup files):"; find $FR/sys/fs/cgroup -name memory.reclaim -size +0 | sed "s|$FR/sys/fs/cgroup/user.slice/||;s|/memory.reclaim||" | sort | head -20
echo "== report excerpt:"; grep -E 'reclaim-only|freeze done|could not' $RT/report.txt | head
echo "== check (all frozen -> expect 0):"; (cd $FR && renv bash $FZ check); echo "rc=$?"
echo "== second freeze (watcher re-freeze), list must not duplicate:"; : >$LOG; (cd $FR && renv bash $FZ freeze); calls 'systemctl u=1 freeze' | wc -l; sort $RT/frozen.list | uniq -d | head -2
echo "== check after one unit thawed externally (expect 1):"; echo running >$ST/fz/app-discord-5719.scope; (cd $FR && renv bash $FZ check); echo "rc=$?"
echo frozen >$ST/fz/app-discord-5719.scope
echo "== thaw:"; : >$LOG; phase thaw; (cd $FR && renv bash $FZ thaw); echo "thaw exit=$?"
calls 'systemctl u=1 thaw' | sed 's/.*thaw -- //' | sort -u >$FR/got.thawed; echo "thawed units:"; cat $FR/got.thawed
sort -u $FR/exp.frozen >$FR/exp2; echo app-gnome-ext-frozen-9.scope >>$FR/exp2; sort -o $FR/exp2 $FR/exp2
diff $FR/exp2 $FR/got.thawed && echo "THAWED == frozen.list units + sweep of the one externally frozen unit"
echo "frozen.list after thaw: $(ls $RT/frozen.list 2>&1 | sed "s|$FR||")"
echo "still frozen per fake state:"; grep -l frozen $ST/fz/* 2>/dev/null | head
echo "== list mode (read-only):"; (cd $FR && renv bash $FZ list) | head -20
echo "== odd name check: grep list for CalendarServer:"; grep -c 'CalendarServer' $FR/exp.frozen
