import { expect, test, type Page } from '@playwright/test';
import { logOut, openApp, waitForDashboard } from './helpers';

const LANDING_HEADLINE = 'Less waste, easier meals.';

// Development builds sign the test user in automatically, so reach the
// signed-out landing page by logging out.
async function openLanding(page: Page) {
  await openApp(page);
  await waitForDashboard(page);
  await logOut(page);
  await expect(page.getByText(LANDING_HEADLINE)).toBeVisible();
}

test('signing out lands on the landing page and the login form signs back in', async ({
  page,
}) => {
  await openLanding(page);

  // Flutter re-renders semantics nodes during animations, which detaches the
  // element mid-click; dispatch the click event directly instead.
  await page.getByRole('button', { name: 'I already have an account' }).dispatchEvent('click');
  await expect(page.getByText('Welcome Back')).toBeVisible();

  const email = page.getByRole('textbox', { name: 'Email Address' });
  const password = page.getByRole('textbox', { name: 'Password' });
  // Flutter replaces its text-editing host when focus moves, so click and
  // select all before typing rather than appending to any pre-filled value.
  await email.click();
  await page.keyboard.press('Control+A');
  await page.keyboard.type('bob@example.com', { delay: 20 });
  await password.click();
  await page.keyboard.press('Control+A');
  await page.keyboard.type('password123', { delay: 20 });
  await expect(email).toHaveValue('bob@example.com');
  await expect(password).toHaveValue('password123');
  await page.getByRole('button', { name: 'Login', exact: true }).click();

  await waitForDashboard(page);
  await expect(page).toHaveURL(/\/dashboard/);
});

test('signing in with a wrong password stays on the form with an error', async ({ page }) => {
  await openLanding(page);
  await page.getByRole('button', { name: 'I already have an account' }).dispatchEvent('click');
  await expect(page.getByText('Welcome Back')).toBeVisible();

  const email = page.getByRole('textbox', { name: 'Email Address' });
  const password = page.getByRole('textbox', { name: 'Password' });
  await email.click();
  await page.keyboard.press('Control+A');
  await page.keyboard.type('bob@example.com', { delay: 20 });
  await password.click();
  await page.keyboard.press('Control+A');
  await page.keyboard.type('not-the-password', { delay: 20 });
  await page.getByRole('button', { name: 'Login', exact: true }).click();

  // The emulator rejects the credential; the form stays and explains why.
  await expect(page.getByText('Welcome Back')).toBeVisible();
  await expect(page.getByText(/incorrect|Wrong password/i).first()).toBeVisible({
    timeout: 15_000,
  });
  await expect(page.getByText(LANDING_HEADLINE)).toHaveCount(0);
});

test('an unsupported route renders the not-found view and its home button returns to the dashboard', async ({
  page,
}) => {
  await openApp(page);
  await waitForDashboard(page);

  // Navigate in-app: the static server only serves index.html for known paths,
  // while the router's errorBuilder owns unknown locations.
  await page.evaluate(() => {
    history.pushState(null, '', '/definitely-not-a-route');
    dispatchEvent(new PopStateEvent('popstate'));
  });
  await expect(page.getByText('Page not found')).toBeVisible({ timeout: 30_000 });
  await expect(page.getByText('The link may be mistyped or out of date.')).toBeVisible();

  await page.getByRole('button', { name: 'Go to the home page' }).click();
  await waitForDashboard(page);
  await expect(page).toHaveURL(/\/dashboard/);
});
