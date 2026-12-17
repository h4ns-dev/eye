package com.eyeeye.eye

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * eye眼 · 系统通知桥（Android）
 *
 * 对应 Windows 侧的 `local_notifier` —— 轻度提醒走这里，
 * 表现为通知栏的横幅（heads-up），**不抢焦点、不遮挡用户正在做的事**。
 *
 * ## 为什么不用 `flutter_local_notifications`
 *
 * 那个包能干的活这个类都干了，而且更好控制：本应用的第二阶段还要做
 * **前台服务常驻通知**（显示剩余时间），那时无论如何都得写原生 Service，
 * 索性把通知也放在原生层，Dart 侧只留一个 [NotificationService] 门面。
 * 少一个依赖就少一份镜像下载、版本冲突和 tree-shaking 的风险。
 *
 * ## 两个渠道，而不是一个（重要）
 *
 * Android 8.0 起，**通知的声音 / 震动属于「渠道」的属性，渠道一旦创建
 * 就不能再改**（用户手动改的除外）。而需求 Q7 要的是「声音、震动做成
 * 设置项、默认纯视觉」——如果只有一个渠道，用户在 App 里开关声音就会失效。
 *
 * 所以这里预建两条渠道，切换时换 ID 即可：
 *
 * | 渠道 ID | 横幅 | 声音 | 震动 | 用途 |
 * |---|---|---|---|---|
 * | `eye_reminder_silent` | ✅ | ❌ | ❌ | **默认**，纯视觉提醒 |
 * | `eye_reminder_alert` | ✅ | ✅ | ✅ | 用户显式打开声音 / 震动后 |
 *
 * 两条都是 `IMPORTANCE_HIGH`，保证能弹出横幅（`IMPORTANCE_DEFAULT` 只在
 * 通知栏静默堆着，起不到提醒作用）。
 *
 * ## 全屏 Intent —— 只负责锁屏 / 熄屏
 *
 * Android 13 起，屏幕亮着且用户正在使用设备时，`setFullScreenIntent`
 * 只显示横幅，不启动界面。亮屏时把 eye眼 拉到别的 App 前面，走的是
 * 悬浮窗权限豁免（见 [AndroidBridge.bringToFront]），不走这里。
 *
 * 这条仍然要留：锁屏或熄屏时，系统会用它把界面拉起来。
 * Android 14（API 34）起普通应用默认不被授予 `USE_FULL_SCREEN_INTENT`，
 * 没放行时静默降级成普通横幅（不报错）。设置页单独引导这一项。
 */
object NotificationBridge {

    /** 与 `lib/services/notification_service.dart` 里的常量必须一致 */
    private const val CHANNEL_NAME = "eye/notifications"

    /** 纯视觉渠道（默认） */
    const val CHANNEL_SILENT = "eye_reminder_silent"

    /** 带声音 + 震动的渠道 */
    const val CHANNEL_ALERT = "eye_reminder_alert"

    /** 提醒通知的固定 ID —— 每轮提醒复用同一条，不堆满通知栏 */
    private const val REMINDER_NOTIFICATION_ID = 6649189

    private var channel: MethodChannel? = null

    /** 渠道是否已经建过（幂等标记，省掉每次发通知都跑一遍创建流程） */
    @Volatile
    private var channelsReady = false

