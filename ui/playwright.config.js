import { defineConfig } from '@playwright/test';

// Smoke test against the built site and the synthetic fixture export (served by vite preview).
export default defineConfig({
  testDir: 'e2e',
  use: { baseURL: 'http://127.0.0.1:4173' },
  webServer: { command: 'npx vite build && npx vite preview --host 127.0.0.1 --port 4173 --strictPort', url: 'http://127.0.0.1:4173', reuseExistingServer: false, timeout: 120_000 },
});
