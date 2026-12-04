# shellcheck shell=bash
# aura-glass — save a look to a file, load one, undo the last change.
#
# A look is the set of memos that decide how the desktop is dressed: colours,
# glass, corners, sizes, animation pace. It is a plain text file,
#
#     # aura-glass-look 1
#     accent=purple
#     modes.frosted.blur-strength=100
#     ...
#
# one `key=value` per line, sorted; a key is a top-level memo name or
# `modes.<frosted|performance>.<key>` for the same memo in a mode drawer.
#
# NOT in a look, because a --settings-only run does not install what they name
# or because they describe this machine rather than a style: icon and cursor
# packs, the cursor size, the font, the app blur allow/block lists and the
# adaptive lists (they name this machine's apps), the window menu, the icon
# style (it follows the pack), the Custom OSD device name, the tray icon size
# (what this display's density last wrote), accent-from-wallpaper (it records an
# extension switch aura-glass-ext flipped), and every retired memo. Loading
# leaves all of those alone, inside modes/<mode>/ too.
#
# THIS IS A SECURITY BOUNDARY. Memos are later pasted unquoted into
# `python3 -c "...float('$X')..."` (steps-modes.sh, install.sh, steps-css.sh,
# steps-dconf.sh), so a look file from somewhere else must never be able to put
# anything but a number or a keyword into one. Every key must be in LOOK_KEYS
# (or be modes.<mode>.<a drawer key>), every value must match that key's
# anchored regex, then its range, and the whole file is checked before a single
# memo moves. Nothing from the file is ever evaluated, sourced or used to build
# a path before it has matched. The regexes are the shapes the matching flags
# accept: where install.sh would refuse a value, so does this.

LOOK_HEADER="# aura-glass-look 1"
LOOK_MAX_BYTES=65536
LOOK_MAX_LINES=400

declare -A LOOK_KEYS=()       # memo -> anchored regex for its value
declare -A LOOK_RANGE=()      # memo -> "MIN MAX", for the numeric ones
declare -A LOOK_VALUES=()     # a file read by look_parse
declare -A LOOK_CURRENT=()    # the memos on disk now, by look_collect
LOOK_DRAWER_KEYS=""           # the memos a mode drawer holds
LOOK_ACTION=""                # save | load | undo, from the flags
LOOK_FILE=""
LOOK_AT_START=""              # the look at the start of this run (PART: undo)
LOOK_SNAPSHOT=0
LOOK_STASH=""                 # raw copy of the memos a load is about to replace
LOOK_DONE=0                   # set by look_done when a run has really finished

# The memos a retired release wrote under another name. A load removes them: the
# per-surface brightness reads them whenever its own memo is absent, which would
# keep a value the loaded look does not have.
LOOK_LEGACY_KEYS="window-brightness popup-brightness"

