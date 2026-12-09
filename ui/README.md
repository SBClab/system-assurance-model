# Read-only system UI

Svelte 5 + Vite single-page app; uPlot for graphs. It only reads the static export of `sam-export`
(`manifest.json`, `model.json`, `derived.json`, `series/`, `changes/`, `raw/` under `export/` beside the site)
and has no credentials or writes. See [docs/ui.md](../docs/ui.md) and
[docs/architecture/export-format.md](../docs/architecture/export-format.md).

    make ui          # npm ci && npm run build  -> ui/dist
    make ui-test     # Vitest, then Playwright on ui/fixtures/export
    make ui-fixture  # regenerate the synthetic fixture export
