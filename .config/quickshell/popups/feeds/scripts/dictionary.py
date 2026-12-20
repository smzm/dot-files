#!/usr/bin/env python3
"""Offline dictionaries for the transcript window (FreeDict, dictd format).

    dictionary.py list    --lang en
    dictionary.py install eng-deu
    dictionary.py remove  eng-deu
    dictionary.py lookup  --lang en --to deu WORD

A hand-made dictionary also works: put NAME.tsv (word<TAB>meaning per line),
for example eng-fas.tsv, in the dictionary folder. Answers are one JSON line.

Persian comes from two StarDict downloads outside FreeDict (see CURATED);
they are converted to dictd files when installed.
"""

import argparse
import gzip
import hashlib
import html
import io
import json
import lzma
import os
import re
import sys
import tarfile
import urllib.request
import zipfile
from pathlib import Path

CATALOG = "https://freedict.org/freedict-database.json"
NAME = re.compile(r"^[a-z]{3}-[a-z]{3}$")
ISO3 = dict(p.split(":") for p in (
    "af:afr ar:ara bg:bul br:bre ca:cat cs:ces cy:cym da:dan de:deu el:ell en:eng "
    "es:spa et:est fa:fas fi:fin fr:fra ga:gle he:heb hi:hin hr:hrv hu:hun id:ind "
    "is:isl it:ita ja:jpn ko:kor ku:kur la:lat lt:lit lv:lav mk:mkd nl:nld no:nor "
    "pl:pol pt:por ro:ron ru:rus sa:san sk:slk sl:slv sr:srp sv:swe sw:swh th:tha "
    "tr:tur uk:ukr vi:vie zh:zho").split())
B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
RAW = "https://raw.githubusercontent.com/"
# Pinned to a commit and checksummed, so a download cannot change under us.
CURATED = {
    # shahabahreini/English-Persian-Dictionary v3.1.0, MIT licence.
    "eng-fas": {
        "URL": RAW + "shahabahreini/English-Persian-Dictionary/"
        "4ad3c30273bac99d9eace32b642bb425589b90c7/dist/stardict/"
        "English-Persian-v3.1-stardict-plaintext.zip",
        "sha256": "18a4a5b0bb942b596f2dd2019d62c22a5e2395e9f5e44b9e2b9d16699e7844d8",
        "size": 5234537,
    },
    # Wiktionary, packaged by Vuizur/Wiktionary-Dictionaries, CC BY-SA.
    "fas-eng": {
        "URL": RAW + "Vuizur/Wiktionary-Dictionaries/"
        "be0cfb8d614470bc8b9d9006ddff8b921cd5c2e3/"
        "Persian-English%20Wiktionary%20dictionary%20stardict.tar.gz",
        "sha256": "35c9e1f79120b0d55a8b81ffe5559dd67eebecf97f0036de35d5e3901d0ed6eb",
        "size": 795676,
    },
}
# Arabic letter forms to Persian ones; vowel marks, tatweel and the
# half-space are dropped, since transcripts and dictionaries differ on them.
FOLD = str.maketrans("\u064a\u0649\u0643", "\u06cc\u06cc\u06a9",
                     "\u200c\u200f\u0640" + "".join(map(chr, range(0x064B, 0x0653))))


NAMES = dict(p.split(":") for p in (
    "afr:Afrikaans ara:Arabic ast:Asturian bre:Breton bul:Bulgarian cat:Catalan "
    "ces:Czech ckb:Central_Kurdish cym:Welsh dan:Danish deu:German ell:Greek "
    "eng:English epo:Esperanto est:Estonian fas:Persian fin:Finnish fra:French "
    "gla:Scottish_Gaelic gle:Irish heb:Hebrew hin:Hindi hrv:Croatian hun:Hungarian "
    "ind:Indonesian isl:Icelandic ita:Italian jpn:Japanese kha:Khasi kmr:Northern_Kurdish "
    "kor:Korean kur:Kurdish lat:Latin lav:Latvian lit:Lithuanian mkd:Macedonian "
    "nld:Dutch nno:Norwegian_Nynorsk nob:Norwegian nor:Norwegian pol:Polish "
    "por:Portuguese rom:Romany ron:Romanian rus:Russian san:Sanskrit slk:Slovak "
    "slv:Slovenian spa:Spanish srp:Serbian swe:Swedish swh:Swahili tha:Thai "
    "tur:Turkish ukr:Ukrainian vie:Vietnamese wol:Wolof zho:Chinese").split())


def language(code):
    return NAMES.get(code, code).replace("_", " ")


def folder():
    override = os.environ.get("QS_DICT_DIR")
    if override:
        return Path(override)
    base = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local" / "share")
    return Path(base) / "quickshell" / "dictionaries"


def fold(word):
    return word.casefold().translate(FOLD)


