#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
APP_DIR="$ROOT_DIR/Asha Browser.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$SCRIPT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
mkdir -p "$RESOURCES_DIR/translate"
cp "$SCRIPT_DIR/translate/translate.js" "$RESOURCES_DIR/translate/"
mkdir -p "$RESOURCES_DIR/reader"
cp "$SCRIPT_DIR/reader/Readability.js" "$SCRIPT_DIR/reader/article.js" "$SCRIPT_DIR/reader/extract.js" "$RESOURCES_DIR/reader/"
rm -rf "$RESOURCES_DIR/reader/ReaderBlocks.mlmodelc"
cp -R "$SCRIPT_DIR/reader/ReaderBlocks.mlmodelc" "$RESOURCES_DIR/reader/"
mkdir -p "$RESOURCES_DIR/music"
cp "$SCRIPT_DIR/music/music.html" "$SCRIPT_DIR/music/music.js" "$SCRIPT_DIR/music/stage.html" "$RESOURCES_DIR/music/"
mkdir -p "$RESOURCES_DIR/control"
cp "$SCRIPT_DIR/control/engine.js" "$SCRIPT_DIR/control/ubivator.js" "$SCRIPT_DIR/control/card.js" "$SCRIPT_DIR/control/care.js" "$SCRIPT_DIR/control/view.js" "$SCRIPT_DIR/control/panel.html" "$RESOURCES_DIR/control/"
rm -rf "$RESOURCES_DIR/worlds"
cp -R "$SCRIPT_DIR/worlds" "$RESOURCES_DIR/worlds"
rm -rf "$RESOURCES_DIR/worlds/source"
mkdir -p "$RESOURCES_DIR/pigeon"
cp "$SCRIPT_DIR/pigeon/letters.html" "$SCRIPT_DIR/pigeon/address.js" "$SCRIPT_DIR/pigeon/address.m4a" "$RESOURCES_DIR/pigeon/"
mkdir -p "$RESOURCES_DIR/adblock"
cp "$SCRIPT_DIR/adblock/rules.json.deflate" "$RESOURCES_DIR/adblock/"
mkdir -p "$RESOURCES_DIR/chrome"
cp "$SCRIPT_DIR/chrome/chrome.html" "$SCRIPT_DIR/chrome/chrome.css" "$SCRIPT_DIR/chrome/chrome.js" "$RESOURCES_DIR/chrome/"
# Designs that ship with the browser, listed next to the person's own.
rm -rf "$RESOURCES_DIR/chrome/designs"
if [ -d "$SCRIPT_DIR/chrome/designs" ]; then cp -R "$SCRIPT_DIR/chrome/designs" "$RESOURCES_DIR/chrome/"; fi

# The page scripts are JavaScript inside Swift strings: a typo there would
# only show up as a silently missing feature, so their syntax is checked here.
if command -v node >/dev/null 2>&1; then
  python3 - "$SCRIPT_DIR/AshaMusicScript.swift" <<'PY' | node --check --input-type=commonjs
import re, sys
text = open(sys.argv[1]).read()
print(re.search(r'#"""\n(.*?)\n\s*"""#', text, re.S).group(1))
PY
fi

# Blink (Chromium through CEF) builds in when fetch-cef.sh has put CEF in
# vendor/cef; without it Asha is WebKit alone and Blink reports unavailable.
CEF_DIR="$SCRIPT_DIR/vendor/cef"
CEF_WRAPPER="$CEF_DIR/build/libcef_dll_wrapper/libcef_dll_wrapper.a"
OBJ_DIR="$ROOT_DIR/.asha-build/blink"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
mkdir -p "$OBJ_DIR"
BLINK_FLAGS="-x objective-c++ -std=c++20 -fobjc-arc -fno-exceptions -fno-rtti -O2 -DNDEBUG -arch arm64 -mmacosx-version-min=13.0"
if [ -f "$CEF_WRAPPER" ]; then
  HAS_CEF=1
  BLINK_FLAGS="$BLINK_FLAGS -DASHA_HAS_CEF=1 -DCEF_USE_SANDBOX -I$CEF_DIR"
  BLINK_LINK="$CEF_WRAPPER"
else
  HAS_CEF=0
  BLINK_LINK=""
fi
# shellcheck disable=SC2086
xcrun clang++ $BLINK_FLAGS -c "$SCRIPT_DIR/blink/AshaBlink.mm" -o "$OBJ_DIR/AshaBlink.o"

