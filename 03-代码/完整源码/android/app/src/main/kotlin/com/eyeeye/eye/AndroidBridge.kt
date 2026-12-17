package com.eyeeye.eye

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * eye眼 · Android 平台杂务桥
 *
 * 这里放的都是「必须要原生 Context / Activity 才能干」的事，
 * 分三类：
 *
 * 1. **查各种权限状态** —— 交给设置页显示成一张「保活检查清单」
 * 2. **跳到对应的系统设置页** —— 用户自己点一下就能放行
 * 3. **屏幕常亮开关** —— 提醒的那 1 分钟里别让屏幕自己睡过去
 *
 * ## 为什么只「查」和「跳」，不「偷偷申请」
 *
 * 除了通知权限（`POST_NOTIFICATIONS`）可以走标准运行时弹窗，
 * 其余几项在国产 ROM 上**没有统一的申请 API** —— 自启动、后台弹出界面、
 * 电池优化白名单，各家都在自己的设置里，且大多不允许第三方直接跳转申请。
 * 与其写一堆注定失败的自动申请，不如老实给用户一张清单，
 * 每一项标明「为什么需要」+ 一个「去设置」按钮。
 *
 * ## Activity 引用为什么用 WeakReference
 *
 * 这个 object 是进程级单例，活的时间比任何 Activity 都长。
 * 直接持有 Activity 强引用，屏幕旋转一次就泄漏一个。
 */
object AndroidBridge {

    /** 与 `lib/services/android_permissions.dart` 里的常量必须一致 */
    private const val CHANNEL_NAME = "eye/android"

    /** 通知权限的请求码，回执在 MainActivity.onRequestPermissionsResult */
    const val REQUEST_CODE_NOTIFICATION = 2001

    private var channel: MethodChannel? = null
    private var activityRef: WeakReference<Activity>? = null

    private val activity: Activity? get() = activityRef?.get()

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        activityRef = WeakReference(activity)
        val ctx = activity.applicationContext

        channel?.setMethodCallHandler(null)
        channel = MethodChannel(messenger, CHANNEL_NAME).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> result.success(collectStatus(ctx))

                    "requestNotifications" -> {
                        requestNotificationPermission()
                        result.success(null)
                    }

                    "openNotificationSettings" ->
                        result.success(open(ctx, appNotificationSettingsIntent(ctx)))

                    "openIgnoreBatteryOptimizations" ->
                        result.success(open(ctx, ignoreBatteryIntent(ctx)))

                    "openFullScreenIntentSettings" ->
                        result.success(open(ctx, fullScreenIntentIntent(ctx)))

                    "openOverlaySettings" ->
                        result.success(open(ctx, overlaySettingsIntent(ctx)))

                    "openBackgroundPopupSettings" ->
                        result.success(open(ctx, backgroundPopupIntent(ctx)))

                    "bringToFront" ->
                        result.success(bringToFront(ctx))

                    "openAutoStartSettings" ->
                        result.success(open(ctx, autoStartIntent(ctx)))

                    "openAppSettings" ->
                        result.success(open(ctx, appDetailsIntent(ctx)))

                    "setKeepScreenOn" -> {
                        setKeepScreenOn(call.argument<Boolean>("on") ?: false)
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    // ══════════════════════════════════════════════════════════
    // 1 · 权限状态
    // ══════════════════════════════════════════════════════════

    /**
     * 汇总当前所有「会影响到提醒能不能弹出来」的系统状态。
     *
     * 字段含义都按**用户视角**取名（`xxxOk = true` 表示这一项不用管了），
     * Dart 侧直接拿来画勾和叉，不做二次推断。
     */
    private fun collectStatus(context: Context): Map<String, Boolean> {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager

        // ① 通知总开关（用户可能整个把 eye眼的通知关掉了）
        val notificationsEnabled = nm?.areNotificationsEnabled() ?: false

        // ② 通知的运行时权限（Android 13+ 才有这一层，低版本恒为已授予）
        val notificationPermission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                    PackageManager.PERMISSION_GRANTED
        } else {
            true
        }

        // ③ 电池优化白名单。⚠️ 注意这里取的是 isIgnoringBatteryOptimizations
        //    （已经在白名单里 = true），直觉上容易搞反
        val batteryUnrestricted = pm?.isIgnoringBatteryOptimizations(context.packageName) ?: true

        // ④ 全屏 Intent 是否被系统放行 —— Android 14 起普通应用默认不给。
        //    这条只在锁屏 / 熄屏时真的能拉起界面。
        val fullScreenIntentOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            nm?.canUseFullScreenIntent() ?: false
        } else {
            true
        }