look_tables_init() {
    [ "${#LOOK_KEYS[@]}" = 0 ] || return 0
    local hex='^#[0-9a-fA-F]{6}$' hexmain='^(#[0-9a-fA-F]{6}|main)$'
    # No leading zero in any whole number: the consumers read 08 as octal or
    # refuse it, and 010 would paint a radius of 10 over a blur of 8.
    local bool='^[01]$' int='^(0|[1-9][0-9]{0,2})$' intmain='^((0|[1-9][0-9]{0,2})|main)$'
    local entry surface bmin

    LOOK_KEYS[glass-mode]='^(frosted|performance)$'
    LOOK_KEYS[accent]="^($(printf '%s' "$VALID_ACCENTS" | tr ' ' '|'))\$"
    LOOK_KEYS[glass-style]="^($(printf '%s' "$VALID_GLASS_STYLES" | tr ' ' '|'))\$"
    LOOK_KEYS[liquid-windows]=$bool
    # `pill` is a retired name apply_radius_css now records as `rounded`.
    LOOK_KEYS[radius-preset]="^($(printf '%s' "$RADIUS_PRESETS" | tr ' ' '|')|custom)\$"
    # Eight whole numbers; their bounds are checked by look_radius_ok.
    LOOK_KEYS[radius-custom]='^(0|[1-9][0-9]{0,3})(,(0|[1-9][0-9]{0,3})){7}$'
    # 0 (no transparency) or 0.70-1.00, what install_transparency_css writes.
    LOOK_KEYS[app-transparency]='^(0|0\.[7-9][0-9]|1\.00)$'
    LOOK_KEYS[app-tint-color]=$hex
    LOOK_KEYS[shell-tint-color]=$hex
    LOOK_KEYS[dock-tint-color]=$hexmain
    LOOK_KEYS[panel-tint-color]=$hexmain
    LOOK_KEYS[maximized-panel-tint-color]=$hexmain
    LOOK_KEYS[blur-strength]=$int;    LOOK_RANGE[blur-strength]="$BLUR_STRENGTH_MIN $BLUR_STRENGTH_MAX"
    LOOK_KEYS[blur-brightness]=$int;  LOOK_RANGE[blur-brightness]="$BLUR_BRIGHTNESS_MIN $BLUR_BRIGHTNESS_MAX"
    for entry in $BLUR_SURFACES; do
        surface="${entry%%:*}"
        LOOK_KEYS[$surface-blur-strength]=$intmain
        LOOK_RANGE[$surface-blur-strength]="$BLUR_STRENGTH_MIN $BLUR_STRENGTH_MAX"
        bmin="$BLUR_BRIGHTNESS_MIN"
        [ "$surface" = maximized ] && bmin="$MAXIMIZED_BRIGHTNESS_MIN"
        LOOK_KEYS[$surface-blur-brightness]=$intmain
        LOOK_RANGE[$surface-blur-brightness]="$bmin $BLUR_BRIGHTNESS_MAX"
    done
    LOOK_KEYS[popup-opacity]=$intmain; LOOK_RANGE[popup-opacity]="$POPUP_OPACITY_MIN $POPUP_OPACITY_MAX"
    LOOK_KEYS[maximized-opacity]=$int; LOOK_RANGE[maximized-opacity]="$MAXIMIZED_OPACITY_MIN $MAXIMIZED_OPACITY_MAX"
    LOOK_KEYS[maximized-panel-brightness]=$int
    LOOK_RANGE[maximized-panel-brightness]="$MAXIMIZED_PANEL_BRIGHTNESS_MIN $MAXIMIZED_PANEL_BRIGHTNESS_MAX"
    LOOK_KEYS[panel-height]=$int;     LOOK_RANGE[panel-height]="$PANEL_HEIGHT_MIN $PANEL_HEIGHT_MAX"
    # apply_osd_background's own bounds (10-100): it falls back to 60 outside.
    LOOK_KEYS[osd-opacity]=$int;      LOOK_RANGE[osd-opacity]="10 100"
    LOOK_KEYS[osd-tint]=$hex
    LOOK_KEYS[osd-style]='^(capsule|tab)$'
    # --grain takes 0-1 (apply_grain hands it to float()).
    LOOK_KEYS[grain]='^(0|0?\.[0-9]{1,6}|1(\.0{1,6})?)$'
    LOOK_KEYS[window-blur]=$bool
    LOOK_KEYS[popup-blur]=$bool
    LOOK_KEYS[fullscreen-blur]=$bool
    LOOK_KEYS[maximized-blur]='^(static|dynamic)$'
    LOOK_KEYS[app-blur-scope]='^(all|gtk|none)$'
    local speed
    for speed in window notification menu; do
        LOOK_KEYS[$speed-animation-speed]=$int
        LOOK_RANGE[$speed-animation-speed]="$ANIMATION_SPEED_MIN $ANIMATION_SPEED_MAX"
    done
    LOOK_KEYS[smooth-animations]=$bool
    LOOK_KEYS[top-bar-icon]=$bool
    LOOK_KEYS[titlebutton-style]='^(minimal|adwaita|material|flat)$'
    LOOK_KEYS[quick-settings-size]='^(normal|compact)$'
    LOOK_KEYS[window-buttons]='^(close|all)$'

    # What save_glass_mode_memos writes into a drawer (performance writes fewer,
    # a file may hold any subset).
    LOOK_DRAWER_KEYS="app-transparency app-tint-color shell-tint-color dock-tint-color
        panel-tint-color maximized-panel-tint-color osd-opacity osd-tint app-blur-scope
        popup-blur blur-strength blur-brightness popup-opacity maximized-opacity"
    for entry in $BLUR_SURFACES; do
        LOOK_DRAWER_KEYS="$LOOK_DRAWER_KEYS ${entry%%:*}-blur-strength ${entry%%:*}-blur-brightness"
    done
}

