import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';
import 'package:auto_ease/src/common/supabase_client_provider.dart';
import 'package:auto_ease/src/common/supabase_config.dart';

part 'auth_repository.g.dart';

class AuthRepository {
  static const String kNetworkErrorMessage =
      'Unable to connect to the server. Please check your internet connection and try again.';

  final SupabaseClient? _injectedSupabase;
  Completer<SupabaseClient>? _clientReadyCompleter;
  AuthRepository([this._injectedSupabase]);

  SupabaseClient? get _supabaseOrNull {
    if (_injectedSupabase != null) return _injectedSupabase;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  Future<SupabaseClient> _requireClient() async {
    var client = _supabaseOrNull;
    if (client == null) {
      await ensureSupabaseInitialized();
      client = _supabaseOrNull;
    }
    if (client == null) {
      throw Exception(kNetworkErrorMessage);
    }
    if (_clientReadyCompleter != null && !_clientReadyCompleter!.isCompleted) {
      _clientReadyCompleter!.complete(client);
    }
    return client;
  }

  Stream<AppUser?> authStateChanges() async* {
    var client = _supabaseOrNull;
    if (client == null) {
      await ensureSupabaseInitialized();
      client = _supabaseOrNull;
    }
    client ??= await (_clientReadyCompleter ??= Completer<SupabaseClient>())
        .future;
    yield* client.auth.onAuthStateChange.map((data) {
      final user = data.session?.user;
      return user != null ? AppUser.fromSupabaseUser(user) : null;
    }).distinct();
  }

  AppUser? get currentUser {
    final client = _supabaseOrNull;
    if (client == null) return null;
    final user = client.auth.currentUser;
    return user != null ? AppUser.fromSupabaseUser(user) : null;
  }

  Future<void> signInWithEmailAndPassword(String email, String password) async {
    try {
      final client = await _requireClient();
      await client.auth.signInWithPassword(email: email, password: password);
    } on AuthException catch (e) {
      throw _handleAuthException(e);
    } catch (e) {
      if (_isNetworkError(e)) {
        throw Exception(kNetworkErrorMessage);
      }
      throw Exception('An unexpected error occurred during sign in');
    }
  }

  Future<SignUpResult> signUpWithEmailAndPassword({
    required String email,
    required String password,
    String? name,
    AppUserRole role = AppUserRole.customer,
  }) async {
    try {
      final client = await _requireClient();
      final response = await client.auth.signUp(
        email: email,
        password: password,
        emailRedirectTo: supabaseAuthRedirectUrl,
        data: {
          if (name != null) 'name': name,
          if (name != null) 'full_name': name,
          'role': role.name,
        },
      );

      final user = response.user;
      if (user == null) {
        throw Exception('Sign up failed. Please try again.');
      }

      if (response.session == null) {
        // Supabase anti-enumeration duplicate signup returns HTTP 200 with
        // session == null and an explicit empty identities list.
        final identities = user.identities;
        if (identities != null && identities.isEmpty) {
          throw Exception('An account with this email already exists');
        }
        // When response.session == null (email confirmation enabled),
        // public.handle_new_user() seeds public.profiles server-side so
        // unauthenticated anon upserts do not fail RLS (42501).
        return SignUpResult.emailConfirmationRequired;
      }

      // Persist corresponding record in profiles table with role metadata.
      try {
        await client.from('profiles').upsert({
          'id': user.id,
          'email': email,
          'name': name,
          'full_name': name,
          'role': role.name,
          'avatar_url': user.userMetadata?['avatar_url'],
        });
      } on PostgrestException catch (e) {
        debugPrint('Error creating profile: $e');
        if (response.session != null) {
          try {
            await client.auth.signOut();
          } catch (_) {}
        }
        throw Exception('Failed to save user profile: ${e.message}');
      } catch (e) {
        debugPrint('Error creating profile: $e');
        if (response.session != null) {
          try {
            await client.auth.signOut();
          } catch (_) {}
        }
        if (_isNetworkError(e)) {
          throw Exception(kNetworkErrorMessage);
        }
        throw Exception('Failed to save user profile');
      }

      return SignUpResult.signedIn;
    } on AuthException catch (e) {
      throw _handleAuthException(e);
    } on Exception catch (e) {
      if (_isNetworkError(e)) {
        throw Exception(kNetworkErrorMessage);
      }
      rethrow;
    } catch (e) {
      if (_isNetworkError(e)) {
        throw Exception(kNetworkErrorMessage);
      }
      throw Exception('An unexpected error occurred during sign up');
    }
  }

  bool _isNetworkError(Object e) {
    if (e is AuthRetryableFetchException) return true;
    final msg = e.toString();
    return msg.contains('SocketException') ||
        msg.contains('ClientException') ||
        msg.contains('Failed host lookup') ||
        msg.contains('Network is unreachable') ||
        msg.contains('Connection refused') ||
        msg.contains('Connection timed out');
  }

  Exception _handleAuthException(AuthException e) {
    if (_isNetworkError(e)) {
      return Exception(kNetworkErrorMessage);
    }
    if (e.message.contains('Invalid login credentials')) {
      return Exception('Invalid email or password');
    }
    if (e.message.contains('User already registered')) {
      return Exception('An account with this email already exists');
    }
    if (e.message.contains('Email not confirmed')) {
      return Exception('Please confirm your email address');
    }
    return Exception(e.message);
  }

  Future<AppUser?> fetchUserProfile(String id) async {
    try {
      final client = await _requireClient();
      final data =
          await client.from('profiles').select().eq('id', id).maybeSingle();
      return data != null ? AppUser.fromJson(data) : null;
    } catch (e) {
      debugPrint('Error fetching user profile: $e');
      return null;
    }
  }

  Future<void> updateUserMetadata({
    String? name,
    AppUserRole? role,
    String? avatarUrl,
  }) async {
    try {
      final client = await _requireClient();
      await client.auth.updateUser(
        UserAttributes(
          data: {
            if (name != null) 'name': name,
            if (name != null) 'full_name': name,
            if (role != null) 'role': role.name,
            if (avatarUrl != null)
              'avatar_url': avatarUrl.isEmpty ? null : avatarUrl,
          },
        ),
      );
    } on AuthException catch (e, st) {
      if (_isNetworkError(e)) {
        Error.throwWithStackTrace(
          const AuthException(kNetworkErrorMessage),
          st,
        );
      }
      Error.throwWithStackTrace(e, st);
    } catch (e, st) {
      if (_isNetworkError(e) ||
          e.toString().contains(kNetworkErrorMessage)) {
        Error.throwWithStackTrace(
          const AuthException(kNetworkErrorMessage),
          st,
        );
      }
      Error.throwWithStackTrace(
        const AuthException('Failed to update user metadata'),
        st,
      );
    }
  }

  Future<void> resetPasswordForEmail(String email) async {
    try {
      final client = await _requireClient();
      await client.auth.resetPasswordForEmail(
        email,
        redirectTo: supabaseAuthRedirectUrl,
      );
    } on AuthException catch (e) {
      throw _handleAuthException(e);
    } catch (e) {
      if (_isNetworkError(e)) {
        throw Exception(kNetworkErrorMessage);
      }
      throw Exception(
        'An unexpected error occurred while sending the reset link',
      );
    }
  }

  Future<void> signOut() async {
    try {
      final client = await _requireClient();
      await client.auth.signOut();
    } catch (e) {
      if (_isNetworkError(e)) {
        throw Exception(kNetworkErrorMessage);
      }
      throw Exception('Error signing out');
    }
  }
}

@Riverpod(keepAlive: true)
AuthRepository authRepository(Ref ref) {
  if (isSupabaseInitialized) {
    final supabase = ref.watch(supabaseClientProvider);
    return AuthRepository(supabase);
  }
  return AuthRepository();
}

@Riverpod(keepAlive: true)
Stream<AppUser?> authStateChanges(Ref ref) {
  final authRepository = ref.watch(authRepositoryProvider);
  return authRepository.authStateChanges();
}
