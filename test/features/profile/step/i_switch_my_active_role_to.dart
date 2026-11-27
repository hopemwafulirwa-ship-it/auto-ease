import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';

Future<void> iSwitchMyActiveRoleTo(
  WidgetTester tester,
  String roleLabel,
) async {
  final roleButton = find.descendant(
    of: find.byType(SegmentedButton<AppUserRole>),
    matching: find.text(roleLabel),
  );
  await tester.ensureVisible(roleButton);
  await tester.pumpAndSettle();
  await tester.tap(roleButton);
  await tester.pumpAndSettle();
}
