/**
 * Comprehensive Flutter Web Integration & E2E Edge-Case Suite (Playwright + TypeScript)
 *
 * Architectural context for Flutter Web under Playwright:
 * - Renderer: AutoEase compiles to CanvasKit (`main.dart.js` + `canvaskit.wasm`),
 *   which paints UI into a WebGL `<canvas>` rather than HTML DOM elements.
 * - Semantics Bridge: Built with `--dart-define=ENABLE_SEMANTICS=true`, Flutter
 *   calls `SemanticsBinding.instance.ensureSemantics()` at startup and projects
 *   an accessible shadow tree into `<flt-semantics-host>`. All locators and
 *   bounding-box overflow checks target this semantics tree.
 * - State & Routing: Riverpod (`ProfileController`, `AuthController`),
 *   `GoRouter` (browser History API integration), `shared_preferences`
 *   (`window.localStorage` with `flutter.*` prefix), and `supabase_flutter`.
 */
import {
  DB_LIMITS,
  SESSION_STORAGE_KEY,
} from './support/supabase-mock';
import {
  expect,
  fillField,
  findHorizontallyClippedNodes,
  gotoApp,
  knownGap,
  measureFrameRate,
  openEditProfile,
  readFieldValue,
  saveButton,
  semanticsHost,
  semanticsText,
  test,
  textField,
} from './support/fixtures';
import {
  liveBackendConfigured,
  patchProfileLive,
  signInLive,
} from './support/live-backend';
import { meanLuminance, measureTextContrast } from './support/pixels';

// Allow generous headroom for initial headless CanvasKit WASM compilation in CI.
test.setTimeout(90_000);

// =============================================================================
// 1. Bad Connection (Network Resilience)
// =============================================================================
test.describe('1. Bad Connection (Network Resilience)', () => {
  test('handles high API latency with loading state without freezing the Dart isolate', async ({
    page,
    supabase,
    flutterErrors,
  }) => {
    await openEditProfile(page);

    // WHY: Inject 2.2s latency on PostgREST PATCH via page.route() (wired inside
    // SupabaseMock). On Flutter Web, dart2js compiles async/await onto the
    // browser event loop; a poorly written busy-wait or synchronous JSON loop
    // would starve requestAnimationFrame and freeze animations/scrolling.
    supabase.faults.profilesPatch = { kind: 'delay', ms: 2_200 };

    await fillField(page, 'Full Name', 'Latency Resilient User');
    await saveButton(page).click();

    // Immediately while the PATCH is in-flight, EditProfileScreen sets
    // `_isSaving = true`, swapping `Text('Save Changes')` for a
    // `CircularProgressIndicator` and setting `FilledButton.onPressed = null`.
    await expect(saveButton(page)).toBeHidden();

    // Prove the Dart UI isolate / browser main thread keeps pumping frames (>5fps
    // even under headless SwiftShader WebGL) while awaiting the slow network Future.
    const fps = await measureFrameRate(page, 900);
    expect(fps).toBeGreaterThan(5);

    // Once the delayed response resolves, EditProfileScreen pops back to Profile
    // and surfaces the confirmation SnackBar.
    await expect(
      semanticsText(page, 'Profile updated successfully'),
    ).toBeVisible({ timeout: 10_000 });
    await expect(semanticsText(page, 'Latency Resilient User')).toBeVisible();
    expect(flutterErrors).toEqual([]);
  });

  test('recovers gracefully from dropped/offline network during save without losing form input', async ({
    page,
    context,
    supabase,
    flutterErrors,
  }) => {
    await openEditProfile(page);
    await fillField(page, 'Full Name', 'Offline Draft User');

    // WHY: Simulate an abrupt connection drop (`net::ERR_INTERNET_DISCONNECTED`)
    // on the profile PATCH endpoint via Playwright's `route.abort()`.
    // Riverpod's `ProfileController._guardMutation` catches the exception and
    // emits `AsyncError.copyWithPrevious`, which `AsyncValueUI` renders as an
    // error SnackBar without tearing down the current `EditProfileScreen` state.
    supabase.faults.profilesPatch = {
      kind: 'abort',
      errorCode: 'internetdisconnected',
    };

    await saveButton(page).click();

    // Save button must re-enable (`_isSaving = false`) so the user is not stuck
    // on an infinite spinner, and user input must remain intact for retry.
    await expect(saveButton(page)).toBeVisible();
    expect(await readFieldValue(page, 'Full Name')).toBe('Offline Draft User');

    // Also verify browser-level offline state (`navigator.onLine === false`) does
    // not crash the running Flutter engine or Realtime reconnect timer.
    await context.setOffline(true);
    const fpsWhileOffline = await measureFrameRate(page, 500);
    expect(fpsWhileOffline).toBeGreaterThan(5);
    await context.setOffline(false);

    // Restore connectivity and verify retry succeeds cleanly.
    supabase.faults.profilesPatch = undefined;
    await saveButton(page).click();

    await expect(
      semanticsText(page, 'Profile updated successfully'),
    ).toBeVisible();
    await expect(semanticsText(page, 'Offline Draft User')).toBeVisible();
    expect(flutterErrors).toEqual([]);
  });
});

