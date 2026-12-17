package com.eyeeye.eye

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * eye眼 · 屏幕亮灭广播桥（Android）
 *
 * 这是「阶段 4 · 息屏检测」在 Android 上的信号源，职责和 Windows 侧的
 * `GUID_CONSOLE_DISPLAY_STATE` 电源通知完全对应：
 *
 * | 平台 | 信号源 | 通道名 |
 * |---|---|---|
 * | Windows | `RegisterPowerSettingNotification`（C++ 原生） | `eye/screen_state` |
 * | Android | `ACTION_SCREEN_ON` / `ACTION_SCREEN_OFF` 动态广播 | `eye/screen_state` |
 *
 * **通道名和消息格式两边一模一样**，所以 Dart 侧的 `ScreenStateService`
 * 不用关心自己跑在哪个平台上 —— 一份代码，两个信号源。
 *
 * ## 三个容易踩的坑
 *
 * ① **广播接收器注册在 `applicationContext` 上，而且永不注销。**
 *    注册在 Activity 上的话，用户切到别的 App（Activity 走 onStop）还好，
 *    但一旦系统因内存压力销毁了后台 Activity，接收器就没了 ——
 *    计时会悄悄退化成「电脑开了多久」。挂在 application context 上，
 *    只要进程活着就一直能收到，正好对上「进程就是计时器本身」这个模型。
 *
 * ② **Android 14（API 34）起 `registerReceiver` 必须显式声明导出行为。**
 *    这里选 `RECEIVER_EXPORTED` 而不是 `NOT_EXPORTED`：
 *    `ACTION_SCREEN_ON/OFF` 属于 **protected broadcast**（只有系统 uid 能发，
 *    写进 `<protected-broadcast>` 清单的那种），第三方应用伪造不出来，
 *    所以「导出」不带任何安全风险；反过来 `NOT_EXPORTED` 会因为
 *    「发送方 uid ≠ 应用 uid」把系统发来的广播一起挡掉，直接收不到。
 *
 * ③ **`getScreenState` 不能用粘性广播读，要问 PowerManager。**
 *    `ACTION_SCREEN_ON/OFF` 不是粘性广播，注册后拿不到「最后一条」。
 *    `PowerManager.isInteractive()` 才是当前屏幕状态的权威答案
 *    （它统计的是「屏幕是否处于可交互状态」，锁屏也算亮着 —— 和需求
 *    D4「只看屏幕亮灭，不做无操作检测」一致）。
 *
 * ## 拿不到的场景（跟 Windows 一样，别折腾）
 *
 * - 屏幕正在「变暗」还没真灭 → `isInteractive` 仍为 true，照常计时
 * - 息屏期间 App 被系统杀掉 → 进程都没了，计时本来就该重新开始
 */
object ScreenStateBridge {

    /** 与 `lib/services/screen_state_service.dart` 里的常量必须一致 */
    private const val CHANNEL_NAME = "eye/screen_state"

    private var channel: MethodChannel? = null
    private var receiver: BroadcastReceiver? = null

    /**
     * 挂上通道与广播接收器。
     *
     * 可以在每次 `configureFlutterEngine` 时重复调用：旧 channel 会被摘掉
     * 换新的（Activity 重建后 `BinaryMessenger` 就变了），接收器则只注册一次。
     */
    fun attach(messenger: BinaryMessenger, context: Context) {
        val ctx = context.applicationContext

        channel?.setMethodCallHandler(null)
        channel = MethodChannel(messenger, CHANNEL_NAME).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    // Dart 侧启动时问一次「现在亮着还是灭着」，
                    // 补上「挂监听之前屏幕已经灭掉」那一小段
                    "getScreenState" ->
                        result.success(if (isScreenOn(ctx)) "on" else "off")

                    else -> result.notImplemented()
                }
            }
        }

        registerScreenReceiver(ctx)
    }

    /** 当前屏幕是否处于可交互状态 */
    private fun isScreenOn(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            ?: return true // 拿不到电源服务时保守地当作亮着，宁可多算也不要静默失效
        return pm.isInteractive
    }

    private fun registerScreenReceiver(context: Context) {
        if (receiver != null) return

        val listener = object : BroadcastReceiver() {
            override fun onReceive(c: Context?, intent: Intent?) {
                when (intent?.action) {
                    Intent.ACTION_SCREEN_ON -> push("on")
                    Intent.ACTION_SCREEN_OFF -> push("off")
                }
            }
        }

        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
        }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                // 见类注释 ②：系统 protected broadcast 必须走 EXPORTED
                context.registerReceiver(listener, filter, Context.RECEIVER_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                context.registerReceiver(listener, filter)
            }
            receiver = listener
        } catch (e: Exception) {
            // 注册失败 = 息屏检测不可用。不抛给上层：
            // Dart 侧的「墙钟跳变 + 熄屏看门狗」两条兜底会接手，
            // 行为退化成 Windows 上「没接电源通知」时的样子。
        }
    }

    /**
     * 把状态推给 Dart 侧。
     *
     * 方法名（`screenStateChanged`）与参数（`"on"` / `"off"`）都是
     * 和 `screen_state_service.dart` 约好的，改一处必须改另一处。
     */
    private fun push(state: String) {
        try {
            channel?.invokeMethod("screenStateChanged", state)
        } catch (e: Exception) {
            // 引擎可能已经不在了（进程正在退出），日志交给 Dart 侧自己打
        }
    }
}
