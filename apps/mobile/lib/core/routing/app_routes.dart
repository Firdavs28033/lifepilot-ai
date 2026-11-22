/// Every route path in the app. Features navigate with these, never with
/// hand-written strings. Paths are flat and deep-link ready.
abstract final class AppRoutes {
  static const onboarding = '/onboarding';

  // Tabs (StatefulShellRoute branches, in order).
  static const today = '/today';
  static const planner = '/planner';
  static const coach = '/coach';
  static const insights = '/insights';
  static const profile = '/profile';

  // Tasks
  static const newTask = '/tasks/new';
  static String newTaskOn(DateTime day) => '$newTask?date=${formatDateParam(day)}';
  static String task(String id) => '/tasks/$id';
  static String editTask(String id) => '/tasks/$id/edit';

  // Goals
  static const goals = '/goals';
  static const newGoal = '/goals/new';
  static String goal(String id) => '/goals/$id';
  static String editGoal(String id) => '/goals/$id/edit';

  // Habits
  static const habits = '/habits';
  static const newHabit = '/habits/new';
  static String habit(String id) => '/habits/$id';
  static String editHabit(String id) => '/habits/$id/edit';

  // Account (identity). Personal data such as an email address never goes in a path or
  // query string; it travels as navigation state (`extra`).
  static const account = '/account';
  static const accountSignIn = '/account/sign-in';
  static const accountRegister = '/account/register';
  static const accountVerifyEmail = '/account/verify-email';
  static const accountForgotPassword = '/account/forgot-password';
  static const accountResetPassword = '/account/reset-password';
  static const accountSessions = '/account/sessions';
  static const accountChangePassword = '/account/change-password';
  static const accountData = '/account/data';
  static const accountConnected = '/account/connected';
  static const accountAddEmail = '/account/add-email';

  // Sync (Phase 05)
  static const syncConflicts = '/sync/conflicts';
  static const syncImportGuest = '/sync/import-guest';
  static const syncUploadDevice = '/sync/upload-device';

  // AI (Phase 06). Review content travels as `extra`, never in the path.
  static const aiConsent = '/ai/consent';
  static const aiSettings = '/ai/settings';
  static const aiReview = '/ai/review';

  static const notifications = '/notifications';
  static const systemStatus = '/system-status';

  static String formatDateParam(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// Parses `YYYY-MM-DD`; returns null for anything else (deep links are untrusted).
  static DateTime? parseDateParam(String? value) {
    if (value == null) return null;
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (match == null) return null;
    final y = int.parse(match.group(1)!), m = int.parse(match.group(2)!);
    final d = int.parse(match.group(3)!);
    final date = DateTime(y, m, d);
    return (date.year == y && date.month == m && date.day == d) ? date : null;
  }
}
