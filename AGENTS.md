---
description: Architectural and security guardrails for AutoEase (Supabase Auth, Postgres RLS, PII isolation, and privilege boundaries).
---

# AutoEase Agent Guardrails

## Supabase Auth & Profile Lifecycle

- **Server-Owned Profile Creation**: Never `INSERT` or `upsert` into `public.profiles` from Flutter/Dart client code. Row creation is owned exclusively by `public.handle_new_user()` (`AFTER INSERT ON auth.users`), and `authenticated` / `anon` clients intentionally have **no** `INSERT` grant or policy on `public.profiles`.
- **Sign-Up Metadata & Anti-Enumeration**: Pass initial `name`, `full_name`, and `role` via `auth.signUp(..., data: ...)` so `handle_new_user()` seeds `public.profiles` atomically even when email confirmation leaves `response.session == null`. Detect Supabase duplicate-email anti-enumeration responses via `response.session == null` combined with an empty `user.identities` list (`identities != null && identities.isEmpty`).
- **Untrusted `raw_user_meta_data` Boundary**: `auth.users.raw_user_meta_data` is client-writable via GoTrue and is synced (`customer` / `mechanic`) strictly for client UI routing. Never trust `raw_user_meta_data->>'role'` for privileged roles (e.g., `admin`) or sensitive RLS authorization—use `raw_app_meta_data` or a server-managed table instead.

## PII Isolation & Cross-User Queries

- **Own-Row Only on `public.profiles`**: `public.profiles` contains PII (`email`, `phone`, preferences) and must remain locked to `auth.uid() = id` (`profiles_select_own`, `profiles_update_own`). Never broaden `SELECT` on `public.profiles` to all authenticated users, and do not write cross-user PostgREST foreign-key embeds against `profiles` (e.g., `participant:profiles!participant_id(*)`).
- **Use `public.public_profiles` for Cross-User Reads**: Query `public.public_profiles` (`id, name, full_name, avatar_url, role`) for mechanic discovery, chat participant lookups, and any profile read where the target `id` may belong to another user.
- **Preserve View Security Options**: Keep `WITH (security_barrier = true, security_invoker = false)` on `public.public_profiles` (with `REVOKE ALL` from `PUBLIC, anon` and `GRANT SELECT` only to `authenticated` and `service_role`). **Never** flip `security_invoker = true` to silence Supabase Linter `0010_security_definer_view`—doing so enforces `profiles_select_own` (`auth.uid() = id`) and silently breaks cross-user chat and discovery queries.

## Postgres Least-Privilege & Function Hardening

- **Explicit Revoke-Then-Grant**: On every table and view, explicitly `REVOKE ALL ... FROM PUBLIC, anon, authenticated` before granting minimal privileges.
- **Column-Scoped `UPDATE` Grants**: On `public.profiles` (and similar user-editable tables), grant `UPDATE` only on mutable columns—excluding `id`, `email`, and `created_at` so tampering fails with `SQLSTATE 42501`. Verified email changes must flow exclusively from `auth.users` via server-side triggers.
- **Hardened Trigger & `SECURITY DEFINER` Functions**: Every trigger and `SECURITY DEFINER` function must set `SET search_path = ''`, schema-qualify built-ins/objects (`pg_catalog.*`, `public.*`, `auth.*`), guard JSONB operations against non-object values (`pg_catalog.jsonb_typeof(...) = 'object'`), skip no-op writes (`IS DISTINCT FROM`), and end with `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon, authenticated;`.
- **Dual-Tier RLS Verification**: Whenever modifying `supabase/migrations/` or profile/auth security contracts, update and run both the pgTAP suite (`supabase/tests/database/`) and the Dart SQL migration contract tests (`test/unit/profile/supabase_rls_migration_contract_test.dart`).
