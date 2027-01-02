#!/bin/sh
# Builds the test runner, downloads the 20 extensions, and runs them twice:
# as WebKit runs them in Asha today, and with the shim. Needs macOS 15.4+.
#   run.sh <out-folder> [only-key]
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SHIM="$HERE/.."
OUT=$(mkdir -p "${1:?out folder}" && CDPATH= cd -- "$1" && pwd)
ONLY=${2:-}
WORK="${TMPDIR:-/tmp}/asha-ext-tests"
mkdir -p "$WORK"

xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos15.4" \
  "$SHIM/AshaExtShim.swift" "$SHIM/AshaDevTools.swift" "$HERE/main.swift" \
  -framework AppKit -framework WebKit -framework AVFoundation -framework NaturalLanguage \
  -o "$WORK/runner" 2>&1 | tee "$OUT/build.log" | grep -E "error|nearly matches" || true
[ -x "$WORK/runner" ] || { echo "runner didn't build"; exit 1; }

"$HERE/fetch-extensions.sh" "$WORK/extensions" | tee "$OUT/download.log"

# Test pages, served the way websites are.
cp "$HERE/../../pip-test/video.mp4" "$HERE/fixtures/video.mp4"
( cd "$HERE/fixtures" && exec python3 -m http.server 8765 --bind 127.0.0.1 ) >/dev/null 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null; rm -f "$HERE/fixtures/video.mp4"' EXIT
sleep 1

# Each extension runs in its own process, so one that crashes WebKit doesn't
# take the others down with it.
KEYS="probe control $(grep -v '^#' "$HERE/extensions.tsv" | cut -f1 | tr '\n' ' ')"
[ -n "$ONLY" ] && KEYS="probe $ONLY"
for mode in baseline shim; do
  : > "$OUT/results-$mode.jsonl"
  for key in $KEYS; do
    rm -f "$OUT/results-$mode-$key.jsonl"
    # No test may take more than 3 minutes; perl's alarm stops a stuck one.
    if perl -e 'alarm 180; exec @ARGV' "$WORK/runner" "$mode" "$WORK/extensions" "$HERE/extensions.tsv" "$SHIM/js/asha-shim.js" "$HERE/probe" "$OUT" "$key" >>"$OUT/run-$mode.log" 2>"$OUT/stderr-$mode-$key.log"; then :; else
      code=$?
      why=$(grep -v '^\s*$' "$OUT/stderr-$mode-$key.log" | tail -1 | tr -d '"\\' | cut -c1-160)
      echo "$mode $key: CRASH exit $code $why" >>"$OUT/run-$mode.log"
      [ "$key" = probe ] || printf '{"key":"%s","mode":"%s","ok":false,"detail":"runner crashed (exit %s): %s"}\n' "$key" "$mode" "$code" "$why" >>"$OUT/results-$mode.jsonl"
    fi
    [ -f "$OUT/results-$mode-$key.jsonl" ] && cat "$OUT/results-$mode-$key.jsonl" >>"$OUT/results-$mode.jsonl"
    tail -1 "$OUT/run-$mode.log"
  done
done

python3 -I "$HERE/report.py" "$WORK/extensions" "$HERE/extensions.tsv" "$OUT" >/dev/null
python3 -I "$SHIM/api/coverage.py" "$SHIM/api/chrome-api.json" "$OUT/surface-baseline.json" "$OUT/surface-shim.json" "$OUT/COVERAGE.md"
echo "report: $OUT/REPORT.md"
