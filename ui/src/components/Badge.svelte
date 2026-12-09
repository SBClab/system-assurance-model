<script>
  // Text plus class: unknown, absent and stale never look like a healthy value, and colour is not the only cue.
  let { state, label = state } = $props();
  const kind = $derived(
    ['healthy', 'current', 'accepted', 'unchanged', 'observed'].includes(state) ? 'ok'
    : ['degraded', 'stale'].includes(state) ? 'warn'
    : ['critical', 'rejected', 'silent'].includes(state) ? 'bad' : 'none');
</script>
<span class="badge {kind} {state}" data-state={state}>{label}</span>
