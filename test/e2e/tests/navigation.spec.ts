import { expect, test } from '@playwright/test';
import { goToProfile, goToSettings, openApp, waitForDashboard } from './helpers';

test.use({ deviceScaleFactor: 1 });

test('shows all main destinations and supports navigation between them', async ({
  page,
}) => {
  await openApp(page);
  await waitForDashboard(page);

  // Compact windows list four tabs; wider ones keep Settings as an icon
  // button at the bottom of the navigation rail.
  const compact = (page.viewportSize()?.width ?? 0) < 600;
  const tabs = ['Dashboard', 'My Inventory', 'Shopping List'];
  if (compact) tabs.push('Settings');
  for (const tab of tabs) {
    await expect(page.getByRole('tab', { name: tab })).toBeVisible();
  }
  await expect(page.getByRole('tab', { name: 'Profile' })).toHaveCount(0);
  if (!compact) {
    await expect(page.getByRole('button', { name: 'Settings', exact: true })).toBeVisible();
    await expect(page.getByRole('tab', { name: 'Settings' })).toHaveCount(0);
  }

  await page.getByRole('tab', { name: 'My Inventory' }).click();
  await expect(page.getByRole('tab', { name: 'My Inventory' })).toHaveAttribute('aria-selected', 'true');

  await page.getByRole('tab', { name: 'Shopping List' }).click();
  await expect(page.getByRole('tab', { name: 'Shopping List' })).toHaveAttribute('aria-selected', 'true');

  await goToSettings(page);
  await page.getByRole('button', { name: 'Import and export', exact: true }).click();
  await expect(page.getByText('DATA EXPORT', { exact: true })).toBeVisible({ timeout: 15_000 });

  await goToProfile(page);
  await expect(page.getByText('Log Out', { exact: true })).toBeVisible({ timeout: 15_000 });

  await page.getByRole('tab', { name: 'Dashboard' }).click();
  await expect(page.getByRole('tab', { name: 'Dashboard' })).toHaveAttribute('aria-selected', 'true');
  await expect(page.getByText('Quick Actions')).toBeVisible();
});

test('dashboard renders insights and quick actions', async ({ page }) => {
  await openApp(page);
  await waitForDashboard(page);

  await expect(page.getByText('Insights', { exact: true })).toBeVisible();
  await expect(page.getByText('Quick Actions')).toBeVisible();
  await expect(page.getByText('Overview')).toHaveCount(0);
  await expect(page.getByText('Register Expiry')).toHaveCount(0);
  await expect(page.getByText('Import', { exact: true }).first()).toBeVisible();
  await expect(page.getByText('Export', { exact: true }).first()).toBeVisible();
});
