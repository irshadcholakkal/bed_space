import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../data/services/app_update.dart';
import '../theme/app_theme.dart';

/// An icon that spins while [spinning] is true, e.g. while checking for or
/// installing an update.
class SpinningIcon extends StatefulWidget {
  final IconData icon;
  final bool spinning;
  final Color? color;
  final double? size;
  const SpinningIcon(this.icon,
      {super.key, required this.spinning, this.color, this.size});

  @override
  State<SpinningIcon> createState() => _SpinningIconState();
}

class _SpinningIconState extends State<SpinningIcon>
    with SingleTickerProviderStateMixin {
  late final _turns = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    if (widget.spinning) _turns.repeat();
  }

  @override
  void didUpdateWidget(SpinningIcon old) {
    super.didUpdateWidget(old);
    if (widget.spinning && !_turns.isAnimating) {
      _turns.repeat();
    } else if (!widget.spinning && _turns.isAnimating) {
      // Finish the current turn so the icon comes to rest upright.
      _turns.forward(from: _turns.value).then((_) => _turns.reset());
    }
  }

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
        turns: _turns,
        child: Icon(widget.icon, color: widget.color, size: widget.size),
      );
}

/// Wraps the whole app: shows "Update available" when a new release is
/// ready, and blocks the app with "Update required" for a forced release.
class AppUpdateGate extends StatefulWidget {
  final Widget child;
  const AppUpdateGate({super.key, required this.child});

  @override
  State<AppUpdateGate> createState() => _AppUpdateGateState();
}

class _AppUpdateGateState extends State<AppUpdateGate> {
  /// The release the person chose "Later" for; a newer one shows again.
  String? _dismissed;

  @override
  void initState() {
    super.initState();
    AppUpdate.start();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<AppUpdateStatus>(
        valueListenable: AppUpdate.status,
        builder: (context, status, child) {
          final release = status.available;
          final showBanner = release != null &&
              !status.mustUpdate &&
              (status.state == UpdateState.available ||
                  status.state == UpdateState.updating) &&
              _dismissed != release.version;
          return Stack(children: [
            child!,
            AnimatedPositioned(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              left: 12,
              right: 12,
              bottom: showBanner
                  ? 12 + MediaQuery.paddingOf(context).bottom
                  : -200,
              child: release == null || status.mustUpdate
                  ? const SizedBox.shrink()
                  : _UpdateBanner(
                      release: release,
                      updating: status.state == UpdateState.updating,
                      onLater: () =>
                          setState(() => _dismissed = release.version),
                    ),
            ),
            if (status.mustUpdate)
              Positioned.fill(
                child: _UpdateRequired(
                  release: release!,
                  updating: status.state == UpdateState.updating,
                ),
              ),
          ]);
        },
        child: widget.child,
      );
}

class _UpdateBanner extends StatelessWidget {
  final AppRelease release;
  final bool updating;
  final VoidCallback onLater;
  const _UpdateBanner(
      {required this.release, required this.updating, required this.onLater});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Material(
            elevation: 8,
            color: AppTheme.textColor,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(children: [
                SpinningIcon(CupertinoIcons.arrow_2_circlepath,
                    spinning: updating, color: Colors.white, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(updating ? 'Updating…' : 'A new version is ready',
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700)),
                      Text(
                          updating
                              ? 'The app will restart in a moment.'
                              : release.notes.isNotEmpty
                                  ? release.notes.first
                                  : 'Update to get the latest improvements.',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 13)),
                    ],
                  ),
                ),
                if (!updating) ...[
                  TextButton(
                    onPressed: onLater,
                    style: TextButton.styleFrom(
                        foregroundColor: Colors.white70),
                    child: const Text('Later'),
                  ),
                  FilledButton(
                    onPressed: AppUpdate.apply,
                    child: const Text('Update'),
                  ),
                ],
              ]),
            ),
          ),
        ),
      );
}

class _UpdateRequired extends StatelessWidget {
  final AppRelease release;
  final bool updating;
  const _UpdateRequired({required this.release, required this.updating});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black54,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(24),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color:
                                AppTheme.primaryColor.withValues(alpha: .1),
                            shape: BoxShape.circle,
                          ),
                          child: SpinningIcon(
                              CupertinoIcons.arrow_2_circlepath,
                              spinning: updating,
                              color: AppTheme.primaryColor,
                              size: 30),
                        ),
                        const SizedBox(height: 16),
                        const Text('Update required',
                            style: TextStyle(
                                fontSize: 22, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        Text(
                            'This version of Bedspace is no longer supported. '
                            'Update now to keep working. It takes a few seconds '
                            'and your data stays safe.',
                            style: const TextStyle(
                                color: AppTheme.secondaryTextColor)),
                        if (release.notes.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          const Text("What's new",
                              style: TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          for (final note in release.notes)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Padding(
                                    padding: EdgeInsets.only(top: 2),
                                    child: Icon(Icons.check_circle,
                                        size: 16,
                                        color: AppTheme.successColor),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(note)),
                                ],
                              ),
                            ),
                        ],
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: updating ? null : AppUpdate.apply,
                            style: FilledButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14)),
                            child: Text(
                                updating ? 'Updating…' : 'Update now'),
                          ),
                        ),
                        if (release.appVersion.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Center(
                            child: Text('New version ${release.label}',
                                style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.secondaryTextColor)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
