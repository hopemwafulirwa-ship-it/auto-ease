import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:auto_ease/src/common/supabase_config.dart';
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';
import 'package:auto_ease/src/features/profile/domain/user_profile.dart';

class _FakePostgrestFilterBuilder extends Fake
    implements PostgrestFilterBuilder<dynamic> {
  final Object? errorToThrow;
  _FakePostgrestFilterBuilder({this.errorToThrow});

  @override
  Future<S> then<S>(
    FutureOr<S> Function(dynamic value) onValue, {
    Function? onError,
  }) async {
    if (errorToThrow != null) {
      if (onError != null) {
        if (onError is Function(Object, StackTrace)) {
          return await onError(errorToThrow!, StackTrace.current);
        }
        return await onError(errorToThrow!);
      }
      throw errorToThrow!;
    }
    return await onValue(null);
  }
}

class _FakePostgrestMaybeSingleTransformBuilder extends Fake
    implements PostgrestTransformBuilder<Map<String, dynamic>?> {
  final Map<String, dynamic>? rowToReturn;
  final Object? errorToThrow;

  _FakePostgrestMaybeSingleTransformBuilder({
    this.rowToReturn,
    this.errorToThrow,
  });

  @override
  Future<R> then<R>(
    FutureOr<R> Function(Map<String, dynamic>? value) onValue, {
    Function? onError,
  }) {
    final future = errorToThrow != null
        ? Future<Map<String, dynamic>?>.error(errorToThrow!)
        : Future<Map<String, dynamic>?>.value(rowToReturn);
    return future.then(onValue, onError: onError);
  }
}

// ignore: must_be_immutable
class _FakePostgrestSelectFilterBuilder extends Fake
    implements PostgrestFilterBuilder<List<Map<String, dynamic>>> {
  final Map<String, Map<String, dynamic>> rowsById;
  final Object? selectError;
  String? filteredColumn;
  Object? filteredValue;

  _FakePostgrestSelectFilterBuilder({
    required this.rowsById,
    this.selectError,
  });

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> eq(
    String column,
    Object value,
  ) {
    filteredColumn = column;
    filteredValue = value;
    return this;
  }

  @override
  PostgrestTransformBuilder<Map<String, dynamic>?> maybeSingle() {
    final row = filteredColumn == 'id' && filteredValue is String
        ? rowsById[filteredValue as String]
        : null;
    return _FakePostgrestMaybeSingleTransformBuilder(
      rowToReturn: row,
      errorToThrow: selectError,
    );
  }
}

// ignore: must_be_immutable
class _FakeSupabaseQueryBuilder extends Fake implements SupabaseQueryBuilder {
  final bool Function() hasActiveSession;
  Map<String, dynamic>? lastUpsertedValues;
  Object? upsertError;
  Object? selectError;
  final Map<String, Map<String, dynamic>> seededRows = {};
  _FakePostgrestSelectFilterBuilder? lastSelectBuilder;

  _FakeSupabaseQueryBuilder({required this.hasActiveSession});

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> select([
    String columns = '*',
  ]) {
    lastSelectBuilder = _FakePostgrestSelectFilterBuilder(
      rowsById: seededRows,
      selectError: selectError,
    );
    return lastSelectBuilder!;
  }

  @override
  PostgrestFilterBuilder<dynamic> upsert(
    Object values, {
    String? onConflict,
    bool ignoreDuplicates = false,
    bool defaultToNull = true,
  }) {
    if (!hasActiveSession()) {
      return _FakePostgrestFilterBuilder(
        errorToThrow: const PostgrestException(
          message:
              'new row violates row-level security policy for table "profiles"',
          code: '42501',
        ),
      );
    }
    if (values is Map<String, dynamic>) {
      lastUpsertedValues = Map<String, dynamic>.from(values);
    }
    return _FakePostgrestFilterBuilder(errorToThrow: upsertError);
  }
}

class _FakeGoTrueClient extends Fake implements GoTrueClient {
  Object? errorToThrow;
  AuthResponse responseToReturn = AuthResponse();
  Session? activeSession;
  UserAttributes? lastUpdatedAttributes;
  String? lastSignUpEmailRedirectTo;
  String? lastResetPasswordEmail;
  String? lastResetPasswordRedirectTo;
  bool signOutCalled = false;
  final StreamController<AuthState> authStateController =
      StreamController<AuthState>.broadcast();

