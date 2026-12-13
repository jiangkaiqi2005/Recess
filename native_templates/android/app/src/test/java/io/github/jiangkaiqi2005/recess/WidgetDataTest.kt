package io.github.jiangkaiqi2005.recess

import org.junit.Assert.assertEquals
import org.junit.Test

class WidgetDataTest {

    @Test
    fun `升级后沿用旧版 home_widget 保存的课表`() {
        assertEquals("HomeWidgetPreferences", WidgetData.PREFS_NAME)
    }
}
