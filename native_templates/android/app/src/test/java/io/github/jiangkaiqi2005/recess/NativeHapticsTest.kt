package io.github.jiangkaiqi2005.recess

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [NativeHapticsPlanner] 与 [NativeHapticsDispatcher] 的跨厂商 JVM 单测。
 *
 * 覆盖 vivo / iQOO（OriginOS）、小米（HyperOS）、OPPO / 一加（ColorOS）、华为 / 荣耀、
 * 三星（旗舰与低端 ERM）、魅族与无马达平板的路由与回退行为。
 */
class NativeHapticsTest {

    private class RecordingExecutor(
        private val viewResult: Boolean = true,
        private val primitiveResult: Boolean = true,
        private val predefinedResult: Boolean = true,
        private val pulseResult: Boolean = true,
    ) : HapticExecutor {
        val calls = mutableListOf<HapticAction>()

        override fun performViewFeedback(constant: Int): Boolean {
            calls += HapticAction.ViewFeedback(constant)
            return viewResult
        }

        override fun vibratePrimitives(steps: List<PrimitiveStep>, usage: HapticUsage): Boolean {
            calls += HapticAction.Primitives(steps, usage)
            return primitiveResult
        }

        override fun vibratePredefined(effectId: Int, usage: HapticUsage): Boolean {
            calls += HapticAction.Predefined(effectId, usage)
            return predefinedResult
        }

        override fun vibratePulse(pulse: HapticPulse, usage: HapticUsage): Boolean {
            calls += HapticAction.Pulse(pulse, usage)
            return pulseResult
        }
    }

    @Test
    fun `厂商识别覆盖主流品牌及子品牌`() {
        assertEquals(HapticVendor.VIVO, HapticVendor.of("vivo"))
        assertEquals(HapticVendor.VIVO, HapticVendor.of("VIVO", "iQOO"))
        assertEquals(HapticVendor.VIVO, HapticVendor.of("unknown", "iqoo"))
        assertEquals(HapticVendor.XIAOMI, HapticVendor.of("Xiaomi"))
        assertEquals(HapticVendor.XIAOMI, HapticVendor.of("unknown", "Redmi"))
        assertEquals(HapticVendor.XIAOMI, HapticVendor.of("POCO"))
        assertEquals(HapticVendor.OPPO, HapticVendor.of("OnePlus"))
        assertEquals(HapticVendor.OPPO, HapticVendor.of("OPPO"))
        assertEquals(HapticVendor.OPPO, HapticVendor.of("realme"))
        assertEquals(HapticVendor.HUAWEI, HapticVendor.of("HUAWEI"))
        assertEquals(HapticVendor.HONOR, HapticVendor.of("HONOR"))
        assertEquals(HapticVendor.SAMSUNG, HapticVendor.of("samsung"))
        assertEquals(HapticVendor.MEIZU, HapticVendor.of("Meizu"))
        assertEquals(HapticVendor.OTHER, HapticVendor.of("Google"))
    }

    @Test
    fun `vivo 和 iQOO 线性马达跳过不可靠系统常量与原语预置，直走显式 MEDIA 短脉冲并在异常时回退安全常量`() {
        val vivoCaps = HapticCapabilities(
            sdkInt = 36,
            vendor = HapticVendor.VIVO,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = false,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPredefinedEffects = setOf(
                NativeHapticsPlanner.EFFECT_CLICK,
                NativeHapticsPlanner.EFFECT_TICK,
            ),
            supportedPrimitives = setOf(
                NativeHapticsPlanner.PRIMITIVE_CLICK,
                NativeHapticsPlanner.PRIMITIVE_TICK,
                NativeHapticsPlanner.PRIMITIVE_THUD,
            ),
        )

        val pressPlan = NativeHapticsPlanner.plan(HapticSemantic.PRESS, vivoCaps)
        assertEquals(2, pressPlan.size)
        val first = pressPlan[0] as HapticAction.Pulse
        assertEquals(HapticUsage.MEDIA, first.usage)
        assertEquals(listOf(20L), first.pulse.timingsMs)
        assertEquals(listOf(200), first.pulse.amplitudes)
        // vivo View 兜底必须走 OriginOS 实测可用的 CONTEXT_CLICK，绝不走被吞掉的 KEYBOARD_TAP。
        assertEquals(
            HapticAction.ViewFeedback(NativeHapticsPlanner.HFC_CONTEXT_CLICK),
            pressPlan[1],
        )

        // 即使系统触摸反馈开启，vivo 仍走 USAGE_MEDIA 避免 OriginOS 触感通道白名单/强度拦截。
        val vivoSysOn = vivoCaps.copy(systemHapticEnabled = true)
        val tickPlan = NativeHapticsPlanner.plan(HapticSemantic.TICK, vivoSysOn)
        assertTrue(tickPlan.none { it is HapticAction.Primitives || it is HapticAction.Predefined })
        val tickPulse = tickPlan.first() as HapticAction.Pulse
        assertEquals(HapticUsage.MEDIA, tickPulse.usage)
        assertEquals(listOf(14L), tickPulse.pulse.timingsMs)

        // 6 档线性马达时长与振幅呈清晰层次，error 为双脉冲。
        val openPulse = (NativeHapticsPlanner.plan(HapticSemantic.OPEN, vivoCaps).first() as HapticAction.Pulse).pulse
        val grabPulse = (NativeHapticsPlanner.plan(HapticSemantic.GRAB, vivoCaps).first() as HapticAction.Pulse).pulse
        val errorPulse = (NativeHapticsPlanner.plan(HapticSemantic.ERROR, vivoCaps).first() as HapticAction.Pulse).pulse
        assertTrue(tickPulse.pulse.timingsMs.first() < first.pulse.timingsMs.first())
        assertTrue(first.pulse.timingsMs.first() < openPulse.timingsMs.first())
        assertTrue(openPulse.timingsMs.first() < grabPulse.timingsMs.first())
        assertEquals(3, errorPulse.timingsMs.size)
        assertEquals(3, errorPulse.amplitudes?.size)

        // Vibrator 失败时自动回退到 vivo 安全 View 常量（open -> LONG_PRESS）。
        val fallbackExec = RecordingExecutor(pulseResult = false, viewResult = true)
        assertTrue(NativeHapticsDispatcher.dispatch(HapticSemantic.OPEN, vivoCaps, fallbackExec))
        assertEquals(
            listOf(
                HapticAction.Pulse(openPulse, HapticUsage.MEDIA),
                HapticAction.ViewFeedback(NativeHapticsPlanner.HFC_LONG_PRESS),
            ),
            fallbackExec.calls,
        )
    }

