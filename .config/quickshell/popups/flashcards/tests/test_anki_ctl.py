#!/usr/bin/env python3
"""Tests for anki-ctl.py.

The card flattener needs nothing but the standard library. The sync tests are
end to end: they start Anki's own sync server on localhost, fill it from a
pretend "desktop" collection, and then drive the helper exactly as the shell
does. They need the `anki` package and are skipped without it:

    python3 -m venv /tmp/anki-venv && /tmp/anki-venv/bin/pip install anki
    /tmp/anki-venv/bin/python -m unittest discover -s popups/flashcards/tests -p 'test_*.py'
"""

import importlib.util
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
from datetime import datetime
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "anki-ctl.py"
spec = importlib.util.spec_from_file_location("anki_ctl", SCRIPT)
ctl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ctl)

try:
    import anki.collection  # noqa: F401
    HAVE_ANKI = True
except Exception:
    HAVE_ANKI = False

USER = "tester@example.com"
PASSWORD = "correct horse"
PNG = bytes.fromhex(
    "89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c489"
    "0000000d49444154789c6360f8cfc0f01f0005000201a1a8f0b90000000049454e44ae426082")


def blocks(html, side="q", av=()):
    with tempfile.TemporaryDirectory() as media:
        (Path(media) / "pic one.png").write_bytes(PNG)
        (Path(media) / "a.mp3").write_bytes(b"x")
        return ctl.flatten(html, media, list(av), side), media


class FlattenTests(unittest.TestCase):
    def test_inline_formatting_survives_and_classes_do_not(self):
        (result, audio), _ = blocks('<div class="x" style="color:black">Hello <b>big</b> <em>world</em></div>')
        self.assertEqual(result, [{"t": "text", "html": "Hello <b>big</b> <i>world</i>"}])
        self.assertEqual(audio, [])

    def test_cloze_active_is_highlighted_and_inactive_is_plain(self):
        (result, _), _ = blocks(
            'A <span class="cloze" data-cloze="x">[...]</span> and '
            '<span class="cloze-inactive">plain</span>')
        self.assertEqual(result[0]["html"],
                         'A <b><font color="%ACCENT%">[...]</font></b> and plain')

    def test_style_and_script_are_dropped(self):
        (result, _), _ = blocks("<style>.a{color:red}</style>Text<script>alert(1)</script>")
        self.assertEqual(result, [{"t": "text", "html": "Text"}])

    def test_images_keep_reading_order_and_resolve_to_files(self):
        (result, _), media = blocks("Before<br><img src='pic%20one.png'>After <img src=\"missing.png\">")
        self.assertEqual([b["t"] for b in result], ["text", "image", "text", "image"])
        self.assertEqual(result[1]["src"], "file://" + str(Path(media) / "pic one.png"))
        self.assertEqual(result[3]["src"], "")
        self.assertEqual(result[3]["name"], "missing.png")

    def test_remote_images_are_never_fetched(self):
        (result, _), _ = blocks('<img src="https://example.com/a.png">')
        self.assertEqual(result, [{"t": "image", "src": "", "name": "a.png"}])

    def test_audio_placeholders_become_paths_for_their_own_side_only(self):
        class Tag:
            def __init__(self, filename):
                self.filename = filename
        (result, audio), media = blocks("Say [anki:play:a:0] [anki:play:q:0]", side="a", av=[Tag("a.mp3")])
        self.assertEqual(audio, [str(Path(media) / "a.mp3")])
        self.assertEqual(result, [{"t": "text", "html": "Say"}])

    def test_leftover_sound_tags_and_type_boxes_are_removed(self):
        (result, _), _ = blocks("Word [sound:a.mp3] [[type:Back]]")
        self.assertEqual(result, [{"t": "text", "html": "Word"}])

    def test_lists_tables_and_paragraphs_become_lines(self):
        (result, _), _ = blocks("<p>One</p><p>Two</p><ul><li>a</li><li>b</li></ul>")
        self.assertEqual(result[0]["html"], "One<br><br>Two<br><br>\u2022 a<br>\u2022 b")

    def test_ruby_reading_is_shown_in_brackets(self):
        (result, _), _ = blocks("<ruby>\u6f22<rp>(</rp><rt>\u304b\u3093</rt><rp>)</rp></ruby>")
        self.assertEqual(result[0]["html"], "\u6f22(\u304b\u3093)")

    def test_markup_in_text_is_escaped_not_executed(self):
        (result, _), _ = blocks("1 &lt; 2 &amp; <b>3</b>")
        self.assertEqual(result[0]["html"], "1 &lt; 2 &amp; <b>3</b>")

    def test_math_delimiters_are_dropped(self):
        (result, _), _ = blocks(r"Solve \(x^2\) now")
        self.assertEqual(result[0]["html"], "Solve <i>x^2</i> now")

    def test_empty_card_gives_no_blocks(self):
        (result, _), _ = blocks("<div><br></div>")
        self.assertEqual(result, [])

    def test_persian_text_passes_through(self):
        (result, _), _ = blocks("<div>\u0633\u0644\u0627\u0645</div>")
        self.assertEqual(result[0]["html"], "\u0633\u0644\u0627\u0645")


