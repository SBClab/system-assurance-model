import { describe, expect, it } from 'vitest';
import { NO_RACK, hostsIn, scopeIds, selectHost, selectRack, selectSite } from './selection.js';

const placement = {
  'rack:r1': { site: 'site:s1' },
  'rack:r2': { site: 'site:s2' },
  'host:h1': { rack: 'rack:r1', site: 'site:s1' },
  'host:h2': { rack: 'rack:r2', site: 'site:s2' },
  'host:norack': { site: 'site:s1' },
  'host:observed': {},
};
const empty = { site: '', rack: '', host: '' };
const derived = { placement, on_host: { 'host:h1': ['disk:a'], 'host:norack': ['disk:b'], 'host:h2': ['disk:c'] } };
const hosts = ['host:h1', 'host:h2', 'host:norack', 'host:observed'];

describe('selection hierarchy', () => {
  it('choosing a host selects its rack and site', () => {
    expect(selectHost(empty, 'host:h1', placement)).toEqual({ site: 'site:s1', rack: 'rack:r1', host: 'host:h1' });
  });

  it('a host without a rack selects (no rack); an observed-only host selects nothing above it', () => {
    expect(selectHost(empty, 'host:norack', placement)).toEqual({ site: 'site:s1', rack: NO_RACK, host: 'host:norack' });
    expect(selectHost(empty, 'host:observed', placement)).toEqual({ site: '', rack: '', host: 'host:observed' });
  });

  it('clearing the host keeps rack and site', () => {
    expect(selectHost({ site: 'site:s1', rack: 'rack:r1', host: 'host:h1' }, '', placement)).toEqual({ site: 'site:s1', rack: 'rack:r1', host: '' });
  });

  it('choosing an ancestor clears selections outside it', () => {
    expect(selectSite({ site: 'site:s1', rack: 'rack:r1', host: 'host:h1' }, 'site:s2', placement)).toEqual({ site: 'site:s2', rack: '', host: '' });
    expect(selectRack({ site: 'site:s1', rack: 'rack:r1', host: 'host:h1' }, 'rack:r2', placement)).toEqual({ site: 'site:s2', rack: 'rack:r2', host: '' });
  });

  it('choosing an ancestor keeps selections inside it', () => {
    expect(selectSite({ site: '', rack: 'rack:r1', host: 'host:h1' }, 'site:s1', placement)).toEqual({ site: 'site:s1', rack: 'rack:r1', host: 'host:h1' });
    expect(selectRack({ site: 'site:s1', rack: '', host: 'host:h1' }, 'rack:r1', placement).host).toBe('host:h1');
    expect(selectSite({ site: '', rack: NO_RACK, host: 'host:norack' }, 'site:s1', placement)).toEqual({ site: 'site:s1', rack: NO_RACK, host: 'host:norack' });
  });

  it('(no rack) keeps only rackless hosts', () => {
    expect(selectRack({ site: 'site:s1', rack: 'rack:r1', host: 'host:h1' }, NO_RACK, placement)).toEqual({ site: 'site:s1', rack: NO_RACK, host: '' });
    expect(hostsIn({ site: '', rack: NO_RACK, host: '' }, hosts, placement)).toEqual(['host:norack', 'host:observed']);
  });

  it('every site/rack/host combination yields a consistent scope', () => {
    for (const site of ['', 'site:s1', 'site:s2'])
      for (const rack of ['', 'rack:r1', 'rack:r2', NO_RACK])
        for (const host of ['', ...hosts]) {
          const s = scopeIds({ site, rack, host }, hosts, derived);
          if (host) expect([...s]).toEqual(derived.on_host[host] || []);
          else if (!site && !rack) expect(s).toBeNull();
          else for (const id of s) expect(Object.values(derived.on_host).some((l) => l.includes(id))).toBe(true);
        }
  });

  it('rack scope is the union over its hosts', () => {
    expect([...scopeIds({ site: '', rack: 'rack:r1', host: '' }, hosts, derived)]).toEqual(['disk:a']);
    expect([...scopeIds({ site: 'site:s1', rack: '', host: '' }, hosts, derived)].sort()).toEqual(['disk:a', 'disk:b']);
  });
});