def fetch(url, timeout=120):
    request = urllib.request.Request(url, headers={"User-Agent": "quickshell-feeds/1.0"})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def installed():
    found = {p.stem for p in folder().glob("*.tsv")}
    found |= {p.stem for p in folder().glob("*.index") if p.with_suffix(".dict").exists()}
    return sorted(n for n in found if NAME.match(n))


def catalog():
    """{name: release} of dictd downloads; a saved copy is used when offline."""
    saved = folder() / "catalog.json"
    try:
        data = fetch(os.environ.get("QS_DICT_CATALOG", CATALOG), 15)
        entries = json.loads(data)
        folder().mkdir(parents=True, exist_ok=True)
        saved.write_bytes(data)
    except (OSError, ValueError):
        entries = json.loads(saved.read_text("utf-8"))
    found = {}
    for entry in entries:
        for release in entry.get("releases", []):
            if release.get("platform") == "dictd" and NAME.match(entry.get("name", "")):
                found[entry["name"]] = release
    return found


def listing(lang):
    source = ISO3.get(lang, lang)
    have, error = installed(), ""
    try:
        available = catalog()
    except (OSError, ValueError):
        available, error = {}, "Could not load the dictionary list. Check your connection."
    available.update(CURATED)
    names = sorted({n for n in [*available, *have] if n.startswith(source + "-")})
    items = [{"name": n, "installed": n in have, "label": language(n[4:]),
              "size": int(available.get(n, {}).get("size", 0) or 0)} for n in names]
    # Persian first, then what is already downloaded.
    items.sort(key=lambda i: (i["name"] not in CURATED, not i["installed"], i["label"]))
    return {"type": "list", "source": source, "sourceName": language(source),
            "items": items, "error": error}


def stardict(data):
    """The .idx, .syn and .dict members of a zipped or tarred StarDict."""
    files = {}
    def keep(member, read):
        for suffix in (".idx", ".syn", ".dict.dz"):
            if member.endswith(suffix):
                files[suffix] = read()
    if data.startswith(b"PK"):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for member in archive.namelist():
                keep(member, lambda: archive.read(member))
    else:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as archive:
            for member in archive.getmembers():
                if member.isfile():
                    keep(member.name, lambda: archive.extractfile(member).read())
    if ".idx" not in files or ".dict.dz" not in files:
        raise ValueError("That download is not a StarDict dictionary")
    return files[".idx"], files.get(".syn", b""), gzip.decompress(files[".dict.dz"])


def plain(markup):
    text = re.sub(r"<br\s*/?>|</li>|</ol>|</ul>", "\n", markup)
    text = html.unescape(re.sub(r"<[^>]+>", "", text))
    return re.sub(r"\n\s*\n+", "\n", text).strip()


def encode(value):
    out = B64[value % 64]
    while value >= 64:
        value //= 64
        out = B64[value % 64] + out
    return out


def convert(data):
    """StarDict bytes to the (.dict, .index) pair that search() reads."""
    index, synonyms, source = stardict(data)
    body, places, lines, at = bytearray(), [], [], 0
    while at < len(index):
        end = index.index(0, at)
        start = int.from_bytes(index[end + 1:end + 5], "big")
        size = int.from_bytes(index[end + 5:end + 9], "big")
        entry = plain(source[start:start + size].decode("utf-8", "replace")).encode()
        places.append("%s\t%s" % (encode(len(body)), encode(len(entry))))
        lines.append("%s\t%s" % (index[at:end].decode("utf-8"), places[-1]))
        body += entry
        at = end + 9
    at = 0
    while at < len(synonyms):
        end = synonyms.index(0, at)
        entry = int.from_bytes(synonyms[end + 1:end + 5], "big")
        lines.append("%s\t%s" % (synonyms[at:end].decode("utf-8"), places[entry]))
        at = end + 5
    return bytes(body), ("\n".join(lines) + "\n").encode()


def save(name, body, index):
    folder().mkdir(parents=True, exist_ok=True)
    # The index goes last: installed() needs both files.
    for suffix, data in ((".dict", body), (".index", index)):
        part = folder() / (name + suffix + ".part")
        part.write_bytes(data)
        part.replace(folder() / (name + suffix))


def install(name):
    if name in CURATED:
        data = fetch(CURATED[name]["URL"])
        if hashlib.sha256(data).hexdigest() != CURATED[name]["sha256"]:
            raise ValueError("The download was damaged. Try again.")
        save(name, *convert(data))
        return
    release = catalog().get(name)
    if not release:
        raise ValueError("FreeDict has no dictionary called " + name)
    data = fetch(release["URL"])
    if release.get("checksum") and hashlib.sha512(data).hexdigest() != release["checksum"]:
        raise ValueError("The download was damaged. Try again.")
    files = {}
    # Members are read by suffix and written under our own names.
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as archive:
        for member in archive.getmembers():
            for suffix in (".index", ".dict.dz"):
                if member.isfile() and member.name.endswith(suffix):
                    files[suffix] = archive.extractfile(member).read()
    if len(files) != 2:
        raise ValueError("That download is not a dictd dictionary")
    save(name, gzip.decompress(files[".dict.dz"]), files[".index"])


