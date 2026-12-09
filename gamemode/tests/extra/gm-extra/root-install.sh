#!/bin/bash
# Root-side install fixes, hermetic (fake root + stubs; install/undo/check only ever see $FR):
#   I1  the CachyOS gate dies before anything changes (each failure its own message)
#   I2  the gate passes on CachyOS, and the facts file is written (and removed by undo)
#   I3  put(): our script is in place, no original recorded -> install, then undo, restores the tree
#   I4  check.sh: PASS/FAIL for the gate, WARN lines for drift, and it changes nothing
source "$(dirname "${BASH_SOURCE[0]}")/../gm-tests/common.sh"
P=0; F=0
chk() { # name 'condition' [detail]
  if eval "$2"; then echo "PASS  $1"; P=$((P + 1)); else echo "FAIL  $1"; [ -n "${3:-}" ] && printf '      %s\n' "$(printf '%s' "$3" | head -c 700)"; F=$((F + 1)); fi
}
run_install() { phase "install$1"; (cd $FR && EXTRA_ENV="TMPDIR=$FR/tmp ${XENV:-}" renv bash $RAW/install.sh --user $GM_USER ${XARGS:-} >$FR/install$1.out 2>&1); }
run_undo() { phase undo; (cd $FR && EXTRA_ENV="SUDO_USER=$GM_USER ${XENV:-}" renv bash $RAW/undo.sh >$FR/undo.out 2>&1); }
# everything under the fake root except the harness's own files
tree() { (cd $FR && find . -path ./st -prune -o -name calls.log\* -prune -o -name '*.out' -prune -o -name 'snap*' -prune -o -name 'tree.*' -prune -o \( -type f -o -type l -o -type d \) -print | sort | while read -r p; do
    if [ -L "$p" ]; then echo "L $p -> $(readlink "$p")"; elif [ -d "$p" ]; then echo "D $p"; else echo "F $p $(/usr/bin/stat -c %a "$p") $(sha256sum <"$p" | cut -c1-16)"; fi; done); }
LIBR=usr/local/lib/game-mode-keep-apps

# ---- I1 gate -------------------------------------------------------------
gate_case() { # name  how-to-break  expected-text  [installed-with-ID_LIKE]
  setup "$1"; mkold_button; eval "$2"
  tree >$FR/tree.before; : >$LOG
  run_install 1; local rc=$?
  chk "$1: install stops (non-zero)" '[ $rc != 0 ]' "rc=$rc"
  chk "$1: says why" 'grep -q -- "$3" $FR/install1.out' "$(tail -4 $FR/install1.out)"
  tree >$FR/tree.after
  chk "$1: nothing on the fake root changed" 'cmp -s $FR/tree.before $FR/tree.after' "$(diff $FR/tree.before $FR/tree.after | head -5)"
  chk "$1: no state dir, no mutating call" '[ ! -e $FR/var/lib/game-mode-keep-apps ] && ! grep -qE "btrfs|swapon|mkswap|daemon-reload|systemctl .*(enable|start)" $LOG' "$(cat $LOG | head -5)"
}
gate_case i1a 'printf "NAME=Arch\nID=arch\nID_LIKE=cachyos\n" >$FR/etc/os-release' 'not .cachyos.'
gate_case i1b 'printf "NAME=Manjaro\nID=manjaro\nID_LIKE=arch\n" >$FR/etc/os-release' "ID='manjaro'"
gate_case i1c 'touch $ST/pacman_missing' 'gamescope-session-cachyos'
gate_case i1d 'rm -f $FR/usr/lib/steamos/gamescope-session' 'gamescope-session'
gate_case i1e 'rm -f $FR/etc/os-release $FR/usr/lib/os-release' "ID='none'"
# each failure has its OWN message
chk "I1f the three gate messages differ" '[ "$(for n in i1b i1c i1d; do grep ERROR $GM_WORK/fr/$n/install1.out; done | sort -u | wc -l)" = 3 ]' "$(for n in i1b i1c i1d; do grep ERROR $GM_WORK/fr/$n/install1.out; done)"

