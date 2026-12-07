import 'dart:async';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';
import 'package:auto_ease/src/features/profile/data/profile_repository.dart';
import 'package:auto_ease/src/features/profile/domain/user_profile.dart';

part 'profile_controller.g.dart';

@riverpod
class ProfileController extends _$ProfileController {
  int _buildGeneration = 0;
  Future<void>? _pendingMutation;

  @override
  Stream<UserProfile> build() {
    _buildGeneration++;
    _pendingMutation = null;
    final authRepository = ref.watch(authRepositoryProvider);
    final uid = ref.watch(
      authStateChangesProvider.select((authAsync) {
        final user = authAsync.valueOrNull ??
            (authAsync.isLoading ? authRepository.currentUser : null);
        return user?.uid;
      }),
    );

    final authAsync = ref.read(authStateChangesProvider);
    final user = authAsync.valueOrNull ??
        (authAsync.isLoading ? authRepository.currentUser : null);

    if (uid == null || user == null) {
      return Stream.value(
        const UserProfile(
          id: '',
          name: '',
          email: '',
          phone: '',
        ),
      );
    }

    return ref.watch(profileRepositoryProvider).watchProfile(user);
  }

  AppUser? get _currentUser {
    final authAsync = ref.read(authStateChangesProvider);
    return authAsync.valueOrNull ?? ref.read(authRepositoryProvider).currentUser;
  }

  Future<void> _guardMutation(Future<UserProfile> Function() action) async {
    final startGeneration = _buildGeneration;
    final previousPending = _pendingMutation;
    final completer = Completer<void>();
    _pendingMutation = completer.future;

    if (previousPending != null) {
      try {
        await previousPending;
      } catch (_) {}
    }

    if (startGeneration != _buildGeneration) {
      completer.complete();
      if (identical(_pendingMutation, completer.future)) {
        _pendingMutation = null;
      }
      return;
    }

    final previousState = state;
    state = const AsyncLoading<UserProfile>().copyWithPrevious(previousState);
    try {
      final updated = await action();
      if (startGeneration == _buildGeneration) {
        state = AsyncData<UserProfile>(updated);
      }
    } catch (e, st) {
      if (startGeneration == _buildGeneration) {
        state = AsyncError<UserProfile>(e, st).copyWithPrevious(previousState);
      }
    } finally {
      completer.complete();
      if (identical(_pendingMutation, completer.future)) {
        _pendingMutation = null;
      }
    }
  }

  AppUser _requireAuthenticatedUser() {
    final user = _currentUser;
    if (user == null) {
      throw const AuthException('User session expired. Please sign in again.');
    }
    return user;
  }

  Future<void> updateProfile({
    String? name,
    String? email,
    String? phone,
    String? avatarUrl,
  }) async {
    await _guardMutation(() async {
      final previousProfile = state.valueOrNull;
      final user = _requireAuthenticatedUser();
      final updated = await ref.read(profileRepositoryProvider).updateProfile(
            uid: user.uid,
            name: name,
            email: email,
            phone: phone,
            avatarUrl: avatarUrl,
          );
      if (name != null || avatarUrl != null) {
        try {
          await ref.read(authRepositoryProvider).updateUserMetadata(
                name: name,
                avatarUrl: avatarUrl,
              );
        } catch (e, st) {
          if (previousProfile != null && previousProfile.id == user.uid) {
            try {
              await ref.read(profileRepositoryProvider).updateProfile(
                    uid: user.uid,
                    name: previousProfile.name,
                    email: email != null ? previousProfile.email : null,
                    phone: previousProfile.phone,
                    avatarUrl: previousProfile.avatarUrl ?? '',
                  );
              await Future<void>.delayed(Duration.zero);
            } catch (_) {
              // Best-effort rollback if network dropped completely
            }
          }
          Error.throwWithStackTrace(e, st);
        }
      }
      return updated;
    });
  }

  Future<void> toggleNotifications(bool enabled) async {
    await _guardMutation(() async {
      final user = _requireAuthenticatedUser();
      return await ref.read(profileRepositoryProvider).updateProfile(
            uid: user.uid,
            notificationsEnabled: enabled,
          );
    });
  }

  Future<void> toggleDarkMode(bool enabled) async {
    await _guardMutation(() async {
      final user = _requireAuthenticatedUser();
      return await ref.read(profileRepositoryProvider).updateProfile(
            uid: user.uid,
            darkModeEnabled: enabled,
          );
    });
  }

  Future<void> updateRole(AppUserRole role) async {
    await _guardMutation(() async {
      final previousProfileRole = state.valueOrNull?.role;
      final user = _requireAuthenticatedUser();
      final previousRole = previousProfileRole ?? user.role;
      final updated = await ref.read(profileRepositoryProvider).updateProfile(
            uid: user.uid,
            role: role,
          );
      try {
        await ref.read(authRepositoryProvider).updateUserMetadata(role: role);
      } catch (e, st) {
        try {
          await ref.read(profileRepositoryProvider).updateProfile(
                uid: user.uid,
                role: previousRole,
              );
          await Future<void>.delayed(Duration.zero);
        } catch (_) {
          // Best-effort rollback if network dropped completely
        }
        Error.throwWithStackTrace(e, st);
      }
      return updated;
    });
  }

  Future<void> logout() async {
    final previousState = state;
    _buildGeneration++;
    _pendingMutation = null;
    final logoutGeneration = _buildGeneration;
    state = const AsyncLoading<UserProfile>().copyWithPrevious(previousState);
    try {
      await ref.read(authRepositoryProvider).signOut();
      await Future<void>.delayed(Duration.zero);
      if (logoutGeneration == _buildGeneration ||
          ref.read(authRepositoryProvider).currentUser == null) {
        state = const AsyncData<UserProfile>(
          UserProfile(
            id: '',
            name: '',
            email: '',
            phone: '',
          ),
        );
      }
    } catch (e, st) {
      state = AsyncError<UserProfile>(e, st).copyWithPrevious(previousState);
    }
  }
}
