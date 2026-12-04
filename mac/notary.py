"""Notarize with the team App Store Connect API key, injected by secrets-run (never printed).

Run through the build agent (the login keychain is only unlocked in the GUI session):
    secrets-run takomic -- python3 mac/notary.py shape          # field names and lengths only
    secrets-run takomic -- python3 mac/notary.py check          # notarytool history (credentials work?)
    secrets-run takomic -- python3 mac/notary.py submit <pkg>   # submit and wait

The profile `takomic` (~/.config/secrets/takomic.map, outside git) maps TK_ASC_SA and
TK_ASC_BUNDLE to the key's keychain items. The .p8 goes to a 0600 temp file that is deleted
right after notarytool exits.
"""

import json
import os
import re
import subprocess
import sys
import tempfile

NAMES = ("TK_ASC_SA", "TK_ASC_BUNDLE")


def values() -> dict:
    return {n: os.environ[n] for n in NAMES if os.environ.get(n)}


def fields(v: str) -> dict:
    try:
        j = json.loads(v)
        if isinstance(j, dict):
            return {str(k): str(x) for k, x in j.items()}
    except Exception:
        pass
    out = {}
    for m in re.finditer(r"^\s*([A-Za-z_][A-Za-z0-9_ ]*?)\s*[:=]\s*(.+?)\s*$", v, re.M):
        out[m.group(1)] = m.group(2)
    return out


def shape() -> None:
    for n, v in values().items():
        f = fields(v)
        print(n, {"len": len(v), "pem": "BEGIN PRIVATE KEY" in v, "lines": v.count("\n") + 1,
                  "fields": {k: len(x) for k, x in f.items()}})
    for n in NAMES:
        if n not in values():
            print(n, "missing")


def credentials() -> tuple[str, str, str]:
    """(p8 text, key id, issuer id) found in the injected values."""
    p8 = key_id = issuer = None
    for v in values().values():
        if "BEGIN PRIVATE KEY" in v and p8 is None:
            m = re.search(r"-----BEGIN PRIVATE KEY-----.*?-----END PRIVATE KEY-----", v, re.S)
            if m:
                p8 = m.group(0).replace("\\n", "\n") + "\n"
        for k, x in fields(v).items():
            kl = k.lower().replace("_", "").replace(" ", "")
            if kl in ("keyid", "ascapikeyid", "apikeyid", "kid") and not key_id:
                key_id = x.strip().strip('"')
            elif kl in ("issuerid", "issuer", "ascapiissuer", "apiissuer", "ascissuerid") and not issuer:
                issuer = x.strip().strip('"')
            elif kl in ("privatekey", "key", "p8", "apikey", "ascapikey") and "BEGIN PRIVATE KEY" in x and not p8:
                p8 = x.replace("\\n", "\n").strip().strip('"') + "\n"
    if not (p8 and key_id and issuer):
        sys.exit(f"could not find the key parts (p8={bool(p8)}, key id={bool(key_id)}, issuer={bool(issuer)})")
    return p8, key_id, issuer


def notarytool(args: list[str]) -> int:
    p8, key_id, issuer = credentials()
    fd, path = tempfile.mkstemp(suffix=".p8")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(p8)
        os.chmod(path, 0o600)
        return subprocess.call(["xcrun", "notarytool", *args, "--key", path, "--key-id", key_id,
                                "--issuer", issuer])
    finally:
        os.remove(path)


def main() -> None:
    cmd = sys.argv[1] if len(sys.argv) > 1 else "shape"
    if cmd == "shape":
        shape()
    elif cmd == "check":
        sys.exit(notarytool(["history"]))
    elif cmd == "submit":
        sys.exit(notarytool(["submit", sys.argv[2], "--wait"]))
    else:
        sys.exit("usage: notary.py shape | check | submit <pkg>")


if __name__ == "__main__":
    main()