# ---- I2 pass + facts -----------------------------------------------------
setup i2; mkold_button
mv $FR/etc/os-release $FR/usr/lib/os-release          # only the /usr/lib fallback exists
run_install 1; rc=$?
LIB=$FR/$LIBR; VAR=$FR/var/lib/game-mode-keep-apps
chk "I2a /usr/lib/os-release fallback: install passes" '[ $rc = 0 ]' "rc=$rc $(tail -4 $FR/install1.out)"
chk "I2b facts file has the package and the session hash" 'grep -q "^package=gamescope-session-cachyos " $LIB/gamescope-session.facts && grep -q "^session_sha256=$(sha256sum <$FR/usr/lib/steamos/gamescope-session | cut -d" " -f1)\$" $LIB/gamescope-session.facts' "$(cat $LIB/gamescope-session.facts 2>&1)"
chk "I2c ... readable by the user (no sudo for check.sh)" '[ "$(stat -c %a $LIB/gamescope-session.facts)" = 644 ]'
chk "I2d ... recorded in the manifest" 'grep -q "gamescope-session.facts" $VAR/manifest'
chk "I2d2 polkit rule hash record: one hex line equal to the installed rule, 0644, in the manifest" '[ "$(cat $LIB/polkit-rule.sha256)" = "$(sha256sum <$FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules | cut -d" " -f1)" ] && [ "$(stat -c %a $LIB/polkit-rule.sha256)" = 644 ] && [ "$(wc -l <$LIB/polkit-rule.sha256)" = 1 ] && grep -q "polkit-rule.sha256" $VAR/manifest'
run_undo
chk "I2e undo removes the facts file" '[ ! -e $LIB/gamescope-session.facts ]'
chk "I2e2 undo removes the polkit rule hash record" '[ ! -e $LIB/polkit-rule.sha256 ]'

# ---- I3 put(): marked script in place, no manifest ------------------------
OLDTXT=$'#!/bin/bash\n# OLD logout switch (original)\ngnome-session-quit --no-prompt\n'
# A: CUR is ours, the kept .logout is the original, no manifest (e.g. state dir lost)
setup i3a; BIN=$FR/home/$GM_USER/.local/bin
cp $SRC/files/switch-to-gamescope $BIN/switch-to-gamescope; chmod 755 $BIN/switch-to-gamescope
printf '%s' "$OLDTXT" >$BIN/switch-to-gamescope.logout; chmod 755 $BIN/switch-to-gamescope.logout
tree >$FR/tree.before
run_install 1; rc=$?; VAR=$FR/var/lib/game-mode-keep-apps
chk "I3a install passes" '[ $rc = 0 ]' "$(tail -5 $FR/install1.out)"
b="$(awk -F'\t' -v p="$BIN/switch-to-gamescope" '$1==p && $2==1 {print $3}' $VAR/manifest)"
chk "I3b manifest records CUR with the .logout copy as its original" '[ -n "$b" ] && [ "$(cat $b)" = "$(printf %s "$OLDTXT")" ]' "$(grep switch-to $VAR/manifest)"
chk "I3c .logout still the original" '[ "$(cat $BIN/switch-to-gamescope.logout)" = "$(printf %s "$OLDTXT")" ]'
chk "I3d CUR is the new script" 'cmp -s $SRC/files/switch-to-gamescope $BIN/switch-to-gamescope'
cp $VAR/manifest $FR/manifest.1; /usr/bin/sleep 1.1
run_install 2
chk "I3e re-install: manifest unchanged, one backup dir" 'cmp -s $VAR/manifest $FR/manifest.1 && [ "$(ls -d $VAR/backup-* | wc -l)" = 1 ]' "$(diff $VAR/manifest $FR/manifest.1)"
run_undo
chk "I3f undo: CUR is the original again" '[ "$(cat $BIN/switch-to-gamescope)" = "$(printf %s "$OLDTXT")" ] && [ "$(stat -c %a $BIN/switch-to-gamescope)" = 755 ]' "$(cat $BIN/switch-to-gamescope | head -3)"
chk "I3g undo: .logout gone (as after a normal first install)" '[ ! -e $BIN/switch-to-gamescope.logout ]'
left="$(cd $FR && ls $LIBR etc/systemd/system/game-mode-keep-apps.service etc/polkit-1/rules.d/50-game-mode-keep-apps.rules 2>/dev/null)"
chk "I3h undo: no program file, unit or rule of ours is left" '[ -z "$left" ]' "$left"
# B: CUR is ours, no .logout anywhere, no manifest: undo removes CUR
setup i3b; BIN=$FR/home/$GM_USER/.local/bin
cp $SRC/files/switch-to-gamescope $BIN/switch-to-gamescope; chmod 755 $BIN/switch-to-gamescope
run_install 1; rc=$?; VAR=$FR/var/lib/game-mode-keep-apps
chk "I3i marked CUR, no original anywhere: install passes" '[ $rc = 0 ]' "$(tail -5 $FR/install1.out)"
chk "I3j ... recorded as 'did not exist' (no backup of our own script)" 'grep -qP "^\S*switch-to-gamescope\t0\t-\$" $VAR/manifest' "$(grep switch-to $VAR/manifest)"
chk "I3k ... says no fallback exists" 'grep -q "no original" $FR/install1.out'
run_undo
chk "I3l undo removes it" '[ ! -e $BIN/switch-to-gamescope ]'
# C: the ordinary first install is unchanged: unmarked CUR -> .logout, undo puts it back
setup i3c; mkold_button; BIN=$FR/home/$GM_USER/.local/bin
run_install 1; run_undo
chk "I3m ordinary first install + undo round trip" '[ "$(cat $BIN/switch-to-gamescope)" = "$(printf %s "$OLDTXT")" ] && [ ! -e $BIN/switch-to-gamescope.logout ]'

