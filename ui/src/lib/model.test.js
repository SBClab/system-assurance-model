import { describe, expect, it } from 'vitest';
import { ageLabel, attributeRows, isCounter, latestMetrics, listEntities, monthsBetween, relationGroups, seriesData, transitiveDependents } from './model.js';
import { parseRoute, entityHref } from './route.js';

describe('entity list', () => {
  const model = { entities: [{ id: 'host:h1' }, { id: 'disk:a', name: 'Alpha' }, { id: 'disk:b', name: 'Beta' }, { id: 'service:s' }] };
  it('hides site/rack/host, applies scope and substring filter on id and name', () => {
    expect(listEntities(model, null).map((e) => e.id)).toEqual(['disk:a', 'disk:b', 'service:s']);
    expect(listEntities(model, new Set(['disk:b', 'service:s'])).map((e) => e.id)).toEqual(['disk:b', 'service:s']);
    expect(listEntities(model, null, 'ALP').map((e) => e.id)).toEqual(['disk:a']);
    expect(listEntities(model, null, 'service').map((e) => e.id)).toEqual(['service:s']);
  });
});

describe('relationships', () => {
  it('groups by type', () => {
    const g = relationGroups([{ type: 'runs_on', id: 'a' }, { type: 'depends_on', id: 'b' }, { type: 'runs_on', id: 'c' }]);
    expect(g.map(([t, r]) => [t, r.length])).toEqual([['depends_on', 1], ['runs_on', 2]]);
  });
  it('transitive dependents invert the transitive dependency map', () => {
    expect(transitiveDependents({ dependencies_transitive: { a: ['x', 'y'], b: ['x'], c: [] } }, 'x')).toEqual(['a', 'b']);
  });
});

describe('attribute rows', () => {
  const entity = {
    id: 'disk:a',
    declared_attributes: { cap: { value: 960, source: 'decl' }, fw: { value: 'A' }, only_decl: { value: 1 } },
    observed_attributes: { cap: { value: 958, source: 'collector', timestamp: 't1' }, fw: { value: 'A' }, health: { status: 'unknown' } },
  };
  const derived = { attribute_state: { 'disk:a': [{ attribute: 'cap', state: 'stale', value: 958 }, { attribute: 'health', state: 'unknown' }] } };
  const rows = Object.fromEntries(attributeRows(entity, derived).map((r) => [r.name, r]));
  it('marks drift only when both values are known and differ', () => {
    expect(rows.cap.drift).toBe(true);
    expect(rows.fw.drift).toBe(false);
    expect(rows.only_decl.drift).toBe(false);
  });
  it('takes the state from derived.json and never turns unknown into a value', () => {
    expect(rows.cap.state).toBe('stale');
    expect(rows.health.state).toBe('unknown');
    expect(rows.health.observed).toBeUndefined();
    expect(rows.only_decl.state).toBe('absent');
  });
});

describe('metrics and series', () => {
  it('keeps the latest observation per metric of a component', () => {
    const model = { observations: [
      { component_id: 'c', metric: 'm', value: 1, observed_at: '2026-01-01T00:00:00Z' },
      { component_id: 'c', metric: 'm', value: 2, observed_at: '2026-01-02T00:00:00Z' },
      { component_id: 'other', metric: 'm', value: 9, observed_at: '2026-01-03T00:00:00Z' }] };
    expect(latestMetrics(model, 'c').map((o) => o.value)).toEqual([2]);
  });
  const pts = [
    { time: 1, status: 'observed', value_integer: 100, rate_per_second: null, gap_reason: 'first_sample' },
    { time: 2, status: 'observed', value_integer: 160, rate_per_second: 10, gap_reason: null },
    { time: 3, status: 'observed', value_integer: 5, rate_per_second: null, gap_reason: 'counter_reset' },
    { time: 4, status: 'unknown', value_integer: null, rate_per_second: null, gap_reason: 'unknown_sample' }];
  it('detects counters and plots gaps as null, never as zero', () => {
    expect(isCounter(pts)).toBe(true);
    expect(isCounter([{ time: 1, status: 'observed', value_float: 1.5, rate_per_second: null, gap_reason: null }])).toBe(false);
    expect(seriesData(pts, true)).toEqual([[1, 2, 3, 4], [null, 10, null, null]]);
    expect(seriesData(pts, false)).toEqual([[1, 2, 3, 4], [100, 160, 5, null]]);
  });
  it('lists the UTC months of a range', () => {
    expect(monthsBetween(Date.UTC(2026, 10, 30) / 1000, Date.UTC(2027, 0, 2) / 1000)).toEqual(['2026-11', '2026-12', '2027-01']);
    expect(monthsBetween(Date.UTC(2026, 11, 1) / 1000, Date.UTC(2026, 11, 2) / 1000)).toEqual(['2026-12']);
  });
});

describe('age and route', () => {
  it('formats ages, and says no data without a timestamp', () => {
    const now = '2026-12-06T12:00:00Z';
    expect(ageLabel('2026-12-06T11:58:00Z', now)).toBe('2 min');
    expect(ageLabel('2026-12-06T08:00:00Z', now)).toBe('4 h');
    expect(ageLabel('2026-12-01T12:00:00Z', now)).toBe('5 d');
    expect(ageLabel(null, now)).toBe('no data');
  });
  it('parses hash routes', () => {
    expect(parseRoute('')).toEqual({ name: 'home', id: '' });
    expect(parseRoute(entityHref('disk:a.b'))).toEqual({ name: 'entity', id: 'disk:a.b' });
    expect(parseRoute('#/host/host%3Ah1')).toEqual({ name: 'host', id: 'host:h1' });
    expect(parseRoute('#/entity/%E0%A4%A')).toEqual({ name: 'home', id: '' });
  });
});

import { encodeId } from './data.js';
describe('export paths', () => {
  it('double-encodes the colon: files are named with a literal %3A and servers decode the URL once', () => {
    expect(encodeId('host:node-01')).toBe('host%253Anode-01');
    expect(decodeURIComponent(encodeId('host:node-01'))).toBe('host%3Anode-01');
  });
});
