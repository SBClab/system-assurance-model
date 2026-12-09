// Pure helpers over model.json / derived.json / manifest.json. No model rules here:
// placement, health and attribute state come from the engine's derived.json.
export const STRUCTURAL = ['site', 'rack', 'host'];
export const typeOf = (e) => e?.type || e?.id?.split(':')[0] || 'entity';

export function groupBy(items, key) {
  const groups = new Map();
  for (const item of items) {
    const k = key(item);
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k).push(item);
  }
  return [...groups].sort(([a], [b]) => a.localeCompare(b));
}

// Entities of the list: not site/rack/host, inside the scope (Set or null), matching the filter.
export function listEntities(model, scope, filter = '') {
  const q = filter.trim().toLowerCase();
  return (model?.entities || []).filter(
    (e) => !STRUCTURAL.includes(typeOf(e)) && (!scope || scope.has(e.id)) && (!q || `${e.id} ${e.name || ''}`.toLowerCase().includes(q)),
  );
}

// Direct relationships of an entity grouped by type: [[type, [{id, status}]]].
export const relationGroups = (rels) => groupBy(rels || [], (r) => r.type).map(([type, rs]) => [type, rs]);

// Transitive dependencies are exported per entity; the dependents are the inverse of that map.
export function transitiveDependents(derived, id) {
  return Object.entries(derived?.dependencies_transitive || {}).filter(([, deps]) => deps.includes(id)).map(([k]) => k).sort();
}

const isKnown = (a) => Boolean(a) && Object.hasOwn(a, 'value');
const sameValue = (a, b) => JSON.stringify(a) === JSON.stringify(b);

// One row per attribute name over declared and observed values. drift: both known and different.
export function attributeRows(entity, derived) {
  const declared = entity?.declared_attributes || {};
  const observed = entity?.observed_attributes || {};
  const states = Object.fromEntries((derived?.attribute_state?.[entity?.id] || []).map((s) => [s.attribute, s.state]));
  return [...new Set([...Object.keys(declared), ...Object.keys(observed)])].sort().map((name) => {
    const d = declared[name], o = observed[name];
    const state = states[name] || (o ? (isKnown(o) ? 'current' : 'unknown') : 'absent');
    return {
      name,
      declared: isKnown(d) ? d.value : undefined,
      observed: isKnown(o) ? o.value : undefined,
      state,
      source: o?.source || d?.source || '',
      at: o?.timestamp || '',
      drift: isKnown(d) && isKnown(o) && !sameValue(d.value, o.value),
    };
  });
}

// Latest observation per metric of a component: model.observations carries the latest accepted ones.
export function latestMetrics(model, id) {
  const latest = new Map();
  for (const o of model?.observations || []) {
    if (o.component_id !== id) continue;
    const old = latest.get(o.metric);
    if (!old || String(o.observed_at) >= String(old.observed_at)) latest.set(o.metric, o);
  }
  return [...latest.values()].sort((a, b) => a.metric.localeCompare(b.metric));
}

// Seconds between two ISO timestamps as "5 min", "3 h", "2 d"; "no data" without a timestamp.
export function ageLabel(iso, now) {
  const t = Date.parse(iso), n = Date.parse(now);
  if (!iso || Number.isNaN(t) || Number.isNaN(n)) return 'no data';
  const s = Math.max(0, Math.round((n - t) / 1000));
  if (s < 90) return `${s} s`;
  if (s < 5400) return `${Math.round(s / 60)} min`;
  if (s < 129600) return `${Math.round(s / 3600)} h`;
  return `${Math.round(s / 86400)} d`;
}

export const BAD_HOST_STATUS = ['stale', 'rejected', 'silent'];

// Host a component runs on, for the stale marker of its metrics.
export const hostOf = (derived, id) => derived?.placement?.[id]?.hosts?.[0] || '';

// The point value a chart plots: typed value columns, null for unknown or missing.
export function pointValue(p) {
  if (p.status === 'unknown') return null;
  if (p.value_float != null) return p.value_float;
  if (p.value_integer != null) return p.value_integer;
  if (p.value_boolean != null) return p.value_boolean ? 1 : 0;
  return null;
}

export const isCounter = (points) => points.some((p) => p.rate_per_second != null || p.gap_reason != null);

// [[times], [values]] for uPlot; rate mode plots rate_per_second, a gap stays null.
export function seriesData(points, rate) {
  const t = points.map((p) => p.time);
  return [t, points.map((p) => (rate ? (p.rate_per_second ?? null) : pointValue(p)))];
}

export const RANGES = { '6 h': 6 * 3600, '24 h': 24 * 3600, '7 d': 7 * 86400, '30 d': 30 * 86400, all: null };

// UTC months (YYYY-MM) from the month of fromSec to the month of toSec.
export function monthsBetween(fromSec, toSec) {
  const out = [];
  const a = new Date(fromSec * 1000), b = new Date(toSec * 1000);
  for (let y = a.getUTCFullYear(), m = a.getUTCMonth(); y < b.getUTCFullYear() || (y === b.getUTCFullYear() && m <= b.getUTCMonth()); m++) {
    if (m > 11) { m = 0; y++; }
    out.push(`${y}-${String(m + 1).padStart(2, '0')}`);
  }
  return out;
}

export const MAX_ALL_MONTHS = 24;
