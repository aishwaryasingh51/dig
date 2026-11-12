#!/bin/bash
# dig ↔ Mole bridge.
#
# Purge and Installers cannot be driven through the `mo` CLI non-interactively:
# `mo purge --dry-run` lists nothing without a terminal, and `mo installer
# --dry-run` renders a paginated TUI. But the *logic* is all in sourceable shell
# libraries, so dig sources those and calls Mole's own functions directly.
#
# This matters because dig must find and remove exactly what Mole would. An
# earlier version of dig reimplemented the scan with its own list of build
# directories and its own age threshold, and diverged badly: it knew 13 of
# Mole's 34 purge targets, excluded `vendor` and `Pods` that Mole includes,
# missed the project-indicator requirement entirely, and searched 3 of Mole's 9
# installer locations. Nothing here defines policy — every target list, search
# path, exclusion rule and deletion routine belongs to Mole, and dig inherits
# whatever the installed version says.
#
# Usage:
#   mole-bridge.sh <libexec> targets
#   mole-bridge.sh <libexec> purge-scan
#   mole-bridge.sh <libexec> installer-scan
#   mole-bridge.sh <libexec> remove <permanent|trash>   # paths on stdin, NUL-separated; via mole_delete
#
# Scan output is one record per NUL: <size-kb>\t<path>\0. NUL, not newline,
# because a path may contain a newline, and Mole 1.71's installer scan already
# emits NUL-separated paths.

set -uo pipefail

LIBEXEC="${1:?libexec path required}"
COMMAND="${2:?command required}"

[ -d "$LIBEXEC/lib/clean" ] || { echo "not a Mole libexec: $LIBEXEC" >&2; exit 2; }

# Mole's libraries expect these to be set by the dispatcher.
export CORE_LIB_DIR="$LIBEXEC/lib/core"
export PROJECT_LIB_DIR="$LIBEXEC/lib/clean"
export MOLE_LIB_DIR="$LIBEXEC/lib"
export NO_COLOR=1

# Quiet: Mole's libs chatter to stderr on first run (discovering directories,
# writing config). dig surfaces its own progress, and a stray line here would
# end up parsed as a candidate.
source "$LIBEXEC/lib/core/common.sh" >/dev/null 2>&1

# Mole's purge library, loaded only by purge commands — as Mole itself does.
# Loading it with no purge_paths file runs project discovery and *writes* that
# file, a side effect a whitelist or installer call must not have. Sourced at
# top level, not inside a function: its `declare -a` arrays would otherwise be
# local to that function and vanish.
case "$COMMAND" in
    targets|purge-scan|purge-folders-load|purge-folders-save|remove)
        source "$LIBEXEC/lib/clean/project.sh" >/dev/null 2>&1 ;;
    scan-paths)
        [ "${3:-}" = purge ] && source "$LIBEXEC/lib/clean/project.sh" >/dev/null 2>&1 ;;
esac