# ---- I4 check.sh ---------------------------------------------------------
setup i4; mkold_button; BIN=$FR/home/$GM_USER/.local/bin
run_install 1; LIB=$FR/$LIBR
mk_gnome_session 2; mkdir -p $FR/etc/systemd/system; : >$BIN/set-login-session; : >$FR/etc/systemd/system/session-switch.service
# polkit only answers "Only trusted callers" to a non-root pkcheck --detail: the same text the real one gives
mkdir -p $GM_WORK/pk; printf '#!/bin/bash\necho "Only trusted callers (e.g. uid 0) may use --detail" >&2; exit 1\n' >$GM_WORK/pk/pkcheck; chmod +x $GM_WORK/pk/pkcheck
run_check() { phase check; (cd $FR && EXTRA_ENV="GM_UID=$GM_TUID PATH=$GM_WORK/pk:$STUBS:$ALLOW ${XENV:-}" renv bash $SRC/check.sh >$FR/check.out 2>&1); echo $?; }
tree >$FR/tree.before
rc="$(run_check)"
chk "I4a gate lines are PASS" 'grep -q "PASS.*CachyOS" $FR/check.out && grep -q "PASS.*gamescope-session-cachyos" $FR/check.out && grep -q "PASS.*steamos/gamescope-session" $FR/check.out' "$(grep -i 'cachy\|steamos' $FR/check.out)"
chk "I4b facts unchanged: PASS, no drift WARN" 'grep -q "PASS.*gamescope-session unchanged since install" $FR/check.out && ! grep -q "WARN.*CachyOS changed" $FR/check.out' "$(grep -i 'facts\|changed\|unchanged' $FR/check.out)"
chk "I4c installed files equal the staged ones: no 'differs' WARN" '! grep -q "WARN.*differs from the staged" $FR/check.out' "$(grep WARN $FR/check.out)"
tree >$FR/tree.after
chk "I4d check.sh changed nothing under the fake root" 'cmp -s $FR/tree.before $FR/tree.after' "$(diff $FR/tree.before $FR/tree.after | head -5)"
files_only() { (cd $FR && EXTRA_ENV="GM_UID=$GM_TUID PATH=$GM_WORK/pk:$STUBS:$ALLOW ${XENV:-}" renv bash $SRC/check.sh --files-only >$FR/filesonly.out 2>&1); echo $?; }
rc="$(XENV= files_only)"
chk "I4d2 --files-only: everything installed matches (sound script, its .desktop and the facts file included)" '[ "$rc" = 0 ] && grep -q "match the staged" $FR/filesonly.out' "rc=$rc $(cat $FR/filesonly.out)"
echo "# edit" >>$FR/home/$GM_USER/.local/bin/game-mode-sound
rc="$(XENV= files_only)"
chk "I4d3 --files-only: an edited game-mode-sound is a difference" '[ "$rc" = 1 ] && grep -q "files differ.*game-mode-sound" $FR/filesonly.out' "rc=$rc $(cat $FR/filesonly.out)"
cp $SRC/files/game-mode-sound $FR/home/$GM_USER/.local/bin/game-mode-sound
rc="$(XENV="GM_PKGVER=9.9-1" files_only)"
chk "I4d4 --files-only: facts file not what install would write now: a difference" '[ "$rc" = 1 ] && grep -q "files differ.*gamescope-session.facts" $FR/filesonly.out' "rc=$rc $(cat $FR/filesonly.out)"
chmod 000 $FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules
rc="$(XENV= files_only)"
chk "I4d5a --files-only: rule unreadable, recorded hash matches: exit 0" '[ "$rc" = 0 ] && grep -q "match the staged" $FR/filesonly.out' "rc=$rc $(cat $FR/filesonly.out)"
cp $LIB/polkit-rule.sha256 $FR/kept-sha; echo 0000 >$LIB/polkit-rule.sha256
rc="$(XENV= files_only)"
chk "I4d5b --files-only: rule unreadable, recorded hash differs: exit 1, files differ" '[ "$rc" = 1 ] && grep -q "files differ.*50-game-mode-keep-apps.rules" $FR/filesonly.out' "rc=$rc $(cat $FR/filesonly.out)"
rm -f $LIB/polkit-rule.sha256
rc="$(XENV= files_only)"
chk "I4d5 --files-only: a file it cannot read is not checkable: exit 1, never 'match'" '[ "$rc" = 1 ] && grep -q "not checkable.*50-game-mode-keep-apps.rules" $FR/filesonly.out && ! grep -q "match the staged" $FR/filesonly.out' "rc=$rc $(cat $FR/filesonly.out)"
chmod 644 $FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules; mv $FR/kept-sha $LIB/polkit-rule.sha256
XENV="GM_PKGVER=9.9-1" run_check >/dev/null
chk "I4e package version drift: WARN naming both versions (not a FAIL)" 'grep -q "WARN.*CachyOS changed gamescope-session.*9.9-1" $FR/check.out && ! grep -q "^FAIL.*gamescope" $FR/check.out' "$(grep -i 'WARN' $FR/check.out)"
echo "# CachyOS moved things" >>$FR/usr/lib/steamos/gamescope-session
XENV= run_check >/dev/null
chk "I4f session script hash drift: WARN 'script hash changed'" 'grep -q "WARN.*CachyOS changed gamescope-session.*changed" $FR/check.out' "$(grep -i 'WARN' $FR/check.out)"
printf '#!/bin/bash\n# fixture gamescope-session\n' >$FR/usr/lib/steamos/gamescope-session
echo "# local edit" >>$LIB/launcher
XENV= run_check >/dev/null
chk "I4g edited installed launcher: WARN differs from the staged" 'grep -q "WARN.*launcher.*differs from the staged" $FR/check.out' "$(grep -i 'WARN' $FR/check.out)"
cp $SRC/files/lib/launcher $LIB/launcher
touch $ST/keeper_missing $ST/inactive/game-mode-combo.service $ST/inactive/game-mode-watch.service
mkdir -p $ST/sess/4; printf 'tty\n' >$ST/sess/4/Type; echo user >$ST/sess/4/Class; echo no >$ST/sess/4/Remote; echo active >$ST/sess/4/State; echo tty4 >$ST/sess/4/TTY; echo $GM_USER >$ST/sess/4/Name; echo $GM_TUID >$ST/sess/4/User; echo 4 >$ST/sess/4/VTNr; echo "4 $GM_TUID $GM_USER seat0 tty4" >>$ST/sessions
mkdir -p $FR/run/user/$GM_TUID; touch $FR/run/user/$GM_TUID/game-mode-switch
rc="$(XENV= run_check)"
chk "I4h keeper unit missing: WARN" 'grep -q "WARN.*gnome-session-restart-dbus" $FR/check.out' "$(grep -i 'WARN' $FR/check.out)"
chk "I4i combo service not active: WARN" 'grep -q "WARN.*game-mode-combo" $FR/check.out' "$(grep -i 'WARN' $FR/check.out)"
chk "I4j text login on tty4: WARN" 'grep -q "WARN.*text login is open on tty4" $FR/check.out' "$(grep -i 'WARN' $FR/check.out)"
chk "I4k leftover flag while game mode is not running: WARN" 'grep -q "WARN.*game-mode-switch" $FR/check.out' "$(grep -i 'WARN' $FR/check.out)"
chk "I4l game-mode-watch helper: WARN only when running (inactive: none)" '! grep -q "WARN.*game-mode-watch" $FR/check.out' "$(grep -i 'watch' $FR/check.out)"
rm -f $ST/inactive/game-mode-watch.service; touch $FR/run/user/$GM_TUID/game-mode-switch
rc="$(XENV= run_check)"
chk "I4m game-mode-watch running: WARN" 'grep -q "WARN.*game-mode-watch" $FR/check.out' "$(grep -i 'WARN\|watch' $FR/check.out)"
chk "I4n only WARNs: still exits 0 and ends 'All checks passed'" '[ "$rc" = 0 ] && grep -q "All checks passed" $FR/check.out' "rc=$rc $(tail -3 $FR/check.out)"
rm -f $FR/run/user/$GM_TUID/game-mode-switch; echo active >$ST/unit_state
rc="$(XENV= run_check)"
chk "I4o flag with game mode active: no flag WARN" '! grep -q "WARN.*game-mode-switch" $FR/check.out' "$(grep -i 'WARN' $FR/check.out)"
touch $ST/pacman_missing
rc="$(XENV= run_check)"
chk "I4p pacman package missing: FAIL and exit 1" '[ "$rc" = 1 ] && grep -q "FAIL.*gamescope-session-cachyos" $FR/check.out' "rc=$rc $(grep -i 'FAIL' $FR/check.out | head -3)"
tree >$FR/tree.after
chk "I4q no run of check.sh changed anything" 'diff <(grep -v "^F ./run/user/$GM_TUID/game-mode-switch\|usr/lib/steamos/gamescope-session\|$LIBR/launcher\|^D ./run/user/$GM_TUID/\$\|home/$GM_USER/.local" $FR/tree.before) <(grep -v "^F ./run/user/$GM_TUID/game-mode-switch\|usr/lib/steamos/gamescope-session\|$LIBR/launcher\|^D ./run/user/$GM_TUID/\$\|home/$GM_USER/.local" $FR/tree.after) >/dev/null' "$(diff $FR/tree.before $FR/tree.after | head -6)"
chk "I4r check.sh ran no mutating stub call" '! grep -qE "activate|terminate|swapon|swapoff|chvt|freezer (freeze|thaw)|systemctl (start|stop|freeze|thaw)" <(sed -n "/^check/,\$p" $LOG)' "$(grep -E 'activate|terminate|swapon|swapoff|chvt|systemctl (start|stop)' $LOG | tail -4)"

