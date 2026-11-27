---
status: done
baseline_commit: d5d7a3ed15fbcfa7ea2630d6c132d94aeeb54b4d
context:
  - _bmad-output/project-context.md
---

# Story 1.2: User Profile Editing & Role-Based Supabase RLS Security Policy

Status: done

<!-- Note: Validation is optional. Run validate-create-story for quality check before dev-story. -->

## Story

As an authenticated user,
I want to view and edit my profile details and switch/add service provider roles if needed,
so that my profile remains up to date while enforcing strict data isolation so only authorized users can access my personal data.

## Acceptance Criteria

1. **Profile Viewing & Editing (`ProfileScreen` & `EditProfileScreen`):**
   - **Given** an authenticated user on `ProfileScreen` or `EditProfileScreen`,
   - **When** they update their full name, phone number, or avatar URL/photo and tap "Save Changes",
   - **Then** `EditProfileScreen` awaits completion of the update via `profileControllerProvider` (showing a loading indicator on the button while in-flight), persists the updated values to the Supabase `public.profiles` table (synchronizing `auth.users` metadata for `name`/`full_name` and `avatar_url`), pops back to `ProfileScreen` with a confirmation `SnackBar`, and reactively displays the updated details.
   - **And** if the update fails (e.g., network drop or RLS `PostgrestException`), `EditProfileScreen` remains open, does **not** display a false success message, and surfaces the error via `AsyncValueUI.showAlertDialogOnError(context)`.

2. **Multi-Role Switching & Cross-Role Route Isolation:**
   - **Given** an authenticated user viewing their profile or role selection control (`Customer` vs `Mechanic`),
   - **When** they switch their active role between `AppUserRole.customer` and `AppUserRole.mechanic`,
   - **Then** both `public.profiles.role` AND `supabase.auth.updateUser(UserAttributes(data: {'role': newRole.name}))` are updated so `UserProfile.role` and `AppUser.fromSupabaseUser` stay synchronized.
   - **And** `goRouterProvider` automatically redirects the user to the corresponding role home (`/mechanic/home` for `AppUserRole.mechanic`, `/home` for `AppUserRole.customer`) and prevents `AppUserRole.customer` users from accessing `/mechanic/*` routes (redirecting unauthorized cross-role navigation back to `/home`).

3. **Supabase Row-Level Security (RLS) & Auth Trigger Policy:**
   - **Given** the Supabase Postgres schema in `supabase/migrations/`,
   - **When** accounts are created or `public.profiles` is queried or mutated,
   - **Then** an idempotent SQL migration enforces:
     - `public.handle_new_user()` (`AFTER INSERT ON auth.users`, `SECURITY DEFINER SET search_path = public`) automatically upserts the initial `public.profiles` record so sign-ups with `response.session == null` (email confirmation enabled) never fail RLS.
     - `ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;` is active.
     - `INSERT` and `UPDATE` policies on `public.profiles` strictly enforce `auth.uid() = id` in both `USING` and `WITH CHECK` clauses, rejecting cross-user mutations with PostgREST error code `42501`.
     - `SELECT` policy on `public.profiles` permits authenticated users to read their own profile (`auth.uid() = id`) and permits authenticated profile lookups required for mechanic discovery and chat participant joins (`ChatRepository.fetchChatRoom`).

4. **Profile Settings Reactivity (Dark Mode & Notifications) & Clean Logout:**
   - **Given** an authenticated user on `ProfileScreen`,
   - **When** they toggle Dark Mode or Notifications, or confirm Logout in the confirmation dialog,
   - **Then** `dark_mode_enabled` and `notifications_enabled` persist to `public.profiles`, `AutoEaseApp` (`lib/main.dart`) reactively binds `MaterialApp.router(themeMode: ...)` to the user's `darkModeEnabled` state (instead of hardcoded `ThemeMode.system`), and Logout awaits `profileControllerProvider.notifier.logout()` and lets `goRouterProvider`'s `refreshListenable` redirect to `/login` without manual `context.go('/login')` calls.

## Tasks / Subtasks

- [x] Task 1: Supabase SQL Migration for `profiles` Table, Auth Trigger & RLS Policies (AC: 1, 2, 3)
  - [x] Create `supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql` using idempotent SQL (`CREATE TABLE IF NOT EXISTS public.profiles`, `ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY`, `DROP POLICY IF EXISTS ...; CREATE POLICY ...`).
  - [x] Define `public.profiles` columns: `id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE`, `email text NOT NULL DEFAULT ''`, `name text`, `full_name text`, `phone text NOT NULL DEFAULT ''`, `avatar_url text`, `role text NOT NULL DEFAULT 'customer' CHECK (role IN ('customer', 'mechanic'))`, `notifications_enabled boolean NOT NULL DEFAULT true`, `dark_mode_enabled boolean NOT NULL DEFAULT false`, `created_at timestamptz NOT NULL DEFAULT now()`, `updated_at timestamptz NOT NULL DEFAULT now()`.
  - [x] Create `public.handle_new_user()` trigger function with `SECURITY DEFINER SET search_path = public` and attach `AFTER INSERT ON auth.users` trigger to seed `public.profiles` from `NEW.raw_user_meta_data`.
  - [x] Define RLS policies: `profiles_select_authenticated` (`FOR SELECT TO authenticated USING (true)` to support own-profile reads, mechanic discovery, and `ChatRepository.fetchChatRoom` participant joins), `profiles_insert_own` (`FOR INSERT TO authenticated WITH CHECK (auth.uid() = id)`), and `profiles_update_own` (`FOR UPDATE TO authenticated USING (auth.uid() = id) WITH CHECK (auth.uid() = id)`).

