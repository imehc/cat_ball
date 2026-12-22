import 'package:cupertino_ui/cupertino_ui.dart';

import 'dart:math' as math;

class GradientRing extends StatelessWidget {
  const GradientRing({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(200, 200),
      painter: GradientRingPainter(),
    );
  }
}

class GradientRingPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    double strokeWidth = 2;
    double radius = math.min(size.width, size.height) / 2 - strokeWidth / 2;
    Offset center = Offset(size.width / 2, size.height / 2);

    Paint paint = Paint()
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFF79CCE9).withValues(alpha: 0.0), // 上方透明
          const Color(0xFF79CCE9).withValues(alpha: 0.5), // 过渡颜色
          const Color(0xFF79CCE9), // 中间颜色
          const Color(0xFF79CCE9).withValues(alpha: 0.5), // 过渡颜色
          const Color(0xFF79CCE9).withValues(alpha: 0.0), // 下方透明
        ],
        stops: const [0.2, 0.4, 0.5, 0.6, 0.8], // 设置更多的颜色停止点
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      0,
      math.pi * 2,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return false; // 根据需要决定是否需要重绘
  }
}
