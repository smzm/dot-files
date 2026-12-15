#!/usr/bin/env bash
# Save the current track or video for offline use with yt-dlp, from any site
# yt-dlp supports (YouTube, SoundCloud, Bandcamp, Vimeo, Twitch, ...).
# If the page itself cannot be downloaded (a Spotify tab, for example), it
# falls back to the best match for "artist title" on YouTube, then SoundCloud.
#
# usage: download.sh <page url or empty> <search query> <dest dir>
#                    <audio|video> <format> <quality> <cookie browser or empty>
#                    <job id> [off|manual|auto] [subtitle languages] [artwork URL or path]
#
# Everything is downloaded and converted in <dest>/.partial/<job id> and only
# moved into the library when complete. Stopping the script (pause or cancel)
# keeps that folder, so the next run with the same job id continues from where
# it stopped.
#
#   audio formats: mp3 m4a opus flac wav ogg aac
#   video formats: mp4 mkv webm
#   quality:       best, or a max height such as 1080 / 720 / 480 (video only)
#
# Audio artwork is embedded in the audio file (no separate .jpg is kept).
# Video thumbnails and selected subtitles may still be saved beside video files.
#
#   subtitles:     off     none
#                  manual  the ones people made, in the selected languages
#                  auto    manual, and when there are none, matching automatic
#                          captions in the video's own language (video only)
#
# Output: yt-dlp log lines, progress lines
#   QSPROG|<done>|<total>|<estimate>|<speed>|<eta>|<video codec>
#   QSPHASE|<what it is doing, when that is not a download>
# and on success two final lines:
#   QSMETA:<one line of JSON with the searchable metadata and the chapters>
#   QSFILE:<path>

url="$1"; query="$2"; dest="$3"
kind="${4:-audio}"; fmt="${5:-mp3}"; qual="${6:-best}"; browser="${7:-}"
job="${8:-default}"
subs="${9:-auto}"; langs="${10:-en.*}"
art_source="${11:-}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v yt-dlp >/dev/null 2>&1; then
    echo "ERROR: yt-dlp is not installed" >&2
    exit 127
fi

case "$kind" in video) sub="Video" ;; *) kind="audio"; sub="Audio" ;; esac
# The single-file audio metadata path uses Mutagen for artwork and lyrics.
# Check before downloading instead of leaving a complete but unindexed file.
if [ "$kind" = "audio" ] && ! python3 -c 'import mutagen' >/dev/null 2>&1; then
    echo "ERROR: python-mutagen is required for embedded audio metadata; install it with: sudo pacman -S python-mutagen" >&2
    exit 1
fi
case "$subs" in off|manual|auto) ;; *) subs="auto" ;; esac
# Audio downloads are single-file songs. Lyrics are embedded as tags by the
# player; subtitle sidecars only apply to video downloads.
[ "$kind" = "audio" ] && subs="off"
out="$dest/$sub"
mkdir -p "$out" || { echo "ERROR: cannot create $out" >&2; exit 1; }

stage="$dest/.partial/$job"
mkdir -p "$stage" || { echo "ERROR: cannot create $stage" >&2; exit 1; }

# One writer per job: a process still shutting down keeps the lock briefly.
exec 9>"$stage/.lock"
flock -w 10 9 || { echo "ERROR: this download is still stopping, try again" >&2; exit 1; }

