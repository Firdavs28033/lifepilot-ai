import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/foundation/presentation/foundation_screen.dart';

/// Route paths. Keep every path here so features never hard-code strings.
abstract final class AppRoutes {
  static const foundation = '/';
}

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: AppRoutes.foundation,
    routes: [
      GoRoute(path: AppRoutes.foundation, builder: (context, state) => const FoundationScreen()),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
