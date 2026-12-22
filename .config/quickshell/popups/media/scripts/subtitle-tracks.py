#!/usr/bin/env python3
"""List (or select from a yt-dlp log) the subtitles a media page really offers.

usage:
  subtitle-tracks.py <page url> <site url> <browser identity>
      stdout: one line of JSON: {"tracks":[{"code","name","auto"}, ...]}
              or {"error":"why it could not be checked"}

  subtitle-tracks.py --auto-codes-from-log <yt-dlp --list-subs log> <langs>
      stdout: comma-separated automatic caption codes matching <langs> whose
              language has no matching manual subtitle in the same table.

The first form is used by the download sheet so its language choices are the
tracks the playing video actually has. The second is used by download.sh after
the manual-subtitle pass to fetch only the automatic tracks that are still
wanted. Browser logins are resolved through cookie-spec.py, including Zen /
Firefox containers and live cookie databases.
"""

import json
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent

HEADER_RE = re.compile(r"^\[info\] Available (subtitles|automatic captions) for ")
FORMAT_TOKEN = r"(?:vtt|srt|ttml|srv\d+|json3|ass|lrc)"
ROW_RE = re.compile(
    rf"^(\S{{1,24}})\s+(.+?)\s+({FORMAT_TOKEN}(?:\s*,\s*{FORMAT_TOKEN})*)\s*$"
)
ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
LEGACY_AUTO_RE = re.compile(r"^([a-z]{2,3})-[a-z]{2,3}$")
AUTH_ERROR_RE = re.compile(
    r"sign in to confirm|not a bot|login required|please log in|private video|"
    r"members[- ]only|cookies are no longer valid|rotated in the browser|"
    r"use --cookies|authentication",
    re.IGNORECASE,
)


def clean_text(text):
    return ANSI_RE.sub("", text or "").replace("\r\n", "\n").replace("\r", "\n")


def parse_tables(text):
    """Return (manual, auto) ordered dicts of {language code: display name}."""
    manual = {}
    auto = {}
    mode = None
    for raw in clean_text(text).splitlines():
        line = raw.rstrip("\n")
        m = HEADER_RE.match(line)
        if m:
            mode = "manual" if m.group(1) == "subtitles" else "auto"
            continue
        if line.startswith("["):
            mode = None
            continue
        if mode is None or not line.strip() or line.startswith("Language "):
            continue
        row = ROW_RE.match(line)
        if not row:
            continue
        code, name = row.group(1), row.group(2).strip()
        if code == "live_chat":
            continue
        if mode == "manual":
            manual[code] = name
        else:
            auto[code] = name
    return manual, auto


def base_code(code, *, legacy_auto=False, strip_orig=True):
    base = code
    if strip_orig:
        base = re.sub(r"-orig$", "", base, flags=re.IGNORECASE)
    if legacy_auto:
        m = LEGACY_AUTO_RE.match(base)
        if m:
            base = m.group(1)
    return base


def merge_tracks(manual, auto):
    """Manual tracks win over automatic ones for the same language.

    Automatic English usually comes as both ``en`` and ``en-orig``; keep one
    language choice and prefer the plain code. Older YouTube tables use
    ``en-en`` / ``en-de``; group those by their target language as well.
    """
    tracks = []
    manual_bases = set()
    for code, name in manual.items():
        base = base_code(code)
        manual_bases.add(base.lower())
        tracks.append({"code": code, "name": name, "auto": False})

    auto_by_base = {}
    for code, name in auto.items():
        base = base_code(code, legacy_auto=True)
        key = base.lower()
        if key in manual_bases:
            continue
        display = re.sub(r"\s+from\s+.*$", "", name).strip() or name
        if LEGACY_AUTO_RE.match(base_code(code)):
            display = re.sub(r"\s+from\s+.*$", "", name).strip() or name
        candidate = {"code": code, "name": display, "auto": True}
        existing = auto_by_base.get(key)
        if existing is None:
            auto_by_base[key] = candidate
        elif re.search(r"-orig$", existing["code"], re.IGNORECASE) and not re.search(
            r"-orig$", code, re.IGNORECASE
        ):
            auto_by_base[key] = candidate
    tracks.extend(auto_by_base.values())
    return tracks


def last_error(text):
    clean = clean_text(text)
    lines = [line.strip() for line in clean.splitlines() if line.strip()]
    for line in reversed(lines):
        if line.startswith("ERROR:"):
            return line[len("ERROR:") :].strip()[:320]
    return (lines[-1] if lines else "yt-dlp did not answer")[:320]


def cookie_specs(browser, page, site):
    if not browser:
        return []
    try:
        done = subprocess.run(
            [
                sys.executable,
                "-I",
                str(HERE / "cookie-spec.py"),
                "--candidates",
                browser,
                page,
                site,
            ],
            capture_output=True,
            text=True,
            timeout=15,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    specs = []
    for line in done.stdout.splitlines():
        line = line.strip()
        if not line:
            continue
        spec = line.split("\t", 1)[0].strip()
        if spec and spec not in specs:
            specs.append(spec)
    return specs


def probe(page, site, browser):
    url = page.strip() or site.strip()
    if not url.startswith(("http://", "https://")):
        return {"tracks": []}

    specs = cookie_specs(browser, page, site) or [""]
    last = None
    for i, spec in enumerate(specs):
        cmd = [
            "yt-dlp",
            "--skip-download",
            "--no-playlist",
            "--no-warnings",
            "--list-subs",
        ]
        if spec:
            cmd += ["--cookies-from-browser", spec]
        cmd += [url]
        try:
            done = subprocess.run(cmd, capture_output=True, text=True, timeout=75)
        except FileNotFoundError:
            return {"error": "yt-dlp is not installed"}
        except subprocess.TimeoutExpired:
            return {"error": "Timed out while checking available subtitles"}
        except OSError as exc:
            return {"error": str(exc)}

        output = (done.stdout or "") + "\n" + (done.stderr or "")
        last = output
        if done.returncode == 0:
            manual, auto = parse_tables(output)
            return {"tracks": merge_tracks(manual, auto)}
        if i + 1 < len(specs) and AUTH_ERROR_RE.search(clean_text(output)):
            continue
        break
    return {"error": last_error(last or "")}


def matches(code, patterns):
    for pattern in patterns:
        pattern = pattern.strip()
        if not pattern:
            continue
        if pattern.lower() == "all":
            return True
        try:
            if re.fullmatch(pattern, code, re.IGNORECASE):
                return True
        except re.error:
            if pattern.lower() == code.lower():
                return True
    return False


def auto_codes_from_log(log_path, langs):
    try:
        text = Path(log_path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""
    manual, auto = parse_tables(text)
    patterns = [part for part in re.split(r"[,\s]+", langs or "") if part]
    if not patterns:
        return ""
    tracks = merge_tracks(manual, auto)
    codes = [
        track["code"]
        for track in tracks
        if track["auto"] and matches(track["code"], patterns)
    ]
    return ",".join(codes)


def main():
    argv = sys.argv[1:]
    if argv and argv[0] == "--auto-codes-from-log":
        log_path = argv[1] if len(argv) > 1 else ""
        langs = argv[2] if len(argv) > 2 else ""
        print(auto_codes_from_log(log_path, langs))
        return 0

    page = argv[0] if len(argv) > 0 else ""
    site = argv[1] if len(argv) > 1 else ""
    browser = argv[2] if len(argv) > 2 else ""
    result = probe(page, site, browser)
    print(json.dumps(result, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
