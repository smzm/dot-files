#!/usr/bin/env python3
"""Tests for the password backend (pass-ctl.py).

They use a throw-away gpg home and password store, so nothing of yours is
touched. They need gpg but no network and no running agent of yours.
"""

import http.server
import json
import os
import shutil
import subprocess
import tempfile
import threading
import unittest
import zipfile
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "pass-ctl.py"
PW = "correct horse"


def run(env, *args, payload=None):
    p = subprocess.run(
        ["python3", str(SCRIPT), *args],
        input=(json.dumps(payload) + "\n") if payload is not None else "",
        capture_output=True,
        text=True,
        env=env,
        timeout=60,
    )
    return json.loads(p.stdout.strip().splitlines()[-1])


@unittest.skipUnless(shutil.which("gpg"), "gpg is not installed")
class PassCtl(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.home = tempfile.mkdtemp(prefix="qs-gnupg-")
        os.chmod(cls.home, 0o700)
        cls.store = tempfile.mkdtemp(prefix="qs-store-")
        cls.env = dict(os.environ, GNUPGHOME=cls.home, PASSWORD_STORE_DIR=cls.store)
        subprocess.run(
            [
                "gpg",
                "--batch",
                "--pinentry-mode",
                "loopback",
                "--passphrase",
                PW,
                "--quick-gen-key",
                "test@example.com",
                "default",
                "default",
                "never",
            ],
            capture_output=True,
            env=cls.env,
            check=True,
            timeout=120,
        )
        Path(cls.store, ".gpg-id").write_text("test@example.com\n")

    @classmethod
    def tearDownClass(cls):
        subprocess.run(
            ["gpgconf", "--kill", "gpg-agent"], env=cls.env, capture_output=True
        )
        shutil.rmtree(cls.home, ignore_errors=True)
        shutil.rmtree(cls.store, ignore_errors=True)

    def test_01_roundtrip(self):
        r = run(
            self.env,
            "save",
            payload={
                "name": "mail/gmail",
                "password": "p@ss w0rd",
                "user": "me@gmail.com",
                "url": "https://mail.google.com",
                "notes": "first line\nsecond line",
                "otp": "otpauth://totp/Google:me?secret=JBSWY3DPEHPK3PXP&issuer=Google",
                "extraOtps": [
                    "otpauth://totp/Google:backup?secret=JBSWY3DPEHPK3PXP&issuer=Google"
                ],
            },
        )
        self.assertTrue(r.get("ok"), r)
        self.assertEqual(run(self.env, "list")["entries"], ["mail/gmail"])
        e = run(self.env, "show", "mail/gmail", payload={"passphrase": PW})
        self.assertEqual(e["password"], "p@ss w0rd")
        self.assertEqual(e["user"], "me@gmail.com")
        self.assertEqual(e["url"], "https://mail.google.com")
        self.assertEqual(e["notes"], "first line\nsecond line")
        self.assertTrue(e["otp"].startswith("otpauth://totp/"))
        self.assertEqual(len(e["otps"]), 2)

    def test_02_wrong_password(self):
        run(self.env, "forget")
        r = run(self.env, "unlock", payload={"passphrase": "nope"})
        self.assertEqual(r.get("error"), "wrong")
        r = run(self.env, "unlock", payload={"passphrase": PW})
        self.assertTrue(r.get("ok"), r)
        # Unlock already returns metadata and live codes, so the card does not
        # need extra helper round trips before showing OTP codes.
        self.assertIn("mail/gmail", r.get("meta", {}))
        self.assertEqual(len(r.get("codes", {})), 2)
        self.assertTrue(all("code" in c for c in r["codes"].values()))

    def test_03_edit_rename_remove(self):
        run(self.env, "save", payload={"name": "bank", "password": "one"})
        # Same name again, not an edit: refused.
        r = run(self.env, "save", payload={"name": "bank", "password": "two"})
        self.assertEqual(r["error"], "Already exists")
        r = run(
            self.env, "save", payload={"name": "bank", "old": "bank", "password": "two"}
        )
        self.assertTrue(r.get("ok"), r)
        r = run(
            self.env,
            "save",
            payload={"name": "money/bank", "old": "bank", "password": "two"},
        )
        self.assertTrue(r.get("ok"), r)
        self.assertNotIn("bank", run(self.env, "list")["entries"])
        e = run(self.env, "show", "money/bank", payload={"passphrase": PW})
        self.assertEqual(e["password"], "two")
        self.assertTrue(run(self.env, "remove", "money/bank").get("ok"))
        # The emptied folder is gone too.
        self.assertFalse(Path(self.store, "money").exists())

    def test_04_meta_lists_otp(self):
        run(
            self.env,
            "save",
            payload={
                "name": "otp/github",
                "otp": "otpauth://totp/GitHub:me?secret=JBSWY3DPEHPK3PXP&issuer=GitHub",
            },
        )
        m = run(self.env, "meta", payload={"passphrase": PW})["meta"]
        self.assertEqual(m["mail/gmail"]["user"], "me@gmail.com")
        self.assertEqual(m["mail/gmail"]["issuer"], "Google")
        self.assertEqual(len(m["mail/gmail"]["otps"]), 2)
        self.assertTrue(m["mail/gmail"]["hasPassword"])
        self.assertFalse(m["otp/github"]["hasPassword"])
        self.assertNotIn("password", m["mail/gmail"])

    def test_05_names_are_checked(self):
        for bad in ("../x", "/etc/passwd", "a//b", ".hidden", ""):
            r = run(self.env, "save", payload={"name": bad, "password": "x"})
            self.assertEqual(r.get("error"), "Bad name", bad)

    def test_06_files_are_private(self):
        mode = Path(self.store, "mail", "gmail.gpg").stat().st_mode & 0o777
        self.assertEqual(mode, 0o600)

    def test_07_generate(self):
        pw = run(self.env, "generate", "24")["password"]
        self.assertEqual(len(pw), 24)
        self.assertTrue(any(c.isdigit() for c in pw) and any(c.isupper() for c in pw))
        self.assertTrue(run(self.env, "generate", "12", "0")["password"].isalnum())

    def test_08_meta_reports_unreadable_entries(self):
        run(self.env, "save", payload={"name": "known-good", "password": "valid"})
        corrupt = Path(self.store, "aaa-corrupt.gpg")
        corrupt.write_bytes(b"not an OpenPGP message")
        try:
            unlocked = run(self.env, "unlock", payload={"passphrase": PW})
            self.assertTrue(unlocked.get("ok"), unlocked)
            result = run(self.env, "meta", payload={"passphrase": PW})
            self.assertEqual([e["name"] for e in result["errors"]], ["aaa-corrupt"])
            self.assertIn("known-good", result["meta"])
        finally:
            corrupt.unlink(missing_ok=True)

    def test_09_folders_and_move(self):
        r = run(
            self.env, "folder", payload={"action": "create", "path": "archive-test"}
        )
        self.assertTrue(r.get("ok"), r)
        self.assertIn("archive-test", run(self.env, "list")["folders"])
        r = run(
            self.env,
            "folder",
            payload={"action": "create", "path": "archive-test/empty"},
        )
        self.assertTrue(r.get("ok"), r)
        self.assertIn("archive-test/empty", run(self.env, "list")["folders"])
        r = run(
            self.env, "folder", payload={"action": "create", "path": "archive-test"}
        )
        self.assertEqual(r.get("error"), "Already exists")

        self.assertTrue(
            run(
                self.env, "save", payload={"name": "move-me", "password": "secret"}
            ).get("ok")
        )
        r = run(
            self.env,
            "move",
            payload={
                "old": "move-me",
                "name": "archive-test/move-me",
                "passphrase": PW,
            },
        )
        self.assertTrue(r.get("ok"), r)
        self.assertNotIn("move-me", run(self.env, "list")["entries"])
        e = run(self.env, "show", "archive-test/move-me", payload={"passphrase": PW})
        self.assertEqual(e["password"], "secret")

        # Renaming a folder moves the entries and subfolders inside it.
        r = run(
            self.env,
            "move",
            payload={"old": "archive-test", "name": "archive-renamed"},
        )
        self.assertTrue(r.get("ok"), r)
        folders = run(self.env, "list")["folders"]
        self.assertIn("archive-renamed", folders)
        self.assertIn("archive-renamed/empty", folders)
        self.assertNotIn("archive-test", folders)
        self.assertIn("archive-renamed/move-me", run(self.env, "list")["entries"])

        r = run(
            self.env,
            "move",
            payload={"old": "archive-renamed", "name": "archive-renamed/inside"},
        )
        self.assertEqual(r.get("error"), "Bad name")

        # Removing a folder removes everything inside it.
        r = run(
            self.env,
            "folder",
            payload={"action": "remove", "path": "archive-renamed"},
        )
        self.assertTrue(r.get("ok"), r)
        listing = run(self.env, "list")
        self.assertNotIn("archive-renamed", listing["folders"])
        self.assertNotIn("archive-renamed/move-me", listing["entries"])

    def test_10_favicons_cache(self):
        png = b"\x89PNG\r\n\x1a\n" + b"test-icon"
        handler = type(
            "IconHandler",
            (http.server.BaseHTTPRequestHandler,),
            {
                "do_GET": lambda h: (
                    (
                        h.send_response(200),
                        h.send_header("Content-Type", "image/png"),
                        h.send_header("Content-Length", str(len(png))),
                        h.end_headers(),
                        h.wfile.write(png),
                    )
                    if h.path.endswith("favicon.ico")
                    else (h.send_response(404), h.end_headers())
                ),
                "log_message": lambda *a: None,
            },
        )
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        cache = tempfile.mkdtemp(prefix="qs-pass-icons-")
        env = dict(self.env, XDG_CACHE_HOME=cache)
        try:
            host = "127.0.0.1:%d" % server.server_address[1]
            r = run(env, "favicons", payload={"urls": ["http://" + host + "/login"]})
            self.assertIn(host, r.get("icons", {}), r)
            icon = Path(r["icons"][host])
            self.assertTrue(icon.is_file())
            self.assertTrue(str(icon).startswith(cache))
            self.assertEqual(icon.suffix, ".png")
            server.shutdown()
            server.server_close()
            again = run(env, "favicons", payload={"urls": ["http://" + host + "/"]})
            self.assertEqual(again["icons"].get(host), str(icon))
        finally:
            server.shutdown()
            server.server_close()
            shutil.rmtree(cache, ignore_errors=True)

    def test_10a_icon_index_shows_icons_without_decrypting(self):
        import hashlib

        cache = tempfile.mkdtemp(prefix="qs-pass-index-")
        env = dict(self.env, XDG_CACHE_HOME=cache)
        try:
            run(
                self.env,
                "save",
                payload={
                    "name": "idx/site",
                    "password": "pw1",
                    "user": "u",
                    "url": "https://www.Example.org/login",
                    "passphrase": PW,
                },
            )
            run(
                self.env,
                "save",
                payload={
                    "name": "idx/plain",
                    "password": "pw2",
                    "user": "u",
                    "passphrase": PW,
                },
            )
            # Nothing cached yet: the index is empty and no passphrase is needed.
            self.assertEqual(run(env, "icon-index")["icons"], {})
            # An icon that is already on disk is picked up by `meta` ...
            icons = Path(cache) / "quickshell" / "pass-icons"
            icons.mkdir(parents=True)
            key = hashlib.sha1(b"example.org").hexdigest()[:20]
            (icons / (key + ".png")).write_bytes(b"\x89PNG\r\n\x1a\nx")
            meta = run(env, "meta", payload={"passphrase": PW})
            self.assertIn("idx/site", meta["meta"])
            self.assertEqual(meta["errors"], [])
            # ... and from then on `icon-index` maps entries to icons with no
            # decryption at all, leaving out entries that have no site icon.
            got = run(env, "icon-index")["icons"]
            self.assertEqual(got.get("idx/site"), str(icons / (key + ".png")))
            self.assertNotIn("idx/plain", got)
            # The index file keeps hashed file names only and is private.
            index = icons / "entry-icons.json"
            self.assertNotIn("example.org", index.read_text())
            self.assertEqual(index.stat().st_mode & 0o077, 0)
        finally:
            shutil.rmtree(cache, ignore_errors=True)

    def test_10b_favicon_misses_are_negative_cached(self):
        requests = []

        def do_get(handler):
            requests.append(handler.path)
            handler.send_response(404)
            handler.end_headers()

        handler = type(
            "MissingIconHandler",
            (http.server.BaseHTTPRequestHandler,),
            {"do_GET": do_get, "log_message": lambda *a: None},
        )
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        cache = tempfile.mkdtemp(prefix="qs-pass-icon-miss-")
        env = dict(self.env, XDG_CACHE_HOME=cache)
        try:
            host = "127.0.0.1:%d" % server.server_address[1]
            payload = {"urls": ["http://" + host + "/login"]}
            first = run(env, "favicons", payload=payload)
            self.assertNotIn(host, first.get("icons", {}))
            count_after_first = len(requests)
            self.assertGreater(count_after_first, 0)

            # The second lookup must be served by the negative-cache marker;
            # it must not issue another HTTP request.
            again = run(env, "favicons", payload=payload)
            self.assertNotIn(host, again.get("icons", {}))
            self.assertEqual(len(requests), count_after_first)
        finally:
            server.shutdown()
            server.server_close()
            shutil.rmtree(cache, ignore_errors=True)

    def test_10c_remove_cleans_icon_cache(self):
        import hashlib

        cache = tempfile.mkdtemp(prefix="qs-pass-rmicon-")
        env = dict(self.env, XDG_CACHE_HOME=cache)
        try:
            for name in ("rmicon/one", "rmicon/two"):
                r = run(
                    env,
                    "save",
                    payload={
                        "name": name,
                        "password": "pw",
                        "url": "https://www.Remove-Me.example/login",
                    },
                )
                self.assertTrue(r.get("ok"), r)
            icons = Path(cache) / "quickshell" / "pass-icons"
            icons.mkdir(parents=True)
            key = hashlib.sha1(b"remove-me.example").hexdigest()[:20]
            icon = icons / (key + ".png")
            icon.write_bytes(b"\x89PNG\r\n\x1a\nx")
            meta = run(env, "meta", payload={"passphrase": PW})
            self.assertEqual(meta["errors"], [])
            got = run(env, "icon-index")["icons"]
            self.assertEqual(got.get("rmicon/one"), str(icon))
            self.assertEqual(got.get("rmicon/two"), str(icon))

            # Removing one entry keeps the shared image while the other entry
            # still uses it, but drops that entry from the icon index.
            self.assertTrue(run(env, "remove", "rmicon/one").get("ok"))
            self.assertTrue(icon.is_file())
            index = json.loads((icons / "entry-icons.json").read_text())
            self.assertNotIn("rmicon/one", index)
            self.assertIn("rmicon/two", index)

            # Removing the last entry deletes the related icon from the cache.
            self.assertTrue(run(env, "remove", "rmicon/two").get("ok"))
            self.assertFalse(icon.exists())
            self.assertEqual(run(env, "icon-index")["icons"], {})
            self.assertFalse((Path(self.store) / "rmicon").exists())
        finally:
            shutil.rmtree(cache, ignore_errors=True)

    def test_11_folder_move_reencrypts_for_destination(self):
        subprocess.run(
            [
                "gpg",
                "--batch",
                "--pinentry-mode",
                "loopback",
                "--passphrase",
                PW,
                "--quick-gen-key",
                "other@example.com",
                "default",
                "default",
                "never",
            ],
            capture_output=True,
            env=self.env,
            check=True,
            timeout=120,
        )
        listing = subprocess.run(
            ["gpg", "--with-colons", "--list-keys", "other@example.com"],
            capture_output=True,
            text=True,
            env=self.env,
            check=True,
        ).stdout
        other_ids = {
            line.split(":")[4]
            for line in listing.splitlines()
            if line.startswith(("pub:", "sub:"))
        }
        other = Path(self.store, "other")
        other.mkdir()
        (other / ".gpg-id").write_text("other@example.com\n")

        self.assertTrue(
            run(
                self.env,
                "save",
                payload={"name": "moving/deep/item", "password": "secret"},
            ).get("ok")
        )

        def packet_ids(rel):
            r = subprocess.run(
                ["gpg", "--list-packets", str(Path(self.store, rel))],
                capture_output=True,
                text=True,
                env=self.env,
                check=True,
            ).stdout
            return r

        before = packet_ids("moving/deep/item.gpg")
        self.assertFalse(any(k in before for k in other_ids))

        # Moving across a different .gpg-id re-encrypts the entries inside.
        r = run(
            self.env,
            "move",
            payload={"old": "moving", "name": "other/moving", "passphrase": PW},
        )
        self.assertTrue(r.get("ok"), r)
        moved = packet_ids("other/moving/deep/item.gpg")
        self.assertTrue(any(k in moved for k in other_ids))
        e = run(self.env, "show", "other/moving/deep/item", payload={"passphrase": PW})
        self.assertEqual(e["password"], "secret")

        # Moving back to the root encrypts to the root key again.
        r = run(
            self.env,
            "move",
            payload={"old": "other/moving", "name": "moving", "passphrase": PW},
        )
        self.assertTrue(r.get("ok"), r)
        back = packet_ids("moving/deep/item.gpg")
        self.assertFalse(any(k in back for k in other_ids))
        e = run(self.env, "show", "moving/deep/item", payload={"passphrase": PW})
        self.assertEqual(e["password"], "secret")

        # Folders cannot be created under an entry, nor moved into itself.
        r = run(
            self.env,
            "folder",
            payload={"action": "create", "path": "moving/deep/item/x"},
        )
        self.assertEqual(r.get("error"), "Already exists")
        r = run(
            self.env,
            "folder",
            payload={"action": "create", "path": "moving/deep/item.gpg"},
        )
        self.assertEqual(r.get("error"), "Already exists")


    def test_12_legacy_entry_is_converted_on_unlock(self):
        uri = "otpauth://totp/Legacy:me?secret=JBSWY3DPEHPK3PXP&issuer=Legacy"
        old_text = (
            "oldpass\n"
            "user: old@example.com\n"
            "url: https://old.example\n"
            + uri + "\n"
            "legacy notes\n"
        )
        path = Path(self.store, "legacy-format.gpg")
        enc = subprocess.run(
            [
                "gpg", "--batch", "--quiet", "--yes", "--trust-model", "always",
                "-e", "-r", "test@example.com", "-o", str(path),
            ],
            input=old_text.encode(),
            capture_output=True,
            env=self.env,
            check=True,
            timeout=60,
        )
        self.assertEqual(enc.returncode, 0)
        unlocked = run(self.env, "unlock", payload={"passphrase": PW})
        self.assertTrue(unlocked.get("ok"), unlocked)
        plain = subprocess.run(
            [
                "gpg", "--batch", "--pinentry-mode", "loopback",
                "--passphrase", PW, "--decrypt", str(path),
            ],
            capture_output=True,
            text=True,
            env=self.env,
            check=True,
            timeout=60,
        ).stdout
        self.assertEqual(
            plain,
            "USERNAME: old@example.com\n---\n"
            "PASSWORD: oldpass\n---\n"
            "URL: https://old.example\n---\n"
            "OTPAUTH: " + uri + "\n---\n"
            "METADATA: legacy notes\n---\n",
        )
        e = run(self.env, "show", "legacy-format", payload={"passphrase": PW})
        self.assertEqual(e["password"], "oldpass")
        self.assertEqual(e["user"], "old@example.com")
        self.assertEqual(e["url"], "https://old.example")
        self.assertEqual(e["otp"], uri)
        self.assertEqual(e["notes"], "legacy notes")
        # The file is already labelled, so a later unlock leaves it alone.
        mtime = path.stat().st_mtime_ns
        self.assertTrue(run(self.env, "unlock", payload={"passphrase": PW}).get("ok"))
        self.assertEqual(path.stat().st_mtime_ns, mtime)


@unittest.skipUnless(shutil.which("gpg"), "gpg is not installed")
class PassBackup(unittest.TestCase):
    """Zip backup/restore of the store and its GPG keys."""

    @classmethod
    def setUpClass(cls):
        cls.home = tempfile.mkdtemp(prefix="qs-gnupg-bak-")
        os.chmod(cls.home, 0o700)
        cls.store = tempfile.mkdtemp(prefix="qs-store-bak-")
        cls.env = dict(os.environ, GNUPGHOME=cls.home, PASSWORD_STORE_DIR=cls.store)
        subprocess.run(
            [
                "gpg",
                "--batch",
                "--pinentry-mode",
                "loopback",
                "--passphrase",
                PW,
                "--quick-gen-key",
                "backup@example.com",
                "default",
                "default",
                "never",
            ],
            capture_output=True,
            env=cls.env,
            check=True,
            timeout=120,
        )
        Path(cls.store, ".gpg-id").write_text("backup@example.com\n")
        r = run(
            cls.env,
            "save",
            payload={
                "name": "mail/work",
                "password": "secret-value",
                "user": "me@example.com",
                "url": "https://example.com",
                "otp": "otpauth://totp/Backup:me?secret=JBSWY3DPEHPK3PXP&issuer=Backup",
                "notes": "backup notes\nsecond line",
            },
        )
        assert r.get("ok"), r
        # A hidden store file must travel with the backup too.
        Path(cls.store, ".hidden-note").write_text("keep me\n")
        cls.backup_dir = tempfile.mkdtemp(prefix="qs-pass-backups-")

    @classmethod
    def tearDownClass(cls):
        for env in (getattr(cls, "env", None), getattr(cls, "env2", None)):
            if env:
                subprocess.run(
                    ["gpgconf", "--kill", "gpg-agent"], env=env, capture_output=True
                )
        for path in (
            cls.home,
            cls.store,
            cls.backup_dir,
            getattr(cls, "home2", None),
            getattr(cls, "store2", None),
        ):
            if path:
                shutil.rmtree(path, ignore_errors=True)

    def make_backup(self):
        r = run(self.env, "backup", payload={"passphrase": PW, "dir": self.backup_dir})
        self.assertTrue(r.get("ok"), r)
        return r

    def test_01_backup_zip_contains_store_and_keys(self):
        # No passphrase / a wrong one must not produce a backup.
        self.assertIn(
            "error", run(self.env, "backup", payload={"dir": self.backup_dir})
        )
        bad = run(
            self.env, "backup", payload={"passphrase": "wrong", "dir": self.backup_dir}
        )
        self.assertIn("error", bad)

        r = self.make_backup()
        path = Path(r["path"])
        self.assertTrue(path.is_file())
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(r["summary"]["entries"], 1)
        self.assertTrue(r["summary"]["privateKey"])
        with zipfile.ZipFile(path) as zf:
            names = set(zf.namelist())
            self.assertIn("manifest.json", names)
            self.assertIn("password-store/.gpg-id", names)
            self.assertIn("password-store/.hidden-note", names)
            self.assertIn("password-store/mail/work.gpg", names)
            self.assertIn("keys/public.asc", names)
            self.assertIn("keys/private.asc", names)
            manifest = json.loads(zf.read("manifest.json"))
        self.assertEqual(manifest["format"], "quickshell-pass-backup")
        self.assertEqual(manifest["entries"], 1)
        listed = run(self.env, "list-backups", payload={"dir": self.backup_dir})
        self.assertTrue(any(b["path"] == str(path) for b in listed["backups"]))

    def test_02_restore_onto_fresh_install(self):
        zip_path = self.make_backup()["path"]
        cls = type(self)
        cls.home2 = tempfile.mkdtemp(prefix="qs-gnupg-bak2-")
        os.chmod(cls.home2, 0o700)
        cls.store2 = tempfile.mkdtemp(prefix="qs-store-bak2-")
        cls.env2 = dict(os.environ, GNUPGHOME=cls.home2, PASSWORD_STORE_DIR=cls.store2)
        # Something already in the new store is kept as a pre-restore zip.
        Path(cls.store2, "old.txt").write_text("old")

        r = run(
            cls.env2,
            "restore",
            payload={
                "path": zip_path,
                "passphrase": PW,
                "dir": self.backup_dir,
            },
        )
        self.assertTrue(r.get("ok"), r)
        self.assertEqual(r["restored"]["entries"], 1)
        self.assertTrue(r["restored"]["privateKey"])
        self.assertTrue(r["safetyBackup"] and Path(r["safetyBackup"]).is_file())
        self.assertTrue(Path(cls.store2, ".gpg-id").is_file())
        self.assertEqual(Path(cls.store2, ".hidden-note").read_text(), "keep me\n")
        e = run(cls.env2, "show", "mail/work", payload={"passphrase": PW})
        self.assertEqual(e["password"], "secret-value")
        self.assertEqual(e["user"], "me@example.com")
        self.assertEqual(e["url"], "https://example.com")
        self.assertEqual(e["notes"], "backup notes\nsecond line")
        self.assertEqual(
            e["otp"],
            "otpauth://totp/Backup:me?secret=JBSWY3DPEHPK3PXP&issuer=Backup",
        )
        keys = subprocess.run(
            ["gpg", "--batch", "--list-secret-keys", "backup@example.com"],
            capture_output=True,
            text=True,
            env=cls.env2,
        )
        self.assertEqual(keys.returncode, 0)
        self.assertIn("backup@example.com", keys.stdout)

        # Restoring without the master password still works, but says that
        # no safety copy of the old store could be made.
        r = run(cls.env2, "restore", payload={"path": zip_path, "dir": self.backup_dir})
        self.assertTrue(r.get("ok"), r)
        self.assertIsNone(r["safetyBackup"])
        self.assertIn("password", r["safetyError"].lower())

    def test_03_rejects_bad_and_unsafe_archives(self):
        bad = Path(self.backup_dir) / "not-a-backup.zip"
        bad.write_bytes(b"not a zip")
        r = run(self.env, "restore", payload={"path": str(bad)})
        self.assertIn("error", r)

        evil = Path(self.backup_dir) / "evil.zip"
        with zipfile.ZipFile(evil, "w") as zf:
            zf.writestr(
                "manifest.json",
                json.dumps(
                    {
                        "format": "quickshell-pass-backup",
                        "version": 1,
                    }
                ),
            )
            zf.writestr("password-store/../evil.txt", "bad")
        r = run(self.env, "restore", payload={"path": str(evil)})
        self.assertIn("error", r)
        self.assertFalse((Path(self.store).parent / "evil.txt").exists())


    def test_04_backup_carries_cached_site_icons(self):
        import hashlib

        cache = tempfile.mkdtemp(prefix="qs-pass-bak-icons-")
        env = dict(self.env, XDG_CACHE_HOME=cache)
        home2 = tempfile.mkdtemp(prefix="qs-gnupg-bak-icons-")
        os.chmod(home2, 0o700)
        store2 = tempfile.mkdtemp(prefix="qs-store-bak-icons-")
        cache2 = tempfile.mkdtemp(prefix="qs-pass-bak-icons2-")
        env2 = dict(
            self.env,
            GNUPGHOME=home2,
            PASSWORD_STORE_DIR=store2,
            XDG_CACHE_HOME=cache2,
        )
        try:
            icons = Path(cache) / "quickshell" / "pass-icons"
            icons.mkdir(parents=True)
            key = hashlib.sha1(b"example.com").hexdigest()[:20]
            icon = icons / (key + ".png")
            icon.write_bytes(b"\x89PNG\r\n\x1a\nbackup-icon")
            meta = run(env, "meta", payload={"passphrase": PW})
            self.assertEqual(meta["errors"], [])

            r = run(env, "backup", payload={"passphrase": PW, "dir": self.backup_dir})
            self.assertTrue(r.get("ok"), r)
            self.assertGreaterEqual(r["summary"].get("icons", 0), 1)
            with zipfile.ZipFile(r["path"]) as zf:
                names = set(zf.namelist())
                self.assertIn("icons/" + key + ".png", names)
                self.assertIn("icons/entry-icons.json", names)

            restored = run(
                env2,
                "restore",
                payload={"path": r["path"], "passphrase": PW, "dir": self.backup_dir},
            )
            self.assertTrue(restored.get("ok"), restored)
            self.assertGreaterEqual(restored["restored"].get("icons", 0), 1)
            restored_icon = Path(cache2) / "quickshell" / "pass-icons" / (key + ".png")
            self.assertTrue(restored_icon.is_file())
            got = run(env2, "icon-index")["icons"]
            self.assertEqual(got.get("mail/work"), str(restored_icon))
        finally:
            subprocess.run(
                ["gpgconf", "--kill", "gpg-agent"], env=env2, capture_output=True
            )
            for path in (cache, home2, store2, cache2):
                shutil.rmtree(path, ignore_errors=True)


@unittest.skipUnless(shutil.which("gpg"), "gpg is not installed")
class PassSetup(unittest.TestCase):
    """First-run setup from the card: status, key generation, store creation."""

    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="qs-gnupg-setup-")
        os.chmod(self.home, 0o700)
        self.parent = tempfile.mkdtemp(prefix="qs-store-parent-")
        self.store = str(Path(self.parent) / "store")
        self.env = dict(os.environ, GNUPGHOME=self.home, PASSWORD_STORE_DIR=self.store)

    def tearDown(self):
        subprocess.run(
            ["gpgconf", "--kill", "gpg-agent"], env=self.env, capture_output=True
        )
        shutil.rmtree(self.home, ignore_errors=True)
        shutil.rmtree(self.parent, ignore_errors=True)

    def test_01_status_and_generate_key_and_store(self):
        status = run(self.env, "status")
        self.assertFalse(status["exists"])
        self.assertFalse(status["gpgId"])
        self.assertEqual(status["secretKeyCount"], 0)
        self.assertEqual(status["publicKeyCount"], 0)
        self.assertEqual(status["keys"], [])
        self.assertEqual(status["recipients"], [])

        # A short master password is refused before touching the store.
        bad = run(
            self.env,
            "init",
            payload={
                "mode": "generate",
                "name": "Fresh User",
                "email": "fresh@example.com",
                "passphrase": "short",
            },
        )
        self.assertIn("error", bad)
        self.assertFalse(Path(self.store).exists())

        created = run(
            self.env,
            "init",
            payload={
                "mode": "generate",
                "name": "Fresh User",
                "email": "fresh@example.com",
                "passphrase": "master-password",
            },
        )
        self.assertTrue(created.get("ok"), created)
        self.assertTrue(created["generated"])
        self.assertIn("fresh@example.com", created["uid"])
        gid = Path(self.store, ".gpg-id").read_text().strip()
        self.assertEqual(gid, created["recipient"])
        self.assertEqual(Path(self.store).stat().st_mode & 0o777, 0o700)
        self.assertEqual(Path(self.store, ".gpg-id").stat().st_mode & 0o777, 0o600)

        status = run(self.env, "status")
        self.assertTrue(status["exists"])
        self.assertTrue(status["gpgId"])
        self.assertEqual(status["secretKeyCount"], 1)
        self.assertEqual(status["publicKeyCount"], 1)
        self.assertEqual(status["keys"][0]["fingerprint"], created["recipient"])
        self.assertEqual(status["keys"][0]["email"], "fresh@example.com")
        self.assertEqual(
            status["recipients"],
            [
                {"id": created["recipient"], "secret": True},
            ],
        )

        saved = run(
            self.env,
            "save",
            payload={
                "name": "mail/test",
                "password": "secret",
                "otp": "otpauth://totp/Test:me?secret=JBSWY3DPEHPK3PXP&issuer=Test",
            },
        )
        self.assertTrue(saved.get("ok"), saved)
        self.assertEqual(
            run(self.env, "unlock", payload={"passphrase": "wrong"}).get("error"),
            "wrong",
        )
        self.assertTrue(
            run(self.env, "unlock", payload={"passphrase": "master-password"}).get("ok")
        )

        # A configured store with entries is never overwritten by setup.
        again = run(
            self.env,
            "init",
            payload={
                "mode": "generate",
                "name": "Other",
                "email": "other@example.com",
                "passphrase": "another-pass",
            },
        )
        self.assertIn("error", again)

    def test_02_reuse_existing_key_for_a_new_store(self):
        created = run(
            self.env,
            "init",
            payload={
                "mode": "generate",
                "name": "Fresh User",
                "email": "fresh@example.com",
                "passphrase": "master-password",
            },
        )
        self.assertTrue(created.get("ok"), created)
        other_store = str(Path(self.parent) / "second-store")
        env2 = dict(self.env, PASSWORD_STORE_DIR=other_store)
        status = run(env2, "status")
        self.assertFalse(status["exists"])
        self.assertEqual(status["secretKeyCount"], 1)
        fp = status["keys"][0]["fingerprint"]
        second = run(env2, "init", payload={"mode": "existing", "recipient": fp})
        self.assertTrue(second.get("ok"), second)
        self.assertFalse(second["generated"])
        self.assertEqual(Path(other_store, ".gpg-id").read_text().strip(), fp)
        saved = run(env2, "save", payload={"name": "site", "password": "pw"})
        self.assertTrue(saved.get("ok"), saved)
        shown = run(env2, "show", "site", payload={"passphrase": "master-password"})
        self.assertEqual(shown["password"], "pw")

    def test_03_store_with_missing_secret_key_is_reported(self):
        Path(self.store).mkdir()
        Path(self.store, ".gpg-id").write_text("missing@example.com\n")
        status = run(self.env, "status")
        self.assertTrue(status["exists"])
        self.assertTrue(status["gpgId"])
        self.assertEqual(
            status["recipients"],
            [
                {"id": "missing@example.com", "secret": False},
            ],
        )
        # Selecting a key that does not exist is refused.
        r = run(
            self.env,
            "init",
            payload={
                "mode": "existing",
                "recipient": "missing@example.com",
            },
        )
        self.assertIn("error", r)