- [x] Task 2: Extend `UserProfile` Domain Model with Role & Value Equality (AC: 1, 2)
  - [x] Update `lib/src/features/profile/domain/user_profile.dart` to import `AppUserRole` from `package:auto_ease/src/features/auth/domain/app_user.dart` and add `final AppUserRole role` (defaulting to `AppUserRole.customer`).
  - [x] Update `copyWith`, `fromJson` (deserialize `role` via `AppUserRole.values.firstWhere((e) => e.name == json['role'], orElse: () => AppUserRole.customer)`), and `toJson` (include `'name': name`, `'full_name': name`, and `'role': role.name`).
  - [x] Implement `operator ==`, `hashCode` (`Object.hash(...)`), and `toString()` on `UserProfile`.

- [x] Task 3: Extract `ProfileRepository` & Synchronize Auth Role Metadata (AC: 1, 2, 3)
  - [x] Create `lib/src/features/profile/data/profile_repository.dart` (with `part 'profile_repository.g.dart';` and `@Riverpod(keepAlive: true) ProfileRepository profileRepository(Ref ref)`), moving all direct `supabase.from('profiles')` calls out of `ProfileController` to comply with the strict Repository Boundary rule.
  - [x] Implement `Stream<UserProfile> watchProfile(AppUser user)` using `.from('profiles').stream(primaryKey: ['id']).eq('id', user.uid)`.
  - [x] Implement `Future<UserProfile> updateProfile({required String uid, String? name, String? email, String? phone, String? avatarUrl, bool? notificationsEnabled, bool? darkModeEnabled, AppUserRole? role})` chaining `.update(updates).eq('id', uid).select().single()` so 0-row RLS rejections surface as errors.
  - [x] Update `lib/src/features/auth/data/auth_repository.dart`:
    - Chain `.distinct()` on `authStateChanges()` to prevent background JWT `tokenRefreshed` events from tearing down Realtime streams or firing redundant router redirects.
    - Add `Future<void> updateUserMetadata({String? name, AppUserRole? role, String? avatarUrl})` calling `_supabase.auth.updateUser(UserAttributes(data: ...))` so `AppUser.fromSupabaseUser` stays in sync when profile name, avatar, or role is updated.

- [x] Task 4: Refactor `ProfileController` for Auth Reactivity, Role Switching & Error Propagation (AC: 1, 2, 4)
  - [x] Update `lib/src/features/profile/application/profile_controller.dart` to watch `authStateChangesProvider` with cold-start fallback (`authAsync.valueOrNull ?? (authAsync.isLoading ? ref.read(authRepositoryProvider).currentUser : null)`) and delegate data streaming/mutations to `profileRepositoryProvider` and `authRepositoryProvider`.
  - [x] Ensure `updateProfile`, `toggleNotifications`, `toggleDarkMode`, `updateRole(AppUserRole role)`, and `logout()` properly update `state` (`AsyncValue.guard` / optimistic or stream-backed state) and propagate errors when RLS or network failures occur.
  - [x] Run `dart run build_runner build --delete-conflicting-outputs` to regenerate `profile_repository.g.dart` and `profile_controller.g.dart`.

- [x] Task 5: Upgrade `ProfileScreen`, `EditProfileScreen`, `MechanicHomeScreen`, `RoleSelectionScreen`, `app_router.dart`, and `main.dart` (AC: 1, 2, 4)
  - [x] In `lib/src/features/profile/presentation/edit_profile_screen.dart`:
    - Make `_saveProfile()` `async`, await `updateProfile(...)`, guard `BuildContext` with `if (!mounted) return;`, show error via `AsyncValueUI` without popping on failure, and only `context.pop()` + show success `SnackBar` when no error occurred.
    - Render current avatar (`profile.avatarUrl`) in the header `CircleAvatar` and make the camera button interactive (allowing the user to enter/update their avatar URL).
    - Sync text controllers when `profileControllerProvider` finishes initial load.
  - [x] In `lib/src/features/profile/presentation/profile_screen.dart`:
    - Add a Role Switcher card/tile showing current role (`Customer` vs `Mechanic / Service Provider`) and allowing role switching via `profileControllerProvider.notifier.updateRole(...)`.
    - Fix `_showLogoutDialog` to `await ref.read(profileControllerProvider.notifier).logout()` and remove manual `context.go('/login')`.
    - Replace all 10 deprecated `.withOpacity(...)` calls with `.withValues(alpha: ...)`.
  - [x] In `lib/src/features/mechanic/presentation/mechanic_home_screen.dart` and `lib/src/features/auth/presentation/role_selection_screen.dart`:
    - Replace deprecated `.withOpacity(...)` in `MechanicHomeScreen` and add an AppBar profile/switch-to-customer action so Mechanics can navigate to `/profile/edit` or switch back to `Customer` role.
    - Connect `RoleSelectionScreen` cards to persist role changes when an authenticated user selects a role.
  - [x] In `lib/src/routing/app_router.dart`:
    - Register `ref.onDispose` to dispose both `GoRouterRefreshStream` and `GoRouter`.
    - Enforce cross-role route isolation in `redirect`: redirect non-mechanics away from `/mechanic/*` to `/home`, and redirect mechanics from `/home` to `/mechanic/home` (while allowing shared routes like `/profile/edit`).
  - [x] In `lib/main.dart`:
    - Watch `profileControllerProvider` in `AutoEaseApp` and bind `themeMode` to `profile.darkModeEnabled ? ThemeMode.dark : ThemeMode.light` (defaulting to `ThemeMode.system` when unauthenticated).

- [x] Task 6: Three-Tier Tests — Unit, Widget, and BDD Feature (AC: 1, 2, 3, 4)
  - [x] Create shared `FakeAuthRepository` and `FakeProfileRepository` in `test/helpers/` (with RLS `PostgrestException(code: '42501')` simulation when `uid != currentUser?.uid`) and remove duplicated inline fakes where applicable.
  - [x] Update `test/unit/models/user_profile_model_test.dart` to test `role` serialization/deserialization, `copyWith(role: ...)`, and value equality (`==` / `hashCode`).
  - [x] Rewrite `test/unit/profile/profile_controller_test.dart` and add `test/unit/profile/profile_repository_test.dart` to test stream emission, `updateProfile`, `updateRole` (verifying both `profiles.role` and auth metadata sync), `toggleNotifications`, `toggleDarkMode`, `logout`, and RLS `42501` unauthorized update rejection.
  - [x] Add `test/widget/profile_screen_test.dart` (covering `ProfileScreen` & `EditProfileScreen` form validation, async save awaiting, error `SnackBar` on failure without popping, role switch, and dark mode toggle).
  - [x] Add `test/features/profile/profile_editing.feature` (1–2 Gherkin scenarios verifying end-to-end profile editing and role switching redirect via `bdd_widget_test`).

