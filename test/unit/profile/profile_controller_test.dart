import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';
import 'package:auto_ease/src/features/profile/application/profile_controller.dart';
import 'package:auto_ease/src/features/profile/data/profile_repository.dart';
import 'package:auto_ease/src/features/profile/domain/user_profile.dart';

import '../../helpers/create_container.dart';
import '../../helpers/fake_auth_repository.dart';
import '../../helpers/fake_profile_repository.dart';
import '../../helpers/test_data.dart';

void main() {
  group('ProfileController (Story 1.2)', () {
    late FakeAuthRepository fakeAuthRepository;
    late FakeProfileRepository fakeProfileRepository;
    late ProviderContainer container;
    late ProviderSubscription<AsyncValue<UserProfile>> subscription;

    const initialUser = AppUser(
      uid: 'test_user_001',
      email: 'jane@test.com',
      name: 'Jane Test',
      role: AppUserRole.customer,
    );

    setUp(() {
      fakeAuthRepository = FakeAuthRepository(initialUser: initialUser);
      fakeProfileRepository = FakeProfileRepository(
        initialProfile: kTestUserProfile,
        authRepository: fakeAuthRepository,
      );
      container = createContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeAuthRepository),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepository),
        ],
      );
      subscription = container.listen(profileControllerProvider, (_, __) {});
    });

    tearDown(() {
      subscription.close();
      fakeProfileRepository.dispose();
      fakeAuthRepository.dispose();
      container.dispose();
    });

    test('initial state streams authenticated user profile', () async {
      final profile = await container.read(profileControllerProvider.future);

      expect(profile.id, kTestUserProfile.id);
      expect(profile.name, kTestUserProfile.name);
      expect(profile.email, kTestUserProfile.email);
      expect(profile.phone, kTestUserProfile.phone);
      expect(profile.role, AppUserRole.customer);
    });

    test('updateProfile updates name, phone, and avatarUrl and syncs auth metadata',
        () async {
      await container.read(profileControllerProvider.future);

      await container.read(profileControllerProvider.notifier).updateProfile(
            name: 'Jane Updated',
            phone: '+1 555-999-0000',
            avatarUrl: 'https://example.com/jane.png',
          );

      final state = container.read(profileControllerProvider);
      expect(state.hasError, isFalse);
      expect(state.requireValue.name, 'Jane Updated');
      expect(state.requireValue.phone, '+1 555-999-0000');
      expect(state.requireValue.avatarUrl, 'https://example.com/jane.png');

      expect(fakeAuthRepository.lastUpdatedName, 'Jane Updated');
      expect(
        fakeAuthRepository.lastUpdatedAvatarUrl,
        'https://example.com/jane.png',
      );
      expect(fakeAuthRepository.currentUser?.name, 'Jane Updated');
    });

    test(
        'updateProfile updates email and phone without invoking updateUserMetadata',
        () async {
      await container.read(profileControllerProvider.future);

      await container.read(profileControllerProvider.notifier).updateProfile(
            email: 'new@email.com',
            phone: '+1 555-222-4444',
          );

      final profile = container.read(profileControllerProvider);
      expect(profile.requireValue.email, 'new@email.com');
      expect(profile.requireValue.phone, '+1 555-222-4444');
      expect(fakeAuthRepository.updateUserMetadataCallCount, 0);
    });

    test('updateRole updates both profile role and auth user metadata role',
        () async {
      await container.read(profileControllerProvider.future);

      await container
          .read(profileControllerProvider.notifier)
          .updateRole(AppUserRole.mechanic);

      final profile = container.read(profileControllerProvider).requireValue;
      expect(profile.role, AppUserRole.mechanic);
      expect(fakeAuthRepository.lastUpdatedRole, AppUserRole.mechanic);
      expect(fakeAuthRepository.currentUser?.role, AppUserRole.mechanic);
    });

    test(
        'updateRole rolls back profile role and surfaces AsyncError when auth metadata sync fails',
        () async {
      await container.read(profileControllerProvider.future);
      fakeAuthRepository.shouldFail = true;

      await container
          .read(profileControllerProvider.notifier)
          .updateRole(AppUserRole.mechanic);

      final state = container.read(profileControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.valueOrNull?.role, AppUserRole.customer);
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.role,
        AppUserRole.customer,
      );
      expect(fakeAuthRepository.currentUser?.role, AppUserRole.customer);
    });

    test(
        'updateProfile rolls back profile name and retains previous valueOrNull when auth metadata sync fails',
        () async {
      await container.read(profileControllerProvider.future);
      fakeAuthRepository.shouldFail = true;

      await container
          .read(profileControllerProvider.notifier)
          .updateProfile(name: 'Attempted Name Change');

      final state = container.read(profileControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.valueOrNull?.name, kTestUserProfile.name);
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.name,
        kTestUserProfile.name,
      );
    });

    test('toggleNotifications enables and disables notifications', () async {
      await container.read(profileControllerProvider.future);

      await container
          .read(profileControllerProvider.notifier)
          .toggleNotifications(false);
      expect(
        container.read(profileControllerProvider).requireValue.notificationsEnabled,
        isFalse,
      );

      await container
          .read(profileControllerProvider.notifier)
          .toggleNotifications(true);
      expect(
        container.read(profileControllerProvider).requireValue.notificationsEnabled,
        isTrue,
      );
    });

    test('toggleDarkMode enables and disables dark mode', () async {
      await container.read(profileControllerProvider.future);

      await container
          .read(profileControllerProvider.notifier)
          .toggleDarkMode(true);
      expect(
        container.read(profileControllerProvider).requireValue.darkModeEnabled,
        isTrue,
      );

      await container
          .read(profileControllerProvider.notifier)
          .toggleDarkMode(false);
      expect(
        container.read(profileControllerProvider).requireValue.darkModeEnabled,
        isFalse,
      );
    });

    test('surfaces RLS 42501 PostgrestException as AsyncError on unauthorized update',
        () async {
      await container.read(profileControllerProvider.future);

      // Simulate RLS mismatch where authenticated session uid differs from target profile
      fakeProfileRepository.authorizedUid = 'different_user_uid';

      await container
          .read(profileControllerProvider.notifier)
          .updateProfile(name: 'Unauthorized Edit');

      final state = container.read(profileControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.valueOrNull, kTestUserProfile);
      expect(
        state.error,
        isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
      );
    });

    test('logout signs out via AuthRepository and resets profile state',
        () async {
      await container.read(profileControllerProvider.future);

      await container.read(profileControllerProvider.notifier).logout();

      expect(fakeAuthRepository.signOutCalled, isTrue);
      expect(fakeAuthRepository.currentUser, isNull);
      final profile = container.read(profileControllerProvider).requireValue;
      expect(profile.id, isEmpty);
    });

    test(
        'updateProfile surfaces AuthException when session is expired (currentUser is null)',
        () async {
      await container.read(profileControllerProvider.future);
      await fakeAuthRepository.signOut();

      await container
          .read(profileControllerProvider.notifier)
          .updateProfile(name: 'Unauthenticated Edit');

      final state = container.read(profileControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.error, isA<AuthException>());
    });

    test(
        'updateProfile rollback restores phone, email, and null or existing avatarUrl when auth metadata sync fails',
        () async {
      await container.read(profileControllerProvider.future);
      fakeAuthRepository.shouldFail = true;

      await container.read(profileControllerProvider.notifier).updateProfile(
            name: 'Attempted Name',
            email: 'attempted@test.com',
            phone: '+1 555-999-9999',
            avatarUrl: 'https://example.com/new-avatar.png',
          );

      final state = container.read(profileControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.error, isA<AuthException>());
      final persisted = fakeProfileRepository.getProfile('test_user_001')!;
      expect(persisted.name, kTestUserProfile.name);
      expect(persisted.email, kTestUserProfile.email);
      expect(persisted.phone, kTestUserProfile.phone);
      expect(persisted.avatarUrl, isNull);

      // Now verify clearing an existing non-null avatarUrl rolls back to that URL on metadata failure
      fakeAuthRepository.shouldFail = false;
      await container.read(profileControllerProvider.notifier).updateProfile(
            avatarUrl: 'https://example.com/original-avatar.png',
          );
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.avatarUrl,
        'https://example.com/original-avatar.png',
      );

      fakeAuthRepository.shouldFail = true;
      await container.read(profileControllerProvider.notifier).updateProfile(
            avatarUrl: '',
          );

      final clearFailedState = container.read(profileControllerProvider);
      expect(clearFailedState.hasError, isTrue);
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.avatarUrl,
        'https://example.com/original-avatar.png',
      );
    });

    test(
        'queues back-to-back mutations sequentially via _pendingMutation gate without dropping concurrent calls',
        () async {
      await container.read(profileControllerProvider.future);
      final notifier = container.read(profileControllerProvider.notifier);

      final firstGate = Completer<void>();
      fakeProfileRepository.updateGate = firstGate;

      final first = notifier.toggleNotifications(false);
      final second = notifier.toggleDarkMode(true);
      await Future<void>.delayed(Duration.zero);

      // Second mutation must wait behind firstGate rather than mutating concurrently
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.darkModeEnabled,
        isFalse,
      );

      fakeProfileRepository.updateGate = null;
      firstGate.complete();
      await Future.wait([first, second]);

      final profile = container.read(profileControllerProvider).requireValue;
      expect(profile.notificationsEnabled, isFalse);
      expect(profile.darkModeEnabled, isTrue);
    });

    test(
        'logout preserves previous profile on signOut failure, aborts queued mutations on success, and FakeProfileRepository blocks signed-out writes',
        () async {
      await container.read(profileControllerProvider.future);
      final notifier = container.read(profileControllerProvider.notifier);

      // 1. signOut failure surfaces AsyncError while retaining previous profile value
      fakeAuthRepository.shouldFail = true;
      await notifier.logout();
      final failedLogoutState = container.read(profileControllerProvider);
      expect(failedLogoutState.hasError, isTrue);
      expect(failedLogoutState.valueOrNull, kTestUserProfile);
      fakeAuthRepository.shouldFail = false;

      // 2. Successful logout during in-flight + queued mutations aborts both cleanly
      final gate = Completer<void>();
      fakeProfileRepository.updateGate = gate;

      final inFlightToggle = notifier.toggleDarkMode(true);
      final queuedUpdate =
          notifier.updateProfile(name: 'Should Abort After Logout');

      await notifier.logout();
      expect(fakeAuthRepository.signOutCalled, isTrue);
      expect(fakeAuthRepository.currentUser, isNull);
      expect(container.read(profileControllerProvider).requireValue.id, isEmpty);

      fakeProfileRepository.updateGate = null;
      gate.complete();
      await Future.wait([inFlightToggle, queuedUpdate]);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(profileControllerProvider).requireValue.id, isEmpty);
      expect(
        fakeProfileRepository.getProfile('test_user_001')?.name,
        isNot('Should Abort After Logout'),
      );

      // 3. FakeProfileRepository rejects direct writes while signed out with 42501
      await expectLater(
        fakeProfileRepository.updateProfile(
          uid: 'test_user_001',
          name: 'Signed Out Mutation',
        ),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
        ),
      );
    });

    test(
        'switches streamed profile cleanly when authStateChanges transitions directly from User A to User B',
        () async {
      await container.read(profileControllerProvider.future);

      const userBProfile = UserProfile(
        id: 'test_user_002',
        name: 'Bob Mechanic',
        email: 'bob@test.com',
        phone: '+1 555-777-8888',
        role: AppUserRole.mechanic,
      );
      fakeProfileRepository.seedProfile(userBProfile);
      fakeAuthRepository.currentUser = const AppUser(
        uid: 'test_user_002',
        email: 'bob@test.com',
        name: 'Bob Mechanic',
        role: AppUserRole.mechanic,
      );

      await Future<void>.delayed(Duration.zero);
      final switched = await container.read(profileControllerProvider.future);
      expect(switched.id, 'test_user_002');
      expect(switched.name, 'Bob Mechanic');
      expect(switched.role, AppUserRole.mechanic);
    });
  });
}
