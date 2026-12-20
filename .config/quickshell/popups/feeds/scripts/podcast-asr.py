#!/usr/bin/env python3
"""Transcribe a podcast episode with TinyASR (https://github.com/dkaraush/tinyasr).

    podcast-asr.py [--lang LANG] [--title TITLE] <audio url>

Audio is decoded by ffmpeg to 16 kHz mono float PCM and streamed through the
small Rust CLI in tinyasr-cli/.  Each decoded piece is printed as one JSON line
so the shell can show the transcript while the episode is being transcribed:

    {"type":"status","stage":"detect","message":"..."}
    {"type":"lang","lang":"en","p":0.99}
    {"type":"segment","start":0.0,"end":2.5,"text":"...","words":[...]}
    {"type":"done","cached":false}
    {"type":"error","message":"..."}

Completed transcripts are kept as JSONL (keyed by the audio URL) under
$XDG_CACHE_HOME/quickshell/podcasts/, or in .transcripts/ inside the folder
chosen in the reader's settings.  The tinyasr
binary is built lazily with cargo into $XDG_CACHE_HOME/quickshell/tinyasr/,
and the speech models are downloaded and decompressed there on first use.
Set QS_TINYASR_BIN, QS_TINYASR_MODELS or QS_FFMPEG to override the defaults.
"""

import argparse
import gzip
import hashlib
import json
import os
import shutil
import subprocess
import sys
import threading
import urllib.error
import urllib.request
from pathlib import Path

# Never write __pycache__ into the shell's source folder.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import storage  # noqa: E402

HERE = Path(__file__).resolve().parent
CLI_MANIFEST = HERE / "tinyasr-cli" / "Cargo.toml"
CLI_SOURCE = HERE / "tinyasr-cli" / "src"
LIB_SOURCE = HERE / "tinyasr-src"
MODELS_URL = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models"
CACHE_VERSION = 1
SAMPLE_RATE = 16000

# Language pack files shipped by TinyASR (without the .tzf suffix).
PACKS = (
    "am",
    "ar",
    "be",
    "bg-sr-hr-bs-sl-mk",
    "bn",
    "el",
    "en-es-it-pt",
    "en-fa",
    "en-km",
    "en-ru-uk",
    "fa",
    "fr-de",
    "gu-bn-pa-si-or-as",
    "he",
    "hi-mr-ur",
    "hu-fi-et",
    "id-ms",
    "ja",
    "ka-hy",
    "kk-ky",
    "ko",
    "ku",
    "lt-lv",
    "mn",
    "my",
    "nl-sv-no-da-is-af",
    "pl-cs-sk",
    "ro-sq",
    "ta-te-kn-ml",
    "tg",
    "th-lo",
    "tk",
    "tr-az",
    "tt-ba",
    "uz",
    "vi",
    "yue",
    "zh",
)
SINGLE_PACKS = {name for name in PACKS if "-" not in name}
MULTI_PACKS = [name for name in PACKS if "-" in name]
# Why this order: English has four multi-language packs; en-es-it-pt is the
# general one.  The others each contain their language only once.
MULTI_PACKS.sort(key=lambda name: 0 if name == "en-es-it-pt" else 1)
LANG_ALIASES = {
    "nb": "no",
    "nn": "no",
    "iw": "he",
    "in": "id",
    "cmn": "zh",
    "zh-cn": "zh",
    "zh-tw": "zh",
    "zh-hans": "zh",
    "zh-hant": "zh",
    "pt-br": "pt",
    "es-419": "es",
    "sr-latn": "sr",
    "bs-latn": "bs",
    "uz-latn": "uz",
    "uz-cyrl": "uz",
    "ku-sorani": "ku",
    "ku-kurmanji": "ku",
}


# audio URL -> saved offline copy, so ffmpeg reads the disk instead
SOURCES = {}


class PodcastError(Exception):
    pass


def emit(payload):
    print(json.dumps(payload, ensure_ascii=False), flush=True)


def cache_root():
    base = os.environ.get("XDG_CACHE_HOME") or str(Path.home() / ".cache")
    return Path(base) / "quickshell"


def transcripts_dir():
    return storage.private_dir("transcripts", storage.chosen("transcripts"))


def models_dir():
    override = os.environ.get("QS_TINYASR_MODELS")
    if override:
        return Path(override).expanduser()
    return cache_root() / "tinyasr" / "models"


def model_base():
    return os.environ.get("QS_TINYASR_MODEL_BASE", MODELS_URL).rstrip("/")


def cache_path(audio_url):
    digest = hashlib.sha256(audio_url.encode("utf-8")).hexdigest()[:32]
    return transcripts_dir() / (digest + ".jsonl")


