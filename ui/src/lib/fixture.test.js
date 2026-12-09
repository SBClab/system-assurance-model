import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const read = (p) => JSON.parse(readFileSync(new URL(p, import.meta.url), 'utf8'));
const schema = read('../../../docs/architecture/manifest.schema.json');
const manifest = read('../../fixtures/export/manifest.json');

// The fixture must follow the contract of docs/architecture/export-format.md.
describe('fixture export', () => {
  it('manifest has the schema fields of the exporter, no more and no less', () => {
    expect(Object.keys(manifest).sort()).toEqual([...schema.required].sort());
    const hostSchema = schema.properties.hosts.items;
    for (const h of manifest.hosts) {
      expect(Object.keys(h).sort()).toEqual([...hostSchema.required].sort());
      expect(hostSchema.properties.status.enum).toContain(h.status);
    }
  });
  it('derived.json has the exporter sections', () => {
    expect(Object.keys(read('../../fixtures/export/derived.json')).sort()).toEqual(
      ['attribute_state', 'dependencies', 'dependencies_transitive', 'dependents', 'health', 'on_host', 'on_site', 'placement']);
  });
  it('model.json has entities with both attribute sources, relationships and observations', () => {
    const model = read('../../fixtures/export/model.json');
    for (const e of model.entities) for (const k of ['id', 'type', 'name', 'status', 'origin', 'attributes', 'declared_attributes', 'observed_attributes']) expect(e).toHaveProperty(k);
    expect(model.relationships.length).toBeGreaterThan(0);
    expect(model.observations.length).toBeGreaterThan(0);
  });
});