def number(text):
    value = 0
    for char in text:
        value = value * 64 + B64.index(char)
    return value


def forms(word):
    """The word, then likely English or Persian base forms."""
    word = fold(word.strip(".,;:!?\"'()[]{}«»“”‘’…-—،؛؟٪"))
    out = [word, word.removesuffix("'s").removesuffix("’s")]
    for end, new in (("ies", "y"), ("es", ""), ("s", ""), ("ied", "y"), ("ed", ""),
                     ("ed", "e"), ("ing", ""), ("ing", "e"), ("er", ""), ("est", "")):
        if word.endswith(end) and len(word) > len(end) + 1:
            base = word[: -len(end)] + new
            out.append(base)
            if len(base) > 2 and base[-1] == base[-2]:
                out.append(base[:-1])
    # Persian plural, comparative, possessive and verb affixes.
    stems = [word]
    for end in ("هایشان", "هایمان", "هایتان", "هایی", "های", "ها", "ترین", "تر",
                "یشان", "شان", "مان", "تان", "یی", "ام", "ات", "اش", "ان", "ی", "م", "ش"):
        if word.endswith(end) and len(word) > len(end) + 1:
            stems.append(word[: -len(end)])
    for stem in list(stems):
        for start in ("نمی", "می"):
            if stem.startswith(start) and len(stem) > len(start) + 1:
                stems.append(stem[len(start):])
    return list(dict.fromkeys(f for f in out + stems if f))


def search(name, wanted):
    hits = {}
    table = folder() / (name + ".tsv")
    if table.exists():
        for line in table.read_text("utf-8-sig").splitlines():
            head, _, meaning = line.partition("\t")
            if meaning and fold(head) in wanted:
                hits.setdefault(fold(head), []).append(meaning)
    else:
        with open(folder() / (name + ".index"), encoding="utf-8") as index, \
                open(folder() / (name + ".dict"), "rb") as body:
            for line in index:
                parts = line.rstrip("\n").split("\t")
                if len(parts) >= 3 and (head := fold(parts[0])) in wanted:
                    body.seek(number(parts[1]))
                    text = body.read(number(parts[2])).decode("utf-8", "replace")
                    found = hits.setdefault(head, [])
                    if text.strip() not in found:
                        found.append(text.strip())
    for form in wanted:
        if form in hits:
            return form, "\n\n".join(hits[form][:4])[:3000]
    return "", ""


def lookup(lang, target, word):
    source = ISO3.get(lang, lang)
    answer = {"type": "meaning", "word": word, "found": "", "text": ""}
    have = installed()
    name = source + "-" + target
    if name not in have:
        # The saved choice may belong to another transcript language.
        others = [n for n in have if n.startswith(source + "-")]
        others.sort(key=lambda n: n not in CURATED)
        if others:
            name = others[0]
        else:
            if not target or target == source:
                name = source + ("-eng" if source == "fas" else "-fas")
            if name in CURATED:
                answer["missing"] = name
                answer["error"] = "The Persian dictionary is not downloaded yet."
            else:
                answer["error"] = "Download a dictionary in the pinned window's settings first."
            return answer
    answer["found"], text = search(name, forms(word))
    if text and name.endswith("-fas"):
        # A right-to-left mark keeps lines that open with "[n.]" in order.
        text = "\n".join("\u200f" + part for part in re.split(r" \| |\n", text) if part)
    answer["text"] = text
    if not text:
        answer["error"] = "No meaning found for this word."
    return answer


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["list", "install", "remove", "lookup"])
    parser.add_argument("value", nargs="?", default="")
    parser.add_argument("--lang", default="en")
    parser.add_argument("--to", default="")
    args = parser.parse_intermixed_args(argv)
    try:
        if args.command == "lookup":
            answer = lookup(args.lang, args.to, args.value)
        else:
            if args.command != "list":
                if not NAME.match(args.value):
                    raise ValueError("Unknown dictionary name")
                if args.command == "install":
                    install(args.value)
                else:
                    for suffix in (".dict", ".index", ".tsv"):
                        (folder() / (args.value + suffix)).unlink(missing_ok=True)
            answer = listing(args.lang)
    except (OSError, ValueError, KeyError, IndexError, EOFError, tarfile.TarError,
            zipfile.BadZipFile, lzma.LZMAError) as error:
        answer = {"type": "error", "message": str(error)}
    print(json.dumps(answer, ensure_ascii=False), flush=True)
    return 1 if answer["type"] == "error" else 0


if __name__ == "__main__":
    sys.exit(main())