# Mole registers temp files as it works and expects its dispatcher to remove
# them on exit; without this every bridge call leaked a mole.registry.<pid>.
DIG_TEMP_FILES=()
dig_cleanup() {
    [ ${#DIG_TEMP_FILES[@]} -gt 0 ] && rm -f "${DIG_TEMP_FILES[@]}"
    declare -F cleanup_temp_files >/dev/null 2>&1 && cleanup_temp_files >/dev/null 2>&1
    return 0
}
trap dig_cleanup EXIT

# Prints an absolute path under $HOME in Mole's portable "~/..." form. The "~"
# is held in a variable: "\~" in a ${var/#pat/repl} replacement emits a literal
# backslash-tilde.
# Mole sometimes canonicalises (/var -> /private/var), so match either
# spelling of home.
portable_home='~'
HOME_PHYSICAL=$(cd "$HOME" 2>/dev/null && pwd -P || printf '%s' "$HOME")
contract_home() {
    if [[ -n "$HOME" && "$1" == "$HOME"/* ]]; then
        printf '%s%s\n' "$portable_home" "${1#"$HOME"}"
    elif [[ -n "$HOME_PHYSICAL" && "$1" == "$HOME_PHYSICAL"/* ]]; then
        printf '%s%s\n' "$portable_home" "${1#"$HOME_PHYSICAL"}"
    else
        printf '%s\n' "$1"
    fi
}

# Mole's purge drops candidates its whitelist protects (project.sh, the
# candidate-binding loop): the path itself, and for a SwiftPM build output the
# scratch directory above it. Same functions, same rule — dig adds none.
# Requires load_mole_whitelist to have run.
purge_whitelisted() {
    local item="$1"
    is_path_whitelisted "$item" && return 0
    if declare -F is_swiftpm_build_output_artifact >/dev/null 2>&1 && is_swiftpm_build_output_artifact "$item"; then
        local scratch="${item%/*}"
        is_path_whitelisted "$scratch" && return 0
        [[ "${scratch##*/}" == "index-build" ]] && is_path_whitelisted "${scratch%/*}" && return 0
    fi
    return 1
}

emit_with_sizes() {
    # Reads NUL-separated paths on stdin, emits "<size-kb>\t<path>\0" using
    # Mole's own sizer so the numbers match what the CLI would report.
    while IFS= read -r -d '' path; do
        [ -n "$path" ] || continue
        [ -e "$path" ] || continue
        local kb=0
        # Mole's sizer is directory-only and returns 0 for a regular file, which
        # matters here because installers are files. Use it for directories so
        # purge totals match the CLI, and du for everything else.
        if [ -d "$path" ] && declare -F get_dir_size_kb >/dev/null 2>&1; then
            kb=$(get_dir_size_kb "$path" 2>/dev/null || echo 0)
        fi
        if [ -z "$kb" ] || [ "$kb" = "0" ]; then
            kb=$(du -sk "$path" 2>/dev/null | cut -f1)
        fi
        printf '%s\t%s\0' "${kb:-0}" "$path"
    done
}

case "$COMMAND" in

targets)
    printf '%s\n' "${PURGE_TARGETS[@]}"
    ;;

purge-scan)
    # As purge.sh does before anything else: the user's protections, or stop.
    load_mole_whitelist "$HOME" >/dev/null 2>&1 || { echo "Mole could not read your whitelist" >&2; exit 5; }
    ensure_user_dir "${XDG_CACHE_HOME:-$HOME/.cache}/mole" >/dev/null 2>&1 || true
    load_purge_config >/dev/null 2>&1
    raw=$(mktemp "${TMPDIR:-/tmp}/dig-purge.XXXXXX")
    combined=$(mktemp "${TMPDIR:-/tmp}/dig-purge-all.XXXXXX")
    DIG_TEMP_FILES+=("$raw" "$raw.raw" "$combined")

    # A failed scan of any folder fails the whole scan. Reporting it as
    # "nothing found" would tell the user their projects are clean.
    errors="$raw.err"
    DIG_TEMP_FILES+=("$errors")
    for search_path in "${PURGE_SEARCH_PATHS[@]}"; do
        [ -d "$search_path" ] || continue
        : > "$raw"
        if ! scan_purge_targets "$search_path" "$raw" >/dev/null 2>"$errors"; then
            echo "Mole could not scan $search_path: $(tail -n 1 "$errors" 2>/dev/null)" >&2
            exit 6
        fi
        if [ -s "$raw" ]; then cat "$raw" >> "$combined"; fi
    done

    # Mole's own post-filters: drop artifacts nested inside other artifacts, and
    # anything its protection rules exclude (the `bin`/`vendor` guards).
    # If one of Mole's filters fails (timeout, cancel), fail the scan. Falling
    # back to the unfiltered list would show the very artifacts the filter
    # exists to protect.
    result=$(cat "$combined" 2>/dev/null)
    if declare -F filter_nested_artifacts >/dev/null 2>&1; then
        result=$(printf '%s\n' "$result" | filter_nested_artifacts 2>/dev/null) \
            || { echo "Mole's nested-artifact filter did not finish" >&2; exit 7; }
    fi
    if declare -F filter_protected_artifacts >/dev/null 2>&1; then
        result=$(printf '%s\n' "$result" | filter_protected_artifacts 2>/dev/null) \
            || { echo "Mole's protected-artifact filter did not finish" >&2; exit 7; }
    fi

    # Mole's purge scan is newline-separated internally, so a path containing
    # a newline arrives here split in two. Neither half can be a real artifact
    # Mole found: keep only absolute paths whose final component is one of
    # Mole's own targets. That uses Mole's list, not a dig policy.
    is_purge_target() {
        local name="$1" target
        for target in "${PURGE_TARGETS[@]}"; do [ "$name" = "$target" ] && return 0; done
        return 1
    }
    printf '%s\n' "$result" | while IFS= read -r path; do
        [[ "$path" == /* ]] || continue
        is_purge_target "${path##*/}" || continue
        purge_whitelisted "$path" && continue
        printf '%s\0' "$path"
    done | sort -zu | emit_with_sizes
    ;;

installer-scan)
    # installer.sh is a command script, not a library: sourcing it runs main()
    # and drops into the interactive selector. Its guard is MOLE_TEST_MODE —
    # note that purge.sh uses MOLE_SKIP_MAIN for the same job, so the two are
    # not interchangeable.
    export MOLE_TEST_MODE=1
    source "$LIBEXEC/bin/installer.sh" >/dev/null 2>&1

    declare -F scan_all_installers >/dev/null 2>&1 || {
        echo "scan_all_installers unavailable" >&2
        exit 3
    }
    # Mole 1.71 prints NUL-separated paths. (Reading them as lines with
    # `grep -v '^$'` returned nothing, and under pipefail grep's "no match"
    # exit failed the whole scan.)
    scan_all_installers 2>/dev/null | sort -zu | emit_with_sizes
    ;;

scan-paths)
    # Where Mole will look, for display. Purge reads the user's purge_paths
    # (or Mole's discovered defaults); installers use Mole's fixed list.
    case "${3:-}" in
        purge)
                    load_purge_config >/dev/null 2>&1
            for p in "${PURGE_SEARCH_PATHS[@]}"; do contract_home "$p"; done
            ;;
        installers)
            export MOLE_TEST_MODE=1
            source "$LIBEXEC/bin/installer.sh" >/dev/null 2>&1
            for p in "${INSTALLER_SCAN_PATHS[@]}"; do contract_home "$p"; done
            ;;
        *) echo "scan-paths needs purge or installers" >&2; exit 2 ;;
    esac
    ;;

