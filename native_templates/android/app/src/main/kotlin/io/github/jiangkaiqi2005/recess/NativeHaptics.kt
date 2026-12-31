package io.github.jiangkaiqi2005.recess

import android.content.Context
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.annotation.RequiresApi
import java.util.Locale

/**
 * 六语义原生触觉定义（与 Dart `lib/core/haptics/app_haptics.dart` 保持线协议一致）。
 */
enum class HapticSemantic(val wireName: String) {
    TICK("tick"),
    PRESS("press"),
    OPEN("open"),
    GRAB("grab"),
    SUCCESS("success"),
    ERROR("error");

    companion object {
        fun fromWireName(raw: String?): HapticSemantic? =
            entries.firstOrNull { it.wireName == raw }
    }
}

/**
 * Android 设备厂商分类与触觉路由策略（单一声明表，基于 `Build.MANUFACTURER` 与 `Build.BRAND`）。
 *
 * - [preferViewFirst]：系统触感开启且未显式上报无预设效果时，优先走 `View.performHapticFeedback`
 *   保留原厂线性马达调校（小米 HyperOS / ColorOS / Flyme / Pixel）。
 * - [allowPrimitives]：是否允许在 API 30+ 使用 `VibrationEffect.Composition` 原语组合
 *   （vivo OriginOS 上实测大量机型原语静默无回退，故关闭）。
 * - [forceMediaUsage]：是否固定使用 `USAGE_MEDIA` 通道（规避 OriginOS 6 `USAGE_TOUCH` /
 *   `USAGE_UNKNOWN` 拦截）。
 * - [useVivoSafeFallback]：兜底走 `View.performHapticFeedback` 时改用 OriginOS 实测可用的
 *   `CONTEXT_CLICK` / `LONG_PRESS`（避开被吞的 `KEYBOARD_TAP` / `VIRTUAL_KEY`）。
 */
enum class HapticVendor(
    val preferViewFirst: Boolean,
    val allowPrimitives: Boolean,
    val forceMediaUsage: Boolean,
    val useVivoSafeFallback: Boolean,
    private vararg val tokens: String,
) {
    VIVO(
        preferViewFirst = false,
        allowPrimitives = false,
        forceMediaUsage = true,
        useVivoSafeFallback = true,
        "vivo",
        "iqoo",
    ),
    XIAOMI(
        preferViewFirst = true,
        allowPrimitives = true,
        forceMediaUsage = false,
        useVivoSafeFallback = false,
        "xiaomi",
        "redmi",
        "poco",
        "blackshark",
    ),
    OPPO(
        preferViewFirst = true,
        allowPrimitives = true,
        forceMediaUsage = false,
        useVivoSafeFallback = false,
        "oppo",
        "oneplus",
        "realme",
    ),
    HUAWEI(
        preferViewFirst = false,
        allowPrimitives = true,
        forceMediaUsage = false,
        useVivoSafeFallback = false,
        "huawei",
    ),
    HONOR(
        preferViewFirst = false,
        allowPrimitives = true,
        forceMediaUsage = false,
        useVivoSafeFallback = false,
        "honor",
    ),
    SAMSUNG(
        preferViewFirst = false,
        allowPrimitives = true,
        forceMediaUsage = false,
        useVivoSafeFallback = false,
        "samsung",
    ),
    MEIZU(
        preferViewFirst = true,
        allowPrimitives = true,
        forceMediaUsage = false,
        useVivoSafeFallback = false,
        "meizu",
    ),
    OTHER(
        preferViewFirst = true,
        allowPrimitives = true,
        forceMediaUsage = false,
        useVivoSafeFallback = false,
    );

    companion object {
        fun of(manufacturer: String?, brand: String? = null): HapticVendor =
            match(manufacturer) ?: match(brand) ?: OTHER

        private fun match(raw: String?): HapticVendor? {
            // 必须用 Locale.ROOT，防止土耳其语等区域下 "VIVO"/"Xiaomi" 小写出现无点 ı 导致匹配失效。
            val normalized = raw?.trim()?.lowercase(Locale.ROOT).orEmpty()
            if (normalized.isEmpty()) return null
            return entries.firstOrNull { vendor ->
                vendor.tokens.any { token -> normalized == token }
            }
        }
    }
}

