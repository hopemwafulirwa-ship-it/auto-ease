import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:network_image_mock/network_image_mock.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:auto_ease/src/common/theme/app_theme.dart';
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';
import 'package:auto_ease/src/features/auth/presentation/forgot_password_screen.dart';
import 'package:auto_ease/src/features/auth/presentation/login_screen.dart';
import 'package:auto_ease/src/features/auth/presentation/register_screen.dart';
import 'package:auto_ease/src/features/auth/presentation/role_selection_screen.dart';
import 'package:auto_ease/src/features/booking/data/mock_booking_history.dart';
import 'package:auto_ease/src/features/booking/presentation/booking_confirmation_screen.dart';
import 'package:auto_ease/src/features/booking/presentation/booking_detail_screen.dart';
import 'package:auto_ease/src/features/booking/presentation/booking_success_screen.dart';
import 'package:auto_ease/src/features/booking/presentation/bookings_screen.dart';
import 'package:auto_ease/src/features/booking/presentation/date_time_picker_screen.dart';
import 'package:auto_ease/src/features/booking/presentation/service_selection_screen.dart';
import 'package:auto_ease/src/features/chat/data/chat_repository.dart';
import 'package:auto_ease/src/features/chat/data/mock_chat_data.dart';
import 'package:auto_ease/src/features/chat/domain/chat_room.dart';
import 'package:auto_ease/src/features/chat/presentation/chat_detail_screen.dart';
import 'package:auto_ease/src/features/chat/presentation/chat_screen.dart';
import 'package:auto_ease/src/features/home/presentation/filter_bottom_sheet.dart';
import 'package:auto_ease/src/features/home/presentation/home_screen.dart';
import 'package:auto_ease/src/features/home/presentation/main_scaffold.dart';
import 'package:auto_ease/src/features/home/presentation/service_finder_screen.dart';
import 'package:auto_ease/src/features/mechanic/data/mechanic_repository.dart';
import 'package:auto_ease/src/features/mechanic/data/mock_job_requests.dart';
import 'package:auto_ease/src/features/mechanic/presentation/earnings_screen.dart';
import 'package:auto_ease/src/features/mechanic/presentation/job_details_screen.dart';
import 'package:auto_ease/src/features/mechanic/presentation/job_requests_screen.dart';
import 'package:auto_ease/src/features/mechanic/presentation/mechanic_home_screen.dart';
import 'package:auto_ease/src/features/onboarding/presentation/onboarding_screen.dart';
import 'package:auto_ease/src/features/profile/data/profile_repository.dart';
import 'package:auto_ease/src/features/profile/domain/user_profile.dart';
import 'package:auto_ease/src/features/profile/presentation/edit_profile_screen.dart';
import 'package:auto_ease/src/features/profile/presentation/profile_screen.dart';
import 'package:auto_ease/src/features/reviews/presentation/review_screen.dart';
import 'package:auto_ease/src/features/tracking/presentation/service_tracking_screen.dart';

