package io.github.jiangkaiqi2005.recess

import android.content.Context
import android.content.res.Configuration
import android.widget.RemoteViews

/** 今日列表和下一节课使用相同的课次布局。地点为空时仍占一行，保持色条高度一致。 */
internal fun RemoteViews.bindOccurrence(context: Context, occurrence: WidgetOccurrence) {
    setTextViewText(R.id.widget_item_name, occurrence.name)
    setTextViewText(R.id.widget_item_time, WidgetText.timeLine(occurrence))
    setTextViewText(R.id.widget_item_location, occurrence.location)
    val mode = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
    val color = if (mode == Configuration.UI_MODE_NIGHT_YES) occurrence.colorDark else occurrence.colorLight
    setInt(R.id.widget_item_bar, "setBackgroundColor", color)
}
