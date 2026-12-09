# shellcheck shell=bash
# aura-glass — the game mode add-on (gamemode/), installed on a yes.
#
# The add-on keeps GNOME and its apps alive, frozen, while gamescope runs on
# another tty, and a View + Menu combo on a controller switches between the two.
# It is CachyOS only and installs a launcher, a polkit rule, a swap file and a
# system unit outside the home folder, so it is never installed by default: it
# follows the user's answer (--game-mode-keep-apps / --no-game-mode-keep-apps,
# remembered as the `game-mode-keep-apps` memo), and a run that was never told
# either way leaves the machine as it found it.
#
# Never fatal. Every failure is a warning, as install_joydesk treats its own: the
# add-on is an extra, and the theme must still install on a machine that cannot
# take it or where root is out of reach. The return code says whether it got
# done: 0 for done (or nothing to do), 2 for deferred (a warning was printed and
# nothing was installed or removed). run_update_part reads the 2 and does not
# stamp the part as current, so an update that could not do it is tried again,
# and still carries on instead of failing.
#
# Sourced by install.sh and uninstall.sh.

# Where the root installer puts the launcher. steps-dconf.sh names it too, for
# the sound file's "is the add-on there" test; this is the same path.
: "${GAME_MODE_ADDON_LAUNCHER:=/usr/local/lib/game-mode-keep-apps/launcher}"
# The user copy of gamemode/. The root installer runs from here, so the root
# files, the combo unit and undo.sh all come from one place that survives the
# repository being moved or deleted.
GAME_MODE_USER_DIR="$HOME/.local/share/game-mode-keep-apps"
# The add-on's own logs, and the two notes this file leaves there for the next run.
GAME_MODE_STATE_DIR="$HOME/.local/state/game-mode-keep-apps"

# What was said about the add-on: 1 (yes), 0 (no), or nothing when it was never
# asked. Typed flag, then the memo. Nothing is the third answer on purpose, as
# for Joydesk: a run that was not told leaves an add-on someone installed by
# hand exactly as it is.
game_mode_keep_apps_choice() {
    local v="${WANT_GAME_MODE_KEEP_APPS-}"
    [ -n "$v" ] || v="$(cat "$CONF_DIR/game-mode-keep-apps" 2>/dev/null || true)"
    case "$v" in 1|0) printf '%s' "$v" ;; esac
}

# One hash of the repository's gamemode/ tree, tests/ left out because it is not
# installed. The stamp $CONF_DIR/game-mode-keep-apps-ref holds the one the last
# root install used, which is how a run knows the root part is out of date.
# LC_ALL=C so the file order, and with it the hash, does not depend on locale.
game_mode_tree_hash() {
    (
        cd "$REPO_ROOT/gamemode" || exit 1
        find . \( -path ./tests -o -name __pycache__ \) -prune -o -type f -print0 \
            | LC_ALL=C sort -z | xargs -0 -r sha256sum | sha256sum | cut -d' ' -f1
    )
}

# Whether the root part has to run: the launcher is missing, or what it was
# installed from is not what gamemode/ holds now. The stamp is only written when
# Aura Glass ran root itself, so a root install the user ran by hand (the command
# printed when no sudo or pkexec works) would leave it due for ever. The add-on's
# own --files-only compare settles that without root: when every installed file is
# the staged copy, the stamp is written and nothing is due. The compare runs from
# the repository's gamemode/ folder, which is what the user copy is refreshed
# from, so it is right before the refresh too and in a dry run.
game_mode_keep_apps_root_due() {
    local hash
    [ -e "$GAME_MODE_ADDON_LAUNCHER" ] || return 0
    hash="$(game_mode_tree_hash)" || return 0
    [ "$(cat "$CONF_DIR/game-mode-keep-apps-ref" 2>/dev/null || true)" != "$hash" ] || return 1
    bash "$REPO_ROOT/gamemode/check.sh" --files-only >/dev/null 2>&1 || return 0
    if remembering; then
        { mkdir -p "$CONF_DIR" && printf '%s\n' "$hash" > "$CONF_DIR/game-mode-keep-apps-ref"; } \
            || warn "game mode add-on: could not write its stamp, so the next run checks its files again"
    fi
    return 1
}

