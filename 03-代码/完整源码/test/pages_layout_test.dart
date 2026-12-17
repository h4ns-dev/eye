// 界面布局回归测试
//
// ## 为什么需要这个文件
//
// Flutter 的布局异常（比如「给子项算了无限高度」）**不会**在界面上画红色错误块，
// 只会打到控制台 —— 界面上表现为**整块区域空白**。
// 这类 bug 肉眼极难发现，靠手工点也很难穷尽（不同窗口宽度会走不同的代码分支）。
//
// 这个测试的做法是：把每个页面在【多种窗口尺寸 × 亮/暗主题 × 字体缩放】下
// 统统渲染一遍，检查有没有抛异常，并确认关键文字真的画出来了。
//
// 运行：flutter test
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:eye/app.dart';
import 'package:eye/models/app_settings.dart';
import 'package:eye/pages/home_page.dart';
import 'package:eye/pages/settings_page.dart';
import 'package:eye/pages/start_page.dart';
import 'package:eye/services/settings_controller.dart';
import 'package:eye/services/settings_service.dart';
import 'package:eye/services/timer_controller.dart';
import 'package:eye/theme/app_theme.dart';

/// 覆盖 StrengthSelector 的两个分支：
/// 卡片宽度 >= 480 走「三张卡横排」，否则走「竖排」
const Map<String, Size> _sizes = <String, Size>{
  '宽屏 1280x800': Size(1280, 800),
  '默认 800x600': Size(800, 600),
  '窄窗口 420x800': Size(420, 800),
  '极窄 360x640': Size(360, 640),
};

const List<double> _fontScales = <double>[1.0, 1.5];

/// 把页面套上 MaterialApp + 指定主题 / 字体缩放后渲染出来
Future<void> _pumpPage(
  WidgetTester tester,
  Widget page, {
  required Size size,
  required ThemeData theme,
  double fontScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Builder(
        builder: (BuildContext ctx) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(
            textScaler: TextScaler.linear(fontScale),
          ),
          child: page,
        ),
      ),
    ),
  );
  await tester.pump();
}

/// 遍历【亮/暗 × 各尺寸 × 各字体缩放】渲染页面，断言无异常且关键文字可见
Future<void> _pumpAllCombos(
  WidgetTester tester,
  Widget Function() buildPage, {
  required String expectText,
}) async {
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  for (final ThemeData theme in <ThemeData>[
    AppTheme.light(),
    AppTheme.dark(),
  ]) {
    for (final MapEntry<String, Size> e in _sizes.entries) {
      for (final double scale in _fontScales) {
        final String label = '${e.key} · '
            '${theme.brightness == Brightness.dark ? '深色' : '浅色'} · '
            '字体 ${(scale * 100).round()}%';

        await _pumpPage(
          tester,
          buildPage(),
          size: e.value,
          theme: theme,
          fontScale: scale,
        );

        final Object? error = tester.takeException();
        expect(error, isNull, reason: '布局异常 —— $label\n$error');

        expect(
          find.text(expectText),
          findsOneWidget,
          reason: '内容没渲染出来 —— $label',
        );
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});

  testWidgets('启动确认页在任意尺寸 / 主题下都能正常渲染', (WidgetTester tester) async {
    final settings =
        SettingsController(SettingsService(), initial: const AppSettings());
    final timer = TimerController(targetMinutes: 45);

    try {
      await _pumpAllCombos(
        tester,
        () => StartPage(timer: timer, settings: settings),
        expectText: '开始',
      );
    } finally {
      timer.dispose();
      settings.dispose();
    }
  });

  testWidgets('主界面在任意尺寸 / 主题下都能正常渲染', (WidgetTester tester) async {
    final settings =
        SettingsController(SettingsService(), initial: const AppSettings());
    final timer = TimerController(targetMinutes: 45);

    try {
      await _pumpAllCombos(
        tester,
        () => HomePage(timer: timer, settings: settings),
        expectText: '停用',
      );
    } finally {
      timer.dispose();
      settings.dispose();
    }
  });

  testWidgets('设置页在任意尺寸 / 主题下都能正常渲染', (WidgetTester tester) async {
    final settings =
        SettingsController(SettingsService(), initial: const AppSettings());
    final timer = TimerController(targetMinutes: 45);

    try {
      await _pumpAllCombos(
        tester,
        () => SettingsPage(timer: timer, settings: settings),
        expectText: '字体大小',
      );
    } finally {
      timer.dispose();
      settings.dispose();
    }
  });

  testWidgets('应用根组件（开屏就是它）能正常启动', (WidgetTester tester) async {
    final settings =
        SettingsController(SettingsService(), initial: const AppSettings());
    addTearDown(tester.view.reset);

    try {
      for (final MapEntry<String, Size> e in _sizes.entries) {
        tester.view.physicalSize = e.value;
        tester.view.devicePixelRatio = 1.0;

        // 根组件自带 MaterialApp，不能再套一层
        await tester.pumpWidget(EyeApp(settings: settings));
        await tester.pump();

        final Object? error = tester.takeException();
        expect(error, isNull, reason: '启动异常 —— ${e.key}\n$error');
        expect(find.text('开始'), findsOneWidget, reason: '没进到启动页 —— ${e.key}');
      }
    } finally {
      settings.dispose();
    }
  });
}