### Review Findings

- [x] [Review][Patch] `RoleSelectionScreen` routing contract for `/role-selection`: exempt `/role-selection` from logged-in `isAuthRoute` auto-redirect, rely on router redirect after authenticated `updateRole`, and route unauthenticated taps to `/register` [lib/src/routing/app_router.dart:86,105-109]
- [x] [Review][Patch] `ProfileController._guardMutation` silently drops concurrent mutations (including `logout()`) and lacks a build/sign-out generation guard, while `ProfileScreen` leaves controls enabled during loading [lib/src/features/profile/application/profile_controller.dart:49-62]
- [x] [Review][Patch] Clearing an existing avatar URL in `EditProfileScreen` sets `_avatarUrl = null`, reverting UI preview, skipping DB/Auth updates with a false success `SnackBar`, and preventing `null` `avatarUrl` rollback [lib/src/features/profile/presentation/edit_profile_screen.dart:94-152]
- [x] [Review][Patch] `ProfileController.updateProfile` rollback on `updateUserMetadata` failure omits `phone` and `email` and does not guard against uninitialized placeholder profile state [lib/src/features/profile/application/profile_controller.dart:96-107]
- [x] [Review][Patch] `AsyncValueUI.showAlertDialogOnError` `previous` error-deduplication parameter is omitted across all `ref.listen` call sites and lacks duplicate-suppression test coverage [lib/src/common/utils/async_value_ui.dart:6-16]
- [x] [Review][Patch] `MechanicHomeScreen` watches non-notifying `authRepositoryProvider.currentUser` instead of `profileControllerProvider`, leaving welcome name stale after `Edit Profile` and `Switch to Customer` unguarded while loading [lib/src/features/mechanic/presentation/mechanic_home_screen.dart:26]
- [x] [Review][Patch] `EditProfileScreen._showAvatarUrlDialog` disposes `urlController` immediately after `showDialog` resolves while dialog exit animation is still active [lib/src/features/profile/presentation/edit_profile_screen.dart:45-92]
- [x] [Review][Patch] `RoleSelectionScreen._selectRole` lacks an in-flight loading guard against concurrent role card taps [lib/src/features/auth/presentation/role_selection_screen.dart:20-28]
- [x] [Review][Patch] `GoRouter` `effectiveRole` precedence (`public.profiles.role` overriding conflicting `currentUser.role`) and profile-stream refresh lack unmasked router test coverage [lib/src/routing/app_router.dart:57-67]
- [x] [Review][Patch] `AsyncValueUI.showAlertDialogOnError` non-current `ModalRoute` suppression lacks widget test verification when routes or dialogs cover a listener [lib/src/common/utils/async_value_ui.dart:17-20]
- [x] [Review][Patch] `HomeScreen` avatar omits empty-string `avatarUrl` check adopted by `ProfileScreen` and `EditProfileScreen`, passing `NetworkImage('')` when `avatarUrl` is empty [lib/src/features/home/presentation/home_screen.dart:33-38]
- [x] [Review][Patch] `ProfileScreen` logout confirmation dialog flow and failed `signOut` error `SnackBar` lack widget test verification [lib/src/features/profile/presentation/profile_screen.dart:468-489]
- [x] [Review][Patch] `goRouterProvider` `profileControllerProvider.select` listener selects only `profile.role` instead of `(profile.id, profile.role)`, skipping router refresh on cross-user switch with matching DB role [lib/src/routing/app_router.dart:57-67]
- [x] [Review][Patch] `sync_profile_to_auth_user()` uses `COALESCE(NEW.full_name, NEW.name)`, overwriting `auth.users` metadata with stale `full_name` if an SQL update modifies only `profiles.name` [supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql:135]
- [x] [Review][Patch] `AuthRepository.updateUserMetadata` converts `AuthException` to raw `Exception` without preserving stack traces and overwrites `_requireClient()` network error message [lib/src/features/auth/data/auth_repository.dart:196-203]
- [x] [Review][Patch] `AutoEaseApp` logged-out `ThemeMode.system` fallback (`profile.id.isEmpty`) lacks widget test verification [lib/main.dart:22-25]
- [x] [Review][Patch] `ProfileScreen` contains IDE diff-merge duplicate callbacks/arguments and reverted `ListView` layout breaking compilation [lib/src/features/profile/presentation/profile_screen.dart:16-21,90-99,283-378]
- [x] [Review][Patch] `AuthRepository.signUpWithEmailAndPassword` unconditionally runs `profiles.upsert` when `response.session == null` (`42501` RLS failure masked by session-blind fake in `auth_repository_test.dart`) and `fetchUserProfile` (`profiles_select_authenticated`) lacks unit tests [lib/src/features/auth/data/auth_repository.dart:93-104]
- [x] [Review][Patch] Shadow `GoRouter` instances in `profile_screen_test.dart` bypass `goRouterProvider` guards and leave `Mechanic -> Customer` redirect (`/mechanic/home` -> `/home`) untested [test/widget/profile_screen_test.dart:503-659]
- [x] [Review][Patch] `EditProfileScreen` standalone root mount (`canPop() == false`) and unmocked `NetworkImage` leave route pop on save, non-pop on RLS failure, and `lastUpdatedAvatarUrl` unverified [test/widget/profile_screen_test.dart:83-204]
- [x] [Review][Patch] `AuthRepository.updateUserMetadata` network-error test tautologically passes `kNetworkErrorMessage` instead of real network errors (`AuthRetryableFetchException`/`SocketException`) and omits non-network generic `Exception` fallback [test/unit/auth/auth_repository_test.dart:442-469]
- [x] [Review][Patch] `ProfileRepository.updateProfile` tests and `_FakePostgrestUpdateFilterBuilder` omit partial-update key exclusion, `updated_at`, `email`, and non-`PGRST116` `PostgrestException` rethrow checks [test/unit/profile/profile_repository_test.dart:69-99,194-268,336-349]
- [x] [Review][Patch] `ProfileController` unit tests omit gated overlap serialization (`updateGate`), non-null `avatarUrl` clear rollback, metadata-skip on phone/email-only updates, `logout()` `signOut` error retention, queued abort on `logout()`, and User A -> User B switch [test/unit/profile/profile_controller_test.dart:234-294]
- [x] [Review][Patch] `FakeAuthRepository.updateUserMetadata` diverges from `AuthRepository` `AuthException`/session contract and coalesces `lastUpdated*` fields without call counting [test/helpers/fake_auth_repository.dart:17-20,85-107]
- [x] [Review][Patch] `FakeProfileRepository.updateProfile` bypasses `42501` RLS check when `authRepository` is signed out (`currentUser == null` and `authorizedUid == null`) [test/helpers/fake_profile_repository.dart:87-94]
- [x] [Review][Patch] Missing widget and router tests for `ProfileScreen` `'Notifications'` toggle, Logout confirmation redirect to `/login` via `goRouterProvider` (plus Cancel/loading/error states), and `/profile/edit` route protection [test/widget/profile_screen_test.dart:279-407]
- [x] [Review][Patch] Missing `EditProfileScreen` widget tests for `_AvatarUrlDialog` invalid-URL/Cancel validation, whitespace-only field validation, and in-flight `updateGate` button loading/disabled guards [test/widget/profile_screen_test.dart:52-81,120-155]
- [x] [Review][Patch] `user_profile_model_test.dart` omits unit tests for `copyWith(clearAvatarUrl: true)` and `fromJson` null/missing field defaults (`role: null`, `full_name` precedence over `name`, optional fields) [test/unit/models/user_profile_model_test.dart:59-125]
- [x] [Review][Patch] BDD `Then` steps omit verifying the AC 1 `'Profile updated successfully'` confirmation `SnackBar` after popping to `ProfileScreen` and `/mechanic/home` route state on role switch [test/features/profile/step/i_should_return_to_the_profile_screen_showing_and.dart:8-10]
- [x] [Review][Patch] `iSwitchMyActiveRoleTo` uses unscoped `find.text(roleLabel)`, matching both `'Active Role'` subtitle and `SegmentedButton` segment when `roleLabel == 'Customer'` [test/features/profile/step/i_switch_my_active_role_to.dart:7-10]

