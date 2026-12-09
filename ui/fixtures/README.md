Synthetic export fixture for the UI tests, generated from `examples/reference-infrastructure.json`:
`node fixtures/generate.mjs` (or `make ui-fixture`) rewrites `fixtures/export/`. Production observations and
checkpoints must not be committed. `derived.json` here is a fixture-only approximation of the engine's
output (same shape); a real export always comes from `sam-export`.

`npm run dev` and `npm run preview` serve `fixtures/export` at `/export/`; set `SAM_EXPORT_DIR=<dir>` to view a real export instead.
