-- Story 1.2: Idempotent public.profiles table schema, auth.users trigger, and strict RLS policies

CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text NOT NULL DEFAULT '',
  name text,
  full_name text,
  phone text NOT NULL DEFAULT '',
  avatar_url text,
  role text NOT NULL DEFAULT 'customer' CHECK (role IN ('customer', 'mechanic')),
  notifications_enabled boolean NOT NULL DEFAULT true,
  dark_mode_enabled boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS email text NOT NULL DEFAULT '';
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS name text;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS full_name text;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS phone text NOT NULL DEFAULT '';
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS avatar_url text;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS role text NOT NULL DEFAULT 'customer' CHECK (role IN ('customer', 'mechanic'));
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS notifications_enabled boolean NOT NULL DEFAULT true;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS dark_mode_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

DO $$
BEGIN
  UPDATE public.profiles
  SET
    role = CASE
      WHEN role IN ('customer', 'mechanic') THEN role
      ELSE 'customer'
    END,
    name = COALESCE(
      pg_catalog.left(NULLIF(pg_catalog.btrim(name, E' \t\n\r\f\v'), ''), 120),
      pg_catalog.left(NULLIF(pg_catalog.btrim(full_name, E' \t\n\r\f\v'), ''), 120)
    ),
    full_name = COALESCE(
      pg_catalog.left(NULLIF(pg_catalog.btrim(full_name, E' \t\n\r\f\v'), ''), 120),
      pg_catalog.left(NULLIF(pg_catalog.btrim(name, E' \t\n\r\f\v'), ''), 120)
    ),
    email = pg_catalog.left(pg_catalog.btrim(COALESCE(email, ''), E' \t\n\r\f\v'), 320),
    phone = pg_catalog.left(pg_catalog.btrim(COALESCE(phone, ''), E' \t\n\r\f\v'), 40),
    avatar_url = CASE
      WHEN avatar_url IS NULL THEN NULL
      WHEN NULLIF(pg_catalog.btrim(avatar_url, E' \t\n\r\f\v'), '') IS NULL THEN NULL
      WHEN pg_catalog.char_length(pg_catalog.btrim(avatar_url, E' \t\n\r\f\v')) > 2048 THEN NULL
      WHEN pg_catalog.btrim(avatar_url, E' \t\n\r\f\v') !~* '^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$' THEN NULL
      ELSE pg_catalog.btrim(avatar_url, E' \t\n\r\f\v')
    END
  WHERE role IS NULL
     OR role NOT IN ('customer', 'mechanic')
     OR name IS DISTINCT FROM COALESCE(
       pg_catalog.left(NULLIF(pg_catalog.btrim(name, E' \t\n\r\f\v'), ''), 120),
       pg_catalog.left(NULLIF(pg_catalog.btrim(full_name, E' \t\n\r\f\v'), ''), 120)
     )
     OR full_name IS DISTINCT FROM COALESCE(
       pg_catalog.left(NULLIF(pg_catalog.btrim(full_name, E' \t\n\r\f\v'), ''), 120),
       pg_catalog.left(NULLIF(pg_catalog.btrim(name, E' \t\n\r\f\v'), ''), 120)
     )
     OR email IS DISTINCT FROM pg_catalog.left(pg_catalog.btrim(COALESCE(email, ''), E' \t\n\r\f\v'), 320)
     OR phone IS DISTINCT FROM pg_catalog.left(pg_catalog.btrim(COALESCE(phone, ''), E' \t\n\r\f\v'), 40)
     OR avatar_url IS DISTINCT FROM CASE
       WHEN avatar_url IS NULL THEN NULL
       WHEN NULLIF(pg_catalog.btrim(avatar_url, E' \t\n\r\f\v'), '') IS NULL THEN NULL
       WHEN pg_catalog.char_length(pg_catalog.btrim(avatar_url, E' \t\n\r\f\v')) > 2048 THEN NULL
       WHEN pg_catalog.btrim(avatar_url, E' \t\n\r\f\v') !~* '^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$' THEN NULL
       ELSE pg_catalog.btrim(avatar_url, E' \t\n\r\f\v')
     END;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND contype = 'c'
      AND pg_catalog.pg_get_constraintdef(oid) ~* '\mrole\M'
      AND pg_catalog.pg_get_constraintdef(oid) LIKE '%customer%'
      AND pg_catalog.pg_get_constraintdef(oid) LIKE '%mechanic%'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_role_check
      CHECK (role IN ('customer', 'mechanic'));
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_name_length_check'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_name_length_check
      CHECK (name IS NULL OR pg_catalog.char_length(name) <= 120);
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_full_name_length_check'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_full_name_length_check
      CHECK (full_name IS NULL OR pg_catalog.char_length(full_name) <= 120);
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_email_length_check'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_email_length_check
      CHECK (pg_catalog.char_length(email) <= 320);
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_phone_length_check'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_phone_length_check
      CHECK (pg_catalog.char_length(phone) <= 40);
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_avatar_url_check'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_avatar_url_check
      CHECK (
        avatar_url IS NULL
        OR (
          pg_catalog.char_length(avatar_url) <= 2048
          AND avatar_url ~* '^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$'
        )
      );
  END IF;

  INSERT INTO public.profiles (id, email, name, full_name, role, avatar_url)
  SELECT
    u.id,
    pg_catalog.left(pg_catalog.btrim(COALESCE(u.email, ''), E' \t\n\r\f\v'), 320),
    pg_catalog.left(
      NULLIF(
        pg_catalog.btrim(
          COALESCE(
            u.raw_user_meta_data->>'full_name',
            u.raw_user_meta_data->>'name',
            ''
          ),
          E' \t\n\r\f\v'
        ),
        ''
      ),
      120
    ),
    pg_catalog.left(
      NULLIF(
        pg_catalog.btrim(
          COALESCE(
            u.raw_user_meta_data->>'full_name',
            u.raw_user_meta_data->>'name',
            ''
          ),
          E' \t\n\r\f\v'
        ),
        ''
      ),
      120
    ),
    CASE
      WHEN u.raw_user_meta_data->>'role' IN ('customer', 'mechanic')
        THEN u.raw_user_meta_data->>'role'
      ELSE 'customer'
    END,
    CASE
      WHEN NULLIF(pg_catalog.btrim(COALESCE(u.raw_user_meta_data->>'avatar_url', ''), E' \t\n\r\f\v'), '') IS NULL THEN NULL
      WHEN pg_catalog.char_length(pg_catalog.btrim(u.raw_user_meta_data->>'avatar_url', E' \t\n\r\f\v')) > 2048 THEN NULL
      WHEN pg_catalog.btrim(u.raw_user_meta_data->>'avatar_url', E' \t\n\r\f\v') !~* '^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$' THEN NULL
      ELSE pg_catalog.btrim(u.raw_user_meta_data->>'avatar_url', E' \t\n\r\f\v')
    END
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE p.id IS NULL
  ON CONFLICT (id) DO NOTHING;