/** 传给 `Vibrator.vibrate` 的用途通道，绝不传空（避免 OriginOS `USAGE_UNKNOWN` 拦截）。 */
enum class HapticUsage {
    TOUCH,
    MEDIA,
}

/** 单个原语步进（用于 API 30+ `VibrationEffect.Composition`）。 */
data class PrimitiveStep(
    val primitiveId: Int,
    val scale: Float,
    val delayMs: Int = 0,
)

/**
 * 类型安全的定时脉冲/波形规格，编译期消除时长数组与振幅数组错配的非法状态。
 */
sealed interface HapticPulse {
    /** 单段脉冲（对应 `VibrationEffect.createOneShot(durationMs, amplitude)`）。 */
    data class OneShot(val durationMs: Long, val amplitude: Int) : HapticPulse {
        init {
            require(durationMs > 0L) { "durationMs must be positive" }
            require(amplitude == DEFAULT_AMPLITUDE || amplitude in 1..255) {
                "amplitude must be DEFAULT_AMPLITUDE or 1..255"
            }
        }
    }

    /** 带逐段振幅的线性马达波形（对应 `VibrationEffect.createWaveform(timings, amplitudes, -1)`）。 */
    data class AmplitudeWaveform(
        val timingsMs: List<Long>,
        val amplitudes: List<Int>,
    ) : HapticPulse {
        init {
            require(timingsMs.isNotEmpty() && timingsMs.size == amplitudes.size) {
                "timingsMs and amplitudes must be non-empty and have the same length"
            }
        }
    }

    /** 转子马达满幅停-振交替波形（对应 `VibrationEffect.createWaveform(timings, -1)`，首项为 0 立即起振）。 */
    data class PatternWaveform(val timingsMs: List<Long>) : HapticPulse {
        init {
            require(timingsMs.size >= 2) { "pattern waveform needs at least [delay, on]" }
        }
    }

    companion object {
        const val DEFAULT_AMPLITUDE = -1
    }
}

/** 硬件与系统能力快照（纯数据，便于 JVM 单测完整覆盖所有厂商与 API 组合）。 */
data class HapticCapabilities(
    val sdkInt: Int,
    val vendor: HapticVendor,
    val hasVibrator: Boolean,
    val hasAmplitudeControl: Boolean,
    val systemHapticEnabled: Boolean,
    val viewAttached: Boolean,
    val supportsStandardEffects: Boolean,
    val supportedPrimitives: Set<Int> = emptySet(),
    val vibratorAvailable: Boolean = hasVibrator,
)

/** 按优先级排好序的可执行触觉动作，逐项尝试直到有一项成功。 */
sealed interface HapticAction {
    data class ViewFeedback(val constant: Int) : HapticAction
    data class Primitives(val steps: List<PrimitiveStep>, val usage: HapticUsage) : HapticAction
    data class Pulse(val pulse: HapticPulse, val usage: HapticUsage) : HapticAction
}

/**
 * 纯 Kotlin 跨厂商触觉路由规划器（不调用 Android 运行时，供 JVM 单测直接验证）。
 *
 * 常量数值直接对齐 Android SDK 定义，保证在纯 JVM 测试环境下也能准确验证：
 * - `HapticFeedbackConstants`: LONG_PRESS=0, KEYBOARD_TAP=3, CLOCK_TICK=4, CONTEXT_CLICK=6,
 *   CONFIRM=16, REJECT=17, DRAG_START=25, SEGMENT_TICK=26
 * - `VibrationEffect.Composition`: PRIMITIVE_CLICK=1, PRIMITIVE_THUD=2, PRIMITIVE_TICK=7
 */
object NativeHapticsPlanner {
    const val HFC_LONG_PRESS = 0
    const val HFC_KEYBOARD_TAP = 3
    const val HFC_CLOCK_TICK = 4
    const val HFC_CONTEXT_CLICK = 6
    const val HFC_CONFIRM = 16
    const val HFC_REJECT = 17
    const val HFC_DRAG_START = 25
    const val HFC_SEGMENT_TICK = 26