# Each file's compiled half is kept, so the next build compiles only what changed.
SWIFT_DIR="$ROOT_DIR/.asha-build/swift"
mkdir -p "$SWIFT_DIR"
python3 - "$SCRIPT_DIR" "$SWIFT_DIR" <<'PY'
import json, os, sys
source, out = sys.argv[1:]
files = {"": {"swift-dependencies": out + "/AshaBrowser.swiftdeps"}}
for name in sorted(os.listdir(source)):
    if name.endswith(".swift"):
        base = out + "/" + name[:-6]
        files[source + "/" + name] = {"object": base + ".o", "swift-dependencies": base + ".swiftdeps", "dependencies": base + ".d"}
text = json.dumps(files, indent=1)
path = out + "/files.json"
# Left alone when nothing changed: a new map would mean a full build.
if not os.path.exists(path) or open(path).read() != text:
    open(path, "w").write(text)
PY

xcrun swiftc \
  -incremental -output-file-map "$SWIFT_DIR/files.json" -module-name AshaBrowser \
  "$SCRIPT_DIR/AshaBrowser.swift" \
  "$SCRIPT_DIR/AshaTheme.swift" \
  "$SCRIPT_DIR/AshaPopup.swift" \
  "$SCRIPT_DIR/AshaLocalization.swift" \
  "$SCRIPT_DIR/AshaChrome.swift" \
  "$SCRIPT_DIR/AshaFind.swift" \
  "$SCRIPT_DIR/AshaProgressBar.swift" \
  "$SCRIPT_DIR/AshaPrivacy.swift" \
  "$SCRIPT_DIR/AshaTranslation.swift" \
  "$SCRIPT_DIR/AshaReader.swift" \
  "$SCRIPT_DIR/AshaReaderCheck.swift" \
  "$SCRIPT_DIR/AshaReaderJudge.swift" \
  "$SCRIPT_DIR/AshaQuietModel.swift" \
  "$SCRIPT_DIR/AshaCage.swift" \
  "$SCRIPT_DIR/AshaChatModels.swift" \
  "$SCRIPT_DIR/AshaPair.swift" \
  "$SCRIPT_DIR/AshaPairMac.swift" \
  "$SCRIPT_DIR/AshaPageNews.swift" \
  "$SCRIPT_DIR/AshaReport.swift" \
  "$SCRIPT_DIR/AshaUpdate.swift" \
  "$SCRIPT_DIR/AshaFastFullscreen.swift" \
  "$SCRIPT_DIR/AshaContentBlocker.swift" \
  "$SCRIPT_DIR/AshaSessionStore.swift" \
  "$SCRIPT_DIR/AshaSpaces.swift" \
  "$SCRIPT_DIR/AshaSessionCookies.swift" \
  "$SCRIPT_DIR/AshaPasskeys.swift" \
  "$SCRIPT_DIR/AshaPasswordStore.swift" \
  "$SCRIPT_DIR/AshaPasswordAutofill.swift" \
  "$SCRIPT_DIR/AshaPasswordsPage.swift" \
  "$SCRIPT_DIR/AshaResourcePressure.swift" \
  "$SCRIPT_DIR/AshaHistoryStore.swift" \
  "$SCRIPT_DIR/AshaHistoryPage.swift" \
  "$SCRIPT_DIR/AshaBookmarkStore.swift" \
  "$SCRIPT_DIR/AshaBookmarksUI.swift" \
  "$SCRIPT_DIR/AshaSelection.swift" \
  "$SCRIPT_DIR/AshaNavigation.swift" \
  "$SCRIPT_DIR/AshaSiteIdentity.swift" \
  "$SCRIPT_DIR/AshaEngine.swift" \
  "$SCRIPT_DIR/AshaAgent.swift" \
  "$SCRIPT_DIR/AshaPageFilter.swift" \
  "$SCRIPT_DIR/AshaChat.swift" \
  "$SCRIPT_DIR/AshaChatPanel.swift" \
  "$SCRIPT_DIR/AshaChatAPI.swift" \
  "$SCRIPT_DIR/AshaChatMemory.swift" \
  "$SCRIPT_DIR/AshaPigeon.swift" \
  "$SCRIPT_DIR/AshaLetters.swift" \
  "$SCRIPT_DIR/AshaExtensions.swift" \
  "$SCRIPT_DIR/AshaUserScripts.swift" \
  "$SCRIPT_DIR/AshaSettingsFile.swift" \
  "$SCRIPT_DIR/AshaGlobalKeys.swift" \
  "$SCRIPT_DIR/AshaUserFolder.swift" \
  "$SCRIPT_DIR/AshaWatchers.swift" \
  "$SCRIPT_DIR/AshaKeyboardNav.swift" \
  "$SCRIPT_DIR/AshaDocuments.swift" \
  "$SCRIPT_DIR/AshaWakeWord.swift" "$SCRIPT_DIR/AshaPhoneSync.swift" \
  "$SCRIPT_DIR/AshaVoice.swift" \
  "$SCRIPT_DIR/AshaTutorial.swift" \
  "$SCRIPT_DIR/AshaSystemGuards.swift" \
  "$SCRIPT_DIR/AshaPictureInPicture.swift" \
  "$SCRIPT_DIR/AshaFlags.swift" \
  "$SCRIPT_DIR/AshaAddressSuggestions.swift" \
  "$SCRIPT_DIR/AshaChromeStyles.swift" \
  "$SCRIPT_DIR/AshaCommandPalette.swift" \
  "$SCRIPT_DIR/AshaKeyboardSounds.swift" \
  "$SCRIPT_DIR/AshaChromeImages.swift" \
  "$SCRIPT_DIR/AshaMusicScript.swift" \
  "$SCRIPT_DIR/AshaMusicLibrary.swift" \
  "$SCRIPT_DIR/AshaControl.swift" \
  "$SCRIPT_DIR/AshaControlStore.swift" \
  "$SCRIPT_DIR/AshaMusicPanel.swift" \
  "$SCRIPT_DIR/AshaMusicScene.swift" \
  "$SCRIPT_DIR/AshaLyrics.swift" \
  "$SCRIPT_DIR/AshaStage.swift" \
  "$SCRIPT_DIR/AshaVibeCut.swift" \
  "$SCRIPT_DIR/AshaHello.swift" \
  "$SCRIPT_DIR/AshaCare.swift" \
  "$SCRIPT_DIR/AshaLookalike.swift" \
  "$SCRIPT_DIR/AshaMods.swift" \
  "$SCRIPT_DIR/AshaSongEar.swift" \
  "$SCRIPT_DIR/AshaAudioTap.swift" \
  "$SCRIPT_DIR/AshaImport.swift" \
  "$SCRIPT_DIR/AshaChromeTabs.swift" \
  "$SCRIPT_DIR/AshaDownloads.swift" \
  "$SCRIPT_DIR/AshaMigration.swift" \
  "$SCRIPT_DIR/AshaReset.swift" \
  "$SCRIPT_DIR/AshaClean.swift" \
  "$SCRIPT_DIR/AshaShortcuts.swift" \
  -O \
  -target arm64-apple-macos13.0 \
  -framework AppKit \
  -framework WebKit \
  -framework Security \
  -framework LocalAuthentication \
  -framework CoreML \
  -framework Network \
  -framework SwiftUI \
  -framework NaturalLanguage \
  -framework AVFoundation \
  -framework CoreAudio \
  -framework AudioToolbox \
  -Xlinker -weak_framework -Xlinker Translation \
  -import-objc-header "$SCRIPT_DIR/blink/AshaBlink.h" \
  "$OBJ_DIR/AshaBlink.o" $BLINK_LINK -lc++ \
  -o "$MACOS_DIR/AshaBrowser"

