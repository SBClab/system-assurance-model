<script>
  import { onMount } from 'svelte';
  import uPlot from 'uplot';
  import 'uplot/dist/uPlot.min.css';
  // data: [[unix seconds], [values or null]]; null values are gaps, not zeros.
  let { data, label, unit = '' } = $props();
  let box, plot;
  const opts = (width) => ({
    width, height: 200,
    series: [{}, { label: `${label}${unit ? ` (${unit})` : ''}`, stroke: '#1f6feb', width: 1.5, spanGaps: false, points: { show: data[0].length < 80 } }],
    axes: [{}, { size: 70 }],
  });
  onMount(() => {
    plot = new uPlot(opts(box.clientWidth || 600), data, box);
    const ro = new ResizeObserver(() => plot.setSize({ width: box.clientWidth || 600, height: 200 }));
    ro.observe(box);
    return () => { ro.disconnect(); plot.destroy(); };
  });
  $effect(() => { if (plot) plot.setData(data); });
</script>
<div bind:this={box} class="chart" role="img" aria-label="Graph of {label}"></div>
