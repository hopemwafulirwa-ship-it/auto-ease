# AutoEase Playwright E2E Tests

End-to-end browser tests running against the compiled Flutter Web app (`build/web`) with Flutter's semantics tree enabled (`--dart-define=ENABLE_SEMANTICS=true`).

## Quick Start

From the repository root:

```bash
./scripts/run_e2e_playwright.sh
```

This builds `build/web` with `--dart-define=ENABLE_SEMANTICS=true`, starts the local static server in `serve_web.mjs`, and runs Playwright in headless Chromium.

## Useful Commands

Run against an existing `build/web` without rebuilding:

```bash
./scripts/run_e2e_playwright.sh --skip-build
```

Run directly from `e2e/` (after building `build/web`):

```bash
cd e2e
npm test
npm run test:headed
npm run test:visual
npm run test:ui
npm run test:record && npm run report
npm run typecheck
```

- `npm run test:visual` — opens a visible Chromium window with `500ms` slow-motion between actions so you can watch each step live.
- `npm run test:ui` — launches Playwright's interactive UI runner with time-travel snapshots.
- `npm run test:record && npm run report` — records `.webm` videos for every test and opens them in the HTML report.

Point the Flutter Web build at a local Supabase instance:

```bash
./scripts/run_e2e_playwright.sh \
  --dart-define=SUPABASE_URL=http://127.0.0.1:54321 \
  --dart-define=SUPABASE_ANON_KEY=<your-local-anon-key>
```
