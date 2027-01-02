#!/usr/bin/env python3
"""Builds REPORT.md from a test run.

  report.py <extensions-folder> <list.tsv> <out-folder>

Reads <out>/results-baseline.jsonl, results-shim.jsonl, surface-baseline.json
and surface-shim.json. For every extension it finds the chrome.* calls in its
code (a text search, so calls made through a variable are missed) and compares
them with what WebKit and Asha's shim offer.
"""
import json
import os
import re
import sys
from collections import Counter, defaultdict

ext_root, list_path, out = sys.argv[1:4]

CALL = re.compile(r'\b(?:chrome|browser)\s*\.\s*([a-zA-Z][a-zA-Z0-9]*)(?:\s*\.\s*([a-zA-Z][a-zA-Z0-9]*))?')
# Words that follow "chrome." in ordinary code but aren't extension APIs.
NOT_API = {'app', 'csi', 'loadTimes', 'webstore', 'webview', 'send', 'dom', 'embeddedSearch', 'searchBox', 'com', 'google',
           'extension_', 'js', 'css', 'html', 'png', 'svg', 'json', 'exe', 'test', 'devtools', 'mojo', 'metricsPrivate',
           'scripts', 'version'}


# Only names that are chrome.* namespaces in Chrome's reference count.
try:
    KNOWN = {n.split('.')[0] for n in json.load(open(os.path.join(os.path.dirname(__file__), '..', 'api', 'chrome-api.json')))}
except Exception:
    KNOWN = set()


def load_jsonl(path):
    rows = {}
    if os.path.exists(path):
        for line in open(path, encoding='utf-8'):
            line = line.strip()
            if line:
                row = json.loads(line)
                rows[row['key']] = row
    return rows


def load_surface(path):
    try:
        return json.load(open(path, encoding='utf-8'))
    except Exception:
        return {}


def scan(folder):
    used = defaultdict(set)
    if not os.path.isdir(folder):
        return used, {}
    for base, _, files in os.walk(folder):
        if 'asha-shim' in base.split(os.sep):
            continue
        for name in files:
            if not name.endswith(('.js', '.mjs', '.html')):
                continue
            try:
                text = open(os.path.join(base, name), encoding='utf-8', errors='ignore').read()
            except Exception:
                continue
            for ns, member in CALL.findall(text):
                if ns in NOT_API or len(ns) < 3 or (KNOWN and ns not in KNOWN):
                    continue
                used[ns].add(member or '')
    try:
        manifest = json.load(open(os.path.join(folder, 'manifest.json'), encoding='utf-8'))
    except Exception:
        manifest = {}
    return used, manifest


specs = []
for line in open(list_path, encoding='utf-8'):
    if line.startswith('#') or not line.strip():
        continue
    key, ext_id, name = line.rstrip('\n').split('\t')[:3]
    specs.append((key, ext_id, name))

base = load_jsonl(os.path.join(out, 'results-baseline.jsonl'))
shim = load_jsonl(os.path.join(out, 'results-shim.jsonl'))
webkit = load_surface(os.path.join(out, 'surface-baseline.json'))
shimmed = load_surface(os.path.join(out, 'surface-shim.json'))

# A namespace counts as present if WebKit lists it with any member.
def has(surface, ns, member=''):
    if ns not in surface:
        return False
    if not member:
        return True
    members = surface[ns]
    return not isinstance(members, list) or member in members or member[:1].isupper()

missing_count = Counter()
lines = []
lines.append('## Which chrome.* APIs the 20 extensions call\n')
lines.append('Found by searching each extension\'s code for `chrome.x.y` and `browser.x.y`. '
             'Calls through a variable are not counted. "WebKit has" is what an extension page sees in this macOS\'s WebKit, '
             'with every permission granted; "missing" is what it doesn\'t have; "shim adds" is what Asha\'s shim gives on top.\n')
lines.append('| Extension | MV | Namespaces it calls | WebKit has | Missing in WebKit | Shim adds |')
lines.append('|---|---|---|---|---|---|')
for key, ext_id, name in specs:
    used, manifest = scan(os.path.join(ext_root, ext_id))
    if not manifest:
        lines.append(f'| {name} | ? | not downloaded | | | |')
        continue
    namespaces = sorted(used)
    present = [n for n in namespaces if has(webkit, n)]
    absent_ns = [n for n in namespaces if not has(webkit, n)]
    absent_members = sorted(f'{n}.{m}' for n in present for m in used[n] if m and not has(webkit, n, m))
    for n in absent_ns:
        missing_count[n] += 1
    for item in absent_members:
        missing_count[item] += 1
    def kind(item):
        ns, _, member = item.partition('.')
        members = shimmed.get(ns, {})
        return members.get(member, 'shim') if member and isinstance(members, dict) else 'shim'
    added = [f'{x} ({kind(x)})' for x in absent_ns if has(shimmed, x)] + [f'{x} ({kind(x)})' for x in absent_members if has(shimmed, *x.split('.', 1))]
    lines.append(f"| {name} | {manifest.get('manifest_version', '?')} | {len(namespaces)} | {', '.join(present) or '-'} | "
                 f"{', '.join(absent_ns + absent_members) or '-'} | {', '.join(added) or '-'} |")

lines.append('\n## What is missing most often\n')
lines.append('| Missing in WebKit | Extensions that call it | Shim adds it |')
lines.append('|---|---|---|')
for item, count in missing_count.most_common():
    ns, _, member = item.partition('.')
    lines.append(f"| `{item}` | {count} | {'yes' if has(shimmed, ns, member) else 'no'} |")

lines.append('\n## Does each extension do its job\n')
lines.append('| Extension | Test | WebKit as Asha has it now | With the shim |')
lines.append('|---|---|---|---|')
ok_base = ok_shim = 0
for key, ext_id, name in [('control', '', 'Control: no extension')] + specs:
    b, s = base.get(key, {}), shim.get(key, {})
    mark = lambda r: ('works' if r.get('ok') else 'broken') + (': ' + str(r.get('detail', '')).replace('|', '/')[:90] if r else 'not run')
    if key != 'control':
        ok_base += bool(b.get('ok'))
        ok_shim += bool(s.get('ok'))
    lines.append(f'| {name} | {key} | {mark(b)} | {mark(s)} |')
lines.append(f'\n**Working: {ok_base} of {len(specs)} without the shim, {ok_shim} of {len(specs)} with it.**\n')

lines.append('\n## Errors the extensions reported (shim run)\n')
for key, ext_id, name in specs:
    row = shim.get(key, {})
    errors = (row.get('errors') or []) + [l for l in (row.get('shim_log') or []) if l.startswith('js.')][:4]
    if errors or row.get('background_error'):
        lines.append(f"- **{name}:** " + '; '.join([row.get('background_error', '')] + errors)[:400].strip('; '))

text = '\n'.join(lines) + '\n'
open(os.path.join(out, 'REPORT.md'), 'w', encoding='utf-8').write(text)
print(text)
