#!/usr/bin/env python3
"""Streams for the feed reader's YouTube player.

  yt-stream.py resolve <video id>   qualities, chapters and subtitle tracks
  yt-stream.py subtitle <url>       the text of one subtitle track

Answers with one line of JSON. Needs yt-dlp (and Deno for YouTube).
Set QS_YT_BROWSER (e.g. "firefox") if YouTube asks you to sign in.
"""
import json
import os
import re
import subprocess
import sys
import urllib.parse
import urllib.request

PROTOCOLS = ("https", "m3u8_native", "m3u8")


def usable(f):
    return bool(f.get("url")) and f.get("protocol") in PROTOCOLS and f.get("ext") != "mhtml"


def codec_rank(f):
    codec = str(f.get("vcodec") or "")
    return 2 if codec.startswith("avc") else 1 if codec.startswith(("vp9", "vp09")) else 0


def audio_rank(f):
    return (f.get("language_preference") or -1,      # the original, not a dub
            "drc" not in str(f.get("format_id")),
            str(f.get("acodec") or "").startswith("mp4a"),
            f.get("abr") or f.get("tbr") or 0)


def qualities(formats):
    """One entry per resolution. A single stream with sound is preferred;
    otherwise the picture is paired with the best audio-only stream."""
    ok = [f for f in formats or [] if usable(f)]
    sound = [f for f in ok if f.get("vcodec") == "none" and f.get("acodec") != "none"]
    best_sound = max(sound, key=audio_rank)["url"] if sound else ""
    by_height = {}
    for f in ok:
        if f.get("vcodec") == "none" or not f.get("height"):
            continue
        muxed = f.get("acodec") != "none"
        if not muxed and not best_sound:
            continue
        # The short side, so a vertical Short is not called "1920p".
        height = min(f["height"], f.get("width") or f["height"])
        rank = (f.get("language_preference") or -1, muxed, codec_rank(f),
                f.get("protocol") == "https", f.get("tbr") or 0)
        if height not in by_height or rank > by_height[height][0]:
            fps = round(f.get("fps") or 0)
            by_height[height] = (rank, {
                "height": height,
                "label": "%dp%s" % (height, fps if fps > 30 else ""),
                "video": f["url"],
                "audio": "" if muxed else best_sound,
            })
    return [by_height[h][1] for h in sorted(by_height, reverse=True)]


def subtitle_tracks(info):
    """Every track made by people, plus automatic captions in the video's own
    language and English (not the hundred machine translations)."""
    def vtt(entries):
        return next((e for e in entries or [] if e.get("ext") == "vtt" and e.get("url")), None)

    tracks = []
    for code, entries in (info.get("subtitles") or {}).items():
        e = vtt(entries)
        if e and code != "live_chat":
            tracks.append({"code": code, "name": e.get("name") or code, "auto": False, "url": e["url"]})
    have = {t["code"] for t in tracks}
    auto = info.get("automatic_captions") or {}
    wanted = [c for c in auto if c.endswith("-orig")]
    if "en" in auto and "en-orig" not in auto:
        wanted.append("en")
    for code in wanted:
        e = vtt(auto[code])
        if e and code.replace("-orig", "") not in have:
            name = (e.get("name") or code).replace(" (Original)", "")
            tracks.append({"code": code, "name": name + " (auto)", "auto": True, "url": e["url"]})
    return tracks


def resolve(vid):
    if not re.fullmatch(r"[A-Za-z0-9_-]{11}", vid):
        return {"ok": False, "error": "Not a YouTube video"}
    cmd = ["yt-dlp", "-J", "--no-playlist", "--no-warnings"]
    if os.environ.get("QS_YT_BROWSER"):
        cmd += ["--cookies-from-browser", os.environ["QS_YT_BROWSER"]]
    try:
        done = subprocess.run(cmd + ["--", "https://www.youtube.com/watch?v=" + vid],
                              capture_output=True, text=True, timeout=75)
    except FileNotFoundError:
        return {"ok": False, "error": "Install yt-dlp to watch here"}
    except subprocess.TimeoutExpired:
        return {"ok": False, "error": "YouTube took too long to answer"}
    if done.returncode != 0:
        lines = done.stderr.strip().splitlines() or ["yt-dlp failed"]
        return {"ok": False, "error": lines[-1].replace("ERROR: ", "")[:200]}
    try:
        info = json.loads(done.stdout)
    except ValueError:
        return {"ok": False, "error": "yt-dlp gave an unreadable answer"}
    found = qualities(info.get("formats"))
    if not found:
        return {"ok": False, "error": "No playable stream. Update yt-dlp and check Deno is installed"}
    return {"ok": True, "duration": info.get("duration") or 0, "qualities": found,
            "chapters": info.get("chapters") or [], "subtitles": subtitle_tracks(info)}


def subtitle(url):
    parts = urllib.parse.urlsplit(url)
    host = parts.hostname or ""
    if parts.scheme != "https" or not (host == "youtube.com" or host.endswith((".youtube.com", ".googlevideo.com"))):
        return {"ok": False, "error": "Not a YouTube subtitle address"}
    try:
        with urllib.request.urlopen(url, timeout=20) as r:
            return {"ok": True, "text": r.read(4_000_000).decode("utf-8", "replace")}
    except OSError as e:
        return {"ok": False, "error": "Could not load subtitles: %s" % e}


def main(argv):
    if len(argv) != 2 or argv[0] not in ("resolve", "subtitle"):
        print(__doc__, file=sys.stderr)
        return 2
    result = resolve(argv[1]) if argv[0] == "resolve" else subtitle(argv[1])
    result["key"] = argv[1]
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