#### Rejected
- **Rejected (`false`)** — Asymmetric cross-role route protection & `SplashScreen` role check (`lib/src/routing/app_router.dart:111-120`, `splash_screen.dart:68-74`): `goRouter.redirect` intercepts `SplashScreen` navigation with `effectiveRole`, `EditProfileScreen` has no role-switch control, and AC 2 / Task 5 explicitly scopes isolation to `/mechanic/*` for non-mechanics and `/home` -> `/mechanic/home` for mechanics.
- **Rejected (`false`)** — Binary `darkModeEnabled` overrides system dark mode on startup (`lib/main.dart:21-25`): `AutoEaseApp` implements AC 4 and Task 5 verbatim (`profile.darkModeEnabled ? ThemeMode.dark : ThemeMode.light`, defaulting to `ThemeMode.system` when unauthenticated); changing to tri-state requires editing the spec under review.
- **Rejected (`false`)** — No test files in reviewed diff (`test/`): `{diff_file}` was explicitly narrowed to Group 1 (`supabase/` and `lib/`); `d5d7a3e..HEAD` contains 16 test files queued in Group 2.
- **Rejected (`false`)** — Commit claims role-based strict RLS while `SELECT` uses `USING (true)` and `UPDATE` allows self-switching roles (`supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql:37-56`): authenticated `SELECT USING (true)` (for mechanic discovery and chat participant joins) and self-service `customer`/`mechanic` role switching (`auth.uid() = id`) are the exact behaviors mandated by AC 2 and AC 3.
- **Rejected (`low`)** — `ProfileRepository.updateProfile` uses `.update()` instead of `.upsert()` and maps `PGRST116` to `42501` (`lib/src/features/profile/data/profile_repository.dart:57-75`, `blind-hunter`): Task 3 explicitly mandates `.update(updates).eq('id', uid).select().single()`, and `public.profiles` rows are seeded on user creation by `on_auth_user_created` and `AuthRepository.signUpWithEmailAndPassword`.
- **Rejected (`low`)** — Missing `public.profiles` row causes `PGRST116` -> `42501` on `updateProfile` (`lib/src/features/profile/data/profile_repository.dart:57-71`, `edge-case-hunter`): unlikely in everyday use because `on_auth_user_created` (`20261108000000`) and `signUpWithEmailAndPassword` seed `public.profiles`, and switching to `.upsert()` contradicts Spec Task 3.
- **Rejected (`low`)** — Broad `SELECT` RLS policy, `ALTER TABLE ADD COLUMN IF NOT EXISTS role CHECK`, and missing DB length/`updated_at` triggers (`supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql:20,33-54`): `profiles_select_authenticated USING (true)` is mandated by Spec Task 1, `role`'s `CHECK` constraint already exists in `20261108000000`, `ProfileRepository` writes `updated_at`, and extra DB constraints add unrequested schema guards.
- **Rejected (`low`)** — Unhandled `NetworkImage` load errors, `http://` URLs, and `ProfileScreen` error retry button (`edit_profile_screen.dart:68,204-215`, `profile_screen.dart:50-82,144-160`, `blind-hunter`): rendering a fallback icon on async 404/decode failures requires adding stateful error-tracking widgets across stateless screens for a cosmetic edge case, `http://` supports local dev storage, and `ProfileScreen`'s error view is pre-existing.
- **Rejected (`low`)** — `CircleAvatar` lacks `onBackgroundImageError` fallback icon on HTTP 404 (`lib/src/features/profile/presentation/edit_profile_screen.dart:201-216`, `edge-case-hunter`): cosmetic in release builds and requires adding extra stateful image-error tracking across avatar widgets.
- **Rejected (`low`)** — `EditProfileScreen` back button does nothing when `!context.canPop()` on direct deep-link entry (`lib/src/features/profile/presentation/edit_profile_screen.dart:173-177`): `/profile/edit` is only entered via `context.push('/profile/edit')` in mobile navigation, and adding router-existence fallback branches guards an unlikely path.
- **Rejected (`false`)** — Missing BDD `.feature` scenarios in `test/features/profile/profile_editing.feature` for Mechanic-to-Customer, avatar URL, Dark Mode/Notifications, validation/RLS errors, and logout (`blind-hunter`): `project-context.md:90-91` and Story 1.2 Task 6 (`1-2-...md:97`) explicitly cap BDD `.feature` files at 1–2 multi-screen Gherkin scenarios per story and forbid duplicating single-screen validation/error permutations in `.feature` files.
- **Rejected (`false`)** — Orphaned `lib/src/features/profile/data/mock_user_profile.dart` after `profile_controller_test.dart` switched to `kTestUserProfile` (`edge-case-hunter`): Story 1.2 Dev Notes (`1-2-...md:146`) explicitly instructs preserving `kMockUserProfile` (`lib/src/features/profile/data/mock_user_profile.dart`) as a valid `const` constructor rather than deleting it in this story.