purge-folders-load)
    # Line 1: "custom" when purge_paths has active lines, else "default".
    # Then the configured folders, then "--defaults--", then Mole's defaults.
    # Read with Mole's own reader so ~, case and duplicates resolve as it does.
    configured=()
    if [ -f "$PURGE_CONFIG_FILE" ]; then
        while IFS= read -r line; do
            [ -n "$line" ] && configured+=("$line")
        done < <(mole_purge_read_paths_config "$PURGE_CONFIG_FILE" 2>/dev/null)
    fi
    if [ ${#configured[@]} -gt 0 ]; then echo custom; else echo default; fi
    for p in "${configured[@]+"${configured[@]}"}"; do contract_home "$p"; done
    echo "--defaults--"
    for p in "${DEFAULT_PURGE_SEARCH_PATHS[@]}"; do contract_home "$p"; done
    ;;

purge-folders-save)
    # NUL-separated folders on stdin, written by Mole's write_purge_config with
    # the header Mole's own editor template uses. No folders = Mole's defaults
    # ("Delete all paths to use defaults").
    folders=()
    while IFS= read -r -d '' folder; do
        [ -n "$folder" ] && folders+=("$folder")
    done
    header="# Mole Purge Paths - Directories to scan for project artifacts
# Add one path per line (supports ~ for home directory)
# Delete all paths to use defaults
"
    if [ ${#folders[@]} -gt 0 ]; then
        write_purge_config "$header" "${folders[@]}" || { echo "could not write purge_paths" >&2; exit 4; }
    else
        write_purge_config "$header" || { echo "could not write purge_paths" >&2; exit 4; }
    fi
    echo saved
    ;;

whitelist-items|whitelist-load|whitelist-save|whitelist-safety)
    mode="${3:-clean}"
    case "$mode" in
        clean|optimize) ;;
        *) echo "invalid whitelist mode: $mode" >&2; exit 2 ;;
    esac
    source "$LIBEXEC/lib/manage/whitelist.sh" >/dev/null 2>&1

    # Mole stores whitelist patterns in portable "~/..." form. Its picker emits
    # a literal "$HOME/...", and the interactive UI expands that to an absolute
    # path and then contracts it back to "~" before saving. A pattern written
    # with a literal "$HOME" never matches anything, so dig applies the same
    # normalisation rather than storing what the picker hands over.
    # The replacement is held in a variable rather than written inline: "\~" in
    # a ${var/#pat/repl} replacement emits a literal backslash-tilde, which
    # produces patterns like "\~/Library/Caches/..." that match nothing.
    portable_home='~'
    to_portable() { printf '%s' "${1/#\$HOME/$portable_home}"; }

    case "$COMMAND" in
    whitelist-items)
        # "display|pattern|category", pattern already portable.
        if [ "$mode" = optimize ]; then
            items=$(get_optimize_whitelist_items 2>/dev/null)
        else
            items=$(get_all_cache_items 2>/dev/null)
        fi
        while IFS='|' read -r display pattern category; do
            [ -n "$display" ] || continue
            printf '%s|%s|%s\n' "$display" "$(to_portable "$pattern")" "${category:-other}"
        done <<< "$items"
        ;;

    whitelist-load)
        # Mole's own reader: strips comments and blanks, handles the legacy
        # optimize config file. It returns patterns *expanded* to absolute
        # paths, while the offered items (and the file) use "~/...". Contract
        # them back so a saved item is recognised as that item rather than
        # shown as a hand-edited entry with its real checkbox unticked.
        load_whitelist "$mode" 2>/dev/null
        if [ ${#WHITELIST_PATTERNS[@]} -gt 0 ]; then
            for pattern in "${WHITELIST_PATTERNS[@]}"; do contract_home "$pattern"; done
        fi
        ;;

    whitelist-safety)
        # Mole's mandatory protections. load_whitelist merges these into every
        # clean whitelist, saved or not, and no save can remove them; the
        # editor shows them as locked rather than as the user's own choices.
        if [ "$mode" = clean ] && [ ${#SAFETY_WHITELIST_PATTERNS[@]} -gt 0 ]; then
            for pattern in "${SAFETY_WHITELIST_PATTERNS[@]}"; do contract_home "$pattern"; done
        fi
        ;;

    whitelist-save)
        patterns=()
        while IFS= read -r -d '' pattern; do
            [ -n "$pattern" ] || continue
            patterns+=("$(to_portable "$pattern")")
        done
        # Mole rewrites the whole file with its own header and de-duplicates
        # via patterns_equivalent. Passing no patterns clears it, which is how
        # its own UI handles "protect nothing".
        if [ ${#patterns[@]} -gt 0 ]; then
            save_whitelist_patterns "$mode" "${patterns[@]}" >/dev/null 2>&1
        else
            save_whitelist_patterns "$mode" >/dev/null 2>&1
        fi
        echo "saved"
        ;;
    esac
    ;;

remove)
    mode="${3:-trash}"
    case "$mode" in
        trash|permanent) ;;
        *) echo "invalid mode: $mode" >&2; exit 2 ;;
    esac
    export MOLE_DELETE_MODE="$mode"

    # Mole's mole_delete validates the path, records the deletion in its
    # deletions log and, in trash mode, moves it to the Trash — refusing a
    # permanent delete if the Trash is unavailable. Not safe_remove: that ends
    # in `rm -rf` and ignores MOLE_DELETE_MODE, so it deleted permanently while
    # dig's UI said "Move to Trash". Exit status per path is reported back so
    # the UI can show partial failures.
    # mole_delete itself does not consult the whitelist (only safe_remove
    # does), so refuse protected paths here, with Mole's own matcher. A path
    # already gone is reported as such: mole_delete returns 0 for it, and
    # "moved to the Trash" would be untrue. Records are NUL-terminated, since
    # a path may contain a newline.
    export MOLE_CURRENT_COMMAND=purge
    load_mole_whitelist "$HOME" >/dev/null 2>&1 || { echo "Mole could not read your whitelist" >&2; exit 5; }
    while IFS= read -r -d '' path; do
        [ -n "$path" ] || continue
        if [ ! -e "$path" ] && [ ! -L "$path" ]; then
            printf 'gone\t%s\0' "$path"
        elif purge_whitelisted "$path"; then
            printf 'protected\t%s\0' "$path"
        elif mole_delete "$path" false 2>/dev/null && [ ! -e "$path" ] && [ ! -L "$path" ]; then
            printf 'ok\t%s\0' "$path"
        else
            printf 'fail\t%s\0' "$path"
        fi
    done
    ;;

*)
    echo "unknown command: $COMMAND" >&2
    exit 2
    ;;
esac
