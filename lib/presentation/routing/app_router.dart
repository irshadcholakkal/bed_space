import '../screens/employee_auth_screen.dart';
import '../screens/employee_workspaces_screen.dart';
import '../screens/bookings_screen.dart';
import 'package:flutter/cupertino.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../data/services/saas_service.dart';
import '../../data/services/subscription_service.dart';
import '../blocs/management/management_bloc.dart';
import '../screens/saas_gate.dart';
import '../screens/saas_auth_screen.dart';
import '../screens/landing_screen.dart';
import '../screens/home_screen.dart';
import '../screens/dashboard_screen.dart';
import '../screens/rooms_screen.dart';
import '../screens/tenant_payments_screen.dart';
import '../screens/settings_screen.dart';
import '../widgets/page_status.dart';
import '../screens/buildings_management_screen.dart';
import '../screens/reports_screen.dart';
import '../screens/tenants_management_screen.dart';
import '../screens/rent_balance_screen.dart';
import '../screens/room_expenses_screen.dart';
import '../screens/billing_admin_screen.dart';
import '../screens/billing_screen.dart';
import '../screens/notifications_screen.dart';
import 'app_routes.dart';

class AuthRouterRefresh extends ChangeNotifier {
  StreamSubscription<dynamic>? _subscription;
  AuthRouterRefresh() {
    if (SaasService.configured) {
      _subscription = SaasService.client.auth.onAuthStateChange.listen(
          (_) => notifyListeners(),
          onError: (Object _) => notifyListeners());
    }
  }
  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

GoRouter createAppRouter(Listenable refresh) {
  GoRouter.optionURLReflectsImperativeAPIs = true;
  return GoRouter(
    refreshListenable: refresh,
    redirect: (context, state) {
      final path = state.uri.path;
      final signedIn = SaasService.userId != null;
      final authPage = path == '/login' || path == '/signup';
      final teamPage = path == '/join';
      // A temporary password must be replaced before anything else opens.
      if (signedIn && SaasService.mustChangePassword) {
        return path == '/set-password' ? null : '/set-password';
      }
      if (path == '/set-password') return signedIn ? employeeHome : '/join';
      // Team members sign in on their own page and land on their workspaces.
      if (teamPage) return signedIn ? employeeHome : null;
      if (path == '/') {
        if (state.uri.queryParameters['view'] == 'signup' && !signedIn) {
          return Uri(path: '/signup', queryParameters: {
            if (state.uri.queryParameters['billing'] == 'annual')
              'billing': 'annual',
          }).toString();
        }
        if (signedIn) {
          if (state.uri.queryParameters['billing'] == 'return') {
            return '/billing';
          }
          return AppRouteIntent.take() ??
              AppSessionRoute.lastRoute ??
              AppRoutes.dashboard;
        }
        if (state.uri.queryParameters['billing'] == 'return') {
          return '/login?from=%2Fbilling';
        }
        if (!kIsWeb) return null;
        return '/login';
      }
      if (!signedIn && !authPage) {
        final from = AppRoutes.safeDestination(path);
        if (from == null) return null; // Render a real not-found page.
        if (from.startsWith(employeeHome)) {
          return Uri(path: '/join', queryParameters: {'from': from}).toString();
        }
        return Uri(path: '/login', queryParameters: {'from': from}).toString();
      }
      if (signedIn && authPage) {
        return AppRoutes.safeDestination(state.uri.queryParameters['from']) ??
            AppRouteIntent.take() ??
            AppSessionRoute.lastRoute ??
            AppRoutes.dashboard;
      }
      return null;
    },
    errorBuilder: (context, state) => const RouteNotFound(),
    routes: [
      GoRoute(path: '/', builder: (_, __) => const LandingScreen()),
      for (final register in [false, true])
        GoRoute(
            path: register ? '/signup' : '/login',
            builder: (_, state) => SaasAuthScreen(
                  register: register,
                  billingCycle: state.uri.queryParameters['billing'] == 'annual'
                      ? 'annual'
                      : 'monthly',
                  initialMessage: SaasService.startupAuthError,
                )),
      GoRoute(
          path: '/set-password', builder: (_, __) => const SetPasswordScreen()),
      GoRoute(
          path: '/join',
          builder: (_, state) => EmployeeAuthScreen(
                email: state.uri.queryParameters['email'],
                destination: AppRoutes.safeDestination(
                    state.uri.queryParameters['from']),
                initialMessage: state.uri.queryParameters['saved'] == '1'
                    ? 'Your new password is saved. Sign in with it to continue.'
                    : SaasService.startupAuthError,
                messageIsError: state.uri.queryParameters['saved'] != '1',
              )),
      GoRoute(
          path: '/admin',
          builder: (_, __) => const SaasGate(
              requiresWorkspace: false,
              child: AccountRouteFrame(child: BillingAdminScreen()))),
      GoRoute(
          path: '/billing',
          builder: (_, __) => const SaasGate(
              requiresWorkspace: false,
              child: AccountRouteFrame(child: MembershipRoute()))),
      GoRoute(
          path: '/employee-workspaces',
          builder: (_, __) => const SaasGate(
              requiresWorkspace: false, child: EmployeeWorkspacesScreen())),
      GoRoute(
          path: '/employee-workspaces/:workspaceId',
          builder: (_, state) => SaasGate(
              requiresWorkspace: false,
              child: EmployeeWorkspaceScreen(
                key: ValueKey(state.pathParameters['workspaceId']),
                workspaceId: state.pathParameters['workspaceId']!,
                initialName: state.extra as String?,
              ))),
      GoRoute(path: '/auth/callback', redirect: (_, state) => '/'),
      GoRoute(path: '/billing/return', redirect: (_, state) => '/billing'),
      // Old addresses of pages merged into Rooms and Financials.
      for (final old in ['/rooms/occupancy', '/rooms/manage'])
        GoRoute(path: old, redirect: (_, __) => '/rooms'),
      for (final old in ['/rooms/available', '/vacant-beds'])
        GoRoute(path: old, redirect: (_, __) => '/rooms?filter=available'),
      GoRoute(path: '/financials/tenants', redirect: (_, __) => '/financials'),
      ShellRoute(
          builder: (_, __, child) => SaasGate(child: HomeScreen(child: child)),
          routes: [
            GoRoute(
                path: '/dashboard',
                builder: (_, __) => const DashboardScreen()),
            GoRoute(
                path: '/rooms',
                builder: (_, state) => RoomsScreen(
                    period: state.uri.queryParameters['period'],
                    buildingId: state.uri.queryParameters['building'],
                    roomId: state.uri.queryParameters['room'],
                    filter: state.uri.queryParameters['filter'])),
            GoRoute(
                path: '/financials',
                builder: (_, __) => const TenantPaymentsScreen()),
            GoRoute(
                path: '/settings', builder: (_, __) => const SettingsScreen()),
            GoRoute(
                path: '/reports', builder: (_, __) => const ReportsScreen()),
            GoRoute(
                path: '/notifications',
                builder: (_, __) => const NotificationsScreen()),
            GoRoute(
                path: '/buildings',
                builder: (_, __) => const BuildingsManagementScreen()),
            GoRoute(
                path: '/bookings', builder: (_, __) => const BookingsScreen()),
            GoRoute(
                path: '/tenants',
                builder: (_, __) => const TenantsManagementScreen()),
            GoRoute(
                path: '/connect-google',
                builder: (_, __) => const ConnectedRoute()),
            GoRoute(
                path: '/rooms/:roomId/expenses',
                builder: (_, state) =>
                    RoomExpensesRoute(roomId: state.pathParameters['roomId']!)),
            GoRoute(
                path: '/tenants/:tenantId/rent-balance',
                builder: (_, state) => RentBalanceScreen(
                    tenantId: state.pathParameters['tenantId']!)),
          ]),
    ],
  );
}

class RouteNotFound extends StatelessWidget {
  const RouteNotFound({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Page not found')),
        body: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('This page could not be found.'),
          const SizedBox(height: 16),
          FilledButton(
              onPressed: () => context.go('/dashboard'),
              child: const Text('Go to dashboard')),
        ])),
      );
}