def read_cache(audio_url):
    """Return (meta, segments) for a complete cached transcript, else None."""
    path = cache_path(audio_url)
    if not path.is_file():
        # The cache was cleared: use the copy saved with the offline episode.
        path = storage.offline_dir() / path.name
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return None
    if not lines:
        return None
    try:
        meta = json.loads(lines[0])
    except ValueError:
        return None
    if (
        not isinstance(meta, dict)
        or meta.get("type") != "meta"
        or meta.get("version") != CACHE_VERSION
        or meta.get("url") != audio_url
        or not isinstance(meta.get("lang"), str)
    ):
        return None
    segments = []
    done = False
    for line in lines[1:]:
        if not line.strip():
            continue
        try:
            entry = json.loads(line)
        except ValueError:
            return None
        if not isinstance(entry, dict):
            return None
        if entry.get("type") == "segment":
            segments.append(entry)
        elif entry.get("type") == "done":
            done = True
            break
        else:
            return None
    if not done:
        return None
    return meta, segments


def emit_cached(meta, segments):
    emit({"type": "status", "stage": "cache", "message": "Loaded saved transcript"})
    emit(
        {
            "type": "lang",
            "lang": meta.get("lang", ""),
            "p": float(meta.get("p", 0.0) or 0.0),
        }
    )
    for segment in segments:
        emit(
            {
                "type": "segment",
                "start": float(segment.get("start", 0.0)),
                "end": float(segment.get("end", 0.0)),
                "text": str(segment.get("text", "")),
                "words": segment.get("words") or [],
            }
        )
    emit({"type": "done", "cached": True})


def normalize_lang(lang):
    raw = (lang or "").strip().lower().replace("_", "-")
    if raw in LANG_ALIASES:
        return LANG_ALIASES[raw]
    base = raw.split("-", 1)[0]
    return LANG_ALIASES.get(base, base)


def pack_for_lang(lang):
    """The TinyASR language pack that contains `lang`, or None."""
    raw = (lang or "").strip().lower().replace("_", "-")
    if raw in LANG_ALIASES:
        raw = LANG_ALIASES[raw]
    if raw in PACKS:
        return raw
    base = normalize_lang(raw)
    if base in SINGLE_PACKS:
        return base
    for pack in MULTI_PACKS:
        if base in pack.split("-"):
            return pack
    return None


def newest_mtime(path):
    latest = 0.0
    if path.is_file():
        try:
            return path.stat().st_mtime
        except OSError:
            return 0.0
    if path.is_dir():
        for child in path.rglob("*"):
            if child.is_file() and child.suffix in (".rs", ".toml"):
                try:
                    latest = max(latest, child.stat().st_mtime)
                except OSError:
                    pass
    return latest


