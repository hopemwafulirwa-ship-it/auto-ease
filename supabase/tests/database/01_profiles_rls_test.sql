BEGIN;

SELECT plan(39);

-- 1-3: Table, columns, and RLS enablement
SELECT has_table('public', 'profiles', 'public.profiles table exists');

SELECT columns_are(
  'public',
  'profiles',
  ARRAY[
    'id',
    'email',
    'name',
    'full_name',
    'phone',
    'avatar_url',
    'role',
    'notifications_enabled',
    'dark_mode_enabled',
    'created_at',
    'updated_at'
  ],
  'public.profiles has all Story 1.2 columns'
);

SELECT ok(
  (
    SELECT c.relrowsecurity
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'profiles'
  ),
  'RLS is enabled on public.profiles'
);

SELECT has_index(
  'public',
  'profiles',
  'idx_profiles_role',
  'idx_profiles_role index exists on public.profiles(role)'
);

-- 4: Canonical RLS policies, declarative CHECK constraints, and public_profiles view
SELECT ok(
  EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'profiles'
      AND policyname = 'profiles_select_own' AND cmd = 'SELECT'
  )
  AND EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'profiles'
      AND policyname = 'profiles_update_own' AND cmd = 'UPDATE'
  )
  AND NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'profiles'
      AND policyname IN ('profiles_select_authenticated', 'profiles_insert_own')
  ),
  'Canonical own-row RLS policies exist on public.profiles without legacy/insert policies'
);

SELECT ok(
  (
    SELECT count(*) = 5
    FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname IN (
        'profiles_name_length_check',
        'profiles_full_name_length_check',
        'profiles_email_length_check',
        'profiles_phone_length_check',
        'profiles_avatar_url_check'
      )
  ),
  'Declarative CHECK constraints exist on public.profiles'
);

SELECT has_view('public', 'public_profiles', 'public.public_profiles view exists');

SELECT columns_are(
  'public',
  'public_profiles',
  ARRAY[
    'id',
    'name',
    'full_name',
    'avatar_url',
    'role'
  ],
  'public.public_profiles exposes only non-PII discovery/chat columns'
);

SELECT ok(
  NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_publication
    WHERE pubname = 'supabase_realtime'
  )
  OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'profiles'
  ),
  'public.profiles is registered in supabase_realtime publication when present'
);

-- 5-8: Triggers and SECURITY DEFINER functions
SELECT has_trigger(
  'auth',
  'users',
  'on_auth_user_created',
  'on_auth_user_created trigger exists on auth.users'
);

SELECT has_trigger(
  'public',
  'profiles',
  'on_profile_updated_sync_auth',
  'on_profile_updated_sync_auth trigger exists on public.profiles'
);

SELECT has_trigger(
  'public',
  'profiles',
  'on_profile_before_write_enforce_invariants',
  'on_profile_before_write_enforce_invariants trigger exists on public.profiles'
);

SELECT has_trigger(
  'auth',
  'users',
  'on_auth_user_email_updated',
  'on_auth_user_email_updated trigger exists on auth.users'
);

SELECT ok(
  (
    SELECT p.prosecdef
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'handle_new_user'
  ),
  'public.handle_new_user() is SECURITY DEFINER'
);

SELECT ok(
  (
    SELECT p.prosecdef
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'sync_profile_to_auth_user'
  ),
  'public.sync_profile_to_auth_user() is SECURITY DEFINER'
);

SELECT ok(
  (
    SELECT p.prosecdef
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'sync_auth_email_to_profile'
  ),
  'public.sync_auth_email_to_profile() is SECURITY DEFINER'
);

-- Seed two auth.users rows to exercise handle_new_user()
INSERT INTO auth.users (
  instance_id,
  id,
  aud,
  role,
  email,
  encrypted_password,
  raw_app_meta_data,
  raw_user_meta_data,
  created_at,
  updated_at
)
VALUES
  (
    '00000000-0000-0000-0000-000000000000',
    '11111111-1111-1111-1111-111111111111',
    'authenticated',
    'authenticated',
    'alice.rls@test.com',
    'encrypted_pw_placeholder',
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{"full_name":"Alice Customer","role":"customer","avatar_url":"https://example.com/alice.png"}'::jsonb,
    now(),
    now()
  ),
  (
    '00000000-0000-0000-0000-000000000000',
    '22222222-2222-2222-2222-222222222222',
    'authenticated',
    'authenticated',
    'bob.rls@test.com',
    'encrypted_pw_placeholder',
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{"full_name":"Bob User","role":"admin","avatar_url":"javascript:alert(1)"}'::jsonb,
    now(),
    now()
  );

