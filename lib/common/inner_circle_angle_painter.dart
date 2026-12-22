import 'package:cupertino_ui/cupertino_ui.dart';

enum Direction { left, right }

class InnerCircleAnglePainter extends CustomPainter {
  final double circleSize;
  final Direction direction;
  final LinearGradient linearGradient;
  final double radius;

  /// 绘制内圆角
  InnerCircleAnglePainter({
    this.circleSize = 10,
    this.direction = Direction.right,
    this.linearGradient = const LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [Color(0xFF86FF30), Color(0xFF86FF30)],
      // stops: [0.1, 1],
    ),
    this.radius = 8,
  });

  bool get isRight => direction == Direction.right;

  @override
  void paint(Canvas canvas, Size size) {
    Paint paint = Paint()
      ..shader = linearGradient.createShader(
        Rect.fromLTWH(0, 0, size.width, size.height),
      );
    Path path = Path();
    path
      ..moveTo(radius, 0)
      ..lineTo(size.width - radius, 0)
      ..arcToPoint(
        Offset(size.width, radius),
        radius: Radius.circular(radius),
        clockwise: !isRight,
      )
      ..lineTo(size.width, size.height - radius)
      ..arcToPoint(
        Offset(size.width - radius, size.height),
        radius: Radius.circular(radius),
        clockwise: !isRight,
      )
      ..lineTo(radius, size.height)
      ..arcToPoint(
        Offset(0, size.height - radius),
        radius: Radius.circular(radius),
        clockwise: isRight,
      )
      ..lineTo(0, radius)
      ..arcToPoint(
        Offset(radius, 0),
        radius: Radius.circular(radius),
        clockwise: isRight,
      );

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return false;
  }
}
