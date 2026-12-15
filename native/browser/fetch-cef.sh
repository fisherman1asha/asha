#!/bin/sh
# Downloads Chromium Embedded Framework for Asha's Blink engine into
# native/browser/vendor/cef and builds its C++ wrapper. Without it, build.sh
# builds Asha with WebKit alone.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
VENDOR="$SCRIPT_DIR/vendor"
NAME="cef_binary_156.0.34+g69a489b+chromium-156.0.8078.129_macosarm64_minimal"
SHA1="6403eee9228056869299b493835e4db73e30bcfa"

mkdir -p "$VENDOR"
if [ ! -f "$VENDOR/cef/include/cef_version.h" ] || ! grep -q "156.0.34+g69a489b" "$VENDOR/cef/include/cef_version.h"; then
  ARCHIVE="$VENDOR/$NAME.tar.xz"
  curl -fL --progress-bar -o "$ARCHIVE" "https://cef-builds.spotifycdn.com/$(printf '%s' "$NAME" | sed 's/+/%2B/g').tar.xz"
  echo "$SHA1  $ARCHIVE" | shasum -a 1 -c -
  rm -rf "$VENDOR/cef" "$VENDOR/$NAME"
  tar -xf "$ARCHIVE" -C "$VENDOR"
  mv "$VENDOR/$NAME" "$VENDOR/cef"
  rm "$ARCHIVE"
fi
cmake -G Ninja -DCMAKE_BUILD_TYPE=Release -DPROJECT_ARCH=arm64 -S "$VENDOR/cef" -B "$VENDOR/cef/build" >/dev/null
ninja -C "$VENDOR/cef/build" libcef_dll_wrapper