    @Test
    fun `vivo 低端转子马达使用足够起转的 ERM 时长且不传自定义振幅`() {
        val budgetVivo = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.VIVO,
            hasVibrator = true,
            hasAmplitudeControl = false,
            systemHapticEnabled = false,
            viewAttached = true,
            supportsStandardEffects = false,
        )

        val tick = (NativeHapticsPlanner.plan(HapticSemantic.TICK, budgetVivo).first() as HapticAction.Pulse).pulse
        val grab = (NativeHapticsPlanner.plan(HapticSemantic.GRAB, budgetVivo).first() as HapticAction.Pulse).pulse
        assertNull(tick.amplitudes)
        assertTrue(tick.timingsMs.first() >= 25L)
        assertTrue(grab.timingsMs.first() > tick.timingsMs.first())
    }

    @Test
    fun `小米 HyperOS 旗舰在系统触感开启时原样保留 View 原生 6 语义常量，返回 false 时自动降级 Vibrator`() {
        val xiaomi14 = HapticCapabilities(
            sdkInt = 37,
            vendor = HapticVendor.XIAOMI,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPredefinedEffects = setOf(
                NativeHapticsPlanner.EFFECT_TICK,
                NativeHapticsPlanner.EFFECT_CLICK,
                NativeHapticsPlanner.EFFECT_HEAVY_CLICK,
                NativeHapticsPlanner.EFFECT_DOUBLE_CLICK,
            ),
            supportedPrimitives = emptySet(),
        )

        val expectedConstants = mapOf(
            HapticSemantic.TICK to NativeHapticsPlanner.HFC_SEGMENT_TICK,
            HapticSemantic.PRESS to NativeHapticsPlanner.HFC_KEYBOARD_TAP,
            HapticSemantic.OPEN to NativeHapticsPlanner.HFC_LONG_PRESS,
            HapticSemantic.GRAB to NativeHapticsPlanner.HFC_DRAG_START,
            HapticSemantic.SUCCESS to NativeHapticsPlanner.HFC_CONFIRM,
            HapticSemantic.ERROR to NativeHapticsPlanner.HFC_REJECT,
        )
        for ((semantic, expectedConstant) in expectedConstants) {
            val exec = RecordingExecutor(viewResult = true)
            assertTrue(NativeHapticsDispatcher.dispatch(semantic, xiaomi14, exec))
            assertEquals(listOf(HapticAction.ViewFeedback(expectedConstant)), exec.calls)
        }

        // 若 View.performHapticFeedback 返回 false，自动落到 Predefined(USAGE_TOUCH) 而非静默失败。
        val fallbackExec = RecordingExecutor(viewResult = false, predefinedResult = true)
        assertTrue(NativeHapticsDispatcher.dispatch(HapticSemantic.PRESS, xiaomi14, fallbackExec))
        assertEquals(
            listOf(
                HapticAction.ViewFeedback(NativeHapticsPlanner.HFC_KEYBOARD_TAP),
                HapticAction.Predefined(NativeHapticsPlanner.EFFECT_CLICK, HapticUsage.TOUCH),
            ),
            fallbackExec.calls,
        )
    }

    @Test
    fun `三星旗舰走原语通道，低端 ERM 机与无预设效果 OPPO 机跳过空实现 View 通道直走脉冲`() {
        val samsungFlagship = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.SAMSUNG,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPredefinedEffects = setOf(NativeHapticsPlanner.EFFECT_CLICK),
            supportedPrimitives = setOf(
                NativeHapticsPlanner.PRIMITIVE_CLICK,
                NativeHapticsPlanner.PRIMITIVE_TICK,
                NativeHapticsPlanner.PRIMITIVE_THUD,
            ),
        )
        val flagshipExec = RecordingExecutor()
        assertTrue(NativeHapticsDispatcher.dispatch(HapticSemantic.GRAB, samsungFlagship, flagshipExec))
        val firstFlagship = flagshipExec.calls.first() as HapticAction.Primitives
        assertEquals(NativeHapticsPlanner.PRIMITIVE_THUD, firstFlagship.steps.single().primitiveId)
        assertEquals(HapticUsage.TOUCH, firstFlagship.usage)

        val budgetSamsung = HapticCapabilities(
            sdkInt = 33,
            vendor = HapticVendor.SAMSUNG,
            hasVibrator = true,
            hasAmplitudeControl = false,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = false,
        )
        val budgetExec = RecordingExecutor()
        assertTrue(NativeHapticsDispatcher.dispatch(HapticSemantic.PRESS, budgetSamsung, budgetExec))
        val budgetCall = budgetExec.calls.first() as HapticAction.Pulse
        assertEquals(listOf(40L), budgetCall.pulse.timingsMs)
        assertNull(budgetCall.pulse.amplitudes)

        // 低端 OPPO（mSupportedEffects=[]）：supportsStandardEffects=false -> 跳过无效 View 通道直接走脉冲。
        val budgetOppo = budgetSamsung.copy(vendor = HapticVendor.OPPO)
        val oppoPlan = NativeHapticsPlanner.plan(HapticSemantic.TICK, budgetOppo)
        assertTrue(oppoPlan.first() is HapticAction.Pulse)
    }

    @Test
    fun `华为与荣耀跳过系统按键常量，按原语-预置-脉冲顺序稳定触发`() {
        val honorCaps = HapticCapabilities(
            sdkInt = 35,
            vendor = HapticVendor.HONOR,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = true,
            supportedPredefinedEffects = setOf(NativeHapticsPlanner.EFFECT_CLICK),
            supportedPrimitives = emptySet(),
        )
        val plan = NativeHapticsPlanner.plan(HapticSemantic.PRESS, honorCaps)
        assertEquals(
            HapticAction.Predefined(NativeHapticsPlanner.EFFECT_CLICK, HapticUsage.TOUCH),
            plan.first(),
        )
        assertTrue(plan[1] is HapticAction.Pulse)

        // 系统触感关闭时，仍允许应用内开关通过 USAGE_MEDIA 出振。
        val huaweiSysOff = honorCaps.copy(
            vendor = HapticVendor.HUAWEI,
            systemHapticEnabled = false,
        )
        val offPlan = NativeHapticsPlanner.plan(HapticSemantic.PRESS, huaweiSysOff)
        assertEquals(
            HapticAction.Predefined(NativeHapticsPlanner.EFFECT_CLICK, HapticUsage.MEDIA),
            offPlan.first(),
        )
    }

    @Test
    fun `API 30 下 PRIMITIVE_THUD 不可用时 grab 安全降级为 PRIMITIVE_CLICK`() {
        val steps = NativeHapticsPlanner.resolvePrimitives(
            semantic = HapticSemantic.GRAB,
            sdkInt = NativeHapticsPlanner.API_R,
            supportedPrimitives = setOf(
                NativeHapticsPlanner.PRIMITIVE_CLICK,
                NativeHapticsPlanner.PRIMITIVE_THUD,
            ),
        )
        assertNotNull(steps)
        assertEquals(NativeHapticsPlanner.PRIMITIVE_CLICK, steps!!.single().primitiveId)
    }

    @Test
    fun `无振动马达设备（平板）静默成功且不派发任何通道`() {
        val tablet = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.OTHER,
            hasVibrator = false,
            hasAmplitudeControl = false,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = false,
        )
        val exec = RecordingExecutor()
        assertTrue(NativeHapticsDispatcher.dispatch(HapticSemantic.PRESS, tablet, exec))
        assertTrue(exec.calls.isEmpty())
    }

    @Test
    fun `全部通道都失败时返回 false 交由 Dart 兜底，且非法语义返回 null`() {
        assertNull(HapticSemantic.fromWireName("unknown"))
        val caps = HapticCapabilities(
            sdkInt = 34,
            vendor = HapticVendor.VIVO,
            hasVibrator = true,
            hasAmplitudeControl = true,
            systemHapticEnabled = true,
            viewAttached = true,
            supportsStandardEffects = true,
        )
        val failingExec = RecordingExecutor(
            viewResult = false,
            primitiveResult = false,
            predefinedResult = false,
            pulseResult = false,
        )
        assertFalse(NativeHapticsDispatcher.dispatch(HapticSemantic.TICK, caps, failingExec))
        assertEquals(2, failingExec.calls.size)
    }
}