# ---- I5 --check-only: no root, no writes, same gate as the install ---------
chk_only() { (cd $FR && EXTRA_ENV="${XENV:-}" renv bash $RAW/install.sh --check-only "$@" >$FR/checkonly.out 2>&1); echo $?; }
setup i5a; mkold_button; tree >$FR/tree.before; : >$LOG
rc="$(chk_only)"
chk "I5a --check-only on CachyOS: prints ok, exit 0" '[ "$rc" = 0 ] && [ "$(cat $FR/checkonly.out)" = ok ]' "rc=$rc $(cat $FR/checkonly.out)"
rc="$(chk_only --user $GM_USER)"
chk "I5b --check-only --user NAME: still ok, exit 0" '[ "$rc" = 0 ] && [ "$(cat $FR/checkonly.out)" = ok ]' "rc=$rc $(cat $FR/checkonly.out)"
tree >$FR/tree.after
chk "I5c --check-only changed nothing and ran no mutating call" 'cmp -s $FR/tree.before $FR/tree.after && ! grep -qE "btrfs|swapon|mkswap|daemon-reload|systemctl .*(enable|start)" $LOG' "$(diff $FR/tree.before $FR/tree.after | head -5)"
printf 'NAME=Arch\nID=arch\n' >$FR/etc/os-release
rc="$(chk_only)"
chk "I5d --check-only on another distro: reason printed, exit 3" '[ "$rc" = 3 ] && grep -q "not .cachyos." $FR/checkonly.out' "rc=$rc $(cat $FR/checkonly.out)"

