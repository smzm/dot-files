#!/usr/bin/env python3
"""Speak one word offline: Piper if installed, else espeak-ng / spd-say.

  say.py say WORD [VOL] speak it, VOL 0..1 like the card's volume slider
  say.py voices         English Piper voices, as JSON
  say.py use NAME       pick a voice, downloading it first if needed
  say.py plan [venv]    print the next setup step as JSON ({} when ready)
  say.py run ID [venv]  run that step, only if it is still the next one
                        (the voice step is "voice:NAME")

Exit 127 means no speech engine or player. See ../DICTATION.md.
"""
import array
import fcntl
import hashlib
import json
import math
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
import wave
from pathlib import Path

HOME = Path.home()
DEFAULT_VOICE = "en_US-lessac-medium"
VOICES = HOME / ".local/share/piper-voices"
VENV = HOME / ".local/share/piper-venv"
PYTHON = VENV / "bin/python"
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "dictation-say"
SYSTEM_PYTHON = Path("/usr/bin/python3")  # where the AUR package installs to
SYSTEM_VOICES = Path("/usr/share/piper-voices")  # AUR piper-voices-* packages
VOICE_LIST = "https://huggingface.co/rhasspy/piper-voices/resolve/main/voices.json"
# The voices offered in the card; the first one is preselected.
OFFERED = {"en_US-lessac-medium": "Lessac (US)", "en_US-amy-medium": "Amy (US)",
           "en_US-ryan-high": "Ryan (US, high quality)", "en_GB-alba-medium": "Alba (British)"}
VOICE_NAME = re.compile(r"[a-z]{2}_[A-Z]{2}-[A-Za-z0-9_]+-(x_low|low|medium|high)")
# Speech at about -20 dBFS sits level with ordinary video and system audio.
TARGET_RMS = 0.1


def chosen_voice():
    """The voice picked in the card, else DICTATION_VOICE, else the default."""
    try:
        picked = (VOICES / "selected").read_text().strip()
    except OSError:
        picked = ""
    return picked or os.environ.get("DICTATION_VOICE") or DEFAULT_VOICE


VOICE = chosen_voice()


def piper_module(python):
    """The name Piper's TTS is importable as under this Python, or None.

    It is piper_tts since 1.9 (the AUR package ships only that) and piper
    before. The piper mouse app is also "piper", so look for the TTS part.
    """
    probe = ("import importlib.util as u\n"
             "for n in ('piper_tts', 'piper'):\n"
             "    if u.find_spec(n) and u.find_spec(n + '.download_voices'):\n"
             "        print(n); break")
    try:
        found = subprocess.run([str(python), "-c", probe], capture_output=True, text=True, timeout=20)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return found.stdout.strip() or None


def find_engine():
    """(python, module) that has Piper: the venv's, this one, or the system's."""
    for python in (PYTHON, Path(sys.executable), SYSTEM_PYTHON):
        if python.exists():
            module = piper_module(python)
            if module:
                return python, module
    return None


def find_model():
    for model in [VOICES / (VOICE + ".onnx"), *SYSTEM_VOICES.rglob(VOICE + ".onnx")]:
        if model.exists() and Path(str(model) + ".json").exists():
            return model
    return None


def level(frames):
    """Bring 16-bit speech to one loudness, whichever voice made it, without clipping."""
    samples = array.array("h", frames)
    voiced = [s for s in samples if abs(s) > 500]  # leave the pauses out
    if not voiced:
        return frames
    rms = math.sqrt(sum(s * s for s in voiced) / len(voiced))
    gain = min(TARGET_RMS * 32767 / rms, 0.95 * 32767 / max(map(abs, samples)))
    return array.array("h", (round(s * gain) for s in samples)).tobytes()


def synthesize(text):
    """Return a cached or new wav of the word, or None if Piper can't make it."""
    model = find_model()
    if not model:
        return None
    out = CACHE / (hashlib.sha1(f"{VOICE}\0{text}\0level1".encode()).hexdigest() + ".wav")
    if out.exists():
        return out
    engine = find_engine()  # after the cache: probing Python takes a moment
    if not engine:
        return None
    CACHE.mkdir(parents=True, exist_ok=True)
    raw, padded = (out.with_suffix(f".{os.getpid()}.{n}") for n in ("raw", "tmp"))
    try:
        # The full stop gives a lone word a natural, finished intonation.
        subprocess.run([str(engine[0]), "-m", engine[1], "-m", str(model), "-f", str(raw),
                        "--", text + "."], check=True, stdout=subprocess.DEVNULL)
        with wave.open(str(raw)) as src, wave.open(str(padded), "wb") as dst:
            dst.setparams(src.getparams())
            # Lead-in silence, so a sleeping sound card doesn't eat the first letters.
            frame = src.getsampwidth() * src.getnchannels()
            dst.writeframes(bytes(int(src.getframerate() * 0.25) * frame))
            speech = src.readframes(src.getnframes())
            dst.writeframes(level(speech) if src.getsampwidth() == 2 else speech)
        os.replace(padded, out)
        return out
    except (OSError, subprocess.CalledProcessError, wave.Error, EOFError) as error:
        print("piper failed:", error, file=sys.stderr)
        return None
    finally:
        raw.unlink(missing_ok=True)
        padded.unlink(missing_ok=True)


