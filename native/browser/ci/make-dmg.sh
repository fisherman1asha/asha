#!/bin/sh
# Packs "Asha Browser.app" into Asha.dmg the way the released ones look: a
# volume named Asha with the app, a link to Applications, and the previous
# release's background, window layout and volume icon when TEMPLATE is given.
# Usage: make-dmg.sh "path/to/Asha Browser.app" OUT.dmg [TEMPLATE.dmg]
set -eu
APP=$1; DMG=$2; TEMPLATE=${3:-}
WORK=$(mktemp -d)
STAGE="$WORK/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Asha Browser.app"
ln -s /Applications "$STAGE/Applications"

if [ -n "$TEMPLATE" ] && [ -f "$TEMPLATE" ]; then
  mkdir -p "$WORK/old"
  hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$WORK/old" "$TEMPLATE" >/dev/null
  for extra in .background .DS_Store .VolumeIcon.icns; do
    [ -e "$WORK/old/$extra" ] && cp -R "$WORK/old/$extra" "$STAGE/"
  done
  hdiutil detach "$WORK/old" -quiet || hdiutil detach "$WORK/old" -force -quiet
fi

# Writable first, so the volume icon flag can be set, then compressed.
size=$(( $(du -sm "$STAGE" | cut -f1) + 40 ))
hdiutil create -quiet -volname Asha -fs HFS+ -srcfolder "$STAGE" -format UDRW -size "${size}m" "$WORK/rw.dmg"
if [ -e "$STAGE/.VolumeIcon.icns" ] && command -v SetFile >/dev/null 2>&1; then
  mkdir -p "$WORK/rw"
  hdiutil attach -nobrowse -noautoopen -mountpoint "$WORK/rw" "$WORK/rw.dmg" >/dev/null
  SetFile -a C "$WORK/rw" || true
  hdiutil detach "$WORK/rw" -quiet || hdiutil detach "$WORK/rw" -force -quiet
fi
rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format ULFO -o "$DMG"
rm -rf "$WORK"
ls -l "$DMG"
