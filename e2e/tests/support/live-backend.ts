/**
 * Optional contract tests against a REAL Supabase instance (local or staging).
 *
 * The browser tests run against an emulator, which can only prove what the
 * *client* sends and how it renders responses. Whether Postgres actually
 * rejects/sanitises bad payloads must be verified against the real schema.
 * These tests run only when the env vars below are set, e.g.:
 *
 *   E2E_LIVE_SUPABASE_URL=http://127.0.0.1:54321 \
 *   E2E_LIVE_SUPABASE_ANON_KEY=<anon key> \
 *   E2E_LIVE_USER_EMAIL=qa@example.com E2E_LIVE_USER_PASSWORD=... \
 *   npx playwright test
 *
 * NEVER point these at production: they mutate the test user's profile.
 */
import type { APIRequestContext } from '@playwright/test';

export const live = {
  url: process.env.E2E_LIVE_SUPABASE_URL ?? '',
  anonKey: process.env.E2E_LIVE_SUPABASE_ANON_KEY ?? '',
  email: process.env.E2E_LIVE_USER_EMAIL ?? '',
  password: process.env.E2E_LIVE_USER_PASSWORD ?? '',
};

export const liveBackendConfigured = Boolean(
  live.url && live.anonKey && live.email && live.password,
);

export interface LiveSession {
  accessToken: string;
  userId: string;
}

export async function signInLive(request: APIRequestContext): Promise<LiveSession> {
  const res = await request.post(`${live.url}/auth/v1/token?grant_type=password`, {
    headers: { apikey: live.anonKey, 'content-type': 'application/json' },
    data: { email: live.email, password: live.password },
  });
  if (!res.ok()) throw new Error(`Live sign-in failed: ${res.status()} ${await res.text()}`);
  const body = (await res.json()) as { access_token: string; user: { id: string } };
  return { accessToken: body.access_token, userId: body.user.id };
}

/** Same request shape the Flutter ProfileRepository.updateProfile() sends. */
export async function patchProfileLive(
  request: APIRequestContext,
  session: LiveSession,
  updates: Record<string, unknown>,
) {
  return request.patch(`${live.url}/rest/v1/profiles?id=eq.${session.userId}&select=*`, {
    headers: {
      apikey: live.anonKey,
      authorization: `Bearer ${session.accessToken}`,
      'content-type': 'application/json',
      accept: 'application/vnd.pgrst.object+json',
      prefer: 'return=representation',
    },
    data: updates,
  });
}
