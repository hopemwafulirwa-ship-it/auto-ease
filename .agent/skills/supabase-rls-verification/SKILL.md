---
name: supabase-rls-verification
description: >-
  Author brownfield-safe Supabase Postgres migrations, RLS policies, column-scoped grants,
  and hardened triggers, and verify them with pgTAP database tests and Dart SQL contract tests.
  Use when creating or modifying files under supabase/migrations/, supabase/tests/database/,
  or auth/profile RLS security contracts.
---

# Supabase Migration & RLS Verification Workflow

Follow this workflow whenever adding or modifying Supabase SQL migrations, Row Level Security (RLS) policies, triggers, or projections in AutoEase.

## 1. Authoring Idempotent Brownfield-Safe Migrations

Migrations in `supabase/migrations/` must safely re-run against both fresh databases and brownfield schemas with dirty data:

1. **Idempotent Schema DDL**:
   - Use `CREATE TABLE IF NOT EXISTS` followed by `ALTER TABLE ... ADD COLUMN IF NOT EXISTS` for every required column.
2. **Scoped Data Normalization Before Constraints**:
   - Normalize pre-existing rows inside a `DO $$ ... END; $$` block using full ASCII whitespace stripping (`pg_catalog.btrim(col, E' \t\n\r\f\v')`), bounded lengths (`pg_catalog.left(...)`), and strict URL validation (`^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$`).
   - Scope the `UPDATE` with `WHERE ... IS DISTINCT FROM ...` so clean rows are not rewritten.
   - Check `pg_catalog.pg_constraint` (matching column tokens such as `\mrole\M` where unnamed inline checks may exist) before running `ALTER TABLE ... ADD CONSTRAINT`.
   - Backfill missing rows (e.g., `auth.users` without `public.profiles`) with `LEFT JOIN ... WHERE p.id IS NULL ON CONFLICT (id) DO NOTHING`.
3. **Least-Privilege Grants & Canonical Policies**:
   - `ALTER TABLE ... ENABLE ROW LEVEL SECURITY;`
   - `REVOKE ALL ON TABLE ... FROM PUBLIC, anon, authenticated;`
   - Grant `SELECT` and **column-scoped** `UPDATE (col1, col2, ...)` to `authenticated` (excluding immutable/server-owned columns like `id`, `email`, `created_at`).
   - Drop legacy/superseded policy names with `DROP POLICY IF EXISTS` before creating canonical `*_select_own` / `*_update_own` policies (`USING (auth.uid() = id)` and `WITH CHECK (auth.uid() = id)`).
4. **Hardened Functions & Triggers**:
   - Declare `SET search_path = ''` on all trigger and `SECURITY DEFINER` functions and schema-qualify all references (`pg_catalog.*`, `public.*`, `auth.*`).
   - Guard JSONB merges with `pg_catalog.jsonb_typeof(...) = 'object'` and `IS DISTINCT FROM` to prevent null-concatenation bugs and infinite trigger loops.
   - Execute `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon, authenticated;`.
5. **Realtime Publication Guard**:
   - When client streams (`watchProfile`, etc.) subscribe to a table, check `pg_catalog.pg_publication` and `pg_catalog.pg_publication_tables` inside a `DO $$` block before running `ALTER PUBLICATION supabase_realtime ADD TABLE ...`.

## 2. Updating the pgTAP Database Test Suite

Update or add a pgTAP test file in [supabase/tests/database/](file:///home/monsta/mobile-apps/auto-ease/supabase/tests/database/01_profiles_rls_test.sql) wrapped in `BEGIN; SELECT plan(N); ... SELECT * FROM finish(); ROLLBACK;`:

- **Schema & Metadata Assertions**: Verify tables, exact column lists (`columns_are` on both base tables and public views), `relrowsecurity`, indexes (`has_index`), canonical `pg_policies` (including absence of legacy/insert policies), declarative `pg_constraint` rows, triggers (`has_trigger`), and `prosecdef` on `SECURITY DEFINER` functions.
- **Trigger & Sanitization Assertions**: Seed `auth.users` rows with both valid and hostile metadata (e.g., `"role":"admin"`, `"avatar_url":"javascript:alert(1)"`, non-object `'null'::jsonb`, whitespace-only names, overlong strings) and verify server-side sanitization and bidirectional sync.
- **Authenticated Role & JWT Claims Simulation**:
  ```sql
  SET LOCAL ROLE authenticated;
  SET LOCAL "request.jwt.claims" = '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}';
  ```
   Assert own-row isolation on private tables (`count(*) = 1`), cross-user visibility on non-PII views (`public_profiles`), 0-row cross-user `UPDATE`s, `throws_ok(..., '42501')` on direct `INSERT` or locked-column `UPDATE` (`email`, `created_at`), and `throws_ok(..., '22023')` on invalid URLs.
- **Anonymous Role Denial**:
  ```sql
  RESET ROLE;
  SET LOCAL ROLE anon;
  RESET "request.jwt.claims";
  ```
  Assert `throws_ok(..., '42501')` against both private tables and authenticated-only views.

## 3. Running Dual-Tier Verification

Always verify changes at both tiers:

1. **Tier 1 — Fast Dart SQL Contract & Unit Tests** (runs anywhere, no Docker required):
   - Update [supabase_rls_migration_contract_test.dart](file:///home/monsta/mobile-apps/auto-ease/test/unit/profile/supabase_rls_migration_contract_test.dart) (or add a matching contract test) to lock critical DDL, grants, policies, `search_path`, and pgTAP plan assertions.
   - Run:
     `flutter test test/unit/profile/supabase_rls_migration_contract_test.dart test/unit/auth/auth_repository_test.dart`
   - Or run the full Story 1.2 gate:
     `./scripts/verify_story_1_2.sh`
2. **Tier 2 — Live Postgres pgTAP Execution** (when Supabase CLI + Docker are available):
   - Start minimal local Supabase stack:
     `supabase start -x vector,logflare,imgproxy,studio`
   - Execute pgTAP suite:
     `supabase test db` (or `./scripts/verify_story_1_2.sh --with-supabase-db`)
   - Stop stack when finished:
     `supabase stop`
