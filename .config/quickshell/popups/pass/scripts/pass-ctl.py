#!/usr/bin/env python3
"""Backend for the Quickshell password card. It reads and writes a `pass`
store (https://www.passwordstore.org) directly with gpg, so everything you
do in the card is also visible to the `pass` command, and the other way round.

    status                      where the store is, whether gpg and its keys are there
    init                        create the GPG key pair and/or the password store
    list                        entry names (no decryption)
    unlock                      check the master password
    meta                        user / url / otp of every entry (no password)
    show NAME                   one decrypted entry
    save                        add, edit or rename an entry
    remove NAME                 delete an entry
    move                        move/rename an entry or a folder
    folder                      create or remove a folder
    favicons                    cache the website icons of entries
    icon-index                  entry name -> cached icon path (no decryption)
    backup                      zip the password store and GPG keys
    restore                     restore a password backup zip
    list-backups                recent password backup zips
    pick-file | pick-folder     native file/folder chooser
    generate [LENGTH] [SYMBOLS] a random password
    otp                         current one-time codes for otpauth:// links
    copy [SECONDS]              put text on the clipboard, clear it later
    forget                      make gpg-agent forget the cached password

Commands that take input read ONE line of JSON from stdin. The master
password travels only that way, never in the command line, so it cannot be
seen with `ps`. Every answer is one line of JSON; a failure is
{"error": "...", "detail": "..."} (exit code 0, the card shows it).

The store is $PASSWORD_STORE_DIR or ~/.password-store. Entries written by
the card use the labelled layout below; older entries in the standard pass
layout are still read and are converted on the next unlock.

    USERNAME: me@example.com
    ---
    PASSWORD: the-password
    ---
    URL: https://example.com
    ---
    OTPAUTH: otpauth://totp/Example:me?secret=...&issuer=Example
    ---
    METADATA: any notes (one or more lines)
    ---
"""

import base64, concurrent.futures, hashlib, hmac, html, io, json, os, re, secrets, shutil, string, struct
import subprocess, sys, tempfile, time, zipfile
import urllib.error, urllib.parse, urllib.request
from pathlib import Path
from urllib.parse import parse_qs, quote, unquote, urlencode, urlparse

ENV = dict(os.environ, LC_ALL="C")
USER_KEYS = ("user", "username", "login", "email")
URL_KEYS = ("url", "website", "site", "link")
GPG_TIMEOUT = 25


def store_dir():
    return Path(os.environ.get("PASSWORD_STORE_DIR") or Path.home() / ".password-store")


def out(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def fail(error, detail=""):
    out({"error": error, "detail": detail})
    return 0


def read_input():
    line = sys.stdin.readline()
    if not line.strip():
        return {}
    try:
        data = json.loads(line)
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


# ------------------------------------------------------------------ names


def clean_name(name):
    """A safe entry name: relative, no `..`, no empty parts, no .gpg."""
    name = (name or "").strip().replace("\\", "/")
    if name.endswith(".gpg"):
        name = name[:-4]
    parts = name.split("/")
    if (
        not name
        or name.startswith("/")
        or any(p in ("", ".", "..") or p.startswith(".") for p in parts)
    ):
        raise ValueError(
            "That name is not valid. Use letters and folders like mail/work."
        )
    if any(ord(c) < 32 for c in name):
        raise ValueError("The name has a control character in it.")
    return name


def entry_path(root, name):
    path = root / (clean_name(name) + ".gpg")
    resolved = path.resolve()
    if root.resolve() not in resolved.parents:
        raise ValueError("That name points outside the store.")
    return path


def folder_path(root, name):
    path = root / clean_name(name)
    resolved = path.resolve()
    if root.resolve() not in resolved.parents:
        raise ValueError("That name points outside the store.")
    return path


def list_entries(root):
    names = []
    if not root.is_dir():
        return names
    for dirpath, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if not d.startswith(".")]
        for f in files:
            if f.endswith(".gpg") and not f.startswith("."):
                rel = Path(dirpath, f).relative_to(root).as_posix()
                names.append(rel[:-4])
    return sorted(names, key=str.lower)


def list_folders(root):
    """Every folder in the store, including empty ones the user created."""
    names = []
    if not root.is_dir():
        return names
    for dirpath, dirs, _files in os.walk(root):
        dirs[:] = [d for d in dirs if not d.startswith(".")]
        for d in dirs:
            rel = Path(dirpath, d).relative_to(root).as_posix()
            names.append(rel)
    return sorted(names, key=str.lower)


def recipients(root, path):
    """The keys an entry is encrypted to: the nearest .gpg-id up the tree."""
    here = path.parent
    top = root.resolve()
    while True:
        gid = here / ".gpg-id"
        if gid.is_file():
            ids = [
                l.strip()
                for l in gid.read_text().splitlines()
                if l.strip() and not l.strip().startswith("#")
            ]
            if ids:
                return ids
        if here.resolve() == top or here == here.parent:
            return []
        here = here.parent


def parse_colon_keys(text):
    """Parse `gpg --with-colons` output into primary key summaries."""
    keys = []
    current = None

    def finish():
        if current and current.get("fingerprint"):
            keys.append(current)

    for line in text.splitlines():
        fields = line.split(":")
        if not fields:
            continue
        kind = fields[0]
        if kind in ("pub", "sec"):
            finish()
            current = {
                "keyid": fields[4] if len(fields) > 4 else "",
                "fingerprint": "",
                "uid": "",
                "email": "",
                "capabilities": fields[11] if len(fields) > 11 else "",
            }
        elif kind == "fpr" and current is not None and not current["fingerprint"]:
            current["fingerprint"] = fields[9] if len(fields) > 9 else ""
        elif kind == "uid" and current is not None and not current["uid"]:
            uid = fields[9] if len(fields) > 9 else ""
            uid = uid.replace("\\x3a", ":").replace("\\x3c", "<").replace("\\x3e", ">")
            current["uid"] = uid
            match = re.search(r"<([^>]+)>", uid)
            if match:
                current["email"] = match.group(1)
    finish()
    return keys


def gpg_list_keys(secret=False):
    if not shutil.which("gpg"):
        return []
    kind = "--list-secret-keys" if secret else "--list-keys"
    try:
        r = subprocess.run(
            ["gpg", "--batch", "--with-colons", kind],
            capture_output=True,
            env=ENV,
            timeout=GPG_TIMEOUT,
        )
    except (OSError, subprocess.TimeoutExpired):
        return []
    if r.returncode != 0:
        return []
    return parse_colon_keys(r.stdout.decode(errors="replace"))


