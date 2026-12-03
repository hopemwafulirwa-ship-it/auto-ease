/**
 * In-browser Supabase backend emulator for Flutter Web E2E tests.
 *
 * WHY: The Flutter app talks to Supabase over three channels:
 *   1. GoTrue  (REST)      – /auth/v1/*        – session + user metadata
 *   2. PostgREST (REST)    – /rest/v1/*        – `profiles` reads/writes
 *   3. Realtime (WebSocket)– /realtime/v1/*    – `.stream()` used by
 *      ProfileRepository.watchProfile()
 *
 * `supabase_flutter`'s `.stream()` only issues its initial REST SELECT *after*
 * the realtime channel reports SUBSCRIBED. If we only mocked REST, the profile
 * stream would never emit and every authenticated screen would hang on a
 * spinner. So we also emulate the Phoenix channel handshake via
 * `page.routeWebSocket()`.
 *
 * The emulator mirrors the real DB contract defined in
 * supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql:
 *   - name / full_name  > 120 chars  -> 400 (23514 check_violation)
 *   - phone trimmed + truncated to 40, email to 320 (BEFORE trigger)
 *   - text is stored verbatim (no HTML stripping) – output encoding is the
 *     client's job, which is exactly what the XSS tests verify.
 *
 * Every request to the Supabase host is intercepted, so tests NEVER touch the
 * production project, even if a new endpoint is added to the app.
 */
import type { Page, Request, Route, WebSocketRoute } from '@playwright/test';

export const SUPABASE_HOST =
  process.env.E2E_SUPABASE_HOST ?? 'wjwrocuculmcxgzrffgh.supabase.co';
const PROJECT_REF = SUPABASE_HOST.split('.')[0];
/** Key supabase_flutter (web) uses to persist the session in localStorage. */
export const SESSION_STORAGE_KEY = `sb-${PROJECT_REF}-auth-token`;

export const TEST_USER_ID = '22222222-2222-4222-8222-222222222222';
export const TEST_EMAIL = 'qa.customer@example.com';

/** DB limits from the migrations (keep in sync with SQL CHECK constraints). */
export const DB_LIMITS = { name: 120, phone: 40, email: 320 } as const;

export type Fault =
  | { kind: 'abort'; errorCode?: 'failed' | 'internetdisconnected' | 'timedout' }
  | { kind: 'delay'; ms: number }
  | { kind: 'hang' } // never responds – simulates a dead TCP connection
  | { kind: 'status'; status: number; body: unknown };

export interface ProfileRow {
  id: string;
  name: string | null;
  full_name: string | null;
  email: string;
  phone: string;
  avatar_url: string | null;
  role: 'customer' | 'mechanic';
  notifications_enabled: boolean;
  dark_mode_enabled: boolean;
  created_at: string;
  updated_at: string;
}

export interface MockOptions {
  role?: 'customer' | 'mechanic';
  name?: string;
  phone?: string;
  darkModeEnabled?: boolean;
  /** Seed an authenticated session in localStorage before Flutter boots. */
  authenticated?: boolean;
}

function base64Url(input: string): string {
  return Buffer.from(input).toString('base64url');
}

