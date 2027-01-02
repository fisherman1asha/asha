#!/bin/sh
# Downloads the extensions in extensions.tsv from the Chrome Web Store into
# <folder>/<id>, unpacked. They are not kept in the repository.
set -u
LIST=$(dirname "$0")/extensions.tsv
DEST=${1:?folder}
mkdir -p "$DEST"
grep -v '^#' "$LIST" | while IFS="$(printf '\t')" read -r key id name; do
  [ -n "$id" ] || continue
  crx="$DEST/$id.crx"
  if curl -fsSL -A "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36" -o "$crx" \
      "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0.7339.0&acceptformat=crx2,crx3&x=id%3D$id%26uc"; then
    rm -rf "$DEST/$id"; mkdir -p "$DEST/$id"
    # A .crx is a zip with a signed header in front ("Cr24", version, header
    # length); the zip starts right after it.
    python3 -I -c '
import io, struct, sys, zipfile
data = open(sys.argv[1], "rb").read()
if data[:4] == b"Cr24":
    version, size = struct.unpack("<II", data[4:12])
    data = data[12 + size:] if version == 3 else data[16 + size + struct.unpack("<I", data[12:16])[0]:]
zipfile.ZipFile(io.BytesIO(data)).extractall(sys.argv[2])
' "$crx" "$DEST/$id" 2>/dev/null || unzip -qq -o "$crx" -d "$DEST/$id" 2>/dev/null
    if [ -f "$DEST/$id/manifest.json" ]; then echo "ok   $key ($name)"; else echo "FAIL $key: not a zip"; fi
  else
    echo "FAIL $key: download"
  fi
done