    const val PRIMITIVE_CLICK = 1
    const val PRIMITIVE_THUD = 2
    const val PRIMITIVE_TICK = 7

    const val API_R = 30
    const val API_S = 31
    const val API_UPSIDE_DOWN_CAKE = 34

    /** 标准 `View.performHapticFeedback` 语义映射（保留小米 14 / HyperOS 已验证的脆爽分层手感）。 */
    fun resolveStandardConstant(semantic: HapticSemantic, sdkInt: Int): Int =
        when (semantic) {
            HapticSemantic.TICK ->
                if (sdkInt >= API_UPSIDE_DOWN_CAKE) HFC_SEGMENT_TICK else HFC_CLOCK_TICK
            HapticSemantic.PRESS -> HFC_KEYBOARD_TAP
            HapticSemantic.OPEN -> HFC_LONG_PRESS
            HapticSemantic.GRAB ->
                if (sdkInt >= API_UPSIDE_DOWN_CAKE) HFC_DRAG_START else HFC_LONG_PRESS
            HapticSemantic.SUCCESS ->
                if (sdkInt >= API_R) HFC_CONFIRM else HFC_KEYBOARD_TAP
            HapticSemantic.ERROR ->
                if (sdkInt >= API_R) HFC_REJECT else HFC_LONG_PRESS
        }

    /**
     * vivo / iQOO（OriginOS）上仅作 `Vibrator` 异常或不可用时的兜底常量：
     * 实测 OriginOS 会静默吞掉 `KEYBOARD_TAP (3)` / `VIRTUAL_KEY (1)`，
     * 而 `CONTEXT_CLICK (6)` 与 `LONG_PRESS (0)` 可用。
     */
    fun resolveVivoSafeConstant(semantic: HapticSemantic): Int =
        when (semantic) {
            HapticSemantic.TICK,
            HapticSemantic.PRESS,
            HapticSemantic.SUCCESS,
            -> HFC_CONTEXT_CLICK
            HapticSemantic.OPEN,
            HapticSemantic.GRAB,
            HapticSemantic.ERROR,
            -> HFC_LONG_PRESS
        }

    /**
     * 计算传给 `Vibrator.vibrate` 的用途通道：
     * - vivo / iQOO（OriginOS 6+）：始终用 `USAGE_MEDIA`，实测唯一无论系统触摸反馈开关均能
     *   `finished, vibrated` 稳定出振的通道（避免 `USAGE_UNKNOWN` 报 `ignored_missing_permission`
     *   与 `USAGE_TOUCH` 报 `ignored_for_settings`）；
     * - 其他厂商：系统触感开时用 `USAGE_TOUCH`；系统触感关但应用内「触感反馈」仍开启时切 `USAGE_MEDIA`，
     *   确保应用内触感总开关在全部机型上行为一致。
     */
    fun resolveUsage(vendor: HapticVendor, systemHapticEnabled: Boolean): HapticUsage =
        if (vendor.forceMediaUsage || !systemHapticEnabled) {
            HapticUsage.MEDIA
        } else {
            HapticUsage.TOUCH
        }