def key_has_secret(recipient):
    if not shutil.which("gpg") or not recipient:
        return False
    try:
        r = subprocess.run(
            ["gpg", "--batch", "--with-colons", "--list-secret-keys", str(recipient)],
            capture_output=True,
            env=ENV,
            timeout=GPG_TIMEOUT,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    return r.returncode == 0 and any(
        line.startswith("sec:")
        for line in r.stdout.decode(errors="replace").splitlines()
    )


def ensure_gpg_daemons():
    """Wait for gpg-agent and keyboxd to be ready before inspecting keyrings.

    With use-keyboxd (GnuPG 2.4+), a gpg call right after login can see an empty
    key database while keyboxd is still starting, which makes a configured store
    look as if its secret key is missing. gpgconf --launch waits for the sockets.
    """
    if not shutil.which("gpgconf"):
        return
    components = ["gpg-agent"]
    try:
        opts = subprocess.run(
            ["gpgconf", "--list-options", "gpg"],
            capture_output=True,
            env=ENV,
            timeout=5,
        )
        if any(
            line.startswith("use_keyboxd:") and line.split(":")[8:9] == ["1"]
            for line in opts.stdout.decode(errors="replace").splitlines()
        ):
            components.append("keyboxd")
    except (OSError, subprocess.TimeoutExpired):
        pass
    for component in components:
        try:
            subprocess.run(
                ["gpgconf", "--launch", component],
                capture_output=True,
                env=ENV,
                timeout=5,
            )
        except (OSError, subprocess.TimeoutExpired):
            pass


def store_status():
    root = store_dir()
    gpg_there = shutil.which("gpg") is not None
    exists = root.is_dir()
    # A check right after login can outrun a late-mounted home directory.
    if not exists:
        time.sleep(0.3)
        exists = root.is_dir()
    ids = recipients(root, root / "x.gpg") if exists else []
    if gpg_there:
        ensure_gpg_daemons()
    secret_keys = gpg_list_keys(True) if gpg_there else []
    public_keys = gpg_list_keys(False) if gpg_there else []
    rec_info = [{"id": i, "secret": key_has_secret(i)} for i in ids] if ids else []
    # Same startup race for keys: if every recipient looks secret-less, give
    # gpg a brief moment and check once more before asking the card to show
    # first-run setup.
    if gpg_there and ids and not any(r["secret"] for r in rec_info):
        time.sleep(0.3)
        ensure_gpg_daemons()
        secret_keys = gpg_list_keys(True)
        public_keys = gpg_list_keys(False)
        rec_info = [{"id": i, "secret": key_has_secret(i)} for i in ids]
    return {
        "store": str(root),
        "exists": exists,
        "gpg": gpg_there,
        "gpgId": bool(ids),
        "count": len(list_entries(root)),
        "recipients": rec_info,
        "keys": [
            {
                "fingerprint": k.get("fingerprint", ""),
                "keyid": k.get("keyid", ""),
                "uid": k.get("uid", ""),
                "email": k.get("email", ""),
            }
            for k in secret_keys
        ],
        "secretKeyCount": len(secret_keys),
        "publicKeyCount": len(public_keys),
    }


# -------------------------------------------------------------------- gpg


def gpg(args, data=b"", passphrase=None):
    cmd = ["gpg", "--batch", "--quiet", "--yes"]
    if passphrase is not None:
        cmd += ["--pinentry-mode", "loopback", "--passphrase-fd", "0"]
        data = (
            passphrase.encode() + b"\n" + data if data else passphrase.encode() + b"\n"
        )
    return subprocess.run(
        cmd + args, input=data, capture_output=True, env=ENV, timeout=GPG_TIMEOUT
    )


def decrypt(path, passphrase):
    # With --passphrase-fd 0 the file must be an argument, not stdin.
    cmd = [
        "gpg",
        "--batch",
        "--quiet",
        "--yes",
        "--pinentry-mode",
        "loopback",
        "--passphrase-fd",
        "0",
        "-d",
        str(path),
    ]
    return subprocess.run(
        cmd,
        input=(passphrase + "\n").encode(),
        capture_output=True,
        env=ENV,
        timeout=GPG_TIMEOUT,
    )


def gpg_problem(stderr):
    """Turn gpg's complaint into a short sentence for the card."""
    text = stderr.decode(errors="replace")
    low = text.lower()
    if (
        "bad passphrase" in low
        or "incorrect passphrase" in low
        or "decryption failed: bad session key" in low
    ):
        return "wrong", "Wrong password"
    if "no secret key" in low:
        return "nokey", "The secret key for this store is not on this computer"
    if "timeout" in low or "cancelled" in low or "canceled" in low:
        return "gpg", "gpg did not get a password"
    return "gpg", text.strip().splitlines()[-1] if text.strip() else "gpg failed"


# ------------------------------------------------------------ entry format


def otp_uris_in(text):
    """Every otpauth:// URI in a line or block, in order, without duplicates."""
    found = []
    for match in re.finditer(r"otpauth://[^\s\"']+", text, flags=re.IGNORECASE):
        uri = match.group(0).rstrip(",;)]}")
        if uri and uri not in found:
            found.append(uri)
    return found


def is_labelled_entry(text):
    """True for the labelled, separator based entry layout written by the card."""
    for line in text.split("\n"):
        if line.strip() == "":
            continue
        return bool(
            re.match(
                r"^(?:USERNAME|PASSWORD|URL|OTPAUTH|METADATA)\s*:",
                line,
                flags=re.IGNORECASE,
            )
        )
    return False


def parse_labelled_entry(text):
    """Parse the card's entry layout:

        USERNAME: ...
        ---
        PASSWORD: ...
        ---
        URL: ...
        ---
        OTPAUTH: otpauth://...
        ---
        METADATA: notes (possibly several lines)
        ---

    Every field is optional when reading, and empty values are allowed. A
    separator line ends a field. METADATA is normally last; blank lines and
    literal `---` lines inside notes are kept by the trailing continuation
    handling below.
    """
    user = url = password = ""
    user_key, url_key = "USERNAME", "URL"
    otps = []
    notes_lines = []
    current = None
    last_field = None

    field_re = re.compile(r"^(USERNAME|PASSWORD|URL|OTPAUTH|METADATA)\s*:(.*)$", re.I)
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()

    for raw in lines:
        line = raw[:-1] if raw.endswith("\r") else raw
        if line.strip() == "---":
            current = None
            continue

        m = field_re.match(line)
        if current == "METADATA":
            # Everything after METADATA belongs to the notes until a
            # separator. This keeps note text that looks like a field name.
            notes_lines.append(line)
            continue
        if m:
            field = m.group(1).upper()
            value = m.group(2)
            if value[:1] in (" ", "\t"):
                value = value[1:]
            current = field
            last_field = field
            if field == "USERNAME":
                user = value.strip()
                user_key = m.group(1)
            elif field == "PASSWORD":
                password = value
            elif field == "URL":
                url = value.strip()
                url_key = m.group(1)
            elif field == "OTPAUTH":
                candidate = value.strip()
                # Accept the shorthand `OTPAUTH: //totp/...` as well.
                if candidate.startswith("//"):
                    candidate = "otpauth:" + candidate
                for uri in otp_uris_in(candidate):
                    if uri not in otps:
                        otps.append(uri)
            elif field == "METADATA":
                notes_lines.append(value)
            continue

        if current == "METADATA" or (current is None and last_field == "METADATA"):
            notes_lines.append(line)

    while notes_lines and notes_lines[0].strip() == "":
        notes_lines.pop(0)
    while notes_lines and notes_lines[-1].strip() == "":
        notes_lines.pop()
    otp = otps[0] if otps else ""
    return {
        "password": password,
        "user": user,
        "userKey": user_key,
        "url": url,
        "urlKey": url_key,
        "otp": otp,
        "otps": otps,
        "notes": "\n".join(notes_lines),
    }


def parse_entry(text):
    if is_labelled_entry(text):
        return parse_labelled_entry(text)

    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    password = lines[0] if lines else ""
    user = url = ""
    user_key, url_key = "user", "url"
    notes = []
    otps = []
    legacy_otp = {}

    # The legacy layout is the normal pass format: password on line one,
    # `user:` / `url:` / bare `otpauth://` lines, then notes. pass-otp and
    # passff also use `otp:` or `otpauth:` prefixes, and some stores contain
    # more than one URI because `pass otp append` adds tokens. Look for URIs
    # on every line, including line one (a standalone OTP entry).
    def find_otp_uris(line):
        return otp_uris_in(line)

    if lines:
        first_uris = find_otp_uris(lines[0])
        first_line = lines[0].strip().lower()
        standalone_prefix = re.match(
            r"^(?:(?:otp|otpauth)\s*:\s*)?otpauth://", first_line
        )
        if first_uris and standalone_prefix:
            # pass otp insert creates a regular pass entry whose first line is
            # the URI when it is used as a standalone OTP account.
            password = ""
        elif re.match(r"^otp_[a-z0-9_]+\s*:", first_line):
            # The legacy pass-otp format may itself be the complete entry.
            password = ""

    for line_index, line in enumerate(lines):
        s = line.strip()
        found_uris = find_otp_uris(s)
        if found_uris:
            for uri in found_uris:
                if uri not in otps:
                    otps.append(uri)
            continue
        m = re.match(r"^([A-Za-z][A-Za-z0-9 _-]{0,30}):\s*(.*)$", line)
        # The first line is the password in the normal pass format. Only
        # inspect it as metadata if it actually contains an OTP key/value.
        if line_index == 0 and not (
            m and m.group(1).strip().lower().startswith("otp_")
        ):
            continue
        if m:
            k = m.group(1).strip().lower()
            value = m.group(2).strip()
            if k in USER_KEYS and not user:
                user, user_key = value, m.group(1).strip()
                continue
            if k in URL_KEYS and not url:
                url, url_key = value, m.group(1).strip()
                continue
            if k in (
                "otp_secret",
                "otp_type",
                "otp_algorithm",
                "otp_period",
                "otp_digits",
                "otp_counter",
                "otp_issuer",
                "otp_account",
            ):
                legacy_otp[k] = value
                continue
        notes.append(line)

    # Support the old pass-otp 0.1 key/value format as well as Key URI Format.
    # It is converted in memory to a URI, so it appears in the same OTP list.
    if legacy_otp.get("otp_secret"):
        otp_type = legacy_otp.get("otp_type", "totp").strip().lower()
        if otp_type in ("totp", "hotp"):
            label = legacy_otp.get("otp_account") or "OTP"
            issuer = legacy_otp.get("otp_issuer", "")
            if issuer:
                label = issuer + ":" + label
            params = {
                "secret": legacy_otp["otp_secret"].replace(" ", "").replace("-", "")
            }
            algorithm = legacy_otp.get("otp_algorithm", "sha1").upper()
            digits = legacy_otp.get("otp_digits", "6")
            if algorithm != "SHA1":
                params["algorithm"] = algorithm
            if digits != "6":
                params["digits"] = digits
            if otp_type == "totp":
                period = legacy_otp.get("otp_period", "30")
                if period != "30":
                    params["period"] = period
            else:
                params["counter"] = legacy_otp.get("otp_counter", "0")
            uri = "otpauth://%s/%s?%s" % (
                otp_type,
                quote(label, safe=":"),
                urlencode(params),
            )
            if uri not in otps:
                otps.append(uri)

    while notes and notes[0].strip() == "":
        notes.pop(0)
    while notes and notes[-1].strip() == "":
        notes.pop()
    otp = otps[0] if otps else ""
    return {
        "password": password,
        "user": user,
        "userKey": user_key,
        "url": url,
        "urlKey": url_key,
        "otp": otp,
        "otps": otps,
        "notes": "\n".join(notes),
    }


def build_entry(e):
    """Write the labelled, separator based entry layout used by the card."""

    def one_line(value):
        return str(value or "").replace("\r", "").replace("\n", " ")

    otps = []
    candidates = (
        [e.get("otp", "")]
        + list(e.get("extraOtps", []) or [])
        + list(e.get("otps", []) or [])
    )
    for uri in candidates:
        uri = str(uri or "").strip().replace("\n", "")
        if re.match(r"^otpauth://", uri, flags=re.IGNORECASE) and uri not in otps:
            otps.append(uri)

    notes = str(e.get("notes", "") or "").replace("\r\n", "\n").replace("\r", "\n")
    notes = notes.rstrip("\n")
    meta_lines = notes.split("\n") if notes.strip() else []

    lines = [
        "USERNAME: " + one_line(e.get("user", "")),
        "---",
        "PASSWORD: " + one_line(e.get("password", "")),
        "---",
        "URL: " + one_line(e.get("url", "")),
        "---",
    ]
    if otps:
        for uri in otps:
            lines.extend(["OTPAUTH: " + uri, "---"])
    else:
        lines.extend(["OTPAUTH: ", "---"])
    if meta_lines:
        lines.append("METADATA: " + meta_lines[0])
        lines.extend(meta_lines[1:])
    else:
        lines.append("METADATA: ")
    lines.append("---")
    return "\n".join(lines) + "\n"


def otp_label(uri):
    """(issuer, account) from an otpauth:// link."""
    try:
        u = urlparse(uri)
        label = unquote(u.path.lstrip("/"))
        q = parse_qs(u.query)
        issuer = (q.get("issuer") or [""])[0]
        account = label
        if ":" in label:
            head, account = label.split(":", 1)
            issuer = issuer or head
        if not account:
            account = issuer
        return issuer.strip(), account.strip()
    except Exception:
        return "", ""


# -------------------------------------------------------------------- otp


def totp(uri, now=None):
    """(code, period, seconds left) for an otpauth://totp link."""
    u = urlparse(uri)
    if u.scheme != "otpauth" or u.netloc.lower() != "totp":
        raise ValueError("Only time based (totp) links are supported")
    q = {k: v[0] for k, v in parse_qs(u.query).items()}
    secret = q.get("secret", "").replace(" ", "").replace("-", "").upper()
    if not secret:
        raise ValueError("The link has no secret")
    secret += "=" * (-len(secret) % 8)
    key = base64.b32decode(secret, casefold=True)
    digits = int(q.get("digits", 6))
    period = int(q.get("period", 30))
    algo = {
        "SHA1": hashlib.sha1,
        "SHA256": hashlib.sha256,
        "SHA512": hashlib.sha512,
    }.get(q.get("algorithm", "SHA1").upper())
    if algo is None or not 4 <= digits <= 10 or period < 1:
        raise ValueError("Unsupported otpauth settings")
    t = time.time() if now is None else now
    counter = int(t // period)
    mac = hmac.new(key, struct.pack(">Q", counter), algo).digest()
    off = mac[-1] & 15
    num = (struct.unpack(">I", mac[off : off + 4])[0] & 0x7FFFFFFF) % (10**digits)
    return str(num).zfill(digits), period, period - (t % period)


def validate_otp_uri(uri):
    """Validate both standard TOTP and HOTP key URIs before storing them."""
    u = urlparse(uri)
    kind = u.netloc.lower()
    if u.scheme.lower() != "otpauth" or kind not in ("totp", "hotp"):
        raise ValueError("Use a standard otpauth://totp/ or otpauth://hotp/ link")
    q = {k: v[0] for k, v in parse_qs(u.query).items()}
    secret = q.get("secret", "").replace(" ", "").replace("-", "").upper()
    if not secret:
        raise ValueError("The link has no secret")
    try:
        base64.b32decode(secret + "=" * (-len(secret) % 8), casefold=True)
    except Exception:
        raise ValueError("The link has an invalid base32 secret")
    digits = int(q.get("digits", 6))
    algorithm = q.get("algorithm", "SHA1").upper()
    if algorithm not in ("SHA1", "SHA256", "SHA512") or not 4 <= digits <= 10:
        raise ValueError("Unsupported otpauth settings")
    if kind == "totp":
        if int(q.get("period", 30)) < 1:
            raise ValueError("The link has an invalid period")
    elif int(q.get("counter", 0)) < 0:
        raise ValueError("The link has an invalid counter")


# --------------------------------------------------------------- git (opt)


def git_commit(root, message, paths):
    if not (root / ".git").exists() or not shutil.which("git"):
        return
    try:
        for p in paths:
            subprocess.run(
                ["git", "-C", str(root), "add", "-A", "--", str(p)],
                capture_output=True,
                timeout=15,
                env=ENV,
            )
        subprocess.run(
            ["git", "-C", str(root), "commit", "-q", "-m", message],
            capture_output=True,
            timeout=15,
            env=ENV,
        )
    except Exception:
        pass


# ---------------------------------------------------------------- favicons

ICON_USER_AGENT = "Mozilla/5.0 (compatible; quickshell-pass/1.0)"
ICON_TIMEOUT = 2
MAX_ICON_BYTES = 256 * 1024
ICON_MISS_TTL = 12 * 60 * 60
ICON_EXTENSIONS = {"png", "jpg", "gif", "ico", "webp", "svg"}
LINK_TAG = re.compile(r"<link\b[^>]*>", re.IGNORECASE)
LINK_ATTR = re.compile(
    r"""([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"""
)


def icon_cache_dir():
    return (
        Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
        / "quickshell"
        / "pass-icons"
    )


def icon_site(url):
    """(cache key, scheme://host, page url) for a website field."""
    s = (url or "").strip()
    if not s:
        return None
    if "://" not in s:
        s = "https://" + s
    try:
        parts = urllib.parse.urlsplit(s)
        port = parts.port
    except ValueError:
        return None
    scheme = parts.scheme.lower()
    if scheme not in ("http", "https") or not parts.hostname:
        return None
    host = parts.hostname.lower()
    if host.startswith("www."):
        host = host[4:]
    if ":" in host:
        host = "[" + host + "]"
    if port is not None:
        host += ":%d" % port
    base = "%s://%s" % (scheme, parts.netloc)
    page = base + (parts.path or "/")
    return host, base, page


def http_get(url, accept, limit=MAX_ICON_BYTES):
    req = urllib.request.Request(
        url, headers={"User-Agent": ICON_USER_AGENT, "Accept": accept}
    )
    with urllib.request.urlopen(req, timeout=ICON_TIMEOUT) as response:
        data = response.read(limit + 1)
    if len(data) > limit:
        raise ValueError("Response is too large")
    return data


def sniff_icon_ext(data):
    if data.startswith(b"\x89PNG"):
        return "png"
    if data.startswith(b"\xff\xd8"):
        return "jpg"
    if data.startswith(b"GIF8"):
        return "gif"
    if data.startswith(b"\x00\x00\x01\x00"):
        return "ico"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "webp"
    head = data[:400].lstrip().lower()
    if head.startswith(b"<svg") or (
        head.startswith(b"<?xml") and b"<svg" in data[:600].lower()
    ):
        return "svg"
    return ""


def icon_page_links(page):
    """Icon URLs declared by the page, best first."""
    out = []
    try:
        data = http_get(page, "text/html,*/*;q=0.5")
        text = data.decode("utf-8", "replace")
    except Exception:
        return out
    scored = []
    for tag in LINK_TAG.findall(text):
        attrs = {}
        for name, a, b, c in LINK_ATTR.findall(tag):
            attrs[name.lower()] = html.unescape(a or b or c)
        rels = attrs.get("rel", "").lower().split()
        href = attrs.get("href")
        if not href or not ("icon" in rels or "apple-touch-icon" in rels):
            continue
        sizes = re.findall(r"\d+", attrs.get("sizes", ""))
        size = int(sizes[0]) if sizes else 0
        ptype = attrs.get("type", "")
        score = 0 if ("png" in ptype or href.lower().endswith(".png")) else 1
        if "apple-touch-icon" in rels:
            score += 1
        scored.append(
            (
                score,
                abs(size - 48) if size else 40,
                urllib.parse.urljoin(page, href),
            )
        )
    out.extend(url for _, _, url in sorted(scored))
    return out


def fetch_icon_for(host, base, page):
    """Return a cached local icon path for host, downloading it if needed."""
    cache = icon_cache_dir()
    key = hashlib.sha1(host.encode("utf-8")).hexdigest()[:20]
    try:
        # A successful icon is kept indefinitely. A short-lived negative
        # marker also prevents services without a favicon (or temporarily
        # unavailable sites) from being queried every time the popup opens.
        for ext in ICON_EXTENSIONS:
            old = cache / (key + "." + ext)
            if old.is_file() and old.stat().st_size > 0:
                return str(old)
        miss = cache / (key + ".missing")
        if miss.is_file() and time.time() - miss.stat().st_mtime < ICON_MISS_TTL:
            return ""
        miss.unlink(missing_ok=True)
    except OSError:
        pass

    def save(data):
        ext = sniff_icon_ext(data)
        if not ext:
            return ""
        try:
            cache.mkdir(parents=True, exist_ok=True)
            for old in cache.glob(key + ".*"):
                old.unlink(missing_ok=True)
            target = cache / (key + "." + ext)
            target.write_bytes(data)
            return str(target)
        except OSError:
            return ""

    urls = [base + "/favicon.ico"]
    if base.startswith("https://"):
        urls.append("http://" + base[len("https://") :] + "/favicon.ico")
    for url in urls:
        try:
            data = http_get(url, "image/*,*/*;q=0.5")
        except Exception:
            continue
        path = save(data)
        if path:
            return path

    for url in icon_page_links(page)[:4]:
        try:
            data = http_get(url, "image/*,*/*;q=0.5")
        except Exception:
            continue
        path = save(data)
        if path:
            return path

    # Remember a miss so an entry without a usable icon does not cause a
    # burst of repeated DNS/HTTP requests on every open/reopen. The marker is
    # disposable cache data and expires automatically.
    try:
        cache.mkdir(parents=True, exist_ok=True)
        miss = cache / (key + ".missing")
        miss.touch()
    except OSError:
        pass
    return ""


ICON_INDEX_NAME = "entry-icons.json"


def icon_key(host):
    return hashlib.sha1(host.encode("utf-8")).hexdigest()[:20]


def cached_icon_file(host):
    """The cached icon file of a host, or None. No network."""
    cache = icon_cache_dir()
    key = icon_key(host)
    for ext in ICON_EXTENSIONS:
        f = cache / (key + "." + ext)
        try:
            if f.is_file() and f.stat().st_size > 0:
                return f
        except OSError:
            pass
    return None


def read_icon_index():
    try:
        data = json.loads((icon_cache_dir() / ICON_INDEX_NAME).read_text())
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def safe_icon_filename(fname):
    return (
        isinstance(fname, str)
        and fname not in ("", ".", "..", ICON_INDEX_NAME)
        and "/" not in fname
        and "\\" not in fname
        and "\x00" not in fname
    )


def write_icon_index(index):
    try:
        cache = icon_cache_dir()
        cache.mkdir(parents=True, exist_ok=True, mode=0o700)
        tmp = cache / (ICON_INDEX_NAME + ".tmp")
        fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as fh:
            json.dump(index, fh)
        os.chmod(tmp, 0o600)
        os.replace(str(tmp), str(cache / ICON_INDEX_NAME))
    except OSError:
        pass


def unlink_icon_files(fnames):
    if not fnames:
        return
    cache = icon_cache_dir()
    for fname in fnames:
        if not safe_icon_filename(fname):
            continue
        try:
            (cache / fname).unlink(missing_ok=True)
        except OSError:
            pass


def update_icon_index(urls_by_name, drop_missing=True):
    """Remember which cached icon file belongs to which entry name, so the
    list can show icons before any entry is decrypted. Only file names of
    cache files are stored (the host is hashed), and the file is private."""
    index = read_icon_index()
    old_files = set(v for v in index.values() if isinstance(v, str))
    for name, url in urls_by_name.items():
        info = icon_site(url) if isinstance(url, str) else None
        f = cached_icon_file(info[0]) if info else None
        if f is not None:
            index[name] = f.name
        elif drop_missing:
            index.pop(name, None)
    write_icon_index(index)
    # When an entry no longer uses a site (or its URL changed), remove the
    # old cached image unless another entry still points at the same file.
    unlink_icon_files(old_files - set(index.values()))


def cleanup_icon_cache(root):
    """Forget icons of entries removed from the store and delete their cached
    files when no remaining entry still uses the same site."""
    index = read_icon_index()
    entries = set(list_entries(root)) if root.is_dir() else set()
    kept = {}
    for name, fname in index.items():
        if name in entries and safe_icon_filename(fname):
            kept[name] = fname
    dropped = set(fname for fname in index.values() if isinstance(fname, str)) - set(
        kept.values()
    )
    if kept != index:
        write_icon_index(kept)
    unlink_icon_files(dropped)


def cmd_icon_index(_args):
    root = store_dir()
    cache = icon_cache_dir()
    icons = {}
    if root.is_dir():
        index = read_icon_index()
        for name in list_entries(root):
            fname = index.get(name)
            if (
                isinstance(fname, str)
                and "/" not in fname
                and (cache / fname).is_file()
            ):
                icons[name] = str(cache / fname)
    out({"icons": icons})
    return 0


def cmd_favicons(_args):
    inp = read_input()
    urls = inp.get("urls", [])
    if not isinstance(urls, list):
        urls = []
    sites = {}
    for url in urls:
        if not isinstance(url, str):
            continue
        info = icon_site(url)
        if not info:
            continue
        host, base, page = info
        if host not in sites:
            sites[host] = (base, page)
    entries = inp.get("entries", {})
    if not isinstance(entries, dict):
        entries = {}
    if not sites:
        out({"icons": {}})
        return 0
    icons = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, len(sites))) as pool:
        futures = {
            pool.submit(fetch_icon_for, host, base, page): host
            for host, (base, page) in sites.items()
        }
        for future in concurrent.futures.as_completed(futures):
            host = futures[future]
            try:
                path = future.result()
            except Exception:
                path = ""
            if path:
                icons[host] = path
    if entries:
        update_icon_index(entries)
    out({"icons": icons})
    return 0