# Eight values in the order of radius_bounds, each inside its surface's range
# (the checks --radius-custom makes).
look_radius_ok() {
    local -a v
    local names="WINDOW MENU QUICK_SETTINGS NOTIFICATION DIALOG POPUP OSD BUTTON" name i=0 min max
    IFS=, read -r -a v <<< "$1"
    [ "${#v[@]}" = 8 ] || return 1
    radius_bounds
    for name in $names; do
        eval "min=\$RADIUS_MIN_$name; max=\$RADIUS_MAX_$name"
        (( 10#${v[$i]} >= min && 10#${v[$i]} <= max )) || return 1
        i=$((i + 1))
    done
}

# KEY VALUE. KEY is a top-level look memo (a drawer key is checked by its bare
# name, which is the same memo with the same shape).
look_value_ok() {
    local key="$1" value="$2" re range
    local LC_ALL=C
    re="${LOOK_KEYS[$key]:-}"
    [ -n "$re" ] || return 1
    [[ $value =~ $re ]] || return 1
    range="${LOOK_RANGE[$key]:-}"
    if [ -n "$range" ] && [ "$value" != main ]; then
        # shellcheck disable=SC2086 # MIN MAX
        set -- $range
        (( 10#$value >= $1 && 10#$value <= $2 )) || return 1
    fi
    if [ "$key" = radius-custom ]; then look_radius_ok "$value" || return 1; fi
    return 0
}

look_drawer_key() {   # KEY: is it one a mode drawer holds?
    case " $(printf '%s' "$LOOK_DRAWER_KEYS" | tr -s '[:space:]' ' ') " in
        *" $1 "*) return 0 ;;
    esac
    return 1
}

# The first line of a memo file, if it is a plain file. A link is skipped, so a
# memo pointed at some other file can never put its content in a look.
look_read_memo() {   # PATH VARNAME
    local line=""
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    IFS= read -r line < "$1" || true
    printf -v "$2" '%s' "$line"
}

# The memos on disk now, that pass the same checks a load applies, into
# LOOK_CURRENT. One that would not load is left out rather than saved.
look_collect() {
    local key mode value
    look_tables_init
    LOOK_CURRENT=()
    for key in "${!LOOK_KEYS[@]}"; do
        look_read_memo "$CONF_DIR/$key" value || continue
        look_value_ok "$key" "$value" || continue
        LOOK_CURRENT[$key]="$value"
    done
    # A custom radius is read only under the `custom` preset.
    # The other way round, a `custom` whose radii were left out above would make a
    # file look_parse refuses, so it goes too.
    if [ "${LOOK_CURRENT[radius-preset]:-}" != custom ]; then
        unset 'LOOK_CURRENT[radius-custom]'
    elif [ -z "${LOOK_CURRENT[radius-custom]:-}" ]; then
        unset 'LOOK_CURRENT[radius-preset]'
    fi
    for mode in $VALID_GLASS_MODES; do
        for key in $LOOK_DRAWER_KEYS; do
            look_read_memo "$CONF_DIR/modes/$mode/$key" value || continue
            look_value_ok "$key" "$value" || continue
            LOOK_CURRENT["modes.$mode.$key"]="$value"
        done
    done
}

# LOOK_CURRENT as a look file's body, sorted.
look_render() {
    local key
    for key in "${!LOOK_CURRENT[@]}"; do
        printf '%s=%s\n' "$key" "${LOOK_CURRENT[$key]}"
    done | LC_ALL=C sort
}

# FILE: the look file, checked whole. Fills LOOK_VALUES. Dies at the first fault,
# naming its line, before anything has changed.
look_parse() {
    local file="$1" line key value n=0 mode base
    local LC_ALL=C
    look_tables_init
    LOOK_VALUES=()
    [ -f "$file" ] || die "$file is not a look file (no such file)"
    [ "$(wc -c < "$file")" -le "$LOOK_MAX_BYTES" ] \
        || die "$file is bigger than $((LOOK_MAX_BYTES / 1024)) KiB — not a look file"
    [ "$(tr -d '\000' < "$file" | wc -c)" = "$(wc -c < "$file")" ] \
        || die "$file holds a NUL byte — not a look file"
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        [ "$n" -le "$LOOK_MAX_LINES" ] || die "$file: more than $LOOK_MAX_LINES lines"
        [[ $line != *$'\r'* ]] || die "$file: line $n has a carriage return"
        if [ "$n" = 1 ]; then
            [ "$line" = "$LOOK_HEADER" ] \
                || die "$file: line 1 is not '$LOOK_HEADER' — not a look file this version reads"
            continue
        fi
        case "$line" in ''|'#'*) continue ;; esac
        [[ $line =~ ^([a-z0-9][a-z0-9.-]{0,63})=(.*)$ ]] \
            || die "$file: line $n is not key=value"
        key="${BASH_REMATCH[1]}"; value="${BASH_REMATCH[2]}"
        [ -z "${LOOK_VALUES[$key]+set}" ] || die "$file: line $n repeats the key '$key'"
        if [[ $key =~ ^modes\.([a-z]+)\.([a-z0-9-]+)$ ]]; then
            mode="${BASH_REMATCH[1]}"; base="${BASH_REMATCH[2]}"
            case " $VALID_GLASS_MODES " in
                *" $mode "*) ;;
                *) die "$file: line $n names a mode ('$mode') that does not exist" ;;
            esac
            look_drawer_key "$base" || die "$file: line $n has a key ('$key') that is not part of a look"
        else
            base="$key"
        fi
        [ -n "${LOOK_KEYS[$base]:-}" ] || die "$file: line $n has a key ('$key') that is not part of a look"
        look_value_ok "$base" "$value" || die "$file: line $n: '$key' does not hold a value this installer accepts"
        LOOK_VALUES[$key]="$value"
    done < "$file"
    [ "$n" -ge 1 ] || die "$file is empty — not a look file"
    [ -n "${LOOK_VALUES[glass-mode]:-}" ] || die "$file has no glass-mode line"
    # The two memos that only mean something together, as install.sh holds them.
    if [ "${LOOK_VALUES[radius-preset]:-}" = custom ]; then
        [ -n "${LOOK_VALUES[radius-custom]:-}" ] || die "$file: radius-preset is custom but there is no radius-custom line"
    elif [ -n "${LOOK_VALUES[radius-custom]:-}" ]; then
        die "$file: radius-custom is given but radius-preset is not custom"
    fi
}

