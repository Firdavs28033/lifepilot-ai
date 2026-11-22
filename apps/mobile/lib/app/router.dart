import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/preferences/app_preferences.dart';
import '../core/routing/app_routes.dart';
import '../features/account/account.dart';
import '../features/ai/ai.dart';
import '../features/coach/presentation/coach_screen.dart';
import '../features/sync/sync.dart';
import '../features/foundation/presentation/foundation_screen.dart';
import '../features/goals/presentation/goal_detail_screen.dart';
import '../features/goals/presentation/goal_form_screen.dart';
import '../features/goals/presentation/goals_screen.dart';
import '../features/habits/presentation/habit_detail_screen.dart';
import '../features/habits/presentation/habit_form_screen.dart';
import '../features/habits/presentation/habits_screen.dart';
import '../features/insights/presentation/insights_screen.dart';
import '../features/notifications/presentation/notifications_screen.dart';
import '../features/onboarding/presentation/onboarding_screen.dart';
import '../features/planner/presentation/planner_screen.dart';
import '../features/planner/presentation/task_detail_screen.dart';
import '../features/planner/presentation/task_form_screen.dart';
import '../features/profile/presentation/profile_screen.dart';
import '../features/today/presentation/today_screen.dart';
import 'app_shell.dart';

export '../core/routing/app_routes.dart';

final _rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');

const _signedInOnly = {
  AppRoutes.syncConflicts,
  AppRoutes.syncImportGuest,
  AppRoutes.syncUploadDevice,
  AppRoutes.accountVerifyEmail,
  AppRoutes.accountSessions,
  AppRoutes.accountChangePassword,
  AppRoutes.accountData,
  AppRoutes.accountConnected,
  AppRoutes.accountAddEmail,
  AppRoutes.aiConsent,
  AppRoutes.aiSettings,
  AppRoutes.aiReview,
};