# The add-on's own gate, which needs no root and writes nothing: prints "ok" or
# the reason, and exits 0 when this machine can take the add-on and 3 when it
# cannot (not CachyOS, no gamescope session, a command missing, game mode running).
game_mode_check_only() {
    if [ ! -f "$REPO_ROOT/gamemode/install.sh" ]; then
        printf 'this copy of Aura Glass has no gamemode folder\n'
        return 3
    fi
    bash "$REPO_ROOT/gamemode/install.sh" --check-only
}

# Root, the way the login screen gets it (gdm_run_privileged), in the order that
# asks the least: a sudo that is already unlocked (the full install asks once at
# the start), then sudo on a terminal that can be asked, then the polkit
# prompt on a desktop with no terminal, which is where the settings window
# runs. The installer refuses root, so there is no "already root" branch.
# --with-user names the user to pkexec, whose environment has no SUDO_USER.
# Returns 1, with the command to run by hand, when none of them can.
game_mode_run_root() {   # SCRIPT [--with-user]
    local script="$1" args=()
    [ "${2:-}" != --with-user ] || args=(--user "$(id -un)")
    if [ "${DRY_RUN:-0}" = 1 ]; then
        run sudo bash "$script" "${args[@]}"
        return 0
    fi
    if sudo -n true 2>/dev/null; then
        sudo bash "$script"
    elif [ -t 0 ] && have sudo; then
        progress_wait "sudo password, for the game mode add-on"
        sudo bash "$script" || { progress_resume; return 1; }
        progress_resume
    elif have pkexec && [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]; then
        pkexec bash "$script" "${args[@]}"
    else
        warn "game mode add-on: no way to get root here — run it yourself: sudo bash $script"
        return 1
    fi
}

# Whether game mode is up right now (the add-on's system unit is running). The
# add-on's own install refuses then, and so must anything that stops the unit:
# stopping it ends Steam and the game with whatever was unsaved in it.
game_mode_running() {
    case "$(systemctl is-active game-mode-keep-apps.service 2>/dev/null)" in
        active|activating|deactivating) return 0 ;;
    esac
    return 1
}

_game_mode_remember() {   # 1|0
    remembering && [ -n "${GAME_MODE_KEEP_APPS_EXPLICIT:-}" ] || return 0
    { mkdir -p "$CONF_DIR" && printf '%s\n' "$1" > "$CONF_DIR/game-mode-keep-apps"; } \
        || warn "game mode add-on: could not remember the choice in $CONF_DIR"
    return 0
}

