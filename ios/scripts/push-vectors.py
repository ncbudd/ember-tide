"""Writes EmberKit's test messages: what the server really sends an iPhone, encrypted for a phone whose keys are fixed.

    cd core && python ../ios/scripts/push-vectors.py        (writes ios/EmberKit/Tests/EmberKitTests/Fixtures/push-vectors.json)

The messages go through the server's own Notifier.push() and webpush.encrypt(); only the time, the sender's key and the
salts are fixed, so the file is the same every time. The keys in it belong to nobody: they are made from the words below.
"""
import ast
import asyncio
import base64
import hashlib
import json
import sys
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric import ec

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "core"))
from embertide import notify, webpush                                    # noqa: E402
from embertide.notify import Action, Message                            # noqa: E402

OUT = Path(__file__).resolve().parents[1] / "EmberKit/Tests/EmberKitTests/Fixtures/push-vectors.json"
NOW = 1_798_772_400                                                      # 2027-01-01 03:00 UTC
ENDS = NOW + 9 * 3600


def b64u(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def made_up(words: str) -> bytes:
    return hashlib.sha256(f"Ember & Tide test: {words}".encode()).digest()


def key(words: str) -> ec.EllipticCurvePrivateKey:
    return ec.derive_private_key(int.from_bytes(made_up(words), "big"), ec.SECP256R1())


def raw(k: ec.EllipticCurvePrivateKey) -> bytes:
    return k.private_numbers().private_value.to_bytes(32, "big")


def public(k: ec.EllipticCurvePrivateKey) -> str:
    n = k.public_key().public_numbers()
    return b64u(b"\x04" + n.x.to_bytes(32, "big") + n.y.to_bytes(32, "big"))


CARE = [Action("It's done", "care_done", ref="tablets"), Action("Remind me next week", "care_later", ref="tablets")]
FEEL = [Action("Too cold", "feel_cold"), Action("Just right", "feel_right"), Action("Too warm", "feel_warm")]
MESSAGES = {
    "left_on": Message("left_on", "Your side is still on", "Nobody has been in it for 20 minutes.", "p1", [Action("Turn it off", "manual_off")]),
    "away_precool": Message("away_precool", "Pre-conditioning is due, but you're not home", "Left's side would start now. What should it do?", "p1",
                            [Action("Wait an hour", "pause", 60), Action("Off tonight", "skip"), Action("Start anyway", "start_now")]),
    "morning": Message("morning", "Good morning", "7 h 40 min asleep.", "p1", FEEL, priority=2, link=notify.REVIEW_PAGE),
    "morning_update": Message("morning", "Good morning", "7 h 40 min asleep. Your night is reviewed.", "p1", FEEL, priority=2,
                              link=notify.REVIEW_PAGE, update=True),
    "review": Message("review", "Your night, reviewed", "A calm night.", "p1",
                      [Action("Read review", notify.OPEN_ACT, ref=notify.REVIEW_PAGE), Action("Not now", "card_later", ref="review-2026-12-31")], priority=2),
    "pet_live": Message("pet_live", "Is that you in bed, or Biscuit?", "", "p1",
                        [Action("It's Biscuit", "pet_yes", ref="a1b2c3"), Action("It's me", "pet_me", ref="a1b2c3")], priority=4),
    "away_check": Message("away_check", "Were you away last night?", "", "p1",
                          [Action("Away a few days", "away_away", ref="2026-12-31"), Action("Just that night", "away_night", ref="2026-12-31"),
                           Action("I was home", "away_home", ref="2026-12-31")]),
    "maintenance": Message("maintenance", "Purification tablets are due", "Every three months.", "p1", CARE, priority=2),
    "leak": Message("leak", "Water under the bed?", "The leak sensor is wet. Everything is off.", None, priority=5),
    "other_person": Message("left_on", "Your side is still on", "Right, your side is on.", "p2", [Action("Turn it off", "manual_off")]),
    "long": Message("digest", "A very long week ☾ – \"quoted\"", "Every night of it, with all there is to say. 🌙 " * 120, "p1"),
}


async def sealed(name: str, m: Message) -> dict:
    n = notify.Notifier.__new__(notify.Notifier)
    n.demo = False
    got: dict = {}

    async def phone(pid, d, m, body):
        got["e"] = b64u(body)
        return True

    n._push_phone = phone
    n._link = lambda pid, m: notify.link_for(m.link, m.kind, True)
    n._night_end = lambda pid: ENDS
    n.c = type("C", (), {"clock": type("K", (), {"now_ts": staticmethod(lambda: NOW)})})
    encrypt = webpush.encrypt

    def fixed(plain, p256dh, auth):
        got["plain"] = plain.decode()
        return encrypt(plain, p256dh, auth, salt=made_up(f"salt {name}")[:16], private_key=key("server"))

    webpush.encrypt = fixed
    try:
        await n.push(m.person or "p1", {"kind": "apns", "p256dh": public(key("phone")), "auth": b64u(made_up("auth")[:16])}, m)
    finally:
        webpush.encrypt = encrypt
    return {"name": name, "e": got["e"], "plain": got["plain"]}


def buttons() -> list:
    """Every button notify.py writes with words of its own: [what it says, what it does]."""
    tree = ast.parse(Path(notify.__file__).read_text(encoding="utf-8"))
    found = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Call) and getattr(node.func, "id", "") == "Action" and len(node.args) >= 2:
            said = [a.value if isinstance(a, ast.Constant) else getattr(notify, getattr(a, "id", ""), None) for a in node.args[:2]]
            if all(isinstance(x, str) for x in said):
                found.add(tuple(said))
    return sorted(map(list, found))


def main() -> None:
    notify.time = type("T", (), {"time": staticmethod(lambda: NOW)})
    out = {
        "phone": {"secret": b64u(raw(key("phone"))), "auth": b64u(made_up("auth")[:16]), "p256dh": public(key("phone"))},
        "now": NOW, "ends": ENDS,
        "messages": [asyncio.run(sealed(name, m)) for name, m in MESSAGES.items()],
        "buttons": buttons(),
    }
    OUT.write_text(json.dumps(out, indent=1, ensure_ascii=True) + "\n", encoding="utf-8", newline="\n")
    print(f"{len(out['messages'])} messages, {len(out['buttons'])} buttons -> {OUT}")


if __name__ == "__main__":
    main()
