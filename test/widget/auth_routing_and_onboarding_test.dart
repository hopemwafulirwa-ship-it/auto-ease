import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:auto_ease/src/common/services/local_storage_service.dart';
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';
import 'package:auto_ease/src/features/auth/presentation/role_selection_screen.dart';
import 'package:auto_ease/src/features/mechanic/data/mechanic_repository.dart';
import 'package:auto_ease/src/features/onboarding/presentation/onboarding_screen.dart';
import 'package:auto_ease/src/features/profile/data/profile_repository.dart';
import 'package:auto_ease/src/features/profile/domain/user_profile.dart';
import 'package:auto_ease/src/features/profile/presentation/edit_profile_screen.dart';
import 'package:auto_ease/src/routing/app_router.dart';

import '../helpers/create_container.dart';
import '../helpers/fake_auth_repository.dart';
import '../helpers/fake_profile_repository.dart';

void main() {
  group('GoRouter Auth & Cross-Role Guarding (Story 1.1)', () {
    late FakeAuthRepository fakeAuthRepository;
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({'is_first_time': false});
      fakeAuthRepository = FakeAuthRepository();
      container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
        ],
      );
    });

    tearDown(() {
      fakeAuthRepository.dispose();
      container.dispose();
    });

    testWidgets('redirects unauthenticated access to protected routes to /login',
        (tester) async {
      final router = container.read(goRouterProvider);
      router.go('/mechanic/earnings');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(router.routerDelegate.currentConfiguration.uri.path, '/login');
    });

    testWidgets(
        'redirects authenticated customer away from /login and /mechanic/* to /home',
        (tester) async {
      fakeAuthRepository.currentUser = const AppUser(
        uid: 'cust-1',
        email: 'cust@example.com',
        name: 'Alice Customer',
        role: AppUserRole.customer,
      );

      final router = container.read(goRouterProvider);
      router.go('/mechanic/earnings');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(router.routerDelegate.currentConfiguration.uri.path, '/home');
    });

    testWidgets(
        'redirects authenticated mechanic on /login or /home to /mechanic/home',
        (tester) async {
      fakeAuthRepository.currentUser = const AppUser(
        uid: 'mech-1',
        email: 'mech@example.com',
        name: 'Bob Mechanic',
        role: AppUserRole.mechanic,
      );

      final router = container.read(goRouterProvider);
      router.go('/login');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/mechanic/home',
      );
    });

    testWidgets(
        'authoritative public.profiles.role overrides conflicting currentUser.role and refreshes on profile stream update',
        (tester) async {
      const authUser = AppUser(
        uid: 'user-conflict-1',
        email: 'conflict@example.com',
        name: 'Conflict User',
        role: AppUserRole.mechanic, // Stale/tampered JWT metadata claims mechanic
      );
      final fakeProfileRepo = FakeProfileRepository(
        initialProfile: const UserProfile(
          id: 'user-conflict-1',
          name: 'Conflict User',
          email: 'conflict@example.com',
          phone: '',
          role: AppUserRole.customer, // RLS-verified DB row says customer
        ),
        authRepository: fakeAuthRepository,
      );
      final customContainer = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepo),
          jobRequestsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
      );
      addTearDown(() {
        fakeProfileRepo.dispose();
        customContainer.dispose();
      });

      fakeAuthRepository.currentUser = authUser;
      final router = customContainer.read(goRouterProvider);
      router.go('/mechanic/earnings');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: customContainer,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // DB customer role must override JWT mechanic role and redirect to /home
      expect(router.routerDelegate.currentConfiguration.uri.path, '/home');

      // Server-side/Realtime profile role update to mechanic without authStateChanges firing
      fakeProfileRepo.seedProfile(
        const UserProfile(
          id: 'user-conflict-1',
          name: 'Conflict User',
          email: 'conflict@example.com',
          phone: '',
          role: AppUserRole.mechanic,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/mechanic/home',
      );
    });

    testWidgets(
        '/role-selection allows authenticated role switch and routes unauthenticated taps to /register',
        (tester) async {
      final fakeProfileRepo = FakeProfileRepository(
        authRepository: fakeAuthRepository,
      );
      final customContainer = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepo),
          jobRequestsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
      );
      addTearDown(() {
        fakeProfileRepo.dispose();
        customContainer.dispose();
      });

      final router = customContainer.read(goRouterProvider);
      router.go('/role-selection');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: customContainer,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Unauthenticated user on /role-selection tapping Customer goes to /register
      expect(find.byType(RoleSelectionScreen), findsOneWidget);
      final customerCard = find.text('Customer');
      await tester.ensureVisible(customerCard);
      await tester.pumpAndSettle();
      await tester.tap(customerCard);
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/register');

      // Authenticated user can open /role-selection and switch to Mechanic
      fakeAuthRepository.currentUser = const AppUser(
        uid: 'auth-role-user',
        email: 'role@example.com',
        name: 'Role User',
        role: AppUserRole.customer,
      );
      fakeProfileRepo.seedProfile(
        const UserProfile(
          id: 'auth-role-user',
          name: 'Role User',
          email: 'role@example.com',
          phone: '',
          role: AppUserRole.customer,
        ),
      );
      router.go('/role-selection');
      await tester.pumpAndSettle();

      expect(find.byType(RoleSelectionScreen), findsOneWidget);
      final mechanicCard = find.text('Mechanic');
      await tester.ensureVisible(mechanicCard);
      await tester.pumpAndSettle();
      await tester.tap(mechanicCard);
      await tester.pumpAndSettle();

      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/mechanic/home',
      );
      expect(
        fakeProfileRepo.getProfile('auth-role-user')?.role,
        AppUserRole.mechanic,
      );
    });

    testWidgets(
        '/profile/edit redirects unauthenticated users to /login and permits both authenticated Customer and Mechanic roles',
        (tester) async {
      final fakeProfileRepo = FakeProfileRepository(
        authRepository: fakeAuthRepository,
      );
      final customContainer = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepo),
        ],
      );
      addTearDown(() {
        fakeProfileRepo.dispose();
        customContainer.dispose();
      });

      final router = customContainer.read(goRouterProvider);
      router.go('/profile/edit');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: customContainer,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Unauthenticated user redirected to /login
      expect(router.routerDelegate.currentConfiguration.uri.path, '/login');

      // Authenticated customer can access /profile/edit
      fakeAuthRepository.currentUser = const AppUser(
        uid: 'cust-edit-1',
        email: 'cust-edit@example.com',
        name: 'Customer Editor',
        role: AppUserRole.customer,
      );
      router.go('/profile/edit');
      await tester.pumpAndSettle();
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/profile/edit',
      );
      expect(find.byType(EditProfileScreen), findsOneWidget);

      // Authenticated mechanic can also access /profile/edit
      fakeAuthRepository.currentUser = const AppUser(
        uid: 'mech-edit-1',
        email: 'mech-edit@example.com',
        name: 'Mechanic Editor',
        role: AppUserRole.mechanic,
      );
      router.go('/profile/edit');
      await tester.pumpAndSettle();
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/profile/edit',
      );
      expect(find.byType(EditProfileScreen), findsOneWidget);
    });
  });

  group('OnboardingScreen Persistence & Navigation (Story 1.1)', () {
    testWidgets(
        'completing onboarding sets isFirstTime to false and routes to /login',
        (tester) async {
      SharedPreferences.setMockInitialValues({'is_first_time': true});
      final fakeAuthRepository = FakeAuthRepository();
      final container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
        ],
      );
      addTearDown(() {
        fakeAuthRepository.dispose();
        container.dispose();
      });

      final router = container.read(goRouterProvider);
      router.go('/onboarding');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.text('Find Trusted Mechanics'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Book Appointments'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Track Real-time Status'), findsOneWidget);

      await tester.tap(find.text('Get Started'));
      await tester.pumpAndSettle();

      final storage = await LocalStorageService.init();
      expect(storage.getIsFirstTime(), isFalse);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/login');
    });
  });
}

