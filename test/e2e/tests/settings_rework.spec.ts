import { readFile } from 'node:fs/promises';
import { expect, test, type Download, type Page } from '@playwright/test';
import { goToProfile, goToSettings, openApp, waitForDashboard } from './helpers';

const CSV_HEADER =
  'section,collection_name,collection_type,product_name,category,barcode,' +
  'quantity,expiration_date,notes\r\n';

// Tall viewports keep every settings row on screen, so none is scrolled out of
// the semantics tree. The width decides the platform-adaptive layout.
async function openSettings(page: Page, width: number) {
  await page.setViewportSize({ width, height: 2600 });
  await openApp(page);
  await waitForDashboard(page);
  await goToSettings(page);
  await page.getByRole('button', { name: 'Import and export', exact: true }).click();
  await expect(page.getByText('DATA EXPORT', { exact: true })).toBeVisible({
    timeout: 15_000,
  });
}

async function downloadBy(page: Page, buttonName: string): Promise<Download> {
  const button = page.getByRole('button', { name: buttonName, exact: true });
  // The button is disabled while an earlier export is still finishing.
  await expect(button).toBeEnabled();
  const download = page.waitForEvent('download');
  await button.dispatchEvent('click');
  return download;
}

async function contentOf(download: Download): Promise<string> {
  return readFile(await download.path(), 'utf8');
}

test.describe('Settings rework', () => {
  test('wide windows keep a centered column of preferences', async ({ page }) => {
    await openSettings(page, 1280);

    await page.getByRole('button', { name: 'Functionality', exact: true }).click();
    await expect(page.getByText('PERMISSIONS', { exact: true })).toBeVisible();
    const header = await page.getByText('PERMISSIONS', { exact: true }).boundingBox();
    expect(header, 'section header should have a bounding box').not.toBeNull();
    // The section sits in the detail pane, past the hub.
    expect(header!.x).toBeGreaterThan(250);

    await expect(
      page.getByRole('switch', { name: /Camera access/ }),
    ).toBeChecked();

    await expect(page.getByText('Delete Account')).toHaveCount(0);
    await page.getByRole('button', { name: 'Profile', exact: true }).click();
    await expect(page.getByText('bob@example.com')).toBeVisible();
  });

  test('the profile page holds the account, connections and removal', async ({
    page,
  }) => {
    await page.setViewportSize({ width: 1280, height: 2600 });
    await openApp(page);
    await waitForDashboard(page);
    await goToProfile(page);

    await expect(page.getByText('bob@example.com', { exact: true })).toBeVisible({
      timeout: 15_000,
    });
    // The seeded account signs in with a password only.
    await expect(
      page.getByRole('button', { name: 'Forgot Password' }),
    ).toBeVisible();
    await expect(page.getByText('Add password')).toHaveCount(0);
    await expect(page.getByText('Change Email', { exact: true })).toBeVisible();
    await expect(page.getByText('Log Out', { exact: true })).toBeVisible();
    await expect(page.getByText('Delete Account')).toBeVisible();
    await page.getByRole('button', { name: 'Social connections', exact: true }).click();
    for (const provider of ['Google', 'Facebook']) {
      await expect(
        page.getByRole('button', { name: `Connect ${provider}` }),
      ).toBeVisible();
    }
  });

  test('the language pill switches the language in place', async ({ page }) => {
    await openSettings(page, 1280);

    await page.getByRole('button', { name: 'Appearance', exact: true }).click();
    await page
      .getByRole('button', { name: 'Norwegian', exact: true })
      .dispatchEvent('click');
    await expect(page.getByRole('button', { name: 'Funksjonalitet', exact: true })).toBeVisible();
    await expect(page.getByRole('dialog')).toHaveCount(0);

    await page
      .getByRole('button', { name: 'Engelsk', exact: true })
      .dispatchEvent('click');
    await expect(page.getByRole('button', { name: 'Functionality', exact: true })).toBeVisible();
  });

  test('wide export downloads CSV by default and JSON on request', async ({
    page,
  }) => {
    await openSettings(page, 1280);
    await expect(page.getByText(/(\d+) of \1 selected/)).toBeVisible();

    const csv = await downloadBy(page, 'Download');
    expect(csv.suggestedFilename()).toMatch(
      /^foodsavr-export-\d{4}-\d{2}-\d{2}\.csv$/,
    );
    const text = await contentOf(csv);
    expect(text.startsWith(`\uFEFF${CSV_HEADER}`)).toBeTruthy();

    // The confirmation appears once the export has finished.
    await expect(
      page.getByText(`Downloaded ${csv.suggestedFilename()}`).first(),
    ).toBeVisible();

    await page
      .getByRole('button', { name: 'JSON', exact: true })
      .dispatchEvent('click');
    const json = await downloadBy(page, 'Download');
    expect(json.suggestedFilename()).toMatch(/\.json$/);
    const data = JSON.parse(await contentOf(json));
    expect(data.application).toBe('foodsavr');
    expect(Array.isArray(data.collections)).toBeTruthy();
    expect(Array.isArray(data.products)).toBeTruthy();
  });

  test('narrow export downloads everything in one tap', async ({ page }) => {
    await openSettings(page, 390);
    await expect(page.getByRole('checkbox')).toHaveCount(0);

    const csv = await downloadBy(page, 'Export all (CSV)');
    expect(csv.suggestedFilename()).toMatch(/\.csv$/);
    const text = await contentOf(csv);
    expect(text.startsWith(`\uFEFF${CSV_HEADER}`)).toBeTruthy();
  });
});