## Dev Notes

### Developer Context & Guardrails

- **Strict Repository Boundary (`project-context.md`):**
  - Never call `supabase.from('profiles')` directly inside `ProfileController` (`lib/src/features/profile/application/profile_controller.dart`). All PostgREST `.from('profiles')` queries, `.stream(primaryKey: ['id'])` subscriptions, and `.update(...).eq('id', uid).select().single()` mutations MUST live inside `lib/src/features/profile/data/profile_repository.dart`.
- **Dual Role Source-of-Truth Synchronization:**
  - `AppUser.fromSupabaseUser` (`lib/src/features/auth/domain/app_user.dart:21-32`) reads `role` from `user.userMetadata?['role']` and `name` from `user.userMetadata?['name'] ?? user.userMetadata?['full_name']`.
  - `goRouterProvider` (`lib/src/routing/app_router.dart:57-79`) reads `authRepository.currentUser.role` to decide `/home` vs `/mechanic/home`.
  - Therefore, switching roles or updating the user's name MUST update **both** `public.profiles` AND `supabase.auth.updateUser(UserAttributes(data: {'role': ..., 'name': ..., 'full_name': ...}))`, and emit the updated `AppUser` through `authRepository.authStateChanges()` so `GoRouterRefreshStream` immediately re-evaluates routes.

### Audit of Existing Files Being Modified (`UPDATE` Analysis)

1. **`lib/src/features/profile/domain/user_profile.dart`:**
   - *Current state:* Immutable class with `id`, `name`, `email`, `phone`, `avatarUrl`, `notificationsEnabled`, `darkModeEnabled`. `fromJson` reads `(json['full_name'] ?? json['name'])`. `toJson` writes `'full_name'` only. No `role` field, no `==`/`hashCode`.
   - *Changes required:* Add `final AppUserRole role;` (default `AppUserRole.customer`), include `'name': name`, `'full_name': name`, and `'role': role.name` in `toJson()`, parse `role` in `fromJson`, and implement `operator ==` and `hashCode` via `Object.hash`.
   - *Must preserve:* Default values for `notificationsEnabled = true`, `darkModeEnabled = false`, and `role = AppUserRole.customer` so `kTestUserProfile` (`test/helpers/test_data.dart`) and `kMockUserProfile` (`lib/src/features/profile/data/mock_user_profile.dart`) remain valid `const` constructors.

2. **`lib/src/features/profile/application/profile_controller.dart`:**
   - *Current state:* `@riverpod class ProfileController extends _$ProfileController` returning `Stream<UserProfile> build()`. Directly watches `supabaseClientProvider` and `authRepositoryProvider.currentUser` (non-reactive to `authStateChangesProvider`), and executes unguarded `.from('profiles').update(...)` calls.
   - *Changes required:* Watch `authStateChangesProvider` (with cold-start fallback to `ref.read(authRepositoryProvider).currentUser` while `authAsync.isLoading`), delegate stream and mutations to `ProfileRepository`, add `Future<void> updateRole(AppUserRole role)`, and update `state` via `AsyncValue.guard` / optimistic `AsyncData` so `EditProfileScreen` and unit tests can `await` mutations and inspect `ref.read(profileControllerProvider).hasError`.
   - *Must preserve:* Method names `updateProfile`, `toggleNotifications`, `toggleDarkMode`, `logout` expected by `ProfileScreen`, `EditProfileScreen`, and `test/unit/profile/profile_controller_test.dart`.

3. **`lib/src/features/profile/presentation/edit_profile_screen.dart`:**
   - *Current state:* `_saveProfile()` (lines 35–46) fires `updateProfile(...)` without `await`, immediately pops, and shows `'Profile updated successfully'`. Avatar widget (lines 80–115) is a static `Icons.person` with a non-clickable camera icon.
   - *Changes required:* Make `_saveProfile()` `async` with `_isSaving` state, `await` the controller call, check `if (!mounted) return;`, check for error state (surfacing via `showAlertDialogOnError(context)` and aborting `context.pop()` on error), and support editing `avatarUrl` (e.g., via an avatar URL field or dialog triggered by tapping the avatar/camera icon).
   - *Must preserve:* Form validation messages (`'Please enter your name'`, `'Please enter your phone number'`), `GlassCard` layout, and `TextEditingController` disposal in `dispose()`.

