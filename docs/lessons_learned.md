# Lessons Learned & Troubleshooting Guide

This document captures known bugs, common pitfalls, and architectural lessons learned during the development of AutoEase. It serves as a living document to prevent recurring issues.

## 1. Supabase Migration & Riverpod Code Generation (Build Errors)
**Problem:** Broken Riverpod providers, incorrect class overrides, and missing code generation.
**Cause:** Migrating models/repositories from Firebase to Supabase changed the signatures of asynchronous methods and properties. Code generation for `.g.dart` files was pointing to old class structures.
**Fix/Recommended Practice:**
- After modifying a model or a Riverpod provider (`@riverpod`), always clean the build cache and regenerate:
  ```bash
  flutter clean
  flutter pub get
  flutter pub run build_runner build --delete-conflicting-outputs
  ```
- Ensure UI components properly handle `AsyncValue` (e.g., `data`, `loading`, `error`) returned by new Supabase-backed FutureProviders.

## 2. Riverpod Controller Errors (`auth_controller.dart`)
**Problem:** Errors such as `uri_has_not_been_generated`, `undefined_identifier` for `state` and `ref`, or `override_on_non_overriding_member`.
**Cause:** Incorrectly defining `state` or attempting to override `build()` manually in a way that conflicted with the `_$AuthController` generated class, or forgetting to include the `.g.dart` import snippet.
**Fix/Recommended Practice:**
- Make sure to declare `part 'auth_controller.g.dart';` at the top.
- Do not manually declare `state` or `ref` in Riverpod Notifier classes; they are provided by the `_$()` generated class.
- Only override the `build()` method with the correct return type matching the annotation.

## 3. Lingering Firebase Dependencies
**Problem:** Build bloat, ambiguous imports, and initialization conflicts.
**Cause:** Attempting to run a newly migrated Supabase app while still initializing `Firebase.initializeApp()` in `main.dart`, or having residual pubspec.yaml dependencies.
**Fix/Recommended Practice:**
- Remove all `firebase_*` dependencies from `pubspec.yaml`.
- Search the codebase for `import 'package:firebase` and remove them.
- Clean out native configuration files: `google-services.json` (Android) and `GoogleService-Info.plist` (iOS).
- Remove the classpath for google services in `android/build.gradle` and the plugin application in `app/build.gradle`.

## 4. Deprecated Methods & Packages
**Problem:** Spurious analyzer warnings about deprecated methods across `chat_repository.dart`, `mechanic_repository.dart`, `app_router.dart`, and `auth_repository.dart`.
**Cause:** Underlying dependency updates (e.g., GoRouter or Supabase) introduced API changes (such as deprecating `GoRoute` properties or old builder signatures).
**Fix/Recommended Practice:**
- Promptly replace deprecated methods with the new, supported APIs to avoid them breaking in a subsequent minor/major version update.
- Specifically for routing: check `GoRouter` documentation.
- For Supabase: ensure RPC calls and query methods use the latest v2 syntax.

## 5. Misplaced Test Files Under `lib/` (IDE Problems & Analyzer Failures)
**Problem:** Unresolved relative helper imports (`../helpers/...`) and `depend_on_referenced_packages` errors on `package:flutter_test/flutter_test.dart` in the IDE Problems panel.
**Cause:** Accidentally copying or dragging a `*_test.dart` file into `lib/` (for example, `lib/src/common/widgets/profile_screen_test.dart`). Files inside `lib/` cannot import `dev_dependencies` (`flutter_test`) or resolve relative `test/helpers/` paths.
**Fix/Recommended Practice:**
- Keep all unit, widget, and BDD test files strictly under `test/` (`test/unit/`, `test/widget/`, `test/features/`).
- Check `git status --short` before running reviews or commits to catch stray untracked files inside `lib/`.

