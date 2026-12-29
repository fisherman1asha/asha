// Every chrome.* namespace and its members, as this page sees them.
window.ashaSurface = () => {
  const out = {};
  const root = globalThis.chrome || {};
  const names = new Set([...Object.getOwnPropertyNames(root)]);
  for (const k in root) names.add(k);
  for (const name of names) {
    let ns;
    try { ns = root[name]; } catch (_) { continue; }
    if (!ns || typeof ns !== 'object') { out[name] = typeof ns; continue; }
    const members = new Set(Object.getOwnPropertyNames(ns));
    for (const m in ns) members.add(m);
    const proto = Object.getPrototypeOf(ns);
    if (proto && proto !== Object.prototype) for (const m of Object.getOwnPropertyNames(proto)) members.add(m);
    members.delete('constructor');
    out[name] = [...members].sort();
  }
  return JSON.stringify(out);
};