def cli_binary():
    override = os.environ.get("QS_TINYASR_BIN")
    if override:
        binary = Path(override).expanduser()
        if not binary.exists():
            raise PodcastError("TinyASR CLI not found at " + str(binary))
        return binary
    binary = cache_root() / "tinyasr" / "bin" / "tinyasr-cli"
    manifest = CLI_MANIFEST
    if binary.exists() and os.access(binary, os.X_OK):
        try:
            built = binary.stat().st_mtime
            source = max(
                newest_mtime(manifest),
                newest_mtime(CLI_SOURCE),
                newest_mtime(LIB_SOURCE),
            )
            if built >= source:
                return binary
        except OSError:
            return binary
        except Exception:
            return binary
    emit(
        {
            "type": "status",
            "stage": "build",
            "message": "Building the speech engine (first time only)…",
        }
    )
    cargo = shutil.which("cargo")
    if not cargo:
        raise PodcastError(
            "cargo is required to build the TinyASR speech engine (install Rust)"
        )
    if not manifest.exists():
        raise PodcastError("The bundled TinyASR source is missing")
    target_dir = cache_root() / "tinyasr" / "target"
    target_dir.mkdir(parents=True, exist_ok=True)
    try:
        result = subprocess.run(
            [
                cargo,
                "build",
                "--release",
                "--manifest-path",
                str(manifest),
                "--target-dir",
                str(target_dir),
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=900,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise PodcastError("Could not build the TinyASR speech engine: " + str(error))
    if result.returncode != 0:
        detail = (result.stderr or result.stdout or "").strip().splitlines()
        tail = detail[-1] if detail else "cargo failed"
        raise PodcastError("Could not build the TinyASR speech engine: " + tail[:220])
    built = target_dir / "release" / "tinyasr-cli"
    if not built.exists():
        raise PodcastError("cargo finished without producing tinyasr-cli")
    binary.parent.mkdir(parents=True, exist_ok=True)
    temp = binary.with_name(binary.name + ".part")
    shutil.copy2(built, temp)
    os.chmod(temp, 0o755)
    os.replace(temp, binary)
    return binary


def ensure_model(name, required=True):
    target = models_dir() / name
    try:
        if target.exists() and target.stat().st_size > 0:
            return target
    except OSError:
        pass
    emit(
        {
            "type": "status",
            "stage": "model",
            "message": "Downloading " + name + " (first time only)…",
        }
    )
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + f".{os.getpid()}.part")
    url = model_base() + "/" + name + ".gz"
    try:
        request = urllib.request.Request(
            url,
            headers={"User-Agent": "Mozilla/5.0 (compatible; quickshell-feeds/1.0)"},
        )
        with urllib.request.urlopen(request, timeout=120) as response:
            with gzip.GzipFile(fileobj=response) as packed:
                with open(temp, "wb") as out:
                    shutil.copyfileobj(packed, out, length=1 << 20)
        if temp.stat().st_size <= 0:
            raise OSError("the downloaded model was empty")
        os.replace(temp, target)
        return target
    except (OSError, EOFError, urllib.error.URLError) as error:
        if isinstance(error, urllib.error.HTTPError):
            try:
                error.close()
            except OSError:
                pass
        try:
            temp.unlink()
        except OSError:
            pass
        raise PodcastError("Could not download " + name + ": " + str(error))


def find_ffmpeg():
    override = os.environ.get("QS_FFMPEG")
    if override:
        path = shutil.which(override) or (
            override if os.access(override, os.X_OK) else ""
        )
        if path:
            return path
        raise PodcastError("ffmpeg was not found at " + override)
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise PodcastError("ffmpeg is required to transcribe podcasts (install ffmpeg)")
    return ffmpeg


def thread_args():
    value = os.environ.get("QS_TINYASR_THREADS", "").strip()
    if value.isdigit() and int(value) > 0:
        return ["--threads", value]
    return []


def ffmpeg_command(ffmpeg, audio_url, seconds=None):
    command = [
        ffmpeg,
        "-hide_banner",
        "-loglevel",
        "error",
        "-nostdin",
    ]
    if seconds:
        command += ["-t", str(seconds)]
    command += [
        "-i",
        SOURCES.get(audio_url, audio_url),
        "-vn",
        "-f",
        "f32le",
        "-ac",
        "1",
        "-ar",
        str(SAMPLE_RATE),
        "pipe:1",
    ]
    return command


def ffmpeg_pcm(ffmpeg, audio_url, seconds=None, timeout=180):
    try:
        result = subprocess.run(
            ffmpeg_command(ffmpeg, audio_url, seconds),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            check=False,
        )
    except FileNotFoundError:
        raise PodcastError("ffmpeg is not installed")
    except subprocess.TimeoutExpired:
        raise PodcastError("ffmpeg timed out reading the podcast audio")
    except OSError as error:
        raise PodcastError("Could not start ffmpeg: " + str(error))
    if result.returncode != 0:
        lines = result.stderr.decode("utf-8", "replace").strip().splitlines()
        detail = lines[-1][:180] if lines else ""
        raise PodcastError(
            "ffmpeg could not read the podcast audio"
            + (": " + detail if detail else "")
        )
    return result.stdout


def detect_language(cli, audio_url, ffmpeg):
    emit(
        {
            "type": "status",
            "stage": "detect",
            "message": "Detecting the spoken language…",
        }
    )
    vad = ensure_model("silero_vad.onnx")
    lid = ensure_model("tinylid.bin")
    pcm = ffmpeg_pcm(ffmpeg, audio_url, seconds=30, timeout=90)
    if not pcm:
        raise PodcastError("ffmpeg returned no audio for language detection")
    command = [str(cli), "detect", "--lid", str(lid), "--vad", str(vad)]
    command += thread_args()
    try:
        result = subprocess.run(
            command,
            input=pcm,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=180,
            check=False,
        )
    except FileNotFoundError:
        raise PodcastError("The TinyASR CLI is not executable")
    except subprocess.TimeoutExpired:
        raise PodcastError("Language detection timed out")
    output = result.stdout.decode("utf-8", "replace").strip()
    payload = None
    for line in reversed(output.splitlines()):
        try:
            payload = json.loads(line)
            break
        except ValueError:
            continue
    if not isinstance(payload, dict):
        detail = result.stderr.decode("utf-8", "replace").strip().splitlines()
        tail = detail[-1][:180] if detail else ""
        raise PodcastError(
            "TinyASR language detection failed" + (": " + tail if tail else "")
        )
    if result.returncode != 0 or not payload.get("ok"):
        raise PodcastError(
            "Could not detect the spoken language: "
            + str(payload.get("error") or "unknown error")
        )
    lang = payload.get("lang")
    if not isinstance(lang, str) or not lang:
        raise PodcastError("TinyASR did not return a language")
    try:
        probability = float(payload.get("p", 0.0))
    except (TypeError, ValueError):
        probability = 0.0
    return lang, probability


def pump_stream(source, destination):
    """Copy ffmpeg's PCM stdout into the CLI's stdin and close it."""
    try:
        while True:
            chunk = source.read(65536)
            if not chunk:
                break
            try:
                destination.write(chunk)
            except (BrokenPipeError, OSError):
                break
    finally:
        try:
            destination.close()
        except OSError:
            pass
        try:
            source.close()
        except OSError:
            pass


def close_process_pipes(process):
    """Close the pipe handles of a finished subprocess so nothing leaks."""
    if process is None:
        return
    for stream in (process.stdin, process.stdout, process.stderr):
        if stream is not None:
            try:
                stream.close()
            except (OSError, ValueError):
                pass


def stop_process(process):
    if process is None or process.poll() is not None:
        return
    try:
        process.terminate()
    except OSError:
        pass
    try:
        process.wait(timeout=3)
    except (subprocess.TimeoutExpired, OSError):
        try:
            process.kill()
        except OSError:
            pass
        try:
            process.wait(timeout=2)
        except (subprocess.TimeoutExpired, OSError):
            pass


def transcribe_stream(
    cli, model, vad, para, lang, probability, context, audio_url, ffmpeg, temp_path
):
    command = [
        str(cli),
        "transcribe",
        "--lang",
        lang,
        "--model",
        str(model),
        "--vad",
        str(vad),
    ]
    if para is not None:
        command += ["--para", str(para)]
    if context:
        command += ["--context", context]
    command += thread_args()
    try:
        cli_process = subprocess.Popen(
            command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
    except OSError as error:
        raise PodcastError("Could not start the TinyASR CLI: " + str(error))
    ffmpeg_process = None
    pump = None
    try:
        try:
            ffmpeg_process = subprocess.Popen(
                ffmpeg_command(ffmpeg, audio_url),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
        except OSError as error:
            stop_process(cli_process)
            raise PodcastError("Could not start ffmpeg: " + str(error))
        pump = threading.Thread(
            target=pump_stream,
            args=(ffmpeg_process.stdout, cli_process.stdin),
            daemon=True,
        )
        pump.start()
        done = False
        cli_error = ""
        cache_file = None
        try:
            cache_file = open(temp_path, "w", encoding="utf-8")
            cache_file.write(
                json.dumps(
                    {
                        "type": "meta",
                        "version": CACHE_VERSION,
                        "url": audio_url,
                        "lang": lang,
                        "p": probability,
                    },
                    ensure_ascii=False,
                )
                + "\n"
            )
            for raw_line in cli_process.stdout:
                line = raw_line.decode("utf-8", "replace").strip()
                if not line:
                    continue
                try:
                    message = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(message, dict):
                    continue
                kind = message.get("type")
                if kind == "piece":
                    try:
                        start = float(message.get("start", 0.0))
                        end = float(message.get("end", 0.0))
                    except (TypeError, ValueError):
                        start, end = 0.0, 0.0
                    segment = {
                        "type": "segment",
                        "start": start,
                        "end": end,
                        "text": str(message.get("text", "")),
                        "words": message.get("words")
                        if isinstance(message.get("words"), list)
                        else [],
                    }
                    emit(segment)
                    cache_file.write(json.dumps(segment, ensure_ascii=False) + "\n")
                    cache_file.flush()
                elif kind == "done":
                    done = True
                elif kind == "error":
                    cli_error = str(
                        message.get("error")
                        or message.get("message")
                        or "unknown error"
                    )
        finally:
            if cache_file is not None:
                cache_file.close()
        try:
            cli_returncode = cli_process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            stop_process(cli_process)
            cli_returncode = cli_process.returncode or 1
        if cli_error or cli_returncode != 0 or not done:
            stop_process(ffmpeg_process)
            if pump is not None:
                pump.join(timeout=5)
            stderr_text = ""
            try:
                if cli_process.stderr is not None:
                    stderr_text = (
                        cli_process.stderr.read().decode("utf-8", "replace").strip()
                    )
            except (OSError, ValueError):
                pass
            if not cli_error:
                lines = stderr_text.splitlines()
                cli_error = lines[-1][:180] if lines else "TinyASR stopped unexpectedly"
            raise PodcastError("Transcription failed: " + cli_error)
        if pump is not None:
            pump.join(timeout=10)
        # The CLI only exits after consuming all of ffmpeg's stdout, so ffmpeg
        # should already be done. Give it a moment, then stop a lingering one.
        if ffmpeg_process.poll() is None:
            try:
                ffmpeg_process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                stop_process(ffmpeg_process)
        if ffmpeg_process.returncode not in (0, None) and not cli_error:
            stderr_text = ""
            try:
                if ffmpeg_process.stderr is not None:
                    stderr_text = (
                        ffmpeg_process.stderr.read().decode("utf-8", "replace").strip()
                    )
            except (OSError, ValueError):
                pass
            lines = stderr_text.splitlines()
            detail = lines[-1][:180] if lines else ""
            raise PodcastError(
                "ffmpeg could not read the podcast audio"
                + (": " + detail if detail else "")
            )
        with open(temp_path, "a", encoding="utf-8") as cache_file:
            cache_file.write(json.dumps({"type": "done"}) + "\n")
            cache_file.flush()
            try:
                os.fsync(cache_file.fileno())
            except OSError:
                pass
        destination = cache_path(audio_url)
        destination.parent.mkdir(parents=True, exist_ok=True)
        os.replace(temp_path, destination)
    except BaseException:
        stop_process(ffmpeg_process)
        stop_process(cli_process)
        if pump is not None:
            pump.join(timeout=2)
        raise
    finally:
        if pump is not None:
            pump.join(timeout=2)
        close_process_pipes(cli_process)
        close_process_pipes(ffmpeg_process)


def transcribe(audio_url, title, lang_override):
    cached = read_cache(audio_url)
    if cached is not None:
        storage.keep_transcript(cache_path(audio_url))
        emit_cached(*cached)
        return
    ffmpeg = find_ffmpeg()
    cli = cli_binary()
    context = (title or "").strip()
    if lang_override:
        lang = lang_override.strip()
        probability = 1.0
    else:
        lang, probability = detect_language(cli, audio_url, ffmpeg)
    pack = pack_for_lang(lang)
    if not pack:
        raise PodcastError("TinyASR has no voice model for language " + lang)
    emit({"type": "lang", "lang": lang, "p": probability})
    vad = ensure_model("silero_vad.onnx")
    model = ensure_model(pack + ".tzf")
    try:
        para = ensure_model("tinypar.tpar")
    except PodcastError:
        emit(
            {
                "type": "status",
                "stage": "model",
                "message": "Continuing without paragraph formatting…",
            }
        )
        para = None
    emit(
        {
            "type": "status",
            "stage": "transcribe",
            "message": "Transcribing the podcast…",
        }
    )
    temp_path = cache_path(audio_url).with_name(
        cache_path(audio_url).name + f".{os.getpid()}.tmp"
    )
    cache_path(audio_url).parent.mkdir(parents=True, exist_ok=True)
    try:
        transcribe_stream(
            cli,
            model,
            vad,
            para,
            lang,
            probability,
            context,
            audio_url,
            ffmpeg,
            temp_path,
        )
        storage.keep_transcript(cache_path(audio_url))
    finally:
        try:
            if temp_path.exists():
                temp_path.unlink()
        except OSError:
            pass
    emit({"type": "done", "cached": False})


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Transcribe a podcast episode with local TinyASR models."
    )
    parser.add_argument("url", nargs="?", help="podcast audio URL")
    parser.add_argument("--url", dest="url_option", default="", help=argparse.SUPPRESS)
    parser.add_argument("--title", default="", help="episode title (used as context)")
    parser.add_argument("--lang", default="", help="language code (skips detection)")
    parser.add_argument("--file", default="", help="saved copy of the audio")
    args = parser.parse_args(argv)
    audio_url = (args.url_option or args.url or "").strip()
    if not audio_url:
        parser.error("an audio URL is required")
    if args.file and os.path.isfile(args.file):
        SOURCES[audio_url] = args.file
    if hasattr(sys.stdout, "reconfigure"):
        try:
            sys.stdout.reconfigure(encoding="utf-8", line_buffering=True)
        except (OSError, ValueError):
            pass
    try:
        transcribe(audio_url, args.title, args.lang)
    except PodcastError as error:
        emit({"type": "error", "message": str(error)})
        return 1
    except KeyboardInterrupt:
        return 130
    except Exception as error:  # keep the shell's JSON protocol intact
        emit({"type": "error", "message": "Transcription failed: " + str(error)})
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
