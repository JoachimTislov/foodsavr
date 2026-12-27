import { expect, test } from '@playwright/test';
import {
  goToMode,
  goToProfile,
  goToSettings,
  openApp,
  waitForDashboard,
} from './helpers';

test.use({ deviceScaleFactor: 1 });

test('shows all main destinations and supports navigation between them', async ({
  page,
}) => {
  await openApp(page);
  await waitForDashboard(page);

  const expanded = (page.viewportSize()?.width ?? 0) >= 840;
  if (expanded) {
    for (const tab of ['Dashboard', 'My Inventory', 'Shopping List']) {
      await expect(page.getByRole('tab', { name: tab })).toBeVisible();
    }
  } else {
    await expect(
      page.getByRole('button', { name: /Switch mode|Bytt modus/ }),
    ).toBeVisible();
  }
  await expect(page.getByRole('tab', { name: 'Profile' })).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Settings', exact: true })).toBeVisible();
  await expect(page.getByRole('tab', { name: 'Settings' })).toHaveCount(0);

  await goToMode(page, 'My Inventory');
  if (expanded) {
    await expect(page.getByRole('tab', { name: 'My Inventory' })).toHaveAttribute(
      'aria-selected',
      'true',
    );
  }

  await goToMode(page, 'Shopping List');
  if (expanded) {
    await expect(page.getByRole('tab', { name: 'Shopping List' })).toHaveAttribute(
      'aria-selected',
      'true',
    );
  }

  await goToSettings(page);
  await expect(page.getByText('DATA EXPORT', { exact: true })).toBeVisible({ timeout: 15_000 });

  await goToProfile(page);
  await expect(page.getByText('Log Out', { exact: true })).toBeVisible({ timeout: 15_000 });

  await goToMode(page, 'Dashboard');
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
