import 'package:flutter/material.dart';

/// 环形计时进度
///
/// 用两层 [CircularProgressIndicator] 叠出来：
/// 底层是灰色的完整圆环（轨道），上层是带颜色的进度弧。
/// 中间空出来给调用方塞文字。
class CircularTimer extends StatelessWidget {
  const CircularTimer({
    super.key,
    required this.progress,
    required this.ringColor,
    required this.trackColor,
    required this.center,
    this.size = 230,
    this.strokeWidth = 16,
  });

  /// 进度 0.0 ~ 1.0
  final double progress;

  /// 进度弧颜色
  final Color ringColor;

  /// 轨道颜色
  final Color trackColor;

  /// 圆环正中间的内容
  final Widget center;

  /// 直径
  final double size;

  /// 环宽
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: 1,
              strokeWidth: strokeWidth,
              color: trackColor,
              strokeCap: StrokeCap.round,
            ),
          ),
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              strokeWidth: strokeWidth,
              color: ringColor,
              strokeCap: StrokeCap.round,
            ),
          ),
          center,
        ],
      ),
    );
  }
}