# A conversion that was interrupted leaves a half-written file next to its
# source. yt-dlp would take it for a finished one, so remove it.
for f in "$stage"/*."$fmt"; do
    [ -f "$f" ] || continue
    for e in webm m4a mp4 mkv opus ogg mp3 aac flac wav; do
        g="${f%.*}.$e"
        if [ "$g" != "$f" ] && [ -f "$g" ]; then rm -f -- "$f"; break; fi
    done
done

tmp="$(mktemp)"; meta="$(mktemp)"; pageurl="$(mktemp)"
trap 'rm -f "$tmp" "$meta" "$pageurl"' EXIT

# Pause or cancel (SIGTERM from the widget): stop yt-dlp and everything it
# started (ffmpeg). The partial files stay for the next run.
pid=""
cancel() {
    if [ -n "$pid" ]; then
        pkill -TERM -P "$pid" 2>/dev/null
        kill -TERM "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
    fi
    exit 143
}
trap cancel TERM INT

# Capture the artwork that was visible in the player when Download was
# pressed. Keep it in the job's partial folder so a resumed job uses the same
# cover even if the player has moved to another track in the meantime.
custom_cover="$stage/player-cover.jpg"
if [ "$kind" = "audio" ] && [ -n "$art_source" ] && [ ! -s "$custom_cover" ]; then
    art_input="$art_source"
    case "$art_source" in
        file://*)
            art_input="$(python3 - "$art_source" <<'PY'
import sys
from urllib.parse import unquote, urlparse
url = urlparse(sys.argv[1])
path = unquote(url.path)
print("//" + url.netloc + path if url.netloc else path)
PY
            )"
            ;;
        http://*|https://*|/*) ;;
        *) art_input="" ;;
    esac

    if [ -n "$art_input" ]; then
        echo "QSPHASE|Preparing the artwork currently shown in the player"
        cover_tmp="$stage/player-cover.tmp.jpg"
        if ffmpeg -v error -y -rw_timeout 10000000 -i "$art_input" -map 0:v:0 \
                -frames:v 1 -vf "scale='min(1200,iw)':'min(1200,ih)':force_original_aspect_ratio=decrease" \
                -q:v 2 "$cover_tmp" >/dev/null 2>&1 && [ -s "$cover_tmp" ]; then
            mv -f -- "$cover_tmp" "$custom_cover"
        else
            rm -f -- "$cover_tmp"
            echo "QSPHASE|The player artwork could not be read; the source thumbnail will be used"
        fi
    else
        echo "QSPHASE|The player artwork format is unavailable to the downloader; the source thumbnail will be used"
    fi
fi

args=(--no-playlist --newline --no-warnings --no-quiet --embed-metadata
      --continue --retries 10 --fragment-retries 10
      -P "$out" -P "temp:$stage"
      -o "%(artist,creator,uploader|Unknown)s - %(title)s.%(ext)s"
      --progress-template "download:QSPROG|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.vcodec)s"
      --print-to-file after_move:filepath "$tmp"
      --print-to-file "after_move:%(webpage_url)s" "$pageurl"
      --print-to-file "after_move:%(.{title,artist,creator,album,genre,tags,categories,uploader,channel,description,upload_date,release_year,language,track,view_count,duration,extractor_key,webpage_url,chapters})j" "$meta")

# Tags and chapters are embedded in the media file. Audio thumbnails are
# downloaded temporarily by yt-dlp and embedded, but never written beside
# the song. Video keeps its existing sidecar-thumbnail behavior.
args+=(--embed-chapters --convert-thumbnails jpg)
[ "$kind" = "video" ] && args+=(--write-thumbnail)

# Log in with the browser's cookies (age limits, private or members-only media)
cookie_args=()
[ -n "$browser" ] && cookie_args=(--cookies-from-browser "$browser")
args+=("${cookie_args[@]}")

if [ "$kind" = "video" ]; then
    sort=""
    case "$qual" in ''|best) ;; *) sort="res:$qual" ;; esac
    case "$fmt" in
        mp4)  sort="${sort:+$sort,}vcodec:h264,acodec:aac" ;;
        webm) sort="${sort:+$sort,}vcodec:vp9,acodec:opus" ;;
    esac
    args+=(-f "bv*+ba/b" --merge-output-format "$fmt")
    [ -n "$sort" ] && args+=(-S "$sort")
    # Single-file sources keep their own container unless remuxed
    case "$fmt" in mp4|mkv) args+=(--remux-video "$fmt" --embed-thumbnail) ;; esac
else
    args+=(-f "bestaudio/best" -x --audio-format "$fmt" --audio-quality 0)
    args+=(--embed-thumbnail)
fi

run() {
    : > "$tmp"; : > "$meta"; : > "$pageurl"
    # In the background and waited for, so a cancel is handled at once
    yt-dlp "${args[@]}" "$1" &
    pid=$!
    wait "$pid"
    local rc=$?
    pid=""
    return $rc
}

# Data already on disk means the source works and only the transfer broke:
# keep it for a resume instead of searching for another source.
started() { compgen -G "$stage/*.part" >/dev/null; }

# ---- subtitles ---------------------------------------------------------
# Fetched after the media is saved, in calls of their own. yt-dlp counts a
# failed subtitle download (YouTube answers HTTP 429 now and then) as an
# error of the whole download, and the media must never be lost to that.
#
# The first call also lists what the video offers (--list-subs), which tells
# whether a second one is worth it.

sdir=""; sublog=""; stem=""; page=""

subs_call() {
    : > "$sublog"
    yt-dlp --skip-download --no-playlist --no-warnings --ignore-errors --newline \
        --sleep-subtitles 1 --convert-subs srt \
        -P "$sdir" -P "temp:$sdir" -o "${stem//\%/%%}.%(ext)s" \
        "${cookie_args[@]}" "$@" "$page" >"$sublog" 2>&1 &
    pid=$!
    wait "$pid"
    pid=""
}

have_subs() {
    [ -n "$(find "$sdir" -maxdepth 1 -type f \( -name '*.srt' -o -name '*.vtt' \) -print -quit 2>/dev/null)" ]
}

# Language codes of one table in the log: "subtitles" or "automatic captions"
sub_codes() {
    awk -v want="$1" '
        /^\[info\] Available / { on = (index($0, "Available " want " for ") > 0); next }
        /^\[/ || /^[^ ]+ has no / { on = 0; next }
        on && NF > 0 && $1 != "Language" { print $1 }
    ' "$sublog"
}

fetch_subtitles() {
    local file="$1" name lopt=() auto
    page="$2"
    [ -n "$page" ] || return 0

    name="${file##*/}"; stem="${name%.*}"
    sdir="$stage/subs"; sublog="$stage/subs.log"
    rm -rf -- "$sdir"; mkdir -p -- "$sdir" || return 0
    echo "QSPHASE|Fetching subtitles"

    [ -n "$langs" ] && lopt=(--sub-langs "$langs")
    subs_call --list-subs --no-simulate --write-subs "${lopt[@]}"
    auto="$(sub_codes "automatic captions")"

    # Respect the language selection: do not silently replace a requested
    # language with an unrelated subtitle track just because it is available.
    # If no matching manual track was saved, try matching automatic captions.
    if ! have_subs && [ "$subs" = auto ] && [ "$kind" = video ] \
            && printf '%s\n' "$auto" | grep -q -- '-orig$'; then
        subs_call --write-auto-subs "${lopt[@]}"
    fi

    find "$sdir" -maxdepth 1 -type f \( -name '*.srt' -o -name '*.vtt' \) \
        -exec mv -f -- {} "$out"/ \; 2>/dev/null
    return 0
}

