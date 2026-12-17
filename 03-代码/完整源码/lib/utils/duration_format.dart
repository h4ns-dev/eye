/// 时长格式化工具
library;

/// 把时长格式化成 `MM:SS` 或 `H:MM:SS`
///
/// 例：`00:45`、`12:34`、`1:05:00`
String formatClock(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;

  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');

  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// 把时长格式化成中文口语形式
///
/// 例：`3 分 12 秒`、`1 小时 5 分 3 秒`
String formatHuman(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;

  if (h > 0) {
    return m > 0 ? '$h 小时 $m 分 $s 秒' : '$h 小时 $s 秒';
  }
  if (m > 0) return '$m 分 $s 秒';
  return '$s 秒';
}

/// 把分钟数格式化成口语形式
///
/// 例：`45 分钟`、`1 小时 15 分钟`
String formatMinutes(int minutes) {
  if (minutes < 60) return '$minutes 分钟';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h 小时' : '$h 小时 $m 分钟';
}

/// TimeOfDay 风格的时间文本，例：`22:05`
String formatHm(int hour, int minute) {
  return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}
