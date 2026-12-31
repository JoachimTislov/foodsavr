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

const INVENTORY_ID = 'e2e-inv-crud';
const INVENTORY_NAME = 'E2E Crud Pantry';
const BARCODE = '7038010009457';

interface ProductDoc {
  name: string;
  fields?: {
    name?: { stringValue?: string };
    barcode?: { stringValue?: string };
    locationId?: { stringValue?: string };
    quantity?: { integerValue?: string; doubleValue?: number };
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

const namedE2E = (docs: ProductDoc[]) =>
  docs.filter((doc) => doc.fields?.name?.stringValue?.startsWith('E2E '));

async function deleteDocs(docs: ProductDoc[]): Promise<void> {
  for (const doc of docs) {
    const res = await fetchEmulator(`${FIRESTORE_HOST}/v1/${doc.name}`, {
      method: 'DELETE',
      headers: EMULATOR_ADMIN,
    });
    expect(res.ok || res.status === 404, `deleting ${doc.name} failed: ${res.status}`).toBeTruthy();
  }
}

async function deleteTestOwned(): Promise<void> {
  if (!devUid) return;
  await deleteDocs(namedE2E(await listDocs(`owners/${devUid}/catalog`)));
  await deleteDocs(namedE2E(await listDocs(`owners/${devUid}/inventory`)));
  await deleteDocs(namedE2E(await listDocs('products')));
}

function unitsOf(doc: ProductDoc): number {
  const quantity = doc.fields?.quantity;
  if (quantity?.integerValue != null) return Number(quantity.integerValue);
  if (quantity?.doubleValue != null) return quantity.doubleValue;
  return 0;
}

// Open Food Facts is stubbed: every name search returns one candidate, so the
// lookup never depends on the network.
async function stubOpenFoodFacts(page: Page, productName: string) {
  await page.route(/openfoodfacts\.org/, (route) => {
    const body = route.request().url().includes('/cgi/search.pl')
      ? {
          count: 1,
          page: 1,
          page_size: 8,
          products: [
            {
              code: BARCODE,
              product_name: productName,
              brands: 'E2E Dairy',
              categories_tags: ['en:dairies', 'en:breads'],
            },
          ],
        }
      : { status: 'failure', result: { id: 'product_not_found' } };
    return route.fulfill({
      status: 200,
      contentType: 'application/json',
      headers: { 'access-control-allow-origin': '*' },
      body: JSON.stringify(body),
    });
  });
}

// With a single inventory the tab opens its detail directly; with several,
// the list shows and the card opens it.
async function openInventoryDetail(page: Page) {
  await openApp(page);
  await waitForDashboard(page);
  await goToMode(page, 'My Inventory');
  const search = page.getByRole('textbox', { name: 'Search products' });
  const card = page.getByRole('button', { name: new RegExp(`^${INVENTORY_NAME} `) });
  await expect(search.or(card.first())).toBeVisible({ timeout: 20_000 });
  if (await card.count()) {
    await card.click();
    await expect(search).toBeVisible({ timeout: 15_000 });
  }
}

// Adds one product through the detail view's Add Product modal and returns
// once the modal closed and the product row is rendered.
async function addProductViaModal(page: Page, productName: string) {
  await page.getByRole('button', { name: 'Add Product', exact: true }).first().click();
  const lookup = page.getByRole('textbox', { name: 'Barcode or product name' });
  await expect(lookup).toBeVisible({ timeout: 15_000 });
  await lookup.click();
  await expect(lookup).toBeFocused();
  await lookup.pressSequentially('e2e', { delay: 30 });
  await page.keyboard.press('Enter');
  await page.getByRole('button', { name: new RegExp(productName) }).click();
  await expect(
    page.getByRole('group', { name: `Barcode: ${BARCODE}` }),
  ).toBeVisible();
  await page.getByRole('button', { name: 'Add Product', exact: true }).last().click();
  await expect(lookup).toBeHidden({ timeout: 15_000 });
  await expect(page.getByText(productName).first()).toBeVisible({ timeout: 15_000 });
}

test.beforeEach(async () => {
  devUid = await getDevUserUid();
  await deleteSeededCollections();
  await deleteUserCollections(devUid);
  await deleteUserProducts(devUid);
  await deleteTestOwned();
  await seedCollection({
    id: INVENTORY_ID,
    name: INVENTORY_NAME,
    userId: devUid,
    type: 'inventory',
  });
});

test.afterEach(async () => {
  await deleteSeededCollections();
  await deleteTestOwned();
});

test('creates a product in an inventory and a fresh session still shows it', async ({
  page,
  browser,
}) => {
  await stubOpenFoodFacts(page, 'E2E Crud Brød');
  await openInventoryDetail(page);
  await addProductViaModal(page, 'E2E Crud Brød');

  // The write goes through the real rules into the owner's inventory, tied to
  // this location, with one unit.
  await expect
    .poll(async () =>
      namedE2E(await listDocs(`owners/${devUid}/inventory`))
        .filter((doc) => doc.fields?.name?.stringValue === 'E2E Crud Brød')
        .map((doc) => [doc.fields?.locationId?.stringValue, unitsOf(doc)] as const),
    )
    .toEqual([[INVENTORY_ID, 1]]);

  // Persistence across sessions: a brand-new browser context (fresh storage,
  // development auto-login) still lists the product in the inventory.
  const nextSession = await browser.newContext();
  const nextPage = await nextSession.newPage();
  await openInventoryDetail(nextPage);
  await expect(nextPage.getByText('E2E Crud Brød').first()).toBeVisible({ timeout: 15_000 });
  await nextSession.close();
  await expect
    .poll(async () =>
      namedE2E(await listDocs(`owners/${devUid}/inventory`))
        .filter((doc) => doc.fields?.name?.stringValue === 'E2E Crud Brød')
        .map((doc) => [doc.fields?.locationId?.stringValue, unitsOf(doc)] as const),
    )
    .toEqual([[INVENTORY_ID, 1]]);
});
