<script>
  import { onMount } from 'svelte';
  import Header from './components/Header.svelte';
  import SelectionBar from './components/SelectionBar.svelte';
  import EntityList from './components/EntityList.svelte';
  import EntityView from './components/EntityView.svelte';
  import { loadCore, loadManifest } from './lib/data.js';
  import { listEntities, typeOf } from './lib/model.js';
  import { hostHref, parseRoute } from './lib/route.js';
  import { scopeIds, selectHost, selectRack, selectSite } from './selection.js';

  let core = $state(null), error = $state(''), auto = $state(false), filter = $state('');
  let route = $state(parseRoute(location.hash));
  let sel = $state({ site: '', rack: '', host: '' });

  const placement = $derived(core?.derived?.placement || {});
  const hostIds = $derived((core?.model.entities || []).filter((e) => typeOf(e) === 'host').map((e) => e.id));
  const entities = $derived(core ? listEntities(core.model, scopeIds(sel, hostIds, core.derived), filter) : []);
  const current = $derived(route.name === 'entity' ? core?.model.entities.find((e) => e.id === route.id) : null);

  function applyRoute() {
    route = parseRoute(location.hash);
    if (route.name === 'host' && core) sel = selectHost(sel, route.id, placement);
  }
  async function load() {
    try { core = await loadCore(); error = ''; applyRoute(); } catch (e) { error = e.message; }
  }
  // Reload when the exporter has published a new manifest (it is written last).
  async function poll() {
    if (!auto || !core) return;
    try { if ((await loadManifest()).generated_at !== core.manifest.generated_at) await load(); } catch { /* keep the data shown */ }
  }
  onMount(() => {
    load();
    addEventListener('hashchange', applyRoute);
    const timer = setInterval(poll, 60_000);
    return () => { removeEventListener('hashchange', applyRoute); clearInterval(timer); };
  });

  const leaveHostRoute = () => { if (route.name === 'host' && route.id !== sel.host) location.hash = '#/'; };
  const chooseSite = (v) => { sel = selectSite(sel, v, placement); leaveHostRoute(); };
  const chooseRack = (v) => { sel = selectRack(sel, v, placement); leaveHostRoute(); };
  const chooseHost = (v) => { sel = selectHost(sel, v, placement); location.hash = v ? hostHref(v) : '#/'; };
</script>
<svelte:head><title>{core?.manifest.system_id || 'System Assurance'}</title></svelte:head>
<Header manifest={core?.manifest} bind:auto onreload={load} />
{#if error}
  <p class="error" role="alert">Export unavailable: {error}</p>
{:else if core}
  <SelectionBar selection={sel} model={core.model} facts={core.derived} onsite={chooseSite} onrack={chooseRack} onhost={chooseHost} />
  <main>
    <EntityList {entities} facts={core.derived} selectedId={route.name === 'entity' ? route.id : ''} bind:filter />
    {#if route.name === 'entity'}
      {#if current}{#key current.id}<EntityView entity={current} model={core.model} facts={core.derived} manifest={core.manifest} />{/key}
      {:else}<article><h1>Unknown entity</h1><p>{route.id} is not in this export. <a href="#/">Back to the list</a></p></article>{/if}
    {:else}
      <article><h1>{sel.host || sel.rack || sel.site || 'All entities'}</h1><p class="muted">{entities.length} entities. Pick one in the list.</p></article>
    {/if}
  </main>
{:else}<p class="muted pad">Loading…</p>{/if}
