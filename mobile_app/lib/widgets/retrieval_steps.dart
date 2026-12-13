import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_theme.dart';

/// The four steps of a RAG answer: encode, search, fuse, write.
/// While [running], the steps light up one after the other.
class RetrievalSteps extends StatefulWidget {
  const RetrievalSteps({super.key, this.activeStep = 3, this.running = false});

  /// The step shown as active when not [running], from 0 to 3.
  final int activeStep;
  final bool running;

  static const labels = ['encoder', 'chercher', 'fusionner', 'rédiger'];

  @override
  State<RetrievalSteps> createState() => _RetrievalStepsState();
}

class _RetrievalStepsState extends State<RetrievalSteps> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final _time = ValueNotifier<double>(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate = !MediaQuery.disableAnimationsOf(context);
    if (animate && !_ticker.isActive) _ticker.start();
    if (!animate && _ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) => _time.value = elapsed.inMicroseconds / 1e6;

  /// Rough timing of a local answer: encoding and search are fast, writing is long.
  int _step(double seconds) {
    if (!widget.running) return widget.activeStep;
    if (seconds < 1.2) return 0;
    if (seconds < 2.6) return 1;
    if (seconds < 3.8) return 2;
    return 3;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ValueListenableBuilder<double>(
      valueListenable: _time,
      builder: (context, seconds, _) {
        final step = _step(seconds);
        return Semantics(
          label: 'Étape : ${RetrievalSteps.labels[step]}',
          child: Column(
            children: [
              CustomPaint(
                size: const Size(double.infinity, 16),
                painter: _RailPainter(step, (math.sin(seconds * 4) + 1) / 2, c.ink, c.background),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  for (var i = 0; i < 4; i++)
                    Expanded(
                      child: Text(
                        RetrievalSteps.labels[i],
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: i == step ? c.text : c.muted,
                          fontWeight: i == step ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RailPainter extends CustomPainter {
  _RailPainter(this.step, this.pulse, this.color, this.background);

  final int step;
  final double pulse;
  final Color color;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    double x(int i) => (i + 0.5) * size.width / 4;
    for (var i = 0; i < 3; i++) {
      canvas.drawLine(
        Offset(x(i), y),
        Offset(x(i + 1), y),
        Paint()
          ..strokeWidth = 1.5
          ..color = i < step ? color : color.withValues(alpha: 0.3),
      );
    }
    for (var i = 0; i < 4; i++) {
      final center = Offset(x(i), y);
      if (i == step) {
        canvas.drawCircle(center, 7 + pulse * 3, Paint()..color = color.withValues(alpha: 0.18 + 0.1 * pulse));
      }
      if (i <= step) {
        canvas.drawCircle(center, 5, Paint()..color = color);
      } else {
        canvas.drawCircle(center, 5, Paint()..color = background);
        canvas.drawCircle(
          center,
          5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = color.withValues(alpha: 0.5),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RailPainter oldDelegate) =>
      oldDelegate.step != step ||
      oldDelegate.pulse != pulse ||
      oldDelegate.color != color ||
      oldDelegate.background != background;
}
