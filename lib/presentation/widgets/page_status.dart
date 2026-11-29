import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'error_info.dart';

const _bone = Color(0xFFECECEF);
const _shine = Color(0xFFF7F7F9);

/// Sweeps a soft highlight across [child]'s skeleton shapes. Static when the
/// platform asks for reduced motion.
class Shimmer extends StatefulWidget {
  final Widget child;
  const Shimmer({super.key, required this.child});
  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ShimmerScope(
        state: this,
        animating: _controller.isAnimating,
        child: Semantics(
            label: 'Loading',
            liveRegion: true,
            child: ExcludeSemantics(child: widget.child)),
      );
}

/// Shares one sweep with every [SkeletonBox] inside a [Shimmer], so only the
/// placeholder shapes shine (not card backgrounds) and the highlight moves
/// across the whole page as a single band.
class _ShimmerScope extends InheritedWidget {
  final _ShimmerState state;
  final bool animating;
  const _ShimmerScope(
      {required this.state, required this.animating, required super.child});
  @override
  bool updateShouldNotify(_ShimmerScope old) => animating != old.animating;
}

class _Slide extends GradientTransform {
  final double t;
  const _Slide(this.t);
  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (t * 2 - 1), 0, 0);
}

/// One grey placeholder shape. [widthFactor] is a fraction of the row width.
class SkeletonBox extends StatelessWidget {
  final double? width, widthFactor;
  final double height, radius;
  const SkeletonBox(
      {super.key,
      this.width,
      this.widthFactor,
      this.height = 12,
      this.radius = 6});
  @override
  Widget build(BuildContext context) {
    Widget box = Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
            color: _bone, borderRadius: BorderRadius.circular(radius)));
    final scope = context.dependOnInheritedWidgetOfExactType<_ShimmerScope>();
    if (scope != null && scope.animating) {
      final shimmer = scope.state;
      box = AnimatedBuilder(
        animation: shimmer._controller,
        child: box,
        builder: (context, child) {
          // Position this shape's slice of the page-wide gradient.
          final area = shimmer.context.findRenderObject() as RenderBox?;
          final self = context.findRenderObject() as RenderBox?;
          if (area == null || self == null || !area.hasSize || !self.hasSize) {
            return child!;
          }
          final offset = self.localToGlobal(Offset.zero, ancestor: area);
          return ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (_) => LinearGradient(
              colors: const [_bone, _shine, _bone],
              stops: const [0.35, 0.5, 0.65],
              transform: _Slide(shimmer._controller.value),
            ).createShader(Rect.fromLTWH(
                -offset.dx, -offset.dy, area.size.width, area.size.height)),
            child: child,
          );
        },
      );
    }
    return widthFactor == null
        ? box
        : FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: widthFactor,
            child: box);
  }
}

Widget _card(List<Widget> children) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFEFEFEF))),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );

Widget _listCard() => _card(const [
      Row(children: [
        Expanded(child: SkeletonBox(widthFactor: .55, height: 16)),
        SkeletonBox(width: 64, height: 22, radius: 11),
      ]),
      SizedBox(height: 14),
      SkeletonBox(height: 6, radius: 3),
      SizedBox(height: 12),
      SkeletonBox(widthFactor: .45),
      SizedBox(height: 8),
      SkeletonBox(widthFactor: .7, height: 10),
    ]);

/// Placeholder for list pages: optional search/filter header, then cards.
class SkeletonList extends StatelessWidget {
  final int items;
  final bool header;
  final EdgeInsetsGeometry padding;
  const SkeletonList(
      {super.key,
      this.items = 6,
      this.header = true,
      this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 16)});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: padding,
          children: [
            if (header) ...[
              const SkeletonBox(height: 46, radius: 12),
              const SizedBox(height: 12),
              const Row(children: [
                SkeletonBox(width: 64, height: 32, radius: 16),
                SizedBox(width: 8),
                SkeletonBox(width: 92, height: 32, radius: 16),
                SizedBox(width: 8),
                SkeletonBox(width: 80, height: 32, radius: 16),
              ]),
              const SizedBox(height: 20),
            ],
            for (var i = 0; i < items; i++) _listCard(),
          ],
        ),
      );
}

/// Placeholder for overview pages: summary tiles, then a list.
class SkeletonDashboard extends StatelessWidget {
  const SkeletonDashboard({super.key});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            const SkeletonBox(widthFactor: .4, height: 22),
            const SizedBox(height: 16),
            for (var row = 0; row < 2; row++) ...[
              Row(children: [
                for (var i = 0; i < 2; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(
                      child: _card(const [
                    SkeletonBox(widthFactor: .5, height: 10),
                    SizedBox(height: 12),
                    SkeletonBox(widthFactor: .7, height: 22),
                  ])),
                ],
              ]),
            ],
            const SizedBox(height: 12),
            const SkeletonBox(widthFactor: .3, height: 16),
            const SizedBox(height: 12),
            for (var i = 0; i < 3; i++) _listCard(),
          ],
        ),
      );
}

