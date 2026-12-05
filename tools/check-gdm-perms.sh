#!/usr/bin/env bash
# Guards the GDM login files against going back to world-writable. They are
# owned by the desktop user (who syncs them without sudo) and mode 644, and the
# boot-time layout unit runs as that user, not nobody. Also guards the login
# screen's settings sync against KI-50.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail=0
bad() { echo "FAIL: $*"; fail=1; }

if grep -nE 'chmod[[:space:]]+(0?666|a\+w|o\+w)|0666' "$REPO/lib/steps-gdm.sh" "$REPO"/bin/* >&2; then
    bad "world-writable mode in lib/steps-gdm.sh or bin/"
fi
unit="$REPO/systemd/aura-glass-gdm-layout.service"
grep -q '^User=@AURA_USER@$' "$unit" || bad "unit lacks User=@AURA_USER@ placeholder"
! grep -q '^User=nobody' "$unit" || bad "unit still runs as nobody"

# Run the real unit-install step with sudo recorded instead of executed.
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
out="$(
    REPO_ROOT="$REPO" DRY_RUN=0
    info() { :; }; ok() { :; }; warn() { :; }
    # shellcheck source=/dev/null
    source "$REPO/lib/steps-gdm.sh"
    sudo() {
        if [ "$1" = install ]; then
            local a src="" dst=""
            for a in "$@"; do case "$a" in -*) ;; install) ;; *) src="$dst"; dst="$a" ;; esac; done
            [ "$dst" = "$GDM_LAYOUT_UNIT" ] && cp "$src" "$work/unit"
        fi
        return 0
    }
    install_gdm_layout_unit
)" || bad "install_gdm_layout_unit failed: $out"
if [ -f "$work/unit" ]; then
    grep -qx "User=$(id -un)" "$work/unit" || bad "installed unit lacks User=$(id -un)"
    ! grep -q '@AURA_USER@' "$work/unit" || bad "placeholder left in installed unit"
else
    bad "unit-install step did not install the unit"
fi

# KI-50: "dconf update" makes a running GNOME Shell restart every extension, so the
# login screen's database is compiled on its own.
if grep -nE '^[^#]*dconf update' "$REPO"/lib/*.sh "$REPO"/bin/* "$REPO"/*.sh >&2; then
    bad "dconf update in lib/, bin/ or an entry point (use compile_gdm_dconf)"
fi
# And the look is synced before the unit restarts, or both copy the packs at once.
order="$(
    REPO_ROOT="$work" CONF_DIR="$work/conf" DRY_RUN=0
    mkdir -p "$CONF_DIR"; : > "$CONF_DIR/gdm-installed"; : > "$CONF_DIR/gdm-look"
    # shellcheck source=/dev/null
    source "$REPO/lib/steps-gdm.sh"
    warn() { :; }; run() { echo once; }
    gdm_look_matches_memo() { return 1; }
    sync_gdm_look() { echo look; }
    install_gdm_sync_unit() { echo unit; }
    sync_gdm_look_if_installed | tr '\n' ' '
)"
# --once sends its output to /dev/null, so it is not in the list.
[ "$order" = "look unit " ] || bad "login screen look is not synced before the unit restarts: $order"

# KI-30: a replaced login theme is rebuilt with root and its checksum recorded
# again; a shell outside 48-51, no sassc or a failed build leaves it to the warning.
# A build that writes no Aura Glass theme (build 2) keeps the old memo, so the
# warning stays, and is not retried on the file it wrote.
rebuild_case() { # major has-sassc build(0 fail, 1 ok, 2 no theme) -> "rc root-calls memo-matches memo-kept"
    local t_major="$1" t_sassc="$2" t_build="$3"
    (
        REPO_ROOT="$REPO" CONF_DIR="$work/rb/conf" SRC_CACHE="$work/rb/src" DRY_RUN=0 XDG_CACHE_HOME="$work/rb/cache"
        rm -rf "$work/rb"; mkdir -p "$CONF_DIR"
        echo dynamic > "$CONF_DIR/gdm-installed"
        export AURA_GDM_TARGET="$work/rb/wall.png"; echo png > "$AURA_GDM_TARGET"
        # shellcheck source=/dev/null
        source "$REPO/lib/steps-gdm.sh"
        GDM_GRESOURCE_CANDIDATES=("$work/rb/gr")
        echo old > "$work/rb/gr"; sha256sum "$work/rb/gr" > "$CONF_DIR/gdm-gresource"
        echo stock > "$work/rb/gr"
        info() { :; }; ok() { :; }; warn() { :; }
        remembering() { true; }
        gnome_major() { echo "$t_major"; }
        have() { [ "$1" != sassc ] || [ "$t_sassc" = 1 ]; }
        clone_pinned() { mkdir -p "$3"; }
        patch_gdm_theme_src() { :; }
        : > "$work/rb/calls"
        gdm_run_privileged() {
            echo x >> "$work/rb/calls"
            [ "$1" = compile_gdm_theme_root ] && [ "$t_build" != 0 ] || return 1
            if [ "$t_build" = 1 ]; then
                echo "url(file:///usr/share/backgrounds/aura-gdm.png)" > "$work/rb/gr"
            else
                echo stock-rebuilt > "$work/rb/gr"
            fi
        }
        # Each call in its own process, as the sync runs it, so the lock is let go.
        rc=0; (rebuild_gdm_theme) >/dev/null 2>&1 || rc=$?
        [ "$t_build" != 2 ] || (rebuild_gdm_theme) >/dev/null 2>&1 || true
        calls="$(wc -l < "$work/rb/calls")"
        m=0; sha256sum -c --status "$CONF_DIR/gdm-gresource" 2>/dev/null && m=1
        k=0; [ -s "$CONF_DIR/gdm-gresource" ] && k=1
        echo "$rc $calls $m $k"
    )
}
r="$(rebuild_case 51 1 1)"; [ "$r" = "0 1 1 1" ] || bad "replaced login theme not rebuilt on GNOME 51: $r"
r="$(rebuild_case 52 1 1)"; [ "${r#* }" = "0 0 1" ] || bad "login theme rebuilt on an untested GNOME 52: $r"
r="$(rebuild_case 51 0 1)"; [ "${r#* }" = "0 0 1" ] || bad "login theme rebuilt without sassc: $r"
r="$(rebuild_case 51 1 0)"; [ "${r%% *}" != 0 ] || bad "failed login theme build reported as rebuilt: $r"
r="$(rebuild_case 51 1 2)"; [ "${r%% *}" != 0 ] && [ "${r#* }" = "1 0 1" ] || bad "build without the theme dropped the memo or was retried: $r"

[ "$fail" = 0 ] && echo "check-gdm-perms: ok"
exit "$fail"
