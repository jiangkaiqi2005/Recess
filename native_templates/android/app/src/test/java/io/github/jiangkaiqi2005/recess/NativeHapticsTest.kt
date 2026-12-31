package io.github.jiangkaiqi2005.recess

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/**
 * [NativeHapticsPlanner] 与 [NativeHapticsDispatcher] 的跨厂商 JVM 单测。
 *
 * 覆盖 vivo / iQOO（OriginOS）、小米（HyperOS）、OPPO / 一加（ColorOS / HIDL HAL）、
 * 华为 / 荣耀、三星（旗舰 & 低端 ERM）、低端无预设效果机型、无马达平板、异常空服务 ROM
 * 以及非英文系统区域（土耳其语 `tr-TR`）下的厂商识别与动作派发策略。
 */
class NativeHapticsTest {

    @Test
    fun vendorDetectionCoversAllMajorOemsAndTurkishLocale() {
        assertEquals(HapticVendor.VIVO, HapticVendor.of("vivo", "vivo"))
        assertEquals(HapticVendor.VIVO, HapticVendor.of("VIVO", "iQOO"))
        assertEquals(HapticVendor.VIVO, HapticVendor.of("unknown", "iQOO"))
        assertEquals(HapticVendor.XIAOMI, HapticVendor.of("Xiaomi", "Redmi"))
        assertEquals(HapticVendor.XIAOMI, HapticVendor.of("Xiaomi", "POCO"))
        assertEquals(HapticVendor.OPPO, HapticVendor.of("OnePlus", "OnePlus"))
        assertEquals(HapticVendor.OPPO, HapticVendor.of("realme", "realme"))
        assertEquals(HapticVendor.HUAWEI, HapticVendor.of("HUAWEI", "HUAWEI"))
        assertEquals(HapticVendor.HONOR, HapticVendor.of("HONOR", "HONOR"))
        assertEquals(HapticVendor.SAMSUNG, HapticVendor.of("samsung", "samsung"))
        assertEquals(HapticVendor.MEIZU, HapticVendor.of("Meizu", "meizu"))
        assertEquals(HapticVendor.OTHER, HapticVendor.of("Google", "google"))
        assertEquals(HapticVendor.OTHER, HapticVendor.of(null, null))

        // 回归：土耳其语区域下 "VIVO"/"Xiaomi" 含字母 I，必须使用 Locale.ROOT 避免匹配失效。
        val previous = Locale.getDefault()
        try {
            Locale.setDefault(Locale.forLanguageTag("tr-TR"))
            assertEquals(HapticVendor.VIVO, HapticVendor.of("VIVO", "IQOO"))
            assertEquals(HapticVendor.XIAOMI, HapticVendor.of("XIAOMI", "REDMI"))
            assertEquals(HapticVendor.MEIZU, HapticVendor.of("MEIZU", null))
        } finally {
            Locale.setDefault(previous)
        }
    }

    @Test
    fun semanticWireNameMappingIsCompleteAndSafe() {
        assertEquals(HapticSemantic.TICK, HapticSemantic.fromWireName("tick"))
        assertEquals(HapticSemantic.PRESS, HapticSemantic.fromWireName("press"))
        assertEquals(HapticSemantic.OPEN, HapticSemantic.fromWireName("open"))
        assertEquals(HapticSemantic.GRAB, HapticSemantic.fromWireName("grab"))
        assertEquals(HapticSemantic.SUCCESS, HapticSemantic.fromWireName("success"))
        assertEquals(HapticSemantic.ERROR, HapticSemantic.fromWireName("error"))
        assertNull(HapticSemantic.fromWireName("unknown"))
        assertNull(HapticSemantic.fromWireName(null))
    }

    @Test
    fun vivoOriginOsBypassesSilentViewAndPrimitivesAndUsesMediaPulse() {
        val caps = HapticCapabilities(
            sdkInt = 35,
            vendor = HapticVendor.VIVO,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = false,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPrimitives = setOf(
                NativeHapticsPlanner.PRIMITIVE_CLICK,
                NativeHapticsPlanner.PRIMITIVE_TICK,
                NativeHapticsPlanner.PRIMITIVE_THUD,
            ),
        )

        val tickPlan = NativeHapticsPlanner.plan(HapticSemantic.TICK, caps)
        assertTrue(tickPlan.first() is HapticAction.Pulse)
        val firstPulse = tickPlan.first() as HapticAction.Pulse
        assertEquals(HapticUsage.MEDIA, firstPulse.usage)
        assertEquals(HapticPulse.OneShot(14L, 140), firstPulse.pulse)
        // OriginOS 不走不可靠的 Composition 原语。
        assertFalse(tickPlan.any { it is HapticAction.Primitives })
        // 末级 ViewFeedback 兜底改用 CONTEXT_CLICK，避开被吞的 KEYBOARD_TAP。
        val viewFallback = tickPlan.last() as HapticAction.ViewFeedback
        assertEquals(NativeHapticsPlanner.HFC_CONTEXT_CLICK, viewFallback.constant)

        // OPEN/GRAB/ERROR 兜底改用 LONG_PRESS。
        val grabPlan = NativeHapticsPlanner.plan(HapticSemantic.GRAB, caps)
        assertEquals(
            NativeHapticsPlanner.HFC_LONG_PRESS,
            (grabPlan.last() as HapticAction.ViewFeedback).constant,
        )

        // 即使系统触摸反馈开启，vivo 仍使用 USAGE_MEDIA 规避 OriginOS 6 拦截。
        val enabledCaps = caps.copy(systemHapticEnabled = true)
        val pressPlan = NativeHapticsPlanner.plan(HapticSemantic.PRESS, enabledCaps)
        assertEquals(HapticUsage.MEDIA, (pressPlan.first() as HapticAction.Pulse).usage)
    }

