#!/usr/bin/env python3
import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("yt", Path(__file__).parents[1] / "scripts" / "yt-stream.py")
yt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(yt)


def fmt(fid, vcodec, acodec, height=None, **extra):
    return dict({"format_id": fid, "url": "u" + fid, "protocol": "https", "vcodec": vcodec,
                 "acodec": acodec, "height": height, "width": height and height * 16 // 9}, **extra)


class Streams(unittest.TestCase):
    def test_muxed_low_and_split_high(self):
        got = yt.qualities([
            fmt("18", "avc1", "mp4a", 360), fmt("134", "avc1", "none", 360),
            fmt("137", "avc1", "none", 1080), fmt("140", "none", "mp4a", abr=128),
            fmt("140-drc", "none", "mp4a", abr=128)])
        self.assertEqual([q["height"] for q in got], [1080, 360])
        self.assertEqual((got[0]["video"], got[0]["audio"]), ("u137", "u140"))
        self.assertEqual((got[1]["video"], got[1]["audio"]), ("u18", ""))

    def test_picture_without_any_sound_is_left_out(self):
        self.assertEqual(yt.qualities([fmt("137", "avc1", "none", 1080)]), [])

    def test_subtitles(self):
        v = [{"ext": "vtt", "url": "x", "name": "Polish"}]
        got = yt.subtitle_tracks({"subtitles": {"pl": v, "live_chat": v},
                                  "automatic_captions": {"pl-orig": v, "en": v, "fr": v}})
        self.assertEqual([t["code"] for t in got], ["pl", "en"])

    def test_refuses_other_addresses(self):
        self.assertFalse(yt.subtitle("https://example.com/a.vtt")["ok"])
        self.assertFalse(yt.resolve("../etc")["ok"])


if __name__ == "__main__":
    unittest.main()
