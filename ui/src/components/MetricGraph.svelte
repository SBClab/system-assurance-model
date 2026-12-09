<script>
  import Chart from './Chart.svelte';
  import { loadSeries } from '../lib/data.js';
  import { isCounter, seriesData } from '../lib/model.js';
  let { id, metric, unit = '', range, exportedAt } = $props();
  let points = $state(null), error = $state(''), rate = $state(true);
  let latest = 0; // only the newest request may set the points
  const counter = $derived(points ? isCounter(points) : false);
  const showRate = $derived(counter && rate);
  const data = $derived(points?.length ? seriesData(points, showRate) : null);
  $effect(() => {
    const mine = ++latest;
    points = null; error = '';
    loadSeries(id, metric, range, exportedAt).then((p) => { if (mine === latest) points = p; }, (e) => { if (mine === latest) error = e.message; });
  });
</script>
<section class="graph" data-metric={metric}>
  <h4>{metric}
    {#if counter}
      <label class="inline"><input type="checkbox" bind:checked={rate} /> rate per second (off: cumulative)</label>
    {/if}
  </h4>
  {#if error}<p class="error">{error}</p>
  {:else if points === null}<p class="muted">Loading…</p>
  {:else if !data}<p class="muted">No history in this range.</p>
  {:else}
    {#key showRate}<Chart {data} label={showRate ? `${metric} rate` : metric} unit={showRate ? `${unit}/s` : unit} />{/key}
  {/if}
</section>
