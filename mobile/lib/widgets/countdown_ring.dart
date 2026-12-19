import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../services/app_state.dart';
import '../theme/xcard_theme.dart';

/// Smooth circular countdown ring rendered via CustomPainter.
/// Colors shift cleanly: normal (sky indigo) -> warning <=10s (gold) -> urgent <=5s (coral).
class CountdownRingWidget extends StatelessWidget {
  final int? remainingSeconds;
  final int? totalSeconds;
  final double size;
  final double strokeWidth;
  final Widget? child;

  const CountdownRingWidget({
    super.key,
    required this.remainingSeconds,
    required this.totalSeconds,
    this.size = 44,
    this.strokeWidth = 3.2,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final rem = remainingSeconds;
    final total = totalSeconds;
    final active = rem != null && total != null && total > 0;
    final fraction = active ? (rem / total).clamp(0.0, 1.0) : 0.0;
    final color = !active
        ? XCardColors.line
        : rem <= 5
        ? XCardColors.coral
        : rem <= 10
        ? XCardColors.gold
        : XCardColors.sky;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (active)
            CustomPaint(
              size: Size.square(size),
              painter: _RingPainter(
                fraction: fraction,
                color: color,
                trackColor: color.withValues(alpha: 0.16),
                strokeWidth: strokeWidth,
              ),
            ),
          if (child != null)
            child!
          else if (active)
            Text(
              '${rem}s',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: size * 0.27,
                fontWeight: FontWeight.w800,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double fraction;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  const _RingPainter({
    required this.fraction,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    final sweepPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * fraction,
      false,
      sweepPaint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Self-contained 250ms ticker widget that ONLY rebuilds lightweight timer UI,
/// never triggering full table rebuilds.
class LiveTurnTimerBuilder extends StatefulWidget {
  final XCardAppState appState;
  final Widget Function(BuildContext context, int? remaining, int? total)
  builder;

  const LiveTurnTimerBuilder({
    super.key,
    required this.appState,
    required this.builder,
  });

  @override
  State<LiveTurnTimerBuilder> createState() => _LiveTurnTimerBuilderState();
}

class _LiveTurnTimerBuilderState extends State<LiveTurnTimerBuilder> {
  Timer? _timer;
  int? _lastRemaining;

  @override
  void initState() {
    super.initState();
    _syncTimer();
    widget.appState.addListener(_onStateChanged);
  }

  @override
  void didUpdateWidget(LiveTurnTimerBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appState != widget.appState) {
      oldWidget.appState.removeListener(_onStateChanged);
      widget.appState.addListener(_onStateChanged);
      _syncTimer();
    }
  }

  void _onStateChanged() {
    _syncTimer();
    if (mounted) setState(() {});
  }

  void _syncTimer() {
    final hasDeadline = widget.appState.roomState?.turnDeadlineAt != null;
    if (hasDeadline && _timer == null) {
      _lastRemaining = widget.appState.remainingTurnSeconds();
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted) return;
        final next = widget.appState.remainingTurnSeconds();
        if (next != _lastRemaining) {
          setState(() => _lastRemaining = next);
        }
      });
    } else if (!hasDeadline && _timer != null) {
      _timer?.cancel();
      _timer = null;
      _lastRemaining = null;
    }
  }

  @override
  void dispose() {
    widget.appState.removeListener(_onStateChanged);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rem = widget.appState.remainingTurnSeconds();
    final total = widget.appState.roomState?.turnDurationSeconds;
    return widget.builder(context, rem, total);
  }
}

/// Compact linear countdown progress bar used in the Turn Spotlight banner.
class TurnCountdownBar extends StatelessWidget {
  final int? remainingSeconds;
  final int? totalSeconds;

  const TurnCountdownBar({
    super.key,
    required this.remainingSeconds,
    required this.totalSeconds,
  });

  @override
  Widget build(BuildContext context) {
    final rem = remainingSeconds;
    final total = totalSeconds;
    if (rem == null || total == null || total <= 0) {
      return const SizedBox.shrink();
    }
    final fraction = (rem / total).clamp(0.0, 1.0);
    final color = rem <= 5
        ? XCardColors.coral
        : rem <= 10
        ? XCardColors.gold
        : XCardColors.sky;

    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(
        value: fraction,
        minHeight: 4,
        backgroundColor: color.withValues(alpha: 0.16),
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }
}