    /**
     * 跨机型定时脉冲/波形配方：
     * - 支持振幅控制（线性马达 LRA）：14–34 ms 短脉冲 + 振幅分级，脆爽无拖泥带水；
     * - 不支持振幅控制（转子马达 ERM / 低端机）：28–70 ms 起振时长，确保马达转起来有清晰体感。
     */
    fun resolvePulse(semantic: HapticSemantic, hasAmplitudeControl: Boolean): HapticPulse =
        if (hasAmplitudeControl) {
            when (semantic) {
                HapticSemantic.TICK -> HapticPulse.OneShot(durationMs = 14L, amplitude = 140)
                HapticSemantic.PRESS -> HapticPulse.OneShot(durationMs = 18L, amplitude = 195)
                HapticSemantic.OPEN -> HapticPulse.OneShot(durationMs = 28L, amplitude = 235)
                HapticSemantic.GRAB -> HapticPulse.OneShot(durationMs = 34L, amplitude = 255)
                HapticSemantic.SUCCESS -> HapticPulse.AmplitudeWaveform(
                    timingsMs = listOf(16L, 48L, 24L),
                    amplitudes = listOf(175, 0, 240),
                )
                HapticSemantic.ERROR -> HapticPulse.AmplitudeWaveform(
                    timingsMs = listOf(28L, 42L, 28L, 42L, 32L),
                    amplitudes = listOf(255, 0, 235, 0, 255),
                )
            }
        } else {
            when (semantic) {
                HapticSemantic.TICK ->
                    HapticPulse.OneShot(durationMs = 28L, amplitude = HapticPulse.DEFAULT_AMPLITUDE)
                HapticSemantic.PRESS ->
                    HapticPulse.OneShot(durationMs = 36L, amplitude = HapticPulse.DEFAULT_AMPLITUDE)
                HapticSemantic.OPEN ->
                    HapticPulse.OneShot(durationMs = 52L, amplitude = HapticPulse.DEFAULT_AMPLITUDE)
                HapticSemantic.GRAB ->
                    HapticPulse.OneShot(durationMs = 64L, amplitude = HapticPulse.DEFAULT_AMPLITUDE)
                HapticSemantic.SUCCESS ->
                    HapticPulse.PatternWaveform(listOf(0L, 32L, 55L, 48L))
                HapticSemantic.ERROR ->
                    HapticPulse.PatternWaveform(listOf(0L, 55L, 50L, 55L, 50L, 65L))
            }
        }

    /**
     * API 30+ 硬件原语组合配方（仅在硬件经 `arePrimitivesSupported` 确认全部原语支持时选用）。
     * `PRIMITIVE_THUD` 在 API 31（Android 12）引入，API 30 下自动改为高强度 `PRIMITIVE_CLICK`。
     */
    fun resolvePrimitives(
        semantic: HapticSemantic,
        supportedPrimitives: Set<Int>,
        sdkInt: Int,
    ): List<PrimitiveStep>? {
        if (sdkInt < API_R) return null
        val heavyPrimitive =
            if (sdkInt >= API_S && PRIMITIVE_THUD in supportedPrimitives) {
                PRIMITIVE_THUD
            } else {
                PRIMITIVE_CLICK
            }
        val recipe = when (semantic) {
            HapticSemantic.TICK -> listOf(PrimitiveStep(PRIMITIVE_TICK, 0.38f))
            HapticSemantic.PRESS -> listOf(PrimitiveStep(PRIMITIVE_CLICK, 0.58f))
            HapticSemantic.OPEN -> listOf(PrimitiveStep(PRIMITIVE_CLICK, 0.85f))
            HapticSemantic.GRAB -> listOf(PrimitiveStep(heavyPrimitive, 0.90f))
            HapticSemantic.SUCCESS -> listOf(
                PrimitiveStep(PRIMITIVE_CLICK, 0.55f),
                PrimitiveStep(PRIMITIVE_CLICK, 0.90f, delayMs = 55),
            )
            HapticSemantic.ERROR -> listOf(
                PrimitiveStep(heavyPrimitive, 0.95f),
                PrimitiveStep(PRIMITIVE_CLICK, 0.80f, delayMs = 50),
            )
        }
        return if (recipe.all { it.primitiveId in supportedPrimitives }) recipe else null
    }