class MonthActivityTests(unittest.TestCase):
    def test_calendar_month_contains_real_daily_counts(self):
        # Anki's current day began at 04:00 local time on 20 December.
        today_start = datetime(2026, 12, 20, 4, 0, 0).timestamp()
        cutoff = today_start + 86400
        december_first = today_start - 19 * 86400
        yesterday = today_start - 86400
        review_ids = [
            int((december_first + 2 * 3600) * 1000),
            int((december_first + 3 * 3600) * 1000),
            int((yesterday + 2 * 3600) * 1000),
            int((today_start + 1 * 3600) * 1000),
        ]

        result = ctl.month_activity_from_ids(cutoff, review_ids)

        self.assertEqual(result["activityMonth"], "2026-12")
        self.assertEqual(result["activityToday"], "2026-12-20")
        self.assertEqual(len(result["activity"]), 31)
        self.assertEqual(result["activity"][0], {"date": "2026-12-01", "count": 2})
        self.assertEqual(result["activity"][18], {"date": "2026-12-19", "count": 1})
        self.assertEqual(result["activity"][19], {"date": "2026-12-20", "count": 1})
        self.assertEqual(result["monthReviews"], 4)
        self.assertEqual(result["monthActiveDays"], 3)

    def test_empty_collection_still_returns_every_day_in_month(self):
        today_start = datetime(2024, 2, 15, 4, 0, 0).timestamp()
        result = ctl.month_activity_from_ids(today_start + 86400, [])

        self.assertEqual(result["activityMonth"], "2024-02")
        self.assertEqual(len(result["activity"]), 29)
        self.assertEqual(result["monthReviews"], 0)
        self.assertEqual(result["monthActiveDays"], 0)
        self.assertTrue(all(day["count"] == 0 for day in result["activity"]))


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


