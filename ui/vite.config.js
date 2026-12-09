import { createReadStream, statSync } from 'node:fs';
import { dirname, join, normalize, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';
import { svelte } from '@sveltejs/vite-plugin-svelte';

const here = dirname(fileURLToPath(import.meta.url));

// dev and preview only: serve an export directory at /export/ (SAM_EXPORT_DIR, default the
// fixture). A deployment serves the exporter's output beside the built site instead.
function serveExport() {
  const root = resolve(process.env.SAM_EXPORT_DIR || join(here, 'fixtures/export'));
  const middleware = (req, res, next) => {
    if (!req.url.startsWith('/export/')) return next();
    // Decoded once, like any static server; the exporter's file names contain a literal %3A (URL: %253A).
    let file = '';
    try { file = normalize(join(root, decodeURIComponent(req.url.slice('/export/'.length).split('?')[0]))); } catch { /* malformed escape: refused below */ }
    if (!file.startsWith(root + sep)) { res.statusCode = 403; return res.end(); }
    try {
      if (!statSync(file).isFile()) throw new Error('not a file');
      res.setHeader('Content-Type', 'application/json');
      res.setHeader('Cache-Control', 'no-store');
      createReadStream(file).pipe(res);
    } catch { res.statusCode = 404; res.end(); }
  };
  return {
    name: 'sam-serve-export',
    configureServer(s) { s.middlewares.use(middleware); },
    configurePreviewServer(s) { s.middlewares.use(middleware); },
  };
}

export default defineConfig({
  plugins: [svelte(), serveExport()],
  base: './',
  test: { include: ['src/**/*.test.js'] },
});