    /**
     * 为指定语义与当前设备能力快照生成有序执行计划：
     * 1. 确认无震动马达（平板等）：直接返回空列表静默跳过；
     * 2. 小米 / ColorOS / 魅族 / Pixel 等 `preferViewFirst` 机型在系统触感开启且未明确上报无预设效果时，
     *    优先尝试 `View.performHapticFeedback(..., FLAG_IGNORE_VIEW_SETTING)`，失败后再走 `Vibrator`；
     * 3. `Vibrator` 服务可用时：
     *    - vivo / iQOO（OriginOS）：跳过不可靠的 `Composition` 原语，直接走带 `USAGE_MEDIA` 的定时脉冲/波形；
     *    - 华为 / 荣耀 / 三星 / 低端机及其他厂商兜底：硬件确认支持原语时优先走六档区分清晰的
     *      `Composition` 原语，否则直接走按马达振幅校准的六档定时脉冲/波形（不经粗粒度 `Predefined`，
     *      避免 `PRESS`/`OPEN`/`SUCCESS` 坍缩为同一 `EFFECT_CLICK`）；
     * 4. 末级兜底：若 `Vibrator` 不可用（如少数 ROM `getSystemService` 异常返回 null）或调用抛异常，
     *    在 View 已挂载时回退至对应厂商安全常量。
     */
    fun plan(semantic: HapticSemantic, caps: HapticCapabilities): List<HapticAction> {
        if (!caps.hasVibrator) return emptyList()

        val actions = mutableListOf<HapticAction>()
        val usage = resolveUsage(caps.vendor, caps.systemHapticEnabled)
        val preferViewFirst =
            caps.viewAttached &&
                caps.systemHapticEnabled &&
                caps.supportsStandardEffects &&
                caps.vendor.preferViewFirst

        if (preferViewFirst) {
            actions += HapticAction.ViewFeedback(resolveStandardConstant(semantic, caps.sdkInt))
        }

        if (caps.vibratorAvailable) {
            if (caps.vendor.allowPrimitives) {
                val primitives =
                    resolvePrimitives(semantic, caps.supportedPrimitives, caps.sdkInt)
                if (primitives != null) {
                    actions += HapticAction.Primitives(primitives, usage)
                }
            }

            actions += HapticAction.Pulse(
                pulse = resolvePulse(semantic, caps.hasAmplitudeControl),
                usage = usage,
            )
        }

        if (caps.viewAttached && !preferViewFirst) {
            val fallbackConstant = if (caps.vendor.useVivoSafeFallback) {
                resolveVivoSafeConstant(semantic)
            } else {
                resolveStandardConstant(semantic, caps.sdkInt)
            }
            actions += HapticAction.ViewFeedback(fallbackConstant)
        }

        return actions
    }
}

/** 触觉执行器抽象（解耦 Android 硬件 API 与纯 JVM 测试）。 */
interface HapticExecutor {
    fun performViewFeedback(constant: Int): Boolean
    fun vibratePrimitives(steps: List<PrimitiveStep>, usage: HapticUsage): Boolean
    fun vibratePulse(pulse: HapticPulse, usage: HapticUsage): Boolean
}

/** 按 [NativeHapticsPlanner.plan] 顺序逐项执行，首个返回 `true` 即停止。 */
object NativeHapticsDispatcher {
    fun dispatch(
        semantic: HapticSemantic,
        caps: HapticCapabilities,
        executor: HapticExecutor,
    ): Boolean {
        val actions = NativeHapticsPlanner.plan(semantic, caps)
        for (action in actions) {
            val ok = when (action) {
                is HapticAction.ViewFeedback -> executor.performViewFeedback(action.constant)
                is HapticAction.Primitives -> executor.vibratePrimitives(action.steps, action.usage)
                is HapticAction.Pulse -> executor.vibratePulse(action.pulse, action.usage)
            }
            if (ok) return true
        }
        return false
    }
}

/**
 * Android 运行时原生触觉桥接：
 * - 缓存静态硬件能力（厂商、马达存在性、振幅控制、支持的原语集合）；
 * - 按需读取系统触感开关（无马达设备与 vivo/iQOO 跳过主线程 Settings IPC）；
 * - 委托 [NativeHapticsDispatcher] 完成跨厂商稳定触觉派发，所有异常均安全兜底不崩主流程。
 */
class AndroidNativeHaptics(context: Context) {
    private val context = context.applicationContext
    private val vendor: HapticVendor = HapticVendor.of(Build.MANUFACTURER, Build.BRAND)
    private val vibrator: Vibrator? by lazy { resolveVibrator(this.context) }

