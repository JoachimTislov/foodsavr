import { defineConfig, devices } from '@playwright/test';

const BASE_URL = process.env.BASE_URL ?? 'http://localhost:4173';

export default defineConfig({
  globalSetup: './global-setup.ts',
  testDir: './tests',
  timeout: 60_000,
  expect: { timeout: 15_000 },
  fullyParallel: false,
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  reporter: [['list'], ['html', { open: 'never' }]],
  use: {
    baseURL: BASE_URL,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    video: 'retain-on-failure',
  },
  projects: [
    { name: 'smoke', testMatch: /.*\.smoke\.spec\.ts/, use: { ...devices['Desktop Chrome'] } },
    { name: 'chromium', testMatch: /.*(?<!\.smoke)\.spec\.ts/, use: { ...devices['Desktop Chrome'] } },
    {
      name: 'mobile-chrome',
      testMatch: /.*(?<!\.smoke)\.spec\.ts/,
      // Pixel 7's 2.625 DPR on Flutter canvaskit overflows typical CI GPU
      // texture limits and drops the dashboard body from the semantics tree.
      use: { ...devices['Pixel 7'], deviceScaleFactor: 1 },
    },
    // Opt-in: CI installs only Chromium. Fake camera stream, permission prompt off.
    ...(process.env.E2E_FIREFOX
      ? [
          {
            name: 'firefox',
            testMatch: /web_camera_scan\.spec\.ts/,
            use: {
              ...devices['Desktop Firefox'],
              launchOptions: {
                firefoxUserPrefs: {
                  'media.navigator.streams.fake': true,
                  'media.navigator.permission.disabled': true,
                },
              },
            },
          },
        ]
      : []),
  ],
});