# ---- I6 round trip: install then undo leaves the machine exactly as it was ---
# snap: every path under the fake root with kind, mode, owner:group, mtime (files)
# and a hash. Not listed: the harness's own files, and /var/lib/game-mode-keep-apps,
# which undo keeps ON PURPOSE (the backups, the install log and the recorded user).
snap() { (cd $FR && find . -path ./st -prune -o -path ./var/lib/game-mode-keep-apps -prune -o -name calls.log\* -prune -o -name '*.out' -prune -o -name 'snap*' -prune -o -name 'tree.*' -prune -o -print | sort | while read -r p; do
    m="$(/usr/bin/stat -c '%a %U:%G' "$p")"
    if [ -L "$p" ]; then echo "L $p -> $(readlink "$p") $m"; elif [ -d "$p" ]; then echo "D $p $m"; else echo "F $p $m $(/usr/bin/stat -c %Y "$p") $(sha256sum <"$p" | cut -c1-16)"; fi; done); }
# The files install.sh would overwrite, each with its own content, mode and age.
precreate() { # content-tag
  local f
  mkold_button
  mkdir -p $FR/$LIBR/bin $FR/home/$GM_USER/.local/share/applications $FR/etc/polkit-1/old
  for f in launcher root-hook freezer bin/steamos-session-select gamescope-session.facts; do printf '#!/bin/bash\n# the user own %s\n' "$f" >$FR/$LIBR/$f; chmod 640 $FR/$LIBR/$f; done
  printf 'old unit\n' >$FR/etc/systemd/system/game-mode-keep-apps.service; chmod 600 $FR/etc/systemd/system/game-mode-keep-apps.service
  printf 'old target\n' >$FR/etc/polkit-1/old/target; ln -s $FR/etc/polkit-1/old/target $FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules
  printf '#!/bin/bash\n# my own sound script\n' >$FR/home/$GM_USER/.local/bin/game-mode-sound; chmod 700 $FR/home/$GM_USER/.local/bin/game-mode-sound
  printf '[Desktop Entry]\nName=mine\n' >$FR/home/$GM_USER/.local/share/applications/game-mode-sound.desktop; chmod 600 $FR/home/$GM_USER/.local/share/applications/game-mode-sound.desktop
  find $FR/$LIBR $FR/etc/systemd/system $FR/home/$GM_USER/.local -type f -exec touch -d '2020-01-02 03:04:05' {} +
  touch -d '2020-01-02 03:04:05' -h $FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules
}
round() { # name  precreate?  "undo-env"  installs  [expected-undo-text]
  setup "$1"; [ "$2" = 1 ] && precreate || mkold_button
  snap >$FR/snap.before
  local i; for i in $(seq 1 $4); do run_install $i; chk "$1: install #$i exit 0" '[ -z "$(grep ERROR $FR/install'$i'.out)" ]' "$(tail -3 $FR/install$i.out)"; done
  snap >$FR/snap.mid
  chk "$1: the install changed the machine (so the check below means something)" '! cmp -s $FR/snap.before $FR/snap.mid'
  XENV="$3" run_undo; local rc=$?
  chk "$1: undo exit 0" '[ $rc = 0 ]' "$(tail -4 $FR/undo.out)"
  snap >$FR/snap.after
  chk "$1: every path, mode, owner, age and hash back as before" 'cmp -s $FR/snap.before $FR/snap.after' "$(diff $FR/snap.before $FR/snap.after | head -6)"
  chk "$1: no leftover directory the add-on made" '! diff $FR/snap.before $FR/snap.after | grep -q "^> D"' "$(diff $FR/snap.before $FR/snap.after | head -4)"
  [ -z "${5:-}" ] || chk "$1: undo says: $5" 'grep -q -- "$5" $FR/undo.out' "$(tail -6 $FR/undo.out)"
}
round i6a 1 "" 1
chk "i6a: the user own switch-to-gamescope is the one that came back" 'grep -q "gnome-session-quit" $FR/home/$GM_USER/.local/bin/switch-to-gamescope'
chk "i6a: the old polkit symlink came back as a symlink" '[ -L $FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules ]'
round i6b 1 "" 2
round i6c 0 "" 1
round i6d 1 "SUDO_USER=root" 1
chk "i6d: SUDO_USER=root: the recorded user is the one used, never root" 'grep -q "runuser -u $GM_USER " $LOG && ! grep -q "runuser -u root" $LOG'
round i6e 1 "SUDO_USER= PKEXEC_UID=$GM_TUID" 1
chk "i6e: no sudo user: the PKEXEC_UID user is used" 'grep -q "^undo runuser -u $GM_USER " $LOG'
round i6f 1 "SUDO_USER=root PKEXEC_UID=0" 1
chk "i6f: root as sudo user and pkexec: falls to the recorded user" 'grep -q "runuser -u $GM_USER " $LOG && ! grep -q "runuser -u root" $LOG'
round i6g 1 "GM_USER=ghost" 1 "no desktop user"
chk "i6g: user deleted: no user-unit call at all" '! grep -q "^undo runuser" $LOG'
round i6h 1 "SUDO_USER= GM_USER=ghost" 1 "no desktop user"
setup i6i; mkold_button; run_install 1
printf 'root\n' >$FR/var/lib/game-mode-keep-apps/user
snap >$FR/snap.before; XENV="SUDO_USER=" run_undo; rc=$?
chk "i6i: nothing names a user (recorded user is root): undo still exits 0 and restores" '[ $rc = 0 ] && grep -q "no desktop user" $FR/undo.out && grep -q gnome-session-quit $FR/home/$GM_USER/.local/bin/switch-to-gamescope && [ ! -e $FR/$LIBR/launcher ]' "rc=$rc $(tail -4 $FR/undo.out)"
setup i6j; mkold_button; run_install 1
XENV="SUDO_USER=$GM_USER" run_undo >/dev/null; XENV="SUDO_USER=$GM_USER" run_undo; rc=$?
chk "i6j: a second undo does nothing and exits 0" '[ $rc = 0 ] && grep -q "Nothing to undo" $FR/undo.out'
# the swapfile, its subvolume and everything else install makes are in the first
# install's log and gone after undo
setup i6k; mkold_button; run_install 1
chk "i6k: install made the swap subvolume, the swapfile and the user record" 'grep -q "btrfs subvolume create" $LOG && grep -q "mkswapfile" $LOG && [ -f $FR/var/lib/game-mode-keep-apps/user ]'
chk "i6k: ...and no fstab was created" '[ ! -e $FR/etc/fstab ]'