ok=1
case "$url" in
    http://*|https://*)
        echo "QSPHASE|Connecting to the original page"
        run "$url" && ok=0
        ;;
esac

if [ "$ok" -ne 0 ] && [ -n "$query" ] && { [ -z "$url" ] || ! started; }; then
    echo "QSPHASE|Searching for a matching audio or video upload"
    run "ytsearch1:$query" && ok=0
    if [ "$ok" -ne 0 ] && ! started; then
        echo "QSPHASE|Trying another source"
        run "scsearch1:$query" && ok=0
    fi
fi

if [ "$ok" -eq 0 ]; then
    file="$(tail -n 1 "$tmp")"
    echo "QSPHASE|Finishing the media file and embedding its metadata"

    # yt-dlp embeds the source's thumbnail as a fallback. When the player had
    # artwork of its own, replace that image with the captured player artwork.
    if [ "$kind" = "audio" ] && [ -n "$file" ]; then
        if [ -s "$custom_cover" ]; then
            echo "QSPHASE|Embedding the player artwork into the audio file"
            python3 "$script_dir/audio-metadata.py" "$file" "$custom_cover" || exit 1
        fi

        # Clean companions left by older versions of this downloader. New
        # audio downloads keep their cover and metadata in the audio file.
        base="${file%.*}"
        for ext in jpg jpeg png webp srt vtt; do
            rm -f -- "$base.$ext"
            for sidecar in "$base".*."$ext"; do
                [ ! -f "$sidecar" ] || rm -f -- "$sidecar"
            done
        done
    fi

    if [ "$subs" != off ] && [ -n "$file" ]; then
        fetch_subtitles "$file" "$(tail -n 1 "$pageurl")"
    fi
    echo "QSPHASE|Saving the finished file to your library"
    printf 'QSMETA:%s\n' "$(tail -n 1 "$meta")"
    [ -n "$file" ] && printf 'QSFILE:%s\n' "$file"
    rm -rf -- "$stage"
    rmdir -- "$dest/.partial" 2>/dev/null
    exit 0
fi
exit 1