/// Placeholder for one record: heading block, then label/value rows.
class SkeletonDetail extends StatelessWidget {
  const SkeletonDetail({super.key});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            _card(const [
              SkeletonBox(widthFactor: .5, height: 20),
              SizedBox(height: 10),
              SkeletonBox(widthFactor: .35),
              SizedBox(height: 20),
              SkeletonBox(widthFactor: .6, height: 28),
            ]),
            _card([
              for (var i = 0; i < 5; i++) ...[
                if (i > 0) const SizedBox(height: 16),
                const Row(children: [
                  Expanded(child: SkeletonBox(widthFactor: .5)),
                  SkeletonBox(width: 72),
                ]),
              ],
            ]),
          ],
        ),
      );
}

/// A whole-screen placeholder (app bar plus list) for routes and gates that
/// load before their own screen can draw.
class SkeletonPage extends StatelessWidget {
  final Widget body;
  const SkeletonPage({super.key, this.body = const SkeletonList()});
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFF7F7F7),
        appBar: AppBar(
          backgroundColor: const Color(0xFFF7F7F7),
          title: const Shimmer(child: SkeletonBox(width: 120, height: 18)),
        ),
        body: body,
      );
}

/// Full-page failure: what happened, what it means, and how to recover.
class PageError extends StatefulWidget {
  final Object? error;

  /// Overrides the title derived from [error], for context-specific pages.
  final String? title;

  /// A short code people can quote to support, shown under the message.
  final String? reference;
  final VoidCallback? onRetry;
  final String retryLabel;
  final Widget? secondaryAction;
  const PageError(
      {super.key,
      required this.error,
      this.title,
      this.reference,
      this.onRetry,
      this.retryLabel = 'Try again',
      this.secondaryAction});
  @override
  State<PageError> createState() => _PageErrorState();
}

class _PageErrorState extends State<PageError> {
  bool _details = false;
  @override
  Widget build(BuildContext context) {
    final info = describeError(widget.error);
    final color =
        info.isTransient ? AppTheme.secondaryTextColor : AppTheme.errorColor;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(
                radius: 28,
                backgroundColor: color.withValues(alpha: .1),
                child: Icon(info.icon, color: color, size: 28)),
            const SizedBox(height: 16),
            Text(widget.title ?? info.title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textColor)),
            const SizedBox(height: 8),
            Text(info.message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppTheme.secondaryTextColor, height: 1.5)),
            if (widget.reference != null) ...[
              const SizedBox(height: 8),
              Text('Reference: ${widget.reference}',
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.secondaryTextColor)),
            ],
            if (widget.onRetry != null) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                  onPressed: widget.onRetry,
                  icon: const Icon(CupertinoIcons.arrow_clockwise, size: 18),
                  label: Text(widget.retryLabel)),
            ],
            if (widget.secondaryAction != null) widget.secondaryAction!,
            if (info.details.isNotEmpty && info.details != info.message) ...[
              const SizedBox(height: 8),
              TextButton(
                  style: TextButton.styleFrom(
                      foregroundColor: AppTheme.secondaryTextColor,
                      textStyle:
                          const TextStyle(decoration: TextDecoration.none)),
                  onPressed: () => setState(() => _details = !_details),
                  child: Text(_details
                      ? 'Hide technical details'
                      : 'Technical details')),
              if (_details)
                SelectableText(info.details,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.secondaryTextColor)),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Nothing to show yet, with a way forward.
class PageEmpty extends StatelessWidget {
  final IconData icon;
  final String title, message;
  final String? actionLabel;
  final VoidCallback? onAction;
  const PageEmpty(
      {super.key,
      required this.icon,
      required this.title,
      required this.message,
      this.actionLabel,
      this.onAction});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 40, color: AppTheme.secondaryTextColor),
            const SizedBox(height: 16),
            Text(title,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppTheme.secondaryTextColor, height: 1.5)),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ]),
        ),
      );
}

/// Shows a readable message for a failed action, as a snackbar.
void showErrorSnackBar(BuildContext context, Object? error,
    {VoidCallback? onRetry}) {
  final info = describeError(error);
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text('${info.title}. ${info.message}'),
      action: onRetry == null
          ? null
          : SnackBarAction(label: 'Retry', onPressed: onRetry),
    ));
}