# ------------------------------------------------------------ pass backups

PASS_BACKUP_FORMAT = "quickshell-pass-backup"
PASS_BACKUP_VERSION = 1
MAX_PASS_BACKUP = 512 * 1024 * 1024
MAX_PASS_ENTRIES = 20000


class BackupError(Exception):
    def __init__(self, title, detail=""):
        super().__init__(title + (": " + detail if detail else ""))
        self.title = title
        self.detail = detail


def default_backup_dir():
    docs = Path.home() / "Documents"
    base = docs if docs.is_dir() else Path.home()
    return base / "Quickshell-Backups"


def store_recipients(root):
    """Every key id mentioned by a .gpg-id in the store."""
    ids = []
    if not root.is_dir():
        return ids
    for dirpath, dirs, files in os.walk(root):
        dirs[:] = sorted(d for d in dirs if not d.startswith("."))
        if ".gpg-id" not in files:
            continue
        try:
            text = (Path(dirpath) / ".gpg-id").read_text(errors="replace")
        except OSError:
            continue
        for line in text.splitlines():
            item = line.strip()
            if item and not item.startswith("#") and item not in ids:
                ids.append(item)
    return ids


def gpg_export(args, data=None):
    cmd = ["gpg", "--batch", "--quiet", "--yes"] + args
    return subprocess.run(
        cmd, input=data, capture_output=True, env=ENV, timeout=GPG_TIMEOUT
    )


