package io.github.jiangkaiqi2005.recess

// 小组件卡片按固定比例缩进桌面分配区域。
//
// 纯 Kotlin，不依赖 Android 框架，可被 JVM 单测直接覆盖；CourseWidgetProvider
// 用这里算出的尺寸设定卡片宽高。

/** 卡片比例与按比例缩进的尺寸计算。 */
object WidgetRatio {

    /**
     * 在 [availableWidth] × [availableHeight] 里按 [width] : [height] 缩出最大的
     * 同比例矩形，返回其宽高。
     *
     * 宽或高为 0（桌面还没给出可用区域）时原样返回，不做除法。
     */
    fun fit(
        availableWidth: Int,
        availableHeight: Int,
        width: Int,
        height: Int
    ): Pair<Int, Int> {
        if (availableWidth <= 0 || availableHeight <= 0 || width <= 0 || height <= 0) {
            return availableWidth to availableHeight
        }
        // 先按宽度撑满，看高度是否还装得下；装不下再改按高度撑满。
        val fitHeight = availableWidth * height / width
        return if (fitHeight <= availableHeight) {
            availableWidth to fitHeight
        } else {
            availableHeight * width / height to availableHeight
        }
    }
}
