#!/usr/bin/env python3
"""The few things ios-release.yml asks of App Store Connect itself, with the same key Xcode uses.

    appstore.py certificates               prints the ids of the development certificates, one to a line
    appstore.py revoke-new <file of ids>   revokes those made since that list was written

Xcode signs the archive with a development certificate. On a Mac that is thrown away after every run it finds none and
makes a new one each time, and an account may only have a few: so the one a run made goes again at its end. (The upload
itself is signed by Apple with a certificate that stays with Apple.)

Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_FILE in the environment. Nothing secret is printed."""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def raw_signature(der: bytes) -> bytes:
    """openssl writes two numbers in DER; the sign-in wants them as 32 bytes each, one after the other."""
    at, numbers = 2 if der[1] < 0x80 else 3, []
    for _ in range(2):
        length = der[at + 1]
        numbers.append(int.from_bytes(der[at + 2:at + 2 + length], "big").to_bytes(32, "big"))
        at += 2 + length
    return b"".join(numbers)


def sign_in() -> str:
    now = int(time.time())
    head = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}
    body = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    text = ".".join(b64(json.dumps(part).encode()) for part in (head, body))
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", os.environ["ASC_KEY_FILE"]], input=text.encode(),
                         capture_output=True, check=True).stdout
    return f"{text}.{b64(raw_signature(der))}"


def ask(method: str, path: str) -> dict:
    request = urllib.request.Request(API + path, method=method, headers={"Authorization": f"Bearer {sign_in()}"})
    try:
        with urllib.request.urlopen(request, timeout=30) as answer:
            return json.loads(answer.read() or b"{}")
    except urllib.error.HTTPError as e:
        problem = (json.loads(e.read() or b"{}").get("errors") or [{}])[0]
        sys.exit(f"App Store Connect said {e.code}: {problem.get('title', '')}. {problem.get('detail', '')}")


def development_certificates() -> list[str]:
    found = ask("GET", "/certificates?filter[certificateType]=DEVELOPMENT,IOS_DEVELOPMENT&limit=200")
    return [c["id"] for c in found.get("data", [])]


if __name__ == "__main__":
    if sys.argv[1:] == ["certificates"]:
        print("\n".join(development_certificates()))
    elif len(sys.argv) == 3 and sys.argv[1] == "revoke-new":
        with open(sys.argv[2], encoding="utf-8") as f:
            before = set(f.read().split())
        new = [c for c in development_certificates() if c not in before]
        for c in new:
            ask("DELETE", f"/certificates/{c}")
        print(f"{len(new)} development certificate(s) of this run revoked")
    else:
        sys.exit(__doc__)