# ---- I7 a restore that fails: nothing is removed, the manifest stays, a retry fixes it
VARR=var/lib/game-mode-keep-apps
failcp() { mkdir -p $ST/failcp; printf '#!/bin/bash\ncase "${@: -1}" in */switch-to-gamescope.gmka-restore) echo "cp: simulated failure" >&2; exit 1;; esac\nexec /usr/bin/cp "$@"\n' >$ST/failcp/cp; chmod +x $ST/failcp/cp; }
not_done() { # name : the state every failed undo must leave
  chk "$1: exit 1, says UNDO NOT COMPLETE" '[ $rc = 1 ] && grep -q "UNDO NOT COMPLETE" $FR/undo.out' "rc=$rc $(tail -5 $FR/undo.out)"
  chk "$1: manifest kept, not renamed" '[ -f $FR/$VARR/manifest ] && ! ls $FR/$VARR/manifest.undone-* >/dev/null 2>&1'
  chk "$1: .logout kept (the fallback of the failed path)" '[ -f $FR/home/$GM_USER/.local/bin/switch-to-gamescope.logout ]'
  chk "$1: switch-to-gamescope is never missing and no half-copy is left" '[ -f $FR/home/$GM_USER/.local/bin/switch-to-gamescope ] && ! find $FR -name "*.gmka-restore" | grep -q .'
  chk "$1: nothing was removed (the unit is still there)" '[ -f $FR/etc/systemd/system/game-mode-keep-apps.service ]'
}
setup i7a; precreate; failcp; snap >$FR/snap.before; run_install 1
XENV="PATH=$ST/failcp:$STUBS:$ALLOW" run_undo; rc=$?
not_done i7a
chk "i7a: the other originals were restored, the failed one named" 'grep -q "FAILED: could not restore .*switch-to-gamescope" $FR/undo.out && grep -q "own sound script\|my own sound" $FR/home/$GM_USER/.local/bin/game-mode-sound'
run_undo; rc=$?
chk "i7a: retry with cp fixed: exit 0" '[ $rc = 0 ]' "$(tail -4 $FR/undo.out)"
snap >$FR/snap.after
chk "i7a: retry restored everything: snapshot identical" 'cmp -s $FR/snap.before $FR/snap.after' "$(diff $FR/snap.before $FR/snap.after | head -6)"

