<script>
  import Badge from './Badge.svelte';
  import { groupBy, typeOf } from '../lib/model.js';
  import { entityHref } from '../lib/route.js';
  let { entities, facts, selectedId = '', filter = $bindable('') } = $props();
  const groups = $derived(groupBy(entities, typeOf));
</script>
<aside aria-label="Entities">
  <input type="search" placeholder="Filter entities" bind:value={filter} />
  {#each groups as [type, items]}
    <h3>{type.replace("_", " ")}</h3>
    <ul class="entities">
      {#each items as e}
        <li class:active={e.id === selectedId}>
          <a href={entityHref(e.id)}>{e.name || e.id}</a>
          {#if facts?.health?.[e.id]}<Badge state={facts.health[e.id]} />{/if}
          {#if e.origin === "observed-only"}<Badge state={e.origin} />{/if}
        </li>
      {/each}
    </ul>
  {:else}
    <p class="muted">No entities in this selection.</p>
  {/each}
</aside>