// =============================================================================
// 2. Big Text (Accessibility & UI Overflow)
// =============================================================================
test.describe('2. Big Text (Accessibility & UI Overflow)', () => {
  test('adapts to 200% OS/browser font scaling on narrow mobile viewport without RenderFlex overflow', async ({
    page,
    flutterErrors,
  }) => {
    // Constrain to an iPhone SE-width viewport (375px) where 200% text scaling
    // is most likely to trigger horizontal `Row` / `RenderFlex` overflows.
    await page.setViewportSize({ width: 375, height: 667 });

    // Measure baseline 100% (`16px` root) control geometry first.
    await openEditProfile(page);
    const baselineButtonBox = await saveButton(page).boundingBox();
    expect(baselineButtonBox).not.toBeNull();

    // WHY: Flutter Web's `BrowserEnvironment` computes `PlatformDispatcher.textScaleFactor`
    // as `getComputedStyle(document.documentElement).fontSize / 16` and observes
    // attribute mutations on `<html>`. Setting `document.documentElement.style.fontSize = '32px'`
    // drives Flutter's internal `MediaQuery.textScalerOf(context)` to `2.0x` (200%),
    // forcing CanvasKit's SkParagraph layout engine to re-measure all `Text` widgets.
    await page.evaluate(() => {
      document.documentElement.style.fontSize = '32px';
    });
    await page.waitForTimeout(600);

    const scaledButtonBox = await saveButton(page).boundingBox();
    expect(scaledButtonBox).not.toBeNull();
    // Confirm Flutter actually picked up the 200% text scale factor.
    expect(scaledButtonBox!.height).toBeGreaterThan(
      baselineButtonBox!.height * 1.15,
    );

    // 1) Console check (catches yellow/black stripe `RenderFlex overflowed` in debug/profile builds)
    expect(flutterErrors).toEqual([]);

    // 2) Geometric check (catches overflows in release builds where Flutter silences
    //    `FlutterError.onError` assertions): no semantics node may bleed past [0, viewportWidth].
    const editClipped = await findHorizontallyClippedNodes(page);
    expect(editClipped).toEqual([]);

    // Navigate back to Profile & Home tabs at 200% scale and verify their Rows/Cards adapt too.
    await page.goBack();
    await expect(page.getByRole('switch', { name: /Dark Mode/ })).toBeVisible();
    expect(await findHorizontallyClippedNodes(page)).toEqual([]);

    await page.getByRole('tab', { name: 'Home' }).click();
    await expect(semanticsText(page, 'Quick Actions')).toBeVisible();
    expect(await findHorizontallyClippedNodes(page)).toEqual([]);
    expect(flutterErrors).toEqual([]);
  });
});

