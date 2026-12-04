"""Developer ID certificates made on developer.apple.com from CSRs generated on this Mac.

    .venv/bin/python mac/devid_csr.py csr        # 2 RSA 2048 keys (kept here) + 2 CSRs on the Desktop
    .venv/bin/python mac/devid_csr.py import     # (build agent) key + downloaded .cer -> login keychain

Private keys stay in ~/Library/Application Support/TakomicMacBuild/devid (mode 700) until they are
imported, then they are deleted. Nothing secret is printed.
"""

import os
import secrets
import shutil
import subprocess
import sys
import tempfile

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID

HOME = os.path.expanduser("~")
KEYS = os.path.join(HOME, "Library/Application Support/TakomicMacBuild/devid")
CSRS = os.path.join(HOME, "Desktop/takomic-csr")
KEYCHAIN = os.path.join(HOME, "Library/Keychains/login.keychain-db")
KINDS = {"application": "Developer ID Application", "installer": "Developer ID Installer"}


def make_csrs() -> None:
    os.makedirs(KEYS, mode=0o700, exist_ok=True)
    os.chmod(KEYS, 0o700)
    os.makedirs(CSRS, exist_ok=True)
    for kind in KINDS:
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        key_path = os.path.join(KEYS, f"{kind}.key")
        fd = os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                      serialization.NoEncryption()))
        csr = (x509.CertificateSigningRequestBuilder()
               .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Shibehasu Inc."),
                                        x509.NameAttribute(NameOID.COUNTRY_NAME, "JP")]))
               .sign(key, hashes.SHA256()))
        path = os.path.join(CSRS, f"devid_{kind}.csr")
        with open(path, "wb") as f:
            f.write(csr.public_bytes(serialization.Encoding.PEM))
        print("wrote", path)


def load_cert(path: str) -> x509.Certificate:
    data = open(path, "rb").read()
    return x509.load_pem_x509_certificate(data) if b"BEGIN CERTIFICATE" in data else x509.load_der_x509_certificate(data)


def find_downloaded(key) -> str | None:
    """The certificate in ~/Downloads whose public key is this key's (whatever the file name)."""
    folder = os.path.join(HOME, "Downloads")
    names = [n for n in os.listdir(folder) if n.lower().endswith((".cer", ".crt", ".pem"))
             and os.path.isfile(os.path.join(folder, n))]
    for name in sorted(names, key=lambda n: -os.path.getmtime(os.path.join(folder, n))):
        try:
            cert = load_cert(os.path.join(folder, name))
        except Exception:
            continue
        if cert.public_key().public_numbers() == key.public_key().public_numbers():
            return os.path.join(folder, name)
    return None


def import_all() -> None:
    ok = True
    for kind, label in KINDS.items():
        key_path, cer_path = os.path.join(KEYS, f"{kind}.key"), os.path.join(KEYS, f"{kind}.cer")
        if os.path.exists(key_path) and not os.path.exists(cer_path):
            found = find_downloaded(serialization.load_pem_private_key(open(key_path, "rb").read(), None))
            if found:
                shutil.copyfile(found, cer_path)
                print(f"{label}: using {os.path.basename(found)} from Downloads")
        if not (os.path.exists(key_path) and os.path.exists(cer_path)):
            print(f"{label}: missing {'key' if not os.path.exists(key_path) else 'certificate'}")
            ok = False
            continue
        key = serialization.load_pem_private_key(open(key_path, "rb").read(), None)
        cert = load_cert(cer_path)
        same = (cert.public_key().public_numbers() == key.public_key().public_numbers())
        cn = cert.subject.get_attributes_for_oid(NameOID.COMMON_NAME)[0].value
        if not same or not cn.startswith(label):
            print(f"{label}: certificate does not match (CN {cn!r}, key match {same})")
            ok = False
            continue
        password = secrets.token_urlsafe(24)
        enc = (serialization.PrivateFormat.PKCS12.encryption_builder().kdf_rounds(50000)
               .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC).hmac_hash(hashes.SHA1())
               .build(password.encode()))
        p12 = pkcs12.serialize_key_and_certificates(cn.encode(), key, cert, None, enc)
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "id.p12")
            with open(p, "wb") as f:
                f.write(p12)
            r = subprocess.run(["security", "import", p, "-k", KEYCHAIN, "-f", "pkcs12", "-P", password,
                                "-T", "/usr/bin/codesign", "-T", "/usr/bin/productsign",
                                "-T", "/usr/bin/productbuild", "-T", "/usr/bin/pkgbuild"],
                               capture_output=True, text=True)
        if r.returncode != 0:
            print(f"{label}: import failed: {r.stderr.strip()}")
            ok = False
            continue
        print(f"imported {cn}, expires {cert.not_valid_after_utc:%Y-%m-%d}")
        os.remove(key_path)
        os.remove(cer_path)
    if ok:
        shutil.rmtree(KEYS, ignore_errors=True)
        shutil.rmtree(CSRS, ignore_errors=True)
        print("removed the private key files and the CSR folder")
    out = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"], capture_output=True, text=True)
    for line in out.stdout.splitlines():
        if "Developer ID" in line:
            print("codesigning identity:", line.strip().split('"')[1])
    out = subprocess.run(["security", "find-identity", "-v"], capture_output=True, text=True)
    for line in out.stdout.splitlines():
        if "Developer ID Installer" in line:
            print("installer identity:", line.strip().split('"')[1])
    sys.exit(0 if ok else 1)


def ready() -> None:
    """Exit 0 when both downloaded certificates are there (to wait for them)."""
    for kind in KINDS:
        key_path = os.path.join(KEYS, f"{kind}.key")
        key = serialization.load_pem_private_key(open(key_path, "rb").read(), None)
        if not os.path.exists(os.path.join(KEYS, f"{kind}.cer")) and not find_downloaded(key):
            sys.exit(1)
    print("both certificates downloaded")


if __name__ == "__main__":
    {"csr": make_csrs, "import": import_all, "ready": ready}[sys.argv[1] if len(sys.argv) > 1 else "csr"]()
