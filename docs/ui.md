# Read-only web UI

A static single-page app (`ui/`, Svelte 5, Vite, uPlot) that shows one system: its declared and observed entities,
their placement, relationships, attributes, metrics and history. It reads only the files that `sam-export` writes
([export format](architecture/export-format.md)); it does not evaluate model rules and cannot change anything.

## Build

    make ui            # ui/dist, needs node and npm
    make ui-test       # Vitest + Playwright smoke test on the synthetic fixture

The smoke test needs a Chromium for the pinned Playwright version: `cd ui && npx playwright install chromium` once.
`make ui-fixture` regenerates `ui/fixtures/export/` from `examples/reference-infrastructure.json`; the fixture is synthetic and
its `derived.json` only approximates the engine's output.

## Run

Development, against the fixture or a real export:

    cd ui && npm install && npm run dev                      # serves ui/fixtures/export at /export/
    cd ui && SAM_EXPORT_DIR=/path/to/export npm run dev       # a real export

Deployment: copy `ui/dist/*` to a web root and put the exporter's output directory at `export/` beside `index.html`
(`<root>/export/manifest.json`, ...). The snapshots contain serial numbers, addresses and host names, so serve the
site with the same access control as the observations repository. The server must decode the request URL once
(see the `%253A` note in the export format).

## Screens

Hash routes: `#/` (all entities), `#/host/<id>`, `#/entity/<id>`. Every entity has a link.

- **Header**: system id, model and engine revision, export time; per host its verification status and the age of its
  newest data. `stale`, `rejected` and `silent` hosts are marked on every page. Reload, and optional auto-refresh that reloads when the
  manifest's `generated_at` changes (checked every minute).
- **Selection bar**: site, rack, host. Choosing a host sets its rack and site; choosing a rack or site clears what is outside it.
  Hosts without a rack are under `(no rack)`; observed-only hosts are marked "not declared".
- **Entity list**: entities of the selected host, or of the hosts of the selected rack or site, grouped by type with health badges and a substring filter.
- **Entity view**: identity; dependencies and dependents by relationship type (or the transitive closure);
  attributes with declared and observed value, state and drift highlighted; latest metric values; graphs for 6 h, 24 h, 7 d, 30 d or all
  (counters show the rate, cumulative as a toggle; resets and unknown samples are gaps); attribute changes; the latest raw SMART document.

`unknown`, `absent` and `stale` have their own badges and are never shown as a healthy value or as zero.

## Tests

- `src/selection.test.js`: every site/rack/host combination, hosts without a rack, observed-only hosts.
- `src/lib/*.test.js`: entity list, relationships, attribute drift, series gaps, month ranges, routes, and that the fixture follows the manifest schema.
- `e2e/smoke.spec.js`: open a host, open an entity, follow a dependent link, switch the range, stale host badge, unknown attributes.

## Limits

- No series index: the UI probes month files (see the export format); `all` reaches back 24 months.
- Series are plotted as exported; there is no downsampling yet.
- The ranges end at the manifest's `generated_at`, not at the browser's clock, so an old export shows the data it has.
