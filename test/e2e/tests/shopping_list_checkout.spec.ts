import { expect, test, type Page } from '@playwright/test';
import {
  deleteSeededCollections,
  deleteUserCollections,
  deleteUserProducts,
  fetchEmulator,
  getDevUserUid,
  goToMode,
  openApp,
  seedCollection,
  waitForDashboard,
} from './helpers';

const FIRESTORE_HOST = (() => {
  const value = process.env.FIRESTORE_EMULATOR_HOST;
  if (!value) return 'http://localhost:8737';
  return value.startsWith('http') ? value : `http://${value}`;
})();
const PROJECT_ID = process.env.FIREBASE_PROJECT_ID ?? 'demo-project';
const EMULATOR_ADMIN = { Authorization: 'Bearer owner' };

const INVENTORY_ID = 'e2e-inv-target';
const INVENTORY_NAME = 'E2E Target Fridge';
const LIST_ID = 'e2e-shop-checkout';
const LIST_NAME = 'E2E Checkout List';
const ESSENTIAL_NAME = 'Helmelk';

interface ProductDoc {
  name: string;
  fields?: {
    name?: { stringValue?: string };
    locationId?: { stringValue?: string };
    userId?: { stringValue?: string };
  };
}

let devUid = '';

async function listDocs(path: string): Promise<ProductDoc[]> {
  const res = await fetchEmulator(
    `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/${path}?pageSize=300`,
    { headers: EMULATOR_ADMIN },
  );
  expect(res.ok, `listing ${path} failed: ${res.status}`).toBeTruthy();
  return ((await res.json()) as { documents?: ProductDoc[] }).documents ?? [];
}

async function inventoryEntryNames(): Promise<[string, string | undefined][]> {
  const docs = await listDocs(`owners/${devUid}/inventory`);
  return docs.map(
    (doc) => [doc.fields?.name?.stringValue ?? '', doc.fields?.locationId?.stringValue] as const,
  );
}

async function seedGlobalEssential(): Promise<void> {
  const res = await fetchEmulator(
    `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/products?documentId=global-milk-whole`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...EMULATOR_ADMIN },
      body: JSON.stringify({
        fields: {
          id: { stringValue: 'global-milk-whole' },
          name: { stringValue: ESSENTIAL_NAME },
          description: { stringValue: 'Fersk helmelk, 1 l' },
          userId: { stringValue: 'system' },
          category: { stringValue: 'dairy' },
          barcode: { stringValue: '7090000000011' },
          isGlobal: { booleanValue: true },
          registryType: { stringValue: 'global' },
          nonExpiringQuantity: { integerValue: '0' },
          expiries: { arrayValue: {} },
          tags: { arrayValue: {} },
        },
      }),
    },
  );
  expect(
    res.ok || res.status === 409,
    `seeding global essential failed: ${res.status}`,
  ).toBeTruthy();
}

async function deleteTestOwned(): Promise<void> {
  if (!devUid) return;
  for (const path of [`owners/${devUid}/catalog`, `owners/${devUid}/inventory`, 'products']) {
    const docs = (await listDocs(path)).filter(
      (doc) =>
        doc.fields?.name?.stringValue === ESSENTIAL_NAME ||
        doc.fields?.name?.stringValue?.startsWith('E2E '),
    );
    for (const doc of docs) {
      const res = await fetchEmulator(`${FIRESTORE_HOST}/v1/${doc.name}`, {
        method: 'DELETE',
        headers: EMULATOR_ADMIN,
      });
      expect(res.ok || res.status === 404, `deleting ${doc.name} failed: ${res.status}`).toBeTruthy();
    }
  }
}

// With a single collection the mode tab opens its detail directly; with
// several, the list shows and the card opens it.
async function openCollectionDetail(page: Page, mode: string, name: string) {
  await goToMode(page, mode);
  const search = page.getByRole('textbox', { name: 'Search products' });
  const card = page.getByRole('button', { name: new RegExp(`^${name} `) });
  await expect(search.or(card.first())).toBeVisible({ timeout: 20_000 });
  if (await card.count()) {
    await card.click();
    await expect(search).toBeVisible({ timeout: 15_000 });
  }
}

// Adds the seeded global essential to the open shopping list through Select
// Products, the same path the essentials suite uses.
async function addEssentialToList(page: Page) {
  await page.getByRole('button', { name: 'Select Products' }).click();
  await expect(page.getByText('Essentials').first()).toBeVisible({ timeout: 10_000 });
  await page.getByText(ESSENTIAL_NAME).first().click();
  await page.getByRole('button', { name: 'Add 1 item' }).click();
  await expect(page.getByText(ESSENTIAL_NAME).first()).toBeVisible({ timeout: 15_000 });
}

test.beforeEach(async () => {
  devUid = await getDevUserUid();
  await deleteSeededCollections();
  await deleteUserCollections(devUid);
  await deleteUserProducts(devUid);
  await deleteTestOwned();
  await seedGlobalEssential();
  await seedCollection({ id: INVENTORY_ID, name: INVENTORY_NAME, userId: devUid, type: 'inventory' });
  await seedCollection({ id: LIST_ID, name: LIST_NAME, userId: devUid, type: 'shoppingList' });
});

test.afterEach(async () => {
  await deleteSeededCollections();
  await deleteTestOwned();
});

test('checking an item off moves it into the default inventory and a fresh session keeps it there', async ({
  page,
  browser,
}) => {
  await openApp(page);
  await waitForDashboard(page);
  await openCollectionDetail(page, 'Shopping List', LIST_NAME);
  await addEssentialToList(page);

  // Tick the item, then finish: the row leaves the list and lands in the
  // inventory as a real stock entry.
  await page.getByRole('checkbox').first().click();
  await page.getByRole('button', { name: 'Done shopping' }).click();
  await expect(page.getByText(ESSENTIAL_NAME, { exact: true })).toHaveCount(0);

  await expect
    .poll(() => inventoryEntryNames())
    .toContainEqual([ESSENTIAL_NAME, INVENTORY_ID]);

  // The inventory side shows it, and a reload keeps it there.
  await openCollectionDetail(page, 'My Inventory', INVENTORY_NAME);
  await expect(page.getByText(ESSENTIAL_NAME).first()).toBeVisible({ timeout: 15_000 });

  // A brand-new browser context (fresh storage, development auto-login) still
  // shows the moved item in the inventory.
  const nextSession = await browser.newContext();
  const nextPage = await nextSession.newPage();
  await openApp(nextPage);
  await waitForDashboard(nextPage);
  await openCollectionDetail(nextPage, 'My Inventory', INVENTORY_NAME);
  await expect(nextPage.getByText(ESSENTIAL_NAME).first()).toBeVisible({ timeout: 15_000 });
  await nextSession.close();
  await expect.poll(() => inventoryEntryNames()).toContainEqual([ESSENTIAL_NAME, INVENTORY_ID]);
});
