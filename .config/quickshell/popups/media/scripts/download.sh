#!/usr/bin/env bash
# Save the current track or video for offline use with yt-dlp, from any site
# yt-dlp supports (YouTube, SoundCloud, Bandcamp, Vimeo, Twitch, ...).
#
# The media is taken from the thing that is playing, in this order:
#   1. the site's own API (resolve.py), when it has a resolver for the site
#      (Radio Javan, Castbox): the same direct file the site's player streams
#   2. yt-dlp's extractor for the page address
# If neither works (a Spotify tab, for example), a similar upload on YouTube,
# then SoundCloud, is a different file from the one that was chosen, so it is
# only searched for when <allow similar> is "yes". Otherwise the script prints
# QSASK|<why> and exits with status 3, and the widget asks the person.
#
# X / Twitter post links (x.com, twitter.com and common mirrors) are handled
# by yt-dlp's twitter extractor; see is_x_address below.
#
# usage: download.sh <page url or empty> <search query> <dest dir>
#                    <audio|video> <format> <quality> <cookie browser or empty>
#                    <job id> [off|manual|auto] [subtitle languages] [artwork URL or path]
#                    [allow similar: yes|no] [home page the player reported, if no track page]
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
# Video thumbnails are saved beside video files. Selected subtitles can be
# saved as standalone sidecar files, or embedded in the video as soft tracks
# (with a copy kept beside it for the offline player).
#
#   subtitles:     off     none
#                  file    the selected subtitles as files beside the video
#                  attach  the selected subtitles attached to the video
#                  manual / auto   older settings, treated as attach
#
# Output: yt-dlp log lines, progress lines
#   QSPROG|<done>|<total>|<estimate>|<speed>|<eta>|<video codec>
#   QSPHASE|<what it is doing, when that is not a download>
#   QSASK|<why the page could not be downloaded>   (then exit 3, nothing else is tried)
# and on success two final lines:
#   QSMETA:<one line of JSON with the searchable metadata and the chapters>
#   QSFILE:<path>

url="$1"; query="$2"; dest="$3"
kind="${4:-audio}"; fmt="${5:-mp3}"; qual="${6:-best}"; browser="${7:-}"
job="${8:-default}"
subs="${9:-attach}"; langs="${10:-en.*}"
art_source="${11:-}"
allow_similar="${12:-no}"; site="${13:-}"
spotify_source="${14:-no}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Keep disposable command metadata files in the one Quickshell cache folder.
# Download partials are intentionally kept in the user's selected download
# directory so paused jobs can resume; only mktemp scratch files use TMPDIR.
cache_home="${XDG_CACHE_HOME:-${HOME}/.cache}"
app_tmp="${cache_home%/}/quickshell/tmp"
if mkdir -p -- "$app_tmp" 2>/dev/null; then
    chmod 700 -- "$app_tmp" 2>/dev/null || true
    TMPDIR="$app_tmp"
fi
export TMPDIR

is_spotify_address() {
    case "${1,,}" in
        spotify:*|http://spotify.com/*|https://spotify.com/*|http://www.spotify.com/*|https://www.spotify.com/*|http://open.spotify.com/*|https://open.spotify.com/*)
            return 0 ;;
    esac
    return 1
}


# X (formerly Twitter). yt-dlp's "twitter" extractor handles x.com and
# twitter.com post links, but the player may report a mobile or third-party
# mirror (fxtwitter, vxtwitter, ...), which yt-dlp does not know, so those are
# rewritten to x.com first.
is_x_address() {
    case "${1,,}" in
        http://x.com/*|https://x.com/*|http://www.x.com/*|https://www.x.com/*|\
        http://mobile.x.com/*|https://mobile.x.com/*|\
        http://twitter.com/*|https://twitter.com/*|http://www.twitter.com/*|https://www.twitter.com/*|\
        http://mobile.twitter.com/*|https://mobile.twitter.com/*|\
        http://fxtwitter.com/*|https://fxtwitter.com/*|http://vxtwitter.com/*|https://vxtwitter.com/*|\
        http://fixupx.com/*|https://fixupx.com/*|http://fixvx.com/*|https://fixvx.com/*|\
        http://nitter.net/*|https://nitter.net/*|http://twittpr.com/*|https://twittpr.com/*)
            return 0 ;;
    esac
    return 1
}

normalize_x_address() {
    python3 -I - "$1" <<'PY'
import sys
from urllib.parse import urlparse, urlunparse
u = urlparse(sys.argv[1])
print(urlunparse(("https", "x.com", u.path, "", u.query, "")) if u.path else sys.argv[1])
PY
}

