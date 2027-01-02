#!/usr/bin/env python3
"""Looks over a release build the way App Store Connect does when one is uploaded:
`check-release.py <.xcarchive or folder of an unpacked .ipa> [TEAMID]`. With a team also the rights of each part, and in
an unpacked .ipa who signed it.

Everything here has turned uploads away before: a bundle without an icon, a privacy manifest or a version that matches
its app, a watch app for only some watches, a permission without its sentence. Also that nothing of the test builds is
left in it. Prints what it finds and ends with 1 when something has to be fixed."""
import plistlib
import re
import subprocess
import sys
from pathlib import Path

problems: list[str] = []


def check(ok: bool, what: str) -> None:
    print(("  ok    " if ok else "  WRONG ") + what)
    if not ok:
        problems.append(what)


def run(*command: str) -> str:
    return subprocess.run(command, capture_output=True, text=True, errors="replace").stdout


def info(bundle: Path) -> dict:
    return plistlib.loads((bundle / "Info.plist").read_bytes())


def main(build_at: Path, team: str | None) -> None:
    for_store = (build_at / "Payload").exists()
    app = next((build_at / ("Payload" if for_store else "Products/Applications")).glob("*.app"))
    widgets, notifications = app / "PlugIns/EmberTideWidgets.appex", app / "PlugIns/EmberTideNotifications.appex"
    watch = app / "Watch/EmberTideWatch.app"
    watch_widgets = watch / "PlugIns/EmberTideWatchWidgets.appex"
    bundles = {app: "app.embertide", widgets: "app.embertide.widgets", notifications: "app.embertide.notifications",
               watch: "app.embertide.watchkitapp", watch_widgets: "app.embertide.watchkitapp.widgets"}

    found = {p for p in app.rglob("*") if p.suffix in (".app", ".appex")} | {app}
    check(found == set(bundles), f"the app holds its four parts and nothing else: {sorted(p.name for p in found)}")
    main_info = info(app)
    version, build = main_info["CFBundleShortVersionString"], main_info["CFBundleVersion"]
    print(f"version {version}, build {build}, made with {main_info.get('DTXcode')} for {main_info.get('DTSDKName')}")

    for bundle, name in bundles.items():
        print(f"\n{bundle.relative_to(app.parent)}")
        if not bundle.exists():
            check(False, "is missing")
            continue
        i = info(bundle)
        on_watch = watch in (bundle, *bundle.parents)
        check(i["CFBundleIdentifier"] == name, f"is called {name}")
        check((i["CFBundleShortVersionString"], i["CFBundleVersion"]) == (version, build), "has the app's version and build number")
        check(bool(re.fullmatch(r"\d+(\.\d+){0,2}", i["CFBundleShortVersionString"])), "the version is made of numbers")
        check(i["MinimumOSVersion"] == ("10.0" if on_watch else "17.0"), f"runs from {i['MinimumOSVersion']}")

        manifest = bundle / "PrivacyInfo.xcprivacy"
        check(manifest.exists() and plistlib.loads(manifest.read_bytes()).get("NSPrivacyTracking") is False, "has its privacy manifest")

        binary = bundle / i["CFBundleExecutable"]
        kinds = set(run("lipo", "-archs", str(binary)).split())
        check(kinds == ({"arm64", "arm64_32"} if on_watch else {"arm64"}), f"is built for {sorted(kinds)}")
        words = run("strings", "-a", str(binary))
        left = sorted(set(re.findall(r"^-{0,2}et-[a-z-]+$", words, re.M)))
        check(not left, f"has no switch of the test builds {left or ''}")
        check("127.0.0.1:87" not in words, "knows no test server")

        if bundle in (app, watch):
            check("AppIcon" in str(i.get("CFBundleIcons", "")) + str(i.get("CFBundleIconName", "")), "has its icon")
            check((bundle / "Assets.car").exists(), "has its pictures")
            check(i.get("ITSAppUsesNonExemptEncryption") is False, "answers the question about encryption")
        if not team:
            continue
        rights = plistlib.loads(run("codesign", "-d", "--entitlements", "-", "--xml", str(bundle)).encode() or b"<plist><dict/></plist>")
        groups = rights.get("keychain-access-groups", [])
        check(bool(groups) and all(g.startswith(f"{team}.app.embertide") for g in groups), f"its Keychain groups are the team's: {groups}")
        group = i.get("ETSharedKeychainGroup")
        if group is not None:
            check(group in groups, f"may open the group it looks in: {group}")
        check(not rights.get("get-task-allow"), "can't be opened by a debugger")
        if bundle == app:
            for right in ("com.apple.developer.healthkit", "com.apple.developer.healthkit.background-delivery",
                          "com.apple.developer.usernotifications.time-sensitive"):
                check(rights.get(right) is True, f"is allowed {right}")
            check(rights.get("aps-environment") == "production", "gets its notifications from Apple's real service")
        if for_store:
            check(rights.get("application-identifier") == f"{team}.{name}", "is signed as itself")
            check((bundle / "embedded.mobileprovision").exists(), "has Apple's permission inside")
            about = subprocess.run(["codesign", "-dvv", str(bundle)], capture_output=True, text=True).stderr
            check("Authority=Apple Distribution" in about or "Authority=iPhone Distribution" in about, "is signed for the App Store")
            check(subprocess.run(["codesign", "--verify", "--strict", str(bundle)], capture_output=True).returncode == 0, "its signature holds")

    print("\nThe app itself")
    i = main_info
    check(sorted(i["UIDeviceFamily"]) == [1, 2], "is for iPhone and iPad")
    check(len(i.get("UISupportedInterfaceOrientations~ipad", [])) == 4, "turns every way on an iPad")
    check("UILaunchScreen" in i, "has a launch screen")
    for key in ("NSHealthShareUsageDescription", "NSHealthUpdateUsageDescription", "NSLocalNetworkUsageDescription"):
        check(len(i.get(key, "")) > 30, f"says why: {key}")
    asks = sorted(k for k in i if k.endswith("UsageDescription"))
    check(len(asks) == 3, f"asks for nothing else: {asks}")
    linked = run("otool", "-L", str(app / i["CFBundleExecutable"]))
    private = re.findall(r"/System/Library/PrivateFrameworks/\S+", linked)
    check(not private, f"uses no private framework {private or ''}")
    size = sum(p.stat().st_size for p in app.rglob("*") if p.is_file())
    print(f"  {size / 1e6:.1f} MB before the App Store makes it smaller")

    print("\n" + (f"{len(problems)} to fix:\n  " + "\n  ".join(problems) if problems else "Nothing to fix."))
    sys.exit(bool(problems))


if __name__ == "__main__":
    main(Path(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else None)
