package io.github.jiangkaiqi2005.recess

// 各尺寸共享课次与刷新逻辑，只替换保持比例的外层布局与卡片比例。
class CourseWidget3x2Provider : CourseWidgetProvider() {
    override val layoutId = R.layout.course_widget_3x2
    override val ratioWidth = 3
    override val ratioHeight = 2
}

class CourseWidget2x3Provider : CourseWidgetProvider() {
    override val layoutId = R.layout.course_widget_2x3
    override val ratioWidth = 2
    override val ratioHeight = 3
}

class CourseWidget4x2Provider : CourseWidgetProvider() {
    override val layoutId = R.layout.course_widget_4x2
    override val ratioWidth = 2
    override val ratioHeight = 1
}

class CourseWidget4x4Provider : CourseWidgetProvider() {
    override val layoutId = R.layout.course_widget_4x4
}
