import 'package:flutter_test/flutter_test.dart';
import 'package:auto_ease/src/features/mechanic/presentation/mechanic_home_screen.dart';

Future<void> iShouldBeRedirectedToTheMechanicDashboard(
  WidgetTester tester,
) async {
  expect(find.byType(MechanicHomeScreen), findsOneWidget);
  expect(find.text('Mechanic Dashboard'), findsOneWidget);
}
