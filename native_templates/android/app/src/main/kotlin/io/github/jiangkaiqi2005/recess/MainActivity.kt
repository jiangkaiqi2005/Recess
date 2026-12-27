package io.github.jiangkaiqi2005.recess

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.HapticFeedbackConstants
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class UpdateFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val context = applicationContext
        // 写盘和刷新共用串行后台队列，不占用主线程，也不会交错提交两份课表。
        MethodChannel(
            messenger,
            "io.github.jiangkaiqi2005.recess/widget",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method != "sync") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val saved = WidgetData.save(
                context,
                requireNotNull(call.argument<String>("occurrences")),
                requireNotNull(call.argument<String>("semester_days"))
            )
            result.success(saved && CourseWidgetProvider.refreshAll(context))
        }
        // 语义触觉反馈：直接调用 View.performHapticFeedback，无需 VIBRATE 权限，
        // 并自动遵循系统触感总开关；按 API 级别映射现代线性马达常量。
        MethodChannel(
            messenger,
            "io.github.jiangkaiqi2005.recess/haptics"
        ).setMethodCallHandler { call, result ->
            if (call.method != "play") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val type = call.argument<String>("type")
            val constant = resolveHapticConstant(type)
            val decorView = window?.decorView
            if (constant == null || decorView == null) {
                result.success(false)
                return@setMethodCallHandler
            }
            // 已合法分派给系统按当前系统触感开关处理；系统关闭触感时返回 false 属预期行为，
            // 不再回退触发 Flutter HapticFeedback 二次震动。
            decorView.performHapticFeedback(constant)
            result.success(true)
        }
        MethodChannel(messenger,
            "io.github.jiangkaiqi2005.recess/update").setMethodCallHandler { call, result ->
            if (call.method != "installApk") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val path = call.argument<String>("path")
                val allowed = File(cacheDir, "recess_updates/update.apk").canonicalFile
                val apk = path?.let { File(it).canonicalFile }
                if (apk != allowed || !allowed.isFile) {
                    result.error("INVALID_APK", "安装包不存在，请重新下载", null)
                    return@setMethodCallHandler
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    !packageManager.canRequestPackageInstalls()) {
                    startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName")))
                    result.success(false)
                    return@setMethodCallHandler
                }
                val uri = FileProvider.getUriForFile(this,
                    "$packageName.update_provider", allowed)
                startActivity(Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                })
                result.success(true)
            } catch (error: Exception) {
                result.error("INSTALL_FAILED", "无法打开系统安装页，请稍后重试", null)
            }
        }
    }

    private fun resolveHapticConstant(type: String?): Int? {
        val sdk = Build.VERSION.SDK_INT
        return when (type) {
            "tick" -> if (sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                HapticFeedbackConstants.SEGMENT_TICK
            } else {
                HapticFeedbackConstants.CLOCK_TICK
            }
            "press" -> if (sdk >= Build.VERSION_CODES.R) {
                HapticFeedbackConstants.GESTURE_END
            } else {
                HapticFeedbackConstants.KEYBOARD_TAP
            }
            "open" -> HapticFeedbackConstants.LONG_PRESS
            "grab" -> if (sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                HapticFeedbackConstants.DRAG_START
            } else {
                HapticFeedbackConstants.LONG_PRESS
            }
            "success" -> if (sdk >= Build.VERSION_CODES.R) {
                HapticFeedbackConstants.CONFIRM
            } else {
                HapticFeedbackConstants.KEYBOARD_TAP
            }
            "error" -> if (sdk >= Build.VERSION_CODES.R) {
                HapticFeedbackConstants.REJECT
            } else {
                HapticFeedbackConstants.LONG_PRESS
            }
            else -> null
        }
    }
}
