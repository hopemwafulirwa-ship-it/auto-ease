---
title: 'Story 1.3: Vehicle Profile Management with Soft-Deletion Archival & Offline Caching'
type: 'feature'
created: '2026-12-02'
status: 'draft'
route: 'dispatch'
review_loop_iteration: 0
context:
  - _bmad-output/project-context.md
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Customers cannot add, edit, or archive vehicles (`make`, `model`, `year`, `license_plate`), and there is no `vehicles` Supabase schema or offline-capable Riverpod cache for viewing vehicles without connectivity.

**Approach:** Build a full `vehicles` feature across an idempotent Supabase migration with strict owner RLS and soft-deletion (`is_deleted = true`), a manual `Vehicle` model, `VehicleRepository`, user-scoped `SharedPreferences` + Riverpod caching with an offline banner, Vehicle Management UI, and 3-tier tests.

**Decisions:**
- **Scope:** Keep Story 1.3 scoped to Vehicle Management and a shared cached Riverpod provider ready for Story 3.1; do not alter `BookingController`, `ServiceSelectionScreen`, or `bookings` schema.
- **Offline behavior:** Detect offline state from Supabase network/stream errors + `SharedPreferences` fallback without adding new `pubspec.yaml` packages; keep cached reads available with a non-blocking offline banner and block/disable mutations while offline.
- **Navigation & access:** Add a "My Vehicles" link on `ProfileScreen` (shown for `AppUserRole.customer`) and guard `/vehicles` in `app_router.dart` so mechanics redirect to `/mechanic/home`.

## Boundaries & Constraints

**Always:**
- Keep all `.from('vehicles')` and `.stream(...)` calls inside `VehicleRepository` (`lib/src/features/vehicles/data/`).
- Soft-delete only (`.update({'is_deleted': true})` + `.eq('is_deleted', false)` active queries) and chain `.select().single()` on RLS-guarded mutations (mapping `PGRST116` to `42501`).
- Key local cache by `uid` in `SharedPreferences` and isolate/clear state on sign-out or user switch.
- Guard post-`await` `BuildContext` with `mounted` checks, surface errors via `AsyncValueUI.showAlertDialogOnError(context, previous: previous)`, keep `>=48x48` dp touch targets, and use `Theme.of(context)` + `.withValues(alpha: ...)`.
- Restrict `/vehicles` to `AppUserRole.customer` in `goRouterProvider` (redirecting `AppUserRole.mechanic` to `/mechanic/home`) and surface a read-only offline banner when network errors occur.

**Never:**
- Never run hard `.delete()` on `public.vehicles` or show `is_deleted = true` rows in active lists.
- Never alter `JobRequest.vehicleInfo` (`lib/src/features/mechanic/`), booking screens/controllers, `pubspec.yaml`, or `supabase/migrations/20261108*`.
- Never use `freezed`, `json_serializable`, `mocktail`, `mockito`, or `Supabase.instance.client` outside `supabaseClientProvider`.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Add / edit vehicle | Authenticated customer; valid `make`, `model`, `year` (1900..current+1), `licensePlate` | Persists to `public.vehicles` (`user_id = uid`), updates Riverpod state & cache | Retains previous list & surfaces error on failure |
| Archive vehicle | Active vehicle (`is_deleted = false`) confirmed for archival | Sets `is_deleted = true` via `.update().select().single()`, removes from active list & cache | Rejects cross-user (`uid != owner`) with `42501`; retains item |
| Invalid form input | Blank `make`/`model`/`licensePlate` or out-of-range `year` | Blocks submit and shows inline validation errors | N/A |
| Offline read fallback | Cached vehicles for `uid`; network/Supabase unreachable | Displays cached active vehicles + offline indicator banner; writes disabled/blocked | Non-blocking banner; preserves cached UI |
| User switch / logout | `uid` changes to `null` or `uid_2` | Drops `uid_1` in-memory state; loads only `uid_2` cache/stream | N/A |
| Mechanic access `/vehicles` | Authenticated user with `AppUserRole.mechanic` | `goRouterProvider` redirects `/vehicles` to `/mechanic/home` | N/A |

</frozen-after-approval>

## Code Map

