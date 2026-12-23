import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/activities/activity_screen.dart';
import '../features/activities/history_screen.dart';
import '../features/auth/auth_screens.dart';
import '../features/auth/auth_service.dart';
import '../features/challenges/challenge_screens.dart';
import '../features/challenges/leaderboard_screen.dart';
import '../features/communities/community_screens.dart';
import '../features/explore/explore_screen.dart';
import '../features/home/home_screen.dart';
import '../features/messages/message_screens.dart';
import '../features/profile/edit_profile_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/progress/achievements_screen.dart';
import '../features/progress/progress_screen.dart';
import '../features/record/record_screen.dart';
import '../features/record/save_screen.dart';
import '../features/routes/route_screens.dart';
import '../features/settings/account_screens.dart';
import '../features/settings/settings_screen.dart';
import '../features/social/connections_screen.dart';
import '../features/social/notifications_screen.dart';
import 'providers.dart';
import 'shell.dart';
import 'widgets/brand.dart';

const _public = {'/welcome', '/sign-up', '/sign-in', '/verify', '/forgot', '/verify-reset'};

/// Where the person has to be, or null if they may stay at [at].
@visibleForTesting
String? guard({required String at, required bool signedIn, required bool resetting, required AsyncValue<Me?> me}) {
  if (!signedIn) return _public.contains(at) ? null : '/welcome';
  if (resetting) return at == '/new-password' || at == '/verify-reset' && !signedIn ? null : '/new-password';
  if (!me.hasValue) return at == '/loading' ? null : '/loading';
  if (me.value == null) return at == '/create-profile' ? null : '/create-profile';
  return _public.contains(at) || const {'/loading', '/create-profile', '/new-password'}.contains(at) ? '/home' : null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final changed = ValueNotifier(0);
  ref
    ..listen(userIdProvider, (_, _) => changed.value++)
    ..listen(meProvider, (_, _) => changed.value++)
    ..listen(resettingPassword, (_, _) => changed.value++);
  final router = GoRouter(
    initialLocation: '/loading',
    refreshListenable: changed,
    redirect: (_, s) => guard(
      at: s.matchedLocation,
      signedIn: ref.read(userIdProvider) != null,
      resetting: ref.read(resettingPassword),
      me: ref.read(meProvider),
    ),
    routes: [
      GoRoute(path: '/loading', builder: (_, _) => const LoadingScreen()),
      GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
      GoRoute(path: '/sign-up', builder: (_, _) => const SignUpScreen()),
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInScreen()),
      GoRoute(
        path: '/verify',
        builder: (_, s) => CodeScreen(email: s.uri.queryParameters['email'] ?? ''),
      ),
      GoRoute(
        path: '/verify-reset',
        builder: (_, s) => CodeScreen(email: s.uri.queryParameters['email'] ?? '', reset: true),
      ),
      GoRoute(path: '/forgot', builder: (_, _) => const ForgotScreen()),
      GoRoute(path: '/new-password', builder: (_, _) => const NewPasswordScreen()),
      GoRoute(path: '/create-profile', builder: (_, _) => const EditProfileScreen(creating: true)),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/explore', builder: (_, _) => const ExploreScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/progress', builder: (_, _) => const ProgressScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/me', builder: (_, _) => const ProfileScreen())],
          ),
        ],
      ),
      GoRoute(
        path: '/record',
        pageBuilder: (_, s) => MaterialPage(key: s.pageKey, fullscreenDialog: true, child: const RecordScreen()),
      ),
      GoRoute(path: '/record/save', builder: (_, _) => const SaveScreen()),
      GoRoute(path: '/history', builder: (_, _) => const HistoryScreen()),
      GoRoute(
        path: '/waiting/:id',
        builder: (_, s) => WaitingScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/activity/:id',
        builder: (_, s) =>
            ActivityScreen(id: s.pathParameters['id']!, focusComment: s.uri.queryParameters.containsKey('comment')),
        routes: [
          GoRoute(
            path: 'kudos',
            builder: (_, s) => KudosScreen(id: s.pathParameters['id']!),
          ),
        ],
      ),
      GoRoute(
        path: '/athlete/:id',
        builder: (_, s) => ProfileScreen(id: s.pathParameters['id']),
        routes: [
          GoRoute(
            path: ':kind(followers|following)',
            builder: (_, s) => ConnectionsScreen(id: s.pathParameters['id']!, kind: s.pathParameters['kind']!),
          ),
        ],
      ),
      GoRoute(path: '/requests', builder: (_, _) => const FollowRequestsScreen()),
      GoRoute(path: '/notifications', builder: (_, _) => const NotificationsScreen()),
      GoRoute(path: '/messages', builder: (_, _) => const ConversationsScreen()),
      GoRoute(
        path: '/messages/:id',
        builder: (_, s) => ChatScreen(athleteId: s.pathParameters['id']!),
      ),
      GoRoute(path: '/challenges', builder: (_, _) => const ChallengesScreen()),
      GoRoute(path: '/challenges/new', builder: (_, _) => const NewChallengeScreen()),
      GoRoute(
        path: '/challenge/:id',
        builder: (_, s) => ChallengeScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(path: '/leaderboards', builder: (_, _) => const LeaderboardScreen()),
      GoRoute(path: '/achievements', builder: (_, _) => const AchievementsScreen()),
      GoRoute(path: '/routes', builder: (_, _) => const MyRoutesScreen()),
      GoRoute(path: '/routes/new', builder: (_, _) => const DrawRouteScreen()),
      GoRoute(
        path: '/route/:id',
        builder: (_, s) => RouteScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(path: '/communities/new', builder: (_, _) => const NewCommunityScreen()),
      GoRoute(
        path: '/community/:id',
        builder: (_, s) => CommunityScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(path: '/settings/profile', builder: (_, _) => const EditProfileScreen()),
      GoRoute(path: '/settings/privacy', builder: (_, _) => const PrivacyScreen()),
      GoRoute(path: '/settings/notifications', builder: (_, _) => const NotificationSettingsScreen()),
      GoRoute(path: '/settings/password', builder: (_, _) => const ChangePasswordScreen()),
      GoRoute(path: '/settings/blocked', builder: (_, _) => const BlockedScreen()),
      GoRoute(path: '/settings/export', builder: (_, _) => const ExportScreen()),
      GoRoute(path: '/settings/delete', builder: (_, _) => const DeleteAccountScreen()),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    changed.dispose();
  });
  return router;
});

class LoadingScreen extends ConsumerWidget {
  const LoadingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    if (me.hasError && !me.isLoading) {
      return AccountErrorScreen(error: me.error!, onRetry: () => ref.invalidate(meProvider));
    }
    return const Scaffold(body: Center(child: PaceonMark(size: 72)));
  }
}
