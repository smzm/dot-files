#!/usr/bin/env bash
# Save the current track or video for offline use with yt-dlp, from any site
# yt-dlp supports (YouTube, SoundCloud, Bandcamp, Vimeo, Twitch, ...).
# If the page itself cannot be downloaded (a Spotify tab, for example), it
# falls back to the best match for "artist title" on YouTube, then SoundCloud.
#
# usage: download.sh <page url or empty> <search query> <dest dir>
#                    <audio|video> <format> <quality> <cookie browser or empty>
#                    <job id>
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
# Output: yt-dlp log lines, progress lines
#   QSPROG|<done>|<total>|<estimate>|<speed>|<eta>|<video codec>
# and on success two final lines:
#   QSMETA:<one line of JSON with the searchable metadata>
#   QSFILE:<path>

url="$1"; query="$2"; dest="$3"
kind="${4:-audio}"; fmt="${5:-mp3}"; qual="${6:-best}"; browser="${7:-}"
job="${8:-default}"

if ! command -v yt-dlp >/dev/null 2>&1; then
    echo "ERROR: yt-dlp is not installed" >&2
    exit 127
fi

case "$kind" in video) sub="Video" ;; *) kind="audio"; sub="Audio" ;; esac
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

tmp="$(mktemp)"; meta="$(mktemp)"
trap 'rm -f "$tmp" "$meta"' EXIT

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

args=(--no-playlist --newline --no-warnings --no-quiet --embed-metadata
      --continue --retries 10 --fragment-retries 10
      -P "$out" -P "temp:$stage" -P "infojson:$stage"
      -o "%(artist,creator,uploader|Unknown)s - %(title)s.%(ext)s"
      --progress-template "download:QSPROG|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.vcodec)s"
      --print-to-file after_move:filepath "$tmp"
      --print-to-file "after_move:%(.{title,artist,creator,album,genre,tags,categories,uploader,channel,description,upload_date,release_year,language,track,view_count,duration,extractor_key,webpage_url})j" "$meta")

# Keep all the metadata: tags go into the file itself, chapters too, and
# the complete record is saved next to it as "<name>.info.json".
args+=(--embed-chapters --write-info-json)

# Log in with the browser's cookies (age limits, private or members-only media)
[ -n "$browser" ] && args+=(--cookies-from-browser "$browser")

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
    case "$fmt" in mp4|mkv) args+=(--remux-video "$fmt" --convert-thumbnails jpg --embed-thumbnail) ;; esac
else
    args+=(-f "bestaudio/best" -x --audio-format "$fmt" --audio-quality 0)
    case "$fmt" in mp3|m4a) args+=(--convert-thumbnails jpg --embed-thumbnail) ;; esac
fi

run() {
    : > "$tmp"; : > "$meta"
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

ok=1
case "$url" in
    http://*|https://*) run "$url" && ok=0 ;;
esac

if [ "$ok" -ne 0 ] && [ -n "$query" ] && { [ -z "$url" ] || ! started; }; then
    run "ytsearch1:$query" && ok=0
    [ "$ok" -ne 0 ] && ! started && run "scsearch1:$query" && ok=0
fi

if [ "$ok" -eq 0 ]; then
    file="$(tail -n 1 "$tmp")"
    printf 'QSMETA:%s\n' "$(tail -n 1 "$meta")"
    [ -n "$file" ] && printf 'QSFILE:%s\n' "$file"
    mv -f -- "$stage"/*.info.json "$out"/ 2>/dev/null
    rm -rf -- "$stage"
    rmdir -- "$dest/.partial" 2>/dev/null
    exit 0
fi
exit 1