/** Unsigned JWT – GoTrue/realtime clients only decode it, never verify it. */
function fakeJwt(userId: string, expSeconds: number): string {
  const header = base64Url(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload = base64Url(
    JSON.stringify({
      sub: userId,
      aud: 'authenticated',
      role: 'authenticated',
      email: TEST_EMAIL,
      exp: expSeconds,
      iat: expSeconds - 3600,
    }),
  );
  return `${header}.${payload}.e2e-signature`;
}

export class SupabaseMock {
  readonly profile: ProfileRow;
  readonly userMetadata: Record<string, unknown>;

  /** Fault injection points – set them from a test to simulate bad networks. */
  faults: {
    profilesGet?: Fault;
    profilesPatch?: Fault;
    authUserUpdate?: Fault;
    realtime?: 'refuse';
  } = {};

  /** Audit log of what the Flutter client actually put on the wire. */
  readonly patchBodies: Array<Record<string, unknown>> = [];
  readonly unexpectedRequests: string[] = [];
  /** Responses with status >= 500 that the emulator produced (should be 0). */
  readonly serverErrors: string[] = [];

  private sockets = new Set<WebSocketRoute>();
  private hungRoutes: Route[] = [];

  constructor(private readonly opts: MockOptions = {}) {
    const now = new Date().toISOString();
    const name = opts.name ?? 'Jane Customer';
    this.profile = {
      id: TEST_USER_ID,
      name,
      full_name: name,
      email: TEST_EMAIL,
      phone: opts.phone ?? '+27 82 555 0101',
      avatar_url: null,
      role: opts.role ?? 'customer',
      notifications_enabled: true,
      dark_mode_enabled: opts.darkModeEnabled ?? false,
      created_at: now,
      updated_at: now,
    };
    this.userMetadata = { name, full_name: name, role: this.profile.role };
  }

  // ---------------------------------------------------------------------------
  // Install
  // ---------------------------------------------------------------------------

  async install(page: Page): Promise<void> {
    // Skip onboarding: shared_preferences on web prefixes keys with "flutter."
    const session = this.opts.authenticated === false ? null : this.session();
    await page.addInitScript(
      ({ key, value }) => {
        // Only seed on the very first navigation of the test so that tests
        // that log out / reload observe the app's own persisted state.
        if (sessionStorage.getItem('__e2e_seeded')) return;
        sessionStorage.setItem('__e2e_seeded', '1');
        localStorage.setItem('flutter.is_first_time', 'false');
        if (value) localStorage.setItem(key, value);
      },
      { key: SESSION_STORAGE_KEY, value: session ? JSON.stringify(session) : null },
    );

    await page.route(`https://${SUPABASE_HOST}/**`, (route, request) =>
      this.handleHttp(route, request),
    );

    await page.routeWebSocket(
      (url) => url.host === SUPABASE_HOST && url.pathname.includes('/realtime/'),
      (ws) => this.handleRealtime(ws),
    );
  }

  /** Release any requests stuck in a `hang` fault (call in afterEach). */
  async releaseHungRequests(): Promise<void> {
    const pending = this.hungRoutes.splice(0);
    await Promise.all(pending.map((r) => r.abort('timedout').catch(() => {})));
  }

  // ---------------------------------------------------------------------------
  // GoTrue session
  // ---------------------------------------------------------------------------

  user() {
    const now = new Date().toISOString();
    return {
      id: TEST_USER_ID,
      aud: 'authenticated',
      role: 'authenticated',
      email: TEST_EMAIL,
      email_confirmed_at: now,
      app_metadata: { provider: 'email', providers: ['email'] },
      user_metadata: this.userMetadata,
      identities: [],
      created_at: now,
      updated_at: now,
    };
  }

  session() {
    const expiresAt = Math.floor(Date.now() / 1000) + 3600;
    return {
      access_token: fakeJwt(TEST_USER_ID, expiresAt),
      token_type: 'bearer',
      expires_in: 3600,
      expires_at: expiresAt,
      refresh_token: 'e2e-refresh-token',
      user: this.user(),
    };
  }

  // ---------------------------------------------------------------------------
  // HTTP dispatcher
  // ---------------------------------------------------------------------------

  private async applyFault(route: Route, fault: Fault | undefined): Promise<boolean> {
    if (!fault) return false;
    switch (fault.kind) {
      case 'abort':
        await route.abort(fault.errorCode ?? 'internetdisconnected');
        return true;
      case 'hang':
        this.hungRoutes.push(route);
        return true;
      case 'status':
        await this.json(route, fault.status, fault.body);
        return true;
      case 'delay':
        await new Promise((r) => setTimeout(r, fault.ms));
        return false; // continue with the normal (successful) response
    }
  }

  private async json(route: Route, status: number, body: unknown) {
    if (status >= 500) this.serverErrors.push(`${status} ${route.request().url()}`);
    await route.fulfill({
      status,
      contentType: 'application/json',
      headers: { 'access-control-allow-origin': '*' },
      body: JSON.stringify(body),
    });
  }

  private async handleHttp(route: Route, request: Request): Promise<void> {
    const url = new URL(request.url());
    const method = request.method();
    const path = url.pathname;

    if (method === 'OPTIONS') {
      await route.fulfill({
        status: 204,
        headers: {
          'access-control-allow-origin': '*',
          'access-control-allow-headers': '*',
          'access-control-allow-methods': 'GET,POST,PATCH,PUT,DELETE,OPTIONS',
        },
      });
      return;
    }

    // ---- GoTrue ------------------------------------------------------------
    if (path === '/auth/v1/token') {
      return this.json(route, 200, this.session());
    }
    if (path === '/auth/v1/logout') {
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    if (path === '/auth/v1/user' && method === 'GET') {
      return this.json(route, 200, this.user());
    }
    if (path === '/auth/v1/user' && method === 'PUT') {
      if (await this.applyFault(route, this.faults.authUserUpdate)) return;
      const body = (request.postDataJSON() ?? {}) as { data?: Record<string, unknown> };
      Object.assign(this.userMetadata, body.data ?? {});
      return this.json(route, 200, this.user());
    }

    // ---- PostgREST: profiles ----------------------------------------------
    if (path === '/rest/v1/profiles' && method === 'GET') {
      if (await this.applyFault(route, this.faults.profilesGet)) return;
      return this.json(route, 200, [this.profile]);
    }
    if (path === '/rest/v1/profiles' && method === 'PATCH') {
      const body = (request.postDataJSON() ?? {}) as Record<string, unknown>;
      this.patchBodies.push(body);
      if (await this.applyFault(route, this.faults.profilesPatch)) return;
      return this.applyProfilePatch(route, body);
    }
    if (path.startsWith('/rest/v1/') && method === 'GET') {
      return this.json(route, 200, []);
    }

    this.unexpectedRequests.push(`${method} ${path}`);
    return this.json(route, 404, { message: `E2E mock: unhandled ${method} ${path}` });
  }

  /** Emulates the BEFORE trigger + CHECK constraints from the migrations. */
  private async applyProfilePatch(route: Route, body: Record<string, unknown>) {
    const next = { ...this.profile };
    for (const [k, v] of Object.entries(body)) {
      if (k in next && k !== 'id' && k !== 'role' && k !== 'created_at') {
        (next as Record<string, unknown>)[k] = v;
      }
    }
    const trim = (s: unknown) => String(s ?? '').replace(/^[\s]+|[\s]+$/g, '');
    next.phone = trim(next.phone).slice(0, DB_LIMITS.phone);
    next.email = trim(next.email).slice(0, DB_LIMITS.email);

    for (const col of ['name', 'full_name'] as const) {
      const value = next[col];
      if (value != null && [...value].length > DB_LIMITS.name) {
        return this.json(route, 400, {
          code: '23514',
          details: 'Failing row contains (...).',
          hint: null,
          message: `new row for relation "profiles" violates check constraint "profiles_${col}_length_check"`,
        });
      }
    }

    next.updated_at = new Date().toISOString();
    Object.assign(this.profile, next);
    await this.json(route, 200, this.profile); // Accept: vnd.pgrst.object+json
    this.broadcastProfileUpdate();
  }

  // ---------------------------------------------------------------------------
  // Realtime (Phoenix channels over WebSocket)
  // ---------------------------------------------------------------------------

  private handleRealtime(ws: WebSocketRoute): void {
    if (this.faults.realtime === 'refuse') {
      void ws.close({ code: 1011, reason: 'E2E: realtime unavailable' });
      return;
    }
    this.sockets.add(ws);
    ws.onClose(() => this.sockets.delete(ws));
    ws.onMessage((raw) => {
      const text = typeof raw === 'string' ? raw : raw.toString('utf8');
      let parsed: unknown;
      try {
        parsed = JSON.parse(text);
      } catch {
        return;
      }
      // Support both Phoenix serializers: v1 (object) and v2 (array).
      const isArray = Array.isArray(parsed);
      const msg = isArray
        ? (() => {
            const [join_ref, ref, topic, event, payload] = parsed as unknown[];
            return { join_ref, ref, topic, event, payload } as PhoenixMsg;
          })()
        : (parsed as PhoenixMsg);

      let response: Record<string, unknown> = {};
      if (msg.event === 'phx_join') {
        // Echo postgres_changes bindings back with server ids; realtime_client
        // rejects the subscription if the bindings do not match exactly.
        const bindings =
          (msg.payload as { config?: { postgres_changes?: Array<Record<string, unknown>> } })
            ?.config?.postgres_changes ?? [];
        response = {
          postgres_changes: bindings.map((b, i) => ({ ...b, id: 1000 + i })),
        };
        (ws as WebSocketRoute & { __topics?: Map<string, unknown> }).__topics ??= new Map();
        (ws as WebSocketRoute & { __topics: Map<string, unknown> }).__topics.set(msg.topic, {
          joinRef: msg.join_ref ?? msg.ref,
          isArray,
        });
      }
      this.send(ws, isArray, {
        join_ref: msg.join_ref ?? null,
        ref: msg.ref ?? null,
        topic: msg.topic,
        event: 'phx_reply',
        payload: { status: 'ok', response },
      });
    });
  }

  private send(ws: WebSocketRoute, isArray: boolean, m: PhoenixMsg) {
    ws.send(
      JSON.stringify(isArray ? [m.join_ref, m.ref, m.topic, m.event, m.payload] : m),
    );
  }

  /** Push an UPDATE event so `.stream()` subscribers see the new row. */
  private broadcastProfileUpdate() {
    for (const ws of this.sockets) {
      const topics = (ws as WebSocketRoute & { __topics?: Map<string, { joinRef: unknown; isArray: boolean }> })
        .__topics;
      if (!topics) continue;
      for (const [topic, meta] of topics) {
        if (topic === 'phoenix') continue;
        this.send(ws, meta.isArray, {
          join_ref: meta.joinRef ?? null,
          ref: null,
          topic,
          event: 'postgres_changes',
          payload: {
            ids: [1000],
            data: {
              schema: 'public',
              table: 'profiles',
              commit_timestamp: new Date().toISOString(),
              eventType: 'UPDATE',
              type: 'UPDATE',
              new: this.profile,
              old: { id: this.profile.id },
              record: this.profile,
              old_record: { id: this.profile.id },
              columns: [],
              errors: null,
            },
          },
        });
      }
    }
  }
}

interface PhoenixMsg {
  join_ref?: unknown;
  ref?: unknown;
  topic: string;
  event: string;
  payload: unknown;
}