        // ⑤ 「显示在其他应用上层」。授予后，后台 startActivity 才不被静默丢掉。
        //    API 23 以下没有这道开关，视为已允许。
        val canDrawOverlays = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(context)
        } else {
            true
        }

        return mapOf(
            "notificationsEnabled" to notificationsEnabled,
            "notificationPermission" to notificationPermission,
            "batteryUnrestricted" to batteryUnrestricted,
            "fullScreenIntent" to fullScreenIntentOk,
            "canDrawOverlays" to canDrawOverlays,
        )
    }

    /**
     * 弹系统的通知权限对话框（只对 Android 13+ 有意义）。
     *
     * ⚠️ **不回执**。这是刻意的：授权结果在 `onRequestPermissionsResult`
     * 里拿得到，但把它一路送回 Dart 需要额外维护一份挂起的 result，
     * 而 Dart 侧回到前台时本来就会重新查一次状态（见设置页的
     * `didChangeAppLifecycleState`）。少一条链路就少一处能出错的地方。
     */
    private fun requestNotificationPermission() {
        val act = activity ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        try {
            act.requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_CODE_NOTIFICATION,
            )
        } catch (e: Exception) {
            // 申请失败就去设置页，用户手动开
            open(act, appNotificationSettingsIntent(act))
        }
    }

    // ══════════════════════════════════════════════════════════
    // 2 · 各类系统设置页
    // ══════════════════════════════════════════════════════════

    /** 打开一个 Intent；返回是否真的跳过去了 */
    private fun open(context: Context, intent: Intent?): Boolean {
        if (intent == null) return false
        return try {
            if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (e: Exception) {
            // 目标设置页在某些 ROM 上不存在 —— 由 Dart 侧兜底提示
            false
        }
    }

    /** 本应用的通知设置页 */
    private fun appNotificationSettingsIntent(context: Context): Intent =
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        }

    /** 本应用的应用详情页（所有权限的入口，国产 ROM 的兜底选择） */
    private fun appDetailsIntent(context: Context): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.parse("package:${context.packageName}")
        }

    /**
     * 「允许电池优化」——也就是把本应用从电池优化里**排除**。
     *
     * 这是 Android 官方的标准入口（`ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`），
     * 会弹一个系统对话框，用户点「允许」即可，比自己去设置里翻快得多。
     */
    @SuppressLint("BatteryLife")
    private fun ignoreBatteryIntent(context: Context): Intent =
        Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
            data = Uri.parse("package:${context.packageName}")
        }

    /**
     * 「允许全屏通知」—— Android 14 起普通应用要单独开的一级。
     * 低版本没有这个页面，返回 null 由调用方兜底到应用详情页。
     */
    private fun fullScreenIntentIntent(context: Context): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT).apply {
                data = Uri.parse("package:${context.packageName}")
            }
        } else {
            null
        }

    /**
     * 「显示在其他应用上层」。
     *
     * 没有运行时弹窗，只能把用户送到系统这页自己开。
     * data 带上本包名，多数系统会直接定位到 eye眼 这一行。
     */
    private fun overlaySettingsIntent(context: Context): Intent =
        Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:${context.packageName}"),
        )

    /**
     * 亮屏、人正在用别的 App 时，把 eye眼 拉到最前面。
     *
     * 没有悬浮窗权限时**直接返回 false**，不去发那次会被系统静默丢掉的
     * startActivity —— 丢了还不报错，调用方会误以为已经拉起来了。
     *
     * 返回 true 只表示「这次调用发出去了」，不表示界面已经在最前面。
     * 国产 ROM 还可能另有「后台弹出界面」开关，那一项挡住时这里仍然返回 true，
     * 界面却不上来。调用方用「是否回到前台」来确认，不要只看这个返回值。
     */
    private fun bringToFront(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            !Settings.canDrawOverlays(context)
        ) {
            return false
        }
        return try {
            val intent = Intent(context, MainActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT,
                )
            }
            context.applicationContext.startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }
    }

    /**
     * 「后台弹出界面」。各家 ROM 的页面，状态查不到。
     *
     * 悬浮窗开了仍可能被这一项拦住。依次试小米 / vivo / OPPO，
     * 都不认识就退回本应用详情页。
     */
    private fun backgroundPopupIntent(context: Context): Intent {
        val pkg = context.packageName
        val candidates = listOf(
            // 小米 / 红米：应用权限页里有「后台弹出界面」
            Intent("miui.intent.action.APP_PERM_EDITOR").apply {
                component = ComponentName(
                    "com.miui.securitycenter",
                    "com.miui.permcenter.permissions.PermissionsEditorActivity",
                )
                putExtra("extra_pkgname", pkg)
            },
            // vivo / iQOO
            Intent().apply {
                component = ComponentName(
                    "com.vivo.permissionmanager",
                    "com.vivo.permissionmanager.activity.SoftPermissionDetailActivity",
                )
                putExtra("packagename", pkg)
            },
            // OPPO / 一加 / realme（ColorOS）
            Intent().apply {
                component = ComponentName(
                    "com.coloros.safecenter",
                    "com.coloros.safecenter.permission.PermissionAppAllPermissionActivity",
                )
                putExtra("packageName", pkg)
            },
            // ColorOS 新包名
            Intent().apply {
                component = ComponentName(
                    "com.oplus.safecenter",
                    "com.oplus.safecenter.permission.PermissionAppAllPermissionActivity",
                )
                putExtra("packageName", pkg)
            },
        )

        for (intent in candidates) {
            try {
                if (context.packageManager.resolveActivity(intent, 0) != null) {
                    return intent
                }
            } catch (e: Exception) {
                // 继续试下一个
            }
        }

        return appDetailsIntent(context)
    }

    /**
     * 自启动管理页。
     *
     * ⚠️ **没有标准 API** —— 这段是各家 ROM 的组件名拼盘，属于行业惯例做法。
     * 依次试，谁能开就开谁，全都不行就退回到本应用的应用详情页
     * （国产 ROM 的自启动开关大多也能在那里面翻到）。
     *
     * 顺序按国内用户分布排：小米 → 华为/荣耀 → OPPO → vivo → 三星 → 魅族。
     */
    private fun autoStartIntent(context: Context): Intent {
        val candidates = listOf(
            // 小米 / 红米（MIUI、HyperOS）
            "com.miui.securitycenter" to
                    "com.miui.permcenter.autostart.AutoStartManagementActivity",
            // 华为 / 荣耀
            "com.huawei.systemmanager" to
                    "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            "com.huawei.systemmanager" to
                    "com.huawei.systemmanager.optimize.process.ProtectActivity",
            // OPPO / 一加 / realme（ColorOS）
            "com.coloros.safecenter" to
                    "com.coloros.safecenter.permission.startup.StartupAppListActivity",
            "com.coloros.safecenter" to
                    "com.coloros.safecenter.startupapp.StartupAppListActivity",
            "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity",
            // vivo（OriginOS / FuntouchOS）
            "com.vivo.permissionmanager" to
                    "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
            "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
            // 三星（One UI）
            "com.samsung.android.lool" to
                    "com.samsung.android.sm.ui.battery.BatteryActivity",
            // 魅族（Flyme）
            "com.meizu.safe" to "com.meizu.safe.permission.SmartBGActivity",
            // 联想
            "com.lenovo.security" to "com.lenovo.security.purebackground.PureBackgroundActivity",
            // 华硕
            "com.asus.mobilemanager" to "com.asus.mobilemanager.autostart.AutoStartActivity",
        )

        for ((pkg, cls) in candidates) {
            try {
                val intent = Intent().apply {
                    component = ComponentName(pkg, cls)
                    if (context !is Activity) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                // 先问系统认不认这个页面，认了再跳 —— 直接 startActivity
                // 会抛异常，一次只能试一个，太慢
                if (context.packageManager.resolveActivity(intent, 0) != null) {
                    return intent
                }
            } catch (e: Exception) {
                // 继续试下一个
            }
        }

        // 一个都不认识 → 退回本应用详情页
        return appDetailsIntent(context)
    }

    // ══════════════════════════════════════════════════════════
    // 3 · 屏幕常亮
    // ══════════════════════════════════════════════════════════

    /**
     * 提醒的这 1 分钟里让屏幕保持亮着。
     *
     * 不加这个的话，用户没碰手机时系统到点会自己息屏 —— 屏幕一息，
     * `ScreenStateService` 就会判成「用户离开了」，计时暂停、
     * 提醒界面上也会跳出「屏幕已关闭」的提示，观感很怪。
     *
     * ⚠️ **只在提醒期间开，结束必须关**（`release()` 里配平），
     * 否则会一直吃电 —— 这是最容易被忽略的耗电大户。
     */
    private fun setKeepScreenOn(on: Boolean) {
        val act = activity ?: return
        act.runOnUiThread {
            try {
                if (on) {
                    act.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    act.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
            } catch (e: Exception) {
                // 拿不到窗口就算了，最多是提醒期间屏幕可能自己黑掉
            }
        }
    }
}
