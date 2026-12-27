import { expect, type Page } from '@playwright/test';

const FIRESTORE_HOST = normalizeHost(
  process.env.FIRESTORE_EMULATOR_HOST,
  'http://localhost:8737',
);
const AUTH_HOST = normalizeHost(
  process.env.FIREBASE_AUTH_EMULATOR_HOST,
  'http://localhost:4337',
);
const PROJECT_ID = process.env.FIREBASE_PROJECT_ID ?? 'demo-project';

// Seeding, inspection and cleanup act as the test harness, not as a user, so
// they use the Firestore emulator's rules-bypassing admin credential. App
// traffic still goes through the real firestore.rules.
const EMULATOR_ADMIN = { Authorization: 'Bearer owner' };

// Firebase emulator host variables use the `host:port` form without a scheme.
function normalizeHost(value: string | undefined, fallback: string): string {
  if (!value) return fallback;
  return value.startsWith('http://') || value.startsWith('https://')
    ? value
    : `http://${value}`;
}

// The emulator can cancel an otherwise valid request while it is shutting
// down a connection. Requests here have replayable bodies and stable IDs.
export async function fetchEmulator(url: string, init?: RequestInit): Promise<Response> {
  try {
    const response = await fetch(url, init);
    if (response.status !== 499 && response.status !== 503) return response;
    await response.body?.cancel();
  } catch (error) {
    const cause = (error as { cause?: { code?: string } })?.cause;
    if (cause?.code !== 'ECONNRESET' && cause?.code !== 'UND_ERR_SOCKET') throw error;
  }

  await new Promise((resolve) => setTimeout(resolve, 100));
  return fetch(url, init);
}

export async function openApp(page: Page, path = '/') {
  await page.goto(path);
  await expect(page.locator('flutter-view, flt-glass-pane').first()).toBeVisible({
    timeout: 30_000,
  });
  await page
    .locator('flt-semantics-placeholder, flt-semantics')
    .first()
    .waitFor({ state: 'attached', timeout: 30_000 });
  const enableA11y = page.getByRole('button', { name: 'Enable accessibility' });
  if (await enableA11y.count()) {
    // On touch devices Flutter only accepts a click at the placeholder's centre.
    await enableA11y.first().evaluate((element) => {
      const box = element.getBoundingClientRect();
      element.dispatchEvent(
        new MouseEvent('click', {
          bubbles: true,
          cancelable: true,
          clientX: box.left + box.width / 2,
          clientY: box.top + box.height / 2,
        }),
      );
    });
  }
}

export async function expectAppAlive(page: Page) {
  await expect(page.locator('flutter-view, flt-glass-pane').first()).toBeVisible();
}

export async function waitForDashboard(page: Page) {
  await expect(page.getByRole('tab', { name: 'Dashboard' })).toBeVisible({ timeout: 30_000 });
  // The tab is shell chrome. Quick Actions is on the dashboard body and is the
  // signal that RetryScaffold finished its first load (#757).
  await expect(
    page
      .getByText('Quick Actions', { exact: true })
      .or(page.getByText('Hurtighandlinger', { exact: true })),
  ).toBeVisible({ timeout: 30_000 });
}

// Compact windows (below 600 px) navigate with a bottom bar that exposes every
// destination as a tab; wider ones keep Settings as an icon button at the
// bottom of the navigation rail. Profile is a section inside Settings.
const COMPACT_WIDTH = 600;

function isCompact(page: Page): boolean {
  return (page.viewportSize()?.width ?? 0) < COMPACT_WIDTH;
}

export async function goToSettings(page: Page) {
  if (isCompact(page)) {
    await page.getByRole('tab', { name: 'Settings' }).click();
  } else {
    await page.getByRole('button', { name: 'Settings', exact: true }).click();
  }
}

export async function goToProfile(page: Page) {
  await goToSettings(page);
  await expect(page.getByText('Log Out', { exact: true })).toBeVisible({
    timeout: 15_000,
  });
}

// Signs the development user out through the profile section of Settings.
export async function logOut(page: Page) {
  await goToProfile(page);
  await page.getByText('Log Out', { exact: true }).click();
}

export async function getDevUserUid(): Promise<string> {
  const res = await fetchEmulator(
    `${AUTH_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        email: 'bob@example.com',
        password: 'password123',
        returnSecureToken: true,
      }),
    },
  );
  expect(res.ok, `auth emulator sign-in failed: ${res.status}`).toBeTruthy();
  const body = (await res.json()) as { localId: string };
  return body.localId;
}

export interface SeedCollection {
  id: string;
  name: string;
  userId: string;
  type: 'inventory' | 'shoppingList';
  description?: string;
  productIds?: string[];
}

const seededCollectionIds = new Set<string>();

export async function seedCollection(collection: SeedCollection): Promise<void> {
  const res = await fetchEmulator(
    `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/collections?documentId=${collection.id}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...EMULATOR_ADMIN },
      body: JSON.stringify({
        fields: {
          id: { stringValue: collection.id },
          name: { stringValue: collection.name },
          description: { stringValue: collection.description ?? '' },
          userId: { stringValue: collection.userId },
          type: { stringValue: collection.type },
          productIds: {
            arrayValue: {
              values: (collection.productIds ?? []).map((id) => ({ stringValue: id })),
            },
          },
        },
      }),
    },
  );
  expect(
    res.ok || res.status === 409,
    `seeding collection ${collection.id} failed: ${res.status}`,
  ).toBeTruthy();
  seededCollectionIds.add(collection.id);
}

