import { expect, Page, test } from '@playwright/test';

async function skipOnboarding(page: Page) {
  await page.addInitScript(() => {
    window.localStorage.setItem('flutter.is_first_time', 'false');
  });
}

async function waitForFlutterReady(page: Page) {
  await page
    .locator('flt-semantics-host')
    .waitFor({ state: 'attached', timeout: 30_000 });
}

function semanticsText(page: Page, text: string) {
  return page.locator('flt-semantics-host').getByText(text);
}

async function fillField(page: Page, label: string, value: string) {
  const field = page.getByRole('textbox', {
    name: new RegExp(`^${label}\\b`),
  });
  await field.click();
  await field.fill(value);
}

async function openRegisterFromLogin(page: Page) {
  await page.goto('/');
  await waitForFlutterReady(page);
  await expect(semanticsText(page, 'Welcome Back!')).toBeVisible();

  const signUpLink = page.getByRole('button', { name: 'Sign Up' });
  await signUpLink.click();
  await expect(semanticsText(page, 'Create Account')).toBeVisible();
}

function buildUnconfirmedUserPayload(
  email: string,
  identities: Array<Record<string, unknown>>,
) {
  const now = new Date().toISOString();
  return {
    id: '11111111-1111-4111-8111-111111111111',
    aud: 'authenticated',
    role: 'authenticated',
    email,
    confirmation_sent_at: now,
    app_metadata: {
      provider: 'email',
      providers: ['email'],
    },
    user_metadata: {
      name: 'Jane Doe',
      full_name: 'Jane Doe',
      role: 'mechanic',
    },
    identities,
    created_at: now,
    updated_at: now,
  };
}

test.describe('AutoEase Auth E2E', () => {
  test('completes onboarding and navigates to login', async ({ page }) => {
    await page.goto('/');
    await waitForFlutterReady(page);

    await expect(page.getByText('Find Trusted Mechanics')).toBeVisible();
    await page.getByRole('button', { name: 'Next' }).click();

    await expect(page.getByText('Book Appointments')).toBeVisible();
    await page.getByRole('button', { name: 'Next' }).click();

    await expect(page.getByText('Track Real-time Status')).toBeVisible();
    await page.getByRole('button', { name: 'Get Started' }).click();

    await expect(page.getByText('Welcome Back!')).toBeVisible();
  });

  test('displays validation errors when submitting empty registration form', async ({
    page,
  }) => {
    await skipOnboarding(page);
    await openRegisterFromLogin(page);

    await page.getByRole('button', { name: 'Sign Up' }).click();

    await expect(semanticsText(page, 'Please enter your name')).toBeVisible();
    await expect(semanticsText(page, 'Please enter your email')).toBeVisible();
    await expect(
      semanticsText(page, 'Please enter a password'),
    ).toBeVisible();
  });

  test('shows verification notification and confirmation state when email confirmation is required', async ({
    page,
  }) => {
    await skipOnboarding(page);

    await page.route('**/auth/v1/signup*', async (route) => {
      const payload = buildUnconfirmedUserPayload('jane.e2e@example.com', [
        {
          id: 'ident-1',
          user_id: '11111111-1111-4111-8111-111111111111',
          identity_data: { email: 'jane.e2e@example.com' },
          provider: 'email',
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        },
      ]);
      await route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify(payload),
      });
    });

    await openRegisterFromLogin(page);

    await fillField(page, 'Full Name', 'Jane Doe');
    await fillField(page, 'Email Address', 'jane.e2e@example.com');
    await fillField(page, 'Password', 'password123');
    await fillField(page, 'Confirm Password', 'password123');

    await page.getByRole('button', { name: /Mechanic/ }).click();
    await page.getByRole('button', { name: 'Sign Up' }).click();

    await expect(
      semanticsText(
        page,
        'Account created! Please check your email to verify your account.',
      ),
    ).toBeVisible();
    await expect(semanticsText(page, 'Verify Your Email')).toBeVisible();
    await expect(semanticsText(page, 'Check your inbox')).toBeVisible();
    await expect(semanticsText(page, 'jane.e2e@example.com')).toBeVisible();

    const goToLogin = page.getByRole('button', { name: 'Go to Login' });
    await expect(goToLogin).toBeVisible();
    await goToLogin.click();

    await expect(semanticsText(page, 'Welcome Back!')).toBeVisible();
  });

  test('shows duplicate email error when Supabase returns empty identities', async ({
    page,
  }) => {
    await skipOnboarding(page);

    await page.route('**/auth/v1/signup*', async (route) => {
      const payload = buildUnconfirmedUserPayload('existing.e2e@example.com', []);
      await route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify(payload),
      });
    });

    await openRegisterFromLogin(page);

    await fillField(page, 'Full Name', 'Existing User');
    await fillField(page, 'Email Address', 'existing.e2e@example.com');
    await fillField(page, 'Password', 'password123');
    await fillField(page, 'Confirm Password', 'password123');

    await page.getByRole('button', { name: 'Sign Up' }).click();

    await expect(
      semanticsText(page, 'An account with this email already exists'),
    ).toBeVisible();
    await expect(semanticsText(page, 'Create Account')).toBeVisible();
  });
});