setup i7b; precreate; snap >$FR/snap.before; run_install 1
bk="$(find $FR/$VARR -path '*backup-*' -name switch-to-gamescope | head -1)"
mv "$bk" $FR/kept-backup
run_undo; rc=$?
not_done i7b
chk "i7b: the missing backup is named" 'grep -q "backup .* is missing" $FR/undo.out'
mv $FR/kept-backup "$bk"
run_undo; rc=$?
chk "i7b: retry with the backup back: exit 0" '[ $rc = 0 ]' "$(tail -4 $FR/undo.out)"
snap >$FR/snap.after
chk "i7b: retry restored everything: snapshot identical" 'cmp -s $FR/snap.before $FR/snap.after' "$(diff $FR/snap.before $FR/snap.after | head -6)"

setup i7c; mkold_button; snap >$FR/snap.before; run_install 1
mv $FR/$VARR/manifest $FR/kept-manifest
run_undo; rc=$?
chk "i7c: manifest missing, launcher installed: exit 1 with the reason" '[ $rc = 1 ] && grep -q "manifest is missing" $FR/undo.out && [ -f $FR/$LIBR/launcher ]' "rc=$rc $(tail -3 $FR/undo.out)"
mv $FR/kept-manifest $FR/$VARR/manifest
run_undo; rc=$?
snap >$FR/snap.after
chk "i7c: manifest back: undo exit 0, snapshot identical" '[ $rc = 0 ] && cmp -s $FR/snap.before $FR/snap.after' "rc=$rc $(diff $FR/snap.before $FR/snap.after | head -6)"

