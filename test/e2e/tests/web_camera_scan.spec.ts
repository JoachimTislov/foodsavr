import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium, expect, test, type Browser, type Page } from '@playwright/test';
import { getDevUserUid, openApp, waitForDashboard } from './helpers';

const BARCODE = '7038010009457';
const CLIP = path.join(tmpdir(), `lettmat-e2e-barcode-${BARCODE}.y4m`);

// A short clip of a large EAN-13 for Chromium's fake camera, generated once
// with the standard library only.
function ensureClip(): string {
  if (!existsSync(CLIP)) {
    execFileSync('python3', [
      fileURLToPath(new URL('../fixtures/make_barcode_video.py', import.meta.url)),
      CLIP,
      BARCODE,
    ]);
  }
  return CLIP;
}

// Flutter exposes the card's title and explanation as one group label.
const cameraCard = (page: Page, title: string) =>
  page.getByRole('group', { name: new RegExp(`^${title}`) });

const escapeRegExp = (text: string) => text.replace(/[.*+?^${}()|[\]\\>]/g, '\\$&');

const lookupField = (page: Page) =>
  page.getByRole('textbox', { name: 'Barcode or product name' });

// Browsers have no button that leads to the scanner route; navigate in the app.
async function openScanner(page: Page) {
  await openApp(page);
  await waitForDashboard(page);
  await page.evaluate(() => {
    history.pushState(null, '', '/barcode-scan');
    dispatchEvent(new PopStateEvent('popstate'));
  });
}

// Open Food Facts is never reached: no barcode is known.
async function stubOpenFoodFacts(page: Page) {
  await page.route(/openfoodfacts\.org/, (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      headers: { 'access-control-allow-origin': '*' },
      body: JSON.stringify({ status: 'failure', result: { id: 'product_not_found' } }),
    }),
  );
}

// A browser with one camera whose getUserMedia always fails the same way.
async function stubDeniedCamera(page: Page) {
  await page.addInitScript(() => {
    const devices = navigator.mediaDevices;
    devices.enumerateDevices = async () => [
      { kind: 'videoinput', deviceId: '', groupId: '', label: '' } as MediaDeviceInfo,
    ];
    devices.getUserMedia = async () => {
      throw new DOMException('stubbed', 'NotAllowedError');
    };
  });
}

test.beforeEach(async ({ page }) => {
  await getDevUserUid();
  await stubOpenFoodFacts(page);
});

test.describe('live barcode scanning with a fake Chromium camera', () => {
  test.skip(({ browserName }) => browserName !== 'chromium', 'Chromium fake camera');
  test.skip(({ isMobile }) => isMobile, 'the fake camera is desktop Chromium only');

  // Own browser: the fake camera flags must not leak into the other specs.
  let browser: Browser;
  test.beforeAll(async () => {
    browser = await chromium.launch({
      args: [
        '--use-fake-ui-for-media-stream',
        '--use-fake-device-for-media-stream',
        `--use-file-for-fake-video-capture=${ensureClip()}`,
      ],
    });
  });
  test.afterAll(async () => {
    await browser?.close();
  });

  test('recognizes the barcode the camera shows', async ({ baseURL }, testInfo) => {
    test.setTimeout(120_000);
    const context = await browser.newContext({ baseURL, permissions: ['camera'] });
    const page = await context.newPage();
    await stubOpenFoodFacts(page);
    try {
      await scanAndExpect(page);
    } catch (error) {
      await page.screenshot({ path: testInfo.outputPath('failure.png') });
      throw error;
    } finally {
      await context.close();
    }
  });
});

async function scanAndExpect(page: Page) {
  await openScanner(page);

  // The scanner runs instead of the unsupported or denied card.
  await expect(page.getByText('Scan Barcode').first()).toBeVisible({ timeout: 30_000 });
  await expect(cameraCard(page, 'Camera scanning is not available')).toHaveCount(0);
  await expect(cameraCard(page, 'Camera permission denied')).toHaveCount(0);
  await expect(page.getByText('Scan several', { exact: true })).toHaveCount(0);

  // The recognized code fills the lookup, which validates it and asks for it.
  await expect(
    page.getByText(new RegExp(`No product found for ${BARCODE}`)).first(),
  ).toBeVisible({ timeout: 60_000 });
  await expect(page.getByText('Valid product barcode').first()).toBeVisible();
}

const GUIDES = [
  {
    name: 'Firefox on Android',
    userAgent:
      'Mozilla/5.0 (Android 14; Mobile; rv:132.0) Gecko/132.0 Firefox/132.0',
    steps: [
      'In Firefox, open the menu, then Settings > Site permissions > Camera, and allow this site.',
      'Open Android Settings > Apps > Firefox > Permissions > Camera and choose Allow.',
    ],
  },
  {
    name: 'Safari on iOS',
    userAgent:
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
    steps: [
      'Open Settings > Safari (or your browser) > Camera and choose Allow or Ask.',
      'In Safari, you can also tap aA in the address bar > Website Settings > Camera > Allow.',
    ],
  },
];

test.describe('the denied camera explains how to allow it', () => {
  test.skip(({ browserName }) => browserName !== 'chromium', 'user agent emulation');

  for (const guide of GUIDES) {
    test(`shows the ${guide.name} steps`, async ({ browser }) => {
      const context = await browser.newContext({
        userAgent: guide.userAgent,
        viewport: { width: 390, height: 844 },
        isMobile: true,
        hasTouch: true,
      });
      const page = await context.newPage();
      await stubOpenFoodFacts(page);
      await stubDeniedCamera(page);
      try {
        await openScanner(page);

        // The group label carries the title, message and numbered steps.
        const steps = guide.steps
          .map((step, index) => escapeRegExp(`${index + 1}. ${step}`))
          .join('[\\s\\S]*');
        await expect(
          cameraCard(page, `Camera permission denied[\\s\\S]*How to allow the camera[\\s\\S]*${steps}`),
        ).toBeVisible({ timeout: 30_000 });
        // Manual entry stays available.
        await expect(lookupField(page)).toBeVisible();
      } finally {
        await context.close();
      }
    });
  }
});

test.describe('live barcode scanning in Firefox (E2E_FIREFOX=1)', () => {
  test.skip(({ browserName }) => browserName !== 'firefox', 'Firefox project only');

  // Firefox's fake stream is a test pattern, so nothing is decoded.
  test('starts the scanner preview without the unsupported card', async ({ page }) => {
    await openScanner(page);

    await expect(page.getByText('Scan Barcode').first()).toBeVisible({ timeout: 30_000 });
    await expect(cameraCard(page, 'Camera scanning is not available')).toHaveCount(0);
    await expect(cameraCard(page, 'Camera permission denied')).toHaveCount(0);
  });
});