    /**
     * `vibrator == null` 仅代表系统服务异常返回空（如少数魔改 ROM），不误判为无马达平板，
     * 仍允许走 `ViewFeedback` 兜底；只有 `vibrator.hasVibrator() == false` 才确认无马达。
     */
    private val hasVibrator: Boolean by lazy {
        val v = vibrator ?: return@lazy true
        runCatching { v.hasVibrator() }.getOrDefault(true)
    }

    private val vibratorAvailable: Boolean by lazy {
        val v = vibrator ?: return@lazy false
        runCatching { v.hasVibrator() }.getOrDefault(true)
    }

    private val hasAmplitudeControl: Boolean by lazy {
        if (!vibratorAvailable || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            false
        } else {
            runCatching { vibrator?.hasAmplitudeControl() == true }.getOrDefault(false)
        }
    }

    private val supportedPrimitives: Set<Int> by lazy {
        val v = vibrator
        if (!vibratorAvailable || v == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            emptySet()
        } else {
            querySupportedPrimitives(v)
        }
    }

    private val supportsStandardEffects: Boolean by lazy {
        val v = vibrator
        if (!vibratorAvailable || v == null) {
            false
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            queryStandardEffectsSupported(v)
        } else {
            hasAmplitudeControl
        }
    }

    fun play(type: String?, decorView: View?): Boolean {
        val semantic = HapticSemantic.fromWireName(type) ?: return false
        if (!hasVibrator) return false
        val systemHapticEnabled = if (vendor.forceMediaUsage) {
            false
        } else {
            readSystemHapticEnabled()
        }
        val capabilities = HapticCapabilities(
            sdkInt = Build.VERSION.SDK_INT,
            vendor = vendor,
            hasVibrator = hasVibrator,
            hasAmplitudeControl = hasAmplitudeControl,
            systemHapticEnabled = systemHapticEnabled,
            viewAttached = decorView != null && decorView.isAttachedToWindow,
            supportsStandardEffects = supportsStandardEffects,
            supportedPrimitives = supportedPrimitives,
            vibratorAvailable = vibratorAvailable,
        )
        val executor = object : HapticExecutor {
            override fun performViewFeedback(constant: Int): Boolean {
                val view = decorView ?: return false
                if (!view.isAttachedToWindow) return false
                return runCatching {
                    view.performHapticFeedback(
                        constant,
                        HapticFeedbackConstants.FLAG_IGNORE_VIEW_SETTING,
                    )
                }.getOrDefault(false)
            }

            override fun vibratePrimitives(
                steps: List<PrimitiveStep>,
                usage: HapticUsage,
            ): Boolean {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
                val v = vibrator ?: return false
                return runCatching {
                    val composition = VibrationEffect.startComposition()
                    for (step in steps) {
                        composition.addPrimitive(step.primitiveId, step.scale, step.delayMs)
                    }
                    vibrateEffect(v, composition.compose(), usage)
                    true
                }.getOrDefault(false)
            }

            override fun vibratePulse(pulse: HapticPulse, usage: HapticUsage): Boolean {
                val v = vibrator ?: return false
                return runCatching {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        vibrateEffect(v, buildPulseEffect(pulse), usage)
                    } else {
                        vibrateLegacy(v, pulse, usage)
                    }
                    true
                }.getOrDefault(false)
            }
        }
        return NativeHapticsDispatcher.dispatch(semantic, capabilities, executor)
    }

    private fun readSystemHapticEnabled(): Boolean =
        runCatching {
            val resolver = context.contentResolver
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                // Android 13+ 弃用 HAPTIC_FEEDBACK_ENABLED，Pixel / One UI 5+ / ColorOS 13+ 等
                // 关闭「触摸反馈」时会把 haptic_feedback_intensity 置 0 而保持旧键为 1。
                val intensity = Settings.System.getInt(resolver, "haptic_feedback_intensity", -1)
                if (intensity == 0) return@runCatching false
            }
            @Suppress("DEPRECATION")
            Settings.System.getInt(
                resolver,
                Settings.System.HAPTIC_FEEDBACK_ENABLED,
                1,
            ) != 0
        }.getOrDefault(true)

    @RequiresApi(Build.VERSION_CODES.R)
    private fun queryStandardEffectsSupported(v: Vibrator): Boolean =
        runCatching {
            val statuses = v.areEffectsSupported(
                VibrationEffect.EFFECT_CLICK,
                VibrationEffect.EFFECT_TICK,
            )
            // 仅当全部探测项明确返回 SUPPORT_NO（如低端机 mSupportedEffects=[]）才视为不支持；
            // 旧 HIDL HAL（如一加 8 / 小米旧旗舰）返回 SUPPORT_UNKNOWN 时保留原生 performHapticFeedback。
            !(statuses.isNotEmpty() && statuses.all { it == Vibrator.VIBRATION_EFFECT_SUPPORT_NO })
        }.getOrDefault(true)

    @RequiresApi(Build.VERSION_CODES.R)
    private fun querySupportedPrimitives(v: Vibrator): Set<Int> {
        val candidates = buildList {
            add(VibrationEffect.Composition.PRIMITIVE_CLICK)
            add(VibrationEffect.Composition.PRIMITIVE_TICK)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                add(VibrationEffect.Composition.PRIMITIVE_THUD)
            }
        }.toIntArray()
        return runCatching {
            val statuses = v.arePrimitivesSupported(*candidates)
            buildSet {
                for (i in candidates.indices) {
                    if (i < statuses.size && statuses[i]) {
                        add(candidates[i])
                    }
                }
            }
        }.getOrDefault(emptySet())
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun buildPulseEffect(pulse: HapticPulse): VibrationEffect =
        when (pulse) {
            is HapticPulse.OneShot ->
                VibrationEffect.createOneShot(pulse.durationMs, pulse.amplitude)
            is HapticPulse.AmplitudeWaveform ->
                VibrationEffect.createWaveform(
                    pulse.timingsMs.toLongArray(),
                    pulse.amplitudes.toIntArray(),
                    -1,
                )
            is HapticPulse.PatternWaveform ->
                VibrationEffect.createWaveform(pulse.timingsMs.toLongArray(), -1)
        }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun vibrateEffect(v: Vibrator, effect: VibrationEffect, usage: HapticUsage) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val attrUsage = when (usage) {
                HapticUsage.TOUCH -> VibrationAttributes.USAGE_TOUCH
                HapticUsage.MEDIA -> VibrationAttributes.USAGE_MEDIA
            }
            v.vibrate(effect, VibrationAttributes.createForUsage(attrUsage))
        } else {
            @Suppress("DEPRECATION")
            v.vibrate(effect, buildLegacyAudioAttributes(usage))
        }
    }

    @Suppress("DEPRECATION")
    private fun vibrateLegacy(v: Vibrator, pulse: HapticPulse, usage: HapticUsage) {
        val attrs = buildLegacyAudioAttributes(usage)
        when (pulse) {
            is HapticPulse.OneShot -> v.vibrate(pulse.durationMs, attrs)
            is HapticPulse.PatternWaveform -> v.vibrate(pulse.timingsMs.toLongArray(), -1, attrs)
            is HapticPulse.AmplitudeWaveform -> {
                val pattern = buildList {
                    add(0L)
                    addAll(pulse.timingsMs)
                }.toLongArray()
                v.vibrate(pattern, -1, attrs)
            }
        }
    }

    private fun buildLegacyAudioAttributes(usage: HapticUsage): AudioAttributes {
        val audioUsage = when (usage) {
            HapticUsage.TOUCH -> AudioAttributes.USAGE_ASSISTANCE_SONIFICATION
            HapticUsage.MEDIA -> AudioAttributes.USAGE_MEDIA
        }
        return AudioAttributes.Builder()
            .setUsage(audioUsage)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
    }

    companion object {
        private fun resolveVibrator(context: Context): Vibrator? =
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                        ?.defaultVibrator
                } else {
                    @Suppress("DEPRECATION")
                    context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                }
            }.getOrNull()
    }
}
