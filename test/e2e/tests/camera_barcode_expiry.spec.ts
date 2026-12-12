import { expect, test, type Page } from '@playwright/test';
import { fetchEmulator, getDevUserUid, openApp, waitForDashboard } from './helpers';

const FIRESTORE_HOST = (() => {
  const value = process.env.FIRESTORE_EMULATOR_HOST;
  if (!value) return 'http://localhost:8080';
  return value.startsWith('http') ? value : `http://${value}`;
})();
const PROJECT_ID = process.env.FIREBASE_PROJECT_ID ?? 'demo-project';
const EMULATOR_ADMIN = { Authorization: 'Bearer owner' };
const BARCODE = '7038010009457';

interface OwnedDocument {
  name: string;
  fields?: {
    name?: { stringValue?: string };
    barcode?: { stringValue?: string };
    quantity?: { integerValue?: string; doubleValue?: number };
    expiries?: { arrayValue?: { values?: unknown[] } };
  };
}

let devUid = '';

async function listCollection(path: string): Promise<OwnedDocument[]> {
  const res = await fetchEmulator(
    `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/${path}?pageSize=300`,
    { headers: EMULATOR_ADMIN },
  );
  expect(res.ok, `listing ${path} failed: ${res.status}`).toBeTruthy();
  return ((await res.json()) as { documents?: OwnedDocument[] }).documents ?? [];
}

const namedE2E = (docs: OwnedDocument[]) =>
  docs.filter((doc) => doc.fields?.name?.stringValue?.startsWith('E2E '));

function unitsOf(doc: OwnedDocument): number {
  const quantity = doc.fields?.quantity;
  if (quantity?.integerValue != null) return Number(quantity.integerValue);
  if (quantity?.doubleValue != null) return quantity.doubleValue;
  return 0;
}

async function deleteDocs(docs: OwnedDocument[]): Promise<void> {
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
  await deleteDocs(namedE2E(await listCollection(`owners/${devUid}/catalogue`)));
  await deleteDocs(namedE2E(await listCollection(`owners/${devUid}/inventory`)));
  await deleteDocs(namedE2E(await listCollection('products')));
}