    fun attach(messenger: BinaryMessenger, context: Context) {
        val ctx = context.applicationContext

        channel?.setMethodCallHandler(null)
        channel = MethodChannel(messenger, CHANNEL_NAME).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "init" -> {
                        ensureChannels(ctx)
                        result.success(true)
                    }

                    "show" -> {
                        val ok = post(
                            context = ctx,
                            title = call.argument<String>("title") ?: "eye眼",
                            body = call.argument<String>("body"),
                            silent = call.argument<Boolean>("silent") ?: true,
                            fullScreen = call.argument<Boolean>("fullScreen") ?: false,
                        )
                        result.success(ok)
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    /** 通知总开关是否开着（用户可能在系统设置里把 eye眼的通知关了） */
    fun areNotificationsEnabled(context: Context): Boolean {
        // NotificationManager.areNotificationsEnabled 是 API 24 引入的，
        // 本应用的 minSdk 已高于它，不用再判版本
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return false
        return nm.areNotificationsEnabled()
    }

    /**
     * 建立两条提醒渠道。幂等 —— 重复调用只会刷新名称与描述，
     * **不会覆盖用户已经调过的声音 / 震动设置**（Android 本来也不允许）。
     */
    private fun ensureChannels(context: Context) {
        if (channelsReady) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            // Android 8.0 以下没有渠道概念，声音由通知自己的 defaults 决定，
            // 这里什么都不用做
            channelsReady = true
            return
        }

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return

        try {
            val silent = NotificationChannel(
                CHANNEL_SILENT,
                "护眼提醒 · 静音",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "到点提醒休息，只弹横幅，不发出声音"
                setSound(null, null)
                enableVibration(false)
                enableLights(false)
                setShowBadge(true)
            }

            val alert = NotificationChannel(
                CHANNEL_ALERT,
                "护眼提醒 · 声音",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "到点提醒休息，会发出声音并震动"
                enableVibration(true)
                setShowBadge(true)
            }

            nm.createNotificationChannels(listOf(silent, alert))
            channelsReady = true
        } catch (e: Exception) {
            // 建不出渠道也不能让提醒彻底消失 —— 直接发通知试试，
            // 系统会把它扔进默认渠道
        }
    }

    /**
     * 真正把通知送到系统。
     *
     * @param silent     true = 走静音渠道（默认设置）
     * @param fullScreen true = 附带全屏 Intent，App 在后台时把提醒界面拉起来
     * @return 系统是否收下了。`false` 时 Dart 侧会退回应用内横幅兜底。
     */
    private fun post(
        context: Context,
        title: String,
        body: String?,
        silent: Boolean,
        fullScreen: Boolean,
    ): Boolean {
        if (!areNotificationsEnabled(context)) return false
        ensureChannels(context)

        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as? NotificationManager ?: return false

            // 点通知 → 打开 eye眼。带上 NEW_TASK 是因为这里发 Intent 的
            // 上下文可能是 application，不在任何任务栈里
            val tapIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val contentIntent = PendingIntent.getActivity(context, 1001, tapIntent, piFlags)

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, if (silent) CHANNEL_SILENT else CHANNEL_ALERT)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            builder
                .setSmallIcon(R.drawable.ic_eye_notification)
                .setContentTitle(title)
                .setAutoCancel(true)
                .setContentIntent(contentIntent)
                .setWhen(System.currentTimeMillis())

            if (!body.isNullOrEmpty()) {
                builder.setContentText(body)
                builder.setStyle(Notification.BigTextStyle().bigText(body))
            }

            @Suppress("DEPRECATION")
            builder.setPriority(Notification.PRIORITY_HIGH)

            if (silent) {
                // Android 8.0 以下没有渠道这一层，声音 / 震动只能靠 defaults 压：
                // 0 = 不要默认声音、不要默认震动、不要默认闪灯。
                //
                // ⚠️ 这里**不能**写 `builder.setSilent(true)` —— 那是 androidx 的
                // `NotificationCompat.Builder` 才有的方法，原生 `Notification.Builder`
                // 根本没有它（写上去就是 Unresolved reference，编译直接挂）。
                // 8.0 及以上由渠道 CHANNEL_SILENT 负责静音。
                @Suppress("DEPRECATION")
                builder.setDefaults(0)
            }

            if (fullScreen) {
                // 见类注释：这是 App 在后台时唯一能被系统允许的强拉手段。
                // 用 ALARM 分类是为了提高被系统优先拉起的概率 ——
                // 这个应用干的事本质上就是闹钟。
                @Suppress("DEPRECATION")
                builder.setCategory(Notification.CATEGORY_ALARM)
                val fullIntent = PendingIntent.getActivity(context, 1002, tapIntent, piFlags)
                builder.setFullScreenIntent(fullIntent, true)
            } else {
                @Suppress("DEPRECATION")
                builder.setCategory(Notification.CATEGORY_REMINDER)
            }

            nm.notify(REMINDER_NOTIFICATION_ID, builder.build())
            return true
        } catch (e: Exception) {
            return false
        }
    }
}
