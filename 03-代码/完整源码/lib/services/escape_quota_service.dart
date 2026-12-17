import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/eye_log.dart';

/// 应急退出额度 —— 重度提醒唯一的「逃生口」（FR-06）
///
/// ## 规则
///
/// - **每天 3 次**，只有重度提醒能用（轻度不用关，中度本来就有关闭按钮）
/// - **每天 0 点重置**：跨天后自动回到 3 次
/// - 用完就没了：重度弹窗照常走完那 1 分钟，**不缩短也不延长**（Q11）
///
/// ## 为什么单独一个类
///
/// 它和「用户设置」不是一回事 —— [SettingsService] 存的是用户主动选的偏好，
/// 这份存的是**系统记账**（今天已经用掉几次）。混在一起会让设置的语义变浑，
/// 而且重置逻辑（跨天清零）也没地方放。
///
/// 记账要落地，否则用户重启一次 App 就等于白捡 3 次机会。
class EscapeQuotaService {
  EscapeQuotaService._();

  static final EscapeQuotaService instance = EscapeQuotaService._();

  /// 每天可用的次数
  static const int dailyLimit = 3;

  static const String _kUsedDate = 'escape_used_date';
  static const String _kUsedCount = 'escape_used_count';

  /// 今天已经用掉的次数
  int _used = 0;

  /// 内存里这份记账对应哪一天（`2026-09-14` 这种形式）
  late String _dateKey = _todayKey();

  /// 今日剩余次数
  int get remaining => (dailyLimit - _used).clamp(0, dailyLimit);

  /// 今日额度是否已经用完
  bool get exhausted => remaining <= 0;

  /// 今日已用次数
  int get usedToday => _used;

  /// 启动时调一次：把落地过的记账读回来
  ///
  /// 读的时候就会顺带处理跨天重置，所以不用额外的定时器去卡 0 点。
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedDate = prefs.getString(_kUsedDate);
      final savedUsed = prefs.getInt(_kUsedCount) ?? 0;

      if (savedDate == _dateKey) {
        _used = savedUsed.clamp(0, dailyLimit);
      } else {
        // 上次记账不是今天 —— 新的一天，清零
        _used = 0;
        await _persist(prefs);
      }
    } catch (e) {
      // 存储坏了就当作「今天还没用过」，宁可多给几次也不要卡死用户
      eyeLog('读取应急额度失败：$e');
      _used = 0;
    }
  }

  /// 重新从存储里对齐一次（跨天时重置）
  ///
  /// 弹窗每次出现前调一下即可 —— 这样 App 挂着跨过 0 点时也能自动恢复额度。
  Future<int> refresh() async {
    await _rollOverIfNeeded();
    return remaining;
  }

  /// 消耗一次额度。
  ///
  /// 返回**扣除后的剩余次数**；额度已经用完则返回 `-1`，表示这次没有扣成，
  /// 调用方不应关闭弹窗。
  Future<int> consume() async {
    await _rollOverIfNeeded();
    if (exhausted) return -1;

    _used += 1;
    try {
      final prefs = await SharedPreferences.getInstance();
      await _persist(prefs);
    } catch (e) {
      // 写不进去也不该拦住用户退出 —— 只是在这次运行里记账
      eyeLog('保存应急额度失败：$e');
    }
    return remaining;
  }

  /// 把内存记账清回满额（只给测试和调试用）
  @visibleForTesting
  Future<void> reset() async {
    _used = 0;
    _dateKey = _todayKey();
    try {
      final prefs = await SharedPreferences.getInstance();
      await _persist(prefs);
    } catch (_) {
      // 忽略
    }
  }

  /// 日期变了就清零
  Future<void> _rollOverIfNeeded() async {
    final today = _todayKey();
    if (today == _dateKey) return;

    _dateKey = today;
    _used = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      await _persist(prefs);
    } catch (_) {
      // 忽略
    }
  }

  Future<void> _persist(SharedPreferences prefs) async {
    await prefs.setString(_kUsedDate, _dateKey);
    await prefs.setInt(_kUsedCount, _used);
  }

  /// 本地日期 key：`2026-09-14`
  ///
  /// 用本地时间而不是 UTC —— 「0 点重置」里的 0 点是用户墙上钟的 0 点。
  static String _todayKey() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }
}
