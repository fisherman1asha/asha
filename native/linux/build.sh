#!/bin/sh
# Builds Asha for Linux and packs it in dist/: a .deb for Debian and Ubuntu, and a
# .tar.gz for everything else.
#
#   native/linux/build.sh            release build and both packages
#   native/linux/build.sh --check    also runs the tests first
#
# Needs Rust, pkg-config and the WebKitGTK 6 and GTK 4 development files
# (Debian/Ubuntu: libwebkitgtk-6.0-dev libgtk-4-dev; Fedora: webkitgtk6.0-devel gtk4-devel;
# Arch: webkitgtk-6.0 gtk4).
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
DIST="$ROOT_DIR/dist"
APP_ID=io.github.fisherman1asha.Asha
VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' "$SCRIPT_DIR/Cargo.toml" | head -n 1)
ARCH=$(uname -m)

for tool in cargo pkg-config; do
  command -v "$tool" >/dev/null 2>&1 || { echo "$tool is missing" >&2; exit 1; }
done
pkg-config --exists webkitgtk-6.0 gtk4 || {
  echo "WebKitGTK 6 and GTK 4 development files are missing (Ubuntu: sudo apt install libwebkitgtk-6.0-dev libgtk-4-dev)" >&2
  exit 1
}

cd "$SCRIPT_DIR"
if [ "${1:-}" = "--check" ]; then cargo test --release; fi
cargo build --release
BIN="$SCRIPT_DIR/target/release/asha"
"$BIN" --self-test

# The icon is the Mac one, taken out of AppIcon.icns, so there is one picture to keep.
ICONS="$SCRIPT_DIR/target/icons"
rm -rf "$ICONS" && mkdir -p "$ICONS"
python3 - "$SCRIPT_DIR/../browser/AppIcon.icns" "$ICONS" <<'PY'
import struct, sys
data, out = open(sys.argv[1], "rb").read(), sys.argv[2]
sizes = {"ic07": 128, "ic08": 256, "ic09": 512}
i = 8
while i < len(data):
    kind, length = data[i:i + 4].decode("latin1"), struct.unpack(">I", data[i + 4:i + 8])[0]
    body = data[i + 8:i + length]
    if kind in sizes and body[:4] == b"\x89PNG":
        open(f"{out}/{sizes[kind]}.png", "wb").write(body)
    i += length
PY

mkdir -p "$DIST"

# A folder that runs where it is unpacked, with a script that installs it for one user.
TAR_NAME="asha-$VERSION-linux-$ARCH"
STAGE="$SCRIPT_DIR/target/$TAR_NAME"
rm -rf "$STAGE" && mkdir -p "$STAGE/icons"
cp "$BIN" "$STAGE/asha"
cp "$SCRIPT_DIR/packaging/$APP_ID.desktop" "$STAGE/"
cp "$ICONS"/*.png "$STAGE/icons/"
cat > "$STAGE/install.sh" <<'SH'
#!/bin/sh
# Installs Asha for you alone: ~/.local/bin/asha and a menu entry.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
APP_ID=io.github.fisherman1asha.Asha
mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
install -m 755 "$HERE/asha" "$HOME/.local/bin/asha"
sed "s|^Exec=asha|Exec=$HOME/.local/bin/asha|" "$HERE/$APP_ID.desktop" > "$HOME/.local/share/applications/$APP_ID.desktop"
for size in 128 256 512; do
  mkdir -p "$HOME/.local/share/icons/hicolor/${size}x${size}/apps"
  install -m 644 "$HERE/icons/$size.png" "$HOME/.local/share/icons/hicolor/${size}x${size}/apps/$APP_ID.png"
done
echo "Asha is installed. Find it in your applications, or run ~/.local/bin/asha"
SH
chmod +x "$STAGE/install.sh"
tar -C "$SCRIPT_DIR/target" -czf "$DIST/$TAR_NAME.tar.gz" "$TAR_NAME"

# The .deb: the system's WebKitGTK and GStreamer do the heavy lifting.
if command -v dpkg-deb >/dev/null 2>&1; then
  case "$ARCH" in x86_64) DEB_ARCH=amd64 ;; aarch64) DEB_ARCH=arm64 ;; *) DEB_ARCH=$ARCH ;; esac
  DEB="$SCRIPT_DIR/target/deb"
  rm -rf "$DEB" && mkdir -p "$DEB/DEBIAN" "$DEB/usr/bin" "$DEB/usr/share/applications"
  install -m 755 "$BIN" "$DEB/usr/bin/asha"
  install -m 644 "$SCRIPT_DIR/packaging/$APP_ID.desktop" "$DEB/usr/share/applications/"
  for size in 128 256 512; do
    mkdir -p "$DEB/usr/share/icons/hicolor/${size}x${size}/apps"
    install -m 644 "$ICONS/$size.png" "$DEB/usr/share/icons/hicolor/${size}x${size}/apps/$APP_ID.png"
  done
  SIZE=$(du -sk "$DEB/usr" | cut -f1)
  cat > "$DEB/DEBIAN/control" <<CONTROL
Package: asha
Version: $VERSION
Architecture: $DEB_ARCH
Maintainer: fisherman1asha <noreply@github.com>
Installed-Size: $SIZE
Depends: libwebkitgtk-6.0-4 (>= 2.42), libgtk-4-1 (>= 4.12), gstreamer1.0-plugins-good, gstreamer1.0-libav
Recommends: gstreamer1.0-plugins-bad, gstreamer1.0-gl
Section: web
Priority: optional
Homepage: https://github.com/fisherman1asha/asha
Description: A browser with a pigeon living in it
 Asha on WebKitGTK: tabs in a sidebar, a pigeon on the start page, ad and
 tracker blocking, reader mode, keyboard labels for every link, eleven themes
 and one folder, ~/Asha, for everything you customise.
CONTROL
  dpkg-deb --root-owner-group --build "$DEB" "$DIST/asha_${VERSION}_${DEB_ARCH}.deb" >/dev/null
fi

echo "Built:"
ls -lh "$DIST"