class AccountRouteFrame extends StatelessWidget {
  final Widget child;
  const AccountRouteFrame({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Column(children: [
        Material(
            child: SafeArea(
                bottom: false,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                      onPressed: () => context.canPop()
                          ? context.pop()
                          : context.go('/dashboard'),
                      icon: const Icon(CupertinoIcons.arrow_left),
                      label: const Text('Back to workspace')),
                ))),
        Expanded(child: child),
      ]);
}

class RoomExpensesRoute extends StatelessWidget {
  final String roomId;
  const RoomExpensesRoute({super.key, required this.roomId});
  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(
        builder: (context, state) {
          if (state is! ManagementLoaded || state.isLoading) {
            return const SkeletonPage(body: SkeletonDashboard());
          }
          final rooms = state.rooms.where((room) => room.roomId == roomId);
          if (rooms.isEmpty) return const RouteNotFound();
          return RoomExpensesScreen(room: rooms.first);
        },
      );
}

/// The surrounding workspace gate shows Google connection until authenticated.
class ConnectedRoute extends StatelessWidget {
  const ConnectedRoute({super.key});
  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) context.go('/dashboard');
    });
    return const SkeletonPage(body: SkeletonDashboard());
  }
}

class MembershipRoute extends StatefulWidget {
  const MembershipRoute({super.key});
  @override
  State<MembershipRoute> createState() => _MembershipRouteState();
}

class _MembershipRouteState extends State<MembershipRoute> {
  late Future<AccountAccess> _access = SubscriptionService.access();
  @override
  Widget build(BuildContext context) => FutureBuilder<AccountAccess>(
      future: _access,
      builder: (_, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SkeletonPage(body: SkeletonDetail());
        }
        return BillingScreen(
            access: snapshot.data,
            onRefresh: () => setState(() {
                  _access = SubscriptionService.access();
                }));
      });
}
