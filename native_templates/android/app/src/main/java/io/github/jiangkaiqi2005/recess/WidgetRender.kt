package io.github.jiangkaiqi2005.recess

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.widget.RemoteViews
import kotlin.math.roundToInt

/** 新旧系统共用行布局。间隔也能点击，复用首行时要重置内边距。 */
internal fun widgetListItem(context: Context, occurrence: WidgetOccurrence, position: Int): RemoteViews {
    val topPadding = if (position > 0) (8 * context.resources.displayMetrics.density).roundToInt() else 0
    return RemoteViews(context.packageName, R.layout.course_widget_item).apply {
        setViewPadding(R.id.widget_item_root, 0, topPadding, 0, 0)
        bindOccurrence(context, occurrence)
        setOnClickFillInIntent(R.id.widget_item_root, Intent())
    }
}

/** 今日列表和下一节课使用相同的课次布局。地点为空时仍占一行，保持色条高度一致。 */
internal fun RemoteViews.bindOccurrence(context: Context, occurrence: WidgetOccurrence) {
    setTextViewText(R.id.widget_item_name, occurrence.name)
    setTextViewText(R.id.widget_item_time, WidgetText.timeLine(occurrence))
    setTextViewText(R.id.widget_item_location, occurrence.location)
    val mode = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
    val color = if (mode == Configuration.UI_MODE_NIGHT_YES) occurrence.colorDark else occurrence.colorLight
    setInt(R.id.widget_item_bar, "setBackgroundColor", color)
}
