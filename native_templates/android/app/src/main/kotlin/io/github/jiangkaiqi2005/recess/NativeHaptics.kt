package io.github.jiangkaiqi2005.recess

import android.annotation.SuppressLint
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

/**
 * 与 Dart 侧 `HapticType.wireName` 对齐的 6 语义触觉分级。
 */
enum class HapticSemantic(val wireName: String) {
    TICK("tick"),
    PRESS("press"),
    OPEN("open"),
    GRAB("grab"),
    SUCCESS("success"),
    ERROR("error");

    companion object {
        fun fromWireName(name: String?): HapticSemantic? =
            entries.firstOrNull { it.wireName == name }
    }
}

/**
 * 按各家 ROM 触觉栈行为归类的厂商分组。
 *
 * - [VIVO]（含 iQOO / OriginOS / FuntouchOS）：实测 `performHapticFeedback(KEYBOARD_TAP/VIRTUAL_KEY)`、
 *   `VibrationEffect.Composition` 原语及标准 `Prebaked` 在多款机型会被静默吞掉；
 *   且 Android 13–16 下不带 `VibrationAttributes` 的 `USAGE_UNKNOWN` 会被 OriginOS 报
 *   `ignored_missing_permission`，系统触感关闭时 `USAGE_TOUCH` 报 `ignored_for_settings`，
 *   而显式 `USAGE_MEDIA` + `createOneShot`/`createWaveform` 稳定生效。
 * - [SAMSUNG] / [HUAWEI] / [HONOR]：多款机型上 `performHapticFeedback` 静默无振或各档无区分度，
 *   优先走 `Vibrator` 通道。
 * - [XIAOMI] / [OPPO] / [MEIZU] / [OTHER]：系统触感开启且 HAL 支持预设效果时优先沿用
 *   `View.performHapticFeedback(..., FLAG_IGNORE_VIEW_SETTING)` 保留原厂调校，
 *   遇低端无预设效果机型（`mSupportedEffects=[]`）或系统返回 `false` 时自动回退 `Vibrator`。
 */
enum class HapticVendor(private vararg val tokens: String) {
    VIVO("vivo", "iqoo"),
    XIAOMI("xiaomi", "redmi", "poco"),
    OPPO("oppo", "oneplus", "realme"),
    HUAWEI("huawei"),
    HONOR("honor"),
    SAMSUNG("samsung"),
    MEIZU("meizu"),
    OTHER;

