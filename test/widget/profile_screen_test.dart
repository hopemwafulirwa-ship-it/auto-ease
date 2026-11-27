import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:network_image_mock/network_image_mock.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:auto_ease/main.dart';
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';
import 'package:auto_ease/src/features/auth/presentation/login_screen.dart';
import 'package:auto_ease/src/features/auth/presentation/role_selection_screen.dart';
import 'package:auto_ease/src/features/home/presentation/home_screen.dart';
import 'package:auto_ease/src/features/mechanic/data/mechanic_repository.dart';
import 'package:auto_ease/src/features/mechanic/presentation/mechanic_home_screen.dart';
import 'package:auto_ease/src/features/profile/application/profile_controller.dart';
import 'package:auto_ease/src/features/profile/data/profile_repository.dart';
import 'package:auto_ease/src/features/profile/domain/user_profile.dart';
import 'package:auto_ease/src/features/profile/presentation/edit_profile_screen.dart';
import 'package:auto_ease/src/features/profile/presentation/profile_screen.dart';
import 'package:auto_ease/src/routing/app_router.dart';

import '../helpers/create_container.dart';
import '../helpers/fake_auth_repository.dart';
import '../helpers/fake_profile_repository.dart';
import '../helpers/test_data.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('EditProfileScreen Widget Tests (Story 1.2)', () {
    late FakeAuthRepository fakeAuthRepository;
    late FakeProfileRepository fakeProfileRepository;

    const testUser = AppUser(
      uid: 'test_user_001',
      email: 'jane@test.com',
      name: 'Jane Test',
      role: AppUserRole.customer,
    );

    setUp(() {
      SharedPreferences.setMockInitialValues({'is_first_time': false});
      fakeAuthRepository = FakeAuthRepository(initialUser: testUser);
      fakeProfileRepository = FakeProfileRepository(
        initialProfile: kTestUserProfile,
        authRepository: fakeAuthRepository,
      );
    });

    tearDown(() {
      fakeProfileRepository.dispose();
      fakeAuthRepository.dispose();
    });

    Future<ProviderContainer> pumpPushedEditProfileRoute(
      WidgetTester tester,
    ) async {
      final container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          jobRequestsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(goRouterProvider);
      router.go('/home');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();

      expect(find.byType(EditProfileScreen), findsOneWidget);
      expect(router.canPop(), isTrue);
      expect(
        router.routerDelegate.currentConfiguration.last.matchedLocation,
        '/profile/edit',
      );
      return container;
    }

    testWidgets(
        'validates empty and whitespace-only Full Name and Phone Number fields without calling updateProfile',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(fakeAuthRepository),
            profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          ],
          child: const MaterialApp(home: EditProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Full Name'),
        '',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Phone Number'),
        '',
      );

      final saveButton = find.widgetWithText(FilledButton, 'Save Changes');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(find.text('Please enter your name'), findsOneWidget);
      expect(find.text('Please enter your phone number'), findsOneWidget);
      expect(fakeAuthRepository.updateUserMetadataCallCount, 0);

      // Whitespace-only input must also fail validation without persisting
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Full Name'),
        '   ',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Phone Number'),
        '  \t ',
      );
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(find.text('Please enter your name'), findsOneWidget);
      expect(find.text('Please enter your phone number'), findsOneWidget);
      expect(fakeAuthRepository.updateUserMetadataCallCount, 0);
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.name,
        kTestUserProfile.name,
      );
    });

    testWidgets(
        'shows loading indicator and disables Save Changes button while updateProfile is in-flight',
        (tester) async {
      final gate = Completer<void>();
      fakeProfileRepository.updateGate = gate;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(fakeAuthRepository),
            profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          ],
          child: const MaterialApp(home: EditProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final saveButton = find.byType(FilledButton);
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pump();

      expect(
        find.descendant(
          of: saveButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(saveButton).onPressed, isNull);

      fakeProfileRepository.updateGate = null;
      gate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Profile updated successfully'), findsOneWidget);
    });

    testWidgets(
        'stays open on pushed /profile/edit route without popping and displays error SnackBar when RLS/network update fails',
        (tester) async {
      final container = await pumpPushedEditProfileRoute(tester);
      final router = container.read(goRouterProvider);

      fakeProfileRepository.customError = const PostgrestException(
        message: 'new row violates row-level security policy',
        code: '42501',
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Full Name'),
        'Attempted Name',
      );

      final saveButton = find.widgetWithText(FilledButton, 'Save Changes');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(router.canPop(), isTrue);
      expect(
        router.routerDelegate.currentConfiguration.last.matchedLocation,
        '/profile/edit',
      );
      expect(find.byType(EditProfileScreen), findsOneWidget);
      expect(find.text('Attempted Name'), findsOneWidget);
      expect(find.text('Profile updated successfully'), findsNothing);
      expect(
        find.textContaining('new row violates row-level security policy'),
        findsOneWidget,
      );
    });

    testWidgets(
        'validates invalid Avatar URLs in dialog, preserves preview on Cancel, and pops /profile/edit with synced metadata on valid save',
        (tester) async {
      await mockNetworkImagesFor(() async {
        final container = await pumpPushedEditProfileRoute(tester);
        final router = container.read(goRouterProvider);

        await tester.tap(find.byKey(const Key('edit_avatar_button')));
        await tester.pumpAndSettle();

        expect(find.text('Update Avatar URL'), findsOneWidget);

        // Reject malformed and non-HTTP(S) URLs
        for (final invalidUrl in [
          'not-a-valid-url',
          'ftp://example.com/avatar.png',
          'https://',
        ]) {
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Avatar URL'),
            invalidUrl,
          );
          await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
          await tester.pumpAndSettle();
          expect(
            find.text('Please enter a valid HTTP/HTTPS URL'),
            findsOneWidget,
          );
        }

        // Tapping Cancel leaves avatar preview untouched
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Avatar URL'),
          'https://example.com/cancelled.png',
        );
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();

        final unchangedAvatar = tester.widget<CircleAvatar>(
          find.descendant(
            of: find.byType(EditProfileScreen),
            matching: find.byType(CircleAvatar),
          ),
        );
        expect(unchangedAvatar.backgroundImage, isNull);

        // Apply valid URL and save
        await tester.tap(find.byKey(const Key('edit_avatar_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Avatar URL'),
          'https://example.com/new-avatar.png',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
        await tester.pumpAndSettle();

        final saveButton = find.widgetWithText(FilledButton, 'Save Changes');
        await tester.ensureVisible(saveButton);
        await tester.pumpAndSettle();
        await tester.tap(saveButton);
        await tester.pumpAndSettle();

        expect(find.byType(EditProfileScreen), findsNothing);
        expect(router.canPop(), isFalse);
        expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          '/home',
        );
        expect(find.text('Profile updated successfully'), findsOneWidget);
        expect(
          fakeProfileRepository.getProfile('test_user_001')?.avatarUrl,
          'https://example.com/new-avatar.png',
        );
        expect(
          fakeAuthRepository.lastUpdatedAvatarUrl,
          'https://example.com/new-avatar.png',
        );
      });
    });

    testWidgets(
        'allows clearing an existing avatar URL via dialog, updating preview, popping /profile/edit, and persisting null',
        (tester) async {
      await mockNetworkImagesFor(() async {
        fakeProfileRepository.seedProfile(
          kTestUserProfile.copyWith(
            avatarUrl: 'https://example.com/existing-avatar.png',
          ),
        );

        final container = await pumpPushedEditProfileRoute(tester);
        final router = container.read(goRouterProvider);

        await tester.tap(find.byKey(const Key('edit_avatar_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Avatar URL'),
          '',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
        await tester.pumpAndSettle();

        final editAvatar = tester.widget<CircleAvatar>(
          find.descendant(
            of: find.byType(EditProfileScreen),
            matching: find.byType(CircleAvatar),
          ),
        );
        expect(editAvatar.backgroundImage, isNull);

        final saveButton = find.widgetWithText(FilledButton, 'Save Changes');
        await tester.ensureVisible(saveButton);
        await tester.pumpAndSettle();
        await tester.tap(saveButton);
        await tester.pumpAndSettle();

        expect(find.byType(EditProfileScreen), findsNothing);
        expect(router.canPop(), isFalse);
        expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          '/home',
        );
        expect(find.text('Profile updated successfully'), findsOneWidget);
        expect(
          fakeProfileRepository.getProfile('test_user_001')?.avatarUrl,
          isNull,
        );
        expect(fakeAuthRepository.lastUpdatedAvatarUrl, isEmpty);
      });
    });

    testWidgets(
        'deduplicates repeated AsyncError emissions with identical error instance',
        (tester) async {
      const sharedError = PostgrestException(
        message: 'duplicate error test',
        code: '42501',
      );
      fakeProfileRepository.customError = sharedError;

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: EditProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final saveButton = find.widgetWithText(FilledButton, 'Save Changes');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(find.textContaining('duplicate error test'), findsOneWidget);

      // Dismiss current SnackBar, then re-emit identical AsyncError state without loading transition
      ScaffoldMessenger.of(tester.element(find.byType(EditProfileScreen)))
          .clearSnackBars();
      await tester.pumpAndSettle();
      expect(find.textContaining('duplicate error test'), findsNothing);

      final currentState = container.read(profileControllerProvider);
      container.read(profileControllerProvider.notifier).state =
          const AsyncError<UserProfile>(sharedError, StackTrace.empty)
              .copyWithPrevious(currentState, isRefresh: false);
      await tester.pump();

      expect(find.textContaining('duplicate error test'), findsNothing);
    });
  });

  group('ProfileScreen & Theme Reactivity Widget Tests (Story 1.2)', () {
    late FakeAuthRepository fakeAuthRepository;
    late FakeProfileRepository fakeProfileRepository;

    const testUser = AppUser(
      uid: 'test_user_001',
      email: 'jane@test.com',
      name: 'Jane Test',
      role: AppUserRole.customer,
    );

    setUp(() {
      SharedPreferences.setMockInitialValues({'is_first_time': false});
      fakeAuthRepository = FakeAuthRepository(initialUser: testUser);
      fakeProfileRepository = FakeProfileRepository(
        initialProfile: kTestUserProfile,
        authRepository: fakeAuthRepository,
      );
    });

    tearDown(() {
      fakeProfileRepository.dispose();
      fakeAuthRepository.dispose();
    });

    testWidgets(
        'renders initial loading indicator and initial stream error view before profile data loads',
        (tester) async {
      fakeProfileRepository.delayInitialEmission = true;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(fakeAuthRepository),
            profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          ],
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      fakeProfileRepository.emitError(Exception('Initial profile load failed'));
      await tester.pumpAndSettle();

      expect(find.text('Failed to load profile'), findsOneWidget);
      expect(
        find.text('Exception: Initial profile load failed'),
        findsOneWidget,
      );
    });

    testWidgets(
        'renders profile details, toggles Notifications and Dark Mode, and switches role',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(fakeAuthRepository),
            profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          ],
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Jane Test'), findsOneWidget);
      expect(find.text('jane@test.com'), findsAtLeastNWidgets(1));
      expect(find.text('+1 555-000-1234'), findsOneWidget);

      // Toggle Notifications
      final notificationsTile =
          find.widgetWithText(SwitchListTile, 'Notifications');
      await tester.ensureVisible(notificationsTile);
      await tester.pumpAndSettle();
      await tester.tap(notificationsTile);
      await tester.pumpAndSettle();

      expect(
        fakeProfileRepository.getProfile('test_user_001')?.notificationsEnabled,
        isFalse,
      );

      // Toggle Dark Mode
      final darkModeTile = find.widgetWithText(SwitchListTile, 'Dark Mode');
      await tester.ensureVisible(darkModeTile);
      await tester.pumpAndSettle();
      await tester.tap(darkModeTile);
      await tester.pumpAndSettle();

      expect(
        fakeProfileRepository.getProfile('test_user_001')?.darkModeEnabled,
        isTrue,
      );

      // Switch role to Mechanic
      final mechanicSegment = find.descendant(
        of: find.byType(SegmentedButton<AppUserRole>),
        matching: find.text('Mechanic'),
      );
      await tester.ensureVisible(mechanicSegment);
      await tester.pumpAndSettle();
      await tester.tap(mechanicSegment);
      await tester.pumpAndSettle();

      expect(fakeAuthRepository.currentUser?.role, AppUserRole.mechanic);
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.role,
        AppUserRole.mechanic,
      );
      expect(find.text('Mechanic / Service Provider'), findsOneWidget);
    });

    testWidgets('AutoEaseApp binds MaterialApp themeMode to darkModeEnabled',
        (tester) async {
      final container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
        ],
      );
      addTearDown(container.dispose);
      container.read(goRouterProvider).go('/home');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const AutoEaseApp(),
        ),
      );
      await tester.pumpAndSettle();

      MaterialApp app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.light);

      fakeProfileRepository.seedProfile(
        kTestUserProfile.copyWith(darkModeEnabled: true),
      );
      await tester.pumpAndSettle();

      app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.dark);

      await fakeAuthRepository.signOut();
      await tester.pumpAndSettle();

      app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.system);
    });

    testWidgets(
        'ProfileScreen Logout confirmation dialog supports Cancel, surfaces error SnackBar on failure, and redirects to /login via goRouterProvider on confirm',
        (tester) async {
      final container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          jobRequestsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(goRouterProvider);
      router.go('/home');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      final logoutButton = find.text('Logout');

      // 1. Cancel keeps dialog closed and user logged in on /home
      await tester.ensureVisible(logoutButton);
      await tester.pumpAndSettle();
      await tester.tap(logoutButton);
      await tester.pumpAndSettle();

      expect(find.text('Are you sure you want to logout?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Cancel'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(fakeAuthRepository.signOutCalled, isFalse);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/home');

      // 2. Sign-out failure surfaces error SnackBar while staying on /home
      fakeAuthRepository.shouldFail = true;
      fakeAuthRepository.failureMessage = 'Sign out network error';

      await tester.ensureVisible(logoutButton);
      await tester.pumpAndSettle();
      await tester.tap(logoutButton);
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Logout'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('Sign out network error'), findsOneWidget);
      expect(fakeAuthRepository.signOutCalled, isFalse);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/home');

      // 3. Confirmed sign-out redirects to /login via goRouterProvider refreshListenable
      ScaffoldMessenger.of(tester.element(find.byType(ProfileScreen)))
          .clearSnackBars();
      fakeAuthRepository.shouldFail = false;

      await tester.ensureVisible(logoutButton);
      await tester.pumpAndSettle();
      await tester.tap(logoutButton);
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Logout'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(fakeAuthRepository.signOutCalled, isTrue);
      expect(fakeAuthRepository.currentUser, isNull);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/login');
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets(
        'suppresses background ProfileScreen SnackBar when non-current underneath a modal dialog',
        (tester) async {
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Open Logout confirmation modal dialog so ProfileScreen's ModalRoute.isCurrent is false
      final logoutButton = find.text('Logout');
      await tester.ensureVisible(logoutButton);
      await tester.pumpAndSettle();
      await tester.tap(logoutButton);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      // Trigger a background profile error while modal dialog is active
      fakeProfileRepository.customError = const PostgrestException(
        message: 'background route suppressed error',
        code: '42501',
      );
      await container
          .read(profileControllerProvider.notifier)
          .toggleDarkMode(true);
      await tester.pump();

      expect(
        find.textContaining('background route suppressed error'),
        findsNothing,
      );
    });

    testWidgets(
        'HomeScreen renders fallback person icon when avatarUrl is an empty string',
        (tester) async {
      fakeProfileRepository.seedProfile(
        kTestUserProfile.copyWith(avatarUrl: ''),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(fakeAuthRepository),
            profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final avatar = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
      expect(avatar.backgroundImage, isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);
    });
  });

  group('MechanicHomeScreen & RoleSelectionScreen Widget Tests (Story 1.2)',
      () {
    late FakeAuthRepository fakeAuthRepository;
    late FakeProfileRepository fakeProfileRepository;

    const mechanicUser = AppUser(
      uid: 'test_user_001',
      email: 'jane@test.com',
      name: 'Jane Mechanic',
      role: AppUserRole.mechanic,
    );

    setUp(() {
      SharedPreferences.setMockInitialValues({'is_first_time': false});
      fakeAuthRepository = FakeAuthRepository(initialUser: mechanicUser);
      fakeProfileRepository = FakeProfileRepository(
        initialProfile: kTestUserProfile.copyWith(role: AppUserRole.mechanic),
        authRepository: fakeAuthRepository,
      );
    });

    tearDown(() {
      fakeProfileRepository.dispose();
      fakeAuthRepository.dispose();
    });

    testWidgets(
        'MechanicHomeScreen Edit Profile updates name and Switch to Customer redirects to /home via goRouterProvider',
        (tester) async {
      final container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          jobRequestsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(goRouterProvider);
      router.go('/mechanic/home');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Tap 'Edit Profile' AppBar button while Mechanic and save updated name
      await tester.tap(find.byTooltip('Edit Profile'));
      await tester.pumpAndSettle();

      expect(router.canPop(), isTrue);
      expect(
        router.routerDelegate.currentConfiguration.last.matchedLocation,
        '/profile/edit',
      );
      expect(find.byType(EditProfileScreen), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Full Name'),
        'Jane Master Tech',
      );
      final saveButton = find.widgetWithText(FilledButton, 'Save Changes');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/mechanic/home',
      );
      expect(find.byType(MechanicHomeScreen), findsOneWidget);
      expect(find.text('Jane Master Tech'), findsOneWidget);

      // 2. Tap 'Switch to Customer' AppBar button -> goRouterProvider redirects /mechanic/home to /home
      await tester.tap(find.byTooltip('Switch to Customer'));
      await tester.pumpAndSettle();

      expect(fakeAuthRepository.currentUser?.role, AppUserRole.customer);
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.role,
        AppUserRole.customer,
      );
      expect(router.routerDelegate.currentConfiguration.uri.path, '/home');
      expect(find.byType(MechanicHomeScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets(
        'RoleSelectionScreen persists selected role and navigates to /mechanic/home via goRouterProvider for authenticated user',
        (tester) async {
      fakeAuthRepository.currentUser =
          mechanicUser.copyWith(role: AppUserRole.customer);
      fakeProfileRepository.seedProfile(
        kTestUserProfile.copyWith(role: AppUserRole.customer),
      );

      final container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          jobRequestsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(goRouterProvider);
      router.go('/role-selection');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final mechanicCard = find.text('Mechanic');
      await tester.ensureVisible(mechanicCard);
      await tester.pumpAndSettle();
      await tester.tap(mechanicCard);
      await tester.pumpAndSettle();

      expect(fakeAuthRepository.currentUser?.role, AppUserRole.mechanic);
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.role,
        AppUserRole.mechanic,
      );
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/mechanic/home',
      );
      expect(find.byType(MechanicHomeScreen), findsOneWidget);
    });

    testWidgets(
        'RoleSelectionScreen stays on /role-selection and surfaces error SnackBar via goRouterProvider when updateRole fails',
        (tester) async {
      fakeProfileRepository.customError = const PostgrestException(
        message: 'role update denied by RLS policy',
        code: '42501',
      );

      final container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
          jobRequestsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(goRouterProvider);
      router.go('/role-selection');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final customerCard = find.text('Customer');
      await tester.ensureVisible(customerCard);
      await tester.pumpAndSettle();
      await tester.tap(customerCard);
      await tester.pumpAndSettle();

      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/role-selection',
      );
      expect(find.byType(RoleSelectionScreen), findsOneWidget);
      expect(
        find.textContaining('role update denied by RLS policy'),
        findsOneWidget,
      );
    });
  });
}
