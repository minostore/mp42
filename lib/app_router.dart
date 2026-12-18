import 'screens/verify_phone_screen.dart';
import 'screens/hub_tabs.dart';
import 'screens/my_works_screen.dart';
import 'screens/certificates_screen.dart';
import 'screens/delete_account_screen.dart';
import 'screens/account_locked_screen.dart';
import 'screens/device_locked_screen.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'screens/splash_screen.dart';
import 'screens/login_screen.dart';
import 'screens/forgot_password_screen.dart';
import 'screens/home_shell.dart';
import 'screens/course_detail_screen.dart';
import 'screens/lesson_player_screen.dart';
import 'screens/admin_dashboard_screen.dart';
import 'screens/change_password_screen.dart';
import 'screens/account_security_screen.dart';
import 'screens/identity_verification_screen.dart';
import 'screens/support_chat_screen.dart';
import 'screens/edit_owner_name_screen.dart';
import 'screens/group_subscription_screen.dart';
import 'screens/live_session_credit_screen.dart';
import 'screens/meeting_screen.dart';
import 'screens/notifications_tab.dart';
import 'screens/admin_contact_screen.dart';
import 'screens/admin_control_center_screen.dart';
import 'screens/verify_email_screen.dart';
import 'screens/group_detail_screen.dart';
import 'screens/group_pdf_screen.dart';
import 'screens/group_video_screen.dart';
import 'screens/group_quiz_screen.dart';
import 'screens/group_manage.dart';
import 'screens/course_quiz_screen.dart';
import 'screens/downloads_screen.dart';
import 'screens/offline_screen.dart';
import 'screens/local_video_screen.dart';
import 'screens/create_course_screen.dart';
import 'screens/add_work_screen.dart';
import 'screens/signup_screen.dart';
import 'screens/lecture_recordings_screen.dart';
import 'screens/groups_tab.dart';
import 'screens/account_tab.dart';
import 'screens/favorites_tab.dart';
import 'services/app_navigator.dart';
import 'services/firebase_bootstrap.dart';
import 'services/connectivity_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'hub/requests_screens.dart';
import 'hub/mufhems_screens.dart';

