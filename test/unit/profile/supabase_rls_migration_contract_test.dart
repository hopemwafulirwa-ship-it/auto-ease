import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Story 1.2 Supabase SQL Migration & pgTAP Contract (AC 3)', () {
    final migrationFile = File(
      'supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql',
    );
    final pgTapFile = File(
      'supabase/tests/database/01_profiles_rls_test.sql',
    );

    late String migrationSql;
    late String normalizedSql;
    late String pgTapSql;

    setUpAll(() {
      expect(
        migrationFile.existsSync(),
        isTrue,
        reason: 'Story 1.2 SQL migration must exist',
      );
      expect(
        pgTapFile.existsSync(),
        isTrue,
        reason: 'pgTAP RLS verification suite must exist',
      );
      migrationSql = migrationFile.readAsStringSync();
      normalizedSql = migrationSql.replaceAll(RegExp(r'\s+'), ' ');
      pgTapSql = pgTapFile.readAsStringSync();
    });

    test('enforces idempotent DDL and role CHECK constraint on table and alter',
        () {
      expect(
        normalizedSql,
        contains('CREATE TABLE IF NOT EXISTS public.profiles'),
      );
      expect(
        normalizedSql,
        contains('ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS'),
      );
      expect(
        normalizedSql,
        contains('ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;'),
      );

      final roleCheckMatches = RegExp(
        r"role\s+text\s+NOT\s+NULL\s+DEFAULT\s+'customer'\s+CHECK\s*\(role\s+IN\s*\('customer',\s*'mechanic'\)\)",
      ).allMatches(normalizedSql);
      expect(
        roleCheckMatches.length,
        greaterThanOrEqualTo(2),
        reason:
            'Both CREATE TABLE and ALTER TABLE ADD COLUMN IF NOT EXISTS role must enforce CHECK constraint',
      );

      for (final col in [
        'email',
        'name',
        'full_name',
        'phone',
        'avatar_url',
        'role',
        'notifications_enabled',
        'dark_mode_enabled',
        'created_at',
        'updated_at',
      ]) {
        expect(
          normalizedSql,
          contains('ADD COLUMN IF NOT EXISTS $col'),
          reason: 'Missing idempotent ADD COLUMN IF NOT EXISTS for $col',
        );
      }
      expect(
        normalizedSql,
        contains(
          "WHEN role IN ('customer', 'mechanic') THEN role ELSE 'customer'",
        ),
        reason:
            'Brownfield invalid roles must be normalized before adding declarative CHECK constraints',
      );
      expect(
        normalizedSql,
        contains(r"pg_catalog.pg_get_constraintdef(oid) ~* '\mrole\M'"),
        reason:
            'Constraint lookup must match role token cleanly instead of broad substring',
      );
      expect(
        normalizedSql,
        contains(
          'ADD CONSTRAINT profiles_role_check CHECK (role IN (\'customer\', \'mechanic\'))',
        ),
        reason:
            'Pre-existing tables must have profiles_role_check enforced via DO block',
      );
      for (final constraintName in [
        'profiles_name_length_check',
        'profiles_full_name_length_check',
        'profiles_email_length_check',
        'profiles_phone_length_check',
        'profiles_avatar_url_check',
      ]) {
        expect(
          normalizedSql,
          contains('ADD CONSTRAINT $constraintName CHECK'),
          reason: 'Missing declarative CHECK constraint $constraintName',
        );
      }
      expect(
        normalizedSql,
        contains("WHERE role IS NULL OR role NOT IN ('customer', 'mechanic')"),
        reason:
            'Brownfield normalization UPDATE must be WHERE-scoped so clean rows are not rewritten',
      );
      expect(
        normalizedSql,
        contains(
          'FROM auth.users u LEFT JOIN public.profiles p ON p.id = u.id WHERE p.id IS NULL ON CONFLICT (id) DO NOTHING',
        ),
        reason:
            'Pre-existing auth.users rows missing a profile must be backfilled idempotently',
      );
      expect(
        normalizedSql,
        contains(
          'CREATE INDEX IF NOT EXISTS idx_profiles_role ON public.profiles (role);',
        ),
        reason:
            'public.profiles(role) must be indexed for mechanic discovery queries on public_profiles',
      );
    });

    test('enforces canonical RLS policies for select, insert, and update', () {
      expect(
        normalizedSql,
        contains(
          'REVOKE ALL ON TABLE public.profiles FROM PUBLIC, anon, authenticated;',
        ),
      );
      expect(
        normalizedSql,
        contains('GRANT SELECT ON TABLE public.profiles TO authenticated;'),
      );
      expect(
        normalizedSql,
        isNot(contains('GRANT SELECT, INSERT')),
        reason:
            'authenticated clients must not have INSERT privilege on public.profiles',
      );
      expect(
        RegExp(
          r'GRANT UPDATE \(\s*name,\s*full_name,\s*phone,\s*avatar_url,\s*role,\s*notifications_enabled,\s*dark_mode_enabled,\s*updated_at\s*\) ON TABLE public\.profiles TO authenticated;',
        ).hasMatch(normalizedSql),
        isTrue,
        reason:
            'UPDATE privilege must be column-scoped and exclude id, email, and created_at',
      );
      expect(
        normalizedSql,
        contains('GRANT ALL ON TABLE public.profiles TO service_role;'),
      );

      expect(
        normalizedSql,
        contains(
          'DROP POLICY IF EXISTS "profiles_select_authenticated" ON public.profiles;',
        ),
      );
      expect(
        normalizedSql,
        contains(
          'DROP POLICY IF EXISTS "profiles_insert_own" ON public.profiles;',
        ),
      );
      expect(
        RegExp(
          r'DROP POLICY IF EXISTS "profiles_select_own" ON public\.profiles;\s*'
          r'CREATE POLICY "profiles_select_own" ON public\.profiles FOR SELECT TO authenticated USING \(auth\.uid\(\) = id\);',
        ).hasMatch(normalizedSql),
        isTrue,
        reason:
            'profiles_select_own must restrict public.profiles PII reads to auth.uid() = id',
      );

      expect(
        RegExp(
          r'DROP POLICY IF EXISTS "profiles_update_own" ON public\.profiles;\s*'
          r'CREATE POLICY "profiles_update_own" ON public\.profiles FOR UPDATE TO authenticated USING \(auth\.uid\(\) = id\) WITH CHECK \(auth\.uid\(\) = id\);',
        ).hasMatch(normalizedSql),
        isTrue,
        reason:
            'profiles_update_own must enforce auth.uid() = id in both USING and WITH CHECK',
      );

      expect(
        RegExp(
          r'CREATE OR REPLACE VIEW public\.public_profiles WITH \(security_barrier = true, security_invoker = false\) AS SELECT id, name, full_name, avatar_url, role FROM public\.profiles;',
        ).hasMatch(normalizedSql),
        isTrue,
        reason:
            'public.public_profiles must expose non-PII discovery columns with security_barrier',
      );
      expect(
        normalizedSql,
        contains(
          'REVOKE ALL ON TABLE public.public_profiles FROM PUBLIC, anon, authenticated;',
        ),
      );
      expect(
        normalizedSql,
        contains('GRANT SELECT ON TABLE public.public_profiles TO authenticated;'),
      );
    });

    test(
        'secures enforce_profile_invariants, handle_new_user, and sync_profile_to_auth_user with search_path and REVOKE',
        () {
      expect(
        RegExp(
          r"CREATE OR REPLACE FUNCTION public\.enforce_profile_invariants\(\)\s+RETURNS TRIGGER\s+LANGUAGE plpgsql\s+SET search_path = ''",
        ).hasMatch(normalizedSql),
        isTrue,
      );
      expect(
        normalizedSql,
        contains(
          'REVOKE ALL ON FUNCTION public.enforce_profile_invariants() FROM PUBLIC, anon, authenticated;',
        ),
      );
      expect(
        RegExp(
          r'DROP TRIGGER IF EXISTS on_profile_before_write_enforce_invariants ON public\.profiles;\s*'
          r'CREATE TRIGGER on_profile_before_write_enforce_invariants BEFORE INSERT OR UPDATE ON public\.profiles FOR EACH ROW EXECUTE FUNCTION public\.enforce_profile_invariants\(\);',
        ).hasMatch(normalizedSql),
        isTrue,
      );

      expect(
        RegExp(
          r"CREATE OR REPLACE FUNCTION public\.handle_new_user\(\)\s+RETURNS TRIGGER\s+LANGUAGE plpgsql\s+SECURITY DEFINER\s+SET search_path = ''",
        ).hasMatch(normalizedSql),
        isTrue,
      );
      expect(
        normalizedSql,
        contains(
          'REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;',
        ),
      );
      expect(
        RegExp(
          r'DROP TRIGGER IF EXISTS on_auth_user_created ON auth\.users;\s*'
          r'CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth\.users FOR EACH ROW EXECUTE FUNCTION public\.handle_new_user\(\);',
        ).hasMatch(normalizedSql),
        isTrue,
      );

      expect(
        RegExp(
          r"CREATE OR REPLACE FUNCTION public\.sync_profile_to_auth_user\(\)\s+RETURNS TRIGGER\s+LANGUAGE plpgsql\s+SECURITY DEFINER\s+SET search_path = ''",
        ).hasMatch(normalizedSql),
        isTrue,
      );
      expect(
        normalizedSql,
        contains(
          'REVOKE ALL ON FUNCTION public.sync_profile_to_auth_user() FROM PUBLIC, anon, authenticated;',
        ),
      );
      expect(
        RegExp(
          r'DROP TRIGGER IF EXISTS on_profile_updated_sync_auth ON public\.profiles;\s*'
          r'CREATE TRIGGER on_profile_updated_sync_auth AFTER UPDATE OF role, name, full_name, avatar_url ON public\.profiles',
        ).hasMatch(normalizedSql),
        isTrue,
      );
      expect(
        normalizedSql,
        contains(
          'WHEN NEW.full_name IS DISTINCT FROM OLD.full_name THEN NEW.full_name',
        ),
      );
      expect(
        normalizedSql,
        contains('WHEN NEW.name IS DISTINCT FROM OLD.name THEN NEW.name'),
      );
      expect(
        normalizedSql,
        contains("E' \\t\\n\\r\\f\\v'"),
        reason:
            'Normalization must strip all ASCII whitespace beyond spaces',
      );
      expect(
        normalizedSql,
        contains(r'^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$'),
        reason:
            'Avatar URL validation must require a valid host and reject embedded whitespace',
      );
      expect(
        normalizedSql,
        contains("pg_catalog.jsonb_typeof(raw_user_meta_data) = 'object'"),
        reason:
            'sync_profile_to_auth_user must guard against non-object raw_user_meta_data JSONB',
      );
      expect(
        normalizedSql,
        contains('AND raw_user_meta_data IS DISTINCT FROM'),
        reason:
            'sync_profile_to_auth_user must skip no-op updates to auth.users',
      );
      expect(
        RegExp(
          r'IF EXISTS \(\s*SELECT 1 FROM pg_catalog\.pg_publication WHERE pubname = '
          r"'supabase_realtime'"
          r'\s*\).*ALTER PUBLICATION supabase_realtime ADD TABLE public\.profiles;',
        ).hasMatch(normalizedSql),
        isTrue,
        reason:
            'public.profiles must be idempotently registered in supabase_realtime when present',
      );
      expect(
        RegExp(
          r"CREATE OR REPLACE FUNCTION public\.sync_auth_email_to_profile\(\)\s+RETURNS TRIGGER\s+LANGUAGE plpgsql\s+SECURITY DEFINER\s+SET search_path = ''",
        ).hasMatch(normalizedSql),
        isTrue,
      );
      expect(
        normalizedSql,
        contains(
          'REVOKE ALL ON FUNCTION public.sync_auth_email_to_profile() FROM PUBLIC, anon, authenticated;',
        ),
      );
      expect(
        RegExp(
          r'DROP TRIGGER IF EXISTS on_auth_user_email_updated ON auth\.users;\s*'
          r'CREATE TRIGGER on_auth_user_email_updated AFTER UPDATE OF email ON auth\.users FOR EACH ROW WHEN \(OLD\.email IS DISTINCT FROM NEW\.email\) EXECUTE FUNCTION public\.sync_auth_email_to_profile\(\);',
        ).hasMatch(normalizedSql),
        isTrue,
      );
    });

    test('pgTAP test suite covers triggers, 42501 RLS rejections, and anon lock',
        () {
      expect(pgTapSql, contains('SELECT plan(39);'));
      expect(pgTapSql, contains('SELECT * FROM finish();'));
      expect(pgTapSql, contains("'idx_profiles_role'"));
      expect(pgTapSql, contains("'on_auth_user_created'"));
      expect(pgTapSql, contains("'on_profile_updated_sync_auth'"));
      expect(pgTapSql, contains("'on_profile_before_write_enforce_invariants'"));
      expect(pgTapSql, contains("'on_auth_user_email_updated'"));
      expect(pgTapSql, contains("'profiles_select_own'"));
      expect(pgTapSql, contains("'public_profiles'"));
      expect(pgTapSql, contains("'supabase_realtime'"));
      expect(pgTapSql, contains("'profiles_avatar_url_check'"));
      expect(pgTapSql, contains("'profiles_update_own'"));
      expect(pgTapSql, contains("'42501'"));
      expect(pgTapSql, contains("'22023'"));
      expect(pgTapSql, contains('SET LOCAL ROLE authenticated;'));
      expect(pgTapSql, contains('SET LOCAL ROLE anon;'));
    });
  });
}
