#!/usr/bin/env bash
# Resolve a browser page to one progressive audio+video URL for Qt Multimedia.
# Audio-only formats are deliberately rejected so this action is never offered
# for music streams or audio-only pages.
set -euo pipefail

page="${1:-}"
browser="${2:-}"

case "$page" in
    http://*|https://*) ;;
    *) exit 2 ;;
esac

command -v yt-dlp >/dev/null 2>&1 || exit 127

args=(
    --no-warnings
    --no-playlist
    --no-progress
    --no-call-home
    --socket-timeout 15
    --retries 1
    --extractor-retries 1
    --format 'best[height<=1080][ext=mp4][vcodec^=avc1][acodec^=mp4a]/best[height<=1080][ext=mp4][vcodec!=none][acodec!=none]/best[height<=1080][vcodec!=none][acodec!=none]/best[vcodec!=none][acodec!=none]'
    --get-url
)

if [[ "$browser" == "zen" ]]; then
    # Zen uses a Firefox-compatible profile; yt-dlp has no separate Zen backend.
    zen_profile=""
    for profile_root in \
        "$HOME/.zen" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/zen" \
        "$HOME/.var/app/app.zen_browser.zen/.zen" \
        "$HOME/.var/app/app.zen_browser.zen/zen"; do
        [[ -d "$profile_root" ]] || continue
        candidate="$(find "$profile_root" -type f -name cookies.sqlite -printf '%T@ %h\n' 2>/dev/null \
            | sort -nr | sed -n '1s/^[^ ]* //p')"
        if [[ -n "$candidate" ]]; then
            zen_profile="$candidate"
            break
        fi
    done
    [[ -z "$zen_profile" ]] || args+=(--cookies-from-browser "firefox:$zen_profile")
elif [[ -n "$browser" ]]; then
    args+=(--cookies-from-browser "$browser")
fi

# Suppress extractor diagnostics: an empty result simply means there is no
# compatible video+audio format for this page, not a bottom-of-player error.
yt-dlp "${args[@]}" "$page" 2>/dev/null \
    | awk 'NF && /^https?:\/\// { print; exit }'
