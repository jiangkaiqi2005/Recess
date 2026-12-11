package io.github.jiangkaiqi2005.recess

import org.junit.Assert.assertEquals
import org.junit.Test

/** [WidgetRatio] 的 JVM 单测：卡片按固定比例缩进桌面分配区域。 */
class WidgetRatioTest {

    @Test
    fun `正方形在竖长区域里取短边`() {
        // 2×2 实测到的 488×562：卡片应为 488×488，上下各留透明边。
        assertEquals(488 to 488, WidgetRatio.fit(488, 562, 1, 1))
    }

    @Test
    fun `正方形在横长区域里取短边`() {
        assertEquals(300 to 300, WidgetRatio.fit(500, 300, 1, 1))
    }

    @Test
    fun `宽比例受高度限制时按高度撑满`() {
        // 4×2 放进 300×300：按宽度撑满要 150 高，装得下，仍是 300×150。
        assertEquals(300 to 150, WidgetRatio.fit(300, 300, 4, 2))
        // 4×2 放进 300×100：按宽度要 150 高，装不下，改按高度撑满。
        assertEquals(200 to 100, WidgetRatio.fit(300, 100, 4, 2))
    }

    @Test
    fun `高比例受宽度限制时按宽度撑满`() {
        assertEquals(200 to 300, WidgetRatio.fit(200, 400, 2, 3))
        assertEquals(200 to 300, WidgetRatio.fit(200, 300, 2, 3))
    }

    @Test
    fun `可用区域为 0 时原样返回`() {
        assertEquals(0 to 0, WidgetRatio.fit(0, 0, 1, 1))
        assertEquals(0 to 562, WidgetRatio.fit(0, 562, 1, 1))
    }

    @Test
    fun `比例非法时原样返回`() {
        assertEquals(488 to 562, WidgetRatio.fit(488, 562, 0, 1))
        assertEquals(488 to 562, WidgetRatio.fit(488, 562, 1, 0))
    }
}