// =============================================================================
// 3. Save is Lost (State & Persistence)
// =============================================================================
test.describe('3. Save is Lost (State & Persistence)', () => {
  test('persists shared_preferences flags, auth session, and committed Riverpod state across reload, and rolls back partial failures', async ({
    page,
    supabase,
  }) => {
    await openEditProfile(page);

    // WHY: On Flutter Web, `shared_preferences` writes keys prefixed with `flutter.`
    // into `window.localStorage`, while `supabase_flutter` stores the JWT session
    // under `sb-<project-ref>-auth-token`. Verify both exist in browser storage.
    const storageBefore = await page.evaluate((sessionKey) => {
      return {
        firstTimeFlag: window.localStorage.getItem('flutter.is_first_time'),
        hasAuthSession: Boolean(window.localStorage.getItem(sessionKey)),
      };
    }, SESSION_STORAGE_KEY);
    expect(storageBefore.firstTimeFlag).toBe('false');
    expect(storageBefore.hasAuthSession).toBe(true);

    // Simulate a crash halfway through the two-phase profile update:
    // `ProfileController.updateProfile()` updates `public.profiles` first and then
    // syncs `auth.users` metadata; if `auth/v1/user` fails, it rolls `profiles` back
    // so a subsequent page reload never boots into a split-brain state.
    supabase.faults.authUserUpdate = {
      kind: 'status',
      status: 503,
      body: { message: 'Auth metadata sync unavailable' },
    };
    await fillField(page, 'Full Name', 'Half Saved Crash');
    await saveButton(page).click();
    // Wait for both the forward PATCH and ProfileController's compensating rollback PATCH.
    await expect.poll(() => supabase.patchBodies.length).toBe(2);
    await expect(saveButton(page)).toBeVisible();

    // Reload the browser tab (`page.reload()`) and confirm Riverpod + GoRouter
    // recover the uncorrupted original profile ('Jane Customer') without
    // resetting onboarding (`flutter.is_first_time`).
    await page.reload();
    await expect(semanticsHost(page)).toBeAttached({ timeout: 45_000 });
    await page.goto('/#/home');
    await expect(semanticsHost(page)).toBeAttached({ timeout: 45_000 });
    await page.getByRole('tab', { name: 'Profile' }).click();
    await expect(semanticsText(page, 'Jane Customer')).toBeVisible();

    // Now allow full commit, save, reload the entire SPA, and confirm persistence.
    supabase.faults.authUserUpdate = undefined;
    await openEditProfile(page);
    await fillField(page, 'Full Name', 'Persisted After Reload');
    await saveButton(page).click();
    await expect(
      semanticsText(page, 'Profile updated successfully'),
    ).toBeVisible();

    await page.reload();
    await expect(semanticsHost(page)).toBeAttached({ timeout: 45_000 });
    await page.getByRole('tab', { name: 'Profile' }).click();
    await expect(semanticsText(page, 'Persisted After Reload')).toBeVisible();
  });

  test('recovers unsaved Edit Profile form draft from localStorage when page reloads mid-save', async ({
    page,
    supabase,
  }) => {
    knownGap(
      'EditProfileScreen currently keeps `_nameController` only in ephemeral Widget State; wire draft persistence to `shared_preferences` (`flutter.profile_draft_name`) to pass this test.',
    );

    await openEditProfile(page);
    await fillField(page, 'Full Name', 'Unsaved Crash Draft');

    // Hold the network request in-flight, then sever the socket and trigger a
    // hard browser reload mid-save to simulate a tab crash before server commit.
    supabase.faults.profilesPatch = { kind: 'hang' };
    const patchInFlight = page.waitForRequest(
      (req) => req.url().includes('/rest/v1/profiles') && req.method() === 'PATCH',
    );
    await saveButton(page).click();
    await patchInFlight;
    await supabase.releaseHungRequests();
    await page.reload();

    await openEditProfile(page);
    expect(await readFieldValue(page, 'Full Name')).toBe('Unsaved Crash Draft');
  });
});