# True when the path names one post, broadcast or Space that yt-dlp can open.
# The timeline, a profile or search have a video playing in them, but no
# address that says which one.
x_address_has_media() {
    local path
    path="$(python3 -I -c 'import sys; from urllib.parse import urlparse; print(urlparse(sys.argv[1]).path)' "$1")"
    case "$path" in
        */status/[0-9]*|*/statuses/[0-9]*|/i/status/*|/i/web/status/*|/i/broadcasts/*|/i/spaces/*|/i/videos/*|/i/bookmarks/*)
            return 0 ;;
    esac
    return 1
}

x_source="no"
if is_x_address "$url"; then
    x_source="yes"
    url="$(normalize_x_address "$url")"
elif is_x_address "$site"; then
    x_source="yes"
fi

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
case "$subs" in off|file|attach) ;; *) subs="attach" ;; esac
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

# A post can hold several videos (a playlist for yt-dlp, which --no-playlist
# does not cover). The player cannot say which one is playing, so take the
# first; a /video/N link already selects its own. Titles of posts are the
# text of the post, so keep the file name short.
if [ "$x_source" = yes ]; then
    args+=(--playlist-items 1 --trim-filenames 150)
fi

# Log in with the browser's cookies (age limits, private or members-only media)
cookie_args=()
cookie_spec=""
cookie_specs=()
cookie_missing=""
if [ -n "$browser" ]; then
    # <browser> is the player's identity (dbus name|desktop entry|name). The
    # helper finds the process that owns it and the profile that process has
    # open, so any Firefox- or Chromium-based browser works. For Firefox/Zen it
    # also snapshots the live cookie DB (including its WAL) and lists fallback
    # login containers, tried below only if a site rejects the first one.
    cookie_out="$(python3 -I "$script_dir/cookie-spec.py" --candidates "$browser" "$url" "$site" 2>/dev/null)"
    cookie_first="${cookie_out%%$'\n'*}"
    cookie_spec="${cookie_first%%$'\t'*}"
    if [ "$cookie_first" = "$cookie_spec" ]; then
        cookie_note=""
    else
        cookie_note="${cookie_first#*$'\t'}"
    fi
    if [ -n "$cookie_spec" ]; then
        cookie_specs=("$cookie_spec")
        if [[ "$cookie_out" == *$'\n'* ]]; then
            while IFS= read -r line; do
                line="${line%$'\r'}"
                [ -n "$line" ] && [ "$line" != "$cookie_spec" ] && cookie_specs+=("$line")
            done <<< "${cookie_out#*$'\n'}"
        fi
        echo "QSPHASE|Using the browser login: $cookie_note"
        cookie_args=(--cookies-from-browser "$cookie_spec")
        browser="${cookie_spec%%:*}"
    else
        echo "QSPHASE|No browser login used: ${cookie_note:-no browser found}"
        cookie_missing="$cookie_note"
        browser=""
    fi
fi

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
    yt-dlp "${args[@]}" "${cookie_args[@]}" "$@" 2> >(tee "$stage/ytdlp.err" >&2) &
    pid=$!
    wait "$pid"
    local rc=$?
    pid=""
    return $rc
}

cookie_login_failed() {
    [ -s "$stage/ytdlp.err" ] || return 1
    sed 's/\x1b\[[0-9;]*m//g' "$stage/ytdlp.err" 2>/dev/null | grep -qiE \
        'sign in to confirm|not a bot|login required|please log in|private video|members-only|members only|cookies are no longer valid|rotated in the browser|use --cookies|authentication'
}

# Sites such as YouTube reject a container's cookies when the page's tab has
# not been written to the session file yet. Try the other container logins
# only for an authentication failure; any other error is reported as-is.
run_with_cookie_login() {
    local rc=0 alternative
    run "$@" || rc=$?
    if [ "$rc" -eq 0 ]; then
        return 0
    fi
    if [ "${#cookie_specs[@]}" -le 1 ] || started || ! cookie_login_failed; then
        return "$rc"
    fi
    for alternative in "${cookie_specs[@]}"; do
        [ "$alternative" = "$cookie_spec" ] && continue
        echo "QSPHASE|That browser login was refused, trying the login of another open tab/workspace"
        cookie_spec="$alternative"
        cookie_args=(--cookies-from-browser "$alternative")
        rc=0
        run "$@" || rc=$?
        if [ "$rc" -eq 0 ]; then
            return 0
        fi
        if started || ! cookie_login_failed; then
            return "$rc"
        fi
    done
    return "$rc"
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
fetched_subs=()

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

fetch_subtitles() {
    local file="$1" name lopt=() auto_codes f base
    page="$2"
    [ -n "$page" ] || return 0

    name="${file##*/}"; stem="${name%.*}"
    sdir="$stage/subs"; sublog="$stage/subs.log"
    rm -rf -- "$sdir"; mkdir -p -- "$sdir" || return 0
    fetched_subs=()
    echo "QSPHASE|Fetching subtitles"

    [ -n "$langs" ] && lopt=(--sub-langs "$langs")
    # This pass lists both tables and downloads any matching manual subtitles.
    subs_call --list-subs --no-simulate --write-subs "${lopt[@]}"

    # Add matching automatic captions only where no manual track for that
    # language was offered. The helper uses the same table parsing and track
    # grouping as the download sheet, so a mixed manual+auto choice works.
    auto_codes="$(python3 -I "$script_dir/subtitle-tracks.py" \
        --auto-codes-from-log "$sublog" "$langs" 2>/dev/null)"
    if [ -n "$auto_codes" ]; then
        subs_call --write-auto-subs --sub-langs "$auto_codes"
    fi

    while IFS= read -r f; do
        [ -f "$f" ] || continue
        base="${f##*/}"
        if mv -f -- "$f" "$out/$base"; then
            fetched_subs+=("$out/$base")
        fi
    done < <(find "$sdir" -maxdepth 1 -type f \( -name '*.srt' -o -name '*.vtt' \) -print | sort)
    return 0
}

