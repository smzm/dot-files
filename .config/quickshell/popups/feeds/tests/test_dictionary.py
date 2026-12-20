import gzip, hashlib, io, json, os, struct, subprocess, sys, tarfile, tempfile, unittest, zipfile
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "dictionary.py"


class DictionaryTest(unittest.TestCase):
    def test_install_lookup_and_remove(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            body = b"house\nHaus"
            buffer = io.BytesIO()
            with tarfile.open(fileobj=buffer, mode="w:xz") as tar:
                for name, data in (("eng-deu/eng-deu.index", b"house\tA\tK\n"),
                                   ("eng-deu/eng-deu.dict.dz", gzip.compress(body))):
                    info = tarfile.TarInfo(name)
                    info.size = len(data)
                    tar.addfile(info, io.BytesIO(data))
            archive = tmp / "d.tar.xz"
            archive.write_bytes(buffer.getvalue())
            catalog = tmp / "c.json"
            catalog.write_text(json.dumps([{"name": "eng-deu", "releases": [{
                "platform": "dictd", "URL": archive.as_uri(), "size": "1",
                "checksum": hashlib.sha512(buffer.getvalue()).hexdigest()}]}]))
            env = dict(os.environ, QS_DICT_DIR=str(tmp / "d"), QS_DICT_CATALOG=catalog.as_uri())

            def run(*args):
                out = subprocess.run([sys.executable, str(SCRIPT), *args], env=env,
                                     capture_output=True, text=True).stdout
                return json.loads(out)

            items = {i["name"]: i["installed"] for i in run("install", "eng-deu")["items"]}
            self.assertTrue(items["eng-deu"])
            meaning = run("lookup", "--lang", "en", "--to", "deu", "--", "Houses,")
            self.assertEqual((meaning["found"], meaning["text"]), ("house", "house\nHaus"))
            (tmp / "d" / "eng-fas.tsv").write_text("book\tکتاب\n", encoding="utf-8")
            self.assertEqual(run("lookup", "--to", "fas", "books")["text"], "\u200fکتاب")
            left = {i["name"]: i["installed"] for i in run("remove", "eng-deu")["items"]}
            self.assertEqual(left, {"eng-deu": False, "eng-fas": True})

    def test_persian_download_is_converted(self):
        sys.path.insert(0, str(SCRIPT.parent))
        import dictionary
        entry = "[n.] کتاب | [v.] رزرو کردن".encode()
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr("d/x.idx", b"book\0" + struct.pack(">II", 0, len(entry)))
            archive.writestr("d/x.syn", b"tomes\0" + struct.pack(">I", 0))
            archive.writestr("d/x.dict.dz", gzip.compress(entry))
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.dict(os.environ, QS_DICT_DIR=tmp):
            missing = dictionary.lookup("en", "", "book")
            self.assertEqual(missing["missing"], "eng-fas")
            source = {"URL": "x", "sha256": hashlib.sha256(buffer.getvalue()).hexdigest(),
                      "size": 1}
            with mock.patch.dict(dictionary.CURATED, {"eng-fas": source}), \
                    mock.patch.object(dictionary, "fetch", return_value=buffer.getvalue()):
                dictionary.install("eng-fas")
                with mock.patch.object(dictionary, "fetch", return_value=b"damaged"), \
                        self.assertRaises(ValueError):
                    dictionary.install("eng-fas")
            # A synonym works, and a saved target that is absent falls back.
            self.assertEqual(dictionary.lookup("en", "deu", "tomes")["text"],
                             "\u200f[n.] کتاب\n\u200f[v.] رزرو کردن")

    def test_persian_word_forms(self):
        sys.path.insert(0, str(SCRIPT.parent))
        import dictionary
        self.assertIn("کتاب", dictionary.forms("کتاب\u200cهایشان؟"))
        self.assertIn("روم", dictionary.forms("می\u200cروم"))
        self.assertIn("یک", dictionary.forms("يك،"))


if __name__ == "__main__":
    unittest.main()