final routerProvider = Provider<GoRouter>((ref) {
  // Re-evaluates the redirect when onboarding completes.
  final onboarded = ValueNotifier<bool>(ref.read(appPreferencesProvider).onboardingCompleted);
  ref.listen(
    appPreferencesProvider.select((p) => p.onboardingCompleted),
    (_, value) => onboarded.value = value,
  );

  GoRoute tab(String path, Widget screen) => GoRoute(
    path: path,
    pageBuilder: (context, state) => NoTransitionPage(child: screen),
  );

  final router = GoRouter(
    navigatorKey: _rootKey,
    initialLocation: AppRoutes.today,
    refreshListenable: onboarded,
    redirect: (context, state) {
      final atOnboarding = state.matchedLocation == AppRoutes.onboarding;
      if (!onboarded.value && !atOnboarding) return AppRoutes.onboarding;
      if (onboarded.value && atOnboarding) return AppRoutes.today;
      if (state.matchedLocation == '/') return AppRoutes.today;
      if (_signedInOnly.contains(state.matchedLocation) &&
          !ref.read(accountControllerProvider).isSignedIn) {
        return AppRoutes.account;
      }
      return null;
    },
    routes: [
      GoRoute(path: '/', redirect: (_, _) => AppRoutes.today),
      GoRoute(path: AppRoutes.onboarding, builder: (_, _) => const OnboardingScreen()),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [tab(AppRoutes.today, const TodayScreen())]),
          StatefulShellBranch(routes: [tab(AppRoutes.planner, const PlannerScreen())]),
          StatefulShellBranch(routes: [tab(AppRoutes.coach, const CoachScreen())]),
          StatefulShellBranch(routes: [tab(AppRoutes.insights, const InsightsScreen())]),
          StatefulShellBranch(routes: [tab(AppRoutes.profile, const ProfileScreen())]),
        ],
      ),
      // Detail and form screens cover the shell (decision 11).
      GoRoute(
        path: AppRoutes.newTask,
        builder: (_, state) => TaskFormScreen(
          initialDate: AppRoutes.parseDateParam(state.uri.queryParameters['date']),
        ),
      ),
      GoRoute(
        path: '/tasks/:id',
        builder: (_, state) => TaskDetailScreen(taskId: state.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'edit',
            builder: (_, state) => TaskFormScreen(taskId: state.pathParameters['id']),
          ),
        ],
      ),
      GoRoute(path: AppRoutes.goals, builder: (_, _) => const GoalsScreen()),
      GoRoute(path: AppRoutes.newGoal, builder: (_, _) => const GoalFormScreen()),
      GoRoute(
        path: '/goals/:id',
        builder: (_, state) => GoalDetailScreen(goalId: state.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'edit',
            builder: (_, state) => GoalFormScreen(goalId: state.pathParameters['id']),
          ),
        ],
      ),
      GoRoute(path: AppRoutes.habits, builder: (_, _) => const HabitsScreen()),
      GoRoute(path: AppRoutes.newHabit, builder: (_, _) => const HabitFormScreen()),
      GoRoute(
        path: '/habits/:id',
        builder: (_, state) => HabitDetailScreen(habitId: state.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'edit',
            builder: (_, state) => HabitFormScreen(habitId: state.pathParameters['id']),
          ),
        ],
      ),
      GoRoute(path: AppRoutes.account, builder: (_, _) => const AccountWelcomeScreen()),
      GoRoute(path: AppRoutes.accountSignIn, builder: (_, _) => const SignInScreen()),
      GoRoute(path: AppRoutes.accountRegister, builder: (_, _) => const RegisterScreen()),
      GoRoute(path: AppRoutes.accountVerifyEmail, builder: (_, _) => const VerifyEmailScreen()),
      GoRoute(
        path: AppRoutes.accountForgotPassword,
        builder: (_, _) => const ForgotPasswordScreen(),
      ),
      GoRoute(
        path: AppRoutes.accountResetPassword,
        // Only reachable from the forgot-password form, which supplies the email.
        redirect: (_, state) => state.extra is String ? null : AppRoutes.accountForgotPassword,
        builder: (_, state) => ResetPasswordScreen(email: state.extra! as String),
      ),
      GoRoute(path: AppRoutes.accountSessions, builder: (_, _) => const SessionsScreen()),
      GoRoute(
        path: AppRoutes.accountChangePassword,
        builder: (_, _) => const ChangePasswordScreen(),
      ),
      GoRoute(path: AppRoutes.accountData, builder: (_, _) => const AccountDataScreen()),
      GoRoute(path: AppRoutes.accountConnected, builder: (_, _) => const ConnectedAccountsScreen()),
      GoRoute(path: AppRoutes.accountAddEmail, builder: (_, _) => const AddEmailScreen()),
      GoRoute(path: AppRoutes.syncConflicts, builder: (_, _) => const SyncConflictsScreen()),
      GoRoute(
        path: AppRoutes.syncImportGuest,
        builder: (_, _) => const UploadConsentScreen(source: UploadSource.guest),
      ),
      GoRoute(
        path: AppRoutes.syncUploadDevice,
        builder: (_, _) => const UploadConsentScreen(source: UploadSource.device),
      ),
      GoRoute(path: AppRoutes.aiConsent, builder: (_, _) => const AiConsentScreen()),
      GoRoute(path: AppRoutes.aiSettings, builder: (_, _) => const AiSettingsScreen()),
      GoRoute(
        path: AppRoutes.aiReview,
        redirect: (_, state) => state.extra is AiReview ? null : AppRoutes.insights,
        builder: (_, state) => AiReviewScreen(review: state.extra! as AiReview),
      ),
      GoRoute(path: AppRoutes.notifications, builder: (_, _) => const NotificationsScreen()),
      GoRoute(path: AppRoutes.systemStatus, builder: (_, _) => const FoundationScreen()),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    onboarded.dispose();
  });
  return router;
});
