/**
 * Shared Playwright fixtures + Flutter Web helpers.
 *
 * Flutter Web (CanvasKit renderer) paints everything into a <canvas>, so the
 * regular DOM has no text/buttons. We build with ENABLE_SEMANTICS=true which
 * makes Flutter mirror its Semantics tree into <flt-semantics-host>; that is
 * the only reliable surface for locators, a11y assertions and geometry.
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { test as base, expect, type Locator, type Page } from '@playwright/test';
import { SupabaseMock, type MockOptions } from './supabase-mock';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const CANVASKIT_DIR = path.resolve(__dirname, '../../../build/web/canvaskit');
const LOCAL_FALLBACK_FONT = [
  process.env.E2E_FALLBACK_FONT,
  '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
  '/System/Library/Fonts/Supplemental/Arial.ttf',
].find((p): p is string => !!p && fs.existsSync(p));

type Fixtures = {
  /** Options for the Supabase emulator; override per describe via test.use(). */
  mockOptions: MockOptions;
  supabase: SupabaseMock;
  /** Uncaught JS/Dart errors surfaced to the browser console. */
  flutterErrors: string[];
};

export const test = base.extend<Fixtures>({
  mockOptions: [{ authenticated: true }, { option: true }],

  // Auto fixture: serve CanvasKit from the local build instead of gstatic.com.
  // WHY: the engine is fetched at boot from a CDN; offline/abort tests (and
  // sandboxed CI) would otherwise break the *renderer* rather than the app's
  // API layer – which is not the failure mode we want to test.
  page: async ({ page }, use) => {
    await page.route('https://www.gstatic.com/flutter-canvaskit/**', async (route) => {
      const file = new URL(route.request().url()).pathname.split('/').slice(3).join('/');
      const local = path.join(CANVASKIT_DIR, file);
      if (fs.existsSync(local)) {
        await route.fulfill({
          path: local,
          contentType: local.endsWith('.wasm') ? 'application/wasm' : 'application/javascript',
        });
      } else {
        await route.abort();
      }
    });
    // Fonts: serve a local TTF immediately in CI/offline runs so CanvasKit
    // paints real glyphs without stalling 5s per font file on unreachable CDNs.
    await page.route('https://fonts.gstatic.com/**', async (route) => {
      if (LOCAL_FALLBACK_FONT && process.env.E2E_USE_LIVE_FONTS !== '1') {
        await route.fulfill({ path: LOCAL_FALLBACK_FONT, contentType: 'font/ttf' });
        return;
      }
      try {
        const response = await route.fetch({ timeout: 1_500 });
        await route.fulfill({ response });
      } catch {
        if (LOCAL_FALLBACK_FONT) {
          await route.fulfill({ path: LOCAL_FALLBACK_FONT, contentType: 'font/ttf' });
        } else {
          await route.abort();
        }
      }
    });
    await use(page);
  },

  supabase: [
    async ({ page, mockOptions }, use) => {
      const mock = new SupabaseMock(mockOptions);
      await mock.install(page);
      await use(mock);
      await mock.releaseHungRequests();
    },
    { auto: true },
  ],

  flutterErrors: [
    async ({ page }, use) => {
      const errors: string[] = [];
      page.on('pageerror', (e) => {
        // Ignore bare DOM WebSocket `Error` events fired by Realtime reconnect
        // timers while tests intentionally toggle `context.setOffline(true)`.
        if (!e.message || e.message === 'Error') return;
        errors.push(`pageerror: ${e.message}`);
      });
      page.on('console', (msg) => {
        const text = msg.text();
        // Debug/profile builds print these; release builds swallow them,
        // which is why layout tests ALSO do geometric checks.
        if (
          /RenderFlex overflowed|A RenderFlex overflowed|EXCEPTION CAUGHT BY|Unhandled Exception/i.test(
            text,
          )
        ) {
          errors.push(text);
        }
      });
      await use(errors);
    },
    { auto: true },
  ],
});

export { expect };

// -----------------------------------------------------------------------------
// Flutter helpers
// -----------------------------------------------------------------------------

export const semanticsHost = (page: Page) => page.locator('flt-semantics-host');

/** Waits until the Flutter engine has booted and produced a semantics tree. */
export async function waitForFlutterReady(page: Page) {
  await semanticsHost(page).waitFor({ state: 'attached', timeout: 60_000 });
}

export function semanticsText(page: Page, text: string | RegExp): Locator {
  return semanticsHost(page).getByText(text);
}

/**
 * Flutter labels a TextField's semantics node with "<label>" (plus current
 * value / error text), so we anchor on the start of the accessible name.
 */
export function textField(page: Page, label: string): Locator {
  return page.getByRole('textbox', { name: new RegExp(`^${escapeRegExp(label)}`) });
}

