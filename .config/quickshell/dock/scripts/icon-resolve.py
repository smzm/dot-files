#!/usr/bin/env python3
"""Find the icon of an app that the icon theme lookup could not find.

    icon-resolve.py ICON_NAME [EXEC]

Prints one JSON line: {"icon": ICON_NAME, "path": "/abs/file" or ""}.

Qt only searches the icon theme folders of the current session. Many apps keep
their icon somewhere else: Zed puts it in ~/.local/zed.app/share/icons, Zen in
its own install folder, Flatpak apps in an exports folder that is only on the
search path when the session was started with it. This looks in all of those:

  1. every XDG data dir, Flatpak / Snap export folders and ~/.icons, for a file
     named after the icon (svg preferred, then the largest png);
  2. the folder the app's executable lives in (following symlinks, and the
     path a small wrapper script points at), for the same name, then for the
     usual "default128.png" style names inside an icons folder.
"""

import json
import os
import re
import shutil
import sys

EXTS = (".svg", ".png", ".xpm")
# Folders that hold many unrelated programs: never searched as an app folder.
SHARED_DIRS = {"/", "/usr", "/usr/bin", "/usr/lib", "/usr/libexec", "/usr/local",
               "/usr/local/bin", "/usr/share", "/bin", "/sbin", "/usr/sbin",
               "/opt", "/etc", "/var", "/home", "/tmp", "/snap"}
GENERIC_STEMS = ("default", "icon", "logo", "app", "main")
MAX_VISITED = 30000


def home():
    return os.path.expanduser("~")


def data_dirs():
    dirs = []
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(home(), ".local", "share")
    dirs.append(base)
    for entry in (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":"):
        if entry:
            dirs.append(entry)
    dirs += ["/var/lib/flatpak/exports/share",
             os.path.join(home(), ".local", "share", "flatpak", "exports", "share"),
             "/usr/share", "/usr/local/share"]
    seen, out = set(), []
    for d in dirs:
        if d not in seen and os.path.isdir(d):
            seen.add(d)
            out.append(d)
    return out


def size_of(path):
    """A rough pixel size for ranking: scalable wins, then the biggest png."""
    ext = os.path.splitext(path)[1].lower()
    if ext == ".svg":
        return 100000
    found = re.findall(r"(\d{2,4})x\1", path)
    if found:
        return int(found[-1])
    stem = os.path.splitext(os.path.basename(path))[0]
    digits = re.findall(r"(\d{2,4})$", stem)
    if digits:
        return int(digits[-1])
    return 1 if ext == ".xpm" else 32


def walk(root, max_depth):
    """os.walk with a depth limit and a cap on how many entries it visits."""
    root = root.rstrip("/") or "/"
    base_depth = root.count("/")
    visited = 0
    for current, dirs, files in os.walk(root, followlinks=False):
        visited += len(dirs) + len(files)
        if visited > MAX_VISITED:
            return
        if current.count("/") - base_depth >= max_depth:
            dirs[:] = []
        yield current, files


def best(candidates):
    if not candidates:
        return ""
    candidates.sort(key=lambda p: (-size_of(p), p))
    return candidates[0]


def find_named(root, names, max_depth):
    """Files under root whose name (without extension) is one of `names`."""
    found = []
    for current, files in walk(root, max_depth):
        for f in files:
            stem, ext = os.path.splitext(f)
            if ext.lower() in EXTS and stem in names:
                found.append(os.path.join(current, f))
    return best(found)


def search_icon_dirs(name):
    for d in data_dirs():
        pix = os.path.join(d, "pixmaps")
        if os.path.isdir(pix):
            hit = find_named(pix, {name}, 2)
            if hit:
                return hit
    roots = [os.path.join(d, "icons") for d in data_dirs()]
    roots.append(os.path.join(home(), ".icons"))
    candidates = []
    for root in roots:
        if os.path.isdir(root):
            hit = find_named(root, {name}, 6)
            if hit:
                candidates.append(hit)
    return best(candidates)


def wrapper_target(path):
    """A small shell wrapper usually names the real install folder."""
    try:
        if os.path.getsize(path) > 8192:
            return ""
        with open(path, "rb") as fh:
            text = fh.read(8192).decode("utf-8", "ignore")
    except OSError:
        return ""
    if not text.startswith("#!"):
        return ""
    for match in re.findall(r"(/(?:opt|usr/lib|usr/lib64|usr/share|home|var/lib)[^\s\"'$;&|]+)", text):
        if os.path.exists(match):
            return match
    return ""


def app_dirs(exec_cmd):
    """The folders that belong to the app, nearest first."""
    if not exec_cmd:
        return []
    exe = exec_cmd if os.path.isabs(exec_cmd) else shutil.which(exec_cmd)
    if not exe:
        return []
    starts = [os.path.realpath(exe)]
    target = wrapper_target(starts[0])
    if target:
        starts.append(os.path.realpath(target))

    out = []
    for start in starts:
        current = start if os.path.isdir(start) else os.path.dirname(start)
        for _ in range(4):
            if (current in SHARED_DIRS or current == home()
                    or current == os.path.join(home(), ".local")
                    or current == os.path.join(home(), ".local", "share")):
                break
            if current not in out:
                out.append(current)
            current = os.path.dirname(current)
    return out


def search_app_dir(folder, name):
    # An icon named exactly like the icon the app asked for.
    hit = find_named(folder, {name}, 7)
    if hit:
        return hit
    # Otherwise the usual names inside an "icons" folder (Firefox-based apps
    # ship icons/default/default128.png).
    pool = []
    for current, files in walk(folder, 8):
        if "icon" not in current.lower():
            continue
        for f in files:
            stem, ext = os.path.splitext(f)
            if ext.lower() not in EXTS:
                continue
            low = stem.lower()
            if low == name.lower() or any(low.startswith(g) for g in GENERIC_STEMS):
                pool.append(os.path.join(current, f))
    return best(pool)


def resolve(name, exec_cmd):
    if not name:
        return ""
    if os.path.isabs(name):
        if os.path.isfile(name):
            return name
        # A launcher may give the path without the file extension
        # (Icon=/home/me/AppImages/.icons/app, the file being app.png).
        for ext in EXTS + (".jpg", ".jpeg", ".webp"):
            if os.path.isfile(name + ext):
                return name + ext
        return ""
    hit = search_icon_dirs(name)
    if hit:
        return hit
    for folder in app_dirs(exec_cmd):
        hit = search_app_dir(folder, name)
        if hit:
            return hit
    return ""


def main(argv):
    name = argv[1] if len(argv) > 1 else ""
    exec_cmd = argv[2] if len(argv) > 2 else ""
    try:
        path = resolve(name, exec_cmd)
    except Exception:
        path = ""
    print(json.dumps({"icon": name, "path": path}))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
