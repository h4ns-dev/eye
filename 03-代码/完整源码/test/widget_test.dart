import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:eye/models/app_settings.dart';
import 'package:eye/models/reminder_strength.dart';
import 'package:eye/models/takeover_mode.dart';
import 'package:eye/services/escape_quota_service.dart';
import 'package:eye/services/settings_controller.dart';
import 'package:eye/services/settings_service.dart';
import 'package:eye/services/timer_controller.dart';
import 'package:eye/utils/duration_format.dart';

void main() {
  // ════════════════════════════════════════════════════════════
  group('时长格式化', () {
    test('不足一小时用 MM:SS', () {
      expect(formatClock(const Duration(seconds: 0)), '00:00');
      expect(formatClock(const Duration(seconds: 59)), '00:59');
      expect(formatClock(const Duration(minutes: 45)), '45:00');
      expect(formatClock(const Duration(minutes: 12, seconds: 34)), '12:34');
    });

    test('超过一小时带小时位', () {
      expect(formatClock(const Duration(hours: 1, minutes: 5)), '1:05:00');
    });

    test('负数当成 0 处理', () {
      expect(formatClock(const Duration(seconds: -10)), '00:00');
    });

    test('中文口语形式', () {
      expect(formatHuman(const Duration(seconds: 45)), '45 秒');
      expect(formatHuman(const Duration(minutes: 3, seconds: 12)), '3 分 12 秒');
      expect(formatMinutes(45), '45 分钟');
      expect(formatMinutes(60), '1 小时');
      expect(formatMinutes(75), '1 小时 15 分钟');
    });
  });

  // ════════════════════════════════════════════════════════════
  group('提醒强度', () {
    test('只有重度不可关闭', () {
      expect(ReminderStrength.light.closable, isTrue);
      expect(ReminderStrength.medium.closable, isTrue);
      expect(ReminderStrength.heavy.closable, isFalse);
    });

    test('三级强度的遮罩都不响应点击（防误触）', () {
      // 回归护栏：曾经弹窗的 barrierDismissible 被绑成了 closable，
      // 于是中度（可关）变成「点屏幕任何位置都消失」——
      // 用户误触一下提醒就没了，还直接开始下一轮倒计时。
      // 「可关」只意味着有明确入口（右上角 × 或「我知道了」），不是点哪都能关。
      for (final s in ReminderStrength.values) {
        expect(
          s.barrierDismissible,
          isFalse,
          reason: '${s.label}提醒的遮罩不该吃掉点击',
        );
      }
    });

    test('非法存储值回落到中度', () {
      expect(ReminderStrength.fromStorage('heavy'), ReminderStrength.heavy);
      expect(ReminderStrength.fromStorage(null), ReminderStrength.medium);
      expect(ReminderStrength.fromStorage('乱码'), ReminderStrength.medium);
    });
  });

  // ════════════════════════════════════════════════════════════
  group('计时内核', () {
    test('初始状态是待启动，不计时', () {
      final t = TimerController(targetMinutes: 45);
      addTearDown(t.dispose);

      expect(t.phase, TimerPhase.idle);
      expect(t.isIdle, isTrue);
      expect(t.elapsed, Duration.zero);
      expect(t.progress, 0);
      expect(t.targetMinutes, 45);
    });

    test('开始后进入运行态', () {
      final t = TimerController(targetMinutes: 1);
      addTearDown(t.dispose);

      t.startWith(minutes: 30);
      expect(t.isRunning, isTrue);
      expect(t.targetMinutes, 30);
      expect(t.elapsed.inMilliseconds, lessThan(3000));
      // 剩余时长 = 目标 - 已用，允许几毫秒的采样误差
      expect(t.remaining, lessThanOrEqualTo(t.target));
      expect(
        t.remaining.inMilliseconds,
        greaterThan(t.target.inMilliseconds - 3000),
      );
    });

    test('停用后回到待启动并清零', () {
      final t = TimerController(targetMinutes: 1);
      addTearDown(t.dispose);

      t.startWith(minutes: 30);
      t.stop();

      expect(t.isIdle, isTrue);
      expect(t.elapsed, Duration.zero);
      expect(t.progress, 0);
    });

    test('运行中改时长会立即重置本轮计时（Q1）', () async {
      final t = TimerController(targetMinutes: 1);
      addTearDown(t.dispose);

      t.startWith(minutes: 1);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final before = t.elapsed;
      expect(before.inMilliseconds, greaterThanOrEqualTo(1000));

      t.updateTargetMinutes(30);
      expect(t.targetMinutes, 30);
      // 重置后已用时长应该明显小于重置前
      expect(t.elapsed.inMilliseconds, lessThan(before.inMilliseconds));
    });

    test('改成一个相同的时长不会打断计时', () async {
      final t = TimerController(targetMinutes: 45);
      addTearDown(t.dispose);

      t.startWith(minutes: 45);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final before = t.elapsed;

      t.updateTargetMinutes(45); // 值没变
      expect(
        t.elapsed.inMilliseconds,
        greaterThanOrEqualTo(before.inMilliseconds),
      );
    });

    test('时长超出范围会被夹到合法区间', () {
      final t = TimerController(targetMinutes: 45);
      addTearDown(t.dispose);

      t.startWith(minutes: 99999);
      expect(t.targetMinutes, 600);

      t.updateTargetMinutes(-5);
      expect(t.targetMinutes, 1);
    });

    test('提醒结束后开新一轮，重新起算（Q2）', () async {
      final t = TimerController(targetMinutes: 1);
      addTearDown(t.dispose);

      t.startWith(minutes: 1);
      await Future<void>.delayed(const Duration(milliseconds: 1100));

      t.beginNextRound();
      expect(t.isRunning, isTrue);
      expect(t.elapsed.inMilliseconds, lessThan(1000));
    });

    test('停用后不再有心跳在跑', () async {
      final t = TimerController(targetMinutes: 1);
      addTearDown(t.dispose);

      t.startWith(minutes: 1);
      t.stop();

      var notified = 0;
      void listener() => notified += 1;
      t.addListener(listener);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      t.removeListener(listener);

      expect(notified, 0, reason: '停用后定时器应当已经取消');
    });
  });

  // ════════════════════════════════════════════════════════════
  group('定时深色模式的时段判断', () {
    DateTime at(int hour, int minute) => DateTime(2026, 9, 14, hour, minute);

    test('普通时段（09:00 → 18:00）', () {
      const start = TimeOfDay(hour: 9, minute: 0);
      const end = TimeOfDay(hour: 18, minute: 0);

      expect(
        SettingsController.isInScheduledWindow(at(10, 0), start, end),
        isTrue,
      );
      expect(
        SettingsController.isInScheduledWindow(at(9, 0), start, end),
        isTrue,
      );
      expect(
        SettingsController.isInScheduledWindow(at(20, 0), start, end),
        isFalse,
      );
      expect(
        SettingsController.isInScheduledWindow(at(8, 59), start, end),
        isFalse,
      );
      // 结束时刻是开区间
      expect(
        SettingsController.isInScheduledWindow(at(18, 0), start, end),
        isFalse,
      );
    });

    test('跨午夜时段（22:00 → 07:00）', () {
      const start = TimeOfDay(hour: 22, minute: 0);
      const end = TimeOfDay(hour: 7, minute: 0);

      expect(
        SettingsController.isInScheduledWindow(at(23, 0), start, end),
        isTrue,
      );
      expect(
        SettingsController.isInScheduledWindow(at(22, 0), start, end),
        isTrue,
      );
      expect(
        SettingsController.isInScheduledWindow(at(3, 0), start, end),
        isTrue,
      );
      expect(
        SettingsController.isInScheduledWindow(at(6, 59), start, end),
        isTrue,
      );
      expect(
        SettingsController.isInScheduledWindow(at(12, 0), start, end),
        isFalse,
      );
      expect(
        SettingsController.isInScheduledWindow(at(7, 0), start, end),
        isFalse,
      );
      expect(
        SettingsController.isInScheduledWindow(at(21, 59), start, end),
        isFalse,
      );
    });

    test('起止时间相同视为不生效', () {
      const t9 = TimeOfDay(hour: 9, minute: 0);
      expect(SettingsController.isInScheduledWindow(at(10, 0), t9, t9), isFalse);
      expect(SettingsController.isInScheduledWindow(at(3, 0), t9, t9), isFalse);
    });
  });

  // ════════════════════════════════════════════════════════════
  group('应急退出额度（重度专用）', () {
    final quota = EscapeQuotaService.instance;

    /// 拼出和 service 内部一致的「今天」key
    String todayKey() {
      final now = DateTime.now();
      return '${now.year}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await quota.reset();
    });

    test('初始是满额的 3 次', () {
      expect(EscapeQuotaService.dailyLimit, 3);
      expect(quota.remaining, 3);
      expect(quota.usedToday, 0);
      expect(quota.exhausted, isFalse);
    });

    test('每用一次少一次', () async {
      expect(await quota.consume(), 2);
      expect(await quota.consume(), 1);
      expect(await quota.consume(), 0);
      expect(quota.exhausted, isTrue);
    });

    test('额度用完后不再扣，返回 -1 表示没扣成', () async {
      for (var i = 0; i < EscapeQuotaService.dailyLimit; i++) {
        await quota.consume();
      }
      expect(await quota.consume(), -1);
      expect(quota.remaining, 0);
      expect(quota.usedToday, EscapeQuotaService.dailyLimit);
    });

    test('同一天的记账会读回来', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'escape_used_date': todayKey(),
        'escape_used_count': 2,
      });
      await quota.init();
      expect(quota.remaining, 1);
      expect(quota.exhausted, isFalse);
    });

    test('跨天自动重置回 3 次', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'escape_used_date': '2000-01-01',
        'escape_used_count': 3,
      });
      await quota.init();
      expect(quota.remaining, 3);
      expect(quota.usedToday, 0);
    });

    test('存储里的次数越界会被夹到合法区间', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'escape_used_date': todayKey(),
        'escape_used_count': 99,
      });
      await quota.init();
      expect(quota.remaining, 0);
      expect(quota.exhausted, isTrue);
    });
  });

  // ════════════════════════════════════════════════════════════
  group('抢占屏幕的方式（按强度固定绑定，不是用户设置项）', () {
    test('中度 → 最大化 + 置顶（最稳的那条路，底部留一条任务栏）', () {
      expect(
        TakeoverMode.forStrength(ReminderStrength.medium),
        TakeoverMode.maximize,
      );
    });

    test('重度 → 全屏接管（最强制的那一档，连任务栏一起盖）', () {
      expect(
        TakeoverMode.forStrength(ReminderStrength.heavy),
        TakeoverMode.fullScreen,
      );
    });

    test('三级强度都能得到一个合法的抢占方式（轻度不抢屏，但不能返回空）', () {
      for (final s in ReminderStrength.values) {
        expect(TakeoverMode.values, contains(TakeoverMode.forStrength(s)));
      }
    });

    test('两种方式的中文名不重复', () {
      final labels = TakeoverMode.values.map((v) => v.label).toSet();
      expect(labels.length, TakeoverMode.values.length);
    });
  });

  // ════════════════════════════════════════════════════════════
  group('免打扰时段（Q6：到点跳过这一轮）', () {
    /// 造一个「开关已开、时段 22:00 – 07:00」的设置
    AppSettings quietOn({
      TimeOfDay start = const TimeOfDay(hour: 22, minute: 0),
      TimeOfDay end = const TimeOfDay(hour: 7, minute: 0),
    }) {
      return AppSettings(
        quietHoursEnabled: true,
        quietHoursStart: start,
        quietHoursEnd: end,
      );
    }

    test('默认是关闭的 —— 不打扰用户原有行为', () {
      expect(const AppSettings().quietHoursEnabled, isFalse);
    });

    test('开关关闭时，任何时候都不算免打扰', () {
      final off = quietOn().copyWith(quietHoursEnabled: false);
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 23, 30), off),
        isFalse,
      );
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 3, 0), off),
        isFalse,
      );
    });

    test('时段内（含跨午夜）算免打扰', () {
      final on = quietOn();
      // 当天深夜
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 22, 0), on),
        isTrue,
      );
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 23, 59), on),
        isTrue,
      );
      // 跨越 0 点后的凌晨
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 15, 0, 0), on),
        isTrue,
      );
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 15, 6, 59), on),
        isTrue,
      );
    });

    test('时段外不算免打扰，边界是「含头不含尾」', () {
      final on = quietOn();
      // 结束那一刻已经解除
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 15, 7, 0), on),
        isFalse,
      );
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 21, 59), on),
        isFalse,
      );
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 12, 0), on),
        isFalse,
      );
    });

    test('不跨午夜的普通时段也成立', () {
      final on = quietOn(
        start: const TimeOfDay(hour: 12, minute: 0),
        end: const TimeOfDay(hour: 14, minute: 0),
      );
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 13, 0), on),
        isTrue,
      );
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 15, 0), on),
        isFalse,
      );
    });

    test('起止时间相同 → 视为不生效，避免全天静音', () {
      const t9 = TimeOfDay(hour: 9, minute: 0);
      final on = quietOn(start: t9, end: t9);
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 9, 0), on),
        isFalse,
      );
      expect(
        SettingsController.isQuietAt(DateTime(2026, 9, 14, 3, 0), on),
        isFalse,
      );
    });

    test('copyWith 能改这三个字段', () {
      const base = AppSettings();
      final changed = base.copyWith(
        quietHoursEnabled: true,
        quietHoursStart: const TimeOfDay(hour: 23, minute: 30),
        quietHoursEnd: const TimeOfDay(hour: 6, minute: 30),
      );

      expect(changed.quietHoursEnabled, isTrue);
      expect(changed.quietHoursStart, const TimeOfDay(hour: 23, minute: 30));
      expect(changed.quietHoursEnd, const TimeOfDay(hour: 6, minute: 30));
      expect(changed, isNot(base));
      // 不该动到深色时段
      expect(changed.darkModeStart, base.darkModeStart);
      expect(changed.darkModeEnd, base.darkModeEnd);
    });

    test('经 SettingsService 存取一轮后还是同一个值', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final service = SettingsService();

      expect((await service.load()).quietHoursEnabled, isFalse);

      await service.save(
        const AppSettings().copyWith(
          quietHoursEnabled: true,
          quietHoursStart: const TimeOfDay(hour: 23, minute: 15),
        ),
      );

      final loaded = await service.load();
      expect(loaded.quietHoursEnabled, isTrue);
      expect(loaded.quietHoursStart, const TimeOfDay(hour: 23, minute: 15));
      // 没动过的结束时间应保持默认
      expect(loaded.quietHoursEnd, const AppSettings().quietHoursEnd);
    });
  });
}
