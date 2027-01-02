package io.github.jiangkaiqi2005.recess

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class UpdateFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private val nativeHaptics: AndroidNativeHaptics by lazy {
        AndroidNativeHaptics(applicationContext)
    }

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
        // 跨厂商稳定触觉反馈（见 NativeHaptics.kt）：
        // 小米/ColorOS/Pixel 等支持预设效果的机型保留原生 View.performHapticFeedback 调校并在失败时自动兜底；
        // vivo/iQOO（OriginOS）、华为、荣耀、三星与无预设效果低端机直接经 Vibrator 通道带显式 Usage 稳定出振。
        MethodChannel(
            messenger,
            "io.github.jiangkaiqi2005.recess/haptics"
        ).setMethodCallHandler { call, result ->
            if (call.method != "play") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val type = call.argument<String>("type")
            result.success(nativeHaptics.play(type, window?.decorView))
        }
        MethodChannel(
            messenger,
            "io.github.jiangkaiqi2005.recess/update"
        ).setMethodCallHandler { call, result ->
            if (call.method != "installApk") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            handleInstallApk(call, result)
        }
    }

    private fun handleInstallApk(call: MethodCall, result: MethodChannel.Result) {
        try {
            val path = call.argument<String>("path")
            val allowed = File(cacheDir, "recess_updates/update.apk").canonicalFile
            val apk = path?.let { File(it).canonicalFile }
            if (apk != allowed || !allowed.isFile) {
                result.error("INVALID_APK", "安装包不存在，请重新下载", null)
                return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !packageManager.canRequestPackageInstalls()) {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName")
                    )
                )
                result.success(false)
                return
            }
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.update_provider",
                allowed
            )
            startActivity(
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            )
            result.success(true)
        } catch (error: Exception) {
            result.error("INSTALL_FAILED", "无法打开系统安装页，请稍后重试", null)
        }
    }
}
