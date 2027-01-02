#!/usr/bin/env python3
"""Coverage of Chrome's extension API in Asha.

  coverage.py <chrome-api.json> <surface-baseline.json> <surface-shim.json> <out.md>

chrome-api.json lists every chrome.* function and event in Chrome's reference
(made by extract-chrome-api.py). The surface files are what an extension page
actually sees in WebKit, without and with Asha's shim (tests/probe). Each
function or event gets one status:
  native       WebKit has it (WKWebExtension)
  shim         Asha's shim does it for real
  stub         the shim answers without doing anything, so extensions keep running
  unsupported  the shim has it but it always fails, with a reason
  missing      nothing has it
Namespaces that exist only on ChromeOS, or are private or never shipped, are
listed apart and not counted.
"""
import json
import sys
from collections import Counter

api_path, base_path, shim_path, out_path = sys.argv[1:5]
api = json.load(open(api_path))
def load(path):
    try:
        return json.load(open(path))
    except Exception:
        return {}
base, shim = load(base_path), load(shim_path)

MV2_ONLY = {'browserAction', 'pageAction'}  # gone in Manifest V3, in Chrome too
NOT_ON_MAC = {'enterprise.hardwarePlatform', 'declarativeWebRequest', 'mimeHandler', 'publicSuffix', 'webAuthenticationProxy', 'printerProvider'}
WHY_NOT_ON_MAC = {
    'declarativeWebRequest': 'never shipped in stable Chrome',
    'mimeHandler': 'private to Chrome',
    'publicSuffix': 'not in stable Chrome',
}

def status(ns, member):
    seen = shim.get(ns, {}).get(member)
    if seen is None:
        seen = base.get(ns, {}).get(member)
    if seen in (None, 'value', 'namespace'):
        return 'missing' if seen is None else 'native'
    return seen

rows, totals, per_ns = [], Counter(), []
skipped = []
for ns, entry in api.items():
    if 'chromeos' in entry['flags'] or ns in NOT_ON_MAC or ns in MV2_ONLY:
        skipped.append(ns)
        continue
    members = entry['functions'] + entry['events']
    if not members:
        continue
    counts = Counter()
    detail = []
    for m in members:
        flags = entry['memberFlags'].get(m, [])
        s = status(ns, m)
        if 'deprecated' in flags and s == 'missing':
            s = 'missing (deprecated)'
        counts[s] += 1
        if 'deprecated' not in flags:
            totals[s] += 1
        detail.append((m, s, 'deprecated' in flags))
    per_ns.append((ns, counts, detail))

counted = sum(totals.values())
real = totals['native'] + totals['shim']
lines = ['# Chrome extension API in Asha', '',
         'Made by `native/browser/ext-shim/api/coverage.py` from a test run on a GitHub macOS runner. '
         'It lists every function and event of Chrome\'s extension API (from the @types/chrome declarations, which follow '
         'Chrome\'s reference) and what an extension page in Asha really has.', '',
         f'**{real} of {counted} functions and events are real:** {totals["native"]} come from Apple (WKWebExtension in WebKit), {totals["shim"]} from Asha\'s ext-shim. '
         f'{totals["stub"]} more answer without doing anything, {totals["unsupported"]} always fail with a reason, '
         f'{totals["missing"]} are missing. Deprecated ones aren\'t counted.', '',
         '"Native" means WebKit has the function. For tabs and windows it returns real data only because the shim tells WebKit about Asha\'s tabs and windows.', '',
         'Asha uses Apple\'s WKWebExtensionController for everything it has. The shim only adds what Apple doesn\'t have; it never replaces an Apple function.', '',
         '| Namespace | Real | From Apple | From Asha | Stub | Unsupported | Missing | Not real yet |', '|---|---|---|---|---|---|---|---|']
for ns, counts, detail in sorted(per_ns, key=lambda x: (-(x[1]['missing'] + x[1]['stub'] + x[1]['unsupported']), x[0])):
    left = [m + (' (deprecated)' if dep else '') for m, s, dep in detail if s not in ('native', 'shim')]
    r = counts['native'] + counts['shim']
    lines.append(f"| `{ns}` | {r}/{len(detail)} | {counts['native']} | {counts['shim']} | {counts['stub']} | {counts['unsupported']} | {counts['missing'] + counts['missing (deprecated)']} | {', '.join(left)[:300] or '-'} |")
lines += ['', 'Not counted: `browserAction` and `pageAction` (Manifest V2 only, gone in Chrome\'s Manifest V3 too); ChromeOS only, private, or never shipped: ' + ', '.join(f'`{n}`' for n in sorted(skipped)) + '.', '']
text = '\n'.join(lines) + '\n'
open(out_path, 'w').write(text)
print(f'real {real} of {counted}; stub {totals["stub"]}; unsupported {totals["unsupported"]}; missing {totals["missing"]}')
