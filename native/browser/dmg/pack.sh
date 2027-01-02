#!/bin/sh
# pack.sh <Asha Browser.app> <куда.dmg> : красивый dmg со стрелкой в «Программы».
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
TOOLS=$(mktemp -d)
trap 'rm -rf "$TOOLS"' EXIT
/usr/bin/unzip -q "$HERE/tools.zip" -d "$TOOLS"
codesign --verify --deep "$1"
PYTHONPATH="$TOOLS" /usr/bin/python3 -m dmgbuild -s "$HERE/settings.py" -D here="$HERE" -D app="$1" "Asha" "$2.new.dmg"
hdiutil verify -quiet "$2.new.dmg"
mv -f "$2.new.dmg" "$2"
