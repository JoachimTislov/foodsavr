import { expect, test } from '@playwright/test';
import {
  deleteUserCollections,
  getDevUserUid,
  openApp,
  waitForDashboard,
} from './helpers';

test.describe('Responsive design system and platform affordances (#532)', () => {
  // Pixel 7's default DPR on a 1280 viewport overflows Flutter web's canvas
  // and drops the dashboard body from the semantics tree (#757).
  test.use({ deviceScaleFactor: 1 });

  test('wide windows render clickable breadcrumbs for nested routes and navigate back', async ({
    page,
  }) => {
    // Any window of 600px or more shows breadcrumbs, touch device or not.
    await page.setViewportSize({ width: 1280, height: 1200 });
    await openApp(page);
    await waitForDashboard(page);

    await page.getByRole('button', { name: 'Product registry', exact: true }).click();
    await expect(page).toHaveURL(/\/dashboard\/registry$/, { timeout: 15_000 });

    // The breadcrumbs replace the back button.
    const dashboardCrumb = page.getByRole('button', {
      name: 'Back to Dashboard',
      exact: true,
    });
    await expect(dashboardCrumb).toBeVisible({ timeout: 15_000 });
    await expect(
      page.getByRole('button', { name: 'Back', exact: true }),
    ).toHaveCount(0);
    await dashboardCrumb.click();

    await expect(page.getByText('Quick Actions')).toBeVisible({ timeout: 15_000 });
    await expect(page).toHaveURL(/\/dashboard$/);
  });

  test('narrow windows rely on the page back button instead of breadcrumbs', async ({
    page,
  }) => {
    await page.setViewportSize({ width: 390, height: 1200 });
    await openApp(page);
    await waitForDashboard(page);

    await page.getByRole('button', { name: 'Product registry', exact: true }).click();
    await expect(page).toHaveURL(/\/dashboard\/registry$/, { timeout: 15_000 });

    await expect(
      page.getByRole('button', { name: 'Back', exact: true }),
    ).toHaveCount(1);
    await expect(
      page.getByRole('button', { name: 'Back to Dashboard', exact: true }),
    ).toHaveCount(0);
  });

  for (const width of [390, 1280]) {
    test(`empty-state actions stay centered under the text at ${width}px`, async ({
      page,
    }) => {
      await deleteUserCollections(await getDevUserUid());
      await page.setViewportSize({ width, height: 800 });
      await openApp(page);
      await waitForDashboard(page);

      await page.getByRole('tab', { name: 'My Inventory' }).click();
      const title = page.getByText("You don't have an inventory yet");
      await expect(title).toBeVisible({ timeout: 15_000 });

      const titleBox = (await title.boundingBox())!;
      const actionBox = (await page
        .getByRole('button', { name: 'Create Inventory' })
        .boundingBox())!;
      const offset =
        titleBox.x + titleBox.width / 2 - (actionBox.x + actionBox.width / 2);
      expect(Math.abs(offset)).toBeLessThan(2);
    });
  }

  test('desktop keyboard shortcuts Ctrl+=, Ctrl+-, and Ctrl+0 control app zoom', async ({
    page,
  }) => {
    await page.setViewportSize({ width: 1280, height: 800 });
    await openApp(page);
    await waitForDashboard(page);

    await expect(page.getByRole('button', { name: '110%' })).toHaveCount(0);

    await page.keyboard.press('Control+Equal');
    await expect(page.getByRole('button', { name: '110%' })).toBeVisible({
      timeout: 10_000,
    });

    await page.keyboard.press('Control+Equal');
    await expect(page.getByRole('button', { name: '120%' })).toBeVisible();

    await page.keyboard.press('Control+Minus');
    await expect(page.getByRole('button', { name: '110%' })).toBeVisible();

    await page.keyboard.press('Control+Digit0');
    await expect(page.getByRole('button', { name: '110%' })).toHaveCount(0);
  });
});