  @override
  Session? get currentSession => activeSession;

  @override
  Stream<AuthState> get onAuthStateChange => authStateController.stream;

  @override
  Future<UserResponse> updateUser(
    UserAttributes attributes, {
    String? emailRedirectTo,
  }) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    lastUpdatedAttributes = attributes;
    return UserResponse.fromJson({
      'id': 'user-123',
      'app_metadata': <String, dynamic>{},
      'user_metadata': attributes.data ?? <String, dynamic>{},
      'aud': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
    });
  }

  @override
  Future<AuthResponse> signUp({
    String? email,
    String? phone,
    required String password,
    String? emailRedirectTo,
    Map<String, dynamic>? data,
    String? captchaToken,
    OtpChannel channel = OtpChannel.sms,
  }) async {
    lastSignUpEmailRedirectTo = emailRedirectTo;
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    activeSession = responseToReturn.session;
    return responseToReturn;
  }

  @override
  Future<void> resetPasswordForEmail(
    String email, {
    String? redirectTo,
    String? captchaToken,
  }) async {
    lastResetPasswordEmail = email;
    lastResetPasswordRedirectTo = redirectTo;
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
  }

  @override
  Future<AuthResponse> signInWithPassword({
    String? email,
    String? phone,
    required String password,
    String? captchaToken,
  }) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    activeSession = responseToReturn.session;
    return responseToReturn;
  }

  @override
  Future<void> signOut({SignOutScope scope = SignOutScope.local}) async {
    signOutCalled = true;
    activeSession = null;
  }
}

class _FakeSupabaseClient extends Fake implements SupabaseClient {
  final _FakeGoTrueClient _auth = _FakeGoTrueClient();
  late final _FakeSupabaseQueryBuilder _profilesBuilder =
      _FakeSupabaseQueryBuilder(
    hasActiveSession: () => _auth.currentSession != null,
  );
  String? lastQueriedTable;

  @override
  GoTrueClient get auth => _auth;

  @override
  SupabaseQueryBuilder from(String table) {
    lastQueriedTable = table;
    return _profilesBuilder;
  }
}