# sudo has no terminal here, so it asks for the password in a dialog.
ASKPASS = {"zenity": "exec zenity --password --title='Password to install packages'",
           "kdialog": "exec kdialog --password 'Password to install packages'"}


def aur_step():
    """Install piper-tts from the AUR (or first yay), or None off Arch."""
    if not shutil.which("pacman"):
        return None
    helper = next((h for h in ("yay", "paru") if shutil.which(h)), None)
    if not helper:
        script = ("sudo pacman -S --needed --noconfirm git base-devel && "
                  'git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$1/yay-bin" && '
                  'cd "$1/yay-bin" && makepkg -si --needed --noconfirm')
        return {"id": "helper", "title": "Install yay first?", "button": "Install yay",
                "detail": "Neither yay nor paru is installed, and one is needed for the AUR. "
                          "This runs in the background and asks for your password, "
                          "possibly more than once.",
                "shown": "sudo pacman -S git base-devel\nyay-bin from the AUR: makepkg -si",
                "link": "https://aur.archlinux.org/packages/yay-bin",
                "command": ["sh", "-c", script, "sh"]}
    # onnxruntime has CPU and GPU builds. With no one to answer pacman, name the CPU one.
    missing = subprocess.run(["pacman", "-T", "onnxruntime", "python-onnxruntime"],
                             capture_output=True, text=True).stdout.split()
    extra = ["onnxruntime-cpu", "python-onnxruntime-cpu"] if len(missing) == 2 else []
    quiet = (["--skipreview"] if helper == "paru" else
             ["--answerclean", "None", "--answerdiff", "None"])
    command = [helper, "-S", "--needed", "--noconfirm", "--sudoloop", *quiet, "piper-tts", *extra]
    return {"id": "aur", "title": "Install piper-tts from the AUR?", "button": "Install",
            "detail": "Builds in the background, which takes a few minutes, and asks for your "
                      "password. The package recipe is not shown for review, so open it first "
                      "if you want to check it.",
            "shown": shlex.join([helper, "-S", "piper-tts", *extra]),
            "link": "https://aur.archlinux.org/packages/piper-tts",
            "command": command}


def voice_sizes():
    """Download size in bytes of each offered voice; empty if it can't be read."""
    try:
        with urllib.request.urlopen(VOICE_LIST, timeout=8) as response:
            voices = json.load(response)
        return {name: sum(info["size_bytes"] for path, info in voices[name]["files"].items()
                          if path.endswith((".onnx", ".onnx.json")))
                for name in OFFERED if name in voices}
    except (OSError, ValueError, KeyError, TypeError):
        return {}


def voice_step(engine):
    sizes = voice_sizes()
    return {"id": "voice", "title": "Download a voice?", "button": "Download",
            "detail": "Pick one. After this, Say works offline." if sizes else
                      "Could not read the sizes. Check your connection; each voice "
                      "is roughly 60 to 120 MB.",
            "shown": "Saved in ~/.local/share/piper-voices",
            "voices": [{"name": name, "label": label, "bytes": sizes.get(name, 0),
                        "size": f"{sizes[name] / 1e6:.0f} MB" if name in sizes else "size unknown"}
                       for name, label in OFFERED.items()],
            "engine": engine}


def lock():
    """Held while a step runs, also by the installer if the shell restarts."""
    CACHE.mkdir(parents=True, exist_ok=True)
    handle = open(CACHE / "setup.lock", "w")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        handle.close()
        return None
    return handle


def next_step(venv_only=False):
    """The one thing to install next, or None when Piper and the voice are there."""
    engine = find_engine()
    if not engine:
        aur = None if venv_only else aur_step()
        if aur:
            return aur
        if not (VENV / "bin/pip").exists():
            command = ["python3", "-m", "venv", str(VENV)]
            return {"id": "venv", "title": "Create a private Python folder?", "button": "Create",
                    "detail": "Keeps Piper apart from system Python. No password needed.",
                    "shown": shlex.join(command), "command": command}
        command = [str(VENV / "bin/pip"), "install", "piper-tts"]
        return {"id": "pip", "title": "Download and install Piper?", "button": "Install",
                "detail": "Needs a connection. This can take a few minutes.",
                "shown": shlex.join(command), "command": command}
    if not find_model():
        return voice_step(engine)
    return None


