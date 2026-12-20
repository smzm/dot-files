#!/usr/bin/env bash
# Fetch lyrics from LRCLIB (https://lrclib.net) and cache them on disk, so a
# track only ever hits the network once and works offline afterwards.
#
# usage: lyrics.sh <key> <cache dir> <artist> <title> <album> <duration seconds>
#
# Output: first line "KEY:<key>" (so the shell can ignore stale answers),
# then the raw LRCLIB JSON (one object, or an array from the search fallback).
# No second line means nothing was found.

key="$1"; cache="$2"; artist="$3"; title="$4"; album="$5"; dur="$6"
api="${LRCLIB_API:-https://lrclib.net/api}"

printf 'KEY:%s\n' "$key"
mkdir -p "$cache" || exit 0

id="$(printf '%s' "$artist|$title|$dur" | sha1sum | cut -d' ' -f1)"
file="$cache/$id.json"

if [ -s "$file" ]; then
    cat "$file"
    exit 0
fi

command -v curl >/dev/null 2>&1 || exit 0

get() {
    curl -fsS --max-time 8 -A "quickshell-media-widget" -G "$@" 2>/dev/null
}

# 1. exact lookup
out="$(get "$api/get" \
    --data-urlencode "artist_name=$artist" \
    --data-urlencode "track_name=$title" \
    --data-urlencode "album_name=$album" \
    --data-urlencode "duration=$dur")"

# 2. fuzzy search by fields, then by free text
if [ -z "$out" ]; then
    out="$(get "$api/search" \
        --data-urlencode "artist_name=$artist" \
        --data-urlencode "track_name=$title")"
fi
if [ -z "$out" ] || [ "$out" = "[]" ]; then
    out="$(get "$api/search" --data-urlencode "q=$artist $title")"
fi

if [ -n "$out" ] && [ "$out" != "[]" ]; then
    printf '%s' "$out" > "$file.tmp" && mv "$file.tmp" "$file"
    printf '%s\n' "$out"
fi
exit 0