4. **`lib/src/features/profile/presentation/profile_screen.dart`:**
   - *Current state:* Renders avatar, name, email, phone, Notifications & Dark Mode switches, About section, and Logout button. Contains 10 deprecated `.withOpacity(...)` calls. `_showLogoutDialog` (lines 353–375) does not `await` `logout()` and calls `context.go('/login')` manually.
   - *Changes required:* Add Role / Account Type section allowing switch between `Customer` and `Mechanic`, make logout `async` (`await ref.read(profileControllerProvider.notifier).logout();` without manual `context.go('/login')`), and replace all `.withOpacity(...)` with `.withValues(alpha: ...)`.
   - *Must preserve:* Existing Personal Information, Settings, About, and Logout sections and error/loading states.

5. **`lib/src/routing/app_router.dart` & `lib/main.dart`:**
   - *Current state:* `goRouterProvider` creates `GoRouterRefreshStream` without `ref.onDispose`, only checks role when `isAuthRoute` is true (allowing a logged-in `customer` to navigate to `/mechanic/home` or stay on `/home` after switching to `mechanic`), and `AutoEaseApp` hardcodes `themeMode: ThemeMode.system`.
   - *Changes required:* Add `ref.onDispose` in `goRouterProvider`, enforce cross-role redirects (`/mechanic/*` <-> `/home`), and bind `themeMode` in `AutoEaseApp` (`lib/main.dart`) to `profileControllerProvider`'s `darkModeEnabled`.

6. **`test/unit/profile/profile_controller_test.dart`:**
   - *Current state:* Written for an older synchronous mock `ProfileController` without provider overrides—currently fails at runtime when `ProfileController` accesses `supabaseClientProvider`.
   - *Changes required:* Update tests to `async` using `createContainer(overrides: [...])` with `FakeProfileRepository` and `FakeAuthRepository`, attaching a listener (`container.listen(profileControllerProvider, (_, __) {})`) and awaiting `container.read(profileControllerProvider.future)` per `project-context.md`.

### Previous Story & Git Intelligence (Story 1.1 Learnings)

- **Dual-Key `name` / `full_name` Compatibility Bridge:** Story 1.1 established in `AuthRepository.signUpWithEmailAndPassword` (`lib/src/features/auth/data/auth_repository.dart:48-65`) and `AppUser.fromJson` (`lib/src/features/auth/domain/app_user.dart:34-51`) that `profiles` and `auth.users` metadata store both `'name'` and `'full_name'`. `UserProfile.toJson()` and `ProfileRepository.updateProfile()` must write both `'name'` and `'full_name'` when updating a user's name so `AppUser` and `UserProfile` never diverge.
- **BDD & Analyzer Coverage:** Commit `67524d4` configured `analysis_options.yaml` to exclude `test/features/**/*.dart` from static analysis while running them in `flutter test`. When adding `test/features/profile/profile_editing.feature`, generate step stubs via `dart run build_runner build --delete-conflicting-outputs` and verify compilation with `flutter test`.
- **Broken Existing `profile_controller_test.dart`:** During the earlier Supabase migration, `ProfileController` was converted to `StreamNotifier<UserProfile>` without updating `test/unit/profile/profile_controller_test.dart` (which still assumes synchronous `kMockUserProfile` state and lacks provider overrides). Task 6 repairs and expands this test suite.

### Library, Framework & Testing Specifics

- **Riverpod 2.6.x (`flutter_riverpod` / `riverpod_generator`):**
  - Use `Ref ref` in functional providers (`@Riverpod(keepAlive: true) ProfileRepository profileRepository(Ref ref)`).
  - Never declare `state` or `ref` fields manually inside `ProfileController extends _$ProfileController`.
  - In unit tests for `autoDispose` `StreamNotifier`s (`profileControllerProvider`), always attach a listener (`final sub = container.listen(profileControllerProvider, (_, __) {}); addTearDown(sub.close);`) and `await container.read(profileControllerProvider.future)` before reading `.requireValue` or calling mutation methods.
- **Supabase v2 (`supabase_flutter` 2.17.2):**
  - `.stream(primaryKey: ['id'])` requires `primaryKey` and supports at most one `.eq('id', user.uid)` filter.
  - Chain `.select().single()` on `profiles` `.update(...)` calls so 0-row RLS rejections throw a `PostgrestException` instead of silently succeeding.
- **Flutter 3.27+ Color API:**
  - Always use `.withValues(alpha: ...)` instead of deprecated `.withOpacity(...)`.

### Project Structure Notes

- **New Files to Create:**
  - `supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql`
  - `lib/src/features/profile/data/profile_repository.dart` (+ `profile_repository.g.dart`)
  - `test/unit/profile/profile_repository_test.dart`
  - `test/widget/profile_screen_test.dart`
  - `test/features/profile/profile_editing.feature` (+ generated `profile_editing_test.dart` and `step/*.dart`)
- **Existing Files to Update:**
  - `lib/src/features/profile/domain/user_profile.dart`
  - `lib/src/features/profile/application/profile_controller.dart` (+ `profile_controller.g.dart`)
  - `lib/src/features/profile/presentation/profile_screen.dart`
  - `lib/src/features/profile/presentation/edit_profile_screen.dart`
  - `lib/src/features/auth/data/auth_repository.dart`
  - `lib/src/features/auth/presentation/role_selection_screen.dart`
  - `lib/src/features/mechanic/presentation/mechanic_home_screen.dart`
  - `lib/src/routing/app_router.dart`
  - `lib/main.dart`
  - `test/unit/models/user_profile_model_test.dart`
  - `test/unit/profile/profile_controller_test.dart`

### References

- [Source: `_bmad-output/planning-artifacts/epics.md` — Epic 1, Story 1.2: User Profile Editing & Role-Based Supabase RLS Security Policy]
- [Source: `_bmad-output/project-context.md` — Critical Implementation Rules & Brownfield Prototype Traps]
- [Source: `_bmad-output/implementation-artifacts/1-1-user-onboarding-multi-role-registration-supabase-auth-integration.md` — Story 1.1 Learnings]
- [Source: `docs/lessons_learned.md` — Riverpod Codegen & Deprecated API Guidelines]

## Review Triage Log