END;
$$;

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

CREATE INDEX IF NOT EXISTS idx_profiles_role ON public.profiles (role);

REVOKE ALL ON TABLE public.profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.profiles TO authenticated;
GRANT UPDATE (
  name,
  full_name,
  phone,
  avatar_url,
  role,
  notifications_enabled,
  dark_mode_enabled,
  updated_at
) ON TABLE public.profiles TO authenticated;
GRANT ALL ON TABLE public.profiles TO service_role;

-- Remove legacy and superseded policy names if present
DROP POLICY IF EXISTS "Authenticated users can view profiles" ON public.profiles;
DROP POLICY IF EXISTS "Users can insert own profile" ON public.profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
DROP POLICY IF EXISTS "profiles_select_authenticated" ON public.profiles;
DROP POLICY IF EXISTS "profiles_insert_own" ON public.profiles;

-- Private account RLS: users may only read and update their own public.profiles row.
-- Row creation is exclusively server-owned via public.handle_new_user() on auth.users INSERT;
-- authenticated clients have no INSERT grant or policy on public.profiles.
DROP POLICY IF EXISTS "profiles_select_own" ON public.profiles;
CREATE POLICY "profiles_select_own"
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING (auth.uid() = id);

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

-- Non-PII public projection for mechanic discovery and chat participant lookups.
-- Uses security_barrier = true to prevent leaky-operator pushdown against underlying PII
-- and security_invoker = false so authenticated reads see public columns only while
-- public.profiles remains strictly isolated to auth.uid() = id.
-- Maintainer warning: do NOT flip security_invoker = true to silence Supabase Linter
-- 0010_security_definer_view — doing so enforces profiles_select_own (auth.uid() = id)
-- and silently breaks cross-user chat participant lookups and mechanic discovery.
CREATE OR REPLACE VIEW public.public_profiles
WITH (security_barrier = true, security_invoker = false) AS
SELECT
  id,
  name,
  full_name,
  avatar_url,
  role
