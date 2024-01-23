import 'package:flutter/material.dart';

/// 参考链接： https://github.com/vandadnp/flutter-tips-and-tricks/blob/main/tipsandtricks/multiple-gradients-in-container-in-flutter/multiple-gradients-in-container-in-flutter.md
class GradientContainerWidget extends StatelessWidget {
  final List<LinearGradient> linear;
  final Widget? child;

  /// 背景渐变容器
  const GradientContainerWidget({
    super.key,

    /// 多种渐变
    List<LinearGradient>? linear,
    this.child,
  }) : linear = linear ?? _linear;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: linear
          .map(
            (gradient) => Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: gradient,
                ),
                // 避免多次绘制widget
                child: linear.indexOf(gradient) == linear.length - 1 ||
                        linear.isEmpty
                    ? child
                    : null,
              ),
            ),
          )
          .toList(),
    );
  }
}

const _transparent = Color(0x00FFFFFF);

const _bottomRightGradient = LinearGradient(
  begin: Alignment.bottomCenter,
  end: Alignment.topCenter,
  stops: [0.4, 0.8],
  colors: [
    Color.fromARGB(255, 204, 208, 209),
    _transparent,
  ],
);

const _rightToLeftGradient = LinearGradient(
  begin: Alignment.centerRight,
  end: Alignment.centerLeft,
  stops: [0.5, 1],
  colors: [
    Color(0xFF793FDD),
    Color(0xFFFF56B6),
  ],
);

const _leftToRightGradinet = LinearGradient(
  begin: Alignment.centerLeft,
  end: Alignment.centerRight,
  stops: [0.5, 1],
  colors: [
    Color(0xFF793FDD),
    Color(0xFFFF56B6),
  ],
);

const _linear = [
  _leftToRightGradinet,
  _rightToLeftGradient,
  _bottomRightGradient,
];
