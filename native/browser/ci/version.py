"""Decides whether this commit is a new Asha release.

Reads the version from native/browser/Info.plist and the version that the
site's latest.json announces (the file the updater inside Asha reads).
Prints key=value lines for $GITHUB_OUTPUT:
  version=0.3.1  tag=v0.3.1  release=true|false  reason=...
A release happens only when the app's version is newer than the announced one
and the major number did not jump (0.x -> 1.0 must be asked for on purpose).
Usage: python3 version.py Info.plist latest.json [allow_major]
"""
import json, plistlib, re, sys

def parse(text):
    if not re.fullmatch(r"\d+(\.\d+){0,2}", text):
        raise SystemExit(f"version {text!r} is not like 0.3 or 0.3.1")
    parts = [int(p) for p in text.split(".")]
    return parts + [0] * (3 - len(parts))

plist, latest_path = sys.argv[1], sys.argv[2]
allow_major = len(sys.argv) > 3 and sys.argv[3] == "true"
version = plistlib.load(open(plist, "rb"))["CFBundleShortVersionString"]
new = parse(version)
try:
    announced = json.load(open(latest_path))["tag_name"].lstrip("v")
except (OSError, ValueError, KeyError):
    announced = "0"
old = parse(announced)

release, reason = False, ""
if new <= old:
    reason = f"Info.plist says {version}, the site already announces {announced}: nothing to release"
elif new[0] != old[0] and not allow_major:
    reason = f"{announced} -> {version} changes the first number; run the workflow by hand with allow_major to release it"
else:
    release, reason = True, f"{announced} -> {version}"
print(f"version={version}")
print(f"tag=v{version}")
print(f"announced={announced}")
print(f"release={'true' if release else 'false'}")
print(f"reason={reason}")
