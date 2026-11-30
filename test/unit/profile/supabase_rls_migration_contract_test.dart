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
    });

    test('enforces canonical RLS policies for select, insert, and update', () {
      expect(
        normalizedSql,
        contains('REVOKE ALL ON TABLE public.profiles FROM PUBLIC, anon;'),
      );
      expect(
        normalizedSql,
        contains(
          'GRANT SELECT, INSERT, UPDATE ON TABLE public.profiles TO authenticated;',
        ),
      );
      expect(
        normalizedSql,
        contains('GRANT ALL ON TABLE public.profiles TO service_role;'),
      );

      expect(
        RegExp(
          r'DROP POLICY IF EXISTS "profiles_select_authenticated" ON public\.profiles;\s*'
          r'CREATE POLICY "profiles_select_authenticated" ON public\.profiles FOR SELECT TO authenticated USING \(true\);',
        ).hasMatch(normalizedSql),
        isTrue,
        reason:
            'profiles_select_authenticated must allow authenticated discovery & chat participant reads',
      );

      expect(
        RegExp(
          r'DROP POLICY IF EXISTS "profiles_insert_own" ON public\.profiles;\s*'
          r'CREATE POLICY "profiles_insert_own" ON public\.profiles FOR INSERT TO authenticated WITH CHECK \(auth\.uid\(\) = id\);',
        ).hasMatch(normalizedSql),
        isTrue,
        reason:
            'profiles_insert_own must enforce auth.uid() = id in WITH CHECK',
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
    });

    test(
        'secures handle_new_user and sync_profile_to_auth_user with SECURITY DEFINER, search_path, and REVOKE',
        () {
      expect(
        RegExp(
          r'CREATE OR REPLACE FUNCTION public\.handle_new_user\(\)\s+RETURNS TRIGGER\s+LANGUAGE plpgsql\s+SECURITY DEFINER\s+SET search_path = public',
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
          r'CREATE OR REPLACE FUNCTION public\.sync_profile_to_auth_user\(\)\s+RETURNS TRIGGER\s+LANGUAGE plpgsql\s+SECURITY DEFINER\s+SET search_path = public',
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
    });

    test('pgTAP test suite covers triggers, 42501 RLS rejections, and anon lock',
        () {
      expect(pgTapSql, contains('SELECT plan(20);'));
      expect(pgTapSql, contains('SELECT * FROM finish();'));
      expect(pgTapSql, contains("'on_auth_user_created'"));
      expect(pgTapSql, contains("'on_profile_updated_sync_auth'"));
      expect(pgTapSql, contains("'profiles_select_authenticated'"));
      expect(pgTapSql, contains("'profiles_insert_own'"));
      expect(pgTapSql, contains("'profiles_update_own'"));
      expect(pgTapSql, contains("'42501'"));
      expect(pgTapSql, contains('SET LOCAL ROLE authenticated;'));
      expect(pgTapSql, contains('SET LOCAL ROLE anon;'));
    });
  });
}