import '../helpers/fake_auth_repository.dart';
import '../helpers/fake_profile_repository.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  const longName =
      'Alexandria Montgomery-Featherstonehaugh Von AutoEase Diagnostic Center';

  const testUser = AppUser(
    uid: 'layout_user_001',
    email: 'alexandria.featherstonehaugh@autoease-diagnostics.example.com',
    name: longName,
    role: AppUserRole.customer,
  );

  final longProfile = UserProfile(
    id: testUser.uid,
    name: longName,
    email: testUser.email,
    phone: '+27 (082) 555-0199 ext 4821',
    role: AppUserRole.customer,
  );

  final stressedChatRooms = [
    ChatRoom(
      id: 'chat_001',
      participantName: longName,
      participantAvatarUrl: kMockChatRooms.first.participantAvatarUrl,
      lastMessage: kMockChatRooms.first.lastMessage,
      unreadCount: 12,
      isOnline: true,
    ),
    ...kMockChatRooms.skip(1),
  ];

  Future<List<String>> captureLayoutErrors(
    WidgetTester tester, {
    required Widget screen,
    Size size = const Size(375, 667),
    double textScale = 2.0,
    bool settle = true,
  }) async {
    SharedPreferences.setMockInitialValues({'is_first_time': false});
    final fakeAuth = FakeAuthRepository(initialUser: testUser);
    final fakeProfile = FakeProfileRepository(
      initialProfile: longProfile,
      authRepository: fakeAuth,
    );

    final errors = <String>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      final full = details.toString();
      final widgetMatch = RegExp(
        r'The relevant error-causing widget was:\s*([^\n]+)',
      ).firstMatch(full);
      final summary = details.exceptionAsString().split('\n').first;
      errors.add(
        widgetMatch != null ? '$summary -> ${widgetMatch.group(1)}' : summary,
      );
    };

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    try {
      await mockNetworkImagesFor(() async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(fakeAuth),
              profileRepositoryProvider.overrideWithValue(fakeProfile),
              jobRequestsProvider.overrideWith(
                (ref) => Stream.value(kMockJobRequests),
              ),
              jobRequestProvider('job_001').overrideWith(
                (ref) => Stream.value(kMockJobRequests.first),
              ),
              chatRoomsProvider.overrideWith(
                (ref) => Stream.value(stressedChatRooms),
              ),
              chatRoomProvider('chat_001').overrideWith(
                (ref) => Stream.value(stressedChatRooms.first),
              ),
              chatMessagesProvider('chat_001').overrideWith(
                (ref) => Stream.value(kMockMessages['chat_001']!),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(textScale),
                ),
                child: child!,
              ),
              home: screen,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        if (settle) {
          await tester.pump(const Duration(milliseconds: 900));
        }
      });
    } finally {
      FlutterError.onError = previousOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.pumpWidget(const SizedBox.shrink());
      fakeProfile.dispose();
      fakeAuth.dispose();
    }

    return errors;
  }

  final screensToAudit = <(String, Widget Function(), bool)>[
    ('OnboardingScreen', () => const OnboardingScreen(), true),
    ('LoginScreen', () => const LoginScreen(), true),
    ('RegisterScreen', () => const RegisterScreen(), true),
    ('ForgotPasswordScreen', () => const ForgotPasswordScreen(), true),
    ('RoleSelectionScreen', () => const RoleSelectionScreen(), true),
    ('HomeScreen', () => const HomeScreen(), true),
    ('MainScaffold', () => const MainScaffold(), true),
    ('ServiceFinderScreen', () => const ServiceFinderScreen(), true),
    ('FilterBottomSheet', () => const Scaffold(body: FilterBottomSheet()), true),
    ('BookingsScreen', () => const BookingsScreen(), true),
    (
      'BookingDetailScreen',
      () => BookingDetailScreen(booking: kMockBookingHistory.first),
      true,
    ),
    (
      'ServiceSelectionScreen',
      () => const ServiceSelectionScreen(serviceCenterId: '1'),
      true,
    ),
    ('DateTimePickerScreen', () => const DateTimePickerScreen(), true),
    ('BookingConfirmationScreen', () => const BookingConfirmationScreen(), true),
    ('BookingSuccessScreen', () => const BookingSuccessScreen(), true),
    ('ChatScreen', () => const ChatScreen(), true),
    ('ChatDetailScreen', () => const ChatDetailScreen(chatId: 'chat_001'), true),
    ('ProfileScreen', () => const ProfileScreen(), true),
    ('EditProfileScreen', () => const EditProfileScreen(), true),
    ('ReviewScreen', () => const ReviewScreen(), true),
    ('ServiceTrackingScreen', () => const ServiceTrackingScreen(), false),
    ('MechanicHomeScreen', () => const MechanicHomeScreen(), true),
    ('JobRequestsScreen', () => const JobRequestsScreen(), true),
    ('JobDetailsScreen', () => const JobDetailsScreen(jobId: 'job_001'), true),
    ('EarningsScreen', () => const EarningsScreen(), true),
  ];

  group('Debug Layout Constraints Audit (375x667 @ 200% text scale & 320x568)', () {
    for (final (name, builder, settle) in screensToAudit) {
      testWidgets('$name renders without RenderFlex or constraint violations', (
        tester,
      ) async {
        final bigTextErrors = await captureLayoutErrors(
          tester,
          screen: builder(),
          size: const Size(375, 667),
          textScale: 2.0,
          settle: settle,
        );
        final compactErrors = await captureLayoutErrors(
          tester,
          screen: builder(),
          size: const Size(320, 568),
          textScale: 1.25,
          settle: settle,
        );
        final landscapeErrors = await captureLayoutErrors(
          tester,
          screen: builder(),
          size: const Size(667, 375),
          textScale: 1.5,
          settle: settle,
        );

        expect(
          [...bigTextErrors, ...compactErrors, ...landscapeErrors],
          isEmpty,
          reason: 'Layout errors in $name',
        );
      });
    }
  });
}