export async function fillField(page: Page, label: string, value: string) {
  const field = textField(page, label);
  await field.click();
  await field.fill(value);
}

export async function gotoApp(page: Page, route = '/#/home') {
  await page.goto(route);
  await waitForFlutterReady(page);
}

/**
 * Flutter only mirrors a TextField's text into its semantics <input> while
 * the field is being edited, so focus it first, then read the DOM value.
 */
export async function readFieldValue(page: Page, label: string): Promise<string> {
  const field = textField(page, label);
  await field.click();
  return field.inputValue();
}

export const saveButton = (page: Page) => page.getByRole('button', { name: 'Save Changes' });

/**
 * Marks a test that asserts the DESIRED behaviour for a gap the app does not
 * implement yet. It is reported as "expected to fail"; once the feature ships
 * the test unexpectedly passes and Playwright flags it, prompting removal of
 * this marker. Keeps CI green without hiding the requirement.
 */
export function knownGap(description: string) {
  test.info().annotations.push({ type: 'known-gap', description });
  test.fail(true, description);
}

/**
 * Navigates to Edit Profile the way a user would (Profile tab -> edit icon) so
 * that GoRouter has a real back-stack entry (needed for back-button tests).
 */
export async function openEditProfile(page: Page) {
  await gotoApp(page, '/#/home');
  await page.getByRole('tab', { name: 'Profile' }).click();
  await expect(page.getByRole('switch', { name: /Dark Mode/ })).toBeVisible();
  await editProfileButton(page).click();
  await expect(textField(page, 'Full Name')).toBeVisible();
}

/**
 * The Profile AppBar edit IconButton currently has no `tooltip`, so Flutter
 * emits an *unlabeled* semantics button (an a11y defect). Prefer the labelled
 * locator so this helper upgrades automatically once `tooltip: 'Edit Profile'`
 * is added; fall back to the first empty, unlabeled button (the AppBar action).
 */
export function editProfileButton(page: Page): Locator {
  return page
    .getByRole('button', { name: 'Edit Profile' })
    .or(semanticsHost(page).locator('flt-semantics[role="button"]:not([aria-label]):empty'))
    .first();
}

/**
 * Proves the Dart event loop is alive: Flutter only rebuilds semantics if the
 * isolate is processing frames. We additionally measure requestAnimationFrame
 * throughput to prove the browser main thread (where dart2js runs) is not
 * blocked by a synchronous wait.
 */
export async function measureFrameRate(page: Page, ms = 1000): Promise<number> {
  return page.evaluate(
    (duration) =>
      new Promise<number>((resolve) => {
        let frames = 0;
        const start = performance.now();
        const tick = () => {
          frames++;
          if (performance.now() - start < duration) requestAnimationFrame(tick);
          else resolve((frames * 1000) / (performance.now() - start));
        };
        requestAnimationFrame(tick);
      }),
    ms,
  );
}

/**
 * Geometric overflow check for release builds (where Flutter does not paint
 * the yellow/black overflow stripes nor log RenderFlex errors): every visible
 * semantics node must lie horizontally inside the viewport. A Row that
 * overflows pushes its children's semantic rects past the right edge.
 */
export async function findHorizontallyClippedNodes(page: Page): Promise<string[]> {
  return page.evaluate(() => {
    const vw = window.innerWidth;
    const offenders: string[] = [];

    // Identify intentional horizontal scroll containers (`ListView(scrollDirection: Axis.horizontal)`):
    // Flutter Web sets `scrollbar-width: none` (and `overflow-x: scroll` when content exceeds width)
    // exclusively on `SemanticsFlag.hasImplicitScrolling` scrollports, never on `Row`/`RenderFlex`.
    const isInsideHorizontalScrollable = (node: Element): boolean => {
      let cur = node.parentElement as HTMLElement | null;
      while (cur && cur.tagName.toLowerCase() !== 'flt-semantics-host') {
        if (
          cur.style.overflowX === 'scroll' ||
          (cur.style.scrollbarWidth === 'none' && cur.style.overflowY !== 'scroll')
        ) {
          return true;
        }
        cur = cur.parentElement as HTMLElement | null;
      }
      return false;
    };

    document.querySelectorAll('flt-semantics-host flt-semantics').forEach((el) => {
      const r = (el as HTMLElement).getBoundingClientRect();
      if (r.width === 0 || r.height === 0) return;
      const label = (el.getAttribute('aria-label') ?? el.textContent ?? '').trim();
      if (!label) return;
      if (isInsideHorizontalScrollable(el)) return;
      if (r.left < -1 || r.right > vw + 1) {
        offenders.push(`${label.slice(0, 40)} [${Math.round(r.left)}..${Math.round(r.right)} / ${vw}]`);
      }
    });
    return offenders;
  });
}

function escapeRegExp(s: string) {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}