    companion object {
        fun of(manufacturer: String?, brand: String? = null): HapticVendor =
            match(manufacturer) ?: match(brand) ?: OTHER

        private fun match(raw: String?): HapticVendor? {
            val normalized = raw?.trim()?.lowercase().orEmpty()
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
 * 跨机型通用定时脉冲/波形规格：
 * - [timingsMs] 仅含 1 项时对应 `createOneShot(durationMs, amplitude)`；
 * - 含多项时对应 `createWaveform(timingsMs, amplitudes, -1)`（`amplitudes` 为 null 表示 ERM 满幅波形）。
 */
data class HapticPulse(
    val timingsMs: List<Long>,
    val amplitudes: List<Int>?,
)

/** 硬件与系统能力快照（纯数据，便于 JVM 单测完整覆盖所有厂商与 API 组合）。 */
data class HapticCapabilities(
    val sdkInt: Int,
    val vendor: HapticVendor,
    val hasVibrator: Boolean,
    val hasAmplitudeControl: Boolean,
    val systemHapticEnabled: Boolean,
    val viewAttached: Boolean,
    val supportsStandardEffects: Boolean,
    val supportedPredefinedEffects: Set<Int> = emptySet(),
    val supportedPrimitives: Set<Int> = emptySet(),
)

/** 按优先级排好序的可执行触觉动作，逐项尝试直到有一项成功。 */
sealed interface HapticAction {
    data class ViewFeedback(val constant: Int) : HapticAction
    data class Primitives(val steps: List<PrimitiveStep>, val usage: HapticUsage) : HapticAction
    data class Predefined(val effectId: Int, val usage: HapticUsage) : HapticAction
    data class Pulse(val pulse: HapticPulse, val usage: HapticUsage) : HapticAction
}

/**
 * 纯 Kotlin 跨厂商触觉路由规划器（不调用 Android 运行时，供 JVM 单测直接验证）。
 *
 * 常量数值直接对齐 Android SDK 定义，保证在纯 JVM 测试环境下也能准确验证：
 * - `HapticFeedbackConstants`: LONG_PRESS=0, KEYBOARD_TAP=3, CLOCK_TICK=4, CONTEXT_CLICK=6,
 *   CONFIRM=16, REJECT=17, DRAG_START=25, SEGMENT_TICK=26
 * - `VibrationEffect`: EFFECT_CLICK=0, EFFECT_DOUBLE_CLICK=1, EFFECT_TICK=2, EFFECT_HEAVY_CLICK=5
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

    const val EFFECT_CLICK = 0
    const val EFFECT_DOUBLE_CLICK = 1
    const val EFFECT_TICK = 2
    const val EFFECT_HEAVY_CLICK = 5

    const val PRIMITIVE_CLICK = 1
    const val PRIMITIVE_THUD = 2
    const val PRIMITIVE_TICK = 7

    const val API_O = 26
    const val API_Q = 29
    const val API_R = 30
    const val API_S = 31
    const val API_TIRAMISU = 33
    const val API_UPSIDE_DOWN_CAKE = 34

    private val bypassesViewHapticFirst = setOf(
        HapticVendor.VIVO,
        HapticVendor.SAMSUNG,
        HapticVendor.HUAWEI,
        HapticVendor.HONOR,
    )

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
     * vivo / iQOO 兜底 View 常量：OriginOS 实测 `KEYBOARD_TAP (3)` / `VIRTUAL_KEY (1)` 会被吞掉，
     * 仅 `CONTEXT_CLICK (6)` 与 `LONG_PRESS (0)` 可稳定触发。
     */
    fun resolveVivoSafeConstant(semantic: HapticSemantic): Int =
        when (semantic) {
            HapticSemantic.TICK,
            HapticSemantic.PRESS,
            HapticSemantic.SUCCESS -> HFC_CONTEXT_CLICK
            HapticSemantic.OPEN,
            HapticSemantic.GRAB,
            HapticSemantic.ERROR -> HFC_LONG_PRESS
        }

    fun resolveUsage(vendor: HapticVendor, systemHapticEnabled: Boolean): HapticUsage {
        if (vendor == HapticVendor.VIVO) {
            // OriginOS 6/7 实测 USAGE_MEDIA 无论系统触摸反馈是否关闭均稳定出振，
            // 且规避 OriginOS 对 USAGE_UNKNOWN 的 ignored_missing_permission 与 USAGE_TOUCH 拦截。
            return HapticUsage.MEDIA
        }
        return if (systemHapticEnabled) HapticUsage.TOUCH else HapticUsage.MEDIA
    }

    fun resolvePulse(semantic: HapticSemantic, hasAmplitudeControl: Boolean): HapticPulse {
        if (hasAmplitudeControl) {
            // 线性马达（含 vivo/iQOO X 轴线性马达）：短促干脆的 14–34 ms 分级脉冲，避免过长共振成「嗡」。
            return when (semantic) {
                HapticSemantic.TICK -> HapticPulse(listOf(14L), listOf(140))
                HapticSemantic.PRESS -> HapticPulse(listOf(20L), listOf(200))
                HapticSemantic.OPEN -> HapticPulse(listOf(28L), listOf(230))
                HapticSemantic.GRAB -> HapticPulse(listOf(34L), listOf(255))
                HapticSemantic.SUCCESS -> HapticPulse(listOf(22L), listOf(220))
                HapticSemantic.ERROR -> HapticPulse(listOf(22L, 48L, 28L), listOf(220, 0, 255))
            }
        }
        // 转子马达 / 无振幅控制马达：至少 ~28 ms 才能起转，按时长拉开 6 档层次。
        return when (semantic) {
            HapticSemantic.TICK -> HapticPulse(listOf(28L), null)
            HapticSemantic.PRESS -> HapticPulse(listOf(40L), null)
            HapticSemantic.OPEN -> HapticPulse(listOf(55L), null)
            HapticSemantic.GRAB -> HapticPulse(listOf(70L), null)
            HapticSemantic.SUCCESS -> HapticPulse(listOf(48L), null)
            HapticSemantic.ERROR -> HapticPulse(listOf(0L, 35L, 55L, 45L), null)
        }
    }

    fun resolvePredefinedEffect(semantic: HapticSemantic): Int =
        when (semantic) {
            HapticSemantic.TICK -> EFFECT_TICK
            HapticSemantic.PRESS -> EFFECT_CLICK
            HapticSemantic.OPEN -> EFFECT_CLICK
            HapticSemantic.GRAB -> EFFECT_HEAVY_CLICK
            HapticSemantic.SUCCESS -> EFFECT_CLICK
            HapticSemantic.ERROR -> EFFECT_DOUBLE_CLICK
        }

    fun resolvePrimitives(
        semantic: HapticSemantic,
        sdkInt: Int,
        supportedPrimitives: Set<Int>,
    ): List<PrimitiveStep>? {
        if (sdkInt < API_R) return null
        val steps = when (semantic) {
            HapticSemantic.TICK -> listOf(PrimitiveStep(PRIMITIVE_TICK, 0.55f))
            HapticSemantic.PRESS -> listOf(PrimitiveStep(PRIMITIVE_CLICK, 0.78f))
            HapticSemantic.OPEN -> listOf(PrimitiveStep(PRIMITIVE_CLICK, 1.0f))
            HapticSemantic.GRAB -> {
                if (sdkInt >= API_S && PRIMITIVE_THUD in supportedPrimitives) {
                    listOf(PrimitiveStep(PRIMITIVE_THUD, 1.0f))
                } else {
                    listOf(PrimitiveStep(PRIMITIVE_CLICK, 1.0f))
                }
            }
            HapticSemantic.SUCCESS -> listOf(PrimitiveStep(PRIMITIVE_CLICK, 0.85f))
            HapticSemantic.ERROR -> listOf(
                PrimitiveStep(PRIMITIVE_CLICK, 0.85f),
                PrimitiveStep(PRIMITIVE_CLICK, 1.0f, delayMs = 45),
            )
        }
        return if (steps.all { it.primitiveId in supportedPrimitives }) steps else null
    }

    /**
     * 为当前设备与语义生成按优先级排序的触觉执行计划。
     *
     * 无振动马达时返回空列表；否则保证包含 `Pulse` 作为跨机型物理兜底，
     * 确保任意带马达的 Android 手机都能稳定出振。
     */
    fun plan(
        semantic: HapticSemantic,
        capabilities: HapticCapabilities,
    ): List<HapticAction> {
        if (!capabilities.hasVibrator) {
            return emptyList()
        }

        val actions = mutableListOf<HapticAction>()
        val preferViewFirst = capabilities.vendor !in bypassesViewHapticFirst &&
            capabilities.systemHapticEnabled &&
            capabilities.viewAttached &&
            capabilities.supportsStandardEffects

        if (preferViewFirst) {
            actions += HapticAction.ViewFeedback(
                resolveStandardConstant(semantic, capabilities.sdkInt),
            )
        }

        val usage = resolveUsage(capabilities.vendor, capabilities.systemHapticEnabled)

        // 原语通道：vivo 跳过（OriginOS 部分机型原语组合静默无振）。
        if (capabilities.vendor != HapticVendor.VIVO) {
            val primitiveSteps = resolvePrimitives(
                semantic = semantic,
                sdkInt = capabilities.sdkInt,
                supportedPrimitives = capabilities.supportedPrimitives,
            )
            if (primitiveSteps != null) {
                actions += HapticAction.Primitives(primitiveSteps, usage)
            }
        }

        // 系统预置通道：仅在确认 VIBRATION_EFFECT_SUPPORT_YES 且非 vivo/三星时使用。
        if (capabilities.sdkInt >= API_R &&
            capabilities.vendor != HapticVendor.VIVO &&
            capabilities.vendor != HapticVendor.SAMSUNG
        ) {
            val effectId = resolvePredefinedEffect(semantic)
            if (effectId in capabilities.supportedPredefinedEffects) {
                actions += HapticAction.Predefined(effectId, usage)
            }
        }

        // 通用定时脉冲 / 波形：全机型物理保证，也是 vivo / 低端机主通道。
        actions += HapticAction.Pulse(
            pulse = resolvePulse(semantic, capabilities.hasAmplitudeControl),
            usage = usage,
        )

        // 最终防线：若 Vibrator 通道因异常/受限失败且尚未尝试 View 反馈，补一次安全常量 View 反馈。
        if (!preferViewFirst && capabilities.viewAttached) {
            val fallbackConstant = if (capabilities.vendor == HapticVendor.VIVO) {
                resolveVivoSafeConstant(semantic)
            } else {
                resolveStandardConstant(semantic, capabilities.sdkInt)
            }
            actions += HapticAction.ViewFeedback(fallbackConstant)
        }

        return actions
    }
}

/** 底层触觉执行器接口，用于隔离 Android 平台调用与 JVM 单测。 */
interface HapticExecutor {
    fun performViewFeedback(constant: Int): Boolean
    fun vibratePrimitives(steps: List<PrimitiveStep>, usage: HapticUsage): Boolean
    fun vibratePredefined(effectId: Int, usage: HapticUsage): Boolean
    fun vibratePulse(pulse: HapticPulse, usage: HapticUsage): Boolean
}

/** 按 [NativeHapticsPlanner] 计划依次派发，任一通道成功即停。 */
object NativeHapticsDispatcher {
    fun dispatch(
        semantic: HapticSemantic,
        capabilities: HapticCapabilities,
        executor: HapticExecutor,
    ): Boolean {
        if (!capabilities.hasVibrator) {
            // 无马达设备（如平板）静默成功，不再触发 Dart 侧无意义兜底。
            return true
        }
        val plan = NativeHapticsPlanner.plan(semantic, capabilities)
        for (action in plan) {
            val played = when (action) {
                is HapticAction.ViewFeedback -> executor.performViewFeedback(action.constant)
                is HapticAction.Primitives -> executor.vibratePrimitives(action.steps, action.usage)
                is HapticAction.Predefined -> executor.vibratePredefined(action.effectId, action.usage)
                is HapticAction.Pulse -> executor.vibratePulse(action.pulse, action.usage)
            }
            if (played) return true
        }
        return false
    }
}

/**
 * Android 原生触觉引擎：采集本机厂商/硬件能力并执行 [NativeHapticsDispatcher] 计划。
 */
class AndroidNativeHaptics(private val context: Context) {

    private val vendor: HapticVendor = HapticVendor.of(Build.MANUFACTURER, Build.BRAND)

    private val vibrator: Vibrator? by lazy { resolveVibrator(context) }

    private val hasVibrator: Boolean by lazy {
        runCatching { vibrator?.hasVibrator() == true }.getOrDefault(false)
    }

    private val hasAmplitudeControl: Boolean by lazy {
        if (!hasVibrator || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            false
        } else {
            runCatching { vibrator?.hasAmplitudeControl() == true }.getOrDefault(false)
        }
    }

    private val supportedPredefinedEffects: Set<Int> by lazy {
        querySupportedPredefinedEffects()
    }

    private val supportedPrimitives: Set<Int> by lazy {
        querySupportedPrimitives()
    }

    private val supportsStandardEffects: Boolean by lazy {
        if (!hasVibrator) {
            false
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            NativeHapticsPlanner.EFFECT_CLICK in supportedPredefinedEffects ||
                NativeHapticsPlanner.EFFECT_TICK in supportedPredefinedEffects
        } else {
            hasAmplitudeControl
        }
    }

    fun play(type: String?, decorView: View?): Boolean {
        val semantic = HapticSemantic.fromWireName(type) ?: return false
        val capabilities = HapticCapabilities(
            sdkInt = Build.VERSION.SDK_INT,
            vendor = vendor,
            hasVibrator = hasVibrator,
            hasAmplitudeControl = hasAmplitudeControl,
            systemHapticEnabled = readSystemHapticEnabled(),
            viewAttached = decorView != null && decorView.isAttachedToWindow,
            supportsStandardEffects = supportsStandardEffects,
            supportedPredefinedEffects = supportedPredefinedEffects,
            supportedPrimitives = supportedPrimitives,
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

            override fun vibratePredefined(effectId: Int, usage: HapticUsage): Boolean {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
                val v = vibrator ?: return false
                return runCatching {
                    vibrateEffect(v, VibrationEffect.createPredefined(effectId), usage)
                    true
                }.getOrDefault(false)
            }

            override fun vibratePulse(pulse: HapticPulse, usage: HapticUsage): Boolean {
                val v = vibrator ?: return false
                return runCatching {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val effect = buildPulseEffect(pulse)
                        vibrateEffect(v, effect, usage)
                    } else {
                        vibrateLegacy(v, pulse)
                    }
                    true
                }.getOrDefault(false)
            }
        }
        return NativeHapticsDispatcher.dispatch(semantic, capabilities, executor)
    }

    private fun readSystemHapticEnabled(): Boolean =
        runCatching {
            @Suppress("DEPRECATION")
            Settings.System.getInt(
                context.contentResolver,
                Settings.System.HAPTIC_FEEDBACK_ENABLED,
                1,
            ) != 0
        }.getOrDefault(true)

    @SuppressLint("NewApi")
    private fun querySupportedPredefinedEffects(): Set<Int> {
        if (!hasVibrator || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return emptySet()
        }
        val v = vibrator ?: return emptySet()
        val candidates = intArrayOf(
            VibrationEffect.EFFECT_CLICK,
            VibrationEffect.EFFECT_DOUBLE_CLICK,
            VibrationEffect.EFFECT_TICK,
            VibrationEffect.EFFECT_HEAVY_CLICK,
        )
        return runCatching {
            val statuses = v.areEffectsSupported(*candidates)
            buildSet {
                for (i in candidates.indices) {
                    if (i < statuses.size && statuses[i] == Vibrator.VIBRATION_EFFECT_SUPPORT_YES) {
                        add(candidates[i])
                    }
                }
            }
        }.getOrDefault(emptySet())
    }

    @SuppressLint("NewApi")
    private fun querySupportedPrimitives(): Set<Int> {
        if (!hasVibrator || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return emptySet()
        }
        val v = vibrator ?: return emptySet()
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

    @SuppressLint("NewApi")
    private fun buildPulseEffect(pulse: HapticPulse): VibrationEffect {
        val timings = pulse.timingsMs.toLongArray()
        val amps = pulse.amplitudes?.toIntArray()
        return if (timings.size == 1) {
            val amplitude = amps?.firstOrNull() ?: VibrationEffect.DEFAULT_AMPLITUDE
            VibrationEffect.createOneShot(timings[0], amplitude)
        } else if (amps != null && amps.size == timings.size) {
            VibrationEffect.createWaveform(timings, amps, -1)
        } else {
            VibrationEffect.createWaveform(timings, -1)
        }
    }

    @SuppressLint("NewApi")
    private fun vibrateEffect(v: Vibrator, effect: VibrationEffect, usage: HapticUsage) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val attrUsage = when (usage) {
                HapticUsage.TOUCH -> VibrationAttributes.USAGE_TOUCH
                HapticUsage.MEDIA -> VibrationAttributes.USAGE_MEDIA
            }
            v.vibrate(effect, VibrationAttributes.createForUsage(attrUsage))
        } else {
            val audioUsage = when (usage) {
                HapticUsage.TOUCH -> AudioAttributes.USAGE_ASSISTANCE_SONIFICATION
                HapticUsage.MEDIA -> AudioAttributes.USAGE_MEDIA
            }
            val attrs = AudioAttributes.Builder()
                .setUsage(audioUsage)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            @Suppress("DEPRECATION")
            v.vibrate(effect, attrs)
        }
    }

    @Suppress("DEPRECATION")
    private fun vibrateLegacy(v: Vibrator, pulse: HapticPulse) {
        val timings = pulse.timingsMs.toLongArray()
        if (timings.size == 1) {
            v.vibrate(timings[0])
        } else {
            v.vibrate(timings, -1)
        }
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
