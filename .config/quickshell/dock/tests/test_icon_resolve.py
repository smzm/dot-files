"""Tests for icon-resolve.py: finds icons that live outside the icon theme."""

import importlib.util
import io
import json
import os
import stat
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "icon-resolve.py"
spec = importlib.util.spec_from_file_location("icon_resolve", SCRIPT)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


def touch(path, data=b"x"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return path


def executable(path, data=b"x"):
    touch(path, data)
    path.chmod(path.stat().st_mode | stat.S_IXUSR)
    return path


class IconResolveTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.tmp = Path(self._tmp.name).resolve()
        self.home = self.tmp / "home"
        self.home.mkdir()
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        patcher = mock.patch.dict(os.environ, {
            "HOME": str(self.home),
            "XDG_DATA_HOME": str(self.home / ".local/share"),
            "XDG_DATA_DIRS": str(self.tmp / "share"),
            "PATH": str(self.bin) + os.pathsep + "/usr/bin:/bin",
        })
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_zed_style_install_next_to_the_executable(self):
        app = self.home / ".local/zed.app"
        exe = executable(app / "libexec/zed-editor")
        touch(app / "share/icons/hicolor/512x512/apps/zed.png")
        touch(app / "share/icons/hicolor/256x256/apps/zed.png")
        (self.bin / "zed").symlink_to(exe)
        got = mod.resolve("zed", "zed")
        self.assertTrue(got.endswith("512x512/apps/zed.png"), got)

    def test_firefox_style_default_icons_with_a_different_name(self):
        app = self.tmp / "opt/zen-dir"
        exe = executable(app / "zen-bin")
        touch(app / "browser/chrome/icons/default/default16.png")
        touch(app / "browser/chrome/icons/default/default128.png")
        touch(app / "browser/chrome/icons/default/default48.png")
        got = mod.resolve("zen-browser", str(exe))
        self.assertTrue(got.endswith("default128.png"), got)

    def test_flatpak_export_folder_is_searched(self):
        fake = self.tmp / "flatpak/share"
        touch(fake / "icons/hicolor/128x128/apps/app.zen_browser.zen.png")
        with mock.patch.object(mod, "data_dirs", lambda: [str(fake)]):
            got = mod.resolve("app.zen_browser.zen", "")
        self.assertTrue(got.endswith("app.zen_browser.zen.png"), got)

    def test_svg_beats_png_and_pixmaps_are_used(self):
        share = self.tmp / "share"
        touch(share / "icons/hicolor/512x512/apps/foo.png")
        touch(share / "icons/hicolor/scalable/apps/foo.svg")
        self.assertTrue(mod.resolve("foo", "").endswith("foo.svg"))
        touch(share / "pixmaps/bar.png")
        self.assertTrue(mod.resolve("bar", "").endswith("pixmaps/bar.png"))

    def test_wrapper_script_points_at_the_install_folder(self):
        real = self.tmp / "opt/appdir"
        touch(real / "share/icons/myapp.png")
        executable(self.bin / "myapp", ('#!/bin/sh\nexec %s/run "$@"\n' % real).encode())
        got = mod.resolve("myapp", "myapp")
        self.assertTrue(got.endswith("myapp.png"), got)

    def test_shared_folders_are_never_scanned(self):
        self.assertEqual(mod.app_dirs("/usr/bin/env"), [])
        self.assertEqual(mod.resolve("no-such-icon-anywhere", "/usr/bin/env"), "")

    def test_absolute_icon_and_empty_name(self):
        f = touch(self.tmp / "x.png")
        self.assertEqual(mod.resolve(str(f), ""), str(f))
        self.assertEqual(mod.resolve(str(self.tmp / "missing.png"), ""), "")
        self.assertEqual(mod.resolve("", ""), "")

    def test_cli_prints_json(self):
        buf = io.StringIO()
        with redirect_stdout(buf):
            mod.main(["icon-resolve.py", "nothing-here"])
        self.assertEqual(json.loads(buf.getvalue()), {"icon": "nothing-here", "path": ""})


class ExtensionlessPathTests(unittest.TestCase):
    def test_absolute_path_without_extension_finds_the_real_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            real = touch(Path(tmp) / ".icons" / "zedsecure.png")
            self.assertEqual(mod.resolve(str(Path(tmp) / ".icons" / "zedsecure"), ""), str(real))
            self.assertEqual(mod.resolve(str(Path(tmp) / ".icons" / "nothing"), ""), "")


if __name__ == "__main__":
    unittest.main()
