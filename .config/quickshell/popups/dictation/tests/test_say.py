import importlib.util
import sys
import tempfile
import unittest
import wave
from pathlib import Path
from unittest import mock

spec = importlib.util.spec_from_file_location("say", Path(__file__).parents[1] / "scripts/say.py")
say = importlib.util.module_from_spec(spec)
spec.loader.exec_module(say)

ENGINE = (Path(sys.executable), "piper_tts")


def which(*have):
    return mock.patch.object(say.shutil, "which", side_effect=lambda n: n if n in have else None)


def pacman_t(missing):
    return mock.patch.object(say.subprocess, "run", return_value=mock.Mock(stdout=missing, returncode=127))


def fake_piper(command, **_):
    with wave.open(command[command.index("-f") + 1], "wb") as out:
        out.setparams((1, 2, 1000, 0, "NONE", ""))
        out.writeframes(b"\1\0" * 100)


class SayTest(unittest.TestCase):
    def test_synthesis_is_padded_and_cached(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / (say.VOICE + ".onnx")).touch()
            (tmp / (say.VOICE + ".onnx.json")).touch()
            with mock.patch.multiple(say, VOICES=tmp, CACHE=tmp / "cache"), \
                    mock.patch.object(say, "find_engine", return_value=ENGINE), \
                    mock.patch.object(say.subprocess, "run", side_effect=fake_piper) as run:
                first = say.synthesize("don't")
                self.assertEqual(say.synthesize("don't"), first)
                self.assertEqual(run.call_count, 1)
                self.assertEqual(run.call_args[0][0][-1], "don't.")
                with wave.open(str(first)) as wav:
                    self.assertEqual(wav.getnframes(), 350)
                self.assertEqual(list(first.parent.iterdir()), [first])

    def test_voices_are_levelled_without_clipping(self):
        loud = say.array.array("h", [20000, -20000] * 100).tobytes()
        quiet = say.array.array("h", [1000, -1000] * 100).tobytes()
        self.assertEqual(say.level(loud), say.level(quiet))
        self.assertEqual(max(say.array.array("h", say.level(loud))), 3277)

    def test_volume_reaches_the_player(self):
        for player, option in (("pw-play", "--volume=0.500"), ("paplay", "--volume=52016")):
            with which(player), mock.patch.object(say, "synthesize", return_value=Path("a.wav")), \
                    mock.patch.dict(say.os.environ), \
                    mock.patch.object(say.os, "execvp", side_effect=SystemExit) as run:
                with self.assertRaises(SystemExit):
                    say.main("word", 0.5)
                self.assertEqual(run.call_args[0][1], [player, option, "a.wav"])

    def test_picking_an_installed_voice(self):
        with tempfile.TemporaryDirectory() as tmp:
            name = "en_GB-alba-medium"
            for suffix in (".onnx", ".onnx.json"):
                (Path(tmp) / (name + suffix)).touch()
            with mock.patch.object(say, "VOICES", Path(tmp)):
                self.assertEqual(say.use_voice(name), 0)
                self.assertEqual(say.chosen_voice(), name)
                self.assertEqual(say.use_voice("../x"), 2)

    def test_no_engine(self):
        with mock.patch.object(say, "find_engine", return_value=None), \
                mock.patch.object(say.shutil, "which", return_value=None):
            self.assertEqual(say.main("word"), 127)

    def test_setup_goes_one_step_at_a_time(self):
        with tempfile.TemporaryDirectory() as tmp:
            venv = Path(tmp) / "venv"
            with mock.patch.multiple(say, VENV=venv, PYTHON=venv / "bin/python", CACHE=Path(tmp)), \
                    mock.patch.object(say, "find_engine", return_value=None), \
                    mock.patch.object(say, "run_logged") as run:
                self.assertEqual(say.next_step(venv_only=True)["id"], "venv")
                # approving a step that is not next must not run anything
                self.assertEqual(say.run_step("pip", venv_only=True), 0)
                run.assert_not_called()
                (venv / "bin").mkdir(parents=True)
                (venv / "bin/pip").touch()
                self.assertEqual(say.next_step(venv_only=True)["id"], "pip")

    def test_arch_asks_for_a_helper_first(self):
        with mock.patch.object(say, "find_engine", return_value=None), which("pacman"):
            self.assertEqual(say.next_step()["id"], "helper")

    def test_aur_install_names_the_cpu_runtime_only_when_none_is_there(self):
        for helper in ("yay", "paru"):
            with which("pacman", helper), pacman_t("onnxruntime\npython-onnxruntime\n"):
                command = say.aur_step()["command"]
                self.assertEqual(command[0], helper)
                self.assertIn("--noconfirm", command)
                self.assertEqual(command[-3:], ["piper-tts", "onnxruntime-cpu", "python-onnxruntime-cpu"])
        with which("pacman", "yay"), pacman_t(""):
            self.assertEqual(say.aur_step()["command"][-1], "piper-tts")

    def test_one_setup_step_at_a_time(self):
        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.object(say, "CACHE", Path(tmp)), say.lock(), \
                    mock.patch.object(say, "next_step") as step:
                self.assertEqual(say.run_step("aur"), 1)
                step.assert_not_called()

    def test_failed_voice_download_leaves_nothing(self):
        def broken(command, held, env=None, progress=None):
            (Path(command[-1]) / "half.onnx").write_bytes(b"x" * 10)
            self.assertIn("(10%)", progress())
            return 1
        step = {"engine": ENGINE, "voices": [{"name": say.DEFAULT_VOICE, "bytes": 100}]}
        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.object(say, "VOICES", Path(tmp)), \
                    mock.patch.object(say, "run_logged", side_effect=broken):
                self.assertEqual(say.download_voice(step, say.DEFAULT_VOICE, None), 1)
                self.assertEqual(list(Path(tmp).iterdir()), [])


if __name__ == "__main__":
    unittest.main()
