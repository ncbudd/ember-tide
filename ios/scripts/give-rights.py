#!/usr/bin/env python3
"""Writes each part's rights (its entitlements) into an archive that was built without signing:
`give-rights.py <.xcarchive> <TEAMID>`, from the folder ios/ after `xcodegen generate`.

Xcode signs an archive with a development certificate, and for that Apple wants a registered iPhone and a registered
watch. An upload to the App Store needs neither, so the archive is built unsigned and gets a signature without a
certificate here. Exporting it for the App Store then puts Apple's in its place and keeps the rights it finds."""
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

# the innermost first: a signature covers what is inside
PARTS = [
    ("Watch/EmberTideWatch.app/PlugIns/EmberTideWatchWidgets.appex", "WatchWidgets/EmberTideWatchWidgets.entitlements"),
    ("Watch/EmberTideWatch.app", "Watch/EmberTideWatch.entitlements"),
    ("PlugIns/EmberTideWidgets.appex", "Widgets/EmberTideWidgets.entitlements"),
    ("PlugIns/EmberTideNotifications.appex", "Notifications/EmberTideNotifications.entitlements"),
    ("", "App/EmberTide.entitlements"),
]


def filled_in(value, team: str):
    if isinstance(value, str):
        return value.replace("$(AppIdentifierPrefix)", f"{team}.")
    if isinstance(value, list):
        return [filled_in(v, team) for v in value]
    return value


def main(archive: Path, team: str) -> None:
    app = next((archive / "Products/Applications").glob("*.app"))
    for part, source in PARTS:
        rights = {k: filled_in(v, team) for k, v in plistlib.loads(Path(source).read_bytes()).items()}
        if "aps-environment" in rights:
            rights["aps-environment"] = "production"            # TestFlight and the App Store; "development" is for Xcode
        if "$(" in str(rights):
            sys.exit(f"{source}: something in it was not filled in")
        with tempfile.NamedTemporaryFile(suffix=".plist") as f:
            f.write(plistlib.dumps(rights))
            f.flush()
            subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", f.name, "--generate-entitlement-der",
                            str(app / part)], check=True)
        print(f"{(app / part).name}: {', '.join(sorted(rights))}")


if __name__ == "__main__":
    main(Path(sys.argv[1]), sys.argv[2])
