import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/course/application/course_edit_session.dart';
import 'package:recess/features/course/presentation/course_edit_screen.dart';
import 'package:recess/features/semester/presentation/semester_screen.dart';
import 'package:recess/features/import/presentation/import_screen.dart';
import 'package:recess/features/import/presentation/course_capture_guide_screen.dart';
import 'package:recess/features/import/presentation/webview_import_screen.dart';
import 'package:recess/features/settings/presentation/settings_screen.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouter = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      pageBuilder: (context, state) => MaterialPage<void>(
        key: state.pageKey,
        child: const ScheduleScreen(),
      ),
    ),
    GoRoute(
      path: '/course/edit',
      pageBuilder: (context, state) => PageMorphCoordinator.buildPage(
        state: state,
        child: CourseEditScreen(
          target: CourseEditTarget.fromRouteExtra(state.extra),
        ),
      ),
    ),
    GoRoute(
      path: '/semester',
      pageBuilder: (context, state) => MaterialPage<void>(
        key: state.pageKey,
        child: const SemesterScreen(),
      ),
    ),
    GoRoute(
      path: '/import',
      pageBuilder: (context, state) => PageMorphCoordinator.buildPage(
        state: state,
        child: const ImportScreen(),
      ),
    ),
    GoRoute(
      path: '/import/guide',
      pageBuilder: (context, state) => MaterialPage<void>(
        key: state.pageKey,
        child: const CourseCaptureGuideScreen(),
      ),
    ),
    GoRoute(
      path: '/import/webview',
      pageBuilder: (context, state) => MaterialPage<void>(
        key: state.pageKey,
        child: const WebviewImportScreen(),
      ),
    ),
    GoRoute(
      path: '/settings',
      pageBuilder: (context, state) => PageMorphCoordinator.buildPage(
        state: state,
        child: const SettingsScreen(),
      ),
    ),
  ],
  errorBuilder:
      (context, state) =>
          Scaffold(body: Center(child: Text('页面未找到: ${state.uri}'))),
);
