#!/bin/sh
# Starts the built Asha on this Mac with an empty profile, opens a page and a
# second tab, and checks that both pages really loaded: each one asks the small
# local server below for /seen?tab=N. Takes screenshots along the way.
# Usage: smoke.sh "path/to/Asha Browser.app" OUT_DIR
set -u
APP=$1
OUT=$(mkdir -p "$2" && CDPATH= cd -- "$2" && pwd)
SITE="$OUT/site"; PROFILE="$OUT/profile"
mkdir -p "$SITE" "$PROFILE"
for n in 1 2; do
  cat > "$SITE/tab$n.html" <<HTML
<!doctype html><title>Asha check, tab $n</title>
<body style="font: 48px -apple-system; padding: 40px">tab $n loaded
<script>fetch('/seen?tab=$n&ua=' + encodeURIComponent(navigator.userAgent))</script>
HTML
done

PORT=8765
( cd "$SITE" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 ) > "$OUT/server.log" 2>&1 &
SERVER=$!
sleep 1

ASHA_SUPPORT_DIR="$PROFILE" ASHA_SILENT=1 ASHA_EXTRA_TABS="http://127.0.0.1:$PORT/tab2.html" \
  "$APP/Contents/MacOS/AshaBrowser" "http://127.0.0.1:$PORT/tab1.html" > "$OUT/asha.log" 2>&1 &
ASHA=$!

result=1
i=0
while [ $i -lt 60 ]; do
  sleep 1; i=$((i + 1))
  if ! kill -0 "$ASHA" 2>/dev/null; then echo "Asha quit after $i s"; break; fi
  [ $i = 5 ] && screencapture -x "$OUT/screen-5s.png" 2>/dev/null
  if grep -q 'seen?tab=1' "$OUT/server.log" && grep -q 'seen?tab=2' "$OUT/server.log"; then
    echo "both tabs loaded after $i s"; result=0; break
  fi
done
sleep 2
screencapture -x "$OUT/screen.png" 2>/dev/null || echo "no screenshot"
# Still running ten seconds after the pages loaded: no crash right after.
sleep 8
if [ $result = 0 ] && ! kill -0 "$ASHA" 2>/dev/null; then echo "Asha quit after the pages loaded"; result=1; fi
kill "$ASHA" 2>/dev/null; sleep 1; kill -9 "$ASHA" 2>/dev/null
kill "$SERVER" 2>/dev/null
grep 'seen?' "$OUT/server.log" | sed 's/&ua=.*//' || true
# Crash reports, if any, go into the artifact.
cp ~/Library/Logs/DiagnosticReports/AshaBrowser* "$OUT/" 2>/dev/null || true
exit $result