def export_public_keys(ids):
    attempts = [ids, []] if ids else [[]]
    last = None
    for keys in attempts:
        r = gpg_export(["--export"] + keys)
        if r.returncode == 0 and r.stdout:
            return r.stdout
        last = r
    code, msg = gpg_problem(last.stderr) if last is not None else ("gpg", "gpg failed")
    if last is not None and last.returncode == 0 and not last.stdout:
        msg = "No public GPG key was found for this store"
    raise BackupError("Could not export the public key", msg)


def export_secret_keys(ids, passphrase):
    if not passphrase:
        raise BackupError(
            "Password required", "Enter the master password to back up the private key"
        )
    attempts = [ids, []] if ids else [[]]
    last = None
    for keys in attempts:
        cmd = [
            "gpg",
            "--batch",
            "--quiet",
            "--yes",
            "--pinentry-mode",
            "loopback",
            "--passphrase-fd",
            "0",
            "--export-secret-keys",
        ] + keys
        r = subprocess.run(
            cmd,
            input=(passphrase + "\n").encode(),
            capture_output=True,
            env=ENV,
            timeout=GPG_TIMEOUT,
        )
        if r.returncode == 0 and r.stdout:
            return r.stdout
        last = r
        code, _msg = gpg_problem(r.stderr)
        if code == "wrong":
            break
    code, msg = gpg_problem(last.stderr) if last is not None else ("gpg", "gpg failed")
    if last is not None and not last.stderr.strip():
        msg = "No private GPG key was found for this store"
    raise BackupError("Could not export the private key", msg)


def export_ownertrust():
    r = gpg_export(["--export-ownertrust"])
    return r.stdout if r.returncode == 0 else b""


