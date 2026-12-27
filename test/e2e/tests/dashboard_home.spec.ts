import { expect, test, type Page } from '@playwright/test';
import {
  deleteSeededCollections,
  deleteUserCollections,
  deleteUserProducts,
  getCollectionNames,
  getDevUserUid,
  logOut,
  goToSettings,
  openApp,
  renameNewCollection,
  seedCollection,
  backToTab,
  waitForDashboard,
} from './helpers';

// An account without products or collections is the empty one.
test.beforeEach(async () => {
  const userId = await getDevUserUid();
  await deleteSeededCollections();
  await deleteUserCollections(userId);
  await deleteUserProducts(userId);
});

test.afterEach(async () => {
  await deleteSeededCollections();
});

const button = (page: Page, name: string | RegExp) =>
  page.getByRole('button', { name, exact: true });

async function openDashboard(page: Page, width: number) {
  // Wide + 2200px drops the dashboard body from Flutter web's semantics tree
  // next to the navigation rail, so Playwright never sees Quick Actions.
  // Compact still needs height for kickstarts below the actions.
  await page.setViewportSize({ width, height: width >= 600 ? 900 : 1400 });
  await openApp(page);
  await waitForDashboard(page);
  await expect(page.getByText('Quick Actions', { exact: true })).toBeVisible();
}

// Phones keep their own width; a wide window is only emulated on desktop.
const wideUnlessMobile = (isMobile: boolean) => (isMobile ? 390 : 1280);

test.describe('Dashboard as the home of the app (#532)', () => {
  // Keep the tall viewport within the headless renderer's physical size budget
  // while still exercising the compact layout and mobile input.
  test.use({ deviceScaleFactor: 1 });

  for (const width of [390, 1280]) {
    test(`shows inventory and shopping list sections at ${width}px`, async ({
      page,
      isMobile,
    }) => {
      test.skip(isMobile && width > 390, 'desktop layout');
      const userId = await getDevUserUid();
      await seedCollection({ id: 'e2e-home-fridge', name: 'E2E Fridge', userId, type: 'inventory' });
      await seedCollection({ id: 'e2e-home-weekend', name: 'E2E Weekend', userId, type: 'shoppingList' });
      await openDashboard(page, width);

      await expect(button(page, /^E2E Weekend /)).toBeVisible();
      await expect(button(page, 'Add Inventory')).toBeVisible();
      await expect(button(page, 'Add Shopping List')).toBeVisible();
      await expect(page.getByText('View All')).toHaveCount(0);

      await button(page, /^E2E Fridge /).click();
      await expect(button(page, 'Delete collection')).toBeVisible();
    });
  }

  test('empty sections offer to create, and the new inventory appears in place', async ({
    page,
    isMobile,
  }) => {
    const userId = await getDevUserUid();
    await openDashboard(page, wideUnlessMobile(isMobile));

    await expect(page.getByText("You don't have an inventory yet")).toBeVisible();
    await expect(page.getByText("You don't have a shopping list yet")).toBeVisible();

    // No name dialog: the inventory is saved under a default name and opens
    // with its title ready to be renamed.
    await button(page, 'New Inventory').click();
    await renameNewCollection(page, 'E2E Pantry');
    await backToTab(page, 'Dashboard');

    await expect(button(page, /^E2E Pantry /)).toBeVisible();
    await expect(page.getByText("You don't have an inventory yet")).toHaveCount(0);
    await expect
      .poll(() => getCollectionNames(userId, 'inventory'))
      .toEqual(['E2E Pantry']);
  });

  test('import opens the Intake Import view and export opens as a modal', async ({
    page,
    isMobile,
  }) => {
    await openDashboard(page, wideUnlessMobile(isMobile));

    await button(page, 'Import').click();
    await expect(page).toHaveURL(/\/import$/);
    await expect(
      page.getByText('Choose how groceries enter the app.'),
    ).toBeVisible();
    await expect(button(page, 'Scan a receipt')).toBeVisible();
    await expect(button(page, 'Scan a barcode')).toBeVisible();
    await expect(button(page, 'Paste a shopping list')).toBeVisible();
    await expect(button(page, 'Pick from the catalog')).toBeVisible();
    await expect(button(page, 'Loyalty Cards')).toBeVisible();
    await expect(button(page, 'Import items')).toHaveCount(0);
    await page.getByRole('button', { name: /^Back( Back)?$/ }).click();
    await expect(page).toHaveURL(/\/dashboard$/);
    await expect(page.getByText('Quick Actions', { exact: true })).toBeVisible();

    await button(page, 'Export').click();
    await expect(page.getByText('DATA EXPORT', { exact: true })).toBeVisible();
    const download = page.waitForEvent('download');
    await button(page, isMobile ? 'Export all (CSV)' : 'Download').dispatchEvent(
      'click',
    );
    expect((await download).suggestedFilename()).toMatch(/\.csv$/);
    await expect(page).toHaveURL(/\/dashboard$/);
  });

  test('receipt photo scanning is available on web, and integrations stay hidden', async ({
    page,
    isMobile,
  }) => {
    await openDashboard(page, wideUnlessMobile(isMobile));

    // The web receipt flow accepts a photo even without a live text scanner.
    await expect(button(page, 'Receipts registered Scan Receipt')).toBeEnabled();
    await expect(button(page, 'Integrations')).toHaveCount(0);
  });

  test('the language toggle in Settings retranslates the shell', async ({
    page,
    isMobile,
  }) => {
    await openDashboard(page, wideUnlessMobile(isMobile));
    await goToSettings(page);

    await button(page, 'Norwegian').dispatchEvent('click');
    if (isMobile) {
      await page.getByRole('button', { name: /Bytt modus/ }).click();
      await expect(page.getByRole('button', { name: 'Mitt lager', exact: true })).toBeVisible();
    } else {
      await expect(page.getByRole('tab', { name: 'Mitt lager' })).toBeVisible();
    }

    await button(page, 'Engelsk').dispatchEvent('click');
    if (isMobile) {
      await expect(page.getByRole('button', { name: 'My Inventory', exact: true })).toBeVisible();
    } else {
      await expect(page.getByRole('tab', { name: 'My Inventory' })).toBeVisible();
    }
  });

  test('wide windows put language, theme and sign-out on the task bar', async ({
    page,
    isMobile,
  }) => {
    test.skip(isMobile, 'desktop affordance');
    await openDashboard(page, 1280);

    await expect(button(page, 'Switch language')).toBeVisible();
    await expect(button(page, 'System')).toBeVisible();
    await expect(button(page, 'Sign Out')).toBeVisible();
    await logOut(page);

    await expect(
      page.getByRole('button', { name: 'I already have an account' }),
    ).toBeVisible({ timeout: 15_000 });
  });

  test('compact windows keep logout and the toggles out of the shell', async ({
    page,
  }) => {
    await openDashboard(page, 390);

    for (const control of ['Sign Out', 'Log Out', 'Switch language', 'Norwegian', 'Dark']) {
      await expect(button(page, control)).toHaveCount(0);
    }
  });
});
