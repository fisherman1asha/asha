// Every chrome.* namespace and its members, as this page sees them. Each
// member is "native" (WebKit's own), or what Asha's shim marked it as:
// "shim" (real, through Asha), "stub" (answers, does nothing), "unsupported".
window.ashaSurface = () => {
  const out = {};
  const kind = (v) => (v && v.__asha) || 'native';
  const isEvent = (v) => v && typeof v === 'object' && typeof v.addListener === 'function';
  const walk = (prefix, ns, depth) => {
    const members = new Set(Object.getOwnPropertyNames(ns));
    for (const m in ns) members.add(m);
    const proto = Object.getPrototypeOf(ns);
    if (proto && proto !== Object.prototype) for (const m of Object.getOwnPropertyNames(proto)) members.add(m);
    members.delete('constructor');
    const entry = {};
    for (const m of [...members].sort()) {
      if (m === '__asha') continue;
      let v;
      try { v = ns[m]; } catch (_) { entry[m] = 'native'; continue; }
      if (typeof v === 'function' || isEvent(v)) entry[m] = kind(v);
      else if (v && typeof v === 'object' && depth < 2 && !Array.isArray(v)) { walk(prefix + '.' + m, v, depth + 1); entry[m] = 'namespace'; }
      else entry[m] = 'value';
    }
    out[prefix] = entry;
  };
  const root = globalThis.chrome || {};
  const names = new Set(Object.getOwnPropertyNames(root));
  for (const k in root) names.add(k);
  for (const name of names) {
    let ns;
    try { ns = root[name]; } catch (_) { continue; }
    if (ns && typeof ns === 'object') walk(name, ns, 1);
  }
  return JSON.stringify(out);
};
