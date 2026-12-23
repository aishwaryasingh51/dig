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
#   mole-bridge.sh <libexec> remove <permanent|trash> <purge|installer>
#       paths on stdin, NUL-separated; via mole_delete. Records out, NUL-terminated:
#       ok|gone|fail|protected\t<path>   or   refused\t<reason>\t<path>
#
# Scan output is one record per NUL: <size-kb>\t<path>\0. NUL, not newline,
# because a path may contain a newline, and Mole 1.71's installer scan already
# emits NUL-separated paths.

set -uo pipefail

LIBEXEC="${1:?libexec path required}"
COMMAND="${2:?command required}"

[ -d "$LIBEXEC/lib/clean" ] || { echo "cleanup engine support files not found: $LIBEXEC" >&2; exit 2; }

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
    load_mole_whitelist "$HOME" >/dev/null 2>&1 || { echo "could not read your protected caches" >&2; exit 5; }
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
            echo "could not scan $search_path: $(tail -n 1 "$errors" 2>/dev/null)" >&2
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
            || { echo "the nested-folder check did not finish" >&2; exit 7; }
    fi
    if declare -F filter_protected_artifacts >/dev/null 2>&1; then
        result=$(printf '%s\n' "$result" | filter_protected_artifacts 2>/dev/null) \
            || { echo "the protected-folder check did not finish" >&2; exit 7; }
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
    # installer.sh is a command script, not a library: sourcing it would run main()
    # and drop into the interactive selector. Its guard is MOLE_TEST_MODE (purge.sh
    # uses MOLE_SKIP_MAIN for the same job, so the two are not interchangeable).
    # Sourced at top level, not in a function: its `declare -a` arrays would
    # otherwise be local to the function. Sourcing also turns on `set -e` and
    # replaces the EXIT trap with its own, which would skip Mole's cleanup_temp_files
    # and leak a mole.registry.<pid> per call; put dig's trap, and dig's error
    # handling, back.
    export MOLE_TEST_MODE=1
    source "$LIBEXEC/bin/installer.sh" >/dev/null 2>&1 || { echo "the installer search could not be loaded" >&2; exit 3; }
    set +e
    trap dig_cleanup EXIT

    declare -F scan_all_installers >/dev/null 2>&1 || {
        echo "the installer search is not available" >&2
        exit 3
    }
    # Mole 1.71+ prints NUL-separated paths. (Reading them as lines with
    # `grep -v '^$'` returned nothing, and under pipefail grep's "no match"
    # exit failed the whole scan.) Its stderr is kept: a failed scan must fail
    # with a reason, never read as "nothing found".
    errors=$(mktemp "${TMPDIR:-/tmp}/dig-installer.XXXXXX")
    DIG_TEMP_FILES+=("$errors")
    scan_all_installers 2>"$errors" | sort -zu | emit_with_sizes
    scan_rc=${PIPESTATUS[0]}
    if [ "$scan_rc" -ne 0 ]; then
        echo "could not search for installers (exit $scan_rc): $(tail -n 1 "$errors" 2>/dev/null)" >&2
        exit 6
    fi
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
            # As in installer-scan: installer.sh replaces the EXIT trap and turns on set -e.
            export MOLE_TEST_MODE=1
            source "$LIBEXEC/bin/installer.sh" >/dev/null 2>&1 || { echo "the installer search could not be loaded" >&2; exit 3; }
            set +e
            trap dig_cleanup EXIT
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
        # The save can fail (read-only config folder, full disk). Mole's
        # function reports it only through its exit status, so check it: saying
        # "saved" over a failed write leaves the person believing caches are
        # protected that a later clean will remove.
        save_rc=0
        if [ ${#patterns[@]} -gt 0 ]; then
            save_whitelist_patterns "$mode" "${patterns[@]}" >/dev/null 2>&1 || save_rc=$?
        else
            save_whitelist_patterns "$mode" >/dev/null 2>&1 || save_rc=$?
        fi
        if [ "$save_rc" -ne 0 ]; then
            echo "could not save your protected caches; nothing was changed" >&2
            exit 4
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
    # What is being removed decides which of Mole's pre-delete checks apply.
    # Explicit, never inferred from the path: guessing wrong would either skip
    # the in-use check for a build folder or apply it to a disk image.
    kind="${4:-}"
    case "$kind" in
        purge|installer) ;;
        *) echo "remove needs purge or installer" >&2; exit 2 ;;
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
    load_mole_whitelist "$HOME" >/dev/null 2>&1 || { echo "could not read your protected caches" >&2; exit 5; }

    # A build folder is re-checked just before it goes, with the function Mole's
    # own purge calls at that point (is_protected_purge_artifact): a process
    # holding it open, a LaunchAgent that references it, authored content, and
    # the per-target guards. The scan was a while ago and the project may have
    # come back to life. Not applied to installers: Mole's installer removal
    # has no such check. Mole's scan-time identity binding and its "recently
    # modified" hint need state from the scan process and are not reproduced.
    # Verdict, as Mole reads it: 0 protected (reason in PURGE_PROTECTION_REASON,
    # or PURGE_PROTECTION_UNVERIFIED when the probe could not finish), 1 clear,
    # above 128 interrupted.
    load_purge_config >/dev/null 2>&1 || true
    # Fail closed: if the check is not there (a Mole release that renamed or
    # dropped it), refuse to remove build folders at all rather than reading a
    # "command not found" status as "clear".
    if [ "$kind" = purge ] && ! declare -F is_protected_purge_artifact >/dev/null 2>&1; then
        echo "this version of the cleanup engine can't check whether a build folder is still in use, so nothing was removed" >&2
        exit 3
    fi
    while IFS= read -r -d '' path; do
        [ -n "$path" ] || continue
        protection_rc=1
        if [ "$kind" = purge ] && { [ -e "$path" ] || [ -L "$path" ]; }; then
            protection_rc=0
            is_protected_purge_artifact "$path" >/dev/null 2>&1 || protection_rc=$?
        fi
        if [ "$protection_rc" -gt 128 ]; then
            echo "the removal was interrupted" >&2
            exit 130
        elif [ ! -e "$path" ] && [ ! -L "$path" ]; then
            printf 'gone\t%s\0' "$path"
        elif purge_whitelisted "$path"; then
            printf 'protected\t%s\0' "$path"
        elif [ "$protection_rc" -eq 0 ]; then
            reason="${PURGE_PROTECTION_REASON:-protected}"
            [ "${PURGE_PROTECTION_UNVERIFIED:-false}" = true ] && reason=unverified
            printf 'refused\t%s\t%s\0' "$reason" "$path"
        elif mole_delete "$path" false 2>/dev/null && [ ! -e "$path" ] && [ ! -L "$path" ]; then
            printf 'ok\t%s\0' "$path"
        else
            printf 'fail\t%s\0' "$path"
        fi
    done
    ;;