| # | Reviewer | Location | Claim | Verdict | Route | Evidence |
|---|---|---|---|---|---|---|
| 1 | edge-case-hunter | `lib/src/features/profile/presentation/edit_profile_screen.dart:76-80` | Clearing an existing avatar URL to empty sets `_avatarUrl` to `null`, falling back to `profile.avatarUrl` and skipping DB update | `low` | `reject` | AC 1 specifies entering/updating an avatar URL; clearing via nullable sentinel would require changing `UserProfile.copyWith` and `ProfileRepository.updateProfile` signatures across the data layer. |
| 2 | edge-case-hunter | `lib/src/features/auth/presentation/role_selection_screen.dart:13-26` | `updateRole` failure on `RoleSelectionScreen` still executes `context.go(...)` without checking `.hasError` or showing an error snackbar | `medium` | `patch` | `_selectRole` calls `await ref.read(profileControllerProvider.notifier).updateRole(role)` and then unconditionally calls `context.go(...)` without checking `ref.read(profileControllerProvider).hasError` or registering `showAlertDialogOnError`. |
| 3 | edge-case-hunter | `lib/src/features/profile/application/profile_controller.dart:22-26` | Both branches of `authAsync.isLoading ? authRepository.currentUser : authRepository.currentUser` evaluate to `authRepository.currentUser` instead of `null` | `low` | `patch` | Line 24-26 has `authAsync.isLoading ? authRepository.currentUser : authRepository.currentUser` instead of `: null`, differing from the cold-start fallback pattern in lines 15-17. |
| 4 | edge-case-hunter | `supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql:22` | `ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS role` omits `CHECK (role IN ('customer', 'mechanic'))` | `low` | `patch` | Line 10 has the `CHECK` constraint in `CREATE TABLE IF NOT EXISTS`, but line 22 `ALTER TABLE ... ADD COLUMN IF NOT EXISTS role` omits `CHECK (role IN ('customer', 'mechanic'))`. |
| 5 | blind-hunter | `lib/src/features/profile/presentation/edit_profile_screen.dart:44-78` | `EditProfileScreen` cannot clear existing avatar URL and disposes `urlController` immediately after `showDialog` | `low` | `reject` | Same root cause as #1; in tests and normal dialog pop, `showDialog` completes after dialog route pop and no controller disposal error occurs in widget tests. |
| 6 | blind-hunter | `lib/src/features/profile/application/profile_controller.dart:22-26` | Redundant ternary branch in `ProfileController.build` evaluates `authRepository.currentUser` in both branches | `low` | `patch` | Same root cause as #3 (`authAsync.isLoading ? authRepository.currentUser : null`). |
| 7 | blind-hunter | `lib/src/features/profile/application/profile_controller.dart:57-71, 104-112` | `ProfileController.updateProfile` and `updateRole` update `public.profiles` and `auth.users` metadata sequentially without distributed transaction rollback | `low` | `reject` | Supabase PostgREST (`public.profiles`) and GoTrue (`auth.users` metadata) are separate HTTP services without distributed client transactions; retrying via the UI re-syncs both idempotently. |
| 8 | blind-hunter | `lib/src/features/auth/presentation/role_selection_screen.dart:13-26` | `RoleSelectionScreen._selectRole` navigates even when `updateRole` fails and lacks error listener | `medium` | `patch` | Same root cause as #2; adding `ref.listen` with `showAlertDialogOnError` and `if (ref.read(profileControllerProvider).hasError) return;` fixes it cleanly. |
| 9 | blind-hunter | `lib/src/features/mechanic/presentation/mechanic_home_screen.dart:29-44` | `MechanicHomeScreen` has no `ref.listen` error listener for `profileControllerProvider` when switching roles | `medium` | `patch` | `MechanicHomeScreen.build` invokes `ref.read(profileControllerProvider.notifier).updateRole(AppUserRole.customer)` on line 40 but does not register `ref.listen<AsyncValue<UserProfile>>(profileControllerProvider, (_, state) => state.showAlertDialogOnError(context))`. |
| 10 | blind-hunter | `supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql:22` | `ALTER TABLE ... ADD COLUMN IF NOT EXISTS role` omits `CHECK (role IN ('customer', 'mechanic'))` | `low` | `patch` | Same root cause as #4. |
| 11 | blind-hunter | `supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql` | No `BEFORE UPDATE` Postgres trigger for `updated_at` | `low` | `reject` | `ProfileRepository.updateProfile` explicitly writes `'updated_at': DateTime.now().toUtc().toIso8601String()` on every profile update and `handle_new_user()` sets `updated_at = now()`. |
| 12 | blind-hunter | `test/unit/profile/profile_repository_test.dart` | `ProfileRepository.watchProfile` has no unit tests in `profile_repository_test.dart` | `medium` | `patch` | Confirmed: `test/unit/profile/profile_repository_test.dart` only tests `updateProfile` and does not test `watchProfile`. |
| 13 | blind-hunter | `lib/src/features/profile/presentation/profile_screen.dart:24-34` | `ProfileScreen` retains `currentProfile` across `AsyncLoading`/`AsyncError` without disabling role/settings controls while loading | `false` | `reject` | Retaining `valueOrNull` when `hasValue` is true and surfacing errors via non-blocking `SnackBar` (`showAlertDialogOnError`) is explicitly required by `project-context.md` (Offline Resilience `NFR3`). |
| 14 | blind-hunter | `lib/src/features/profile/presentation/edit_profile_screen.dart:44-78` | `EditProfileScreen` does not validate HTTP/HTTPS scheme on Avatar URL dialog input | `low` | `reject` | Unlikely in normal use and not part of AC 1's required form validation rules (`'Please enter your name'`, `'Please enter your phone number'`). |
| 15 | verification-gap | `test/unit/profile/profile_repository_test.dart:141-205` | `ProfileRepository.watchProfile` stream mapping and empty-row fallback are untested | `medium` | `patch` | Same root cause as #12; pre-verified gap in `test/unit/profile/profile_repository_test.dart`. |
| 16 | verification-gap | `lib/src/features/mechanic/presentation/mechanic_home_screen.dart:29-56` | `MechanicHomeScreen` AppBar role-switch and edit-profile actions have no widget test verification | `medium` | `patch` | Pre-verified gap: no widget test exercises `'Switch to Customer'` or `'Edit Profile'` on `MechanicHomeScreen`. |
| 17 | verification-gap | `lib/src/features/auth/presentation/role_selection_screen.dart:13-26` | `RoleSelectionScreen` role persistence for authenticated users has no widget test verification | `medium` | `patch` | Pre-verified gap: no widget test exercises `RoleSelectionScreen` card tap for an authenticated user. |
| 18 | verification-gap | `lib/src/features/profile/presentation/edit_profile_screen.dart:73-77` | Clearing avatar URL in dialog sets `_avatarUrl = null` | `low` | `reject` | Same as #1 and #5. |
| 19 | verification-gap | `lib/src/features/profile/application/profile_controller.dart:23-26` | Identical ternary branches in `ProfileController.build` (`authAsync.isLoading ? authRepository.currentUser : authRepository.currentUser`) | `low` | `patch` | Same root cause as #3 and #6. |
| 20 | verification-gap | `lib/src/routing/app_router.dart:68-87` | `/role-selection` is included in `isAuthRoute` in `app_router.dart`, redirecting logged-in users before `RoleSelectionScreen` can be used | `low` | `reject` | `project-context.md` explicitly specifies that `/role-selection` is one of the public/auth routes in `goRouterProvider` (`Unauthenticated users are restricted to public/auth routes (/, /onboarding, /login, /register, /forgot-password, /role-selection)`), while `RoleSelectionScreen` can still be mounted directly or used during onboarding/auth flows. |

