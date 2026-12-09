// Builds ui/fixtures/export/ (the UI's test export) from examples/reference-infrastructure.json.
// Synthetic data only. derived.json here is a fixture-only approximation of the engine's output
// (same shape, simple rules); the real file always comes from sam-export.
//   node ui/fixtures/generate.mjs
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const out = join(here, 'export');
const src = JSON.parse(readFileSync(join(here, '../../examples/reference-infrastructure.json'), 'utf8'));
const NOW = '2026-12-06T12:00:00Z';
const now = Date.parse(NOW) / 1000;
const enc = (id) => id.replace(/:/g, '%3A');
const write = (rel, data) => { const f = join(out, rel); mkdirSync(dirname(f), { recursive: true }); writeFileSync(f, JSON.stringify(data) + '\n'); };

rmSync(out, { recursive: true, force: true });

// --- model: declared reference entities, drift on one disk, one observed-only host ---------
const meta = (source, provenance) => ({ source, timestamp: '2026-12-06T11:55:00Z', provenance });
const entities = src.entities.map((e) => {
  const declared = {}, observed = {};
  for (const [k, a] of Object.entries(e.attributes || {})) (a.status === 'declared' ? declared : observed)[k] = a;
  return { id: e.id, type: e.type, name: e.name, status: e.status, origin: Object.keys(observed).length ? 'declared' : 'declared-not-observed',
    attributes: observed, declared_attributes: declared, observed_attributes: observed, source: e.source, timestamp: e.timestamp, provenance: e.provenance };
});
const byId = Object.fromEntries(entities.map((e) => [e.id, e]));
// drift: declared capacity differs from the observed one
byId['disk:node-01.disk0'].observed_attributes.capacity_gb = { value: 958, status: 'observed', ...meta('collector:freebsd', 'smartctl --json -i'), collection_interval_s: 300 };
byId['disk:node-01.disk0'].attributes = byId['disk:node-01.disk0'].observed_attributes;
byId['host:node-01'].observed_attributes.os_version = { value: '14.2', status: 'observed', ...meta('collector:freebsd', 'uname -r'), collection_interval_s: 300 };
byId['host:node-01'].declared_attributes.os_version = { value: '14.1', status: 'declared', source: 'reference-fixture', timestamp: '2026-11-17T10:00:00Z', provenance: 'examples/reference-infrastructure.json' };
for (const id of ['host:node-01']) byId[id].attributes = byId[id].observed_attributes;
entities.push({ id: 'host:nixos31', type: 'host', name: 'nixos31', status: 'observed', origin: 'observed-only', attributes: {}, declared_attributes: {}, observed_attributes: {}, ...meta('collector:linux', 'observation only, not in the declared model') });
const relationships = [...src.relationships.map(({ type, from, to, status }) => ({ type, from, to, status })),
  { type: 'hosted_by', from: 'network_interface:node-01.nic0', to: 'host:node-01', status: 'observed' }];

// --- observations (latest per metric) and series -----------------------------------------------
const STEP = 3600;
const DAYS = 40;
const times = Array.from({ length: DAYS * 24 }, (_, i) => now - (DAYS * 24 - 1 - i) * STEP);
const month = (t) => new Date(t * 1000).toISOString().slice(0, 7);
const NIC = 'network_interface:node-01.nic0';
const DISK = 'disk:node-01.disk0';
let total = 0;
const counter = times.map((t, i) => {
  if (i === 700) total = 0; // counter reset
  total += 1_000_000 + (i % 24) * 50_000;
  return { time: t, status: 'observed', value_type: 'integer', value_integer: total, value_float: null, value_boolean: null, value_json: null, unit: 'bytes' };
}).map((p, i, all) => (i === 0
  ? { ...p, rate_per_second: null, gap_reason: 'first_sample' }
  : p.value_integer < all[i - 1].value_integer
    ? { ...p, rate_per_second: null, gap_reason: 'counter_reset' }
    : { ...p, rate_per_second: (p.value_integer - all[i - 1].value_integer) / (p.time - all[i - 1].time), gap_reason: null }));
const gauge = times.map((t, i) => (i >= 300 && i < 306
  ? { time: t, status: 'unknown', value_type: 'unknown', value_integer: null, value_float: null, value_boolean: null, value_json: null, unit: 'celsius', rate_per_second: null, gap_reason: null }
  : { time: t, status: 'observed', value_type: 'number', value_integer: null, value_float: Math.round((38 + 4 * Math.sin(i / 12)) * 10) / 10, value_boolean: null, value_json: null, unit: 'celsius', rate_per_second: null, gap_reason: null }));