GoRouter buildRouter() {
  final firebaseBootstrap = FirebaseBootstrap.instance;

  return GoRouter(
    navigatorKey: appNavigatorKey,
    initialLocation: '/',
    refreshListenable: Listenable.merge([firebaseBootstrap.ready, ConnectivityService.instance.offline]),
    redirect: (context, state) {
      final firebaseReady = firebaseBootstrap.ready.value;
      User? currentUser;
      if (firebaseReady) {
        try {
          currentUser = FirebaseAuth.instance.currentUser;
        } catch (_) {
          // Firebase Auth plugin may still be attaching. Treat the user as
          // signed out for routing and let the login screen retry safely.
          currentUser = null;
        }
      }
      final loggedIn = currentUser != null;
      final loggingInRoutes = ['/login', '/signup', '/forgot-password', '/', '/verify-email'];

      // آخر حساب مسجّل: يحتاجه وضع الأوفلاين لعرض تحميلاته بدون Firebase.
      if (loggedIn) {
        SharedPreferences.getInstance().then((p) => p.setString('last_uid', currentUser!.uid)).catchError((_) => false);
      }

      // بدون إنترنت إطلاقًا: التطبيق يفتح على المحتوى المُنزَّل فقط ولا يحاول
      // فتح شاشات تحتاج الشبكة. وضع الأوفلاين يرجع تلقائيًا عند عودة الاتصال.
      final isOffline = ConnectivityService.instance.offline.value;
      if (isOffline && state.matchedLocation != '/offline' && !state.matchedLocation.startsWith('/downloads/play')) {
        // انقطع الإنترنت (أثناء الاستخدام أو عند الفتح): نروح للتحميلات تلقائيًا.
        // نستثني شاشات اللقاء المباشر حتى لا نطرد المستخدم من جلسة جارية.
        final loc = state.matchedLocation;
        final inLive = loc.contains('meeting') || loc.contains('room');
        if (!inLive) return '/offline';
      }

      if (!firebaseReady) {
        // Do not force protected screens while Firebase is still starting.
        // The splash hands off to login quickly instead of hanging forever.
        if (state.matchedLocation == '/') return null;
        if (!loggingInRoutes.contains(state.matchedLocation)) return '/login';
        return null;
      }

      // Email verification is disabled: never force users to the verify screen.
      if (state.matchedLocation == '/verify-email') {
        return loggedIn ? '/home' : '/login';
      }

      if (loggedIn && ['/login', '/signup', '/forgot-password', '/'].contains(state.matchedLocation)) {
        return '/home';
      }

      if (!loggedIn && !loggingInRoutes.contains(state.matchedLocation)) {
        return '/login';
      }
      return null;
    },
    routes: [
      // ===== صفحات المفهمين والمستفهمين (القائمة الجانبية) =====
      GoRoute(path: '/requests/browse', builder: (context, state) => const BrowseRequestsScreen()),
      GoRoute(path: '/requests/mine', builder: (context, state) => const MyRequestsScreen()),
      GoRoute(path: '/requests/new', builder: (context, state) => const CreateRequestScreen()),
      GoRoute(path: '/requests/:id', builder: (context, state) => RequestDetailScreen(requestId: state.pathParameters['id']!)),
      GoRoute(path: '/requests/:id/offer', builder: (context, state) => MakeOfferScreen(requestId: state.pathParameters['id']!)),
      GoRoute(path: '/offers/mine', builder: (context, state) => const MyOffersScreen()),
      GoRoute(path: '/mufhems', builder: (context, state) => const MufhemsScreen()),
      GoRoute(path: '/mufhems/:id', builder: (context, state) => MufhemProfileScreen(mufhemId: state.pathParameters['id']!)),
      GoRoute(path: '/device-locked', builder: (context, state) => const DeviceLockedScreen()),
      GoRoute(path: '/portfolio', builder: (context, state) => const PortfolioScreen()),
      GoRoute(path: '/portfolio/new', builder: (context, state) => const AddWorkScreen()),
      // «أعمالي» و«تعديل» لازم يتعرّفوا قبل /portfolio/:id عشان المسار الصح يتطابق.
      GoRoute(path: '/portfolio/mine', builder: (context, state) => const MyWorksScreen()),
      GoRoute(path: '/portfolio/:id/edit', builder: (context, state) => AddWorkScreen(editId: state.pathParameters['id']!)),
      GoRoute(path: '/portfolio/:id', builder: (context, state) => PortfolioDetailScreen(workId: state.pathParameters['id']!)),
      // «كورساتي»: شاشة الكورسات (أنشأتها / اشتريتها / الجميع) كمسار مستقل للإشعارات.
      GoRoute(path: '/my-courses', builder: (context, state) => const CoursesHubTab()),
      GoRoute(path: '/groups', builder: (context, state) => const GroupsTab()),
      GoRoute(path: '/account', builder: (context, state) => Scaffold(appBar: AppBar(title: const Text('حسابي')), body: const AccountTab())),
      GoRoute(path: '/favorites', builder: (context, state) => const FavoritesTab()),
      GoRoute(path: '/certificates', builder: (context, state) => const CertificatesScreen()),
      GoRoute(path: '/downloads', builder: (context, state) => const DownloadsScreen()),
      GoRoute(path: '/offline', builder: (context, state) => const OfflineScreen()),
      GoRoute(
        path: '/downloads/play',
        builder: (context, state) => LocalVideoScreen(
          title: state.uri.queryParameters['title'] ?? 'فيديو',
          filePath: state.uri.queryParameters['path'] ?? '',
        ),
      ),
      GoRoute(path: '/course/:courseId/quiz/:qid', builder: (context, state) => CourseQuizScreen(courseId: state.pathParameters['courseId']!, quizId: state.pathParameters['qid']!)),
      GoRoute(
        path: '/course/:courseId/file/:fid',
        builder: (context, state) => GroupPdfScreen(
          courseId: state.pathParameters['courseId']!,
          fileId: state.pathParameters['fid']!,
          title: state.uri.queryParameters['title'] ?? 'ملف',
          canDownload: state.uri.queryParameters['dl'] == '1',
        ),
      ),
      GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(path: '/courses/new', builder: (context, state) => const CreateCourseScreen()),
      GoRoute(path: '/signup', builder: (context, state) => const SignupScreen()),
      GoRoute(path: '/forgot-password', builder: (context, state) => const ForgotPasswordScreen()),
      GoRoute(path: '/verify-email', builder: (context, state) => const VerifyEmailScreen()),
      GoRoute(path: '/home', builder: (context, state) => const HomeShell()),
      GoRoute(
        path: '/course/:courseId',
        builder: (context, state) => CourseDetailScreen(
          courseId: state.pathParameters['courseId']!,
          initialLessonNumber: int.tryParse(state.uri.queryParameters['lesson'] ?? '') ?? 1,
        ),
      ),
      GoRoute(path: '/notifications', builder: (context, state) => const NotificationsTab()),
      GoRoute(path: '/admin', builder: (context, state) => const AdminDashboardScreen()),
      GoRoute(path: '/admin-control', builder: (context, state) => const AdminControlCenterScreen()),
      GoRoute(path: '/admin-contact', builder: (context, state) => const AdminContactScreen()),
      GoRoute(path: '/meeting/:requestId', builder: (context, state) => MeetingScreen(requestId: state.pathParameters['requestId']!)),
      // المجموعات: كل المحتوى والاجتماعات تُفتح داخل التطبيق
      GoRoute(path: '/group/:gid', builder: (context, state) => GroupDetailScreen(groupId: state.pathParameters['gid']!)),
      GoRoute(path: '/group/:gid/session/:sid', builder: (context, state) => GroupSessionScreen(groupId: state.pathParameters['gid']!, sessionId: state.pathParameters['sid']!)),
      GoRoute(path: '/group/:gid/pdf/:fid', builder: (context, state) => GroupPdfScreen(groupId: state.pathParameters['gid']!, fileId: state.pathParameters['fid']!, title: state.uri.queryParameters['title'] ?? 'ملف PDF')),
      GoRoute(path: '/group/:gid/video/:vid', builder: (context, state) => GroupVideoScreen(groupId: state.pathParameters['gid']!, kind: state.uri.queryParameters['kind'] ?? 'videos', itemId: state.pathParameters['vid']!, title: state.uri.queryParameters['title'] ?? 'فيديو')),
      GoRoute(path: '/group/:gid/quiz-new', builder: (context, state) => CreateQuizScreen(groupId: state.pathParameters['gid']!)),
      GoRoute(path: '/group/:gid/quiz/:qid', builder: (context, state) => GroupQuizScreen(groupId: state.pathParameters['gid']!, quizId: state.pathParameters['qid']!)),
      GoRoute(path: '/admin/recordings', builder: (context, state) => const LectureRecordingsScreen()),
      GoRoute(path: '/group-video-session/:rid', builder: (context, state) => GroupVideoScreen(groupId: '', kind: 'session', itemId: state.pathParameters['rid']!, title: 'تسجيل جلسة استفهام')),
      GoRoute(path: '/admin/recordings/:rid', builder: (context, state) => AdminRecordingPlayerScreen(recordingId: state.pathParameters['rid']!, title: state.uri.queryParameters['title'] ?? 'تسجيل')),
      GoRoute(path: '/delete-account', builder: (context, state) => const DeleteAccountScreen()),
      GoRoute(path: '/account-locked', builder: (context, state) => const AccountLockedScreen()),
      GoRoute(path: '/change-password', builder: (context, state) => const ChangePasswordScreen()),
      GoRoute(path: '/verify-phone', builder: (context, state) => const VerifyPhoneScreen()),
      GoRoute(path: '/account-security', builder: (context, state) => const AccountSecurityScreen()),
      GoRoute(path: '/identity-verification', builder: (context, state) => const IdentityVerificationScreen()),
      GoRoute(path: '/group/:id/live-credit', builder: (context, state) => LiveSessionCreditScreen(groupId: state.pathParameters['id'] ?? '')),
      GoRoute(path: '/group/:id/subscription', builder: (context, state) => GroupSubscriptionScreen(groupId: state.pathParameters['id'] ?? '')),
      GoRoute(path: '/support-chat', builder: (context, state) => const SupportChatScreen()),
      GoRoute(path: '/edit-owner-name', builder: (context, state) => EditOwnerNameScreen(currentName: (state.extra as String?) ?? '')),
      GoRoute(
        path: '/course/:courseId/lesson/:lessonId',
        builder: (context, state) => LessonPlayerScreen(
          courseId: state.pathParameters['courseId']!,
          lessonId: state.pathParameters['lessonId']!,
        ),
      ),
    ],
  );
}
