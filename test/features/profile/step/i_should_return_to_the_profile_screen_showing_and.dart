import 'package:flutter_test/flutter_test.dart';
import 'package:auto_ease/src/features/profile/presentation/edit_profile_screen.dart';

Future<void> iShouldReturnToTheProfileScreenShowingAnd(
  WidgetTester tester,
  String expectedName,
  String expectedPhone,
) async {
  expect(find.byType(EditProfileScreen), findsNothing);
  expect(find.text('Profile updated successfully'), findsOneWidget);
  expect(find.text('Profile'), findsAtLeastNWidgets(1));
  expect(find.text(expectedName), findsOneWidget);
  expect(find.text(expectedPhone), findsOneWidget);
}
