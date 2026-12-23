import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// The Paceon mark: a P drawn as one stroke, road into lap, left open at the finish.
class PaceonMark extends StatelessWidget {
  const PaceonMark({super.key, this.size = 48, this.color, this.progress = 1});
  final double size, progress;
  final Color? color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Paceon',
    child: CustomPaint(size: Size.square(size), painter: _MarkPainter(color ?? context.colors.voltInk, progress)),
  );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color, this.progress);
  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    final path = Path()
      ..moveTo(30 * s, 88 * s)
      ..lineTo(30 * s, 40 * s)
      ..arcTo(Rect.fromCircle(center: Offset(54 * s, 38 * s), radius: 24 * s), math.pi, math.pi * 1.54, false);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 15 * s
      ..strokeCap = StrokeCap.round;
    for (final m in path.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * progress), stroke);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.progress != progress || old.color != color;
}

class PaceonWordmark extends StatelessWidget {
  const PaceonWordmark({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      PaceonMark(size: size * 1.1),
      SizedBox(width: size * .12),
      ExcludeSemantics(
        child: Text('paceon', style: display(size, color: context.colors.ink)),
      ),
    ],
  );
}