- `supabase/migrations/20261108000001_profiles_rls_and_auth_trigger.sql` & `supabase/tests/database/01_profiles_rls_test.sql` -- Mirror idempotent DDL, grants, RLS, and pgTAP style. Do not edit.
- `lib/src/common/services/local_storage_service.dart` (L1–22) & `lib/src/common/supabase_client_provider.dart` (L7–10) -- `SharedPreferences` and `supabaseClientProvider`.
- `lib/src/common/utils/async_value_ui.dart` (L5–69) & `lib/src/common/widgets/{glass_card,gradient_background,animated_button,alert_dialogs}.dart` -- Error snackbar and shared UI widgets.
- `lib/src/features/profile/data/profile_repository.dart` & `application/profile_controller.dart` -- Reference `.stream(primaryKey: ['id'])`, `PGRST116`->`42501`, cold-start auth fallback, and `_guardMutation`.
- `lib/src/features/profile/presentation/profile_screen.dart` & `lib/src/routing/app_router.dart` -- Wire `/vehicles` navigation and route guards.
- `test/helpers/{create_container,fake_auth_repository}.dart`, `test/unit/profile/supabase_rls_migration_contract_test.dart`, `test/widget/profile_screen_test.dart` -- Reusable test patterns.

## Tasks & Acceptance

**Execution:**
- [ ] `supabase/migrations/<ts>_create_vehicles_and_rls.sql` & `supabase/tests/database/02_vehicles_rls_test.sql` -- Create `public.vehicles` (`id`, `user_id`, `make`, `model`, `year`, `license_plate`, `is_deleted`, `created_at`, `updated_at`), indexes, owner RLS (`SELECT`/`INSERT`/`UPDATE`), revoke `DELETE` from `authenticated`, and add pgTAP tests -- enforces DB isolation and soft-deletion.
- [ ] `lib/src/features/vehicles/domain/vehicle.dart` -- Immutable `Vehicle` model (`const`, `fromJson`/`toJson`, `copyWith`, `==`, `hashCode`, `toString`) -- pure Dart contract.
- [ ] `lib/src/features/vehicles/data/{vehicle_cache_service,vehicle_repository}.dart` (+ `.g.dart`) -- Per-user `SharedPreferences` JSON cache and `VehicleRepository` (`fetchVehicles`, `watchVehicles`, `addVehicle`, `updateVehicle`, `archiveVehicle`) -- repository boundary + offline cache.
- [ ] `lib/src/features/vehicles/application/vehicles_controller.dart` (+ `.g.dart`) -- Riverpod controller watching `authStateChangesProvider` (with cold-start fallback), hydrating cache, syncing Supabase, exposing `isOffline`, and guarding mutations -- drives UI & shared booking read access.
- [ ] `lib/src/features/vehicles/presentation/{vehicles_screen,vehicle_form_sheet}.dart`, `profile_screen.dart`, `app_router.dart` -- Vehicle list, offline banner, add/edit sheet, archive confirmation, `/vehicles` route, and navigation link -- delivers accessible UI.
- [ ] `test/helpers/fake_vehicle_repository.dart`, `test/unit/vehicles/*`, `test/widget/vehicles_screen_test.dart`, `test/features/vehicles/vehicle_management.feature` (+ generated BDD) -- Unit, SQL contract, widget, and 1–2 BDD scenarios covering all I/O matrix cases and `42501` RLS.

**Acceptance Criteria:**
- Given an authenticated user in Vehicle Management, when they add, edit, or confirm archiving a vehicle, then `public.vehicles` persists the change (`is_deleted = true` on archive), active queries filter `is_deleted = false`, and Riverpod state + local cache update.
- Given cached vehicles while offline, when the user opens Vehicle Management, then cached active vehicles display with an offline indicator banner.
- Given a cross-user write attempt on `public.vehicles`, when RLS evaluates, then Supabase rejects with `42501` and the UI surfaces the error without clearing cached vehicles.

## Implementation Notes

## Spec Change Log

## Review Triage Log

## Design Notes

- Revoke `DELETE` from `authenticated` on `public.vehicles`; `archiveVehicle` calls `.update({'is_deleted': true, 'updated_at': ...}).eq('id', id).eq('user_id', uid).select().single()`.
- `VehicleCacheService` stores JSON lists under `cached_vehicles_<uid>` in `SharedPreferences`; `VehiclesController` serves cached items with `isOffline: true` whenever Supabase fetch/stream fails with a network error (`NFR3`).

## Verification

**Commands:**
- `dart run build_runner build --delete-conflicting-outputs` -- expected: exit 0.
- `flutter analyze` -- expected: 0 issues.
- `flutter test` -- expected: 100% pass across unit, widget, and BDD suites.