// Open Food Facts is never reached: no barcode is known, and every search
// returns one candidate.
async function stubOpenFoodFacts(page: Page) {
  await page.route(/openfoodfacts\.org/, (route) => {
    const body = route.request().url().includes('/cgi/search.pl')
      ? {
          count: 1,
          page: 1,
          page_size: 8,
          products: [
            {
              code: BARCODE,
              product_name: 'E2E Lettmelk',
              brands: 'E2E Dairy',
              categories_tags: ['en:dairies', 'en:milks'],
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

type CameraStub = { error: string | null; requests: number; stopped: number };

// A browser with one camera whose permission the test decides.
async function stubBrowserCamera(page: Page) {
  await page.addInitScript(() => {
    const camera: CameraStub = {
      error: 'NotAllowedError',
      requests: 0,
      stopped: 0,
    };
    (window as unknown as { cameraStub: CameraStub }).cameraStub = camera;
    const devices = navigator.mediaDevices;
    devices.enumerateDevices = async () => [
      { kind: 'videoinput', deviceId: '', groupId: '', label: '' } as MediaDeviceInfo,
    ];
    devices.getUserMedia = async () => {
      camera.requests += 1;
      if (camera.error) throw new DOMException('stubbed', camera.error);
      return {
        getTracks: () => [{ stop: () => (camera.stopped += 1) }],
      } as unknown as MediaStream;
    };
  });
}

const cameraStub = (page: Page) =>
  page.evaluate(
    () => (window as unknown as { cameraStub: CameraStub }).cameraStub,
  );

// Flutter exposes the card's title and explanation as one group label.
const cameraCard = (page: Page, title: string) =>
  page.getByRole('group', { name: new RegExp(`^${title}`) });

const lookupField = (page: Page) =>
  page.getByRole('textbox', { name: 'Barcode or product name' });

// Browsers have no live scanning, so no button leads to the scanner route; a
// reload would pass the sign-in splash and lose the path. Navigate in the app.
async function openScanner(page: Page) {
  await openApp(page);
  await waitForDashboard(page);
  await page.evaluate(() => {
    history.pushState(null, '', '/barcode-scan');
    dispatchEvent(new PopStateEvent('popstate'));
  });
}

test.beforeEach(async ({ page }) => {
  devUid = await getDevUserUid();
  await deleteTestOwned();
  await stubOpenFoodFacts(page);
});

test.afterEach(deleteTestOwned);

async function openAddProductLookup(page: Page) {
  await openApp(page);
  await waitForDashboard(page);
  await page.getByText('Add Product').first().click();
  const lookup = lookupField(page);
  await expect(lookup).toBeVisible();
  await expect(page).toHaveURL(/\/dashboard/);
  await lookup.click();
  await expect(lookup).toBeFocused();
  return lookup;
}

// Verify both lookup paths with fresh inputs. Flutter hands off the
// semantics input after submit, so reusing it can discard the next edit.
test('without live scanning, the Add Product modal explains an unknown barcode', async ({ page }) => {
  const lookup = await openAddProductLookup(page);
  await lookup.pressSequentially('7038010009458', { delay: 30 });
  await expect(page.getByText(/check digit does not match/).first()).toBeVisible();
  await page.keyboard.press('Enter');
  await expect(
    page.getByText(/No product found for 7038010009458/).first(),
  ).toBeVisible();
});

test('without live scanning, the Add Product modal can find and save a product by name', async ({ page }) => {
  const lookup = await openAddProductLookup(page);
  await lookup.pressSequentially('melk', { delay: 30 });
  await expect(lookup).toHaveValue('melk');
  await page.keyboard.press('Enter');
  await page.getByRole('button', { name: /E2E Lettmelk/ }).click();
  await expect(
    page.getByRole('group', { name: `Barcode: ${BARCODE}` }),
  ).toBeVisible();
  await expect(
    page.getByRole('button', { name: 'Remove barcode' }),
  ).toBeEnabled();

  await page.getByRole('button', { name: 'Add Product', exact: true }).last().click();

  await expect
    .poll(async () =>
      namedE2E(await listCollection(`owners/${devUid}/catalogue`)).map(
        (doc) => doc.fields?.barcode?.stringValue,
      ),
    )
    .toContain(BARCODE);
});

test('the scanner route explains a denied camera, retries, and falls back', async ({
  page,
}) => {
  await stubBrowserCamera(page);
  await openScanner(page);

  // Browsers scan live, so the scanner asks the browser for the camera itself.
  await expect(cameraCard(page, 'Camera permission denied')).toBeVisible({
    timeout: 30_000,
  });
  await expect.poll(async () => (await cameraStub(page)).requests).toBeGreaterThan(0);
  await expect(
    cameraCard(page, 'Camera permission denied[\\s\\S]*How to allow the camera'),
  ).toBeVisible();

  const requests = (await cameraStub(page)).requests;
  await page.getByRole('button', { name: 'Try Again' }).click();
  await expect.poll(async () => (await cameraStub(page)).requests).toBeGreaterThan(requests);
  await expect(cameraCard(page, 'Camera permission denied')).toBeVisible();

  await expect(lookupField(page)).toBeVisible();
});

test('starts with the expiry date and asks for the details afterwards', async ({
  page,
}) => {
  await openScanner(page);
  await page
    .getByRole('button', { name: 'Start with the expiry date' })
    .click({ timeout: 30_000 });

  // The batch session: pick or name a product, set its date, save.
  const search = page.getByRole('textbox');
  await expect(search).toBeVisible({ timeout: 15_000 });
  await search.click();
  await expect(search).toBeFocused();
  await page.keyboard.type('E2E Yoghurt', { delay: 30 });
  await page.getByText(/New product «E2E Yoghurt»/).click();

  await page.getByRole('button', { name: 'Set expiry date' }).click();
  await page.getByRole('button', { name: 'OK' }).click();
  await page.getByRole('button', { name: 'Save and add next' }).click();

  await expect
    .poll(async () =>
      namedE2E(await listCollection(`owners/${devUid}/inventory`))
        .filter((doc) => doc.fields?.name?.stringValue === 'E2E Yoghurt')
        .map(unitsOf),
    )
    .toEqual([1]);
  const catalogue = namedE2E(
    await listCollection(`owners/${devUid}/catalogue`),
  ).find((doc) => doc.fields?.name?.stringValue === 'E2E Yoghurt');
  expect(catalogue?.fields?.expiries).toBeUndefined();
});
