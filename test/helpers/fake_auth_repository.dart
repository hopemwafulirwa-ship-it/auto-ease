import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';

class FakeAuthRepository implements AuthRepository {
  final _authStateController = StreamController<AppUser?>.broadcast();
  AppUser? _currentUser;
  bool shouldFail = false;
  bool requireEmailConfirmation = false;
  String failureMessage = 'Authentication failed';

  String? lastSignInEmail;
  String? lastSignInPassword;
  String? lastSignUpEmail;
  String? lastSignUpPassword;
  String? lastSignUpName;
  AppUserRole? lastSignUpRole;
  String? lastUpdatedName;
  AppUserRole? lastUpdatedRole;
  String? lastUpdatedAvatarUrl;
  String? lastResetPasswordEmail;
  int updateUserMetadataCallCount = 0;
  bool signOutCalled = false;

  FakeAuthRepository({AppUser? initialUser}) : _currentUser = initialUser;

  set currentUser(AppUser? user) {
    _currentUser = user;
    if (!_authStateController.isClosed) {
      _authStateController.add(user);
    }
  }

  @override
  AppUser? get currentUser => _currentUser;

  @override
  Stream<AppUser?> authStateChanges() =>
      _authStateController.stream.distinct();

  @override
  Future<void> signInWithEmailAndPassword(String email, String password) async {
    if (shouldFail) {
      throw Exception(failureMessage);
    }
    lastSignInEmail = email;
    lastSignInPassword = password;
    _currentUser = AppUser(
      uid: 'uid-1',
      email: email,
      name: 'Test User',
      role: _currentUser?.role ?? AppUserRole.customer,
    );
    if (!_authStateController.isClosed) {
      _authStateController.add(_currentUser);
    }
  }

  @override
  Future<SignUpResult> signUpWithEmailAndPassword({
    required String email,
    required String password,
    String? name,
    AppUserRole role = AppUserRole.customer,
  }) async {
    if (shouldFail) {
      throw Exception(failureMessage);
    }
    lastSignUpEmail = email;
    lastSignUpPassword = password;
    lastSignUpName = name;
    lastSignUpRole = role;
    if (requireEmailConfirmation) {
      return SignUpResult.emailConfirmationRequired;
    }
    _currentUser = AppUser(
      uid: 'uid-2',
      email: email,
      name: name,
      role: role,
    );
    if (!_authStateController.isClosed) {
      _authStateController.add(_currentUser);
    }
    return SignUpResult.signedIn;
  }

  @override
  Future<AppUser?> fetchUserProfile(String id) async => _currentUser;

  @override
  Future<void> updateUserMetadata({
    String? name,
    AppUserRole? role,
    String? avatarUrl,
  }) async {
    updateUserMetadataCallCount++;
    if (shouldFail) {
      throw AuthException(failureMessage);
    }
    final current = _currentUser;
    if (current == null) {
      throw const AuthException('Auth session missing!');
    }
    lastUpdatedName = name;
    lastUpdatedRole = role;
    lastUpdatedAvatarUrl = avatarUrl;

    _currentUser = current.copyWith(
      name: name ?? current.name,
      role: role ?? current.role,
    );
    if (!_authStateController.isClosed) {
      _authStateController.add(_currentUser);
    }
  }

  @override
  Future<void> resetPasswordForEmail(String email) async {
    if (shouldFail) {
      throw Exception(failureMessage);
    }
    lastResetPasswordEmail = email;
  }

  @override
  Future<void> signOut() async {
    if (shouldFail) {
      throw Exception(failureMessage);
    }
    signOutCalled = true;
    _currentUser = null;
    if (!_authStateController.isClosed) {
      _authStateController.add(null);
    }
  }

  void dispose() {
    if (!_authStateController.isClosed) {
      _authStateController.close();
    }
  }
}