# The flags. Called by the parser; the pieces are checked in look_check_flags.
look_flag() {   # FLAG FILE
    local action="${1#--}"; action="${action%-look}"
    [ -z "$LOOK_ACTION" ] || die "--save-look, --load-look and --undo-look exclude each other"
    LOOK_ACTION="$action"
    LOOK_FILE="${2:-}"
    if [ "$action" != undo ]; then
        [ -n "$LOOK_FILE" ] || die "$1 needs a file name"
    fi
    if [ "$action" != save ]; then
        # Loading is a retune: nothing is installed, nothing is asked.
        SETTINGS_ONLY=1; WANT_DEPS=0; ASSUME_YES=1
    fi
}

# Nothing but the look flag, and the flags that say how to run it.
look_check_flags() {
    [ -n "$LOOK_ACTION" ] || return 0
    local f
    for f in "${TYPED_FLAGS[@]}"; do
        case "${f%%=*}" in
            --save-look|--load-look|--undo-look|--settings-only|-y|--yes|-n|--dry-run|--no-deps|--progress-window) ;;
            *) die "--${LOOK_ACTION}-look cannot be combined with $f — it is a run of its own" ;;
        esac
    done
    return 0
}

# The look as it is at the start of an ordinary run, for the undo snapshot, and
# the one trap that finishes it. It runs before the other exit traps, and one of
# those (progress_exit) reads $? to tell a failed run from a finished one, so the
# status is kept and handed on. errexit is off for the traps: a snapshot that
# cannot be written must not fail a run that worked, nor stop the traps after it.
look_snapshot_begin() {
    add_exit_trap 'LOOK_STATUS=$?; set +e; look_exit; (exit "$LOOK_STATUS")'
    # A dry run, a preview and the adaptive worker leave no memo, so there is no
    # change to undo; a first install has no look to go back to.
    remembering || return 0
    [ -r "$CONF_DIR/glass-mode" ] || return 0
    look_collect
    LOOK_AT_START="$(look_render)"
    LOOK_SNAPSHOT=1
}

# Called by install.sh just before each exit that ends a run that did its work.
# The exit trap cannot tell by $?: bash hands an EXIT trap $?=0 when the shell
# is killed by SIGTERM, so an interrupted load would look like a finished one.
look_done() { LOOK_DONE=1; }