## Dev Agent Record

### Agent Model Used

Gemini 4 Argon (Medium)

### Debug Log References

### Completion Notes List

- Ultimate context engine analysis completed - comprehensive developer guide created.
- Implemented `supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql` with idempotent `public.profiles` DDL, `public.handle_new_user()` trigger (`SECURITY DEFINER SET search_path = public`), and `profiles_select_authenticated`, `profiles_insert_own`, and `profiles_update_own` RLS policies.
- Extended `UserProfile` with `AppUserRole role`, dual `name`/`full_name` JSON serialization, `copyWith(role: ...)`, `operator ==`, `hashCode`, and `toString()`.
- Created `ProfileRepository` (`profile_repository.dart` + `profile_repository.g.dart`) enforcing the repository boundary and chaining `.update(updates).eq('id', uid).select().single()` to detect 0-row RLS rejections.
- Updated `AuthRepository` with `.distinct()` on `authStateChanges()` and `updateUserMetadata({name, role, avatarUrl})`.
- Refactored `ProfileController` to watch `authStateChangesProvider` with cold-start fallback, delegate mutations to `ProfileRepository` and `AuthRepository`, and capture errors via `AsyncValue.guard`.
- Updated `EditProfileScreen`, `ProfileScreen`, `MechanicHomeScreen`, `RoleSelectionScreen`, `app_router.dart`, and `main.dart` for async mutation awaiting, avatar URL editing, role switching, cross-role route isolation, reactive dark mode theme binding, clean logout, and `.withValues(alpha: ...)` migration.
- Added comprehensive 3-tier tests (`user_profile_model_test.dart`, `profile_repository_test.dart`, `profile_controller_test.dart`, `profile_screen_test.dart`, and `profile_editing.feature` + generated BDD test/steps) alongside shared `FakeAuthRepository` and `FakeProfileRepository`.

### File List

- `_bmad-output/implementation-artifacts/1-2-user-profile-editing-role-based-supabase-rls-security-policy.md`
- `_bmad-output/implementation-artifacts/sprint-status.yaml`
- `docs/lessons_learned.md`
- `supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql`
- `lib/main.dart`
- `lib/src/common/utils/async_value_ui.dart`
- `lib/src/common/widgets/glass_card.dart`
- `lib/src/features/auth/data/auth_repository.dart`
- `lib/src/features/auth/presentation/login_screen.dart`
- `lib/src/features/auth/presentation/register_screen.dart`
- `lib/src/features/auth/presentation/role_selection_screen.dart`
- `lib/src/features/auth/presentation/splash_screen.dart`
- `lib/src/features/home/presentation/home_screen.dart`
- `lib/src/features/mechanic/presentation/mechanic_home_screen.dart`
- `lib/src/features/profile/application/profile_controller.dart`
- `lib/src/features/profile/data/profile_repository.dart`
- `lib/src/features/profile/data/profile_repository.g.dart`
- `lib/src/features/profile/domain/user_profile.dart`
- `lib/src/features/profile/presentation/edit_profile_screen.dart`
- `lib/src/features/profile/presentation/profile_screen.dart`
- `lib/src/routing/app_router.dart`
- `test/helpers/fake_auth_repository.dart`
- `test/helpers/fake_profile_repository.dart`
- `test/unit/auth/auth_repository_test.dart`
- `test/unit/models/user_profile_model_test.dart`
- `test/unit/profile/profile_controller_test.dart`
- `test/unit/profile/profile_repository_test.dart`
- `test/widget/auth_routing_and_onboarding_test.dart`
- `test/widget/profile_screen_test.dart`
- `test/features/profile/profile_editing.feature`
- `test/features/profile/profile_editing_test.dart`
- `test/features/profile/step/i_am_logged_in_as_a_customer_on_the_profile_screen.dart`
- `test/features/profile/step/i_should_be_redirected_to_the_mechanic_dashboard.dart`
- `test/features/profile/step/i_should_return_to_the_profile_screen_showing_and.dart`
- `test/features/profile/step/i_switch_my_active_role_to.dart`
- `test/features/profile/step/i_tap_the_edit_profile_button.dart`
- `test/features/profile/step/i_tap_the_save_changes_button.dart`
- `test/features/profile/step/i_update_my_full_name_to_and_phone_to.dart`