void main() {
  group('AppUser & Profile Serialization (Story 1.1)', () {
    test('AppUser.fromSupabaseUser maps customer role by default', () {
      const supabaseUser = User(
        id: 'user-123',
        appMetadata: {},
        userMetadata: {'name': 'Alice Customer'},
        aud: 'authenticated',
        email: 'alice@example.com',
        createdAt: '2026-01-01T00:00:00Z',
      );

      final appUser = AppUser.fromSupabaseUser(supabaseUser);

      expect(appUser.uid, 'user-123');
      expect(appUser.email, 'alice@example.com');
      expect(appUser.name, 'Alice Customer');
      expect(appUser.role, AppUserRole.customer);
      expect(
        appUser.copyWith(role: AppUserRole.mechanic).role,
        AppUserRole.mechanic,
      );
    });

    test('AppUser.fromSupabaseUser maps mechanic role from userMetadata', () {
      const supabaseUser = User(
        id: 'mech-456',
        appMetadata: {},
        userMetadata: {'full_name': 'Bob Mechanic', 'role': 'mechanic'},
        aud: 'authenticated',
        email: 'bob@example.com',
        createdAt: '2026-01-01T00:00:00Z',
      );

      final appUser = AppUser.fromSupabaseUser(supabaseUser);

      expect(appUser.uid, 'mech-456');
      expect(appUser.email, 'bob@example.com');
      expect(appUser.name, 'Bob Mechanic');
      expect(appUser.role, AppUserRole.mechanic);
    });

    test('AppUser.fromJson and toJson preserve both name and full_name keys',
        () {
      final json = {
        'id': 'user-789',
        'email': 'charlie@example.com',
        'full_name': 'Charlie Tech',
        'role': 'mechanic',
      };

      final appUser = AppUser.fromJson(json);
      expect(appUser.uid, 'user-789');
      expect(appUser.email, 'charlie@example.com');
      expect(appUser.name, 'Charlie Tech');
      expect(appUser.role, AppUserRole.mechanic);

      final serialized = appUser.toJson();
      expect(serialized['id'], 'user-789');
      expect(serialized['email'], 'charlie@example.com');
      expect(serialized['name'], 'Charlie Tech');
      expect(serialized['full_name'], 'Charlie Tech');
      expect(serialized['role'], 'mechanic');
    });

    test(
        'UserProfile.fromJson accepts either full_name or name and supports ==',
        () {
      final fromNameKey = UserProfile.fromJson({
        'id': 'u1',
        'name': 'Name From Auth',
        'email': 'auth@example.com',
      });
      expect(fromNameKey.name, 'Name From Auth');
      expect(fromNameKey.email, 'auth@example.com');

      final fromFullNameKey = UserProfile.fromJson({
        'id': 'u1',
        'full_name': 'Name From Auth',
        'email': 'auth@example.com',
      });
      expect(fromFullNameKey, equals(fromNameKey));
      expect(fromFullNameKey.hashCode, equals(fromNameKey.hashCode));
    });
  });

  group('AuthRepository behavior & error handling', () {
    late _FakeSupabaseClient fakeSupabase;
    late AuthRepository repository;

    setUp(() {
      fakeSupabase = _FakeSupabaseClient();
      repository = AuthRepository(fakeSupabase);
    });

    tearDown(() {
      fakeSupabase._auth.authStateController.close();
    });

    test(
        'signUpWithEmailAndPassword upserts profiles record when user and session are returned',
        () async {
      const createdUser = User(
        id: 'user-999',
        appMetadata: {},
        userMetadata: {
          'name': 'Maya Mechanic',
          'full_name': 'Maya Mechanic',
          'role': 'mechanic',
          'avatar_url': 'https://example.com/maya.png',
        },
        aud: 'authenticated',
        email: 'maya@example.com',
        createdAt: '2026-01-01T00:00:00Z',
      );
      fakeSupabase._auth.responseToReturn = AuthResponse(
        user: createdUser,
        session: Session(
          accessToken: 'token-999',
          tokenType: 'bearer',
          user: createdUser,
        ),
      );

      final result = await repository.signUpWithEmailAndPassword(
        email: 'maya@example.com',
        password: 'password123',
        name: 'Maya Mechanic',
        role: AppUserRole.mechanic,
      );

      expect(result, SignUpResult.signedIn);
      expect(
        fakeSupabase._auth.lastSignUpEmailRedirectTo,
        supabaseAuthRedirectUrl,
      );
      expect(fakeSupabase.lastQueriedTable, 'profiles');
      expect(fakeSupabase._profilesBuilder.lastUpsertedValues, {
        'id': 'user-999',
        'email': 'maya@example.com',
        'name': 'Maya Mechanic',
        'full_name': 'Maya Mechanic',
        'role': 'mechanic',
        'avatar_url': 'https://example.com/maya.png',
      });
    });

    test(
        'signUpWithEmailAndPassword skips client profiles upsert when session is null so email-confirmation sign-ups do not fail RLS',
        () async {
      const pendingUser = User(
        id: 'user-pending-1',
        appMetadata: {},
        userMetadata: {
          'name': 'Pending User',
          'full_name': 'Pending User',
          'role': 'customer',
        },
        aud: 'authenticated',
        email: 'pending@example.com',
        createdAt: '2026-01-01T00:00:00Z',
      );
      fakeSupabase._auth.responseToReturn = AuthResponse(
        user: pendingUser,
        session: null,
      );

      final result = await repository.signUpWithEmailAndPassword(
        email: 'pending@example.com',
        password: 'password123',
        name: 'Pending User',
      );

      expect(result, SignUpResult.emailConfirmationRequired);
      expect(fakeSupabase.lastQueriedTable, isNull);
      expect(fakeSupabase._profilesBuilder.lastUpsertedValues, isNull);
    });

    test(
        'signUpWithEmailAndPassword throws when session is null and user identities list is empty',
        () async {
      const duplicateUser = User(
        id: 'user-dup-1',
        appMetadata: {},
        userMetadata: {'role': 'customer'},
        aud: 'authenticated',
        email: 'existing@example.com',
        createdAt: '2026-01-01T00:00:00Z',
        identities: [],
      );
      fakeSupabase._auth.responseToReturn = AuthResponse(
        user: duplicateUser,
        session: null,
      );

      await expectLater(
        repository.signUpWithEmailAndPassword(
          email: 'existing@example.com',
          password: 'password123',
          name: 'Existing User',
        ),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e
                    .toString()
                    .contains('An account with this email already exists'),
          ),
        ),
      );
    });

    test('signUpWithEmailAndPassword throws when response user is null',
        () async {
      fakeSupabase._auth.responseToReturn = AuthResponse(
        user: null,
        session: null,
      );

      await expectLater(
        repository.signUpWithEmailAndPassword(
          email: 'nobody@example.com',
          password: 'password123',
        ),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e.toString().contains('Sign up failed. Please try again.'),
          ),
        ),
      );
    });

    test(
        'fetchUserProfile reads public.profiles by id (profiles_select_authenticated) and returns null on missing row or error',
        () async {
      fakeSupabase._profilesBuilder.seededRows['mech-777'] = {
        'id': 'mech-777',
        'email': 'mech777@example.com',
        'full_name': 'Master Mechanic',
        'role': 'mechanic',
      };

      final fetched = await repository.fetchUserProfile('mech-777');
      expect(fakeSupabase.lastQueriedTable, 'profiles');
      expect(fakeSupabase._profilesBuilder.lastSelectBuilder?.filteredColumn,
          'id');
      expect(
        fakeSupabase._profilesBuilder.lastSelectBuilder?.filteredValue,
        'mech-777',
      );
      expect(fetched?.uid, 'mech-777');
      expect(fetched?.name, 'Master Mechanic');
      expect(fetched?.role, AppUserRole.mechanic);

      final missing = await repository.fetchUserProfile('nonexistent');
      expect(missing, isNull);

      fakeSupabase._profilesBuilder.selectError = const PostgrestException(
        message: 'permission denied for table profiles',
        code: '42501',
      );
      final denied = await repository.fetchUserProfile('mech-777');
      expect(denied, isNull);
    });

    test(
        'signUpWithEmailAndPassword throws and signs out when profiles upsert fails with PostgrestException',
        () async {
      const createdUser = User(
        id: 'user-999',
        appMetadata: {},
        userMetadata: {'role': 'customer'},
        aud: 'authenticated',
        email: 'maya@example.com',
        createdAt: '2026-01-01T00:00:00Z',
      );
      fakeSupabase._auth.responseToReturn = AuthResponse(
        user: createdUser,
        session: Session(
          accessToken: 'token',
          tokenType: 'bearer',
          user: createdUser,
        ),
      );
      fakeSupabase._profilesBuilder.upsertError = const PostgrestException(
        message: 'new row violates row-level security policy',
        code: '42501',
      );

      await expectLater(
        repository.signUpWithEmailAndPassword(
          email: 'maya@example.com',
          password: 'password123',
          name: 'Maya',
        ),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e.toString().contains(
                    'Failed to save user profile: new row violates row-level security policy'),
          ),
        ),
      );
      expect(fakeSupabase._auth.signOutCalled, isTrue);
    });

    test(
        'authStateChanges deduplicates identical user emissions on tokenRefreshed',
        () async {
      const user = User(
        id: 'u-1',
        appMetadata: {},
        userMetadata: {'name': 'Alice', 'role': 'customer'},
        aud: 'authenticated',
        email: 'alice@example.com',
        createdAt: '2026-01-01T00:00:00Z',
      );
      final session = Session(
        accessToken: 'token-1',
        tokenType: 'bearer',
        user: user,
      );
      final refreshedSession = Session(
        accessToken: 'token-2',
        tokenType: 'bearer',
        user: user,
      );

      final emissions = <AppUser?>[];
      final sub = repository.authStateChanges().listen(emissions.add);
      await Future<void>.delayed(Duration.zero);

      fakeSupabase._auth.authStateController
          .add(AuthState(AuthChangeEvent.signedIn, session));
      fakeSupabase._auth.authStateController
          .add(AuthState(AuthChangeEvent.tokenRefreshed, refreshedSession));
      fakeSupabase._auth.authStateController
          .add(const AuthState(AuthChangeEvent.signedOut, null));
      await Future<void>.delayed(Duration.zero);

      expect(emissions.length, 2);
      expect(emissions[0]?.uid, 'u-1');
      expect(emissions[1], isNull);

      await sub.cancel();
    });

    test(
        'signUpWithEmailAndPassword maps AuthException with SocketException to friendly message',
        () async {
      fakeSupabase._auth.errorToThrow = const AuthException(
        "ClientException with SocketException: Failed host lookup: 'wjwrocuculmcxgzrffgh.supabase.co' (OS Error: No address associated with hostname, errno = 7)",
      );

      await expectLater(
        repository.signUpWithEmailAndPassword(
          email: 'user@example.com',
          password: 'password123',
          name: 'Kagami Hope',
        ),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e.toString().contains(
                    'Unable to connect to the server. Please check your internet connection and try again.'),
          ),
        ),
      );
    });

    test(
        'signUpWithEmailAndPassword maps generic ClientException / SocketException to friendly message',
        () async {
      fakeSupabase._auth.errorToThrow = Exception(
        "ClientException with SocketException: Failed host lookup: 'wjwrocuculmcxgzrffgh.supabase.co'",
      );

      await expectLater(
        repository.signUpWithEmailAndPassword(
          email: 'user@example.com',
          password: 'password123',
        ),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e.toString().contains(
                    'Unable to connect to the server. Please check your internet connection and try again.'),
          ),
        ),
      );
    });

    test('signInWithEmailAndPassword maps network errors to friendly message',
        () async {
      fakeSupabase._auth.errorToThrow = AuthRetryableFetchException(
        message: 'SocketException: Network is unreachable',
      );

      await expectLater(
        repository.signInWithEmailAndPassword(
            'user@example.com', 'password123'),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e.toString().contains(
                    'Unable to connect to the server. Please check your internet connection and try again.'),
          ),
        ),
      );
    });

    test(
        'updateUserMetadata synchronizes name, full_name, role, and avatar_url in Supabase Auth',
        () async {
      await repository.updateUserMetadata(
        name: 'Jane Mechanic',
        role: AppUserRole.mechanic,
        avatarUrl: 'https://example.com/jane.png',
      );

      expect(fakeSupabase._auth.lastUpdatedAttributes?.data, {
        'name': 'Jane Mechanic',
        'full_name': 'Jane Mechanic',
        'role': 'mechanic',
        'avatar_url': 'https://example.com/jane.png',
      });
    });

    test(
        'updateUserMetadata clears avatar_url to null when empty string is passed',
        () async {
      await repository.updateUserMetadata(avatarUrl: '');

      expect(fakeSupabase._auth.lastUpdatedAttributes?.data, {
        'avatar_url': null,
      });
    });

    test(
        'updateUserMetadata preserves AuthException type, maps real network errors to kNetworkErrorMessage, and maps unexpected errors to fallback message',
        () async {
      fakeSupabase._auth.errorToThrow =
          const AuthException('Token expired', statusCode: '401');

      await expectLater(
        repository.updateUserMetadata(name: 'Jane'),
        throwsA(
          isA<AuthException>()
              .having((e) => e.message, 'message', 'Token expired'),
        ),
      );

      fakeSupabase._auth.errorToThrow = AuthRetryableFetchException(
        message: 'SocketException: Network is unreachable',
      );

      await expectLater(
        repository.updateUserMetadata(name: 'Jane'),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            AuthRepository.kNetworkErrorMessage,
          ),
        ),
      );

      fakeSupabase._auth.errorToThrow = Exception(
        "ClientException with SocketException: Failed host lookup: 'example.supabase.co'",
      );

      await expectLater(
        repository.updateUserMetadata(name: 'Jane'),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            AuthRepository.kNetworkErrorMessage,
          ),
        ),
      );

      fakeSupabase._auth.errorToThrow = Exception('Unexpected internal crash');

      await expectLater(
        repository.updateUserMetadata(name: 'Jane'),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            'Failed to update user metadata',
          ),
        ),
      );
    });

    test('resetPasswordForEmail delegates email and redirectTo to Supabase Auth',
        () async {
      await repository.resetPasswordForEmail('user@example.com');

      expect(fakeSupabase._auth.lastResetPasswordEmail, 'user@example.com');
      expect(
        fakeSupabase._auth.lastResetPasswordRedirectTo,
        supabaseAuthRedirectUrl,
      );
    });

    test(
        'resetPasswordForEmail maps AuthException and network errors consistently',
        () async {
      fakeSupabase._auth.errorToThrow =
          const AuthException('Email rate limit exceeded');

      await expectLater(
        repository.resetPasswordForEmail('user@example.com'),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e.toString().contains('Email rate limit exceeded'),
          ),
        ),
      );

      fakeSupabase._auth.errorToThrow = AuthRetryableFetchException(
        message: 'SocketException: Network is unreachable',
      );

      await expectLater(
        repository.resetPasswordForEmail('user@example.com'),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e.toString().contains(AuthRepository.kNetworkErrorMessage),
          ),
        ),
      );
    });
  });
}