# undo refuses while game mode runs: nothing is changed, nothing stopped
setup i7d; mkold_button; run_install 1; echo active >$ST/unit_state; : >$LOG
run_undo; rc=$?
chk "i7d: game mode running: undo exits 1 and says to end it first" '[ $rc = 1 ] && grep -q "game mode is running; end it first" $FR/undo.out' "rc=$rc $(tail -3 $FR/undo.out)"
chk "i7d: ...changed nothing (manifest, launcher, unit; no stop call)" '[ -f $FR/$VARR/manifest ] && [ -f $FR/$LIBR/launcher ] && [ -f $FR/etc/systemd/system/game-mode-keep-apps.service ] && ! grep -q "systemctl stop" $LOG' "$(head -5 $LOG)"
echo inactive >$ST/unit_state
run_undo; rc=$?
chk "i7d: game mode ended: undo exit 0" '[ $rc = 0 ]' "$(tail -4 $FR/undo.out)"

# a subvolume that cannot be deleted does not stop undo half way
setup i7e; mkold_button; run_install 1; touch $ST/btrfs_delete_fail
run_undo; rc=$?
chk "i7e: btrfs delete fails: undo still exits 0, warns with the manual command" '[ $rc = 0 ] && grep -q "sudo btrfs subvolume delete" $FR/undo.out' "rc=$rc $(tail -5 $FR/undo.out)"
chk "i7e: ...everything else was removed and the manifest renamed" '[ ! -e $FR/$LIBR/launcher ] && [ ! -e $FR/etc/systemd/system/game-mode-keep-apps.service ] && [ ! -e $FR/$VARR/manifest ] && ls $FR/$VARR/manifest.undone-* >/dev/null 2>&1'

# a swapfile that cannot be turned off keeps the manifest, so a second undo can finish
setup i7f; mkold_button; run_install 1; echo "$FR/swap/game-mode.swapfile file 1 0 200" >>$FR/proc/swaps; touch $ST/swapoff_fail
run_undo; rc=$?
chk "i7f: swapoff fails: exit 1, UNDO NOT COMPLETE with the manual command" '[ $rc = 1 ] && grep -q "UNDO NOT COMPLETE" $FR/undo.out && grep -q "sudo swapoff" $FR/undo.out' "rc=$rc $(tail -6 $FR/undo.out)"
chk "i7f: manifest kept, not renamed; swapfile kept" '[ -f $FR/$VARR/manifest ] && ! ls $FR/$VARR/manifest.undone-* >/dev/null 2>&1 && [ -f $FR/swap/game-mode.swapfile ]'
rm -f $ST/swapoff_fail
run_undo; rc=$?
chk "i7f: swapoff works again: second undo exit 0, manifest renamed, swapfile gone" '[ $rc = 0 ] && [ ! -e $FR/$VARR/manifest ] && [ ! -e $FR/swap/game-mode.swapfile ]' "rc=$rc $(tail -5 $FR/undo.out)"

echo "root-install: $P passed, $F failed"
[ "$F" = 0 ]
