import { expect, test } from '@playwright/test';
import { goToProfile, goToSettings, openApp, waitForDashboard } from './helpers';

test.use({ deviceScaleFactor: 1 });

test('shows all main destinations and supports navigation between them', async ({
  page,
}) => {
  await openApp(page);
  await waitForDashboard(page);

  // Compact windows list five tabs; wider ones keep Profile and Settings as
  // icon buttons at the bottom of the navigation rail.
  const compact = (page.viewportSize()?.width ?? 0) < 600;
  const tabs = ['Dashboard', 'My Inventory', 'Shopping List'];
  if (compact) tabs.push('Profile', 'Settings');
  for (const tab of tabs) {
    await expect(page.getByRole('tab', { name: tab })).toBeVisible();
  }
  if (!compact) {
    for (const name of ['Profile', 'Settings']) {
      await expect(page.getByRole('button', { name, exact: true })).toBeVisible();
      await expect(page.getByRole('tab', { name })).toHaveCount(0);
    }
  }

  await page.getByRole('tab', { name: 'My Inventory' }).click();
  await expect(page.getByRole('tab', { name: 'My Inventory' })).toHaveAttribute('aria-selected', 'true');

  await page.getByRole('tab', { name: 'Shopping List' }).click();
  await expect(page.getByRole('tab', { name: 'Shopping List' })).toHaveAttribute('aria-selected', 'true');

  await goToSettings(page);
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