FROM public.profiles;

REVOKE ALL ON TABLE public.public_profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.public_profiles TO authenticated;
GRANT ALL ON TABLE public.public_profiles TO service_role;

CREATE OR REPLACE FUNCTION public.enforce_profile_invariants()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.name IS NOT NULL THEN
    NEW.name := pg_catalog.left(
      NULLIF(pg_catalog.btrim(NEW.name, E' \t\n\r\f\v'), ''),
      120
    );
  END IF;

  IF NEW.full_name IS NOT NULL THEN
    NEW.full_name := pg_catalog.left(
      NULLIF(pg_catalog.btrim(NEW.full_name, E' \t\n\r\f\v'), ''),
      120
    );
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.name := COALESCE(NEW.name, NEW.full_name);
    NEW.full_name := COALESCE(NEW.full_name, NEW.name);
  ELSIF TG_OP = 'UPDATE' THEN
    IF NEW.full_name IS DISTINCT FROM OLD.full_name
       AND NEW.name IS NOT DISTINCT FROM OLD.name THEN
      NEW.name := NEW.full_name;
    ELSIF NEW.name IS DISTINCT FROM OLD.name
       AND NEW.full_name IS NOT DISTINCT FROM OLD.full_name THEN
      NEW.full_name := NEW.name;
    END IF;
  END IF;

  NEW.email := pg_catalog.left(
    pg_catalog.btrim(COALESCE(NEW.email, ''), E' \t\n\r\f\v'),
    320
  );
  NEW.phone := pg_catalog.left(
    pg_catalog.btrim(COALESCE(NEW.phone, ''), E' \t\n\r\f\v'),
    40
  );

  IF NEW.avatar_url IS NOT NULL THEN
    NEW.avatar_url := NULLIF(
      pg_catalog.btrim(NEW.avatar_url, E' \t\n\r\f\v'),
      ''
    );
    IF NEW.avatar_url IS NOT NULL THEN
      IF pg_catalog.char_length(NEW.avatar_url) > 2048
         OR NEW.avatar_url !~* '^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$' THEN
        RAISE EXCEPTION 'avatar_url must be a valid HTTP(S) URL of at most 2048 characters'
          USING ERRCODE = '22023';
      END IF;
    END IF;
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_at := pg_catalog.now();
    NEW.updated_at := pg_catalog.now();
  ELSIF TG_OP = 'UPDATE' THEN
    NEW.created_at := OLD.created_at;
    NEW.updated_at := pg_catalog.now();
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.enforce_profile_invariants() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_profile_before_write_enforce_invariants ON public.profiles;
CREATE TRIGGER on_profile_before_write_enforce_invariants
  BEFORE INSERT OR UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_profile_invariants();

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text;
  v_name text;
  v_avatar text;