# The exit trap. A load that did not finish puts the previous memos back (the
# memos are all a look is; the sheets and keys the run had reached are redone
# by the next run from them). Then, finished or not, the look as it was at the
# start becomes what Undo returns to if the memos on disk now differ from it:
# an Apply that was cut off half way has changed the look, and Undo offers the
# look from before that run. A run that changed nothing keeps the older
# snapshot, so Undo undoes the last real change.
look_exit() {
    local now tmp
    if [ -n "$LOOK_STASH" ]; then
        if [ "$LOOK_DONE" != 1 ]; then
            if look_unstash; then
                warn "the look could not be applied — your previous look is back"
            else
                warn "the look could not be applied, and not all of your previous look could be put back — it is in $LOOK_STASH"
                LOOK_STASH=""
            fi
        fi
        [ -z "$LOOK_STASH" ] || rm -rf "$LOOK_STASH"
        LOOK_STASH=""
    fi
    if [ "$LOOK_SNAPSHOT" = 1 ]; then
        LOOK_SNAPSHOT=0
        look_collect
        now="$(look_render)"
        if [ "$now" != "$LOOK_AT_START" ]; then
            tmp=""
            if ! { mkdir -p "$BACKUP_DIR" \
                   && tmp="$(mktemp "$BACKUP_DIR/.last-look.XXXXXX")" \
                   && printf '%s\n' "$LOOK_HEADER" "$LOOK_AT_START" > "$tmp" \
                   && chmod 0644 "$tmp" \
                   && mv -f "$tmp" "$BACKUP_DIR/last-look"; }; then
                [ -z "$tmp" ] || rm -f "$tmp"
                warn "could not record the look from before this run — Undo does not cover it"
            fi
        fi
    fi
    return 0
}

# A raw copy of everything a load may replace: the look memos at the top level,
# the retired ones, and the drawers. LOOK_STASH is set last: look_exit puts back
# whatever it names, and half a copy would cost the user the other half.
look_stash() {
    local key dir
    dir="$(mktemp -d)" || die "cannot keep a copy of your look — nothing was changed"
    for key in "${!LOOK_KEYS[@]}" $LOOK_LEGACY_KEYS; do
        [ -e "$CONF_DIR/$key" ] || continue
        cp -p "$CONF_DIR/$key" "$dir/$key" \
            || { rm -rf "$dir"; die "cannot keep a copy of your look — nothing was changed"; }
    done
    if [ -d "$CONF_DIR/modes" ]; then
        cp -a "$CONF_DIR/modes" "$dir/modes" \
            || { rm -rf "$dir"; die "cannot keep a copy of your look — nothing was changed"; }
    fi
    LOOK_STASH="$dir"
}

# Fails if any of it could not be put back.
look_unstash() {
    local key bad=0
    look_tables_init
    for key in "${!LOOK_KEYS[@]}" $LOOK_LEGACY_KEYS; do
        rm -f "$CONF_DIR/$key"
        [ ! -e "$LOOK_STASH/$key" ] || cp -p "$LOOK_STASH/$key" "$CONF_DIR/$key" || bad=1
    done
    rm -rf "$CONF_DIR/modes"
    [ ! -d "$LOOK_STASH/modes" ] || cp -a "$LOOK_STASH/modes" "$CONF_DIR/modes" || bad=1
    return "$bad"
}

