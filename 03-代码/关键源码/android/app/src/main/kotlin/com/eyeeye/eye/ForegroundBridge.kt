package com.eyeeye.eye

import android.app.NotificationManager
import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * eye眼 · 常驻通知桥（Android）
 *
 * 只做一件很薄的事：把 Dart 算好的「此刻该显示什么」交给
 * [EyeForegroundService]。**业务判断一律不在这儿做** ——
 * 什么阶段该显示什么文案，全部由 Dart 侧的 `ForegroundStatus` 决定，
 * 原生侧只负责「画出来」和「什么时候需要重画」。
 *
 * ## 为什么更新通知不重新走一遍 startForegroundService
 *
 * Android 12（API 31）起，**App 在后台时不允许启动前台服务**，
 * 违规会抛 `ForegroundServiceStartNotAllowedException`。
 * 而本应用最常见的场景恰恰是「用户把 eye眼 切到后台、自己刷别的软件」——
 * 那时候每次内容更新都会撞上这条限制。
 *
 * 绕法是有的：只要服务已经在跑，直接用
 * `NotificationManager.notify()` 更新同一个 ID 就行，
 * **`notify()` 完全不受后台限制**。所以 [sync] 里分两条路走：
 *
 * ```
 * 服务在跑？ ── 是 ──→ nm.notify()          （后台也走得通）
 *              └─ 否 ──→ startForegroundService()（要求 App 在前台）
 * ```
 */
object ForegroundBridge {

    private const val CHANNEL_NAME = "eye/foreground"

    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger, context: Context) {
        val ctx = context.applicationContext

        channel?.setMethodCallHandler(null)
        channel = MethodChannel(messenger, CHANNEL_NAME).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "sync" -> result.success(
                        sync(
                            context = ctx,
                            title = call.argument<String>("title") ?: "eye眼",
                            text = call.argument<String>("text").orEmpty(),
                            countdownEndMs = call.argument<Number>("countdownEndMs")?.toLong(),
                        ),
                    )

                    "stop" -> result.success(EyeForegroundService.stop(ctx))

                    else -> result.notImplemented()
                }
            }
        }
    }

    /**
     * 把内容推给常驻通知。
     *
     * 调用方（Dart 侧）已经做过「内容没变就不推」的过滤，这里不再判重。
     *
     * @return 有没有真的送出去
     */
    private fun sync(
        context: Context,
        title: String,
        text: String,
        countdownEndMs: Long?,
    ): Boolean {
        if (EyeForegroundService.isRunning) {
            return try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
                    as? NotificationManager
                if (nm == null) {
                    false
                } else {
                    nm.notify(
                        EyeForegroundService.NOTIFICATION_ID,
                        EyeForegroundService.buildNotification(
                            context,
                            title,
                            text,
                            countdownEndMs,
                        ),
                    )
                    true
                }
            } catch (e: Exception) {
                false
            }
        }

        return EyeForegroundService.start(context, title, text, countdownEndMs)
    }
}
