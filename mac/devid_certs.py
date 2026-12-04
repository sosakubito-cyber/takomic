"""Create the Developer ID certificates for team J8KL9H5KRL with the App Store Connect API.

Run through the build agent (login keychain unlocked), with the key injected by secrets-run:
    secrets-run takomic -- .venv/bin/python mac/devid_certs.py

For each missing type it makes an RSA 2048 key and a CSR on this Mac, asks Apple for the
certificate, and imports key + certificate into the login keychain (codesign, productsign and
productbuild may use the key). The key never leaves the Mac; temporary files are deleted.
Nothing secret is printed: only certificate names, expiry dates and Apple's error messages.
"""

import base64
import json
import os
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID

sys.path.insert(0, os.path.dirname(__file__))
from notary import credentials  # noqa: E402

TEAM = "J8KL9H5KRL"
API = "https://api.appstoreconnect.apple.com/v1/certificates"
KEYCHAIN = os.path.expanduser("~/Library/Keychains/login.keychain-db")
WANTED = [
    ("Developer ID Application", ["DEVELOPER_ID_APPLICATION_G2", "DEVELOPER_ID_APPLICATION"]),
    ("Developer ID Installer", ["DEVELOPER_ID_INSTALLER_G2", "DEVELOPER_ID_INSTALLER"]),
]


def have(kind: str) -> bool:
    out = subprocess.run(["security", "find-identity", "-v"], capture_output=True, text=True).stdout
    return any(kind + ":" in line and f"({TEAM})" in line for line in out.splitlines())


def token() -> str:
    p8, key_id, issuer = credentials()
    now = int(time.time())
    claims = {"iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    if issuer:
        claims["iss"] = issuer
    else:
        claims["sub"] = "user"
    return jwt.encode(claims, p8, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"})


def request_certificate(cert_type: str, csr_pem: str) -> tuple[int, dict]:
    body = json.dumps({"data": {"type": "certificates",
                                "attributes": {"certificateType": cert_type, "csrContent": csr_pem}}}).encode()
    req = urllib.request.Request(API, data=body, method="POST", headers={
        "Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.load(e)
        except Exception:
            return e.code, {}


def errors(doc: dict) -> str:
    return "; ".join(f"{e.get('code')}: {e.get('detail') or e.get('title')}" for e in doc.get("errors", [])) or "?"


def create(kind: str, types: list[str]) -> bool:
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    csr = (x509.CertificateSigningRequestBuilder()
           .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, f"Takomic {kind}"),
                                    x509.NameAttribute(NameOID.COUNTRY_NAME, "JP")]))
           .sign(key, hashes.SHA256()))
    csr_pem = csr.public_bytes(serialization.Encoding.PEM).decode()
    for t in types:
        status, doc = request_certificate(t, csr_pem)
        if status == 201:
            content = doc["data"]["attributes"]["certificateContent"]
            cert = x509.load_der_x509_certificate(base64.b64decode(content))
            install(kind, key, cert)
            print(f"created {kind} ({t}): {cert.subject.rfc4514_string()}, expires {cert.not_valid_after_utc:%Y-%m-%d}")
            return True
        print(f"{kind}: Apple refused {t} (HTTP {status}): {errors(doc)}")
    return False


def install(kind: str, key, cert) -> None:
    password = secrets.token_urlsafe(24)
    enc = (serialization.PrivateFormat.PKCS12.encryption_builder().kdf_rounds(50000)
           .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC).hmac_hash(hashes.SHA1())
           .build(password.encode()))
    p12 = pkcs12.serialize_key_and_certificates(f"Takomic {kind}".encode(), key, cert, None, enc)
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "id.p12")
        with open(path, "wb") as f:
            f.write(p12)
        os.chmod(path, 0o600)
        subprocess.run(["security", "import", path, "-k", KEYCHAIN, "-f", "pkcs12", "-P", password,
                        "-T", "/usr/bin/codesign", "-T", "/usr/bin/productsign", "-T", "/usr/bin/productbuild",
                        "-T", "/usr/bin/pkgbuild"], check=True, capture_output=True)


INTERMEDIATES = {
    "Developer ID Certification Authority": "https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer",
}


def ensure_intermediates() -> None:
    """codesign needs Apple's Developer ID intermediate certificate to build the chain."""
    for name, url in INTERMEDIATES.items():
        found = subprocess.run(["security", "find-certificate", "-a", "-c", name], capture_output=True, text=True)
        if "G2" in found.stdout:  # the G2 intermediate is already known
            continue
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "ca.cer")
            urllib.request.urlretrieve(url, path)
            r = subprocess.run(["security", "import", path, "-k", KEYCHAIN], capture_output=True, text=True)
            print(f"intermediate {url.rsplit('/', 1)[1]}: {'imported' if r.returncode == 0 else r.stderr.strip()}")


def main() -> None:
    ensure_intermediates()
    ok = True
    for kind, types in WANTED:
        if have(kind):
            print(f"{kind}: already in the keychain")
            continue
        ok = create(kind, types) and ok
    out = subprocess.run(["security", "find-identity", "-v"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "Developer ID" in line:
            print("identity:", line.strip().split('"')[1] if '"' in line else line.strip())
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