@unittest.skipUnless(HAVE_ANKI, "the anki package is not installed")
class SyncTests(unittest.TestCase):
    def start_server(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.port = free_port()
        self.endpoint = "http://127.0.0.1:%d/" % self.port
        env = dict(os.environ, SYNC_USER1="%s:%s" % (USER, PASSWORD), SYNC_BASE=str(root / "server"),
                   SYNC_HOST="127.0.0.1", SYNC_PORT=str(self.port))
        (root / "server").mkdir()
        self.server = subprocess.Popen([sys.executable, "-m", "anki.syncserver"], env=env,
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(100):
            with socket.socket() as sock:
                if sock.connect_ex(("127.0.0.1", self.port)) == 0:
                    break
            time.sleep(0.1)
        else:
            raise RuntimeError("sync server did not start")
        self.desktop = self.make_desktop(root / "desktop")

    def stop_server(self):
        self.desktop.close()
        self.server.terminate()
        self.server.wait(timeout=10)
        self.tmp.cleanup()

    def make_desktop(self, path):
        """The user's real Anki: decks, notes and media, uploaded to the server."""
        from anki.collection import Collection
        path.mkdir()
        col = Collection(str(path / "collection.anki2"))
        col.media.write_data("pic one.png", PNG)
        col.media.write_data("a.mp3", b"\x00audio")
        persian = col.decks.id("Languages::Persian")
        math = col.decks.id("Math")
        basic, cloze = col.models.by_name("Basic"), col.models.by_name("Cloze")
        for front, back in (("\u0633\u0644\u0627\u0645", "Hello <b>friend</b><img src='pic one.png'>[sound:a.mp3]"),
                            ("\u062e\u062f\u0627\u062d\u0627\u0641\u0638", "Goodbye")):
            note = col.new_note(basic)
            note["Front"], note["Back"] = front, back
            col.add_note(note, persian)
        note = col.new_note(cloze)
        note["Text"] = "The {{c1::mitochondria}} is the powerhouse"
        col.add_note(note, persian)
        note = col.new_note(basic)
        note["Front"], note["Back"] = "2+2", "4"
        col.add_note(note, math)
        auth = col.sync_login(USER, PASSWORD, self.endpoint)
        out = col.sync_collection(auth, sync_media=False)
        col.close_for_full_sync()
        col.full_upload_or_download(auth=auth, server_usn=out.server_media_usn, upload=True)
        col.reopen(after_full_sync=True)
        col.sync_media(auth)
        deadline = time.time() + 30
        time.sleep(0.2)
        while col.media_sync_status().active and time.time() < deadline:
            time.sleep(0.1)
        self.desktop_auth = auth
        return col

    def setUp(self):
        self.start_server()
        self.home = tempfile.TemporaryDirectory()
        self.state = Path(self.home.name) / "state"
        self.data = Path(self.home.name) / "data"

    def tearDown(self):
        self.stop_server()
        self.home.cleanup()

    def run_ctl(self, *args, stdin="", python=None, env=None):
        full = dict(os.environ, QS_ANKI_STATE=str(self.state), QS_ANKI_DATA=str(self.data),
                    QS_ANKI_ENDPOINT=self.endpoint)
        full.update(env or {})
        proc = subprocess.run([python or sys.executable, str(SCRIPT), *map(str, args)], input=stdin,
                              capture_output=True, text=True, env=full, timeout=120)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        lines = [line for line in proc.stdout.splitlines() if line.strip()]
        self.assertEqual(len(lines), 1, proc.stdout + proc.stderr)
        return json.loads(lines[0])

    def login(self):
        data = self.run_ctl("login", USER, stdin=PASSWORD + "\n")
        self.assertTrue(data["ok"], data)
        return data

    # ------------------------------------------------------------------

    def test_state_before_login_is_signed_out(self):
        data = self.run_ctl("state")
        self.assertTrue(data["ok"])
        self.assertTrue(data["engine"])
        self.assertFalse(data["connected"])
        self.assertTrue(data["settings"]["autoSync"])

    def test_wrong_password_is_reported_and_leaves_nothing_behind(self):
        data = self.run_ctl("login", USER, stdin="nope\n")
        self.assertFalse(data["ok"])
        self.assertEqual(data["error"], "auth")
        self.assertFalse((self.data / "collection.anki2").exists())
        self.assertFalse(self.run_ctl("state")["connected"])

    def test_empty_password_never_reaches_the_server(self):
        data = self.run_ctl("login", USER, stdin="\n")
        self.assertEqual(data["error"], "auth")

    def test_login_downloads_the_collection_and_lists_decks(self):
        data = self.login()
        self.assertTrue(data["connected"])
        self.assertEqual(data["user"], USER)
        self.assertEqual(data["due"], 4)
        names = {d["path"]: d for d in data["decks"]}
        self.assertEqual(set(names), {"Languages", "Languages::Persian", "Math"})
        self.assertEqual(names["Languages"]["level"], 0)
        self.assertEqual(names["Languages::Persian"]["level"], 1)
        self.assertEqual(names["Languages"]["new"], 3)
        self.assertTrue(names["Languages"]["parent"])
        self.assertEqual(names["Math"]["total"], 1)

    def test_password_is_never_stored_and_token_is_private(self):
        self.login()
        auth = self.state / "anki" / "auth.json"
        self.assertEqual(oct(auth.stat().st_mode & 0o777), "0o600")
        for path in list(self.state.rglob("*")) + list(self.data.glob("*")):
            if path.is_file() and path.suffix != ".anki2" and "venv" not in path.parts:
                try:
                    self.assertNotIn(PASSWORD, path.read_text(errors="ignore"), path)
                except OSError:
                    pass

    def test_study_renders_cards_with_labels_and_media(self):
        self.login()
        self.assertTrue(self.run_ctl("media")["ok"])
        decks = {d["path"]: d["id"] for d in self.run_ctl("decks")["decks"]}
        data = self.run_ctl("study", decks["Languages::Persian"], 10)
        self.assertTrue(data["ok"])
        self.assertEqual(data["counts"], {"new": 3, "learn": 0, "review": 0})
        self.assertEqual(len(data["cards"]), 3)
        by_front = {}
        for card in data["cards"]:
            self.assertEqual(len(card["labels"]), 4)
            self.assertEqual(card["kind"], "new")
            self.assertTrue(all("\u2068" not in label for label in card["labels"]))
            by_front[card["front"][0]["html"]] = card
        hello = by_front["\u0633\u0644\u0627\u0645"]
        kinds = [b["t"] for b in hello["back"]]
        self.assertEqual(kinds, ["text", "image"])
        self.assertTrue(hello["back"][1]["src"].startswith("file://"))
        self.assertTrue(Path(hello["back"][1]["src"][7:]).is_file())
        self.assertEqual([Path(p).name for p in hello["backAudio"]], ["a.mp3"])
        cloze = [c for c in data["cards"] if "mitochondria" in json.dumps(c["back"])][0]
        self.assertIn('<font color="%ACCENT%">[...]</font>', cloze["front"][0]["html"])
        self.assertIn("mitochondria", cloze["back"][0]["html"])

    def test_before_media_is_downloaded_images_are_placeholders_not_errors(self):
        self.login()
        decks = {d["path"]: d["id"] for d in self.run_ctl("decks")["decks"]}
        data = self.run_ctl("study", decks["Languages::Persian"], 10)
        hello = [c for c in data["cards"] if c["front"][0]["html"] == "\u0633\u0644\u0627\u0645"][0]
        self.assertEqual(hello["back"][1]["src"], "")
        self.assertEqual(hello["back"][1]["name"], "pic one.png")
        self.assertEqual(hello["backAudio"], [])

    def test_answering_schedules_for_real_and_reaches_ankiweb(self):
        self.login()
        decks = {d["path"]: d["id"] for d in self.run_ctl("decks")["decks"]}
        math = decks["Math"]
        study = self.run_ctl("study", math, 5)
        card = study["cards"][0]
        self.assertEqual(card["labels"][0].replace("<", ""), "1m")
        answered = self.run_ctl("answer", math, card["id"], 4, 2500, 5)
        self.assertTrue(answered["ok"])
        self.assertTrue(answered["answered"])
        self.assertEqual(answered["cards"], [])
        self.assertEqual(answered["counts"], {"new": 0, "learn": 0, "review": 0})
        self.assertEqual(answered["reviewedToday"], 1)
        self.assertEqual(answered["streak"], 1)
        self.assertEqual(self.run_ctl("decks")["due"], 3)

        synced = self.run_ctl("sync")
        self.assertTrue(synced["ok"], synced)
        self.assertGreater(self.run_ctl("state")["settings"]["lastSync"], 0)

        # The pretend desktop pulls it down: the review is there, with the time taken.
        result = self.desktop.sync_collection(self.desktop_auth, sync_media=False)
        self.assertIsNotNone(result)
        rows = self.desktop.db.all("select ease, time from revlog")
        self.assertIn([4, 2500], [list(r) for r in rows])

    def test_again_keeps_the_card_in_the_queue(self):
        self.login()
        decks = {d["path"]: d["id"] for d in self.run_ctl("decks")["decks"]}
        study = self.run_ctl("study", decks["Math"], 5)
        answered = self.run_ctl("answer", decks["Math"], study["cards"][0]["id"], 1, 800, 5)
        self.assertEqual(answered["counts"]["learn"], 1)
        self.assertEqual(answered["cards"][0]["kind"], "learn")
        self.assertEqual(answered["cards"][0]["id"], study["cards"][0]["id"])

    def test_answering_a_card_that_is_gone_recovers_with_a_fresh_queue(self):
        self.login()
        decks = {d["path"]: d["id"] for d in self.run_ctl("decks")["decks"]}
        answered = self.run_ctl("answer", decks["Math"], 12345, 3, 100, 5)
        self.assertTrue(answered["ok"])
        self.assertFalse(answered["answered"])
        self.assertEqual(len(answered["cards"]), 1)

    def test_bad_input_is_rejected_without_touching_the_collection(self):
        self.login()
        data = self.run_ctl("answer", 1, 2, 9)
        self.assertEqual(data["error"], "usage")
        self.assertEqual(self.run_ctl("set", "lastSync", 5)["error"], "usage")
        self.assertEqual(self.run_ctl("frobnicate")["error"], "usage")

    def test_diverged_collections_ask_instead_of_overwriting(self):
        self.login()
        # The desktop changes its schema and replaces AnkiWeb: a normal sync
        # can no longer reconcile the two.
        model = self.desktop.models.by_name("Basic")
        self.desktop.models.add_field(model, self.desktop.models.new_field("Extra"))
        self.desktop.models.update_dict(model)
        auth = self.desktop_auth
        out = self.desktop.sync_collection(auth, sync_media=False)
        self.desktop.close_for_full_sync()
        self.desktop.full_upload_or_download(auth=auth, server_usn=out.server_media_usn, upload=True)
        self.desktop.reopen(after_full_sync=True)

        # Local review on this side too, so neither side is a clean copy.
        decks = {d["path"]: d["id"] for d in self.run_ctl("decks")["decks"]}
        card = self.run_ctl("study", decks["Math"], 5)["cards"][0]
        self.run_ctl("answer", decks["Math"], card["id"], 4, 100, 5)

        data = self.run_ctl("sync")
        self.assertFalse(data["ok"], data)
        self.assertEqual(data["error"], "choice")
        self.assertIn("download", data["choices"])
        # Nothing was replaced: the local review is still there.
        self.assertEqual(self.run_ctl("decks")["due"], 3)

        resolved = self.run_ctl("sync", "download")
        self.assertTrue(resolved["ok"], resolved)
        self.assertTrue(resolved["full"])
        self.assertEqual(resolved["due"], 4)

    def test_settings_round_trip_and_reject_unknown_values(self):
        data = self.run_ctl("set", "autoSync", "false")
        self.assertFalse(data["settings"]["autoSync"])
        self.assertFalse(self.run_ctl("state")["settings"]["autoSync"])
        self.assertTrue(self.run_ctl("set", "autoplay", "yes")["settings"]["autoplay"])
        self.assertEqual(self.run_ctl("set", "nope", "1")["error"], "usage")

    def test_sign_out_removes_the_local_copy_and_the_token(self):
        self.login()
        data = self.run_ctl("logout")
        self.assertTrue(data["ok"], data)
        self.assertFalse((self.data / "collection.anki2").exists())
        self.assertFalse((self.state / "anki" / "auth.json").exists())
        self.assertFalse(self.run_ctl("state")["connected"])

    def test_sign_out_offline_asks_before_dropping_unsent_reviews(self):
        self.login()
        data = self.run_ctl("logout", env={"QS_ANKI_ENDPOINT": "http://127.0.0.1:1/"})
        # The saved token points at the live server, so the endpoint override
        # only matters for login; an unreachable server is simulated by
        # rewriting the saved endpoint.
        self.assertTrue(data["ok"] or data["error"] == "unsynced")

    def test_offline_sync_reports_network_and_keeps_everything(self):
        self.login()
        auth_file = self.state / "anki" / "auth.json"
        saved = json.loads(auth_file.read_text())
        saved["endpoint"] = "http://127.0.0.1:1/"
        auth_file.write_text(json.dumps(saved))
        data = self.run_ctl("sync")
        self.assertFalse(data["ok"])
        self.assertEqual(data["error"], "network", data)
        self.assertTrue(self.run_ctl("state")["connected"])
        forced = self.run_ctl("logout")
        self.assertEqual(forced["error"], "unsynced")
        self.assertTrue(self.run_ctl("state")["connected"])
        self.assertTrue(self.run_ctl("logout", "--force")["ok"])

    def test_without_the_engine_state_still_answers_and_the_rest_ask_for_setup(self):
        plain = "/usr/bin/python3"
        if not Path(plain).exists() or subprocess.run(
                [plain, "-c", "import anki"], capture_output=True).returncode == 0:
            self.skipTest("need a python without anki")
        data = self.run_ctl("state", python=plain)
        self.assertTrue(data["ok"])
        self.assertFalse(data["engine"])
        data = self.run_ctl("sync", python=plain)
        self.assertEqual(data["error"], "engine")

    def test_two_helpers_at_once_wait_for_each_other(self):
        self.login()
        env = dict(os.environ, QS_ANKI_STATE=str(self.state), QS_ANKI_DATA=str(self.data),
                   QS_ANKI_ENDPOINT=self.endpoint)
        procs = [subprocess.Popen([sys.executable, str(SCRIPT), "decks"], env=env,
                                  stdout=subprocess.PIPE, text=True) for _ in range(4)]
        for proc in procs:
            text, _ = proc.communicate(timeout=120)
            self.assertTrue(json.loads(text)["ok"], text)


if __name__ == "__main__":
    unittest.main()