-- 9-13: Verify handle_new_user() seeding and input sanitization
SELECT is(
  (
    SELECT COALESCE(name, '') || '|' || COALESCE(full_name, '')
    FROM public.profiles
    WHERE id = '11111111-1111-1111-1111-111111111111'
  ),
  'Alice Customer|Alice Customer',
  'handle_new_user() seeds name and full_name from raw_user_meta_data'
);

SELECT is(
  (SELECT role FROM public.profiles WHERE id = '11111111-1111-1111-1111-111111111111'),
  'customer',
  'handle_new_user() seeds role from raw_user_meta_data'
);

SELECT is(
  (SELECT avatar_url FROM public.profiles WHERE id = '11111111-1111-1111-1111-111111111111'),
  'https://example.com/alice.png',
  'handle_new_user() preserves valid HTTP(S) avatar_url'
);

SELECT is(
  (SELECT role FROM public.profiles WHERE id = '22222222-2222-2222-2222-222222222222'),
  'customer',
  'handle_new_user() sanitizes invalid role to customer'
);

SELECT is(
  (SELECT avatar_url FROM public.profiles WHERE id = '22222222-2222-2222-2222-222222222222'),
  NULL::text,
  'handle_new_user() rejects non-HTTP(S) avatar_url'
);

-- 14-15: Verify sync_profile_to_auth_user() updates auth.users metadata
UPDATE public.profiles
SET role = 'mechanic',
    full_name = 'Alice Master Tech'
WHERE id = '11111111-1111-1111-1111-111111111111';

SELECT is(
  (
    SELECT raw_user_meta_data->>'role'
    FROM auth.users
    WHERE id = '11111111-1111-1111-1111-111111111111'
  ),
  'mechanic',
  'sync_profile_to_auth_user() syncs updated role back to auth.users'
);

SELECT is(
  (
    SELECT COALESCE(raw_user_meta_data->>'full_name', '') || '|' || COALESCE(raw_user_meta_data->>'name', '')
    FROM auth.users
    WHERE id = '11111111-1111-1111-1111-111111111111'
  ),
  'Alice Master Tech|Alice Master Tech',
  'sync_profile_to_auth_user() syncs full_name and name back to auth.users'
);

-- Verify verified auth.users.email change syncs to public.profiles.email and non-object JSONB metadata is safe
UPDATE auth.users
SET email = 'alice.verified@test.com'
WHERE id = '11111111-1111-1111-1111-111111111111';

SELECT is(
  (SELECT email FROM public.profiles WHERE id = '11111111-1111-1111-1111-111111111111'),
  'alice.verified@test.com',
  'sync_auth_email_to_profile() syncs verified auth.users.email update to public.profiles'
);

UPDATE auth.users
SET raw_user_meta_data = 'null'::jsonb
WHERE id = '22222222-2222-2222-2222-222222222222';

UPDATE public.profiles
SET role = 'mechanic'
WHERE id = '22222222-2222-2222-2222-222222222222';

SELECT is(
  (
    SELECT pg_catalog.jsonb_typeof(raw_user_meta_data) || '|' || COALESCE(raw_user_meta_data->>'role', '')
    FROM auth.users
    WHERE id = '22222222-2222-2222-2222-222222222222'
  ),
  'object|mechanic',
  'sync_profile_to_auth_user() guards against non-object raw_user_meta_data JSONB'
);

-- 16-19: Enforce RLS policies as authenticated User A
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claims" = '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}';

SELECT is(
  (
    SELECT count(*)::int
    FROM public.profiles
    WHERE id IN (
      '11111111-1111-1111-1111-111111111111',
      '22222222-2222-2222-2222-222222222222'
    )
  ),
  1,
  'profiles_select_own isolates public.profiles PII to own row only'
);