// =============================================================================
// 4. Dark Mode (Theme & Contrast)
// =============================================================================
test.describe('4. Dark Mode (Theme & Contrast)', () => {
  test.describe('System theme detection (ThemeMode.system)', () => {
    // WHY: In `AutoEaseApp.build()` (`lib/main.dart`), `themeMode` resolves to
    // `ThemeMode.system` whenever no user profile override is active. Flutter Web
    // listens to `window.matchMedia('(prefers-color-scheme: dark)')` and swaps
    // between `AppTheme.lightTheme` (`#F5F7FA`) and `AppTheme.darkTheme` (`#101216`).
    test.use({ mockOptions: { authenticated: false } });

    test('switches CanvasKit palette via emulateMedia({ colorScheme: "dark" }) and preserves WCAG contrast', async ({
      page,
      flutterErrors,
    }) => {
      await page.emulateMedia({ colorScheme: 'light' });
      await gotoApp(page, '/#/login');
      await expect(semanticsText(page, 'Welcome Back!')).toBeVisible();
      // Allow flutter_animate entrance transitions to settle before pixel sampling.
      await page.waitForTimeout(1_100);

      const lightLum = await meanLuminance(page);

      // Dynamically flip OS preference to Dark Mode without reloading the page.
      await page.emulateMedia({ colorScheme: 'dark' });
      await page.waitForTimeout(500);

      const darkLum = await meanLuminance(page);

      // CanvasKit must have repainted the Scaffold surface from `#F5F7FA` to `#101216`.
      expect(lightLum).toBeGreaterThan(0.45);
      expect(darkLum).toBeLessThan(0.25);
      expect(lightLum - darkLum).toBeGreaterThan(0.30);

      // Verify primary CTA button (`Login`) maintains WCAG AA contrast (>= 4.5:1)
      // in dark mode (`#64B5F6` fill with `#00214B` `onPrimary` glyph pixels).
      const loginButton = page.getByRole('button', { name: 'Login' });
      await expect(loginButton).toBeVisible();
      const buttonContrast = await measureTextContrast(loginButton);
      expect(buttonContrast).toBeGreaterThanOrEqual(4.5);
      expect(flutterErrors).toEqual([]);
    });
  });

  test.describe('Authenticated user Dark Mode preference', () => {
    test.use({ mockOptions: { authenticated: true, darkModeEnabled: true } });

    test('renders custom GlassCard and FilledButton widgets with readable contrast in Dark Mode', async ({
      page,
      flutterErrors,
    }) => {
      await openEditProfile(page);
      await page.waitForTimeout(400);

      const darkSurfaceLum = await meanLuminance(page);
      expect(darkSurfaceLum).toBeLessThan(0.2);

      const saveContrast = await measureTextContrast(saveButton(page));
      expect(saveContrast).toBeGreaterThanOrEqual(4.5);
      expect(flutterErrors).toEqual([]);
    });
  });
});