def report(text):
    try:
        print(text, flush=True)
    except OSError:
        pass  # the shell went away; the step carries on


def last_line(log):
    with open(log, "rb") as handle:
        handle.seek(max(0, handle.seek(0, os.SEEK_END) - 2000))
        lines = handle.read().decode(errors="replace").replace("\r", "\n").split("\n")
    return next((line.strip() for line in reversed(lines) if line.strip()), "")


def run_logged(command, held, env=None, progress=None):
    """Run a step in its own session, reporting progress once a second.

    A separate session and a log file, not a pipe: restarting the shell must
    not kill pacman halfway through.
    """
    log = CACHE / "setup.log"
    with open(log, "wb") as out:
        process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=out, stderr=out,
                                   env=env, start_new_session=True, pass_fds=[held.fileno()])
        while True:
            try:
                code = process.wait(timeout=1)
                break
            except subprocess.TimeoutExpired:
                report(progress() if progress else last_line(log))
    if code:
        lines = [line for line in log.read_text(errors="replace").splitlines() if line.strip()]
        print("\n".join(lines[-3:]), file=sys.stderr)
    return code


def run_packages(step, held):
    """Run an AUR step with a `sudo` that asks for the password in a dialog."""
    env = dict(os.environ)
    # Not a TemporaryDirectory: it must outlive this process if the shell restarts.
    work = Path(tempfile.mkdtemp(prefix="dictation-setup-"))
    try:
        sudo = shutil.which("sudo")
        if not sudo:
            print("sudo is not installed.", file=sys.stderr)
            return 1
        if subprocess.run([sudo, "-n", "true"], capture_output=True).returncode != 0:
            if not env.get("SUDO_ASKPASS"):
                dialog = next((d for d in ASKPASS if shutil.which(d)), None)
                if not dialog:
                    print("Install zenity or kdialog so a password box can appear, "
                          "or use a private folder.", file=sys.stderr)
                    return 1
                script(work / "askpass", ASKPASS[dialog])
                env["SUDO_ASKPASS"] = str(work / "askpass")
            script(work / "sudo", f'exec {shlex.quote(sudo)} -A "$@"')
            env["PATH"] = f"{work}{os.pathsep}{env.get('PATH', os.defpath)}"
        command = step["command"]
        if step["id"] == "helper":
            command = [*command, str(work)]
        return run_logged(command, held, env)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def script(path, body):
    path.write_text(f"#!/bin/sh\n{body}\n")
    path.chmod(0o700)


def download_voice(step, name, held):
    python, module = step["engine"]
    total = next(v["bytes"] for v in step["voices"] if v["name"] == name)
    # Download elsewhere first, so a broken download never looks installed.
    VOICES.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=VOICES) as tmp:
        def progress():
            done = 0
            for file in Path(tmp).rglob("*"):
                try:
                    done += file.stat().st_size if file.is_file() else 0
                except OSError:
                    pass  # renamed while we looked
            of = f" of {total / 1e6:.0f} MB ({min(100, done * 100 // total)}%)" if total else " MB"
            return f"Downloaded {done / 1e6:.0f}{of}"
        code = run_logged([str(python), "-m", module + ".download_voices", name,
                           "--data-dir", tmp], held, progress=progress)
        if code == 0:
            for file in Path(tmp).iterdir():
                if file.is_file():
                    os.replace(file, VOICES / file.name)
            (VOICES / "selected").write_text(name + "\n")
    return code


def installed_voices():
    found = [*VOICES.glob("*.onnx"), *SYSTEM_VOICES.rglob("*.onnx")]
    return {m.stem for m in found
            if Path(str(m) + ".json").exists() and VOICE_NAME.fullmatch(m.stem)}


def catalogue():
    """Piper's voice list: fresh if online, else the last copy, else empty."""
    saved = CACHE / "voices.json"
    try:
        if not saved.exists() or time.time() - saved.stat().st_mtime > 86400:
            with urllib.request.urlopen(VOICE_LIST, timeout=8) as response:
                data = response.read()
            json.loads(data)
            CACHE.mkdir(parents=True, exist_ok=True)
            saved.write_bytes(data)
    except (OSError, ValueError):
        pass
    try:
        return json.loads(saved.read_text())
    except (OSError, ValueError):
        return {}