install_game_mode_keep_apps() {
    local reason hash unit_dir="$HOME/.config/systemd/user" combo_changed=0
    local owed="$GAME_MODE_STATE_DIR/combo-restart-owed"
    if ! reason="$(game_mode_check_only 2>&1)"; then
        warn "game mode add-on not installed: $reason"
        return 2
    fi
    _game_mode_remember 1
    info "installing the game mode add-on from $REPO_ROOT/gamemode"

    # Read before the copy below overwrites the user copy: a running controller
    # unit keeps the old combo.py (or unit text) in memory until it is restarted,
    # and enable --now does not restart a unit that is already active.
    cmp -s "$REPO_ROOT/gamemode/combo.py" "$GAME_MODE_USER_DIR/combo.py" || combo_changed=1
    cmp -s "$REPO_ROOT/gamemode/game-mode-combo.service" "$unit_dir/game-mode-combo.service" || combo_changed=1
    # A run that copies the new combo.py and is then deferred (root declined)
    # leaves the copy current, so the next run's comparison sees no change; the
    # note carries the restart over to the run that finishes.
    if [ "$combo_changed" = 1 ]; then
        run mkdir -p "$GAME_MODE_STATE_DIR" && run touch "$owed" || true
    fi

    # Files are overwritten and nothing is deleted: the sound file and any
    # other choice the add-on keeps are not under this folder, but the user copy
    # is the add-on's own and may hold things it wrote there.
    run mkdir -p "$GAME_MODE_USER_DIR" || { warn "game mode add-on: could not create $GAME_MODE_USER_DIR — skipped"; return 2; }
    if ! run bash -c 'set -o pipefail; cd "$1" && tar --exclude=./tests --exclude=__pycache__ -cf - . | tar -C "$2" -xf -' \
            _ "$REPO_ROOT/gamemode" "$GAME_MODE_USER_DIR"; then
        warn "game mode add-on: could not copy it into $GAME_MODE_USER_DIR — skipped"
        return 2
    fi
    hash="$(game_mode_tree_hash)" || { warn "game mode add-on: could not read its files — skipped"; return 2; }

    # The root part first, and the controller unit only once it is there: a
    # combo that fires with no launcher behind it would be worse than none. An
    # add-on that is already installed and current needs no root.
    if game_mode_keep_apps_root_due; then
        if ! game_mode_run_root "$GAME_MODE_USER_DIR/install.sh" --with-user; then
            # A launcher from an earlier install still works, so its unit stays;
            # with none, a unit left over from before must not stay enabled.
            if [ ! -e "$GAME_MODE_ADDON_LAUNCHER" ]; then
                run systemctl --user disable --now game-mode-combo.service >/dev/null 2>&1 || true
            fi
            warn "game mode add-on: not installed; Aura Glass will ask again on the next run with this choice (or run: sudo bash $GAME_MODE_USER_DIR/install.sh)"
            return 2
        fi
        if remembering; then
            { mkdir -p "$CONF_DIR" && printf '%s\n' "$hash" > "$CONF_DIR/game-mode-keep-apps-ref"; } \
                || warn "game mode add-on: could not write its stamp, so the next run asks for root again"
        fi
        if [ "${DRY_RUN:-0}" = 1 ]; then
            info "would install the game mode add-on"
        else
            ok "game mode add-on installed"
        fi
        # The sound choice needs the add-on there, so one given in the same run
        # is applied now rather than skipped by the settings step before it.
        apply_game_mode_sound || true
    else
        skip "game mode add-on already installed and up to date"
    fi

    run mkdir -p "$unit_dir" \
        && run install -m 644 "$REPO_ROOT/gamemode/game-mode-combo.service" "$unit_dir/game-mode-combo.service" \
        || { warn "game mode add-on: could not install its controller unit"; return 2; }
    run systemctl --user daemon-reload || true
    if [ "$combo_changed" = 1 ] || [ -e "$owed" ]; then
        if run systemctl --user try-restart game-mode-combo.service; then
            run rm -f "$owed" || true
        else
            warn "game mode add-on: could not restart the controller combo — the new one runs from the next login"
        fi
    fi
    run systemctl --user enable --now game-mode-combo.service \
        || warn "game mode add-on: could not start the controller combo — it starts at the next login"
    return 0
}

# The add-on's undo.sh, from the user copy and then from the repository, which
# is what removes an install made before the copy had one.
game_mode_undo_script() {
    if [ -f "$GAME_MODE_USER_DIR/undo.sh" ]; then
        printf '%s\n' "$GAME_MODE_USER_DIR/undo.sh"
    else
        printf '%s\n' "$REPO_ROOT/gamemode/undo.sh"
    fi
}

