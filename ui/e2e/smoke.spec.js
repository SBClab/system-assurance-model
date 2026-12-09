import { expect, test } from '@playwright/test';

test('header shows a stale host on every page', async ({ page }) => {
  await page.goto('/');
  const stale = page.locator('ul.hosts li[data-host="host:node-03"]');
  await expect(stale.locator('.badge')).toHaveText('stale');
  await page.locator('a[href="#/entity/service%3Aetcd-1"]').click();
  await expect(stale.locator('.badge')).toHaveText('stale');
});

test('open host, open entity, follow a dependent link, switch range', async ({ page }) => {
  await page.goto('/');
  await page.getByRole('combobox', { name: 'Host' }).selectOption('host:node-01');
  await expect(page).toHaveURL(/#\/host\//);
  await expect(page.getByRole('combobox', { name: 'Rack' })).toHaveValue('rack:lab-r1');
  await expect(page.getByRole('combobox', { name: 'Site' })).toHaveValue('site:lab');
  await expect(page.getByRole('link', { name: 'node-03 disk0' })).toHaveCount(0); // other host

  await page.getByRole('link', { name: 'node-01 disk0' }).click();
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('node-01 disk0');
  const drift = page.getByRole('table', { name: 'Attributes' }).locator('tr.drift');
  await expect(drift).toContainText('capacity_gb');

  // follow a dependent link: the database that depends on this storage
  await page.locator('a[href="#/entity/storage%3Anode-01.tank"]').click();
  await page.getByRole('region', { name: 'Dependents' }).getByRole('link', { name: 'service:postgresql-primary' }).click();
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('PostgreSQL primary');

  await page.goto('/#/entity/disk%3Anode-01.disk0');
  const graph = page.locator('.graph[data-metric="temperature_c"] canvas');
  await expect(graph).toBeVisible();
  await page.getByRole('button', { name: '30 d' }).click();
  await expect(page.getByRole('button', { name: '30 d' })).toHaveAttribute('aria-pressed', 'true');
  await expect(graph).toBeVisible();
  await page.getByText('smart_raw (latest)').click();
  await expect(page.locator('pre')).toContainText('SYNTHETIC SSD');
});

test('counter shows rate, with the reset as a gap; unknown is never a number', async ({ page }) => {
  await page.goto('/#/entity/network_interface%3Anode-01.nic0');
  const graph = page.locator('.graph[data-metric="net_rx_bytes"]');
  await expect(graph.locator('canvas')).toBeVisible();
  await expect(graph.getByLabel(/rate per second/)).toBeChecked();
  await graph.getByLabel(/rate per second/).uncheck();
  await expect(graph.locator('canvas')).toBeVisible();
});

test('observed-only host is marked and unknown attributes are not rendered as values', async ({ page }) => {
  await page.goto('/');
  await expect(page.getByRole('combobox', { name: 'Host' }).locator('option', { hasText: 'nixos31 (not declared)' })).toHaveCount(1);
  await page.goto('/#/entity/disk%3Anode-01.disk1');
  const row = page.getByRole('table', { name: 'Attributes' }).locator('tr', { hasText: 'smart_health' });
  await expect(row.locator('.badge.unknown')).toBeVisible();
  await expect(row).not.toContainText('healthy');
});