// =============================================================================
// 5. Charged Twice (Payment Idempotency)
// =============================================================================
test.describe('5. Charged Twice (Payment Idempotency)', () => {
  // Explicitly deferred per story note until the Payment checkout flow ships.
  test.skip(
    'prevents duplicate charges via UI button lock and backend Idempotency-Key header (Deferred to Payment Story)',
    async ({ page }) => {
      const processedKeys = new Map<string, { chargeId: string }>();
      let networkAttempts = 0;

      // WHY: Even when Flutter disables a button on `onPressed`, pointer events
      // queued in the same frame—or network retries—can still emit duplicate POSTs.
      // Intercepting `/functions/v1/create-payment` verifies both layers:
      //   1) Client sends a deterministic `Idempotency-Key` UUID per checkout intent.
      //   2) Backend deduplicates retries and returns the single original charge.
      await page.route('**/functions/v1/create-payment', async (route, req) => {
        networkAttempts++;
        const key = req.headers()['idempotency-key'];
        expect(key, 'Payment POST must carry an Idempotency-Key header').toBeTruthy();

        await new Promise((r) => setTimeout(r, 600));
        if (!processedKeys.has(key)) {
          processedKeys.set(key, { chargeId: 'ch_autoease_001' });
        }
        await route.fulfill({
          status: 200,
          contentType: 'application/json',
          body: JSON.stringify({
            status: 'succeeded',
            ...processedKeys.get(key)!,
          }),
        });
      });

      await gotoApp(page, '/#/booking/confirm');
      const payBtn = page.getByRole('button', { name: /Pay|Confirm Booking/i });
      const box = await payBtn.boundingBox();
      expect(box).not.toBeNull();

      // Rapid hardware double-click on the exact button coordinates.
      await page.mouse.dblclick(box!.x + box!.width / 2, box!.y + box!.height / 2);

      await expect(payBtn).toBeDisabled();
      expect(networkAttempts).toBe(1);
      expect(processedKeys.size).toBe(1);
    },
  );

  test('guards existing Submit/Save mutation against rapid double-clicking while in-flight', async ({
    page,
    supabase,
  }) => {
    await openEditProfile(page);
    await fillField(page, 'Full Name', 'Single Mutation Only');

    supabase.faults.profilesPatch = { kind: 'delay', ms: 800 };

    // WHY: Click raw canvas coordinates twice back-to-back without awaiting UI
    // settle. `EditProfileScreen._isSaving` + `ProfileController._guardMutation`
    // must drop the second tap so PostgREST receives exactly 1 PATCH request.
    const box = await saveButton(page).boundingBox();
    expect(box).not.toBeNull();
    const cx = box!.x + box!.width / 2;
    const cy = box!.y + box!.height / 2;
    await page.mouse.click(cx, cy);
    await page.mouse.click(cx, cy);

    await expect(saveButton(page)).toBeHidden();
    await expect(
      semanticsText(page, 'Profile updated successfully'),
    ).toBeVisible();
    expect(supabase.patchBodies).toHaveLength(1);
  });
});

// =============================================================================
// 6. Back Wipes It (Navigation State)
// =============================================================================
test.describe('6. Back Wipes It (Navigation State)', () => {
  test('preserves Riverpod session and profile state across browser native Back/Forward navigation', async ({
    page,
    flutterErrors,
  }) => {
    // WHY: Flutter Web's `MultiEntriesBrowserHistory` + `GoRouter` bind to the
    // browser History API (`popstate`). Note that `GoRouter.optionURLReflectsImperativeAPIs`
    // defaults to `false`, so imperative `context.push('/profile/edit')` pops
    // via Flutter's `didPopRoute` on `page.goBack()`, whereas declarative URL
    // transitions (`/#/home` <-> `/#/profile/edit`) update `location.hash` in both directions.
    await openEditProfile(page);
    await expect(
      page.getByRole('heading', { name: 'Edit Profile' }),
    ).toBeVisible();

    // 1) Browser Back from imperative `context.push('/profile/edit')` pops back
    //    to the Profile tab without losing Riverpod's `ProfileController` state.
    await page.goBack();
    await expect(page.getByRole('switch', { name: /Dark Mode/ })).toBeVisible();
    await expect(semanticsText(page, 'Jane Customer')).toBeVisible();

    // 2) Declarative multi-entry Back/Forward round-trip (`/#/home` -> `/#/profile/edit`).
    await page.goto('/#/profile/edit');
    await expect(textField(page, 'Full Name')).toBeVisible();
    await page.goBack();
    await expect(semanticsText(page, 'Quick Actions')).toBeVisible();
    await page.goForward();
    await expect(textField(page, 'Full Name')).toBeVisible();
    expect(await readFieldValue(page, 'Full Name')).toBe('Jane Customer');
    expect(flutterErrors).toEqual([]);
  });

  test('intercepts browser Back navigation via PopScope when Edit Profile has unsaved changes', async ({
    page,
  }) => {
    knownGap(
      'EditProfileScreen does not wrap its Scaffold in `PopScope(canPop: !_isDirty)` yet; browser `goBack()` pops immediately without a "Discard changes?" confirmation dialog.',
    );

    await openEditProfile(page);
    await fillField(page, 'Full Name', 'Dirty Unsaved Edit');

    await page.goBack();

    // Desired UX: `PopScope.onPopInvokedWithResult` intercepts browser popstate
    // and presents a confirmation dialog while keeping the user on `/profile/edit`.
    await expect(semanticsText(page, /Discard changes\?/i)).toBeVisible();
    expect(page.url()).toContain('/profile/edit');
  });
});

