#!/bin/bash
# Runs one command with administrator access available, without Terminal.
#
#   dig-admin.sh <executable> [arguments...]
#   stdin: first line is the administrator password — empty means "let macOS
#          ask" (Touch ID for sudo shows the system's own dialog); everything
#          after it is the command's stdin.
#
# Why a pseudo-terminal: sudo caches an approval per terminal. With no
# terminal it keys the cache to the calling process instead, so every sudo
# Mole runs from a subshell would ask again (or fail). `script` gives the
# command a private terminal as its *controlling terminal only*: stdin,
# stdout and stderr stay dig's pipes, so `[ -t 0 ]` and `[ -t 1 ]` stay false
# and nothing interactive — no menu, no confirmation prompt — is reachable.
# The terminal exists solely so one approval covers the whole run.
#
# Authentication happens once, up front, with `sudo -v`; afterwards Mole's own
# `sudo -n true` probes find the cached approval and never prompt. Exit 77
# means access was not granted, and nothing ran.

[ $# -ge 1 ] || { echo "usage: dig-admin.sh <executable> [arguments...]" >&2; exit 2; }

exec 3<&0 4>&1 5>&2
exec /usr/bin/script -q /dev/null /bin/bash -c '
    IFS= read -r password <&3 || password=""
    exec 0<&3 1>&4 2>&5 3<&- 4>&- 5>&-
    if [ -n "$password" ]; then
        printf "%s\n" "$password" | sudo -S -p "" -v >/dev/null 2>&1
    else
        sudo -S -p "" -v </dev/null >/dev/null 2>&1
    fi
    granted=$?
    password=""
    [ $granted -eq 0 ] || { echo "administrator access was not granted" >&2; exit 77; }
    exec "$@"
' dig-admin "$@" </dev/null >/dev/null 2>&1
