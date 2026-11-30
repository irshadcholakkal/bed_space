import 'package:go_router/go_router.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/services/subscription_service.dart';
import '../../data/services/saas_service.dart';
import 'billing_screen.dart';
import '../widgets/membership_banner.dart';
import '../widgets/page_status.dart';
import '../widgets/payment_grace_banner.dart';

class SubscriptionGate extends StatefulWidget {
  final Widget child;
  final Future<AccountAccess> Function()? loadAccess;

  /// Last confirmed membership saved on this device; defaults to
  /// [SubscriptionService.cachedAccess] when [loadAccess] is not overridden.
  final Future<AccountAccess?> Function()? loadCachedAccess;
  const SubscriptionGate(
      {super.key, required this.child, this.loadAccess, this.loadCachedAccess});
  @override
  State<SubscriptionGate> createState() => _SubscriptionGateState();
}

class _SubscriptionGateState extends State<SubscriptionGate>
    with WidgetsBindingObserver {
  static bool _noticeShownThisLaunch = false;
  bool _showNotice = false;
  Timer? _noticeTimer;
  AccountAccess? _access;
  MembershipCheckFailure _failure = MembershipCheckFailure.connection;
  Timer? _timer;
  bool _loading = true, _failed = false, _requesting = false;
  bool _closedForDenial = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _openFromCache().whenComplete(_refresh);
  }

  /// Offline first: open with the last confirmed membership, if still valid,
  /// instead of making every launch wait for the server.
  Future<void> _openFromCache() async {
    final load = widget.loadCachedAccess ??
        (widget.loadAccess == null ? SubscriptionService.cachedAccess : null);
    if (load == null) return;
    final cached = await load().catchError((Object _) => null);
    if (!mounted || cached == null || _access != null) return;
    setState(() {
      _access = cached;
      _loading = false;
    });
  }

  /// A saved membership that still grants access keeps the workspace open
  /// when the server simply cannot be reached.
  bool get _canKeepOpen =>
      _access?.allowed == true &&
      _access!.accessUntil.isAfter(DateTime.now().toUtc());

  @override
  void dispose() {
    _timer?.cancel();
    _noticeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    if (_requesting) return;
    _requesting = true;
    try {
      final access = await (widget.loadAccess ?? SubscriptionService.access)()
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      if (access.allowed) _closedForDenial = false;
      if (access.allowed && !_noticeShownThisLaunch) {
        _noticeShownThisLaunch = true;
        _showNotice = true;
        _noticeTimer = Timer(const Duration(seconds: 5), () {
          if (mounted) setState(() => _showNotice = false);
        });
      }
      setState(() {
        _access = access;
        _loading = false;
        _failed = false;
      });
      _timer?.cancel();
      final remaining = access.accessUntil.difference(access.serverNow);
      final delay = access.allowed && remaining < const Duration(minutes: 1)
          ? remaining
          : const Duration(minutes: 1);
      _timer = Timer(delay.isNegative ? Duration.zero : delay, () {
        if (mounted) {
          if (access.allowed && remaining <= const Duration(minutes: 1)) {
            setState(() {
              _loading = true;
              _access = null;
            });
          }
          _refresh();
        }
      });
      if (!access.allowed) _closeWorkspaceRoutes();
    } catch (error) {
      final failure = MembershipCheckFailure.fromError(error);
      if (mounted &&
          _canKeepOpen &&
          failure == MembershipCheckFailure.connection) {
        // Offline or slow: stay open on the saved membership and retry later.
        _timer?.cancel();
        _timer = Timer(const Duration(minutes: 1), _refresh);
        return;
      }
      if (mounted) {
        setState(() {
          _failed = true;
          _failure = MembershipCheckFailure.fromError(error);
          _loading = false;
          _access = null;
        });
        _closeWorkspaceRoutes();
      }
    } finally {
      _requesting = false;
    }
  }

  void _closeWorkspaceRoutes() {
    if (_closedForDenial) return;
    _closedForDenial = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(context).popUntil(
            (route) => route.isFirst || route.settings.name == '/admin');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SkeletonPage();
    }
    if (_failed) {
      return Scaffold(
          body: PageError(
              title: 'Could not check your membership',
              error: _failure.message,
              reference: _failure.reference,
              onRetry: _refresh,
              secondaryAction: TextButton(
                  onPressed: () => SaasService.client.auth.signOut(),
                  child: const Text('Sign out'))));
    }
    if (_access?.allowed != true) {
      return BillingScreen(access: _access, onRefresh: _refresh);
    }
    final access = _access!;
    return Column(children: [
      // A failed renewal: stays visible until fixed or the grace period ends.
      if (access.inGrace && access.graceUntil != null)
        PaymentGraceBanner(
            graceUntil: access.graceUntil!, now: access.serverNow)
      else if (_showNotice)
        MembershipBanner(
          isTrial: access.paidUntil == null,
          onPressed: () => context.push('/billing'),
        ),
      Expanded(child: widget.child),
    ]);
  }
}