class Totp(unittest.TestCase):
    """RFC 6238 test vectors (secret is ASCII 12345678901234567890)."""

    def load(self):
        import importlib.util

        spec = importlib.util.spec_from_file_location("pass_ctl", SCRIPT)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod

    def test_rfc6238(self):
        m = self.load()
        sha1 = "otpauth://totp/x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8"
        self.assertEqual(m.totp(sha1, now=59)[0], "94287082")
        self.assertEqual(m.totp(sha1, now=1111111109)[0], "07081804")
        self.assertEqual(m.totp(sha1, now=20000000000)[0], "65353130")
        sha256 = (
            "otpauth://totp/x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA"
            "&digits=8&algorithm=SHA256"
        )
        self.assertEqual(m.totp(sha256, now=59)[0], "46119246")

    def test_countdown(self):
        m = self.load()
        code, period, left = m.totp("otpauth://totp/x?secret=JBSWY3DPEHPK3PXP", now=100)
        self.assertEqual((period, round(left)), (30, 20))
        self.assertEqual(len(code), 6)

    def test_parse_and_build(self):
        m = self.load()
        e = m.parse_entry("pw\nusername: bob\nWebsite: x.org\nnote a\n\nnote b\n")
        self.assertEqual(
            (e["user"], e["userKey"], e["url"], e["urlKey"]),
            ("bob", "username", "x.org", "Website"),
        )
        self.assertEqual(e["notes"], "note a\n\nnote b")
        expected = (
            "USERNAME: bob\n---\n"
            "PASSWORD: pw\n---\n"
            "URL: x.org\n---\n"
            "OTPAUTH: \n---\n"
            "METADATA: note a\n\nnote b\n---\n"
        )
        self.assertEqual(m.build_entry(e), expected)
        again = m.parse_entry(expected)
        self.assertEqual(
            (again["user"], again["password"], again["url"], again["notes"], again["otps"]),
            ("bob", "pw", "x.org", "note a\n\nnote b", []),
        )

    def test_parse_labelled_layout_and_multiple_otps(self):
        m = self.load()
        one = "otpauth://totp/One:alice?secret=JBSWY3DPEHPK3PXP&issuer=One"
        two = "otpauth://totp/Two:alice?secret=JBSWY3DPEHPK3PXP&issuer=Two"
        text = (
            "USERNAME: alice\n---\n"
            "PASSWORD: s3cret\n---\n"
            "URL: https://example.com\n---\n"
            "OTPAUTH: " + one + "\n---\n"
            "OTPAUTH: //totp/Two:alice?secret=JBSWY3DPEHPK3PXP&issuer=Two\n---\n"
            "METADATA: first line\nsecond line\n---\n"
        )
        e = m.parse_entry(text)
        self.assertEqual(e["user"], "alice")
        self.assertEqual(e["password"], "s3cret")
        self.assertEqual(e["url"], "https://example.com")
        self.assertEqual(e["otps"], [one, two])
        self.assertEqual(e["notes"], "first line\nsecond line")
        self.assertEqual(
            m.build_entry(e),
            (
                "USERNAME: alice\n---\n"
                "PASSWORD: s3cret\n---\n"
                "URL: https://example.com\n---\n"
                "OTPAUTH: " + one + "\n---\n"
                "OTPAUTH: " + two + "\n---\n"
                "METADATA: first line\nsecond line\n---\n"
            ),
        )
        empty = m.parse_entry(
            "USERNAME: \n---\nPASSWORD: pw\n---\nURL: \n---\n"
            "OTPAUTH: \n---\nMETADATA: \n---\n"
        )
        self.assertEqual(
            (empty["user"], empty["password"], empty["url"], empty["otps"], empty["notes"]),
            ("", "pw", "", [], ""),
        )

    def test_parse_otp_uri_variants_and_multiple_tokens(self):
        m = self.load()
        uri1 = "otpauth://totp/Issuer:alice?secret=JBSWY3DPEHPK3PXP&issuer=Issuer"
        uri2 = "otpauth://totp/Issuer:backup?secret=JBSWY3DPEHPK3PXP&issuer=Issuer"
        entry = m.parse_entry(
            "pw\nuser: alice@example.com\notp: "
            + uri1
            + "\notpauth: "
            + uri2
            + "\nnotes\n"
        )
        self.assertEqual(entry["otp"], uri1)
        self.assertEqual(entry["otps"], [uri1, uri2])
        self.assertEqual(entry["notes"], "notes")

        upper_prefix = m.parse_entry("OTP: " + uri1 + "\n")
        self.assertEqual(upper_prefix["password"], "")
        self.assertEqual(upper_prefix["otp"], uri1)

        standalone = m.parse_entry(uri1 + "\n")
        self.assertEqual(standalone["password"], "")
        self.assertEqual(standalone["otp"], uri1)

        prefixed_standalone = m.parse_entry("otp: " + uri1 + "\n")
        self.assertEqual(prefixed_standalone["password"], "")
        self.assertEqual(prefixed_standalone["otp"], uri1)

    def test_parse_legacy_pass_otp_format(self):
        m = self.load()
        entry = m.parse_entry(
            "pw\notp_secret: JBSWY3DPEHPK3PXP\notp_type: totp\n"
            "otp_algorithm: sha1\notp_period: 30\notp_digits: 6\n"
        )
        self.assertEqual(len(entry["otps"]), 1)
        self.assertTrue(entry["otp"].startswith("otpauth://totp/"))
        self.assertEqual(entry["notes"], "")
        self.assertEqual(m.totp(entry["otp"], now=100)[1:], (30, 20))

        standalone = m.parse_entry("otp_secret: JBSWY3DPEHPK3PXP\notp_type: totp\n")
        self.assertEqual(standalone["password"], "")
        self.assertTrue(standalone["otp"].startswith("otpauth://totp/"))

    def test_build_entry_preserves_multiple_otp_uris(self):
        m = self.load()
        one = "otpauth://totp/one?secret=JBSWY3DPEHPK3PXP"
        two = "otpauth://totp/two?secret=JBSWY3DPEHPK3PXP"
        expected = (
            "USERNAME: \n---\n"
            "PASSWORD: pw\n---\n"
            "URL: \n---\n"
            "OTPAUTH: " + one + "\n---\n"
            "OTPAUTH: " + two + "\n---\n"
            "METADATA: \n---\n"
        )
        self.assertEqual(
            m.build_entry({"password": "pw", "otp": one, "extraOtps": [two]}),
            expected,
        )
        self.assertEqual(m.parse_entry(expected)["otps"], [one, two])


if __name__ == "__main__":
    unittest.main()
