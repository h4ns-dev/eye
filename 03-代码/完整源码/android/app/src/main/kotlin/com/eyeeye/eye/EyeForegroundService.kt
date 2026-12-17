package com.eyeeye.eye

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * eye眼 · 前台服务（通知栏常驻状态）
 *
 * ## 它解决两个问题
 *
 * 1. **看得见** —— 通知栏常驻一条「还剩 XX:XX」。用户不用点开 App
 *    就知道离下一次休息还有多久，心里有数的人才不会烦这个软件。
 * 2. **活得久** —— Android 按「进程优先级」决定先杀谁。带前台服务的进程
 *    优先级接近前台应用，被冻结 / 回收的概率显著降低。对一个
 *    「一整天在后台默默计时、到点必须弹出来」的应用来说，这几乎必需：
 *    进程一旦被冻住，计时就原地停摆，也就永远等不到那次提醒。
 *
 * ## 为什么倒计时交给系统画，而不是每秒推一次通知
 *
 * `setUsesChronometer(true)` + `setChronometerCountDown(true)` +
 * `setWhen(结束时刻)` 之后，**SystemUI 会把这个字段渲染成一个自动走秒的
 * 倒计时**。于是 App 只在「这句话变了」的时候推一次（大约一分钟一次），
 * 既省掉每分钟 60 次跨进程调用，也不会因为进程被冻结而让通知栏的数字卡住。
 *
 * ## 与 [NotificationBridge] 的关系
 *
 * 两者都发通知，但用途完全不同，连通知 ID 都刻意错开：
 *
 * | | [NotificationBridge] | 本服务 |
 * |---|---|---|
 * | 通知 ID | 6649189 | 6649190 |
 * | 渠道 | `eye_reminder_silent` / `eye_reminder_alert` | `eye_status` |
 * | 重要度 | HIGH（弹横幅，会打断人）| LOW（静静挂着，不出声）|
 * | 生命周期 | 到点发一条，可划掉 | 计时期间一直常驻 |
 *
 * ## 关于 `specialUse`
 *
 * 这个应用既不是导航、也不是通话、更不是数据同步，Android 14 起的前台服务
 * 类型里没有一条对得上，只能用兜底的 `specialUse`。相应地：
 *   - 清单里必须声明 `FOREGROUND_SERVICE_SPECIAL_USE` 权限
 *   - `<service>` 里必须用 `<property>` 说明「到底拿它干什么」
 *
 * 上架 Google Play 时这一条会被人工审核；自签名分发不受影响。
 */
class EyeForegroundService : Service() {

    /** 纯状态服务，不需要绑定 */
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        // 渠道必须早于 startForeground 建好 —— Android 8.0+ 找不到渠道时
        // 会直接把通知丢掉，**不报错**
        ensureChannel(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 空 Intent 只可能来自「服务被系统重启」这条路。本服务返回
        // START_NOT_STICKY，理论上到不了这儿；真到了就收拾干净退出，
        // 免得留下一条没人更新的假倒计时。
        if (intent == null) {
            shutdown()
            return START_NOT_STICKY
        }

        if (intent.action == ACTION_STOP) {
            shutdown()
            return START_NOT_STICKY
        }

        val title = intent.getStringExtra(EXTRA_TITLE) ?: "eye眼"
        val text = intent.getStringExtra(EXTRA_TEXT).orEmpty()
        val countdownEndMs = if (intent.hasExtra(EXTRA_COUNTDOWN_END)) {
            intent.getLongExtra(EXTRA_COUNTDOWN_END, 0L)
        } else {
            null
        }

        try {
            val notification = buildNotification(this, title, text, countdownEndMs)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                // Android 14+ 建议显式指明类型（不写则取清单里声明的那条）
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            isRunning = true
        } catch (e: Exception) {
            // 起不来（极罕见）就退出 —— 绝不留下一条没人管的常驻通知
            isRunning = false
            stopSelf()
        }

        // ⚠️ 必须 START_NOT_STICKY。若让系统在进程被杀后重启服务，
        // 起来的是一个**没有 Flutter 引擎**的空壳：通知栏会永远停在被杀
        // 那一刻的剩余时间上，比没有这条通知还糟。
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        super.onDestroy()
    }

    /** 撤下通知并结束自己 */
    private fun shutdown() {
        try {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } catch (e: Exception) {
            // 还没进前台就被要求停 —— 无所谓
        }
        isRunning = false
        stopSelf()
    }