# ---- where the media comes from -----------------------------------------
# 1. The site's own API. resolve.py lists the direct links, best quality first,
#    as yt-dlp info files ("attempts"; several per link, each with another set
#    of request headers, the plain one first). They are tried in order until a
#    real download works, so yt-dlp downloads the file with the same progress,
#    resume, conversion and tagging as anything else. It exits 2 for a site it
#    does not know, which costs nothing and sends the page on to yt-dlp's own
#    extractors.
resolve_error=""
attempts="$stage/attempts"

resolve_direct() {
    [ -n "$url" ] || [ -n "$site" ] || return 1
    local log="$stage/resolve.log" rc f first=1
    rm -rf -- "$attempts"
    python3 -I "$script_dir/resolve.py" --out-dir "$attempts" --kind "$kind" \
        --url "$url" --site "$site" --query "$query" 2>"$log" &
    pid=$!
    wait "$pid"
    rc=$?
    pid=""
    case "$rc" in
        0) ;;
        1) resolve_error="$(sed -n 's/^ERROR: //p' "$log" | tail -n 1)"; return 1 ;;
        *) return 1 ;;
    esac

    for f in "$attempts"/attempt-*.json; do
        [ -f "$f" ] || continue
        [ "$first" -eq 1 ] || echo "QSPHASE|The site refused that request, trying the same file another way"
        first=0
        run --load-info-json "$f" && return 0
        # Data on disk means the link works and only the transfer broke:
        # stop here so a resume continues it.
        started && return 1
    done
    return 1
}

ok=1
if [ "$spotify_source" = yes ] || is_spotify_address "$url" || is_spotify_address "$site"; then
    # Spotify's official platform provides metadata/playback integrations, not
    # downloadable audio files. Do not send Spotify URLs to a generic extractor.
    resolve_error="Spotify does not provide a third-party audio-file download endpoint; offline listening is handled inside the official Spotify app."
elif [ "$x_source" = yes ] && ! x_address_has_media "$url"; then
    # e.g. the home timeline: a video is playing, but the address does not
    # say which post it belongs to.
    resolve_error="X reports only the page you are on, not the post that is playing. Open the post itself (click its time stamp or the post) and download from there."
elif resolve_direct; then
    ok=0
