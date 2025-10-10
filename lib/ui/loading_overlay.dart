// lib/ui/loading_overlay.dart
import 'package:flutter/material.dart';
import 'package:concrete_plans/ui/ui_loading.dart';
import 'dart:math' as math;

/// Full-screen modal overlay that listens to UiLoading.notifier.
/// Add a single <LoadingOverlay/> at the app root (via MaterialApp.builder).
class LoadingOverlay extends StatelessWidget {
  const LoadingOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: UiLoading.notifier,
      builder: (context, count, _) {
        final visible = count > 0;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: !visible
              ? const SizedBox.shrink()
              : Stack(
                  key: const ValueKey('app-loading-overlay'),
                  children: const [
                    // Blocks interactions with everything underneath
                    ModalBarrier(
                      dismissible: false,
                      color: Colors.black54, // opaque enough for contrast
                    ),

                    // Centered dash-chase arc spinner
                    Center(child: ArcChaseSpinner(size: 40)),
                  ],
                ),
        );
      },
    );
  }
}

/// Four short white arc segments chase around a ring (monochrome, minimal).
class ArcChaseSpinner extends StatefulWidget {
  const ArcChaseSpinner({
    super.key,
    this.size = 40,
    this.strokeWidth = 3.0,
    this.segments = 4,
    this.sweepRadians = math.pi / 5, // ~36°
    this.duration = const Duration(milliseconds: 1100),
  });

  final double size;
  final double strokeWidth;
  final int segments;
  final double sweepRadians;
  final Duration duration;

  @override
  State<ArcChaseSpinner> createState() => _ArcChaseSpinnerState();
}

class _ArcChaseSpinnerState extends State<ArcChaseSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: widget.duration)..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          return CustomPaint(
            painter: _ArcChasePainter(
              progress: _c.value,
              strokeWidth: widget.strokeWidth,
              segments: widget.segments,
              sweep: widget.sweepRadians,
            ),
          );
        },
      ),
    );
  }
}

class _ArcChasePainter extends CustomPainter {
  _ArcChasePainter({
    required this.progress,
    required this.strokeWidth,
    required this.segments,
    required this.sweep,
  });

  final double progress; // 0..1
  final double strokeWidth;
  final int segments;
  final double sweep;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final center = Offset(size.width / 2, size.height / 2);
    final ringRect = Rect.fromCircle(center: center, radius: radius);

    // Segment spacing
    final double step = (2 * math.pi) / segments;

    // Draw segments with a trailing fade (front is brightest).
    for (int i = 0; i < segments; i++) {
      // Phase shift so they “chase” each other around the circle
      final startAngle = (progress * 2 * math.pi) + (i * step);

      // Fade tail (front = 1.0, then 0.75, 0.5, 0.3)
      final double alphaFactor = [1.0, 0.75, 0.5, 0.3][i % 4];

      final paint = Paint()
        ..color = Colors.white.withOpacity(alphaFactor)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(ringRect, startAngle, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ArcChasePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.segments != segments ||
        oldDelegate.sweep != sweep;
  }
}