    companion object {

        /** 与 `lib/services/foreground_service.dart` 里的常量必须一致 */
        const val CHANNEL_NAME = "eye/foreground"

        /** 起服务 / 更新内容 */
        const val ACTION_SYNC = "com.eyeeye.eye.action.FOREGROUND_SYNC"

        /** 撤下通知并停服务 */
        const val ACTION_STOP = "com.eyeeye.eye.action.FOREGROUND_STOP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"

        /** 有值 = 让系统画一个走到这个时刻为止的倒计时 */
        const val EXTRA_COUNTDOWN_END = "countdownEndMs"

        /**
         * 常驻通知的固定 ID。
         *
         * ⚠️ 与 [NotificationBridge] 的提醒 ID（6649189）**必须错开** ——
         * 撞号的话两者会互相覆盖：提醒一弹，常驻状态就没了。
         */
        const val NOTIFICATION_ID = 6649190

        /** 常驻状态渠道（低重要度 = 不出声、不弹横幅、不挂角标） */
        const val CHANNEL_STATUS = "eye_status"

        /**
         * 服务当前在不在跑。
         *
         * 用途只有一个：决定「更新通知」走 `notify()` 还是重新
         * `startForegroundService()`。后者在 App 处于后台时会被
         * Android 12+ 直接拦掉（抛异常），而 `notify()` 不受这条限制。
         */
        @Volatile
        var isRunning: Boolean = false
            internal set

        /** 建渠道一次就够，打个标记省掉每次更新都跑一遍创建流程 */
        @Volatile
        private var channelReady = false

        /**
         * 建立常驻状态渠道。幂等 —— 重复调用只会刷新名称与描述。
         */
        fun ensureChannel(context: Context) {
            if (channelReady) return
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                // 8.0 以下没有渠道这一层，也就没有「重要性」可设
                channelReady = true
                return
            }

            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as? NotificationManager ?: return

            try {
                val channel = NotificationChannel(
                    CHANNEL_STATUS,
                    "护眼状态",
                    // LOW = 不出声、不震动、不弹横幅，只在通知栏静静挂着。
                    // 这条通知全程都在，重要度一高就变成骚扰了。
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "计时期间常驻通知栏，显示距离下次休息还剩多久"
                    setSound(null, null)
                    enableVibration(false)
                    enableLights(false)
                    // 不挂角标：它一直都在，挂个「1」纯属碍眼
                    setShowBadge(false)
                }
                nm.createNotificationChannel(channel)
                channelReady = true
            } catch (e: Exception) {
                // 建不出来也让它继续 —— 系统会把通知塞进默认渠道
            }
        }

        /**
         * 拼出那条常驻通知。
         *
         * @param countdownEndMs 传了就让系统画倒计时；传 `null` 就只显示一段
         *   静态说明（熄屏暂停 / 免打扰 / 正在休息时用）
         */
        fun buildNotification(
            context: Context,
            title: String,
            text: String,
            countdownEndMs: Long?,
        ): Notification {
            ensureChannel(context)

            // 点通知 → 回到 eye眼。这里可能从 application 上下文发 Intent，
            // 它不在任何任务栈里，所以必须带 NEW_TASK
            val tapIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val contentIntent = PendingIntent.getActivity(context, 3001, tapIntent, piFlags)

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_STATUS)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            builder
                .setSmallIcon(R.drawable.ic_eye_notification)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setContentIntent(contentIntent)
                // 常驻：计时没结束就不该被划掉。
                // （Android 14 起用户仍可从系统侧划掉，那不归 App 管）
                .setOngoing(true)
                // 更新时别再响一声 / 震一下
                .setOnlyAlertOnce(true)
                // STATUS 分类 = 「一条状态」。系统不会把它当提醒，
                // 也不会在锁屏上按「通知」来对待它
                .setCategory(Notification.CATEGORY_STATUS)

            @Suppress("DEPRECATION")
            builder.setPriority(Notification.PRIORITY_LOW)

            if (countdownEndMs != null) {
                // 见类注释：倒计时由 SystemUI 自己走秒，App 不用每秒推
                builder.setUsesChronometer(true)
                builder.setWhen(countdownEndMs)
                builder.setChronometerCountDown(true)
            } else {
                // 没有倒计时可走的时候，别显示一个没意义的「刚刚」
                builder.setShowWhen(false)
                builder.setWhen(System.currentTimeMillis())
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // 默认情况下系统可能把前台通知**延迟 10 秒**才显示出来。
                // 本应用的通知就是内容本身，不该等。
                builder.setForegroundServiceBehavior(
                    Notification.FOREGROUND_SERVICE_IMMEDIATE,
                )
            }

            return builder.build()
        }

        /**
         * 启动（或重启）常驻通知。
         *
         * @return `false` 表示系统不让起 —— Android 12+ 禁止**后台**启动
         *   前台服务。正常流程走不到这儿（用户点「开始」时 App 一定在前台），
         *   兜底返回 `false` 让 Dart 侧记一笔。
         */
        fun start(
            context: Context,
            title: String,
            text: String,
            countdownEndMs: Long?,
        ): Boolean {
            val intent = Intent(context, EyeForegroundService::class.java).apply {
                action = ACTION_SYNC
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TEXT, text)
                if (countdownEndMs != null) putExtra(EXTRA_COUNTDOWN_END, countdownEndMs)
            }

            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (e: Exception) {
                isRunning = false
                false
            }
        }

        /** 撤下常驻通知。本来就没事的话直接返回，不白启一次服务。 */
        fun stop(context: Context): Boolean {
            if (!isRunning) return true

            return try {
                // 走 ACTION_STOP 而不是 stopService：这样才能显式调用
                // stopForeground(STOP_FOREGROUND_REMOVE)，保证通知当场消失
                // —— 只 stopService 的话，有些 ROM 会把那条通知留在通知栏里
                context.startService(
                    Intent(context, EyeForegroundService::class.java).apply {
                        action = ACTION_STOP
                    },
                )
                true
            } catch (e: Exception) {
                // 后台不让 startService —— 退而求其次，直接停服务
                context.stopService(Intent(context, EyeForegroundService::class.java))
                isRunning = false
                true
            }
        }
    }
}