elif ! started; then
    # 2. yt-dlp's extractor for the page itself
    case "$url" in
        http://*|https://*)
            if [ "$x_source" = yes ]; then
                echo "QSPHASE|Connecting to the post on X"
            else
                echo "QSPHASE|Connecting to the original page"
            fi
            run_with_cookie_login "$url" && ok=0
            ;;
    esac
    if [ "$ok" -ne 0 ] && [ "$x_source" = yes ] && ! started; then
        sleep 0.3
        real="$(sed -n 's/^ERROR: //p' "$stage/ytdlp.err" 2>/dev/null | tail -n 1 | sed 's/\x1b\[[0-9;]*m//g' | cut -c1-200)"
        shopt -s nocasematch
        if [[ "$real" == *"unsupported browser"* || "$real" == *"cookies database"* || "$real" == *"keyring"* || "$real" == *"could not copy"* ]]; then
            resolve_error="X did not give up this video: yt-dlp could not read the browser's login ($real). Close the browser or use Firefox, then try again."
        elif [[ "$real" == *"age"* || "$real" == *"nsfw"* || "$real" == *"sensitive"* || "$real" == *"adult"* || "$real" == *"protected"* || "$real" == *"log in"* || "$real" == *"login"* || "$real" == *"authorized"* || "$real" == *"cookies"* ]]; then
            if [ -z "$browser" ]; then
                if [ -n "$cookie_missing" ]; then
                    resolve_error="X did not give up this video: it needs a logged-in account, and no browser login could be used ($cookie_missing). Play it in a browser that is running and logged in to X, then try again. yt-dlp said: $real"
                else
                    resolve_error="X did not give up this video: it needs a logged-in account. Turn on \"Use browser login\" in the download sheet (and be logged in to X in that browser), then try again. yt-dlp said: $real"
                fi
            else
                resolve_error="X did not give up this video even with the browser login ($cookie_spec). Check you are logged in to X in that browser profile and that your X account allows sensitive media (Settings > Privacy and safety > Content you see). yt-dlp said: $real"
            fi
        elif [[ "$real" == *"no video could be found"* ]]; then
            # yt-dlp finds no video attached to this exact post. Usually the
            # video sits in a quoted or replied-to post, the post only has an
            # image or link card, or X hides the media from logged-out visitors.
            if [ -z "$browser" ]; then
                resolve_error="X did not give up a video for this post${cookie_missing:+ (no browser login could be used: $cookie_missing)}. It may have no video (only an image or link), the video may belong to a quoted or replied-to post (open that one and download from there), or X may hide it from visitors who are not logged in: turn on \"Use browser login\" in the download sheet and try again. yt-dlp said: $real"
            else
                resolve_error="X did not give up a video for this post even with the browser login ($cookie_spec). It may have no video, or the video may belong to a quoted or replied-to post (open that one and download from there). If it should have one, update yt-dlp (yt-dlp -U, or your package manager). yt-dlp said: $real"
            fi
        elif [ -n "$real" ]; then
            resolve_error="X did not give up this video. yt-dlp said: $real"
        else
            resolve_error="X did not give up this video. yt-dlp may be out of date (run: yt-dlp -U, or update the package)."
        fi
        shopt -u nocasematch
    fi
fi

# 3. A similar upload elsewhere is another file than the one that was chosen
#    (a live cut, a remix, a re-upload), so it is only searched for when the
#    person said yes. Until then the widget is asked, and nothing is tried.
if [ "$ok" -ne 0 ] && [ "$x_source" = yes ] && ! started; then
    # The text of a post is not a title worth searching YouTube for.
    echo "ERROR: ${resolve_error:-X did not give up this video.}" >&2
    exit 1
fi
if [ "$ok" -ne 0 ] && [ -n "$query" ] && ! started; then
    if [ "$allow_similar" = yes ]; then
        echo "QSPHASE|Searching for a matching audio or video upload"
        run_with_cookie_login "ytsearch1:$query" && ok=0
        if [ "$ok" -ne 0 ] && ! started; then
            echo "QSPHASE|Trying another source"
            run_with_cookie_login "scsearch1:$query" && ok=0
        fi
    else
        echo "QSASK|$resolve_error"
        exit 3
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
        if [ "$kind" = "video" ] && [ "$subs" = "attach" ] \
                && [ "${#fetched_subs[@]}" -gt 0 ] && [ -f "$file" ]; then
            echo "QSPHASE|Attaching the selected subtitles to the video"
            python3 -I "$script_dir/embed-subtitles.py" "$file" "${fetched_subs[@]}" \
                || echo "WARN: the subtitles could not be attached; they remain beside the video" >&2
        fi
    fi
    echo "QSPHASE|Saving the finished file to your library"
    printf 'QSMETA:%s\n' "$(tail -n 1 "$meta")"
    [ -n "$file" ] && printf 'QSFILE:%s\n' "$file"
    rm -rf -- "$stage"
    rmdir -- "$dest/.partial" 2>/dev/null
    exit 0
fi
exit 1
