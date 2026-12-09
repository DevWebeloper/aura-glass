# Shared harness. Source from scenario scripts. Everything lives under $H.
# H is this file's own directory and PROD is the product tree three levels up
# (tests/extra/gm-tests -> the add-on's root), so the tests follow wherever the
# add-on is copied. The product is what setup() copies; the generated fake roots
# ($FR) and rewritten copies ($SRC) go to $GM_WORK, never into the product.
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The desktop user of the fake machine. Deliberately NOT a name or uid the add-on
# could have in a source file: install.sh must derive both (--user / SUDO_USER, id,
# getent; see stubs/id and stubs/getent) and template them into the installed files.
export GM_USER="${GM_USER:-gmuser}" GM_TUID="${GM_TUID:-2345}"
PROD="${GM_PROD:-$(cd "$H/../../.." && pwd)}"
GM_WORK="${GM_WORK:-${TMPDIR:-/tmp}/gm-tests-work-$(id -u)}"
STUBS=$H/stubs; ALLOW=$H/allow

# setup NAME : fresh fake root $FR and two rewritten copies of the product tree:
#   $RAW  as shipped, @USER@ @UID@ @HOME@ still in it: install.sh and undo.sh run from here
#   $SRC  the same with those filled in for the fake user: what the scripts under test
#         run from, and what an installed file has to equal
setup() {
  NAME=$1; FR=$GM_WORK/fr/$NAME; RAW=$GM_WORK/raw/$NAME; SRC=$GM_WORK/src/$NAME; ST=$FR/st; LOG=$FR/calls.log
  /usr/bin/rm -rf -- "$GM_WORK/fr/$NAME" "$GM_WORK/raw/$NAME" "$GM_WORK/src/$NAME"
  mkdir -p "$FR"/{etc/systemd/system,etc/polkit-1/rules.d,usr/local/lib,usr/lib/steamos,var/lib,run/user/$GM_TUID,proc,sys/class/drm,home/$GM_USER/.local/bin,tmp,swap,usr/lib/systemd} \
           "$ST"/{sess,fz,mem,proc,inactive,freeze_fail} "$RAW" "$SRC"
  rmdir "$FR/swap"                      # install creates it
  # the product without the tests, the docs and the editors' backup copies
  tar -C "$PROD" --exclude=./tests --exclude=./docs --exclude='*.bak*' -cf - . | tar -C "$RAW" -xf -
  # the CachyOS facts install.sh gates on (a fixture; see stubs/pacman)
  printf 'NAME="CachyOS Linux"\nID=cachyos\nID_LIKE=arch\n' >"$FR/etc/os-release"
  printf '#!/bin/bash\n# fixture gamescope-session\n' >"$FR/usr/lib/steamos/gamescope-session"
  rewrite_all
  tar -C "$RAW" -cf - . | tar -C "$SRC" -xf -
  fill_user
  printf 'Filename Type Size Used Priority\n/dev/zram0 partition 1000 0 100\n' >"$FR/proc/swaps"
  : >"$LOG"; : >"$LOG.q"; echo setup >"$ST/phase"
  export_env_vars
}
# fill_user : what install.sh's render() does, written separately, over $SRC
fill_user() {
  local f
  for f in $(find "$SRC/files" -type f); do
    sed -i -e "s|@USER@|$GM_USER|g" -e "s|@UID@|$GM_TUID|g" -e "s|@HOME@|$FR/home/$GM_USER|g" "$f"
  done
}
rewrite_all() {
  local f
  for f in $(find "$RAW" -type f ! -name README.md); do
    sed -i \
     -e "s|/usr/local/lib/game-mode-keep-apps|$FR/usr/local/lib/game-mode-keep-apps|g" \
     -e "s|/var/lib/game-mode-keep-apps|$FR/var/lib/game-mode-keep-apps|g" \
     -e "s|/run/game-mode-keep-apps|$FR/run/game-mode-keep-apps|g" \
     -e "s|/run/user/|$FR/run/user/|g" \
     -e "s|/etc/|$FR/etc/|g" \
     -e "s|/usr/lib/os-release|$FR/usr/lib/os-release|g" \
     -e "s|/usr/lib/steamos/|$FR/usr/lib/steamos/|g" \
     -e "s|/proc/swaps|$FR/proc/swaps|g" \
     -e "s|/swap\\b|$FR/swap|g" \
     -e "s|/sys/|$FR/sys/|g" \
     -e "s|/usr/lib/systemd/|$FR/usr/lib/systemd/|g" \
     -e "s|mktemp /tmp/|mktemp $FR/tmp/|g" \
     "$f"
  done
}
export_env_vars() { :; }
# renv CMD... : run with a scrubbed env, fail-closed PATH (stubs first, tiny allow-list after)
renv() {
  env -i HOME="$FR/home/$GM_USER" TMPDIR="$FR/tmp" XDG_RUNTIME_DIR="$FR/run/user/$GM_TUID" \
     PATH="$STUBS:$ALLOW" GM_ST="$ST" GM_LOG="$LOG" GM_FR="$FR" GM_USER="$GM_USER" GM_TUID="$GM_TUID" LANG=C \
     ${EXTRA_ENV:-} "$@"
}
phase() { echo "$1" >"$ST/phase"; }
# calls [regex] : mutating stub calls, in order
calls() { if [ -n "${1:-}" ]; then grep -E "$1" "$LOG"; else cat "$LOG"; fi; }
mkold_button() {
  cat >"$FR/home/$GM_USER/.local/bin/switch-to-gamescope" <<'X'
#!/bin/bash
# OLD logout switch (original)
gnome-session-quit --no-prompt
X
  chmod 755 "$FR/home/$GM_USER/.local/bin/switch-to-gamescope"
}
mk_gnome_session() {  # id
  local d=$ST/sess/$1; mkdir -p "$d"
  echo wayland >"$d/Type"; echo gdm-face >"$d/Service"; echo user >"$d/Class"; echo no >"$d/Remote"; echo active >"$d/State"
  echo yes >"$d/Active"; echo $GM_USER >"$d/Name"; echo tty2 >"$d/TTY"; echo 2 >"$d/VTNr"; echo "session-$1.scope" >"$d/Scope"; echo $GM_TUID >"$d/User"
  echo "$1" >"$ST/display"; echo "$1" >"$ST/active_session"
  echo "$1 $GM_TUID $GM_USER seat0 tty2" >>"$ST/sessions"
}
mk_game_session() {  # id
  local d=$ST/sess/$1; mkdir -p "$d"
  echo tty >"$d/Type"; echo login >"$d/Service"; echo user >"$d/Class"; echo no >"$d/Remote"; echo active >"$d/State"
  echo no >"$d/Active"; echo $GM_USER >"$d/Name"; echo tty3 >"$d/TTY"; echo 3 >"$d/VTNr"; echo "session-$1.scope" >"$d/Scope"; echo $GM_TUID >"$d/User"
  echo "$1 $GM_TUID $GM_USER seat0 tty3" >>"$ST/sessions"
}
result() { printf '%s %s\n' "$1" "$2"; }