    @Test
    fun vivoBudgetErmUsesLongerDurationPulsesWithoutAmplitudeControl() {
        val caps = HapticCapabilities(
            sdkInt = 31,
            vendor = HapticVendor.VIVO,
            hasVibrator = true,
            hasAmplitudeControl = false,
            systemHapticEnabled = false,
            viewAttached = true,
            supportsStandardEffects = false,
        )

        val tickPulse = (NativeHapticsPlanner.plan(HapticSemantic.TICK, caps).first() as HapticAction.Pulse).pulse
        assertEquals(HapticPulse.OneShot(28L, HapticPulse.DEFAULT_AMPLITUDE), tickPulse)

        val errorPulse = (NativeHapticsPlanner.plan(HapticSemantic.ERROR, caps).first() as HapticAction.Pulse).pulse
        assertEquals(
            HapticPulse.PatternWaveform(listOf(0L, 55L, 50L, 55L, 50L, 65L)),
            errorPulse,
        )
    }

    @Test
    fun xiaomiAndOnePlusHidlPreserveNativePerformHapticFeedbackAndFallbackOnFailure() {
        // 模拟小米 14 / 一加 8（HIDL HAL：supportsStandardEffects = true，即使无原语支持也保留原生 View 通道）。
        val onePlusCaps = HapticCapabilities(
            sdkInt = 33,
            vendor = HapticVendor.OPPO,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPrimitives = emptySet(),
        )
        val onePlusPlan = NativeHapticsPlanner.plan(HapticSemantic.TICK, onePlusCaps)
        assertEquals(
            HapticAction.ViewFeedback(NativeHapticsPlanner.HFC_CLOCK_TICK),
            onePlusPlan.first(),
        )

        val xiaomiCaps = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.XIAOMI,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPrimitives = setOf(
                NativeHapticsPlanner.PRIMITIVE_CLICK,
                NativeHapticsPlanner.PRIMITIVE_TICK,
                NativeHapticsPlanner.PRIMITIVE_THUD,
            ),
        )

        val expectedConstants = mapOf(
            HapticSemantic.TICK to NativeHapticsPlanner.HFC_SEGMENT_TICK,
            HapticSemantic.PRESS to NativeHapticsPlanner.HFC_KEYBOARD_TAP,
            HapticSemantic.OPEN to NativeHapticsPlanner.HFC_LONG_PRESS,
            HapticSemantic.GRAB to NativeHapticsPlanner.HFC_DRAG_START,
            HapticSemantic.SUCCESS to NativeHapticsPlanner.HFC_CONFIRM,
            HapticSemantic.ERROR to NativeHapticsPlanner.HFC_REJECT,
        )
        for ((semantic, expectedConst) in expectedConstants) {
            val plan = NativeHapticsPlanner.plan(semantic, xiaomiCaps)
            assertEquals(HapticAction.ViewFeedback(expectedConst), plan.first())
            assertTrue(plan.any { it is HapticAction.Pulse })
        }

