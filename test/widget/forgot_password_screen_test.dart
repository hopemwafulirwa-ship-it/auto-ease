import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/presentation/forgot_password_screen.dart';

import '../helpers/fake_auth_repository.dart';

void main() {
  group('ForgotPasswordScreen Widget Tests', () {
    late FakeAuthRepository fakeRepo;

    setUp(() {
      fakeRepo = FakeAuthRepository();
    });

    tearDown(() {
      fakeRepo.dispose();
    });

    Widget buildSubject() {
      return ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
        child: const MaterialApp(
          home: ForgotPasswordScreen(),
        ),
      );
    }

    testWidgets('displays validation errors for empty and invalid emails',
        (tester) async {
      await tester.pumpWidget(buildSubject());
      await tester.pumpAndSettle();

      final submitButton = find.widgetWithText(FilledButton, 'Send Reset Link');
      await tester.ensureVisible(submitButton);
      await tester.tap(submitButton);
      await tester.pumpAndSettle();

      expect(find.text('Please enter your email'), findsOneWidget);
      expect(fakeRepo.lastResetPasswordEmail, isNull);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email Address'),
        'not-an-email',
      );
      await tester.ensureVisible(submitButton);
      await tester.tap(submitButton);
      await tester.pumpAndSettle();

      expect(find.text('Please enter a valid email address'), findsOneWidget);
      expect(fakeRepo.lastResetPasswordEmail, isNull);
    });

    testWidgets(
        'submits trimmed email to Supabase Auth and shows confirmation state',
        (tester) async {
      await tester.pumpWidget(buildSubject());
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email Address'),
        '  driver@autoease.io  ',
      );

      final submitButton = find.widgetWithText(FilledButton, 'Send Reset Link');
      await tester.ensureVisible(submitButton);
      await tester.tap(submitButton);
      await tester.pumpAndSettle();

      expect(fakeRepo.lastResetPasswordEmail, 'driver@autoease.io');
      expect(find.text('Reset link sent to your email!'), findsOneWidget);
      expect(find.text('Link Sent!'), findsOneWidget);
    });

    testWidgets('shows error snackbar and allows retry when request fails',
        (tester) async {
      fakeRepo.shouldFail = true;
      fakeRepo.failureMessage = 'Unable to send reset email';

      await tester.pumpWidget(buildSubject());
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email Address'),
        'driver@autoease.io',
      );

      final submitButton = find.widgetWithText(FilledButton, 'Send Reset Link');
      await tester.ensureVisible(submitButton);
      await tester.tap(submitButton);
      await tester.pumpAndSettle();

      expect(find.text('Unable to send reset email'), findsOneWidget);
      expect(find.text('Link Sent!'), findsNothing);
      final button = tester.widget<FilledButton>(submitButton);
      expect(button.onPressed, isNotNull);
    });
  });
}