// Deletes only collections this test suite created: explicitly seeded IDs
// plus any document whose name uses the suite's `E2E ` prefix (collections
// created through the UI dialog get random doc IDs). Unrelated emulator data
// from other tests survives cleanup.
export async function deleteSeededCollections(): Promise<void> {
  const listRes = await fetchEmulator(
    `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/collections?pageSize=100`,
    { headers: EMULATOR_ADMIN },
  );
  expect(
    listRes.ok,
    `listing collections for cleanup failed: ${listRes.status}`,
  ).toBeTruthy();
  const body = (await listRes.json()) as {
    documents?: { name: string; fields?: { name?: { stringValue?: string } } }[];
  };

  const ownedIds = new Set(seededCollectionIds);
  for (const doc of body.documents ?? []) {
    const id = doc.name.split('/').pop() as string;
    const name = doc.fields?.name?.stringValue ?? '';
    if (name.startsWith('E2E ')) ownedIds.add(id);
  }

  for (const id of ownedIds) {
    const res = await fetchEmulator(
      `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/collections/${id}`,
      { method: 'DELETE', headers: EMULATOR_ADMIN },
    );
    expect(
      res.ok || res.status === 404,
      `deleting seeded collection ${id} failed: ${res.status}`,
    ).toBeTruthy();
  }
  seededCollectionIds.clear();
}

interface CollectionDocument {
  name: string;
  fields?: {
    name?: { stringValue?: string };
    userId?: { stringValue?: string };
    type?: { stringValue?: string };
  };
}

async function listUserCollections(userId: string): Promise<CollectionDocument[]> {
  const res = await fetchEmulator(
    `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/collections?pageSize=100`,
    { headers: EMULATOR_ADMIN },
  );
  expect(res.ok, `listing collections failed: ${res.status}`).toBeTruthy();
  const body = (await res.json()) as { documents?: CollectionDocument[] };
  return (body.documents ?? []).filter(
    (doc) => doc.fields?.userId?.stringValue === userId,
  );
}

// Names of the user's collections of one type as stored in the Firestore emulator.
export async function getCollectionNames(
  userId: string,
  type: SeedCollection['type'],
): Promise<string[]> {
  return (await listUserCollections(userId))
    .filter((doc) => doc.fields?.type?.stringValue === type)
    .map((doc) => doc.fields?.name?.stringValue ?? '');
}

// Resets the user to an account without any inventory or shopping list.
export async function deleteUserCollections(userId: string): Promise<void> {
  for (const doc of await listUserCollections(userId)) {
    const id = doc.name.split('/').pop() as string;
    const res = await fetchEmulator(
      `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/collections/${id}`,
      { method: 'DELETE', headers: EMULATOR_ADMIN },
    );
    expect(res.ok || res.status === 404, `deleting collection ${id} failed: ${res.status}`).toBeTruthy();
  }
}

// Resets the user to an account without any user-owned products.
export async function deleteUserProducts(userId: string): Promise<void> {
  let pageToken: string | undefined;
  do {
    const query = pageToken
      ? `pageSize=200&pageToken=${encodeURIComponent(pageToken)}`
      : 'pageSize=200';
    const res = await fetchEmulator(
      `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/products?${query}`,
      { headers: EMULATOR_ADMIN },
    );
    expect(res.ok, `listing products failed: ${res.status}`).toBeTruthy();
    const body = (await res.json()) as {
      documents?: { name: string; fields?: { userId?: { stringValue?: string } } }[];
      nextPageToken?: string;
    };
    for (const doc of body.documents ?? []) {
      if (doc.fields?.userId?.stringValue !== userId) continue;
      const id = doc.name.split('/').pop() as string;
      const delRes = await fetchEmulator(
        `${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents/products/${id}`,
        { method: 'DELETE', headers: EMULATOR_ADMIN },
      );
      expect(
        delRes.ok || delRes.status === 404,
        `deleting product ${id} failed: ${delRes.status}`,
      ).toBeTruthy();
    }
    pageToken = body.nextPageToken;
  } while (pageToken);
}

// Creating a collection saves it under a default name and opens its detail
// view with the title selected for renaming.
export async function renameNewCollection(page: Page, name: string): Promise<void> {
  // The title field is the first textbox; the product search follows it.
  const field = page.getByRole('textbox').first();
  await expect(field).toBeVisible({ timeout: 15_000 });
  await expect(field).toBeFocused();
  await page.keyboard.press('Control+A');
  await page.keyboard.type(name, { delay: 20 });
  await expect(field).toHaveValue(name);
  await page.keyboard.press('Enter');
  await expect(page.getByRole('textbox', { name: 'Search products' })).toBeVisible();
}

// Tapping the active navigation tab pops the pages pushed on its branch.
export async function backToTab(page: Page, tab: string): Promise<void> {
  await page.getByRole('tab', { name: tab }).click();
}

// Adds an inventory through the "Add Inventory" button of a non-empty
// inventory list (an empty one offers its kickstart instead), names it in the
// detail view that opens, and returns to the list.
export async function createInventoryViaButton(page: Page, name: string): Promise<void> {
  await page.getByRole('button', { name: 'Add Inventory', exact: true }).click();
  await renameNewCollection(page, name);
  await backToTab(page, 'My Inventory');
  await expect(page.getByRole('button', { name: new RegExp(`^${name} `) })).toBeVisible({
    timeout: 15_000,
  });
}