if [ "$HAS_CEF" = 1 ]; then
  # shellcheck disable=SC2086
  xcrun clang++ $BLINK_FLAGS -c "$SCRIPT_DIR/blink/AshaBlinkHelper.mm" -o "$OBJ_DIR/AshaBlinkHelper.o"
  xcrun clang++ -arch arm64 -mmacosx-version-min=13.0 "$OBJ_DIR/AshaBlinkHelper.o" "$CEF_WRAPPER" -lc++ -o "$OBJ_DIR/AshaBrowser Helper"
  mkdir -p "$FRAMEWORKS_DIR"
  rsync -a --delete "$CEF_DIR/Release/Chromium Embedded Framework.framework" "$FRAMEWORKS_DIR/"
  codesign --force --sign - "$FRAMEWORKS_DIR/Chromium Embedded Framework.framework" >/dev/null 2>&1
  # Chromium starts each kind of process from its own helper app.
  for kind in "" " (GPU)" " (Renderer)" " (Plugin)" " (Alerts)"; do
    name="AshaBrowser Helper$kind"
    id=$(printf '%s' "$kind" | tr -d ' ()' | tr '[:upper:]' '[:lower:]')
    helper="$FRAMEWORKS_DIR/$name.app"
    mkdir -p "$helper/Contents/MacOS"
    cp "$OBJ_DIR/AshaBrowser Helper" "$helper/Contents/MacOS/$name"
    sed -e "s/@NAME@/$name/g" -e "s/@ID_SUFFIX@/${id:+.$id}/g" "$SCRIPT_DIR/blink/HelperInfo.plist" > "$helper/Contents/Info.plist"
    codesign --force --sign - "$helper" >/dev/null 2>&1
  done
else
  rm -rf "$FRAMEWORKS_DIR"
fi

# Generated from the site's icon.svg by make-icon.swift.
cp "$SCRIPT_DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

codesign --force --sign - "$APP_DIR"
printf '%s\n' "$APP_DIR"