BEGIN
  v_role := COALESCE(NEW.raw_user_meta_data->>'role', 'customer');
  IF v_role NOT IN ('customer', 'mechanic') THEN
    v_role := 'customer';
  END IF;

  v_name := pg_catalog.left(
    NULLIF(
      pg_catalog.btrim(
        COALESCE(
          NEW.raw_user_meta_data->>'full_name',
          NEW.raw_user_meta_data->>'name',
          ''
        ),
        E' \t\n\r\f\v'
      ),
      ''
    ),
    120
  );

  v_avatar := NULLIF(
    pg_catalog.btrim(
      COALESCE(NEW.raw_user_meta_data->>'avatar_url', ''),
      E' \t\n\r\f\v'
    ),
    ''
  );
  IF v_avatar IS NOT NULL AND (
    pg_catalog.char_length(v_avatar) > 2048
    OR v_avatar !~* '^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$'
  ) THEN
    v_avatar := NULL;
  END IF;

  INSERT INTO public.profiles (id, email, name, full_name, role, avatar_url)
  VALUES (
    NEW.id,
    COALESCE(NEW.email, ''),
    v_name,
    v_name,
    v_role,
    v_avatar
  )
  ON CONFLICT (id) DO UPDATE
  SET
    email = EXCLUDED.email,
    name = COALESCE(EXCLUDED.name, public.profiles.name),
    full_name = COALESCE(EXCLUDED.full_name, public.profiles.full_name),
    role = EXCLUDED.role,
    avatar_url = COALESCE(EXCLUDED.avatar_url, public.profiles.avatar_url),
    updated_at = pg_catalog.now();

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();

-- Atomically synchronize public.profiles mutations back to auth.users.raw_user_meta_data
-- Security boundary: auth.users.raw_user_meta_data is client-writable via GoTrue and is synced solely for client UI routing (customer/mechanic). Never trust raw_user_meta_data->>'role' for privileged roles (e.g., admin) or sensitive RLS authorization; migrate privileged claims to raw_app_meta_data or a server-managed table.
CREATE OR REPLACE FUNCTION public.sync_profile_to_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_name text;
  v_patch jsonb;
BEGIN
  v_name := CASE
    WHEN NEW.full_name IS DISTINCT FROM OLD.full_name THEN NEW.full_name
    WHEN NEW.name IS DISTINCT FROM OLD.name THEN NEW.name
    ELSE COALESCE(NEW.full_name, NEW.name)
  END;

  v_patch := pg_catalog.jsonb_build_object(
    'role', NEW.role,
    'name', v_name,
    'full_name', v_name,
    'avatar_url', NEW.avatar_url
  );

  UPDATE auth.users
  SET raw_user_meta_data = (
    CASE
      WHEN pg_catalog.jsonb_typeof(raw_user_meta_data) = 'object' THEN raw_user_meta_data
      ELSE '{}'::jsonb
    END
  ) || v_patch
  WHERE id = NEW.id
    AND raw_user_meta_data IS DISTINCT FROM (
      (
        CASE
          WHEN pg_catalog.jsonb_typeof(raw_user_meta_data) = 'object' THEN raw_user_meta_data
          ELSE '{}'::jsonb
        END
      ) || v_patch
    );

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_profile_to_auth_user() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_profile_updated_sync_auth ON public.profiles;
CREATE TRIGGER on_profile_updated_sync_auth
  AFTER UPDATE OF role, name, full_name, avatar_url ON public.profiles
  FOR EACH ROW
  WHEN (
    OLD.role IS DISTINCT FROM NEW.role OR
    OLD.name IS DISTINCT FROM NEW.name OR
    OLD.full_name IS DISTINCT FROM NEW.full_name OR
    OLD.avatar_url IS DISTINCT FROM NEW.avatar_url
  )
  EXECUTE FUNCTION public.sync_profile_to_auth_user();

-- Synchronize verified auth.users.email changes down to public.profiles.email
CREATE OR REPLACE FUNCTION public.sync_auth_email_to_profile()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  UPDATE public.profiles
  SET
    email = COALESCE(NEW.email, ''),
    updated_at = pg_catalog.now()
  WHERE id = NEW.id
    AND email IS DISTINCT FROM COALESCE(NEW.email, '');

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_auth_email_to_profile() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_auth_user_email_updated ON auth.users;
CREATE TRIGGER on_auth_user_email_updated
  AFTER UPDATE OF email ON auth.users
  FOR EACH ROW
  WHEN (OLD.email IS DISTINCT FROM NEW.email)
  EXECUTE FUNCTION public.sync_auth_email_to_profile();

-- Ensure public.profiles participates in Supabase Realtime for ProfileRepository.watchProfile
DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_publication
    WHERE pubname = 'supabase_realtime'
  ) AND NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'profiles'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.profiles;
  END IF;
END;
$$;
