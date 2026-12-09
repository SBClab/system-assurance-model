<script>
  import Badge from './Badge.svelte';
  import { ageLabel } from '../lib/model.js';
  import { hostHref } from '../lib/route.js';
  let { manifest, auto = $bindable(false), onreload } = $props();
</script>
<header>
  <div class="title">
    <strong>{manifest?.system_id || 'System Assurance'}</strong>
    {#if manifest}<small>Model {manifest.system_revision} · Engine {manifest.engine_revision.slice(0, 8)} · Exported {manifest.generated_at}</small>{/if}
  </div>
  <div class="controls">
    <label class="inline"><input type="checkbox" bind:checked={auto} /> Auto-refresh</label>
    <button onclick={onreload}>Reload</button>
  </div>
</header>
{#if manifest?.hosts}
  <ul class="hosts" aria-label="Host verification">
    {#each manifest.hosts as h}
      <li data-host={h.host_id}>
        <a href={hostHref(h.host_id)}>{h.host_id.replace('host:', '')}</a>
        <Badge state={h.status} />
        <span class="age">{ageLabel(h.generated_at, manifest.generated_at)}</span>
        {#each h.findings as f}<span class="finding" title={f.message}>{f.code}</span>{/each}
      </li>
    {/each}
  </ul>
{/if}