const writeSeries = (id, metric, pts) => {
  const months = new Map();
  for (const p of pts) { const m = month(p.time); (months.get(m) || months.set(m, []).get(m)).push(p); }
  for (const [m, list] of months) write(`series/${enc(id)}/${metric}/${m}.json`, list);
};
writeSeries(NIC, 'net_rx_bytes', counter);
writeSeries(DISK, 'temperature_c', gauge);
const iso = (t) => new Date(t * 1000).toISOString().replace('.000Z', 'Z');
const observations = [
  { host_id: 'host:node-01', component_id: NIC, metric: 'net_rx_bytes', value: counter.at(-1).value_integer, unit: 'bytes', status: 'observed', source: 'collector:freebsd', observed_at: iso(times.at(-1)), provenance: 'netstat -ib' },
  { host_id: 'host:node-01', component_id: DISK, metric: 'temperature_c', value: gauge.at(-1).value_float, unit: 'celsius', status: 'observed', source: 'collector:freebsd', observed_at: iso(times.at(-1)), provenance: 'smartctl --json -A' },
];
write('model.json', { schema_version: '1.0', system_id: 'reference', generated_at: NOW, entities, relationships, observations });

// --- changes and raw ---------------------------------------------------------------------------
write(`changes/${enc('host:node-01')}.json`, [{ host_id: 'host:node-01', entity_id: 'host:node-01', attribute: 'os_version', value: '14.2', from_value: '14.1', to_value: '14.2', from_commit: 'a1b2c3d', to_commit: 'e4f5a6b', from_at: '2026-12-01T03:00:00Z', to_at: '2026-12-02T03:00:00Z' }]);
write(`raw/${enc(DISK)}/smart_raw.json`, { smartctl: { exit_status: 0 }, model_name: 'SYNTHETIC SSD 960', smart_status: { passed: true }, temperature: { current: gauge.at(-1).value_float } });

// --- derived (fixture approximation) -------------------------------------------------------------
const hostedBy = new Map(relationships.filter((r) => r.type === 'hosted_by').map((r) => [r.from, r.to]));
const runsOn = new Map(relationships.filter((r) => r.type === 'runs_on').map((r) => [r.from, r.to]));
const typeOf = (id) => id.split(':')[0];
const up = (id, type) => { for (let x = id, n = 0; x && n < 10; x = hostedBy.get(x), n++) if (typeOf(x) === type) return x; return ''; };
const placement = {}, on_host = {}, on_site = {};
for (const e of entities) {
  const host = typeOf(e.id) === 'host' ? e.id : up(e.id, 'host') || (typeOf(runsOn.get(e.id) || '') === 'host' ? runsOn.get(e.id) : '');
  const p = { hosts: host ? [host] : [] };
  const rack = host && up(host, 'rack'), site = host ? up(host, 'site') : up(e.id, 'site');
  if (rack) p.rack = rack;
  if (site) p.site = site;
  placement[e.id] = p;
  if (host && host !== e.id) { (on_host[host] ||= []).push(e.id); if (site) (on_site[site] ||= []).push(e.id); }
}
on_host['host:nixos31'] = [];
const dependencies = {}, dependents = {};
for (const e of entities) { dependencies[e.id] = []; dependents[e.id] = []; }
for (const r of relationships) { dependencies[r.from]?.push({ type: r.type, id: r.to, status: r.status }); dependents[r.to]?.push({ type: r.type, id: r.from, status: r.status }); }
const closure = (id, seen = new Set()) => { for (const r of dependencies[id] || []) if (['depends_on', 'runs_on', 'hosted_by'].includes(r.type) && !seen.has(r.id)) { seen.add(r.id); closure(r.id, seen); } return seen; };
const dependencies_transitive = Object.fromEntries(entities.map((e) => [e.id, [...closure(e.id)].sort()]));
const attribute_state = {}, health = {};
for (const e of entities) {
  attribute_state[e.id] = Object.entries(e.observed_attributes).map(([attribute, a]) => {
    if (!('value' in a)) return { attribute, state: 'unknown' };
    const stale = placement[e.id].hosts[0] === 'host:node-03';
    return { attribute, state: stale ? 'stale' : 'current', value: a.value };
  });
  const st = attribute_state[e.id].map((s) => s.state);
  health[e.id] = e.id === 'disk:node-01.disk1' ? 'unknown' : st.includes('stale') ? 'stale' : e.id === 'disk:node-02.disk0' ? 'degraded' : 'healthy';
}
write('derived.json', { placement, on_host, on_site, dependencies, dependents, dependencies_transitive, attribute_state, health });

// --- manifest: node-03 is stale, nixos31 has no declaration ---------------------------------------
const host = (host_id, status, hours, seq, findings = []) => ({ host_id, status, head_commit: `${seq}`.padStart(40, '0'), seq, generated_at: iso(now - hours * 3600), commits_exported: seq, commits_skipped: 0, findings });
write('manifest.json', { system_id: 'reference', system_revision: '3f2a1c9', engine_revision: 'f83e0792746ff2e6fae2f650bf659ef4f911ba24', generated_at: NOW, hosts: [
  host('host:node-01', 'accepted', 0.05, 960), host('host:node-02', 'accepted', 0.05, 955),
  host('host:node-03', 'stale', 4, 900, [{ code: 'stale', message: 'newest accepted snapshot is older than the freshness limit' }]),
  host('host:nixos31', 'accepted', 0.1, 180)] });
console.log(`wrote ${out}`);
