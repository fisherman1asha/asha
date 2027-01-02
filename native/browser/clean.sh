#!/bin/sh
# Makes "Asha Clean.app" next to the built Asha: the same program under another
# identifier, with nothing of the user's in it. See AshaClean.swift.
set -eu
FROM=$1; TO=$2
P="$TO/Contents/Info.plist"; PB=/usr/libexec/PlistBuddy
ditto "$FROM" "$TO"
$PB -c "Set :CFBundleIdentifier app.asha.browser.clean" "$P"
# It must never be offered as the browser for links and files.
$PB -c "Delete :CFBundleURLTypes" "$P"
$PB -c "Delete :CFBundleDocumentTypes" "$P"
codesign --force --sign - "$TO"