SELECT is(
  (
    SELECT count(*)::int
    FROM public.public_profiles
    WHERE id IN (
      '11111111-1111-1111-1111-111111111111',
      '22222222-2222-2222-2222-222222222222'
    )
  ),
  2,
  'public.public_profiles allows authenticated discovery/chat reads across users without PII'
);

WITH upd AS (
  UPDATE public.profiles
  SET phone = '+1 555-0100'
  WHERE id = '11111111-1111-1111-1111-111111111111'
  RETURNING phone
)
SELECT is(
  (SELECT phone FROM upd),
  '+1 555-0100',
  'profiles_update_own allows authenticated user to update own profile'
);

WITH upd AS (
  UPDATE public.profiles
  SET phone = 'hacked'
  WHERE id = '22222222-2222-2222-2222-222222222222'
  RETURNING id
)
SELECT is(
  (SELECT count(*)::int FROM upd),
  0,
  'profiles_update_own blocks cross-user mutation (0 rows affected)'
);

SELECT throws_ok(
  $$INSERT INTO public.profiles (id, email) VALUES ('22222222-2222-2222-2222-222222222222', 'hack@test.com')$$,
  '42501',
  NULL,
  'profiles_insert_own rejects cross-user insert with SQLSTATE 42501'
);

-- 21-25: Column-level UPDATE privileges, invariant trigger, and DO NOTHING upsert
SELECT throws_ok(
  $$UPDATE public.profiles SET email = 'spoof@evil.com' WHERE id = '11111111-1111-1111-1111-111111111111'$$,
  '42501',
  NULL,
  'authenticated user cannot update locked email column (SQLSTATE 42501)'
);

SELECT throws_ok(
  $$UPDATE public.profiles SET created_at = '2020-01-01T00:00:00Z'::timestamptz WHERE id = '11111111-1111-1111-1111-111111111111'$$,
  '42501',
  NULL,
  'authenticated user cannot update immutable created_at column (SQLSTATE 42501)'
);

SELECT throws_ok(
  $$UPDATE public.profiles SET avatar_url = 'javascript:alert(1)' WHERE id = '11111111-1111-1111-1111-111111111111'$$,
  '22023',
  NULL,
  'enforce_profile_invariants rejects non-HTTP(S) avatar_url with SQLSTATE 22023'
);

SELECT throws_ok(
  $$UPDATE public.profiles SET avatar_url = 'https://' WHERE id = '11111111-1111-1111-1111-111111111111'$$,
  '22023',
  NULL,
  'enforce_profile_invariants rejects hostless HTTP(S) avatar_url with SQLSTATE 22023'
);

UPDATE public.profiles
SET name = repeat('a', 200)
WHERE id = '11111111-1111-1111-1111-111111111111';

SELECT is(
  (
    SELECT char_length(p.name)::int || '|' || char_length(u.raw_user_meta_data->>'name')::int
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE p.id = '11111111-1111-1111-1111-111111111111'
  ),
  '120|120',
  'enforce_profile_invariants truncates name to 120 chars and syncs bounded value to auth.users'
);

UPDATE public.profiles
SET name = E' \t\n '
WHERE id = '11111111-1111-1111-1111-111111111111';

SELECT ok(
  (
    SELECT name IS NULL AND full_name IS NULL
    FROM public.profiles
    WHERE id = '11111111-1111-1111-1111-111111111111'
  ),
  'enforce_profile_invariants strips ASCII whitespace and mirrors name/full_name to NULL'
);

SELECT throws_ok(
  $$INSERT INTO public.profiles (id, email) VALUES ('11111111-1111-1111-1111-111111111111', 'self@test.com')$$,
  '42501',
  NULL,
  'authenticated user cannot directly INSERT into public.profiles (server-owned creation)'
);

-- Enforce RLS denial for anon role
RESET ROLE;
SET LOCAL ROLE anon;
RESET "request.jwt.claims";

SELECT throws_ok(
  $$SELECT id FROM public.profiles$$,
  '42501',
  NULL,
  'anon role is denied SELECT access to public.profiles with SQLSTATE 42501'
);

SELECT throws_ok(
  $$SELECT id FROM public.public_profiles$$,
  '42501',
  NULL,
  'anon role is denied SELECT access to public.public_profiles with SQLSTATE 42501'
);

SELECT * FROM finish();
ROLLBACK;