// =============================================================================
// 7. Long Name (Boundary Testing & Truncation)
// =============================================================================
test.describe('7. Long Name (Boundary Testing & Truncation)', () => {
  test('handles 500+ character input without UI overflow and surfaces clean 400 validation (zero 500s)', async ({
    page,
    supabase,
    flutterErrors,
  }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await openEditProfile(page);

    const overlongName = 'Alexandria '.repeat(50) + 'Von AutoEase'; // 562 chars
    expect(overlongName.length).toBeGreaterThan(500);

    // WHY: Entering 500+ chars into a single-line Flutter `TextFormField` scrolls
    // its internal `EditableText` viewport horizontally. If ancestor widgets lack
    // bounded width constraints, it triggers `RenderFlex` overflow.
    await fillField(page, 'Full Name', overlongName);
    expect(await findHorizontallyClippedNodes(page)).toEqual([]);

    await saveButton(page).click();

    // Backend enforces `CHECK (char_length(name) <= 120)` -> HTTP 400 (`23514`),
    // NEVER an unhandled HTTP 500. Flutter catches `PostgrestException` and stays
    // on Edit Profile with an error SnackBar so the user can shorten their name.
    expect(supabase.serverErrors).toEqual([]);
    await expect(
      semanticsText(page, /profiles_name_length_check|violates check constraint/i),
    ).toBeVisible();
    await expect(saveButton(page)).toBeVisible();

    // Now test the exact upper boundary (120 characters) — must succeed cleanly
    // and render on Profile & Home screens without bleeding past viewport bounds.
    const maxValidName = 'B'.repeat(DB_LIMITS.name);
    await fillField(page, 'Full Name', maxValidName);
    await saveButton(page).click();

    await expect(
      semanticsText(page, 'Profile updated successfully'),
    ).toBeVisible();
    expect(await findHorizontallyClippedNodes(page)).toEqual([]);
    expect(flutterErrors).toEqual([]);
  });

  test('live Supabase contract: enforces 120-char name CHECK constraint and 40-char phone truncation', async ({
    request,
  }) => {
    test.skip(
      !liveBackendConfigured,
      'Set E2E_LIVE_SUPABASE_URL, E2E_LIVE_SUPABASE_ANON_KEY, E2E_LIVE_USER_EMAIL, and E2E_LIVE_USER_PASSWORD to run against a live Supabase instance.',
    );

    const session = await signInLive(request);
    const tooLong = await patchProfileLive(request, session, {
      name: 'X'.repeat(501),
      full_name: 'X'.repeat(501),
    });
    expect(tooLong.status()).toBe(400);
    expect(tooLong.status()).toBeLessThan(500);

    const longPhone = await patchProfileLive(request, session, {
      phone: '+1-' + '9'.repeat(80),
    });
    expect(longPhone.ok()).toBe(true);
    const updated = (await longPhone.json()) as { phone: string };
    expect(updated.phone.length).toBeLessThanOrEqual(DB_LIMITS.phone);
  });
});