        // 当 View.performHapticFeedback 返回 false 时，Dispatcher 必须自动降级而非静默返回成功。
        val recorded = mutableListOf<String>()
        val ok = NativeHapticsDispatcher.dispatch(
            HapticSemantic.PRESS,
            xiaomiCaps,
            RecordingExecutor(
                viewResult = false,
                primitivesResult = true,
                pulseResult = true,
                log = recorded,
            ),
        )
        assertTrue(ok)
        assertEquals(listOf("view:3", "primitives:TOUCH"), recorded)
    }

    @Test
    fun samsungFlagshipUsesPrimitivesWithMediaUsageWhenSystemTouchOff() {
        val flagship = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.SAMSUNG,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = false,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPrimitives = setOf(
                NativeHapticsPlanner.PRIMITIVE_CLICK,
                NativeHapticsPlanner.PRIMITIVE_TICK,
                NativeHapticsPlanner.PRIMITIVE_THUD,
            ),
        )

        val plan = NativeHapticsPlanner.plan(HapticSemantic.GRAB, flagship)
        assertTrue(plan.first() is HapticAction.Primitives)
        val prim = plan.first() as HapticAction.Primitives
        assertEquals(HapticUsage.MEDIA, prim.usage)
        assertEquals(NativeHapticsPlanner.PRIMITIVE_THUD, prim.steps.single().primitiveId)
    }

    @Test
    fun huaweiAndHonorWithoutPrimitivesDifferentiateAllSixSemanticsViaPulse() {
        val honorCaps = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.HONOR,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPrimitives = emptySet(),
        )

        val firstPulses = HapticSemantic.entries.map { semantic ->
            val action = NativeHapticsPlanner.plan(semantic, honorCaps).first()
            assertTrue("Expected Pulse for $semantic", action is HapticAction.Pulse)
            val pulseAction = action as HapticAction.Pulse
            assertEquals(HapticUsage.TOUCH, pulseAction.usage)
            pulseAction.pulse
        }
        // 六个语义必须各自拥有独立的脉冲/波形，不得坍缩为同一效果（如全部变成 EFFECT_CLICK）。
        assertEquals(HapticSemantic.entries.size, firstPulses.toSet().size)
    }

    @Test
    fun budgetDeviceWithUnsupportedStandardEffectsSkipsViewFeedback() {
        val budgetOppo = HapticCapabilities(
            sdkInt = 30,
            vendor = HapticVendor.OPPO,
            hasVibrator = true,
            hasAmplitudeControl = false,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = false,
            supportedPrimitives = emptySet(),
        )

        val plan = NativeHapticsPlanner.plan(HapticSemantic.PRESS, budgetOppo)
        assertTrue(plan.first() is HapticAction.Pulse)
        val pulse = plan.first() as HapticAction.Pulse
        assertEquals(HapticPulse.OneShot(36L, HapticPulse.DEFAULT_AMPLITUDE), pulse.pulse)
    }

    @Test
    fun api30PrimitivesDoNotRequireApi31Thud() {
        val steps = NativeHapticsPlanner.resolvePrimitives(
            semantic = HapticSemantic.GRAB,
            supportedPrimitives = setOf(NativeHapticsPlanner.PRIMITIVE_CLICK),
            sdkInt = 30,
        )
        assertNotNull(steps)
        assertEquals(NativeHapticsPlanner.PRIMITIVE_CLICK, steps!!.single().primitiveId)
    }

    @Test
    fun motorlessTabletSkipsSilentlyWhileNullServiceRomStillFallsBackToView() {
        // 明确无马达（vibrator.hasVibrator() == false）：返回空列表静默跳过。
        val tablet = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.OTHER,
            hasVibrator = false,
            hasAmplitudeControl = false,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = false,
            vibratorAvailable = false,
        )
        assertTrue(NativeHapticsPlanner.plan(HapticSemantic.PRESS, tablet).isEmpty())

        // 少数魔改 ROM 无法获取 Vibrator 服务（hasVibrator = true, vibratorAvailable = false）：
        // 仍通过安全 ViewFeedback 兜底，不直接放弃震动。
        val exoticVivo = HapticCapabilities(
            sdkInt = 35,
            vendor = HapticVendor.VIVO,
            hasVibrator = true,
            hasAmplitudeControl = false,
            systemHapticEnabled = false,
            viewAttached = true,
            supportsStandardEffects = false,
            vibratorAvailable = false,
        )
        val exoticPlan = NativeHapticsPlanner.plan(HapticSemantic.PRESS, exoticVivo)
        assertEquals(
            listOf(HapticAction.ViewFeedback(NativeHapticsPlanner.HFC_CONTEXT_CLICK)),
            exoticPlan,
        )

        // 当全部执行器都失败时，dispatch 返回 false 交由 Dart 兜底。
        val failingCaps = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.VIVO,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = false,
            viewAttached = true,
            supportsStandardEffects = true,
        )
        val log = mutableListOf<String>()
        val result = NativeHapticsDispatcher.dispatch(
            HapticSemantic.TICK,
            failingCaps,
            RecordingExecutor(
                viewResult = false,
                primitivesResult = false,
                pulseResult = false,
                log = log,
            ),
        )
        assertFalse(result)
        assertEquals(listOf("pulse:MEDIA", "view:6"), log)
    }

    private class RecordingExecutor(
        private val viewResult: Boolean,
        private val primitivesResult: Boolean,
        private val pulseResult: Boolean,
        private val log: MutableList<String>,
    ) : HapticExecutor {
        override fun performViewFeedback(constant: Int): Boolean {
            log += "view:$constant"
            return viewResult
        }

        override fun vibratePrimitives(steps: List<PrimitiveStep>, usage: HapticUsage): Boolean {
            log += "primitives:$usage"
            return primitivesResult
        }

        override fun vibratePulse(pulse: HapticPulse, usage: HapticUsage): Boolean {
            log += "pulse:$usage"
            return pulseResult
        }
    }
}