## 6. `GlassCard` Material Ancestor Ordering (Flutter 3.38+ `ListTile` Splash Assertion)
**Problem:** Framework assertion `ListTile background color or ink splashes may be invisible. The ListTile is wrapped in a DecoratedBox that has a background color` when rendering `ListTile` or `SwitchListTile` inside `GlassCard`.
**Cause:** Placing `Material(color: Colors.transparent)` *outside* `Container(decoration: BoxDecoration(color: ...))` in `GlassCard` inserts an opaque/semi-transparent `DecoratedBox` between `Material` and descendant `ListTile`s, hiding ink splashes and tripping Flutter's `ListTile` ancestor check.
**Fix/Recommended Practice:**
- Place the decorated `Container` *outside* `Material(type: MaterialType.transparency)` -> `InkWell` -> `Padding` inside `GlassCard` so `Material` is the direct ancestor of interactive children.

## 7. Offscreen `ListView` Slivers, `FilledButton.icon`, & `tester.ensureVisible`
**Problem:** `StateError: Bad state: No element` thrown by `tester.ensureVisible(...)` or missed taps on `800x600` headless test viewports.
**Cause:**
1. `RenderSliverMultiBoxAdaptor.debugVisitOnstageChildren` treats `ListView` children outside the visible paint extent as offstage (even when within `cacheExtent`), causing `find.text(...)` (`skipOffstage: true`) to return 0 matches before scrolling.
2. `FilledButton.icon` builds a `_FilledButtonWithIcon` subtype, which `find.widgetWithText(FilledButton, ...)` (exact `runtimeType` check) does not match.
3. Calling `tester.tap(finder)` immediately after `tester.ensureVisible(finder)` without `await tester.pumpAndSettle()` computes tap coordinates before scroll layout settles.
**Fix/Recommended Practice:**
- Use `SingleChildScrollView` + `Column` for bounded static forms/settings screens (`ProfileScreen`, `EditProfileScreen`) so all controls remain onstage for finders, or use `tester.scrollUntilVisible(...)` for lazy `ListView`s.
- Match `FilledButton.icon` controls via `find.text(...)` or an explicit `Key`, and always `await tester.pumpAndSettle()` between `ensureVisible` and `tap`.

## 8. `GoRouterRefreshStream` Mid-Pop Race & Standalone Widget Test Navigation
**Problem:**
1. `EditProfileScreen` fails to pop back to `ProfileScreen` in full-router BDD tests after updating `name` or `avatar_url`.
2. Standalone `MaterialApp(home: EditProfileScreen())` widget tests throw `No GoRouter found in context` on `context.canPop()`.
**Cause:**
1. `authRepository.updateUserMetadata(name: ...)` emits a new `AppUser` on `authStateChanges()`. If `GoRouterRefreshStream` fires when `(uid, role)` did not actually change, `GoRouter` asynchronously re-parses the route stack mid-`pop()` and restores the imperative `/profile/edit` route.
2. `context.canPop()` / `context.pop()` are `GoRouter` extension methods requiring an ancestor `GoRouter`.
**Fix/Recommended Practice:**
- Seed `(uid, role)` in `goRouterProvider` and filter `authStateChanges()` in `GoRouterRefreshStream` so only actual auth/role transitions (`(user?.uid, user?.role) != lastAuthKey`) refresh `GoRouter`.
- Use `GoRouter.maybeOf(context)` with fallback to `Navigator.maybeOf(context)` in screens tested both standalone and under `GoRouter`.

