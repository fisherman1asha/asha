#!/bin/sh
# Builds and runs every *Tests.swift in native/browser, the way each file's
# "// Run:" line says. A file that asks for "every Asha*.swift in build.sh"
# (or has no Run line) is compiled with all of them except AshaBrowser.swift.
# Usage: run-tests.sh OUT_DIR [TestName ...]
# Writes OUT_DIR/<Name>.log for each test and OUT_DIR/tests.md as a summary.
set -u

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT=$(mkdir -p "$1" && CDPATH= cd -- "$1" && pwd)
shift
BIN="$OUT/bin"
mkdir -p "$BIN"
cd "$SCRIPT_DIR"

# The app's own files, in build.sh's order, without the one that has @main.
ALL=$(grep -o '"\$SCRIPT_DIR/Asha[A-Za-z]*\.swift"' build.sh | sed 's/"\$SCRIPT_DIR\///; s/"$//' | grep -v '^AshaBrowser\.swift$' | awk '!seen[$0]++' | tr '\n' ' ')
FRAMEWORKS="-framework AppKit -framework WebKit -framework Security -framework LocalAuthentication -framework CoreML -framework Network -framework SwiftUI -framework NaturalLanguage -framework AVFoundation -framework CoreAudio -framework AudioToolbox -Xlinker -weak_framework -Xlinker Translation"

# Blink's Objective-C++ half, which the Swift files call into (WebKit-only build).
xcrun clang++ -x objective-c++ -std=c++20 -fobjc-arc -fno-exceptions -fno-rtti -O0 -arch arm64 -mmacosx-version-min=13.0 \
  -c blink/AshaBlink.mm -o "$BIN/AshaBlink.o" || exit 1

UNIVERSAL="-import-objc-header blink/AshaBlink.h $BIN/AshaBlink.o -lc++ $FRAMEWORKS"

if [ $# -gt 0 ]; then TESTS="$*"; else TESTS=$(ls *Tests.swift | sed 's/\.swift$//'); fi

run_one() {
  name=$1
  log="$OUT/$name.log"
  run=$(grep -m1 '^// Run:' "$name.swift" || true)
  case "$run" in
    *"<every"*|""|*sed*) files="$ALL"; extra="$UNIVERSAL" ;;
    *) files=$(printf '%s\n' "$run" | sed 's/.*-parse-as-library//; s/ -o .*//' | tr ' ' '\n' | grep '\.swift$' | grep -v "^$name\.swift$" | tr '\n' ' '); extra="" ;;
  esac
  # Arguments some tests take (files of their own, as in their Run lines); never the network.
  case "$name" in
    PictureInPictureTests) args="$SCRIPT_DIR/pip-test" ;;
    AdblockTests) args="$SCRIPT_DIR/adblock/rules.json.deflate" ;;
    LocalizationTests) args="$SCRIPT_DIR/chrome" ;;
    ReaderTests) args="$SCRIPT_DIR/reader" ;;
    TranslationTests) args="$SCRIPT_DIR/translate/translate.js" ;;
    *) args="" ;;
  esac
  start=$(date +%s)
  # Unoptimized, so a failed precondition prints its message and the build is
  # quicker; optimized only where the test measures speed.
  opt=-Onone; [ "$name" = SoundProcessorTests ] && opt=-O
  # shellcheck disable=SC2086
  if ! xcrun swiftc $opt -parse-as-library -target arm64-apple-macos13.0 -module-name "$name" "$name.swift" $files $extra -o "$BIN/$name" >"$log" 2>&1; then
    # A Run line can fall behind the code; then the test gets every Asha file.
    if [ "$files" = "$ALL" ] || ! xcrun swiftc $opt -parse-as-library -target arm64-apple-macos13.0 -module-name "$name" "$name.swift" $ALL $UNIVERSAL -o "$BIN/$name" >"$log" 2>&1; then
      echo "$name|build failed|$(( $(date +%s) - start ))" > "$OUT/$name.result"; return
    fi
  fi
  # A test gets two minutes, and its own empty profile.
  home="$OUT/home-$name"; mkdir -p "$home"
  # shellcheck disable=SC2086
  if ASHA_SUPPORT_DIR="$home" perl -e 'alarm shift; exec @ARGV' 120 "$BIN/$name" $args >>"$log" 2>&1; then
    echo "$name|ok|$(( $(date +%s) - start ))" > "$OUT/$name.result"
  else
    echo "$name|failed ($?)|$(( $(date +%s) - start ))" > "$OUT/$name.result"
  fi
}

# PrivacyTests opens http://127.0.0.1:8769/page.html?fbclid=abc&id=7 and expects a
# page there; nothing else serves it.
PAGES="$OUT/pages"; mkdir -p "$PAGES"
printf '<!doctype html><title>page</title><body><canvas id=c width=64 height=32></canvas></body>\n' > "$PAGES/page.html"
( cd "$PAGES" && exec python3 -m http.server 8769 --bind 127.0.0.1 ) > "$OUT/pages.log" 2>&1 &
PAGES_SERVER=$!
sleep 1

# Three at a time: the Mac runner has three cores.
# Waits name the tests' own processes, not the page server above.
pids=""
for t in $TESTS; do
  run_one "$t" &
  pids="$pids $!"
  set -- $pids
  if [ $# -ge 3 ]; then wait $pids; pids=""; fi
done
[ -n "$pids" ] && wait $pids
kill "$PAGES_SERVER" 2>/dev/null

{
  echo "| test | result | seconds |"
  echo "|---|---|---|"
  for t in $TESTS; do
    if [ -f "$OUT/$t.result" ]; then awk -F'|' '{ print "| " $1 " | " $2 " | " $3 " |" }' "$OUT/$t.result"; else echo "| $t | did not run | |"; fi
  done
} > "$OUT/tests.md"
cat "$OUT/tests.md"
# The end of each failing log, so the reason is in the run's own log.
for t in $TESTS; do
  if ! grep -q '|ok|' "$OUT/$t.result" 2>/dev/null; then
    echo "::group::$t"; grep -m20 -E 'error:|Fatal error|Precondition failed|Assertion failed' "$OUT/$t.log" || tail -30 "$OUT/$t.log"; echo "::endgroup::"
  fi
done
failed=$(cat "$OUT"/*.result 2>/dev/null | grep -vc '|ok|' || true)
echo "$failed test(s) not ok"
[ "$failed" = 0 ]
