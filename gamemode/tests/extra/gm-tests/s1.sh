#!/bin/bash
# Scenario 1: install -> re-install (idempotent) -> undo restores originals byte-identical
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
setup s1; mkold_button
LIB=$FR/usr/local/lib/game-mode-keep-apps; BIN=$FR/home/$GM_USER/.local/bin
# Seed pre-existing destinations: a differing launcher (mode 644), a symlinked freezer, a polkit rule.
mkdir -p $LIB; echo "# someone elses launcher" >$LIB/launcher; chmod 644 $LIB/launcher
echo "# real old freezer target" >$FR/tmp/oldfreezer; ln -s $FR/tmp/oldfreezer $LIB/freezer
echo "// old rule" >$FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules; chmod 600 $FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules
snap() { (cd $FR && find usr etc home swap tmp/oldfreezer \( -type f -o -type l \) -print | sort | while read -r p; do
   if [ -L "$p" ]; then echo "L $p -> $(readlink "$p")"; else echo "F $p $(/usr/bin/stat -c %a "$p") $(sha256sum <"$p" | cut -c1-16)"; fi; done); }
snap >$FR/snap.before
echo "== seeded $(wc -l <$FR/snap.before) files"
run_install() { phase "install$1"; (cd $FR && EXTRA_ENV="TMPDIR=$FR/tmp SUDO_USER=$GM_USER" renv bash $RAW/install.sh >$FR/install$1.out 2>&1); echo "install#$1 exit=$?"; }
run_install 1
VAR=$FR/var/lib/game-mode-keep-apps
echo "manifest lines: $(wc -l <$VAR/manifest); backup dirs: $(ls -d $VAR/backup-* | wc -l)"
cut -f1 $VAR/manifest | sed "s|$FR||" | sort | uniq -d | sed 's/^/DUPLICATE manifest path: /'
cp $VAR/manifest $FR/manifest.1
echo "-- installed == source?"
for f in launcher root-hook freezer bin/steamos-session-select; do cmp $SRC/files/lib/$f $LIB/$f && echo "same $f"; done
cmp $SRC/files/switch-to-gamescope $BIN/switch-to-gamescope && echo "same switch-to-gamescope"
cmp $SRC/files/game-mode-keep-apps.service $FR/etc/systemd/system/game-mode-keep-apps.service && echo "same unit"
cmp $SRC/files/50-game-mode-keep-apps.rules $FR/etc/polkit-1/rules.d/50-game-mode-keep-apps.rules && echo "same rules"
echo "-- .logout equals the original old script?"; printf '#!/bin/bash\n# OLD logout switch (original)\ngnome-session-quit --no-prompt\n' | cmp - $BIN/switch-to-gamescope.logout && echo "yes (.logout identical to original)"
ls -l $BIN | sed "s|$FR||" | tail -3
sleep 1.2
run_install 2
echo "manifest lines: $(wc -l <$VAR/manifest); backup dirs: $(ls -d $VAR/backup-* | wc -l); manifest unchanged: $(cmp -s $VAR/manifest $FR/manifest.1 && echo yes || echo NO)"
cmp $BIN/switch-to-gamescope.logout <(printf '#!/bin/bash\n# OLD logout switch (original)\ngnome-session-quit --no-prompt\n') && echo ".logout still the original after re-install"
echo "-- install#2 output (tail)"; grep -E 'backed up|already|note' $FR/install2.out | sed "s|$FR||" | head
echo "-- swap ops in call log:"; calls 'btrfs|swapon|swapoff' | head
echo "== undo"
phase undo; (cd $FR && EXTRA_ENV="SUDO_USER=$GM_USER" renv bash $RAW/undo.sh >$FR/undo.out 2>&1); echo "undo exit=$?"; head -30 $FR/undo.out | sed "s|$FR||"
snap >$FR/snap.after
diff $FR/snap.before $FR/snap.after && echo "SNAPSHOT IDENTICAL (files, modes, hashes, symlink targets)"
echo "leftover dirs:"; (cd $FR && find usr etc/systemd etc/polkit-1 swap home -type d -empty 2>/dev/null | head); ls $FR/swap 2>&1 | head -2
echo "-- undo again:"; (cd $FR && renv bash $RAW/undo.sh 2>&1 | head -3)
echo "-- calls:"; calls | sed "s|$FR||g" | head -30