## 9. Riverpod `StreamNotifier` Logout Timing, Fake `Future.then` Callbacks, & `Supabase.initialize` Timers
**Problem:**
1. Immediately reading `profileControllerProvider.requireValue` after `await logout()` still returns the previous user's profile.
2. Fake PostgREST builders implementing `Future.then` throw `NoSuchMethodError` on `StackZoneSpecification._registerBinaryCallback`.
3. `AutoEaseApp` widget tests fail teardown with `!timersPending` (`GoTrueClient.startAutoRefresh` 10s periodic timer).
**Cause:**
1. Broadcast `StreamController.add(null)` delivers asynchronously on the next microtask, so `authStateChangesProvider` has not rebuilt `ProfileController` before `logout()` returns unless microtasks flush.
2. Dart's test zone registers binary `(Object, StackTrace)` error handlers on `Future.then`.
3. Mounting `SplashScreen` (`/`) calls `ensureSupabaseInitialized()`, creating a periodic auto-refresh timer inside `FakeAsync`.
**Fix/Recommended Practice:**
- `await Future<void>.delayed(Duration.zero)` after `signOut()` in `ProfileController.logout()` before setting the empty signed-out `AsyncData`.
- In custom `Fake` `Future` builders, delegate `then()` to `Future.error(err).then(onValue, onError: onError)`.
- Navigate `container.read(goRouterProvider).go('/home')` before `tester.pumpWidget` in `AutoEaseApp` widget tests so `SplashScreen` never initializes live `Supabase` timers inside `FakeAsync`.

## 10. Helper Getters & `use_build_context_synchronously`
**Problem:** `flutter analyze` flags `use_build_context_synchronously` even when a helper getter (e.g., `bool get _isStillOnSplashRoute`) checks `if (!mounted) return false;`.
**Cause:** Dart's static flow analysis only tracks `mounted` / `context.mounted` checks written inline in the async method body, not inside helper getters or methods.
**Fix/Recommended Practice:**
- Always write an explicit `if (!mounted) return;` or `if (mounted && ...)` inline after every `await` before using `BuildContext`.

## 11. IDE Diff Hunk Merge Duplications & Partial Reverts
**Problem:** Sudden burst of `duplicate_named_argument`, `duplicate_definition`, `expected_token`, and `argument_type_not_assignable` errors across modified Dart files (`role_selection_screen.dart`, `home_screen.dart`, `edit_profile_screen.dart`, `profile_screen.dart`, `app_router.dart`, `profile_screen_test.dart`).
**Cause:** Accepting overlapping IDE diff hunks ("Accept Both" or partial hunk acceptance) keeps both the old and new versions of named widget arguments (`onTap:`, `data:`, `builder:`, `avatarUrl:`, `onSelectionChanged:`, `onChanged:`), local variables (`effectiveAvatarUrl`), or `ref.listen` callbacks in the same scope, while selectively reverting isolated hunks in test files.
**Fix/Recommended Practice:**
- Always run strict `flutter analyze` (without `--no-fatal-infos`) and inspect `git diff` after resolving IDE diff hunks so duplicate named arguments or partial reverts are caught before running reviews or tests.

## 12. GoRouter 13 `context.push(...)` URI Inspection & `AuthRepository` Sign-Up RLS
**Problem:**
1. Asserting `router.routerDelegate.currentConfiguration.uri.path` after `context.push('/profile/edit')` still returns `'/home'` or `'/mechanic/home'` instead of `'/profile/edit'`.
2. Calling `client.from('profiles').upsert(...)` inside `AuthRepository.signUpWithEmailAndPassword` when `response.session == null` fails Postgres RLS (`42501`) under `profiles_insert_own`.
**Cause:**
1. In `go_router` 13.x (`GoRouter.optionURLReflectsImperativeAPIs == false` by default), imperative `push` calls append an `ImperativeRouteMatch` without mutating `currentConfiguration.uri`.
2. When email confirmation is enabled, `auth.signUp` returns `session == null`, so client queries execute as `anon` (`auth.uid() == null`) while `public.handle_new_user()` has already seeded `public.profiles` server-side.
**Fix/Recommended Practice:**
- Inspect `router.routerDelegate.currentConfiguration.last.matchedLocation` (and `router.canPop()`) when verifying imperative `context.push(...)` / `pop()` navigation in widget tests.
- Guard client-side `profiles.upsert` in `signUpWithEmailAndPassword` with `if (user != null && response.session != null)`.

---

*Note: Update this document organically as new major issues are encountered and resolved.*