# Takes the user copy out without sweeping the folder. A copy put there by hand
# holds the user's own files (docs, backups, tests, other scripts), so only the
# files the repository's gamemode/ tree puts there are removed, by their paths in
# that tree, and then the folders that are left empty, deepest first, with rmdir
# rather than rm -r. Anything else stays, and so does the folder around it.
remove_game_mode_user_copy() {
    [ -d "$GAME_MODE_USER_DIR" ] || return 0
    run bash -c '
        cd "$1" || exit 1
        prune="( -path ./tests -o -name __pycache__ ) -prune -o"
        # shellcheck disable=SC2086
        find . $prune -type f -print | while read -r f; do rm -f "$2/$f"; done
        # shellcheck disable=SC2086
        find . $prune -type d -print | sort -r | while read -r d; do
            if [ "$d" = . ]; then rmdir "$2" 2>/dev/null || true; else rmdir "$2/$d" 2>/dev/null || true; fi
        done' _ "$REPO_ROOT/gamemode" "$GAME_MODE_USER_DIR" \
        || warn "game mode add-on: could not clean up $GAME_MODE_USER_DIR"
    return 0
}

# The reports and watch log the add-on writes while game mode runs: its alone,
# so they go with it.
# Only the add-on's logs. ~/.config/game-mode-keep-apps/sound stays: it is the
# user's own stored choice (the add-on's window writes it too), so uninstall.sh
# leaves it alone (CONFIG-REFERENCE §5) and a re-install gets the same sound.
remove_game_mode_user_state() {
    run rm -rf "$GAME_MODE_STATE_DIR" \
        || warn "game mode add-on: could not clean up its logs under $HOME"
    return 0
}

# Takes everything out: the root part through undo.sh, then the controller unit,
# the stamp, the add-on's files in the user copy (no longer needed once undo.sh
# has run) and its own logs. If undo.sh fails (any non-zero exit)
# nothing else is touched, memo included, because the user copy holds it and the
# next attempt needs it. While game mode runs it is not touched at all, since
# undo.sh stops the game. Both cases return 2, the deferred code.
remove_game_mode_keep_apps() {
    local unit="$HOME/.config/systemd/user/game-mode-combo.service" undo
    # Set when undo.sh failed. A failure after it already took the launcher out
    # (the swapfile still on) would otherwise read as "no root part left" next
    # time, and the user copy, undo.sh with it, would go while undo is still owed.
    local undo_owed="$GAME_MODE_STATE_DIR/undo-owed"
    if [ ! -e "$GAME_MODE_ADDON_LAUNCHER" ] && [ ! -e "$unit" ] && [ ! -d "$GAME_MODE_USER_DIR" ]; then
        _game_mode_remember 0
        skip "game mode add-on is not installed"
        return 0
    fi
    if game_mode_running; then
        warn "game mode add-on: game mode is running; end it first, then run again — the add-on is kept"
        return 2
    fi
    if [ -e "$GAME_MODE_ADDON_LAUNCHER" ] || [ -e "$undo_owed" ]; then
        info "removing the game mode add-on"
        undo="$(game_mode_undo_script)"
        if ! game_mode_run_root "$undo"; then
            run mkdir -p "$GAME_MODE_STATE_DIR" && run touch "$undo_owed" || true
            warn "game mode add-on: could not finish removing it, so it is kept and the next run tries again — or run: sudo bash $undo"
            return 2
        fi
    fi
    _game_mode_remember 0
    run systemctl --user disable --now game-mode-combo.service >/dev/null 2>&1 || true
    run rm -f "$unit" "$CONF_DIR/game-mode-keep-apps-ref" \
        || { warn "game mode add-on: removed, but its unit file is still in $HOME"; return 0; }
    remove_game_mode_user_copy
    remove_game_mode_user_state
    run systemctl --user daemon-reload || true
    ok "game mode add-on removed"
    return 0
}

# 0 done or nothing asked, 2 deferred (see the top of this file).
apply_game_mode_keep_apps() {
    case "$(game_mode_keep_apps_choice)" in
        1) install_game_mode_keep_apps ;;
        0) remove_game_mode_keep_apps ;;
    esac
}
