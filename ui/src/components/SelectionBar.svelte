<script>
  import { NO_RACK, hostsIn } from '../selection.js';
  import { typeOf } from '../lib/model.js';
  let { selection, model, facts, onsite, onrack, onhost } = $props();
  const placement = $derived(facts?.placement || {});
  const all = $derived(model?.entities || []);
  const of = (type) => all.filter((e) => typeOf(e) === type);
  const label = (e) => e.name || e.id;
  const sites = $derived(of('site'));
  const racks = $derived(of('rack').filter((r) => !selection.site || placement[r.id]?.site === selection.site));
  const hostEntities = $derived(of('host'));
  const hosts = $derived(hostsIn({ site: selection.site, rack: selection.rack }, hostEntities.map((h) => h.id), placement));
  const hasRackless = $derived(hostEntities.some((h) => !placement[h.id]?.rack && (!selection.site || placement[h.id]?.site === selection.site)));
  const entity = (id) => hostEntities.find((h) => h.id === id);
</script>
<nav aria-label="Selection">
  <label>Site
    <select value={selection.site} onchange={(e) => onsite(e.currentTarget.value)}>
      <option value="">All sites</option>
      {#each sites as s}<option value={s.id}>{label(s)}</option>{/each}
    </select>
  </label>
  <label>Rack
    <select value={selection.rack} onchange={(e) => onrack(e.currentTarget.value)}>
      <option value="">All racks</option>
      {#each racks as r}<option value={r.id}>{label(r)}</option>{/each}
      {#if hasRackless}<option value={NO_RACK}>{NO_RACK}</option>{/if}
    </select>
  </label>
  <label>Host
    <select value={selection.host} onchange={(e) => onhost(e.currentTarget.value)}>
      <option value="">All hosts</option>
      {#each hosts as id}<option value={id}>{label(entity(id))}{entity(id).origin === 'observed-only' ? ' (not declared)' : ''}</option>{/each}
    </select>
  </label>
</nav>