uninstall-plan|uninstall-run)
    # The uninstaller, run through Mole's own batch_uninstall_applications so
    # its scan, leftover discovery, personal-data classification, identity
    # binding, removal and logging are exactly the CLI's. Mole 1.71's
    # `mo uninstall` takes its final confirmation only from a real terminal;
    # dig shows the same plan in its own sheet and the person confirms there,
    # so the one function replaced is the terminal prompt
    # (_batch_preview_and_confirm). Everything it did besides asking — the
    # data review, applying the chosen data, uninstall mode, admin access —
    # is done here with Mole's own functions.
    #
    #   uninstall-plan <app-path> <trash|permanent>
    #   uninstall-run  <app-path> <trash|permanent>
    #       stdin, NUL-separated: plan fingerprint, then the personal-data
    #       paths the person chose to remove. A plan that needs administrator
    #       access is run under dig-admin.sh, which has already authenticated.
    #
    # Records out, NUL-terminated: <kind>\t<kb>\t<value>.
    target="${3:?app path required}"
    mode="${4:-trash}"
    case "$mode" in
        trash|permanent) ;;
        *) echo "invalid mode: $mode" >&2; exit 2 ;;
    esac
    export MOLE_DELETE_MODE="$mode"
    export MOLE_CURRENT_COMMAND=uninstall
    MOLE_UNINSTALL_WITH_DATA=0
    MOLE_UNINSTALL_FAILED_APPS=0

    dig_expected=""
    dig_selected=()
    if [ "$COMMAND" = uninstall-run ]; then
        IFS= read -r -d '' dig_expected || true
        while IFS= read -r -d '' p; do [ -n "$p" ] && dig_selected+=("$p"); done
        [ -n "$dig_expected" ] || { echo "no reviewed plan to confirm" >&2; exit 2; }
    fi

    # uninstall.sh guards main() with a BASH_SOURCE check, so sourcing only
    # defines. It turns on `set -e` and replaces the EXIT trap, as it does
    # for itself; put dig's trap back.
    source "$LIBEXEC/bin/uninstall.sh" >/dev/null 2>&1 || { echo "the uninstaller could not be loaded" >&2; exit 3; }
    trap dig_cleanup EXIT
    declare -F batch_uninstall_applications >/dev/null 2>&1 || { echo "the uninstaller is not available" >&2; exit 3; }

    # Records go to fd 3; Mole's own terminal output is discarded and its
    # errors stay on stderr.
    exec 3>&1 1>/dev/null
    emit() { printf '%s\t%s\t%s\0' "$1" "${2:-0}" "$3" >&3; }

    # The app to remove, matched by exact bundle path from Mole's own scan —
    # not by name, which `match_apps_by_name` would fuzzy-match.
    apps_file=$(scan_applications) || { echo "could not complete the application scan" >&2; exit 6; }
    DIG_TEMP_FILES+=("$apps_file" "$apps_file.inventory")
    load_applications "$apps_file" || { echo "no applications available" >&2; exit 6; }
    selected_apps=()
    for row in "${apps_data[@]}"; do
        IFS='|' read -r _ row_path _ <<< "$row"
        [ "$row_path" = "$target" ] && selected_apps+=("$row")
    done
    [ ${#selected_apps[@]} -eq 1 ] || { echo "that app is no longer installed" >&2; exit 8; }

    # Apps Mole will not remove never reach the review: report them from the
    # scan's own lists.
    eval "dig_mole_scan_app_details() $(declare -f _batch_scan_app_details | tail -n +2)"
    _batch_scan_app_details() {
        local rc=0 entry
        dig_mole_scan_app_details || rc=$?
        for entry in ${blocked_apps[@]+"${blocked_apps[@]}"}; do emit blocked 0 "${entry#*|}"; dig_reported=1; done
        for entry in ${manual_removal_apps[@]+"${manual_removal_apps[@]}"}; do emit manual 0 "$entry"; dig_reported=1; done
        return $rc
    }

    size_kb() {
        local kb=0
        if ! mole_sizing_would_ask_for_app_data "$1"; then
            kb=$(get_path_size_kb "$1" 2>/dev/null) || kb=0
        fi
        [[ "$kb" =~ ^[0-9]+$ ]] || kb=0
        printf '%s' "$kb"
    }

    # The plan, written from the same arrays Mole's prompt renders. Its
    # fingerprint covers kinds and paths (not sizes, which drift), so a run
    # refuses if what would be removed differs from what the person saw.
    dig_write_plan() {
        local out="$1" detail i=0 path note entry
        : > "$out"
        for detail in "${app_details[@]}"; do
            local app_name app_path rest encoded_system encoded_diag encoded_review
            IFS='|' read -r app_name app_path _ _ _ encoded_system _ _ _ _ encoded_diag encoded_review _ <<< "$detail"
            printf 'app\t%s\t%s\n' "${_review_app_sizes[i]:-0}" "$app_path" >> "$out"
            printf 'name\t0\t%s\n' "$app_name" >> "$out"
            if uninstall_app_is_steam_launcher "$app_path"; then
                printf 'note\t0\t%s\n' "Steam launcher only; game files managed by Steam are not included" >> "$out"
            fi
            for note in ${leftover_notes[@]+"${leftover_notes[@]}"}; do
                [[ "${note%%|*}" == "$app_path" ]] && printf 'note\t0\t%s\n' "${note#*|}" >> "$out"
            done
            while IFS= read -r path; do
                [[ -n "$path" && -e "$path" ]] && printf 'file\t%s\t%s\n' "$(size_kb "$path")" "$path" >> "$out"
            done <<< "${_review_auto_files[i]}"
            {
                decode_file_list "$encoded_system" "$app_name"
                decode_file_list "$encoded_diag" "$app_name"
                decode_file_list "$encoded_review" "$app_name"
            } 2>/dev/null | while IFS= read -r path; do
                [[ -n "$path" ]] && printf 'system\t0\t%s\n' "$path"
            done >> "$out"
            i=$((i + 1))
        done
        for path in ${_review_personal_paths[@]+"${_review_personal_paths[@]}"}; do
            printf 'data\t%s\t%s\n' "$(size_kb "$path")" "$path" >> "$out"
        done
        for entry in ${running_apps[@]+"${running_apps[@]}"}; do printf 'running\t0\t%s\n' "$entry" >> "$out"; done
        if [[ "${MOLE_DRY_RUN:-0}" != "1" ]] && { [[ ${#sudo_apps[@]} -gt 0 ]] || [[ ${#brew_cask_apps[@]} -gt 0 ]]; }; then
            printf 'admin\t0\t%s\n' "$([[ ${#brew_cask_apps[@]} -gt 0 ]] && echo homebrew || echo system)" >> "$out"
        fi
    }
    dig_fingerprint() { cut -f1,3 "$1" | shasum -a 256 | cut -d' ' -f1; }

    # Mole's prompt, replaced. Returns as the original does: 0 confirmed,
    # 2 cancelled (the plan command always cancels), 1 admin denied.
    _batch_preview_and_confirm() {
        local -a _review_original_details=("${app_details[@]}")
        local -a _review_auto_files=() _review_personal_files=() _review_app_sizes=()
        local -a _review_personal_paths=() _review_selected_paths=()
        _uninstall_prepare_data_review || return $?

        local plan_file
        plan_file=$(mktemp "${TMPDIR:-/tmp}/dig-uninstall.XXXXXX") || return 1
        DIG_TEMP_FILES+=("$plan_file")
        dig_write_plan "$plan_file" || return 1
        local fingerprint
        fingerprint=$(dig_fingerprint "$plan_file")

        if [ "$COMMAND" = uninstall-plan ]; then
            local kind kb value
            while IFS=$'\t' read -r kind kb value; do emit "$kind" "$kb" "$value"; done < "$plan_file"
            emit plan 0 "$fingerprint"
            dig_reported=1
            return 2
        fi

        if [ "$fingerprint" != "$dig_expected" ]; then
            echo "what would be removed has changed since you reviewed it" >&2
            return 5
        fi

        # Only paths Mole itself offered as personal data can be chosen.
        local chosen
        for chosen in ${dig_selected[@]+"${dig_selected[@]}"}; do
            if mole_identity_in_list "$chosen" "${_review_personal_paths[@]+"${_review_personal_paths[@]}"}"; then
                _review_selected_paths+=("$chosen")
            fi
        done
        _uninstall_apply_data_selection || return $?

        export MOLE_UNINSTALL_MODE=1
        # As Mole does: one admin session before removing. Under dig-admin.sh
        # the approval is already cached, so Mole's own request never prompts.
        if [[ "${MOLE_DRY_RUN:-0}" != "1" ]] &&
            { [[ ${#sudo_apps[@]} -gt 0 ]] || [[ ${#brew_cask_apps[@]} -gt 0 ]]; }; then
            if ! sudo -n true 2>/dev/null || ! ensure_sudo_session "Admin required to uninstall"; then
                echo "administrator access was not granted" >&2
                return 1
            fi
        fi
        return 0
    }

    # When Mole stops partway (an app's removal step fails or times out) it
    # returns before rendering its summary, though earlier apps may already be
    # gone. Report what its own lists hold at that point, so the person is
    # told what was removed rather than "did not finish".
    eval "dig_mole_execute_removals() $(declare -f _batch_execute_removals | tail -n +2)"
    _batch_execute_removals() {
        local rc=0 item
        dig_mole_execute_removals || rc=$?
        if [ $rc -ne 0 ]; then
            for item in ${success_items[@]+"${success_items[@]}"}; do emit removed 0 "$item"; done
            for item in ${failed_items[@]+"${failed_items[@]}"}; do emit failed 0 "$item"; done
            emit freed "${total_size_freed:-0}" ""
            dig_summarised=1
        fi
        return $rc
    }

    # Mole's summary, as records.
    _batch_render_summary() {
        dig_summarised=1
        local item
        for item in ${success_items[@]+"${success_items[@]}"}; do emit removed 0 "$item"; done
        for item in ${failed_items[@]+"${failed_items[@]}"}; do emit failed 0 "$item"; done
        for item in ${review_only_system_leftovers[@]+"${review_only_system_leftovers[@]}"}; do emit kept-system 0 "$item"; done
        for item in ${system_extension_warning_apps[@]+"${system_extension_warning_apps[@]}"}; do emit extension 0 "$item"; done
        for item in ${background_items_warning_apps[@]+"${background_items_warning_apps[@]}"}; do emit background 0 "$item"; done
        for item in ${running_at_uninstall_apps[@]+"${running_at_uninstall_apps[@]}"}; do emit still-running 0 "$item"; done
        emit freed "${total_size_freed:-0}" ""
    }

    if [ "$COMMAND" = uninstall-run ]; then
        log_operation_session_start "uninstall"
    fi
    rc=0
    dig_reported=0
    dig_summarised=0
    batch_uninstall_applications || rc=$?
    if [ "$COMMAND" = uninstall-plan ] && [ "$dig_reported" -eq 0 ]; then
        echo "the uninstall scan did not finish (exit $rc)" >&2
        exit 9
    fi
    if [ "$COMMAND" = uninstall-run ]; then
        log_operation_session_end "uninstall" "${files_cleaned:-0}" "${total_size_cleaned:-0}" || true
        if [ $rc -ne 0 ]; then
            # Records already emitted describe real removals: exit 10 makes dig
            # report them. Only a run that reported nothing is a plain failure.
            if [ "${dig_summarised:-0}" -eq 1 ]; then
                echo "the uninstall stopped early (exit $rc); what was removed is reported" >&2
                emit incomplete 0 "$rc"
                exit 10
            fi
            exit 9
        fi
        [ "${MOLE_UNINSTALL_FAILED_APPS:-0}" -eq 0 ] || exit 10
    fi
    ;;

slim-scan|slim-run)
    # Slimming universal apps with Mole's own slim.sh. `mo slim` lets a person
    # choose apps only in its terminal menu; without one it lists and stops.
    # dig lists them with Mole's collect_slim_candidates and runs Mole's
    # slim_one_app on the ones chosen in dig — the same per-app routine the
    # menu feeds, which slims a copy, verifies its signature and Gatekeeper
    # approval, and only then swaps it in and trashes the original.
    #
    #   slim-scan                 records: <bytes>\t<path>\t<name>\t<running>
    #   slim-run                  app paths on stdin, NUL-separated; records:
    #                             slimmed\t<bytes>\t<name> | failed\t<reason>\t<name>
    #
    # slim.sh guards main() with MOLE_TEST_MODE; it is unset again once
    # sourced, so nothing else runs in test mode.
    export MOLE_CURRENT_COMMAND=slim
    MOLE_TEST_MODE=1 source "$LIBEXEC/bin/slim.sh" >/dev/null 2>&1 \
        || { echo "the slimmer could not be loaded" >&2; exit 3; }
    unset MOLE_TEST_MODE
    trap 'cleanup >/dev/null 2>&1; dig_cleanup' EXIT
    declare -F slim_one_app >/dev/null 2>&1 || { echo "the slimmer is not available" >&2; exit 3; }

    exec 3>&1 1>/dev/null
    rc=0
    slim_preflight 2>/dev/null || rc=$?
    if [ $rc -ne 0 ]; then
        [ $rc -eq "$SLIM_EXIT_UNSUPPORTED" ] && { echo "slimming needs an Apple silicon Mac" >&2; exit 4; }
        echo "could not prepare to slim apps" >&2; exit 5
    fi
    if ! collect_slim_candidates 2>/dev/null; then
        exit 0    # nothing to slim
    fi

    if [ "$COMMAND" = slim-scan ]; then
        for ((i = 0; i < ${#SLIM_APP_PATHS[@]}; i++)); do
            running=0
            slim_app_is_running "${SLIM_APP_PATHS[i]}" && running=1
            printf '%s\t%s\t%s\t%s\0' "${SLIM_APP_BYTES[i]}" "${SLIM_APP_PATHS[i]}" "${SLIM_APP_NAMES[i]}" "$running" >&3
        done
        exit 0
    fi

    # Only apps Mole offered in this fresh scan can be slimmed.
    chosen=()
    while IFS= read -r -d '' p; do [ -n "$p" ] && chosen+=("$p"); done
    indices=()
    for ((i = 0; i < ${#SLIM_APP_PATHS[@]}; i++)); do
        for p in ${chosen[@]+"${chosen[@]}"}; do
            [ "$p" = "${SLIM_APP_PATHS[i]}" ] && { indices+=("$i"); break; }
        done
    done
    [ ${#indices[@]} -gt 0 ] || { echo "none of those apps can be slimmed now" >&2; exit 8; }

    log_operation_session_start "$MOLE_CURRENT_COMMAND"
    slim_rc=0
    for idx in "${indices[@]}"; do
        before=$total_slimmed
        failed_before=${#SLIM_FAILED_REASONS[@]}
        slim_one_app "$idx" 2>/dev/null || slim_rc=$?
        if [ "$total_slimmed" -gt "$before" ]; then
            printf 'slimmed\t%s\t%s\0' "${SLIM_APP_BYTES[idx]}" "${SLIM_APP_NAMES[idx]}" >&3
        elif [ ${#SLIM_FAILED_REASONS[@]} -gt "$failed_before" ]; then
            printf 'failed\t%s\t%s\0' "${SLIM_FAILED_REASONS[failed_before]}" "${SLIM_APP_NAMES[idx]}" >&3
        fi
        [ $slim_rc -eq 0 ] || break
    done
    log_operation_session_end "$MOLE_CURRENT_COMMAND" "$total_slimmed" "$((total_freed_bytes / 1024))" || true
    [ $slim_rc -eq 0 ] || exit 9
    ;;

*)
    echo "unknown command: $COMMAND" >&2
    exit 2
    ;;
esac
