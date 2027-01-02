#!/usr/bin/env python3
"""Lists every chrome.* namespace with its functions and events, from the
@types/chrome declarations (which follow Chrome's extension API reference).

  extract-chrome-api.py <index.d.ts> > chrome-api.json
"""
import json
import re
import sys

text = open(sys.argv[1], encoding='utf-8').read()
lines = text.split('\n')
api = {}
stack = []  # (name, depth)
depth = 0
ns_re = re.compile(r'^\s*(?:export\s+|declare\s+)?namespace\s+([A-Za-z_.]+)\s*\{')
fn_re = re.compile(r'^\s*(?:export\s+)?function\s+([A-Za-z_][A-Za-z0-9_]*)\s*[<(]')
ev_re = re.compile(r'^\s*(?:export\s+)?(?:const|var|let)\s+(on[A-Z][A-Za-z0-9_]*)\s*:')
prop_re = re.compile(r'^\s*(?:export\s+)?(?:const|var|let)\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([^;]*)')
in_chrome = False
doc = ''
flags = {}  # 'ns' or 'ns.member' -> list of notes
def note(key, comment):
    tags = []
    if '@deprecated' in comment: tags.append('deprecated')
    if 'ChromeOS only' in comment or 'only available in kiosk mode for ChromeOS' in comment: tags.append('chromeos')
    if 'Manifest V2' in comment and ('only' in comment or 'removed' in comment): tags.append('mv2')
    if tags: flags[key] = tags
for line in lines:
    stripped = line.strip()
    if stripped.startswith('/**'):
        doc = stripped
    elif doc and not doc.endswith('*/'):
        doc += ' ' + stripped
    m = ns_re.match(line)
    if m:
        name = m.group(1).lstrip('_')
        if name == 'chrome':
            in_chrome = True
        stack.append((name, depth))
        if in_chrome and name != 'chrome':
            note('.'.join(n for n, _ in stack if n != 'chrome'), doc)
        doc = ''
    names = [n for n, _ in stack if n != 'chrome']
    if in_chrome and names and len(stack) >= 1:
        full = '.'.join(names)
        top_depth = stack[-1][1]
        # Only members directly inside the namespace, not inside interfaces.
        if depth == top_depth + 1:
            entry = api.setdefault(full, {'functions': [], 'events': [], 'properties': []})
            if (f := fn_re.match(line)):
                if f.group(1) not in entry['functions']:
                    entry['functions'].append(f.group(1))
                    note(full + '.' + f.group(1), doc)
                doc = ''
            elif (e := ev_re.match(line)):
                if e.group(1) not in entry['events']:
                    entry['events'].append(e.group(1))
                    note(full + '.' + e.group(1), doc)
                doc = ''
            elif (p := prop_re.match(line)) and not p.group(1).startswith('on'):
                if p.group(1) not in entry['properties']:
                    entry['properties'].append(p.group(1))
    depth += line.count('{') - line.count('}')
    while stack and depth <= stack[-1][1]:
        stack.pop()
api = {k: v for k, v in sorted(api.items()) if v['functions'] or v['events'] or v['properties']}
for k, v in api.items():
    v['flags'] = flags.get(k, [])
    v['memberFlags'] = {m: flags[k + '.' + m] for m in v['functions'] + v['events'] if k + '.' + m in flags}
json.dump(api, sys.stdout, indent=1, sort_keys=True)