def write_private_file(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, tmp = tempfile.mkstemp(
        prefix="." + path.name + ".", suffix=".tmp", dir=str(path.parent)
    )
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def unique_backup_path(directory, stem):
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    target = directory / (stem + ".zip")
    n = 1
    while target.exists():
        n += 1
        target = directory / ("%s-%d.zip" % (stem, n))
    return target


def zip_info(name, mode, directory=False):
    info = zipfile.ZipInfo(name)
    now = time.localtime()
    info.date_time = now[:6]
    info.external_attr = ((mode & 0o777) << 16) | (0x10 if directory else 0)
    info.compress_type = zipfile.ZIP_STORED if directory else zipfile.ZIP_DEFLATED
    return info


def collect_store_icons(root):
    """Cached website icons referenced by the current store entries.

    Only icons whose entry is still in the store are included, so unrelated
    cache files are never pulled into a backup. Returns (index, files)."""
    entries = set(list_entries(root))
    cache = icon_cache_dir()
    index = read_icon_index()
    selected = {}
    files = {}
    for name, fname in index.items():
        if name not in entries or not safe_icon_filename(fname):
            continue
        path = cache / fname
        try:
            if not path.is_file() or path.stat().st_size <= 0:
                continue
            selected[name] = fname
            if fname not in files:
                files[fname] = path.read_bytes()
        except OSError:
            continue
    return selected, files


def build_backup_zip(passphrase, root=None, include_keys=True):
    """Return (zip bytes, summary) for the store, its icons and GPG keys."""
    root = Path(root) if root is not None else store_dir()
    if not root.is_dir():
        raise BackupError("No password store", "Expected one at %s" % root)

    store_items = []
    total = 0
    for dirpath, dirs, files in os.walk(root):
        dirs[:] = sorted(d for d in dirs if not (Path(dirpath) / d).is_symlink())
        here = Path(dirpath)
        rel_dir = here.relative_to(root).as_posix()
        if rel_dir != ".":
            store_items.append(
                (rel_dir + "/", b"", (here.stat().st_mode & 0o777) or 0o700, True)
            )
        for name in sorted(files):
            path = here / name
            if path.is_symlink() or not path.is_file():
                continue
            try:
                raw = path.read_bytes()
                mode = path.stat().st_mode & 0o777
            except OSError:
                continue
            total += len(raw)
            if total > MAX_PASS_BACKUP:
                raise BackupError("The password store is too large to back up")
            rel = path.relative_to(root).as_posix()
            store_items.append((rel, raw, mode or 0o600, False))
    if len(store_items) > MAX_PASS_ENTRIES:
        raise BackupError("The password store has too many files to back up")

    selected_icons, icon_files = collect_store_icons(root)
    for raw in icon_files.values():
        total += len(raw)
        if total > MAX_PASS_BACKUP:
            raise BackupError("The password store is too large to back up")

    ids = store_recipients(root)
    if include_keys:
        public = export_public_keys(ids)
        private = export_secret_keys(ids, passphrase)
        ownertrust = export_ownertrust()
    else:
        public = private = ownertrust = b""

    entries = list_entries(root)
    folders = list_folders(root)
    manifest = {
        "format": PASS_BACKUP_FORMAT,
        "version": PASS_BACKUP_VERSION,
        "createdAtMs": int(time.time() * 1000),
        "storeName": root.name,
        "entries": len(entries),
        "folders": len(folders),
        "icons": len(icon_files),
        "recipients": len(ids),
        "publicKey": bool(public),
        "privateKey": bool(private),
    }
    summary = {
        "entries": len(entries),
        "folders": len(folders),
        "icons": len(icon_files),
        "publicKey": bool(public),
        "privateKey": bool(private),
    }

    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr(
            zip_info("manifest.json", 0o600),
            json.dumps(manifest, ensure_ascii=False).encode("utf-8"),
        )
        for rel, raw, mode, is_dir in store_items:
            zf.writestr(zip_info("password-store/" + rel, mode, is_dir), raw)
        if public:
            zf.writestr(zip_info("keys/public.asc", 0o600), public)
        if private:
            zf.writestr(zip_info("keys/private.asc", 0o600), private)
        if ownertrust:
            zf.writestr(zip_info("keys/ownertrust.txt", 0o600), ownertrust)
        if selected_icons:
            zf.writestr(
                zip_info("icons/" + ICON_INDEX_NAME, 0o600),
                json.dumps(selected_icons, ensure_ascii=False).encode("utf-8"),
            )
        for fname, raw in sorted(icon_files.items()):
            zf.writestr(zip_info("icons/" + fname, 0o600), raw)
    return buffer.getvalue(), summary


def parse_backup_zip(data):
    try:
        zf = zipfile.ZipFile(io.BytesIO(data))
    except (zipfile.BadZipFile, OSError):
        raise ValueError("That file is not a password backup")
    with zf:
        infos = zf.infolist()
        if len(infos) > MAX_PASS_ENTRIES:
            raise ValueError("The backup has too many files")
        if sum(info.file_size for info in infos) > MAX_PASS_BACKUP:
            raise ValueError("The backup is too large")
        manifest = None
        store = []
        keys = {}
        icons = {}
        for info in infos:
            name = info.filename
            if "\\" in name or name.startswith("/"):
                raise ValueError("The backup contains an unsafe path")
            parts = [p for p in name.split("/") if p]
            if any(p in (".", "..") for p in parts):
                raise ValueError("The backup contains an unsafe path")
            if not parts:
                continue
            raw = zf.read(info)
            mode = (info.external_attr >> 16) & 0o777
            is_dir = info.is_dir() or name.endswith("/")
            if name == "manifest.json":
                try:
                    manifest = json.loads(raw.decode("utf-8"))
                except (UnicodeDecodeError, ValueError):
                    raise ValueError("The backup manifest is damaged")
            elif parts[0] == "password-store":
                if len(parts) == 1:
                    continue
                rel = "/".join(parts[1:])
                store.append((rel, raw, mode, is_dir))
            elif parts[0] == "keys" and len(parts) == 2:
                keys[parts[1]] = raw
            elif parts[0] == "icons" and len(parts) == 2:
                icons[parts[1]] = raw
        if (
            not isinstance(manifest, dict)
            or manifest.get("format") != PASS_BACKUP_FORMAT
        ):
            raise ValueError("That file is not a password backup")
        if int(manifest.get("version") or 0) > PASS_BACKUP_VERSION:
            raise ValueError(
                "This backup was made by a newer version of the password card"
            )
        if not store and "private.asc" not in keys and "public.asc" not in keys:
            raise ValueError("The backup has no password data in it")
        return manifest, store, keys, icons


def import_backup_keys(keys):
    gnupg = Path(os.environ.get("GNUPGHOME") or (Path.home() / ".gnupg"))
    try:
        gnupg.mkdir(parents=True, exist_ok=True, mode=0o700)
        os.chmod(gnupg, 0o700)
    except OSError:
        pass
    for name in ("public.asc", "private.asc"):
        raw = keys.get(name)
        if not raw:
            continue
        r = subprocess.run(
            ["gpg", "--batch", "--quiet", "--yes", "--import"],
            input=raw,
            capture_output=True,
            env=ENV,
            timeout=GPG_TIMEOUT,
        )
        if r.returncode != 0:
            msg = r.stderr.decode(errors="replace").strip().splitlines()
            raise ValueError(
                "Could not import the backup keys" + (": " + msg[-1] if msg else "")
            )
    trust = keys.get("ownertrust.txt")
    if trust:
        subprocess.run(
            ["gpg", "--batch", "--quiet", "--yes", "--import-ownertrust"],
            input=trust,
            capture_output=True,
            env=ENV,
            timeout=GPG_TIMEOUT,
        )


def restore_backup_icons(icons, entries):
    """Restore cached site icons from a backup into the local cache."""
    if not icons:
        # An older backup has no icons: forget any local mapping that might
        # belong to a previous store entry with the same name.
        index = read_icon_index()
        entry_set = set(entries)
        kept = {name: fname for name, fname in index.items() if name not in entry_set}
        if kept != index:
            write_icon_index(kept)
        return 0
    cache = icon_cache_dir()
    try:
        cache.mkdir(parents=True, exist_ok=True, mode=0o700)
    except OSError:
        return 0
    restored = 0
    for fname, raw in icons.items():
        if not safe_icon_filename(fname):
            continue
        tmp = None
        try:
            fd, tmp = tempfile.mkstemp(
                prefix="." + fname + ".", suffix=".tmp", dir=str(cache)
            )
            with os.fdopen(fd, "wb") as handle:
                handle.write(raw)
            os.chmod(tmp, 0o600)
            os.replace(tmp, cache / fname)
            restored += 1
        except OSError:
            if tmp is not None:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
    raw_index = icons.get(ICON_INDEX_NAME)
    parsed = {}
    if raw_index is not None:
        try:
            parsed = json.loads(raw_index.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            parsed = {}
        if not isinstance(parsed, dict):
            parsed = {}
    entry_set = set(entries)
    kept = {}
    for name, fname in parsed.items():
        if (
            name in entry_set
            and safe_icon_filename(fname)
            and (cache / fname).is_file()
        ):
            kept[name] = fname
    # Drop mappings for restored entry names when the backup did not carry an
    # icon for them; meta will rebuild them from the restored URLs if a cached
    # local icon happens to exist.
    if raw_index is None:
        current = read_icon_index()
        current.update(kept)
        kept = current
        for name in entry_set:
            kept.pop(name, None)
    write_icon_index(kept)
    return restored


def restore_backup_zip(data, passphrase="", make_safety=True, safety_dir=None):
    manifest, store, keys, backup_icons = parse_backup_zip(data)
    root = store_dir()

    safety = None
    safety_error = ""
    if make_safety and root.is_dir():
        try:
            has_any = any(root.iterdir())
        except OSError:
            has_any = False
        if has_any:
            if not passphrase:
                safety_error = (
                    "Enter the master password to keep a copy of the current store"
                )
            else:
                try:
                    try:
                        raw, _summary = build_backup_zip(passphrase, root)
                    except BackupError as e:
                        if "No public GPG key" in (
                            e.detail or ""
                        ) or "No private GPG key" in (e.detail or ""):
                            raw, _summary = build_backup_zip(
                                passphrase, root, include_keys=False
                            )
                        else:
                            raise
                    target = unique_backup_path(
                        Path(safety_dir) if safety_dir else default_backup_dir(),
                        "pre-restore-" + time.strftime("%Y%m%d-%H%M%S"),
                    )
                    write_private_file(target, raw)
                    safety = str(target)
                except Exception as e:
                    safety_error = str(e)

    root.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = Path(tempfile.mkdtemp(prefix=".pass-restore-", dir=str(root.parent)))
    try:
        new_store = tmp / "store"
        new_store.mkdir(mode=0o700)
        base = new_store.resolve()
        for rel, raw, mode, is_dir in store:
            target = new_store / rel
            resolved = target.resolve()
            if resolved != base and base not in resolved.parents:
                raise ValueError("The backup contains an unsafe path")
            if is_dir:
                target.mkdir(parents=True, exist_ok=True)
                os.chmod(target, (mode & 0o777) or 0o700)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with open(target, "wb") as handle:
                    handle.write(raw)
                os.chmod(target, (mode & 0o777) or 0o600)
        import_backup_keys(keys)
        old = None
        if root.exists():
            old = tmp / "old-store"
            root.rename(old)
        try:
            new_store.rename(root)
        except OSError:
            if old is not None and old.exists():
                old.rename(root)
            raise
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    entries = list_entries(root)
    folders = list_folders(root)
    restored_icons = restore_backup_icons(backup_icons, entries)
    summary = {
        "entries": len(entries),
        "folders": len(folders),
        "icons": restored_icons,
        "publicKey": bool(keys.get("public.asc")),
        "privateKey": bool(keys.get("private.asc")),
    }
    return {"summary": summary, "safetyBackup": safety, "safetyError": safety_error}


def cmd_backup(_args):
    inp = read_input()
    root = store_dir()
    if not root.is_dir():
        return fail("No password store", "Expected one at %s" % root)
    passphrase = inp.get("passphrase", "")
    try:
        raw, summary = build_backup_zip(passphrase, root)
    except BackupError as e:
        return fail(e.title, e.detail)
    directory = (
        Path(inp.get("dir")).expanduser() if inp.get("dir") else default_backup_dir()
    )
    try:
        target = unique_backup_path(
            directory, "pass-backup-" + time.strftime("%Y%m%d-%H%M%S")
        )
        write_private_file(target, raw)
    except OSError as e:
        return fail("Could not save the backup", str(e))
    out(
        {"ok": True, "path": str(target), "dir": str(target.parent), "summary": summary}
    )
    return 0


def cmd_restore(_args):
    inp = read_input()
    path = Path(str(inp.get("path", ""))).expanduser()
    if not str(path):
        return fail("Choose a backup file")
    if not path.is_file():
        return fail("Not found", "There is no file at %s" % path)
    try:
        if path.stat().st_size > MAX_PASS_BACKUP * 2:
            return fail("That file is too large to be a password backup")
        data = path.read_bytes()
    except OSError as e:
        return fail("Could not read the backup", str(e))
    try:
        result = restore_backup_zip(
            data,
            passphrase=inp.get("passphrase", ""),
            make_safety=True,
            safety_dir=inp.get("dir") or None,
        )
    except ValueError as e:
        return fail("Could not restore the backup", str(e))
    out(
        {
            "ok": True,
            "restored": result["summary"],
            "safetyBackup": result["safetyBackup"],
            "safetyError": result["safetyError"],
        }
    )
    return 0


def cmd_list_backups(_args):
    inp = read_input()
    directory = (
        Path(inp.get("dir")).expanduser() if inp.get("dir") else default_backup_dir()
    )
    found = []
    if directory.is_dir():
        for path in directory.glob("*.zip"):
            if not (
                path.name.startswith("pass-backup-")
                or path.name.startswith("pre-restore-")
            ):
                continue
            try:
                with zipfile.ZipFile(path) as zf:
                    manifest = json.loads(zf.read("manifest.json").decode("utf-8"))
                if (
                    not isinstance(manifest, dict)
                    or manifest.get("format") != PASS_BACKUP_FORMAT
                ):
                    continue
            except Exception:
                continue
            found.append(
                {
                    "path": str(path),
                    "name": path.name,
                    "createdAtMs": int(
                        manifest.get("createdAtMs") or path.stat().st_mtime * 1000
                    ),
                    "auto": path.name.startswith("pre-restore-"),
                    "summary": {
                        "entries": int(manifest.get("entries") or 0),
                        "folders": int(manifest.get("folders") or 0),
                        "icons": int(manifest.get("icons") or 0),
                        "publicKey": bool(manifest.get("publicKey")),
                        "privateKey": bool(manifest.get("privateKey")),
                    },
                }
            )
    found.sort(key=lambda b: b["createdAtMs"], reverse=True)
    out({"ok": True, "dir": str(directory), "backups": found[:30]})
    return 0


def run_picker(folder):
    title = "Choose a folder" if folder else "Choose a password backup"
    start_dir = default_backup_dir()
    start = str(start_dir if start_dir.is_dir() else Path.home()) + "/"
    if shutil.which("zenity"):
        cmd = ["zenity", "--file-selection", "--title=" + title, "--filename=" + start]
        if folder:
            cmd.insert(2, "--directory")
        else:
            cmd += ["--file-filter=Password backups | *.zip"]
    elif shutil.which("kdialog"):
        cmd = ["kdialog", "--title", title]
        cmd += (
            ["--getexistingdirectory", start]
            if folder
            else ["--getopenfilename", start, "*.zip"]
        )
    elif shutil.which("yad"):
        cmd = ["yad", "--file", "--title=" + title, "--filename=" + start]
        if folder:
            cmd.insert(2, "--directory")
    else:
        return fail(
            "No file chooser found", "Install zenity or kdialog, or type the path."
        )
    result = subprocess.run(cmd, capture_output=True, text=True)
    chosen = result.stdout.strip()
    if result.returncode != 0 or not chosen:
        out({"ok": False, "error": "cancelled"})
        return 0
    out({"ok": True, "path": chosen.splitlines()[0]})
    return 0


def cmd_pick_folder(_args):
    return run_picker(True)


def cmd_pick_file(_args):
    return run_picker(False)


# --------------------------------------------------------------- commands


def cmd_status(_args):
    out(store_status())
    return 0


def cmd_init(_args):
    """Create the GPG key pair and/or the password store from the card."""
    inp = read_input()
    if not shutil.which("gpg"):
        return fail("gpg is not installed")
    root = store_dir()
    mode = str(inp.get("mode") or "generate").strip().lower()
    existing_ids = recipients(root, root / "x.gpg") if root.is_dir() else []
    # Never replace a store that already has entries or configured keys.
    if existing_ids and list_entries(root):
        return fail(
            "Store already set up",
            "This password store already has keys and entries.",
        )
    if mode not in ("generate", "existing"):
        return fail("Unknown setup mode")
    generated = False
    key_uid = ""
    if mode == "generate":
        name = str(inp.get("name") or "").strip()
        email = str(inp.get("email") or "").strip()
        passphrase = str(inp.get("passphrase") or "")
        if not name:
            return fail("Your name is needed", "Enter a name for the new GPG key.")
        if not re.match(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", email):
            return fail(
                "Check the email address", "Use an address like you@example.com."
            )
        if len(passphrase) < 6:
            return fail(
                "Choose a master password",
                "Use at least 6 characters so the key can be protected.",
            )
        for key in gpg_list_keys(True):
            if email.lower() in (key.get("uid") or "").lower():
                return fail(
                    "A key already exists",
                    "There is already a secret key for %s. Use that key instead."
                    % email,
                )
        uid = "%s <%s>" % (name, email)
        try:
            r = subprocess.run(
                [
                    "gpg",
                    "--batch",
                    "--pinentry-mode",
                    "loopback",
                    "--passphrase-fd",
                    "0",
                    "--quick-gen-key",
                    uid,
                    "default",
                    "default",
                    "never",
                ],
                input=(passphrase + "\n").encode(),
                capture_output=True,
                env=ENV,
                timeout=120,
            )
        except subprocess.TimeoutExpired:
            return fail("gpg timed out", "Creating the key took too long.")
        if r.returncode != 0:
            err = r.stderr.decode(errors="replace").strip()
            return fail(
                "Could not create the key",
                err.splitlines()[-1] if err else "gpg refused to create the key.",
            )
        matches = [
            k
            for k in gpg_list_keys(True)
            if email.lower() in (k.get("uid") or "").lower()
            or email.lower() == (k.get("email") or "").lower()
        ]
        if not matches:
            return fail(
                "Could not find the new key",
                "gpg created a key but it could not be listed afterwards.",
            )
        key = matches[0]
        recipient = key.get("fingerprint") or key.get("keyid")
        key_uid = key.get("uid") or uid
        generated = True
    else:
        wanted = str(inp.get("recipient") or "").strip()
        if not wanted:
            return fail("Choose a key", "Select one of your GPG keys first.")
        matches = [
            k
            for k in gpg_list_keys(True)
            if wanted
            in (
                k.get("fingerprint", ""),
                k.get("keyid", ""),
                k.get("email", ""),
                k.get("uid", ""),
            )
        ]
        if not matches:
            return fail(
                "Key not found",
                "No secret key matches that choice. Choose another key.",
            )
        key = matches[0]
        recipient = key.get("fingerprint") or key.get("keyid")
        key_uid = key.get("uid") or recipient

    try:
        root.mkdir(parents=True, exist_ok=True, mode=0o700)
        os.chmod(root, 0o700)
        write_private(root / ".gpg-id", (recipient + "\n").encode())
    except OSError as e:
        return fail("Could not create the password store", str(e))
    out(
        {
            "ok": True,
            "store": str(root),
            "recipient": recipient,
            "generated": generated,
            "uid": key_uid,
        }
    )
    return 0


def cmd_list(_args):
    root = store_dir()
    if not root.is_dir():
        return fail(
            "No password store",
            "Expected one at %s. Create it with: pass init <gpg-id>" % root,
        )
    out({"entries": list_entries(root), "folders": list_folders(root)})
    return 0


def codes_for_meta(meta):
    """Compute live TOTP codes for every OTP token in a meta map."""
    codes = {}
    nxt = None
    for name, item in meta.items():
        for index, account in enumerate(item.get("otps") or []):
            cid = "%s::otp:%d" % (name, index)
            uri = account.get("uri") if isinstance(account, dict) else ""
            try:
                code, period, left = totp(uri)
            except Exception as exc:
                codes[cid] = {"error": str(exc)}
                continue
            codes[cid] = {"code": code, "period": period, "left": round(left, 3)}
            nxt = left if nxt is None else min(nxt, left)
    return codes, (nxt if nxt is not None else 30)


def scan_store(root, pw, migrate=False):
    """Decrypt all entries once and return meta, errors, live codes and the
    delay until the next code rotates. With migrate=True, entries still in
    the legacy pass layout are re-encrypted once in the labelled layout."""
    meta = {}
    errors = []
    changed = []
    names = list_entries(root)

    def work(name):
        try:
            return name, decrypt(entry_path(root, name), pw)
        except Exception as exc:  # timeout or spawn failure: report per entry
            return name, exc

    # Every entry is its own gpg process, so decrypting them side by side is
    # much faster than one after another on a store of a few hundred entries.
    workers = max(1, min(6, os.cpu_count() or 2, len(names)))
    if names:
        with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
            results = dict(pool.map(work, names))
    else:
        results = {}

    for name in names:
        r = results[name]
        if isinstance(r, Exception) or r.returncode != 0:
            code, msg = (
                ("gpg", str(r)) if isinstance(r, Exception) else gpg_problem(r.stderr)
            )
            # Unlock already verified the passphrase against the store's
            # first entry. A later entry can use another .gpg-id (and thus a
            # different key/passphrase), so record that failure per entry
            # instead of hiding the entire OTP index or relocking the card.
            errors.append({"name": name, "error": code, "detail": msg})
            continue
        text = r.stdout.decode(errors="replace")
        e = parse_entry(text)
        if migrate and not is_labelled_entry(text):
            path = entry_path(root, name)
            ids = recipients(root, path)
            if ids:
                data, _problem = encrypt_bytes(ids, build_entry(e).encode())
                if data is not None:
                    try:
                        write_private(path, data)
                        changed.append(path)
                    except OSError:
                        pass
        item = {"user": e["user"], "url": e["url"], "hasPassword": e["password"] != ""}
        if e["otps"]:
            accounts = []
            for uri in e["otps"]:
                issuer, account = otp_label(uri)
                kind = urlparse(uri).netloc.lower()
                accounts.append(
                    {"uri": uri, "issuer": issuer, "account": account, "type": kind}
                )
            item.update(
                otp=e["otps"][0],
                otps=accounts,
                issuer=accounts[0]["issuer"],
                account=accounts[0]["account"],
            )
        meta[name] = item
    if changed:
        git_commit(root, "Convert entries to labelled layout", changed)
    # Refresh the entry -> icon index from what is already cached (no network),
    # so the next popup open can show the icons straight away.
    update_icon_index({n: m.get("url") or "" for n, m in meta.items()})
    codes, nxt = codes_for_meta(meta)
    return meta, errors, codes, nxt


def cmd_unlock(_args):
    inp = read_input()
    pw = inp.get("passphrase", "")
    root = store_dir()
    if not shutil.which("gpg"):
        return fail("gpg is not installed")
    if not root.is_dir():
        return fail("No password store", "Expected one at %s" % root)
    entries = list_entries(root)
    if not pw:
        return fail("wrong", "Enter the password")
    if not entries:
        out(
            {
                "ok": True,
                "entries": [],
                "folders": list_folders(root),
                "meta": {},
                "errors": [],
                "codes": {},
                "next": 30,
            }
        )
        return 0
    # A password gpg-agent still remembers would be accepted whatever was
    # typed, so make it forget first: then only a matching key passphrase can
    # decrypt an entry. Stores can have different .gpg-id values in different
    # folders, so scan all entries once: any successfully decrypted entry
    # proves the password, and the same scan already produces the metadata and
    # live OTP codes the card needs next (no extra helper round trips).
    subprocess.run(["gpgconf", "--reload", "gpg-agent"], capture_output=True, env=ENV)
    meta, errors, codes, nxt = scan_store(root, pw, migrate=True)
    if not meta:
        if errors:
            code = errors[0].get("error") or "gpg"
            msg = errors[0].get("detail") or "No entry could be decrypted"
        else:
            code, msg = "gpg", "No entry could be decrypted"
        return fail(code, msg)
    out(
        {
            "ok": True,
            "entries": entries,
            "folders": list_folders(root),
            "meta": meta,
            "errors": errors,
            "codes": codes,
            "next": nxt,
        }
    )
    return 0


def cmd_meta(_args):
    inp = read_input()
    pw = inp.get("passphrase", "")
    root = store_dir()
    meta, errors, codes, nxt = scan_store(root, pw)
    out({"meta": meta, "errors": errors, "codes": codes, "next": nxt})
    return 0


def cmd_show(args):
    inp = read_input()
    root = store_dir()
    try:
        path = entry_path(root, args[0] if args else "")
    except ValueError as e:
        return fail("Bad name", str(e))
    if not path.is_file():
        return fail("Not found", "There is no entry called %s" % args[0])
    r = decrypt(path, inp.get("passphrase", ""))
    if r.returncode != 0:
        code, msg = gpg_problem(r.stderr)
        return fail(code, msg)
    e = parse_entry(r.stdout.decode(errors="replace"))
    e["name"] = clean_name(args[0])
    out(e)
    return 0


def cmd_save(_args):
    inp = read_input()
    root = store_dir()
    if not root.is_dir():
        return fail("No password store", "Expected one at %s" % root)
    try:
        name = clean_name(inp.get("name", ""))
        old = clean_name(inp["old"]) if inp.get("old") else ""
        path = entry_path(root, name)
    except ValueError as e:
        return fail("Bad name", str(e))
    if (not old or old != name) and path.exists():
        return fail(
            "Already exists", "An entry called %s is already in the store" % name
        )
    extra_otps = inp.get("extraOtps", [])
    if not isinstance(extra_otps, list):
        extra_otps = []
    if (
        not inp.get("password")
        and not inp.get("otp")
        and not extra_otps
        and not inp.get("notes")
    ):
        return fail("Empty entry", "Give it a password first")
    ids = recipients(root, path)
    if not ids:
        return fail(
            "No key", "No .gpg-id found. Initialise the store with: pass init <gpg-id>"
        )
    for otp_uri in [inp.get("otp", "")] + extra_otps:
        if not otp_uri:
            continue
        try:
            validate_otp_uri(str(otp_uri).strip())
        except Exception as e:
            return fail("Bad one-time link", str(e))
    args = ["--compress-algo=none", "--no-encrypt-to", "-e"]
    for i in ids:
        args += ["-r", i]
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=".tmp-", suffix=".gpg")
    os.close(fd)
    try:
        r = gpg(args + ["-o", tmp], data=build_entry(inp).encode())
        if r.returncode != 0:
            code, msg = gpg_problem(r.stderr)
            return fail("Could not encrypt", msg)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    touched = [path]
    if old and old != name:
        oldp = entry_path(root, old)
        if oldp.exists():
            oldp.unlink()
            prune_empty(root, oldp.parent)
            touched.append(oldp)
    git_commit(
        root,
        ("Rename %s to %s" % (old, name))
        if old and old != name
        else ("Edit %s" if old else "Add %s") % name,
        touched,
    )
    out({"ok": True, "name": name})
    return 0


def encrypt_bytes(ids, data):
    args = ["--compress-algo=none", "--no-encrypt-to", "-e"]
    for i in ids:
        args += ["-r", i]
    r = gpg(args + ["-o", "-"], data=data)
    if r.returncode != 0:
        return None, gpg_problem(r.stderr)
    return r.stdout, None


def write_private(path, data):
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=".tmp-", suffix=".gpg")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def ancestor_entry(root, name):
    """The closest parent of name that is an entry rather than a folder."""
    prefix = ""
    for part in name.split("/")[:-1]:
        prefix = part if prefix == "" else prefix + "/" + part
        if entry_path(root, prefix).exists():
            return prefix
    return ""


def prune_empty(root, folder):
    top = root.resolve()
    while folder.resolve() != top:
        try:
            folder.rmdir()
        except OSError:
            break
        folder = folder.parent


def cmd_remove(args):
    root = store_dir()
    try:
        path = entry_path(root, args[0] if args else "")
    except ValueError as e:
        return fail("Bad name", str(e))
    if not path.is_file():
        return fail("Not found", "There is no entry called %s" % args[0])
    path.unlink()
    prune_empty(root, path.parent)
    cleanup_icon_cache(root)
    git_commit(root, "Remove %s" % clean_name(args[0]), [path])
    out({"ok": True})
    return 0


def cmd_folder(_args):
    inp = read_input()
    root = store_dir()
    if not root.is_dir():
        return fail("No password store", "Expected one at %s" % root)
    action = inp.get("action", "")
    try:
        name = clean_name(inp.get("path", ""))
        path = folder_path(root, name)
    except ValueError as e:
        return fail("Bad name", str(e))
    if action == "create":
        conflict = ancestor_entry(root, name)
        if conflict:
            return fail("Already exists", "There is an entry called %s" % conflict)
        if path.exists() or entry_path(root, name).exists():
            return fail(
                "Already exists", "A folder or entry called %s already exists" % name
            )
        path.mkdir(parents=True, exist_ok=True, mode=0o700)
        git_commit(root, "Add folder %s" % name, [path])
        out({"ok": True, "path": name})
        return 0
    if action == "remove":
        if path.is_symlink() or not path.is_dir():
            return fail("Not found", "There is no folder called %s" % name)
        shutil.rmtree(path)
        prune_empty(root, path.parent)
        cleanup_icon_cache(root)
        git_commit(root, "Remove folder %s" % name, [path])
        out({"ok": True})
        return 0
    return fail("Unknown action", "Use create or remove")


def cmd_move(_args):
    inp = read_input()
    root = store_dir()
    if not root.is_dir():
        return fail("No password store", "Expected one at %s" % root)
    try:
        old = clean_name(inp.get("old", ""))
        new = clean_name(inp.get("name", ""))
        old_dir = folder_path(root, old)
        new_dir = folder_path(root, new)
        old_entry = entry_path(root, old)
        new_entry = entry_path(root, new)
    except ValueError as e:
        return fail("Bad name", str(e))
    if old == new:
        out({"ok": True, "name": new})
        return 0

    kind = inp.get("kind", "")
    is_folder = old_dir.is_dir() and not old_dir.is_symlink()
    if kind == "entry":
        is_folder = False
    elif kind == "folder" and not is_folder:
        return fail("Not found", "There is no folder called %s" % old)

    if is_folder:
        if new == old or new.startswith(old + "/"):
            return fail("Bad name", "A folder cannot be moved into itself")
        conflict = ancestor_entry(root, new)
        if conflict:
            return fail("Already exists", "There is an entry called %s" % conflict)
        if new_dir.exists() or new_entry.exists():
            return fail(
                "Already exists", "A folder or entry called %s already exists" % new
            )

        # Moving a folder into a subtree with a different .gpg-id changes the
        # keys its entries are encrypted to. A folder carrying its own .gpg-id
        # keeps its keys, and subfolders with their own .gpg-id keep theirs.
        old_ids = recipients(root, old_dir / "moved.gpg")
        new_ids = recipients(root, new_dir / "moved.gpg")
        affected = []
        if not (old_dir / ".gpg-id").is_file():

            def collect(dirpath):
                if dirpath != old_dir and (dirpath / ".gpg-id").is_file():
                    return
                for child in sorted(dirpath.iterdir()):
                    if child.name.startswith(".") or child.is_symlink():
                        continue
                    if child.is_dir():
                        collect(child)
                    elif child.is_file() and child.name.endswith(".gpg"):
                        affected.append(child)

            collect(old_dir)

        prepared = []
        if affected and set(old_ids) != set(new_ids):
            if not new_ids:
                return fail(
                    "No key",
                    "No .gpg-id found. Initialise the store with: pass init <gpg-id>",
                )
            for src in affected:
                r = decrypt(src, inp.get("passphrase", ""))
                if r.returncode != 0:
                    code, msg = gpg_problem(r.stderr)
                    return fail(code, msg)
                enc, err = encrypt_bytes(new_ids, r.stdout)
                if enc is None:
                    return fail("Could not encrypt", err)
                prepared.append((src.relative_to(old_dir), enc, src.read_bytes()))

        try:
            new_dir.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
            old_dir.rename(new_dir)
        except OSError as e:
            return fail("Could not move folder", str(e))

        if prepared:
            replaced = []
            try:
                for rel, enc, original in prepared:
                    dst = new_dir / rel
                    write_private(dst, enc)
                    replaced.append((dst, original))
            except OSError as e:
                for dst, original in replaced:
                    try:
                        dst.write_bytes(original)
                    except OSError:
                        pass
                try:
                    if not old_dir.exists():
                        new_dir.rename(old_dir)
                except OSError:
                    pass
                return fail("Could not move folder", str(e))

        prune_empty(root, old_dir.parent)
        git_commit(root, "Move folder %s to %s" % (old, new), [old_dir, new_dir])
        out({"ok": True, "name": new, "kind": "folder"})
        return 0

    if not old_entry.is_file():
        return fail("Not found", "There is no entry or folder called %s" % old)
    conflict = ancestor_entry(root, new)
    if conflict:
        return fail("Already exists", "There is an entry called %s" % conflict)
    if new_dir.exists() or new_entry.exists():
        return fail(
            "Already exists", "A folder or entry called %s already exists" % new
        )
    ids = recipients(root, new_entry)
    if not ids:
        return fail(
            "No key", "No .gpg-id found. Initialise the store with: pass init <gpg-id>"
        )
    r = decrypt(old_entry, inp.get("passphrase", ""))
    if r.returncode != 0:
        code, msg = gpg_problem(r.stderr)
        return fail(code, msg)
    enc, err = encrypt_bytes(ids, r.stdout)
    if enc is None:
        return fail("Could not encrypt", err)
    new_entry.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    write_private(new_entry, enc)
    old_entry.unlink()
    prune_empty(root, old_entry.parent)
    git_commit(root, "Move %s to %s" % (old, new), [old_entry, new_entry])
    out({"ok": True, "name": new, "kind": "entry"})
    return 0


def cmd_generate(args):
    length = max(8, min(128, int(args[0]))) if args and args[0].isdigit() else 20
    symbols = not (len(args) > 1 and args[1] in ("0", "no", "false"))
    pool = (
        string.ascii_letters
        + string.digits
        + ("!@#$%^&*()-_=+[]{};:,.?" if symbols else "")
    )
    while True:
        pw = "".join(secrets.choice(pool) for _ in range(length))
        ok = (
            any(c.islower() for c in pw)
            and any(c.isupper() for c in pw)
            and any(c.isdigit() for c in pw)
        )
        if ok and (not symbols or any(c in string.punctuation for c in pw)):
            break
    out({"password": pw})
    return 0


def cmd_otp(_args):
    inp = read_input()
    codes, nxt = {}, None
    for item in inp.get("items", []):
        try:
            code, period, left = totp(item["uri"])
        except Exception as e:
            codes[item["id"]] = {"error": str(e)}
            continue
        codes[item["id"]] = {"code": code, "period": period, "left": round(left, 3)}
        nxt = left if nxt is None else min(nxt, left)
    out({"codes": codes, "next": nxt if nxt is not None else 30})
    return 0


def cmd_copy(args):
    """Copy to the clipboard, then clear it again unless something else was
    copied in the meantime."""
    inp = read_input()
    text = inp.get("text", "")
    seconds = int(args[0]) if args and args[0].isdigit() else 45
    if not shutil.which("wl-copy"):
        return fail("wl-copy is missing", "Install wl-clipboard to copy from the card")
    subprocess.run(["wl-copy"], input=text.encode(), env=ENV, timeout=5)
    out({"ok": True, "clearsIn": seconds})
    sys.stdout.flush()
    if seconds > 0:
        digest = hashlib.sha256(text.encode()).hexdigest()
        subprocess.Popen(
            [sys.executable, os.path.abspath(__file__), "_clear", str(seconds), digest],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    return 0


def cmd_clear(args):
    time.sleep(int(args[0]))
    try:
        cur = subprocess.run(
            ["wl-paste", "-n"], capture_output=True, env=ENV, timeout=5
        ).stdout
        if hashlib.sha256(cur).hexdigest() == args[1]:
            subprocess.run(["wl-copy", "--clear"], env=ENV, timeout=5)
    except Exception:
        pass
    return 0


def cmd_forget(_args):
    subprocess.run(["gpgconf", "--reload", "gpg-agent"], capture_output=True, env=ENV)
    out({"ok": True})
    return 0


COMMANDS = {
    "status": cmd_status,
    "init": cmd_init,
    "list": cmd_list,
    "unlock": cmd_unlock,
    "meta": cmd_meta,
    "show": cmd_show,
    "save": cmd_save,
    "remove": cmd_remove,
    "folder": cmd_folder,
    "move": cmd_move,
    "favicons": cmd_favicons,
    "icon-index": cmd_icon_index,
    "backup": cmd_backup,
    "restore": cmd_restore,
    "list-backups": cmd_list_backups,
    "pick-file": cmd_pick_file,
    "pick-folder": cmd_pick_folder,
    "generate": cmd_generate,
    "otp": cmd_otp,
    "copy": cmd_copy,
    "forget": cmd_forget,
    "_clear": cmd_clear,
}


def main(argv):
    if not argv or argv[0] not in COMMANDS:
        sys.stderr.write(__doc__)
        return 2
    os.umask(0o077)
    try:
        return COMMANDS[argv[0]](argv[1:])
    except subprocess.TimeoutExpired:
        return fail("gpg timed out", "gpg-agent did not answer in time")
    except Exception as e:  # the card shows the message instead of a crash
        return fail("pass helper failed", "%s: %s" % (type(e).__name__, e))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