# LOOK_VALUES into the memos: every look memo the file does not have goes, the
# ones it has are written. CLEARED_MEMOS gets the ones that went, so the apply_*
# functions that do nothing without a memo put back what was there before it, and
# ADDED_MEMOS the ones that are new, so they know to keep what is there now.
look_replace_memos() {
    local key mode had
    mkdir -p "$CONF_DIR"
    for key in "${!LOOK_KEYS[@]}"; do
        # These three are what the run compares its new answer with, to know it
        # is leaving glass mode or liquid glass and what to put back (apply_glass_mode,
        # sync_mode_owned_keys, apply_glass_style read the memo as "previous"). They
        # stay as they were until the run writes them, as after a typed flag, and
        # look_handle passes the file's value as the typed one.
        case "$key" in glass-mode|glass-style|liquid-windows) continue ;; esac
        had=0; [ -e "$CONF_DIR/$key" ] && had=1
        rm -f "$CONF_DIR/$key"
        if [ -n "${LOOK_VALUES[$key]+set}" ]; then
            printf '%s\n' "${LOOK_VALUES[$key]}" > "$CONF_DIR/$key"
            [ "$had" = 1 ] || ADDED_MEMOS="${ADDED_MEMOS:-} $key "
        elif [ "$had" = 1 ]; then
            CLEARED_MEMOS="${CLEARED_MEMOS:-} $key "
        fi
    done
    for key in $LOOK_LEGACY_KEYS; do rm -f "$CONF_DIR/$key"; done
    for mode in $VALID_GLASS_MODES; do
        # A mode the file says nothing about is seeded by seed_glass_mode, as a
        # mode that was never used is: frosted from the memos just written,
        # performance from its own constants. A saved file has both or the one used.
        rm -rf "$CONF_DIR/modes/$mode"
        for key in $LOOK_DRAWER_KEYS; do
            [ -n "${LOOK_VALUES[modes.$mode.$key]+set}" ] || continue
            mkdir -p "$CONF_DIR/modes/$mode"
            printf '%s\n' "${LOOK_VALUES["modes.$mode.$key"]}" > "$CONF_DIR/modes/$mode/$key"
        done
    done
}

# What loading FILE would change, for --dry-run.
look_describe() {
    local key
    look_collect
    for key in "${!LOOK_VALUES[@]}"; do
        if [ -z "${LOOK_CURRENT[$key]+set}" ] || [ "${LOOK_CURRENT[$key]}" != "${LOOK_VALUES[$key]}" ]; then
            info "dry-run: set $key=${LOOK_VALUES[$key]}"
        fi
    done | LC_ALL=C sort
    for key in "${!LOOK_CURRENT[@]}"; do
        [ -n "${LOOK_VALUES[$key]+set}" ] || info "dry-run: remove $key (back to its default)"
    done | LC_ALL=C sort
}

look_save() {
    local file="$LOOK_FILE" dir tmp
    look_collect
    [ -n "${LOOK_CURRENT[glass-mode]:-}" ] || die "no look to save yet — nothing has been applied"
    [ ! -d "$file" ] || die "$file is a directory — give a file name"
    dir="$(dirname "$file")"
    [ -d "$dir" ] || die "$dir does not exist"
    if [ "${DRY_RUN:-0}" = 1 ]; then
        info "dry-run: would write the look (${#LOOK_CURRENT[@]} memos) to $file"
        return 0
    fi
    tmp="$(mktemp "$dir/.${file##*/}.XXXXXX")" || die "cannot write in $dir"
    { printf '%s\n' "$LOOK_HEADER"; look_render; } > "$tmp"
    chmod 0644 "$tmp"
    mv -f "$tmp" "$file"
    ok "look saved to $file"
    printf '%s\n' "$file"
}

# Called by install.sh right after the memos could have been reset. Save and a
# dry run end here; a load or an undo moves the memos and hands the run back as
# the --settings-only retune it is.
look_handle() {
    [ -n "$LOOK_ACTION" ] || return 0
    local source="$LOOK_FILE"
    if [ "$LOOK_ACTION" = save ]; then
        look_save
        exit 0
    fi
    if [ "$LOOK_ACTION" = undo ]; then
        source="$BACKUP_DIR/last-look"
        [ -f "$source" ] || die "nothing to undo"
    fi
    step "${LOOK_ACTION^} look"
    look_parse "$source"
    if [ "${DRY_RUN:-0}" = 1 ]; then
        look_describe
        info "dry-run: would then retune the desktop to this look"
        exit 0
    fi
    [ -d "$CONF_DIR" ] || die "nothing is installed yet — run ./install.sh first"
    look_stash
    # A signal sent to the whole process group (the settings app's stop, Ctrl-C)
    # while a command runs in the foreground kills bash without its EXIT trap,
    # which would leave the loaded memos in place. Turned into an exit, the trap
    # runs. Only here: nothing else in a run puts memos back by trap.
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    look_replace_memos
    GLASS_MODE="${LOOK_VALUES[glass-mode]}"
    GLASS_MODE_EXPLICIT=1
    GLASS_STYLE="${LOOK_VALUES[glass-style]:-frosted}"
    GLASS_STYLE_EXPLICIT=1
    LIQUID_WINDOWS="${LOOK_VALUES[liquid-windows]:-0}"
    LIQUID_WINDOWS_EXPLICIT=1
    ok "look from $source in place — retuning"
}