def voice_list():
    known, have = catalogue(), installed_voices()
    names = {n for n in [*known, *have, *OFFERED]
             if n.startswith("en_") and VOICE_NAME.fullmatch(n)}
    voices = []
    for name in names:
        region, speaker, quality = name.split("-")
        files = known.get(name, {}).get("files", {})
        size = sum(info.get("size_bytes", 0) for path, info in files.items()
                   if path.endswith((".onnx", ".onnx.json")))
        voices.append({"name": name, "label": speaker.replace("_", " ").title(),
                       "region": region[3:], "quality": quality.replace("_", " "),
                       "bytes": size, "size": f"{size / 1e6:.0f} MB" if size else "",
                       "installed": name in have})
    voices.sort(key=lambda v: (not v["installed"], v["region"] != "US", v["region"], v["name"]))
    return {"selected": VOICE, "online": bool(known), "voices": voices}


def use_voice(name):
    """Make NAME the voice, downloading it first when it isn't here."""
    if not VOICE_NAME.fullmatch(name):
        return 2
    if name not in installed_voices():
        held = lock()
        if not held:
            print("A setup step is already running.", file=sys.stderr)
            return 1
        with held:
            engine = find_engine()
            if not engine:
                print("Install Piper first: press Say.", file=sys.stderr)
                return 1
            info = next((v for v in voice_list()["voices"] if v["name"] == name), None)
            step = {"engine": engine,
                    "voices": [{"name": name, "bytes": info["bytes"] if info else 0}]}
            return download_voice(step, name, held)  # also selects it
    VOICES.mkdir(parents=True, exist_ok=True)
    (VOICES / "selected").write_text(name + "\n")
    return 0


def run_step(step_id, venv_only=False):
    step_id, _, name = step_id.partition(":")
    held = lock()
    if not held:
        print("A setup step is already running.", file=sys.stderr)
        return 1
    with held:
        step = next_step(venv_only)
        if not step or step["id"] != step_id:
            return 0  # already done, or no longer what was approved
        if step_id in ("aur", "helper"):
            return run_packages(step, held)
        if step_id == "voice":
            return download_voice(step, name, held) if name in OFFERED else 2
        return run_logged(step["command"], held)


def quieter(wav, volume):
    """A copy of wav at this volume, for aplay, which has no volume option."""
    out = CACHE / "aplay.wav"
    CACHE.mkdir(parents=True, exist_ok=True)
    with wave.open(str(wav)) as src, wave.open(str(out), "wb") as dst:
        dst.setparams(src.getparams())
        samples = array.array("h", src.readframes(src.getnframes()))
        dst.writeframes(array.array("h", (round(s * volume) for s in samples)).tobytes())
    return out


def main(text, volume=1.0):
    volume = max(0.0, min(1.0, volume))
    if volume == 0:
        return 0
    wav = synthesize(text)
    if wav:
        # Keep the sound server from restoring an old, separate volume for this
        # stream, so only the card's slider and the system volume apply.
        os.environ.setdefault("PIPEWIRE_PROPS", "{ state.restore-props = false }")
        for player in ("pw-play", "paplay", "aplay"):
            if not shutil.which(player):
                continue
            # The slider is linear, like the video's. PulseAudio's scale is cubic.
            if player == "pw-play":
                options = [f"--volume={volume:.3f}"]
            elif player == "paplay":
                options = [f"--volume={round(65536 * volume ** (1 / 3))}"]
            else:
                options = []
                if volume < 1:
                    wav = quieter(wav, volume)
            # exec, so that stopping this process also stops the sound
            os.execvp(player, [player, *options, str(wav)])
    for command in (["espeak-ng", "-v", "en-us", "-s", "130", "-a", str(round(100 * volume)), "--", text],
                    ["spd-say", "-w", "-l", "en", "-r", "-20", "-i", str(round(200 * volume - 100)), "--", text]):
        if shutil.which(command[0]):
            os.execvp(command[0], command)
    return 127


def cli(args):
    if args[:1] == ["plan"]:
        held = lock()
        if held:
            held.close()
            step = next_step("venv" in args[1:])
        else:
            step = {"id": "busy", "title": "Setting up the voice",
                    "detail": "An earlier step is still running in the background."}
        print(json.dumps({k: v for k, v in (step or {}).items()
                          if k not in ("command", "engine")}))
        return 0
    if args[:1] == ["run"] and len(args) > 1:
        return run_step(args[1], "venv" in args[2:])
    if args[:1] == ["voices"]:
        print(json.dumps(voice_list()))
        return 0
    if args[:1] == ["use"] and len(args) > 1:
        return use_voice(args[1])
    if args[:1] == ["say"] and len(args) > 1:
        try:
            volume = float(args[2]) if len(args) > 2 else 1.0
        except ValueError:
            return 2
        return main(args[1], volume)
    return 2


if __name__ == "__main__":
    sys.exit(cli(sys.argv[1:]))
