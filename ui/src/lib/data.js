import { MAX_ALL_MONTHS, RANGES, monthsBetween } from './model.js';

// The files are named with a literal %3A for ':'; the server decodes the URL once, so the URL carries %253A.
export const encodeId = (id) => id.replace(/:/g, '%253A');

// A missing file is a normal answer (no series for that month yet), not an error.
async function fetchJson(path, { optional = false } = {}) {
  const r = await fetch(`./export/${path}`, { cache: 'no-store' });
  if (r.status === 404 && optional) return null;
  if (!r.ok) throw new Error(`Cannot load ${path} (${r.status})`);
  return r.json();
}

export async function loadCore() {
  const [manifest, model, derived] = await Promise.all(['manifest.json', 'model.json', 'derived.json'].map((f) => fetchJson(f)));
  return { manifest, model, derived };
}

export const loadManifest = () => fetchJson('manifest.json');
export const loadChanges = (id) => fetchJson(`changes/${encodeId(id)}.json`, { optional: true });
export const loadRaw = (id) => fetchJson(`raw/${encodeId(id)}/smart_raw.json`, { optional: true });

// Points of one metric within the range ending at the export time, oldest first.
export async function loadSeries(id, metric, range, exportedAt) {
  const end = Math.floor(Date.parse(exportedAt) / 1000);
  const span = RANGES[range];
  const start = span ? end - span : null;
  let months;
  if (span) months = monthsBetween(start, end);
  else { const a = new Date(end * 1000); months = monthsBetween(Date.UTC(a.getUTCFullYear(), a.getUTCMonth() - (MAX_ALL_MONTHS - 1), 1) / 1000, end); }
  const files = await Promise.all(months.map((m) => fetchJson(`series/${encodeId(id)}/${metric}/${m}.json`, { optional: true })));
  return files.flat().filter((p) => p && (!span || (p.time >= start && p.time <= end))).sort((a, b) => a.time - b.time);
}