// =============================================================================
// 8. Rotate (Responsive State)
// =============================================================================
test.describe('8. Rotate (Responsive State)', () => {
  test('preserves unsaved form state and rebuilds layout cleanly across portrait <-> landscape rotation', async ({
    page,
    flutterErrors,
  }) => {
    // Start in mobile Portrait (`width < height` -> `Orientation.portrait`).
    await page.setViewportSize({ width: 390, height: 844 });
    await openEditProfile(page);

    const draftName = 'Rotated Unsaved Mechanic';
    const draftPhone = '+27 83 999 4242';
    await fillField(page, 'Full Name', draftName);
    await fillField(page, 'Phone Number', draftPhone);

    // WHY: `page.setViewportSize()` fires a browser `resize` event, updating
    // `PlatformDispatcher.views.first.physicalSize` and causing `MediaQuery` /
    // `OrientationBuilder` dependents to rebuild. Because `_nameController` and
    // `_phoneController` live on `_EditProfileScreenState` (not recreated inside
    // `build()`), unsaved edits must survive the portrait -> landscape -> portrait cycle.
    await page.setViewportSize({ width: 844, height: 390 }); // Landscape
    await page.waitForTimeout(400);

    expect(await findHorizontallyClippedNodes(page)).toEqual([]);
    expect(await readFieldValue(page, 'Full Name')).toBe(draftName);
    expect(await readFieldValue(page, 'Phone Number')).toBe(draftPhone);

    // In 390px-tall landscape, `SingleChildScrollView` must keep `Save Changes`
    // reachable via scrolling without vertical `RenderFlex` overflow.
    await saveButton(page).scrollIntoViewIfNeeded();
    await expect(saveButton(page)).toBeVisible();

    // Rotate back to Portrait and confirm state is still intact and submittable.
    await page.setViewportSize({ width: 390, height: 844 });
    await page.waitForTimeout(400);

    expect(await readFieldValue(page, 'Full Name')).toBe(draftName);
    expect(await readFieldValue(page, 'Phone Number')).toBe(draftPhone);

    await saveButton(page).click();
    await expect(
      semanticsText(page, 'Profile updated successfully'),
    ).toBeVisible();
    expect(flutterErrors).toEqual([]);
  });
});

// =============================================================================
// 9. Script in Name (Security / XSS Prevention)
// =============================================================================
test.describe('9. Script in Name (Security / XSS Prevention)', () => {
  test('neutralizes <script> and event-handler XSS payloads in Flutter Web renderer, semantics DOM, and API transport', async ({
    page,
    supabase,
    flutterErrors,
  }) => {
    const dialogs: string[] = [];
    page.on('dialog', (d) => {
      dialogs.push(d.message());
      void d.dismiss();
    });

    await openEditProfile(page);

    // Payload fits under the 120-char DB check constraint so it exercises the
    // FULL round-trip: TextFormField -> PostgREST PATCH -> Realtime/SELECT ->
    // ProfileScreen & HomeScreen rendering.
    const xssPayload =
      `<script>window.__xss=1;alert(1)</script><img src=x onerror=window.__xss=2>`;
    expect(xssPayload.length).toBeLessThanOrEqual(DB_LIMITS.name);

    await fillField(page, 'Full Name', xssPayload);
    await saveButton(page).click();

    await expect(
      semanticsText(page, 'Profile updated successfully'),
    ).toBeVisible();

    // WHY: Two independent surfaces exist in Flutter Web:
    //   1) CanvasKit rasterizes glyphs onto a WebGL `<canvas>` (never HTML-parsed).
    //   2) `<flt-semantics-host>` mirrors labels into real DOM `<span>` / `aria-label`
    //      nodes via `textContent` / `setAttribute`, NOT `innerHTML`. If Flutter
    //      or a custom platform view ever used `innerHTML`, `<img onerror=...>`
    //      would execute right inside `<flt-semantics-host>`!
    await expect(semanticsText(page, xssPayload)).toBeVisible();

    const securityAudit = await page.evaluate(() => {
      const host = document.querySelector('flt-semantics-host');
      return {
        xssGlobal: (window as unknown as { __xss?: unknown }).__xss ?? null,
        injectedScripts: host ? host.querySelectorAll('script').length : 0,
        injectedImages: host ? host.querySelectorAll('img').length : 0,
      };
    });

    expect(dialogs).toEqual([]);
    expect(securityAudit).toEqual({
      xssGlobal: null,
      injectedScripts: 0,
      injectedImages: 0,
    });

    // Verify backend API payload was JSON-serialized cleanly as a string literal.
    expect(supabase.patchBodies.at(-1)).toMatchObject({
      name: xssPayload,
      full_name: xssPayload,
    });
    expect(flutterErrors).toEqual([]);
  });
});
