<script>
  import Badge from './Badge.svelte';
  import MetricGraph from './MetricGraph.svelte';
  import { loadChanges, loadRaw } from '../lib/data.js';
  import { RANGES, attributeRows, hostOf, latestMetrics, relationGroups, transitiveDependents } from '../lib/model.js';
  import { entityHref } from '../lib/route.js';
  let { entity, model, facts, manifest } = $props();
  let range = $state('7 d'), transitive = $state(false), changes = $state(null), raw = $state(null);
  const known = (id) => (model.entities || []).some((e) => e.id === id);
  const attrs = $derived(attributeRows(entity, facts));
  const metrics = $derived(latestMetrics(model, entity.id));
  const hostStatus = $derived(manifest.hosts.find((h) => h.host_id === (hostOf(facts, entity.id) || metrics[0]?.host_id))?.status);
  const deps = $derived(relationGroups(facts?.dependencies?.[entity.id]));
  const dependents = $derived(relationGroups(facts?.dependents?.[entity.id]));
  const deepDeps = $derived(facts?.dependencies_transitive?.[entity.id] || []);
  const deepDependents = $derived(transitiveDependents(facts, entity.id));
  let latest = 0;
  $effect(() => {
    const mine = ++latest, id = entity.id;
    changes = null; raw = null;
    loadChanges(id).then((c) => { if (mine === latest) changes = c || []; }, () => { if (mine === latest) changes = []; });
    loadRaw(id).then((r) => { if (mine === latest) raw = r; }, () => {});
  });
  const show = (v) => (v === undefined ? '—' : typeof v === 'string' ? v : JSON.stringify(v));
</script>
{#snippet links(ids)}
  <ul class="links">{#each ids as id}<li>{#if known(id)}<a href={entityHref(id)}>{id}</a>{:else}{id}{/if}</li>{:else}<li class="muted">none</li>{/each}</ul>
{/snippet}
{#snippet groups(list)}
  {#each list as [type, rels]}
    <h4>{type}</h4>
    {@render links(rels.map((r) => r.id))}
  {:else}<p class="muted">none</p>{/each}
{/snippet}
<article data-entity={entity.id}>
  <h1>{entity.name || entity.id}</h1>
  <dl class="identity">
    <dt>id</dt><dd>{entity.id}</dd>
    <dt>type</dt><dd>{entity.type}</dd>
    <dt>origin</dt><dd><Badge state={entity.origin} /></dd>
    <dt>status</dt><dd>{entity.status}</dd>
    {#if facts?.health?.[entity.id]}<dt>health</dt><dd><Badge state={facts.health[entity.id]} /></dd>{/if}
    <dt>provenance</dt><dd>{entity.provenance || '—'}</dd>
  </dl>

  <h2>Relationships <label class="inline"><input type="checkbox" bind:checked={transitive} /> transitive</label></h2>
  <div class="two">
    <section aria-label="Dependencies"><h3>Dependencies</h3>
      {#if transitive}{@render links(deepDeps)}{:else}{@render groups(deps)}{/if}</section>
    <section aria-label="Dependents"><h3>Dependents</h3>
      {#if transitive}{@render links(deepDependents)}{:else}{@render groups(dependents)}{/if}</section>
  </div>

  <h2>Attributes</h2>
  {#if attrs.length}
    <table aria-label="Attributes">
      <thead><tr><th>name</th><th>declared</th><th>observed</th><th>state</th><th>source</th><th>observed at</th></tr></thead>
      <tbody>
        {#each attrs as a}
          <tr class:drift={a.drift}>
            <td>{a.name}</td><td>{show(a.declared)}</td><td>{a.observed === undefined ? a.state : show(a.observed)}</td>
            <td><Badge state={a.state} />{#if a.drift} <Badge state="drift" />{/if}</td><td>{a.source}</td><td>{a.at || '—'}</td>
          </tr>
        {/each}
      </tbody>
    </table>
  {:else}<p class="muted">No attributes.</p>{/if}

  <h2>Metrics</h2>
  {#if metrics.length}
    <table aria-label="Metrics">
      <thead><tr><th>metric</th><th>value</th><th>unit</th><th>observed at</th><th>state</th></tr></thead>
      <tbody>
        {#each metrics as m}
          <tr>
            <td>{m.metric}</td><td>{m.status === 'unknown' ? 'unknown' : show(m.value)}</td><td>{m.unit || ''}</td><td>{m.observed_at}</td>
            <td><Badge state={m.status === 'unknown' ? 'unknown' : hostStatus === 'stale' ? 'stale' : 'current'} /></td>
          </tr>
        {/each}
      </tbody>
    </table>
    <div class="ranges" role="group" aria-label="Range">
      {#each Object.keys(RANGES) as r}<button class:active={range === r} aria-pressed={range === r} onclick={() => (range = r)}>{r}</button>{/each}
    </div>
    {#each metrics as m (m.metric)}<MetricGraph id={entity.id} metric={m.metric} unit={m.unit} {range} exportedAt={manifest.generated_at} />{/each}
  {:else}<p class="muted">No metrics.</p>{/if}

  <h2>Attribute changes</h2>
  {#if changes?.length}
    <table aria-label="Attribute changes">
      <thead><tr><th>attribute</th><th>from</th><th>to</th><th>at</th><th>commit</th></tr></thead>
      <tbody>{#each changes as c}<tr><td>{c.attribute}</td><td>{show(c.from_value)}</td><td>{show(c.to_value)}</td><td>{c.to_at}</td><td>{String(c.to_commit).slice(0, 8)}</td></tr>{/each}</tbody>
    </table>
  {:else}<p class="muted">{changes === null ? 'Loading…' : 'No attribute changes.'}</p>{/if}

  {#if raw}<details><summary>smart_raw (latest)</summary><pre>{JSON.stringify(raw, null, 2)}</pre></details>{/if}
</article>
