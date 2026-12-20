#!/usr/bin/env bash
# Remove only disposable Quickshell cache/scratch data. Persistent settings,
# notes, scheduler data, password-store entries, downloads and backups remain.
set -euo pipefail

case "${1:-}" in
    ""|--yes) ;;
    -h|--help)
        printf 'Usage: %s [--yes]\n' "$0"
        printf 'Removes %s/quickshell (cache and temporary scratch files).\n' \
            "${XDG_CACHE_HOME:-$HOME/.cache}"
        exit 0
        ;;
    *)
        printf 'Unknown argument: %s\nUsage: %s [--yes]\n' "$1" "$0" >&2
        exit 2
        ;;
esac

cache_home="${XDG_CACHE_HOME:-$HOME/.cache}"
target="${cache_home%/}/quickshell"

if [[ -L "$target" ]]; then
    printf 'Refusing to remove a symlink: %s\n' "$target" >&2
    exit 1
fi
if [[ ! -d "$target" ]]; then
    printf 'No Quickshell cache directory exists: %s\n' "$target"
    exit 0
fi

printf 'This removes disposable Quickshell cache and scratch data only:\n  %s\n' "$target"
printf 'Favicon and media caches will be fetched/generated again when needed.\n'
printf 'Close Quickshell first so active cache writes are not interrupted.\n'

if [[ "${1:-}" != "--yes" ]]; then
    read -r -p 'Remove this folder? [y/N] ' answer
    case "$answer" in
        y|Y|yes|YES) ;;
        *) printf 'Cancelled.\n'; exit 0 ;;
    esac
fi

rm -rf -- "$target"
printf 'Removed %s\n' "$target"
