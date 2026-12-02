import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const supabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://wjwrocuculmcxgzrffgh.supabase.co',
);
const supabaseAnonKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
  defaultValue: 'sb_publishable_iD5hLEN00ITwroFvQRxixQ_hSt3Oma5',
);
const supabaseAuthCallbackScheme = 'io.supabase.autoease';
const supabaseAuthCallbackHost = 'login-callback';
const _configuredAuthRedirectUrl = String.fromEnvironment(
  'SUPABASE_AUTH_REDIRECT_URL',
);

String? get supabaseAuthRedirectUrl {
  if (_configuredAuthRedirectUrl.isNotEmpty) {
    return _configuredAuthRedirectUrl;
  }
  if (kIsWeb) {
    return null;
  }
  return '$supabaseAuthCallbackScheme://$supabaseAuthCallbackHost/';
}

Future<void>? _rawSupabaseInitFuture;

bool get isSupabaseInitialized {
  try {
    Supabase.instance.client;
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> ensureSupabaseInitialized({
  Duration timeout = const Duration(seconds: 5),
}) async {
  if (isSupabaseInitialized) return;
  try {
    await (_rawSupabaseInitFuture ??= _startSupabaseInit()).timeout(timeout);
  } on TimeoutException catch (e, st) {
    debugPrint('Supabase initialization timed out: $e\n$st');
  } catch (e, st) {
    debugPrint('Supabase initialization failed: $e\n$st');
  }
}

Future<void> _startSupabaseInit() async {
  try {
    await Supabase.initialize(
      url: supabaseUrl,
      anonKey: supabaseAnonKey,
    );
  } catch (e, st) {
    _rawSupabaseInitFuture = null;
    debugPrint('Supabase initialization warning: $e\n$st');
    rethrow;
  }
}
